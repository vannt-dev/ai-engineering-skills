[CmdletBinding()]
param(
    # The cases that check what a skill adds (evals/ by default).
    [string]$EvalsRoot,
    # The cases that pass when a skill that looks related is NOT opened (evals-not-open/ by default).
    [string]$NotOpenRoot,
    # The skills a case may name (skills/ by default).
    [string]$SkillsRoot
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$collectionRoot = Split-Path -Parent $PSScriptRoot
$evalsRoot = if ($EvalsRoot) { $EvalsRoot } else { Join-Path $collectionRoot "evals" }
$notOpenRoot = if ($NotOpenRoot) { $NotOpenRoot } else { Join-Path $collectionRoot "evals-not-open" }
$skillsRoot = if ($SkillsRoot) { $SkillsRoot } else { Join-Path $collectionRoot "skills" }
$errors = [System.Collections.Generic.List[string]]::new()
foreach ($root in @($evalsRoot, $notOpenRoot, $skillsRoot)) {
    if (-not (Test-Path -LiteralPath $root -PathType Container)) { throw "Directory does not exist: $root" }
}
$skills = @(Get-ChildItem -LiteralPath $skillsRoot -Directory | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName "SKILL.md") } | ForEach-Object { $_.Name })

# The frontmatter keys `claude plugin eval` accepts in prompt.md; it refuses a case with any other.
$promptKeys = @("schema_version", "name", "description", "tags", "plugins", "runs", "expected_outcome",
    "model", "max_turns", "timeout_seconds", "allowed_tools", "disallowed_tools", "artifact_publish",
    "growthbook_overrides", "append_system_prompt", "env")
# A grader names a skill with this pattern, which matches the Skill tool's input whether or not the
# skill carries a plugin prefix ("ai-engineering-skills:review-code"). One fixed form lets
# skill-trigger-report.ps1 read the skill back from the report.
$skillPattern = '^"skill":"\(\?:\[\^"\]\*:\)\?([a-z0-9]+(?:-[a-z0-9]+)*)"$'
$skillPatternExample = '''"skill":"(?:[^"]*:)?<skill>"'''

# Returns the frontmatter as an ordered table of key to text, or $null when there is none. Only
# the flat `key: value` lines the cases use are read; a quoted value loses its quotes.
function Read-Frontmatter([string]$Path) {
    $lines = @(Get-Content -LiteralPath $Path -Encoding UTF8)
    if ($lines.Count -lt 3 -or $lines[0].Trim() -ne '---') { return $null }
    $fields = [ordered]@{}
    for ($index = 1; $index -lt $lines.Count; $index++) {
        if ($lines[$index].Trim() -eq '---') { return $fields }
        if ($lines[$index] -match '^([A-Za-z_][A-Za-z0-9_]*):\s*(.*?)\s*$') {
            $value = $Matches[2]
            if ($value.Length -ge 2 -and $value.StartsWith("'") -and $value.EndsWith("'")) {
                $value = $value.Substring(1, $value.Length - 2).Replace("''", "'")
            } elseif ($value.Length -ge 2 -and $value.StartsWith('"') -and $value.EndsWith('"')) {
                $value = $value.Substring(1, $value.Length - 2)
            }
            $fields[$Matches[1]] = $value
        }
    }
    return $null
}

