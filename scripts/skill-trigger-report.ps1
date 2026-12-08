[CmdletBinding()]
param(
    # One or more runs: a folder under evals/results/ or evals-not-open/results/, or its
    # aggregate-result.json. Give a run of each kind to see both rates side by side.
    [Parameter(Mandatory = $true, Position = 0, ValueFromRemainingArguments = $true)][string[]]$Run,
    # Text for the console, Markdown for a pull request comment, Json for other tools.
    [ValidateSet("Text", "Markdown", "Json")][string]$Format = "Text"
)

# For each skill named by a case's Skill grader (`tool_used`, `tool: Skill`, `input_match` naming
# the skill), counts the runs with the collection that opened it:
# - hit rate: runs of the cases that should open it (the grader allows a call) that opened it;
# - false-positive rate: runs of the cases that must not open it (`max: 0`) that opened it.
# A run that ended in an error opened nothing that can be trusted and counts as neither; the run
# without the collection cannot open its skills and is not counted.
# Exit codes: 0 the report was written, 2 a result could not be read.

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"
$invariant = [System.Globalization.CultureInfo]::InvariantCulture
# The form validate-evals.ps1 enforces for a grader that names a skill.
$skillPattern = '^"skill":"\(\?:\[\^"\]\*:\)\?([a-z0-9]+(?:-[a-z0-9]+)*)"$'

function Get-Field($Object, [string]$Name) {
    if ($null -ne $Object -and $Object.PSObject.Properties[$Name]) { return $Object.$Name }
    return $null
}

function Read-EvalRun([string]$Path) {
    $file = $Path
    if (Test-Path -LiteralPath $Path -PathType Container) { $file = Join-Path $Path "aggregate-result.json" }
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "No eval result at '$Path'." }
    try {
        $result = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch {
        throw "'$file' is not JSON: $($_.Exception.Message)"
    }
    $version = Get-Field $result "schemaVersion"
    if ($version -ne 1) { throw "'$file' has schemaVersion '$version'; this script reads version 1." }
    if ($null -eq (Get-Field $result "cases")) { throw "'$file' has no cases." }
    return $result
}

$skills = @{}
function Get-SkillRow([string]$Skill) {
    if (-not $skills.ContainsKey($Skill)) {
        $skills[$Skill] = [pscustomobject]@{
            Skill = $Skill; HitRuns = 0; HitOpened = 0; NotOpenRuns = 0; NotOpenOpened = 0; Errored = 0
            FiredOn = [System.Collections.Generic.List[object]]::new()
        }
    }
    return $skills[$Skill]
}

$sources = [System.Collections.Generic.List[string]]::new()
try {
    foreach ($path in $Run) {
        $result = Read-EvalRun $path
        $label = $path
        if (Get-Field $result "partial") { $label += " (PARTIAL RUN)" }
        $sources.Add($label)
        foreach ($case in @($result.cases)) {
            $checks = @(foreach ($grader in @(Get-Field $case "graders")) {
                    $config = Get-Field $grader "config"
                    if ((Get-Field $grader "type") -ne "tool_used" -or (Get-Field $config "tool") -ne "Skill") { continue }
                    $match = [regex]::Match([string](Get-Field $config "input_match"), $skillPattern)
                    if (-not $match.Success) { continue }
                    $max = Get-Field $config "max"
                    [pscustomobject]@{ Name = $grader.name; Skill = $match.Groups[1].Value; NotOpen = ($null -ne $max -and [int]$max -eq 0) }
                })
            if ($checks.Count -eq 0) { continue }
            $runs = @(Get-Field (Get-Field $case "arms") "with" | Where-Object { $null -ne $_ })
            foreach ($check in $checks) {
                $row = Get-SkillRow $check.Skill
                $opened = 0
                $counted = 0
                foreach ($caseRun in $runs) {
                    $verdict = @(Get-Field $caseRun "graders" | Where-Object { $null -ne $_ -and $_.name -eq $check.Name })
                    if ($null -ne (Get-Field $caseRun "error") -or $verdict.Count -eq 0) { $row.Errored++; continue }
                    $counted++
                    # A not-open check passes when the skill stayed closed; an open check when it opened.
                    if ([bool]$verdict[0].passed -ne $check.NotOpen) { $opened++ }
                }
                if ($check.NotOpen) {
                    $row.NotOpenRuns += $counted
                    $row.NotOpenOpened += $opened
                    if ($opened -gt 0) { $row.FiredOn.Add([pscustomobject][ordered]@{ case = $case.name; opened = $opened; runs = $counted }) }
                } else {
                    $row.HitRuns += $counted
                    $row.HitOpened += $opened
                }
            }
        }
    }
} catch {
    [Console]::Error.WriteLine("skill-trigger-report: $($_.Exception.Message)")
    exit 2
}

