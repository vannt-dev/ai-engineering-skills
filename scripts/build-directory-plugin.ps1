[CmdletBinding()]
param(
    # Compare the plugin folders with what this script would write, change nothing, and exit 1 when a
    # skill file or a manifest is stale, missing, or left over from a skill that is no longer in one.
    [switch]$Check
)

# Writes the folders submitted to the Claude plugin directory:
#   plugin/                    every skill in skillset.json, under the name polyglot-workflows
#   plugin-preserve-comments/  the skill preserve-comments alone, under its own name
# Each holds a copy of its skills (SKILL.md and its reference files, without the Codex agents/ folder)
# and a copy of .claude-plugin/plugin.json. From an organization that is not Verified the directory
# takes only Markdown, text, JSON, YAML and images, so the folders hold no scripts. README.md and
# .claude-plugin/icon.png in each folder are kept by hand and left alone.
# Exit codes: 0 the folders are written (or, with -Check, current), 1 -Check found a difference,
# 2 a skill or the manifest could not be read.

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$collectionRoot = Split-Path -Parent $PSScriptRoot
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)

# The directory refuses "ai-engineering-skills" as too close to another plugin's name, so the copy with
# every skill has another one. A plugin without Skills takes them all; one without Description and
# Keywords keeps those of the root manifest.
$directoryPlugins = @(
    @{ Folder = "plugin"; Name = "polyglot-workflows" },
    @{
        Folder = "plugin-preserve-comments"
        Name = "preserve-comments"
        Skills = @("preserve-comments")
        Description = "Keeps the comments, documentation blocks and blank lines of your code in place during edits."
        Keywords = @("comments", "documentation", "editing", "refactoring")
    }
)

function Read-Text([string]$Path) {
    return ([System.IO.File]::ReadAllText($Path, $utf8NoBom) -replace "`r`n", "`n").TrimStart([char]0xFEFF)
}

function Get-RelativePath([string]$Root, [string]$Path) {
    return $Path.Substring($Root.Length + 1).Replace("\", "/")
}

function Set-ManifestField([string]$Manifest, [string]$Pattern, [string]$Value) {
    if (-not [regex]::IsMatch($Manifest, $Pattern)) {
        Write-Error ".claude-plugin/plugin.json has nothing that matches $Pattern" -ErrorAction Continue
        exit 2
    }
    return ([regex]$Pattern).Replace($Manifest, $Value.Replace('$', '$$'), 1)
}

# Maps each path under the plugin's folder that this script owns to the text it should hold.
function Get-ExpectedFileMap([hashtable]$Plugin) {
    $expected = [ordered]@{}
    $names = if ($Plugin.ContainsKey("Skills")) { $Plugin.Skills } else {
        (Read-Text (Join-Path $collectionRoot "skillset.json") | ConvertFrom-Json).skills | ForEach-Object { $_.name }
    }
    foreach ($name in $names) {
        $skillDir = Join-Path (Join-Path $collectionRoot "skills") $name
        if (-not (Test-Path -LiteralPath (Join-Path $skillDir "SKILL.md"))) {
            Write-Error "skills/$name/SKILL.md is missing" -ErrorAction Continue
            exit 2
        }
        foreach ($file in Get-ChildItem -LiteralPath $skillDir -Recurse -File) {
            $relative = Get-RelativePath $skillDir $file.FullName
            if ($relative -like "agents/*") { continue }
            $expected["skills/$name/$relative"] = Read-Text $file.FullName
        }
    }
    $manifest = Read-Text (Join-Path (Join-Path $collectionRoot ".claude-plugin") "plugin.json")
    $manifest = Set-ManifestField $manifest '"name":\s*"ai-engineering-skills"' "`"name`": `"$($Plugin.Name)`""
    if ($Plugin.ContainsKey("Description")) {
        $manifest = Set-ManifestField $manifest '"description":\s*"[^"]*"' "`"description`": `"$($Plugin.Description)`""
    }
    if ($Plugin.ContainsKey("Keywords")) {
        $lines = ($Plugin.Keywords | ForEach-Object { "    `"$_`"" }) -join ",`n"
        $manifest = Set-ManifestField $manifest '"keywords":\s*\[[^\]]*\]' "`"keywords`": [`n$lines`n  ]"
    }
    $expected[".claude-plugin/plugin.json"] = $manifest
    return $expected
}

function Get-OwnedFileList([string]$PluginDir) {
    $owned = @()
    $pluginSkills = Join-Path $PluginDir "skills"
    if (Test-Path -LiteralPath $pluginSkills) {
        $owned += Get-ChildItem -LiteralPath $pluginSkills -Recurse -File | ForEach-Object { Get-RelativePath $PluginDir $_.FullName }
    }
    $manifestCopy = Join-Path (Join-Path $PluginDir ".claude-plugin") "plugin.json"
    if (Test-Path -LiteralPath $manifestCopy) { $owned += ".claude-plugin/plugin.json" }
    return $owned
}

$problems = [System.Collections.Generic.List[string]]::new()
foreach ($plugin in $directoryPlugins) {
    $folder = $plugin.Folder
    $pluginDir = Join-Path $collectionRoot $folder
    $pluginSkills = Join-Path $pluginDir "skills"
    $expected = Get-ExpectedFileMap $plugin
    $owned = @(Get-OwnedFileList $pluginDir)
    $count = @($expected.Keys).Count

    if ($Check) {
        $before = $problems.Count
        foreach ($path in $expected.Keys) {
            $target = Join-Path $pluginDir $path
            if (-not (Test-Path -LiteralPath $target)) { $problems.Add("$folder/$path is missing"); continue }
            if ((Read-Text $target) -ne $expected[$path]) { $problems.Add("$folder/$path is stale") }
        }
        foreach ($path in $owned) {
            if (-not $expected.Contains($path)) { $problems.Add("$folder/$path has no source in skills/ or skillset.json") }
        }
        if ($problems.Count -eq $before) { Write-Output "$folder/ is current ($count files)." }
        continue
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
    Write-Output "Wrote $folder/ ($count files)."
}

if ($problems.Count -gt 0) {
    foreach ($problem in $problems) { Write-Output $problem }
    Write-Output "Run scripts/build-directory-plugin.ps1 and commit the plugin folders."
    exit 1
}
exit 0