# Checks the cases under $Root. $Expect is "open" for evals/ and "not-open" for evals-not-open/.
# Returns the cases found and, for each skill, how many should-not-open cases name it.
function Test-EvalCaseFolder([string]$Root, [string]$Expect) {
    $notOpenCounts = @{}
    # `claude plugin eval` writes its reports to <eval dir>/results/; that folder is not a case.
    $cases = @(Get-ChildItem -LiteralPath $Root -Directory | Where-Object { $_.Name -ne "results" })
    foreach ($case in $cases) {
        if ($case.Name -notmatch '^[a-z0-9]+(?:-[a-z0-9]+)*$') { $errors.Add("Invalid eval case name: '$($case.Name)'.") }
        $promptPath = Join-Path $case.FullName "prompt.md"
        $gradersRoot = Join-Path $case.FullName "graders"
        if (-not (Test-Path -LiteralPath $promptPath -PathType Leaf)) {
            $errors.Add("Eval '$($case.Name)' is missing prompt.md.")
        } else {
            if ((Get-Content -LiteralPath $promptPath -Raw).Trim().Length -lt 40) {
                $errors.Add("Eval '$($case.Name)' prompt is too short to be meaningful.")
            }
            $promptFields = Read-Frontmatter $promptPath
            if ($null -ne $promptFields) {
                foreach ($key in @($promptFields.Keys | Where-Object { $promptKeys -notcontains $_ })) {
                    $errors.Add("Eval '$($case.Name)' prompt.md has frontmatter key '$key', which the eval runner refuses. A case that must not open a skill goes under evals-not-open/ with a 'max: 0' Skill grader.")
                }
            }
        }
        $graders = @(if (Test-Path -LiteralPath $gradersRoot -PathType Container) { Get-ChildItem -LiteralPath $gradersRoot -Filter "*.md" -File })
        if ($graders.Count -eq 0) { $errors.Add("Eval '$($case.Name)' has no Markdown grader.") }
        $skillChecks = 0
        foreach ($grader in $graders) {
            if ((Get-Content -LiteralPath $grader.FullName -Raw).Trim().Length -lt 80) { $errors.Add("Eval grader '$($grader.FullName)' is too short to be meaningful.") }
            # `claude plugin eval` refuses a grader with no frontmatter ("graders: Required"), and the
            # paid eval run is not part of CI, so the structure is checked here.
            $fields = Read-Frontmatter $grader.FullName
            if ($null -eq $fields -or -not $fields.Contains("type") -or -not $fields["type"]) {
                $errors.Add("Eval grader '$($grader.FullName)' needs YAML frontmatter with a 'type' field (for example 'type: llm'); the eval runner cannot load it otherwise.")
                continue
            }
            if ($fields["type"] -ne "tool_used" -or $fields["tool"] -ne "Skill" -or -not $fields.Contains("input_match")) { continue }

            # A grader that names one skill: an open check (it opened) or a not-open check (it did not).
            $match = [regex]::Match($fields["input_match"], $skillPattern)
            if (-not $match.Success) {
                $errors.Add("Eval grader '$($grader.FullName)' names a skill with input_match '$($fields["input_match"])'; write it as $skillPatternExample so it matches that skill only.")
                continue
            }
            $skill = $match.Groups[1].Value
            if ($skills -notcontains $skill) {
                $errors.Add("Eval grader '$($grader.FullName)' names '$skill', which is not a skill of the collection.")
                continue
            }
            $isNotOpenCheck = $fields.Contains("max") -and $fields["max"] -eq "0"
            if ($Expect -eq "not-open") {
                if (-not $isNotOpenCheck -or -not $fields.Contains("min") -or $fields["min"] -ne "0" -or -not $fields.Contains("arm") -or $fields["arm"] -ne "both") {
                    $errors.Add("Eval grader '$($grader.FullName)' must pass only when '$skill' is not opened: give it 'min: 0', 'max: 0' and 'arm: both'.")
                    continue
                }
                $skillChecks++
                $notOpenCounts[$skill] = 1 + $(if ($notOpenCounts.ContainsKey($skill)) { $notOpenCounts[$skill] } else { 0 })
            } elseif ($isNotOpenCheck) {
                $errors.Add("Eval grader '$($grader.FullName)' checks that '$skill' is not opened; that case belongs under evals-not-open/.")
            }
        }
        if ($Expect -eq "not-open" -and $skillChecks -eq 0) {
            $errors.Add("Eval '$($case.Name)' is a should-not-open case without a grader that names the skill it must not open.")
        }
    }
    return [pscustomobject]@{ Count = $cases.Count; NotOpenCounts = $notOpenCounts }
}

$open = Test-EvalCaseFolder $evalsRoot "open"
if ($open.Count -lt 4) { $errors.Add("Expected at least 4 behavioral eval cases, found $($open.Count).") }
$notOpen = Test-EvalCaseFolder $notOpenRoot "not-open"
# Near-miss wording, a similar task, a casual question, a request in Vietnamese: three of these at
# least, so one odd prompt does not decide a skill's false-positive rate.
foreach ($skill in $skills) {
    $count = if ($notOpen.NotOpenCounts.ContainsKey($skill)) { $notOpen.NotOpenCounts[$skill] } else { 0 }
    if ($count -lt 3) { $errors.Add("Skill '$skill' has $count should-not-open cases under $notOpenRoot; it needs at least 3.") }
}

if ($errors.Count -gt 0) {
    $errors | ForEach-Object { [Console]::Error.WriteLine($_) }
    exit 1
}
Write-Output "Validated $($open.Count) behavioral eval cases and $($notOpen.Count) should-not-open cases."
exit 0