function Get-Rate([int]$Opened, [int]$Runs) {
    if ($Runs -eq 0) { return $null }
    return $Opened / $Runs
}

function Format-Rate([int]$Opened, [int]$Runs) {
    if ($Runs -eq 0) { return "-" }
    return ([Math]::Round(100 * $Opened / $Runs)).ToString($invariant) + "% ($Opened/$Runs)"
}

$rows = @($skills.Values | Sort-Object Skill)
$headers = @("Skill", "Hit rate", "False positives", "Errored runs")
$cells = @(foreach ($row in $rows) {
        , @($row.Skill, (Format-Rate $row.HitOpened $row.HitRuns), (Format-Rate $row.NotOpenOpened $row.NotOpenRuns), "$($row.Errored)")
    })
$fired = @(foreach ($row in $rows) { foreach ($entry in $row.FiredOn) { "$($row.Skill) opened on $($entry.case) ($($entry.opened)/$($entry.runs))" } })
$legend = "Hit rate: runs of the cases that should open the skill that opened it. False positives: runs of the cases that must not open it that opened it."

switch ($Format) {
    "Json" {
        [ordered]@{
            runs = @($sources)
            skills = @(foreach ($row in $rows) {
                    [ordered]@{
                        skill = $row.Skill
                        hit = [ordered]@{ opened = $row.HitOpened; runs = $row.HitRuns; rate = (Get-Rate $row.HitOpened $row.HitRuns) }
                        falsePositive = [ordered]@{ opened = $row.NotOpenOpened; runs = $row.NotOpenRuns; rate = (Get-Rate $row.NotOpenOpened $row.NotOpenRuns) }
                        errored = $row.Errored
                        firedOn = @($row.FiredOn)
                    }
                })
        } | ConvertTo-Json -Depth 6
    }
    "Markdown" {
        "### Skill triggering"
        ""
        foreach ($source in $sources) { "- Run: $source" }
        "- $legend"
        ""
        "| $($headers -join ' | ') |"
        "|$((@($headers | ForEach-Object { ' --- ' })) -join '|')|"
        foreach ($line in $cells) {
            $line[0] = "``$($line[0])``"
            "| $($line -join ' | ') |"
        }
        if ($fired.Count -gt 0) {
            ""
            "Opened where it should not:"
            ""
            foreach ($entry in $fired) { "- $entry" }
        }
    }
    default {
        foreach ($source in $sources) { "Run: $source" }
        $legend
        ""
        $widths = @(for ($column = 0; $column -lt $headers.Count; $column++) {
                (@($headers[$column]) + @($cells | ForEach-Object { $_[$column] }) | Measure-Object -Property Length -Maximum).Maximum
            })
        foreach ($line in @(, $headers) + $cells) {
            (@(for ($column = 0; $column -lt $headers.Count; $column++) { "$($line[$column])".PadRight($widths[$column]) }) -join "  ").TrimEnd()
        }
        if ($fired.Count -gt 0) {
            ""
            "Opened where it should not:"
            foreach ($entry in $fired) { "  $entry" }
        }
    }
}
exit 0
