[CmdletBinding()]
param(
    # Compare plugin/ with what this script would write, change nothing, and exit 1 when a skill file
    # or the manifest is stale, missing, or left over from a skill that is no longer in skillset.json.
    [switch]$Check
)

# Writes plugin/, the folder submitted to the Claude plugin directory: a copy of each skill in
# skillset.json (SKILL.md and its reference files, without the Codex agents/ folder) and a copy of
# .claude-plugin/plugin.json under the name polyglot-workflows. From an organization that is not Verified the directory takes only
# Markdown, text, JSON, YAML and images, so the folder holds no scripts. plugin/README.md and
# plugin/.claude-plugin/icon.png are kept by hand and left alone.
# Exit codes: 0 plugin/ is written (or, with -Check, current), 1 -Check found a difference,
# 2 a skill could not be read.

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$collectionRoot = Split-Path -Parent $PSScriptRoot
$pluginDir = Join-Path $collectionRoot "plugin"
$pluginSkills = Join-Path $pluginDir "skills"
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$directoryName = "polyglot-workflows"

function Read-Text([string]$Path) {
    return ([System.IO.File]::ReadAllText($Path, $utf8NoBom) -replace "`r`n", "`n").TrimStart([char]0xFEFF)
}

function Get-RelativePath([string]$Root, [string]$Path) {
    return $Path.Substring($Root.Length + 1).Replace("\", "/")
}

# Maps each path under plugin/ that this script owns to the text it should hold.
function Get-ExpectedFileMap {
    $expected = [ordered]@{}
    $manifest = Read-Text (Join-Path $collectionRoot "skillset.json") | ConvertFrom-Json
    foreach ($skill in $manifest.skills) {
        $skillDir = Join-Path (Join-Path $collectionRoot "skills") $skill.name
        if (-not (Test-Path -LiteralPath (Join-Path $skillDir "SKILL.md"))) {
            Write-Error "skills/$($skill.name)/SKILL.md is missing" -ErrorAction Continue
            exit 2
        }
        foreach ($file in Get-ChildItem -LiteralPath $skillDir -Recurse -File) {
            $relative = Get-RelativePath $skillDir $file.FullName
            if ($relative -like "agents/*") { continue }
            $expected["skills/$($skill.name)/$relative"] = Read-Text $file.FullName
        }
    }
    # The directory refuses "ai-engineering-skills" as too close to another plugin's name, so its copy
    # is named $directoryName; the rest of the manifest is the root manifest as it is.
    $rootManifest = Read-Text (Join-Path (Join-Path $collectionRoot ".claude-plugin") "plugin.json")
    $namePattern = '"name":\s*"ai-engineering-skills"'
    if (-not [regex]::IsMatch($rootManifest, $namePattern)) {
        Write-Error ".claude-plugin/plugin.json does not name the plugin ai-engineering-skills" -ErrorAction Continue
        exit 2
    }
    $expected[".claude-plugin/plugin.json"] = ([regex]$namePattern).Replace($rootManifest, "`"name`": `"$directoryName`"", 1)
    return $expected
}

function Get-OwnedFileList {
    $owned = @()
    if (Test-Path -LiteralPath $pluginSkills) {
        $owned += Get-ChildItem -LiteralPath $pluginSkills -Recurse -File | ForEach-Object { Get-RelativePath $pluginDir $_.FullName }
    }
    $manifestCopy = Join-Path (Join-Path $pluginDir ".claude-plugin") "plugin.json"
    if (Test-Path -LiteralPath $manifestCopy) { $owned += ".claude-plugin/plugin.json" }
    return $owned
}

$expected = Get-ExpectedFileMap
$owned = Get-OwnedFileList

if ($Check) {
    $problems = [System.Collections.Generic.List[string]]::new()
    foreach ($path in $expected.Keys) {
        $target = Join-Path $pluginDir $path
        if (-not (Test-Path -LiteralPath $target)) { $problems.Add("plugin/$path is missing"); continue }
        if ((Read-Text $target) -ne $expected[$path]) { $problems.Add("plugin/$path is stale") }
    }
    foreach ($path in $owned) {
        if (-not $expected.Contains($path)) { $problems.Add("plugin/$path has no source in skills/ or skillset.json") }
    }
    if ($problems.Count -gt 0) {
        foreach ($problem in $problems) { Write-Output $problem }
        Write-Output "Run scripts/build-directory-plugin.ps1 and commit plugin/."
        exit 1
    }
    Write-Output "plugin/ is current ($(@($expected.Keys).Count) files)."
    exit 0
}

foreach ($path in $owned) {
    if (-not $expected.Contains($path)) { Remove-Item -LiteralPath (Join-Path $pluginDir $path) -Force }
}
if (Test-Path -LiteralPath $pluginSkills) {
    Get-ChildItem -LiteralPath $pluginSkills -Recurse -Directory | Sort-Object { $_.FullName.Length } -Descending |
        Where-Object { @(Get-ChildItem -LiteralPath $_.FullName -Force).Count -eq 0 } |
        ForEach-Object { Remove-Item -LiteralPath $_.FullName -Force }
}
foreach ($path in $expected.Keys) {
    $target = Join-Path $pluginDir $path
    New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force | Out-Null
    [System.IO.File]::WriteAllText($target, $expected[$path], $utf8NoBom)
}
Write-Output "Wrote plugin/ ($(@($expected.Keys).Count) files)."
exit 0
