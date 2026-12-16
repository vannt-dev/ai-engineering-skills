[CmdletBinding()]
param(
    # Compare the committed rules with what this script would write, change nothing, and exit 1 when
    # a rule is stale, missing, or left over from a skill that is no longer in skillset.json.
    [switch]$Check
)

# Writes .cursor/rules/<skill>.mdc for each skill in skillset.json from skills/<skill>/SKILL.md, so
# Cursor users can copy one folder into a project. Each rule keeps the skill's description and sets
# alwaysApply: false. A stack skill's appliesTo patterns in skillset.json become the rule's globs, so
# Cursor attaches it when a matching file is in the chat; a workflow skill has no appliesTo and keeps
# empty globs, so Cursor's agent opens it when the description fits the task.
# A Cursor rule cannot follow a link to another file, so a SKILL.md link to a Markdown file inside
# the skill folder is replaced by a pointer, and that file's text is added at the end of the rule.
# Exit codes: 0 the rules are written (or, with -Check, current), 1 -Check found a difference,
# 2 a skill could not be read.

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$collectionRoot = Split-Path -Parent $PSScriptRoot
$rulesDir = Join-Path (Join-Path $collectionRoot ".cursor") "rules"
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$linkPattern = '\[([^\]]*)\]\(([^)\s]+)\)'

function Read-Text([string]$Path) {
    return ([System.IO.File]::ReadAllText($Path, $utf8NoBom) -replace "`r`n", "`n").TrimStart([char]0xFEFF)
}

# Replaces each relative link with a pointer to the included text and returns the files it named.
function Convert-SkillLink([string]$Text, [string]$SkillDir, [string]$FromDir, [string]$SkillName,
    [System.Collections.Generic.List[string]]$Included) {
    $skillRoot = [System.IO.Path]::GetFullPath($SkillDir)
    return [regex]::Replace($Text, $linkPattern, {
            param($match)
            $label = $match.Groups[1].Value
            $target = $match.Groups[2].Value
            if ($target -match '^[a-zA-Z][a-zA-Z0-9+.-]*:' -or $target.StartsWith("#")) {
                return $match.Value
            }
            $pathPart = ($target -split '#', 2)[0]
            $fullPath = [System.IO.Path]::GetFullPath((Join-Path $FromDir $pathPart))
            $insideSkill = $fullPath.StartsWith($skillRoot + [System.IO.Path]::DirectorySeparatorChar)
            if (-not $insideSkill -or -not $fullPath.EndsWith(".md") -or -not (Test-Path -LiteralPath $fullPath -PathType Leaf)) {
                throw "skills/$SkillName links to '$target', which is not a Markdown file in its folder."
            }
            $relative = $fullPath.Substring($skillRoot.Length + 1).Replace("\", "/")
            if (-not $Included.Contains($relative)) { $Included.Add($relative) }
            $pointer = "the reference `"$relative`" below"
            if ($label -eq $pathPart -or $label -eq $relative) { return $pointer }
            return "$label ($pointer)"
        })
}

# Cursor reads globs as one line split on commas, with no way to escape a comma inside a pattern, so
# the appliesTo patterns are joined with commas (no spaces) and a pattern that has one is refused.
function ConvertTo-CursorGlob($Skill) {
    # Read the property directly: a workflow skill has none, and a one-element list must stay a list.
    $appliesTo = $Skill.PSObject.Properties["appliesTo"]
    if ($null -eq $appliesTo) { return "" }
    $patterns = @($appliesTo.Value)
    foreach ($pattern in $patterns) {
        if ($pattern.Contains(",")) {
            throw "skillset.json gives $($Skill.name) the appliesTo pattern '$pattern'; a Cursor glob cannot hold a comma."
        }
    }
    return $patterns -join ","
}

function Build-Rule([string]$SkillName, [string]$Glob) {
    $skillDir = Join-Path (Join-Path $collectionRoot "skills") $SkillName
    $skillPath = Join-Path $skillDir "SKILL.md"
    if (-not (Test-Path -LiteralPath $skillPath -PathType Leaf)) {
        throw "skills/$SkillName/SKILL.md does not exist."
    }
    $text = Read-Text $skillPath
    $frontmatter = [regex]::Match($text, '^---\n(.*?)\n---\n', [System.Text.RegularExpressions.RegexOptions]::Singleline)
    if (-not $frontmatter.Success) { throw "skills/$SkillName/SKILL.md has no frontmatter." }
    $description = [regex]::Match($frontmatter.Groups[1].Value, '(?m)^description:[ \t]*(.*?)[ \t]*$').Groups[1].Value
    if ([string]::IsNullOrWhiteSpace($description)) { throw "skills/$SkillName/SKILL.md has no description." }

    $included = [System.Collections.Generic.List[string]]::new()
    $body = Convert-SkillLink $text.Substring($frontmatter.Length).Trim() $skillDir $skillDir $SkillName $included
    $parts = [System.Collections.Generic.List[string]]::new()
    $globsLine = if ($Glob) { "globs: $Glob" } else { "globs:" }
    $parts.Add("---`ndescription: $description`n$globsLine`nalwaysApply: false`n---`n`n$body")
    # An included file may link to further files; each is added once, in the order first named.
    for ($index = 0; $index -lt $included.Count; $index++) {
        $referencePath = Join-Path $skillDir $included[$index]
        $reference = Convert-SkillLink (Read-Text $referencePath).Trim() $skillDir (Split-Path -Parent $referencePath) $SkillName $included
        $parts.Add("## Reference: $($included[$index])`n`n$reference")
    }
    return ($parts -join "`n`n") + "`n"
}

try {
    $manifest = Read-Text (Join-Path $collectionRoot "skillset.json") | ConvertFrom-Json
    $expected = [ordered]@{}
    foreach ($skill in @($manifest.skills)) {
        $expected["$($skill.name).mdc"] = Build-Rule $skill.name (ConvertTo-CursorGlob $skill)
    }
} catch {
    Write-Error -ErrorAction Continue $_.Exception.Message
    exit 2
}

$existing = @()
if (Test-Path -LiteralPath $rulesDir -PathType Container) {
    $existing = @(Get-ChildItem -LiteralPath $rulesDir -Filter "*.mdc" -File | ForEach-Object { $_.Name })
}
$extra = @($existing | Where-Object { -not $expected.Contains($_) } | Sort-Object)

if ($Check) {
    $problems = [System.Collections.Generic.List[string]]::new()
    foreach ($name in $expected.Keys) {
        $path = Join-Path $rulesDir $name
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
            $problems.Add(".cursor/rules/$name is missing")
        } elseif ((Read-Text $path) -cne $expected[$name]) {
            $problems.Add(".cursor/rules/$name is stale")
        }
    }
    foreach ($name in $extra) { $problems.Add(".cursor/rules/$name has no skill in skillset.json") }
    if ($problems.Count -gt 0) {
        foreach ($problem in $problems) { Write-Output $problem }
        Write-Output "Run scripts/build-cursor-rules.ps1 and commit .cursor/rules."
        exit 1
    }
    Write-Output "Cursor rules are current ($($expected.Count) rules)."
    exit 0
}

New-Item -ItemType Directory -Path $rulesDir -Force | Out-Null
foreach ($name in $extra) { Remove-Item -LiteralPath (Join-Path $rulesDir $name) }
foreach ($name in $expected.Keys) {
    [System.IO.File]::WriteAllText((Join-Path $rulesDir $name), $expected[$name], $utf8NoBom)
}
Write-Output "Wrote $($expected.Count) Cursor rules to .cursor/rules."
exit 0
