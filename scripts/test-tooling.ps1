[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$scriptsDir = $PSScriptRoot
$collectionRoot = Split-Path -Parent $scriptsDir
$validateScript = Join-Path $scriptsDir "validate-skills.ps1"
$installScript = Join-Path $scriptsDir "install-skills.ps1"
$uninstallScript = Join-Path $scriptsDir "uninstall-skills.ps1"
$validateEvalsScript = Join-Path $scriptsDir "validate-evals.ps1"
$runEvalsScript = Join-Path $scriptsDir "run-behavior-evals.ps1"
$compareEvalsScript = Join-Path $scriptsDir "compare-eval-runs.ps1"
$triggerReportScript = Join-Path $scriptsDir "skill-trigger-report.ps1"
$cursorRulesScript = Join-Path $scriptsDir "build-cursor-rules.ps1"
$directoryPluginScript = Join-Path $scriptsDir "build-directory-plugin.ps1"
$manifest = Get-Content -LiteralPath (Join-Path $collectionRoot "skillset.json") -Raw | ConvertFrom-Json
$expectedSkillCount = @($manifest.skills).Count
$powerShellExecutable = (Get-Process -Id $PID).Path

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) {
        throw "Assertion failed: $Message"
    }
}

function Assert-Equal($Expected, $Actual, [string]$Message) {
    if ($Expected -ne $Actual) {
        throw "Assertion failed: $Message (Expected: '$Expected', Actual: '$Actual')"
    }
}

function New-ValidationFixture([string]$Name) {
    $fixtureRoot = Join-Path $testRoot $Name
    New-Item -ItemType Directory -Path $fixtureRoot -Force | Out-Null
    foreach ($relativePath in @("skills", "scripts", "schemas", "skillset.json", ".codex-plugin", ".claude-plugin", "README.md")) {
        Copy-Item -LiteralPath (Join-Path $collectionRoot $relativePath) -Destination $fixtureRoot -Recurse -Force
    }
    return $fixtureRoot
}

# A copy of the parts the Cursor rules generator reads, without the committed .cursor folder.
function New-CursorRulesFixture([string]$Name) {
    $fixtureRoot = Join-Path $testRoot $Name
    New-Item -ItemType Directory -Path $fixtureRoot -Force | Out-Null
    foreach ($relativePath in @("skills", "scripts", "skillset.json")) {
        Copy-Item -LiteralPath (Join-Path $collectionRoot $relativePath) -Destination $fixtureRoot -Recurse -Force
    }
    return $fixtureRoot
}

function Invoke-ValidatorProcess([string]$FixtureRoot) {
    $fixtureValidator = Join-Path $FixtureRoot "scripts\validate-skills.ps1"
    $previousErrorActionPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $output = (& $powerShellExecutable -NoProfile -File $fixtureValidator 2>&1 | Out-String)
        $exitCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $previousErrorActionPreference
    }
    return [pscustomobject]@{
        ExitCode = $exitCode
        Output = $output
    }
}

# Writes a small aggregate-result.json in the shape `claude plugin eval` saves. $Cases maps a case
# name to @{ With = @($true, $false, ...); Without = @(...) }, one entry per run.
function New-EvalRunFixture([string]$Name, [hashtable]$Cases, [double]$Threshold = 0.6, [double]$RunCostUsd = 0.1) {
    $runFolder = Join-Path $testRoot $Name
    New-Item -ItemType Directory -Path $runFolder -Force | Out-Null
    $caseRecords = @()
    foreach ($caseName in @($Cases.Keys | Sort-Object)) {
        $arms = [ordered]@{}
        $rates = @{}
        foreach ($arm in @("With", "Without")) {
            $outcomes = @($Cases[$caseName][$arm])
            $arms[$arm.ToLowerInvariant()] = @(foreach ($outcome in $outcomes) {
                    [ordered]@{
                        score = $(if ($outcome) { 1 } else { 0 }); passed = [bool]$outcome; turns = 4
                        costUsd = $RunCostUsd; judgeCostUsd = 0.002; durationSeconds = 30; error = $null
                    }
                })
            $rates[$arm] = @($outcomes | Where-Object { $_ }).Count / [Math]::Max(1, $outcomes.Count)
        }
        $caseRecords += [ordered]@{
            name = $caseName; runsPerCase = 3; arms = $arms
            aggregates = [ordered]@{
                score = $rates.With; passRate = $rates.With; scoreWithout = $rates.Without
                passRateWithout = $rates.Without; delta = $rates.With - $rates.Without
            }
        }
    }
    $run = [ordered]@{
        schemaVersion = 1; claudeVersion = "2.1.310"; startedAt = "2026-10-25T14:23:23.059Z"
        durationSeconds = 120; costUsd = 1.5; partial = $false
        suite = [ordered]@{ ablation = "with-without"; threshold = $Threshold; plugins = @([ordered]@{ name = "ai-engineering-skills"; version = "1.4.3" }) }
        cases = $caseRecords
        aggregates = [ordered]@{ casesTotal = $caseRecords.Count }
    }
    $run | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $runFolder "aggregate-result.json") -Encoding UTF8
    return $runFolder
}

# Writes an aggregate-result.json whose cases carry skill graders. $Cases maps a case name to
# @{ Skill = "review-code"; Expect = "open" or "not-open"; Opened = @($true, $false, ...) }, one
# entry per run of the arm with the collection; $null in Opened is a run that ended in an error.
function New-TriggerRunFixture([string]$Name, [hashtable]$Cases, [string]$Ablation = "none") {
    $runFolder = Join-Path $testRoot $Name
    New-Item -ItemType Directory -Path $runFolder -Force | Out-Null
    $caseRecords = @()
    foreach ($caseName in @($Cases.Keys | Sort-Object)) {
        $spec = $Cases[$caseName]
        $notOpen = $spec.Expect -eq "not-open"
        $graderName = if ($notOpen) { "not-opened-$($spec.Skill)" } else { "opened-$($spec.Skill)" }
        $config = [ordered]@{ tool = "Skill"; input_match = "`"skill`":`"(?:[^`"]*:)?$($spec.Skill)`"" }
        if ($notOpen) { $config.min = 0; $config.max = 0; $config.arm = "both" }
        $runs = @(foreach ($opened in @($spec.Opened)) {
                $graders = @()
                if ($null -ne $opened) {
                    $graders = @([ordered]@{ name = $graderName; passed = ($opened -ne $notOpen); weight = 1; explanation = "Skill called"; scored = $true })
                }
                [ordered]@{
                    score = 1; passed = $true; turns = 2; costUsd = 0.05; judgeCostUsd = 0; durationSeconds = 20
                    error = $(if ($null -eq $opened) { "timed out" } else { $null }); graders = $graders
                }
            })
        $arms = [ordered]@{ with = $runs }
        # Under with-without the arm without the collection cannot open its skills; it must not count.
        if ($Ablation -eq "with-without") {
            $arms.without = @([ordered]@{ score = 1; passed = $true; error = $null; graders = @([ordered]@{ name = $graderName; passed = $notOpen; weight = 1; scored = $true }) })
        }
        $caseRecords += [ordered]@{
            name = $caseName; runsPerCase = @($spec.Opened).Count
            graders = @([ordered]@{ name = $graderName; type = "tool_used"; weight = 1; config = $config })
            arms = $arms
            aggregates = [ordered]@{ score = 1; passRate = 1 }
        }
    }
    $run = [ordered]@{
        schemaVersion = 1; claudeVersion = "2.1.337"; startedAt = "2026-12-08T10:00:00.000Z"
        durationSeconds = 60; costUsd = 0.5; partial = $false
        suite = [ordered]@{ ablation = $Ablation; threshold = 0.6; plugins = @([ordered]@{ name = "ai-engineering-skills"; version = "1.6.0" }) }
        cases = $caseRecords
        aggregates = [ordered]@{ casesTotal = $caseRecords.Count }
    }
    $run | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath (Join-Path $runFolder "aggregate-result.json") -Encoding UTF8
    return $runFolder
}

function Invoke-ScriptProcess([string]$Script, [string[]]$Arguments) {
    $previousErrorActionPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $output = (& $powerShellExecutable -NoProfile -File $Script @Arguments 2>&1 | Out-String)
        $exitCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $previousErrorActionPreference
    }
    return [pscustomobject]@{ ExitCode = $exitCode; Output = $output }
}

function Invoke-CompareProcess([string[]]$Arguments) {
    $previousErrorActionPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = "Continue"
        $output = (& $powerShellExecutable -NoProfile -File $compareEvalsScript @Arguments 2>&1 | Out-String)
        $exitCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $previousErrorActionPreference
    }
    return [pscustomobject]@{ ExitCode = $exitCode; Output = $output }
}

$testRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("ai-skills-test-" + [System.Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $testRoot -Force | Out-Null

$testCount = 0
$passCount = 0

function Invoke-TestCase([string]$Name, [scriptblock]$Body) {
    $script:testCount++
    Write-Host -NoNewline "[TEST $script:testCount] $Name... "
    try {
        & $Body
        $script:passCount++
        Write-Host "PASS" -ForegroundColor Green
    } catch {
        Write-Host "FAIL" -ForegroundColor Red
        Write-Error $_
        throw
    }
}

try {
    # Test 1: Validator executes and passes
    Invoke-TestCase "Validator passes on collection" {
        & $validateScript
        Assert-True ($null -eq $LASTEXITCODE -or $LASTEXITCODE -eq 0) "Validator exited with 0"
    }

    # Test 2: Collision detection without -Overwrite
    Invoke-TestCase "Installer aborts on collision before making changes" {
        $userHome = Join-Path $testRoot "user-collision"
        $preExisting = Join-Path $userHome ".agents\skills\analyze-requirement"
        New-Item -ItemType Directory -Path $preExisting -Force | Out-Null

        $failed = $false
        try {
            & $installScript -Target Universal -Scope User -UserHome $userHome
        } catch {
            $failed = $true
            Assert-True ($_.Exception.Message -match "Collision detected") "Error message mentions collision"
        }
        Assert-True $failed "Installer threw collision exception"
        Assert-True (-not (Test-Path (Join-Path $userHome ".claude"))) "Did not create Claude directory before aborting"
        Assert-True (-not (Test-Path (Join-Path $userHome ".gemini"))) "Did not create Gemini directory before aborting"
    }

    # Test 3: Universal User installation
    Invoke-TestCase "Universal User installs canonical, Antigravity, and Claude plugin" {
        $userHome = Join-Path $testRoot "user-universal"
        & $installScript -Target Universal -Scope User -UserHome $userHome

        # 1. Canonical .agents/skills
        $agentsSkills = Join-Path $userHome ".agents\skills"
        $agentDirs = @(Get-ChildItem -LiteralPath $agentsSkills -Directory | Select-Object -ExpandProperty Name)
        Assert-Equal $expectedSkillCount $agentDirs.Count "$expectedSkillCount canonical skills in .agents/skills"
        $agentReceiptPath = Join-Path $agentsSkills ".ai-engineering-skills.receipt.json"
        Assert-True (Test-Path -LiteralPath $agentReceiptPath) ".agents/skills receipt exists"
        $agentReceipt = Get-Content -LiteralPath $agentReceiptPath -Raw | ConvertFrom-Json
        Assert-Equal $manifest.version $agentReceipt.version "Receipt version matches $($manifest.version)"
        Assert-Equal "ai-engineering-skills" $agentReceipt.collection "Receipt collection matches"
        Assert-Equal $expectedSkillCount $agentReceipt.skills.Count "Receipt has $expectedSkillCount skills"

        # 2. Antigravity user global
        $geminiSkills = Join-Path $userHome ".gemini\config\skills"
        $geminiDirs = @(Get-ChildItem -LiteralPath $geminiSkills -Directory | Select-Object -ExpandProperty Name)
        Assert-Equal $expectedSkillCount $geminiDirs.Count "$expectedSkillCount canonical skills in .gemini/config/skills"
        $geminiReceiptPath = Join-Path $geminiSkills ".ai-engineering-skills.receipt.json"
        Assert-True (Test-Path -LiteralPath $geminiReceiptPath) ".gemini receipt exists"
        $geminiReceipt = Get-Content -LiteralPath $geminiReceiptPath -Raw | ConvertFrom-Json
        Assert-Equal $manifest.version $geminiReceipt.version "Gemini receipt version matches $($manifest.version)"

        # 3. Not Claude Code: OpenCode also reads .claude/skills and wants each skill name in one place.
        $claudeSkills = Join-Path $userHome ".claude\skills"
        Assert-Equal $expectedSkillCount @(Get-ChildItem -LiteralPath $claudeSkills -Directory).Count "$expectedSkillCount flat skills in .claude/skills"
        Assert-True (Test-Path -LiteralPath (Join-Path $claudeSkills ".ai-engineering-skills.receipt.json")) "Claude receipt exists"
    }

    # Test 3b: the Claude target installs flat, the only layout Claude Code discovers
    Invoke-TestCase "Claude User installs flat skills into .claude/skills" {
        $userHome = Join-Path $testRoot "user-claude"
        & $installScript -Target Claude -Scope User -UserHome $userHome
        $claudeSkills = Join-Path $userHome ".claude\skills"
        Assert-Equal $expectedSkillCount @(Get-ChildItem -LiteralPath $claudeSkills -Directory).Count "$expectedSkillCount skills in .claude/skills"
        Assert-True (Test-Path -LiteralPath (Join-Path $claudeSkills "review-code\SKILL.md")) "Skill is at .claude/skills/<skill>/SKILL.md"
        Assert-True (-not (Test-Path (Join-Path $claudeSkills "ai-engineering-skills"))) "No nested plugin directory"
        $claudeReceipt = Get-Content -LiteralPath (Join-Path $claudeSkills ".ai-engineering-skills.receipt.json") -Raw | ConvertFrom-Json
        Assert-Equal $manifest.version $claudeReceipt.version "Claude receipt version matches $($manifest.version)"
        Assert-True (-not (Test-Path (Join-Path $userHome ".agents"))) ".agents was not created"
    }

    # Test 4: Antigravity User Single Target
    Invoke-TestCase "Antigravity User installs only to .gemini/config/skills" {
        $userHome = Join-Path $testRoot "user-antigravity"
        & $installScript -Target Antigravity -Scope User -UserHome $userHome

        $geminiSkills = Join-Path $userHome ".gemini\config\skills"
        Assert-True (Test-Path -LiteralPath $geminiSkills) ".gemini skills exists"
        Assert-Equal $expectedSkillCount (Get-ChildItem -LiteralPath $geminiSkills -Directory).Count "$expectedSkillCount skills in Antigravity"
        Assert-True (-not (Test-Path (Join-Path $userHome ".agents"))) ".agents was not created"
        Assert-True (-not (Test-Path (Join-Path $userHome ".claude"))) ".claude was not created"
    }

    # Test 5: Universal Project Installation
    Invoke-TestCase "Universal Project installs canonical .agents/skills and Claude plugin" {
        $projRoot = Join-Path $testRoot "project-universal"
        New-Item -ItemType Directory -Path $projRoot -Force | Out-Null
        & $installScript -Target Universal -Scope Project -ProjectRoot $projRoot

        $projAgents = Join-Path $projRoot ".agents\skills"
        Assert-Equal $expectedSkillCount (Get-ChildItem -LiteralPath $projAgents -Directory).Count "$expectedSkillCount skills in project .agents/skills"
        Assert-True (Test-Path (Join-Path $projAgents ".ai-engineering-skills.receipt.json")) "Project .agents receipt exists"

        $projClaude = Join-Path $projRoot ".claude\skills"
        Assert-Equal $expectedSkillCount @(Get-ChildItem -LiteralPath $projClaude -Directory).Count "$expectedSkillCount flat skills in project .claude/skills"
        Assert-True (-not (Test-Path (Join-Path $projClaude "ai-engineering-skills"))) "No nested plugin directory"

        Assert-True (-not (Test-Path (Join-Path $projRoot ".gemini"))) "No .gemini created in project scope"
    }

    # Test 6: -Overwrite removes stale files in managed skill directory
    Invoke-TestCase "Installer with -Overwrite cleanly removes stale files in managed skills" {
        $projRoot = Join-Path $testRoot "project-stale"
        New-Item -ItemType Directory -Path $projRoot -Force | Out-Null
        & $installScript -Target Universal -Scope Project -ProjectRoot $projRoot

        # Add stale files inside managed directories
        $staleFile1 = Join-Path $projRoot ".agents\skills\analyze-requirement\stale-file.txt"
        Set-Content -LiteralPath $staleFile1 -Value "stale content"
        Assert-True (Test-Path -LiteralPath $staleFile1) "Stale file created"


        # Re-run with -Overwrite
        & $installScript -Target Universal -Scope Project -ProjectRoot $projRoot -Overwrite

        Assert-True (-not (Test-Path -LiteralPath $staleFile1)) "Stale file in .agents/skills removed"
    }

    # Test 7: Preserves non-collection skills with -Overwrite
    Invoke-TestCase "Installer with -Overwrite does not delete non-collection skills" {
        $projRoot = Join-Path $testRoot "project-custom"
        New-Item -ItemType Directory -Path $projRoot -Force | Out-Null
        & $installScript -Target Universal -Scope Project -ProjectRoot $projRoot

        # Add a custom non-collection skill
        $customSkillDir = Join-Path $projRoot ".agents\skills\custom-unrelated-skill"
        New-Item -ItemType Directory -Path $customSkillDir -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $customSkillDir "SKILL.md") -Value "custom"

        # Re-run with -Overwrite
        & $installScript -Target Universal -Scope Project -ProjectRoot $projRoot -Overwrite

        Assert-True (Test-Path -LiteralPath (Join-Path $customSkillDir "SKILL.md")) "Custom skill preserved"
    }

    # Test 8: unmanaged collisions require a separate explicit force switch
    Invoke-TestCase "Installer refuses to overwrite an unmanaged colliding skill" {
        $projRoot = Join-Path $testRoot "project-unmanaged"
        $unmanagedSkillDir = Join-Path $projRoot ".agents\skills\analyze-requirement"
        New-Item -ItemType Directory -Path $unmanagedSkillDir -Force | Out-Null
        $sentinel = Join-Path $unmanagedSkillDir "user-content.txt"
        Set-Content -LiteralPath $sentinel -Value "preserve until explicitly forced"

        $failed = $false
        try {
            & $installScript -Target Codex -Scope Project -ProjectRoot $projRoot -Overwrite
        } catch {
            $failed = $true
            Assert-True ($_.Exception.Message -match "not identified by an ai-engineering-skills receipt") "Error identifies unmanaged destination"
        }
        Assert-True $failed "Installer refused unmanaged overwrite"
        Assert-True (Test-Path -LiteralPath $sentinel) "Unmanaged content was preserved"

        & $installScript -Target Codex -Scope Project -ProjectRoot $projRoot -Overwrite -ForceOverwriteUnmanaged
        Assert-True (-not (Test-Path -LiteralPath $sentinel)) "Explicit force replaced unmanaged content"
        Assert-True (Test-Path -LiteralPath (Join-Path $projRoot ".agents\skills\.ai-engineering-skills.receipt.json")) "Forced install wrote receipt"
    }

    # Test 9: -WhatIf makes no filesystem modifications
    Invoke-TestCase "-WhatIf preview makes no filesystem changes" {
        $userHome = Join-Path $testRoot "user-whatif"
        & $installScript -Target Universal -Scope User -UserHome $userHome -WhatIf
        Assert-True (-not (Test-Path -LiteralPath $userHome)) "Target directory not created during WhatIf"
    }

    # Test 10: Direct Codex target installs only to .agents/skills
    Invoke-TestCase "Codex User target installs only to .agents/skills" {
        $userHome = Join-Path $testRoot "user-codex"
        & $installScript -Target Codex -Scope User -UserHome $userHome

        $agentsSkills = Join-Path $userHome ".agents\skills"
        Assert-Equal $expectedSkillCount (Get-ChildItem -LiteralPath $agentsSkills -Directory).Count "$expectedSkillCount skills in Codex .agents/skills"
        Assert-True (-not (Test-Path (Join-Path $userHome ".claude"))) ".claude not created for Codex target"
        Assert-True (-not (Test-Path (Join-Path $userHome ".gemini"))) ".gemini not created for Codex target"
    }

    # Test 11: Direct OpenCode target installs only to .opencode/skills
    Invoke-TestCase "OpenCode Project target installs to .opencode/skills" {
        $projRoot = Join-Path $testRoot "project-opencode"
        New-Item -ItemType Directory -Path $projRoot -Force | Out-Null
        & $installScript -Target OpenCode -Scope Project -ProjectRoot $projRoot

        $opencodeSkills = Join-Path $projRoot ".opencode\skills"
        Assert-Equal $expectedSkillCount (Get-ChildItem -LiteralPath $opencodeSkills -Directory).Count "$expectedSkillCount skills in .opencode/skills"
        Assert-True (-not (Test-Path (Join-Path $projRoot ".agents"))) ".agents not created for OpenCode target"
    }

    # Test 12: -Overwrite at User scope removes stale files
    Invoke-TestCase "Installer with -Overwrite at User scope removes stale files" {
        $userHome = Join-Path $testRoot "user-stale"
        & $installScript -Target Universal -Scope User -UserHome $userHome

        $staleFile = Join-Path $userHome ".agents\skills\analyze-requirement\stale.txt"
        Set-Content -LiteralPath $staleFile -Value "stale"
        Assert-True (Test-Path -LiteralPath $staleFile) "Stale file created at User scope"

        & $installScript -Target Universal -Scope User -UserHome $userHome -Overwrite
        Assert-True (-not (Test-Path -LiteralPath $staleFile)) "Stale file removed at User scope"
    }

    # Test 13: Missing ProjectRoot throws before making changes
    Invoke-TestCase "Installer throws when Scope=Project without ProjectRoot" {
        $failed = $false
        try {
            & $installScript -Target Codex -Scope Project
        } catch {
            $failed = $true
            Assert-True ($_.Exception.Message -match "ProjectRoot is required") "Error mentions ProjectRoot requirement"
        }
        Assert-True $failed "Installer threw for missing ProjectRoot"
    }

    # Test 14: Nonexistent ProjectRoot throws before making changes
    Invoke-TestCase "Installer throws when ProjectRoot does not exist" {
        $nonExistentRoot = Join-Path $testRoot "does-not-exist-root"
        $failed = $false
        try {
            & $installScript -Target Codex -Scope Project -ProjectRoot $nonExistentRoot
        } catch {
            $failed = $true
            Assert-True ($_.Exception.Message -match "does not exist") "Error mentions missing ProjectRoot directory"
        }
        Assert-True $failed "Installer threw for nonexistent ProjectRoot"
    }

    # Test 15: Project scope must not depend on user-home environment variables
    Invoke-TestCase "Project install works without user-home environment variables" {
        $projRoot = Join-Path $testRoot "project-no-home"
        New-Item -ItemType Directory -Path $projRoot -Force | Out-Null
        $savedUserProfileEnv = $env:USERPROFILE
        $savedHomeEnv = $env:HOME
        try {
            [Environment]::SetEnvironmentVariable("USERPROFILE", $null, "Process")
            [Environment]::SetEnvironmentVariable("HOME", $null, "Process")
            & $installScript -Target Codex -Scope Project -ProjectRoot $projRoot
        } finally {
            [Environment]::SetEnvironmentVariable("USERPROFILE", $savedUserProfileEnv, "Process")
            [Environment]::SetEnvironmentVariable("HOME", $savedHomeEnv, "Process")
        }
        Assert-Equal $expectedSkillCount (Get-ChildItem -LiteralPath (Join-Path $projRoot ".agents\skills") -Directory).Count "Project skills installed without home variables"
    }

    # Test 16: Validator reports all accumulated errors
    Invoke-TestCase "Validator reports multiple errors in one run" {
        $fixtureRoot = New-ValidationFixture "validator-multiple-errors"
        $fixtureManifestPath = Join-Path $fixtureRoot "skillset.json"
        $fixtureManifest = Get-Content -LiteralPath $fixtureManifestPath -Raw | ConvertFrom-Json
        $fixtureManifest.version = "01.0.0"
        $fixtureManifest.skills[0].category = "invalid"
        $fixtureManifest.PSObject.Properties.Remove("schemaVersion")
        [System.IO.File]::WriteAllText($fixtureManifestPath, ($fixtureManifest | ConvertTo-Json -Depth 5), [System.Text.UTF8Encoding]::new($false))

        $result = Invoke-ValidatorProcess $fixtureRoot
        Assert-Equal 1 $result.ExitCode "Invalid fixture exits non-zero"
        Assert-True ($result.Output -match "version must be valid semver") "Output contains semver error"
        Assert-True ($result.Output -match "invalid category") "Output contains category error"
        Assert-True ($result.Output -match "schemaVersion must be 2") "Output contains missing schemaVersion error"
    }

    # Test 17: Full SemVer prerelease and build metadata are accepted
    Invoke-TestCase "Validator accepts full semantic versions" {
        $fixtureRoot = New-ValidationFixture "validator-semver"
        $validVersion = "1.2.3-alpha-beta.1+build.5"
        foreach ($relativeManifest in @("skillset.json", ".codex-plugin\plugin.json", ".claude-plugin\plugin.json")) {
            $fixtureManifestPath = Join-Path $fixtureRoot $relativeManifest
            $fixtureManifest = Get-Content -LiteralPath $fixtureManifestPath -Raw | ConvertFrom-Json
            $fixtureManifest.version = $validVersion
            [System.IO.File]::WriteAllText($fixtureManifestPath, ($fixtureManifest | ConvertTo-Json -Depth 10), [System.Text.UTF8Encoding]::new($false))
        }

        $result = Invoke-ValidatorProcess $fixtureRoot
        Assert-Equal 0 $result.ExitCode "Full SemVer fixture passes"
    }

    # Test 18: Interface fields must actually be nested under interface
    Invoke-TestCase "Validator rejects misplaced OpenAI interface fields" {
        $fixtureRoot = New-ValidationFixture "validator-openai-yaml"
        $openAiPath = Join-Path $fixtureRoot "skills\analyze-requirement\agents\openai.yaml"
        Set-Content -LiteralPath $openAiPath -Encoding UTF8 -Value @(
            "interface:",
            "other:",
            '  display_name: "Wrong parent"',
            '  short_description: "Wrong parent"',
            '  default_prompt: "Use $analyze-requirement incorrectly."'
        )

        $result = Invoke-ValidatorProcess $fixtureRoot
        Assert-Equal 1 $result.ExitCode "Misplaced interface fields fail validation"
        Assert-True ($result.Output -match "Missing 'display_name'") "Output identifies missing direct interface field"
    }

    # Test 19: Stack-routing inventory cannot silently fall behind the manifest
    Invoke-TestCase "Validator detects missing stack routing" {
        $fixtureRoot = New-ValidationFixture "validator-stack-routing"
        $implementPath = Join-Path $fixtureRoot "skills\implement-change\SKILL.md"
        $implementContent = Get-Content -LiteralPath $implementPath -Raw
        $implementContent = $implementContent.Replace('`dart-engineering`', '`removed-dart-routing`')
        [System.IO.File]::WriteAllText($implementPath, $implementContent, [System.Text.UTF8Encoding]::new($false))

        $result = Invoke-ValidatorProcess $fixtureRoot
        Assert-Equal 1 $result.ExitCode "Missing stack route fails validation"
        Assert-True ($result.Output -match "does not mention stack skill 'dart-engineering'") "Output identifies missing Dart routing"
    }

    # Test 19b: The Claude Code marketplace must install the repository root as the plugin
    Invoke-TestCase "Validator rejects a marketplace that would not install the collection" {
        $fixtureRoot = New-ValidationFixture "validator-marketplace"
        $marketplacePath = Join-Path $fixtureRoot ".claude-plugin\marketplace.json"
        $marketplace = Get-Content -LiteralPath $marketplacePath -Raw | ConvertFrom-Json
        $marketplace.plugins[0].source = "./skills"
        $marketplace.plugins[0] | Add-Member -NotePropertyName version -NotePropertyValue "0.0.1"
        [System.IO.File]::WriteAllText($marketplacePath, ($marketplace | ConvertTo-Json -Depth 10), [System.Text.UTF8Encoding]::new($false))

        $result = Invoke-ValidatorProcess $fixtureRoot
        Assert-Equal 1 $result.ExitCode "Invalid marketplace fails validation"
        Assert-True ($result.Output -match "plugin source must be the repository root") "Output names the wrong source"
        Assert-True ($result.Output -match "must not set 'version'") "Output names the duplicated version"

        Remove-Item -LiteralPath $marketplacePath -Force
        $result = Invoke-ValidatorProcess $fixtureRoot
        Assert-True ($result.Output -match "Missing \.claude-plugin/marketplace\.json") "Output names the missing marketplace"
    }

    # Test 20: Managed Antigravity installs migrate from the legacy global path
    Invoke-TestCase "Installer safely migrates the legacy Antigravity global path" {
        $userHome = Join-Path $testRoot "user-antigravity-migration"
        $legacyRoot = Join-Path $userHome ".gemini\antigravity\skills"
        $legacyManagedSkill = Join-Path $legacyRoot "analyze-requirement"
        $legacyCustomSkill = Join-Path $legacyRoot "custom-unrelated-skill"
        New-Item -ItemType Directory -Path $legacyManagedSkill -Force | Out-Null
        New-Item -ItemType Directory -Path $legacyCustomSkill -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $legacyManagedSkill "stale.txt") -Value "stale"
        Set-Content -LiteralPath (Join-Path $legacyCustomSkill "keep.txt") -Value "keep"
        $legacyReceipt = [ordered]@{
            collection = "ai-engineering-skills"
            version = "0.4.0"
            target = "Antigravity"
            scope = "User"
            skills = @("analyze-requirement")
        } | ConvertTo-Json -Depth 5
        [System.IO.File]::WriteAllText((Join-Path $legacyRoot ".ai-engineering-skills.receipt.json"), $legacyReceipt, [System.Text.UTF8Encoding]::new($false))

        $failed = $false
        try {
            & $installScript -Target Antigravity -Scope User -UserHome $userHome
        } catch {
            $failed = $true
            Assert-True ($_.Exception.Message -match "legacy path") "Error explains required migration"
        }
        Assert-True $failed "Migration requires explicit overwrite"

        & $installScript -Target Antigravity -Scope User -UserHome $userHome -Overwrite
        Assert-True (Test-Path -LiteralPath (Join-Path $userHome ".gemini\config\skills\analyze-requirement\SKILL.md")) "Skill installed at current Antigravity path"
        Assert-True (-not (Test-Path -LiteralPath $legacyManagedSkill)) "Receipt-declared legacy skill removed"
        Assert-True (Test-Path -LiteralPath (Join-Path $legacyCustomSkill "keep.txt")) "Unrelated legacy skill preserved"
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $legacyRoot ".ai-engineering-skills.receipt.json"))) "Legacy receipt removed"
    }

    # Test 21: A collection receipt manages only the skills it explicitly lists
    Invoke-TestCase "Installer treats unlisted colliding skills as unmanaged" {
        $projRoot = Join-Path $testRoot "project-partial-receipt"
        $skillsRoot = Join-Path $projRoot ".agents\skills"
        $unlistedSkill = Join-Path $skillsRoot "analyze-requirement"
        New-Item -ItemType Directory -Path $unlistedSkill -Force | Out-Null
        $sentinel = Join-Path $unlistedSkill "user-content.txt"
        Set-Content -LiteralPath $sentinel -Value "not managed by receipt"
        $partialReceipt = [ordered]@{
            collection = "ai-engineering-skills"
            version = "0.4.0"
            target = "Codex"
            scope = "Project"
            skills = @("plan-change")
        } | ConvertTo-Json -Depth 5
        [System.IO.File]::WriteAllText((Join-Path $skillsRoot ".ai-engineering-skills.receipt.json"), $partialReceipt, [System.Text.UTF8Encoding]::new($false))

        $failed = $false
        try {
            & $installScript -Target Codex -Scope Project -ProjectRoot $projRoot -Overwrite
        } catch {
            $failed = $true
            Assert-True ($_.Exception.Message -match "not identified by an ai-engineering-skills receipt") "Unlisted collision is reported as unmanaged"
        }
        Assert-True $failed "Installer refused an unlisted collision"
        Assert-True (Test-Path -LiteralPath $sentinel) "Unlisted skill content was preserved"
    }

    # Test 22: A failure during commit restores every path already touched
    Invoke-TestCase "Installer rolls back an interrupted transaction" {
        $projRoot = Join-Path $testRoot "project-rollback"
        New-Item -ItemType Directory -Path $projRoot -Force | Out-Null
        & $installScript -Target Universal -Scope Project -ProjectRoot $projRoot
        $managedSkill = Join-Path $projRoot ".agents\skills\analyze-requirement"
        $sentinel = Join-Path $managedSkill "pre-transaction.txt"
        Set-Content -LiteralPath $sentinel -Value "restore me"

        $failed = $false
        try {
            & $installScript -Target Universal -Scope Project -ProjectRoot $projRoot -Overwrite -TestFailAfterOperation 1
        } catch {
            $failed = $true
            Assert-True ($_.Exception.Message -match "rolled back") "Failure reports rollback"
        }
        Assert-True $failed "Injected transaction failure was observed"
        Assert-True (Test-Path -LiteralPath $sentinel) "Original managed directory was restored"
        Assert-True (Test-Path -LiteralPath (Join-Path $projRoot ".agents\skills\.ai-engineering-skills.receipt.json")) "The receipt, not yet reached, was restored"
        Assert-Equal 0 @(Get-ChildItem -LiteralPath $projRoot -Recurse -Force | Where-Object Name -Like "*.ai-engineering-skills-backup-*").Count "No backup artifacts remain"
    }

    # Test 23: Skills dropped from the manifest are removed only when owned by the old receipt
    Invoke-TestCase "Installer removes retired receipt-managed skills" {
        $projRoot = Join-Path $testRoot "project-retired"
        New-Item -ItemType Directory -Path $projRoot -Force | Out-Null
        & $installScript -Target Codex -Scope Project -ProjectRoot $projRoot
        $skillsRoot = Join-Path $projRoot ".agents\skills"
        $retiredPath = Join-Path $skillsRoot "retired-skill"
        New-Item -ItemType Directory -Path $retiredPath -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $retiredPath "old.txt") -Value "old"
        $receiptPath = Join-Path $skillsRoot ".ai-engineering-skills.receipt.json"
        $receipt = Get-Content -LiteralPath $receiptPath -Raw | ConvertFrom-Json
        $receipt.skills = @($receipt.skills) + "retired-skill"
        [System.IO.File]::WriteAllText($receiptPath, ($receipt | ConvertTo-Json -Depth 5), [System.Text.UTF8Encoding]::new($false))

        & $installScript -Target Codex -Scope Project -ProjectRoot $projRoot -Overwrite
        Assert-True (-not (Test-Path -LiteralPath $retiredPath)) "Retired managed skill was removed"
    }

    # Test 24: Uninstall removes only receipt-owned content
    Invoke-TestCase "Uninstaller preserves unrelated project content" {
        $projRoot = Join-Path $testRoot "project-uninstall"
        New-Item -ItemType Directory -Path $projRoot -Force | Out-Null
        & $installScript -Target Universal -Scope Project -ProjectRoot $projRoot
        $custom = Join-Path $projRoot ".agents\skills\custom-local-skill"
        New-Item -ItemType Directory -Path $custom -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $custom "keep.txt") -Value "keep"

        & $uninstallScript -Target Universal -Scope Project -ProjectRoot $projRoot -Confirm:$false
        Assert-True (Test-Path -LiteralPath (Join-Path $custom "keep.txt")) "Unrelated skill is preserved"
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $projRoot ".claude\skills\analyze-requirement"))) "Managed Claude skill is removed"
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $projRoot ".agents\skills\analyze-requirement"))) "Managed canonical skill is removed"
    }

    # Test 24b: -Overwrite replaces the old nested Claude layout, even below 260 characters
    Invoke-TestCase "Installer replaces the old nested Claude Code installation" {
        $projRoot = Join-Path $testRoot "project-claude-nested"
        $nested = Join-Path $projRoot ".claude\skills\ai-engineering-skills"
        New-Item -ItemType Directory -Path (Join-Path $nested "skills\review-code") -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $nested "skills\review-code\SKILL.md") -Value "old"
        $oldReceipt = [ordered]@{ schemaVersion = 1; collection = "ai-engineering-skills"; version = "1.3.0"; skills = @("review-code") }
        [System.IO.File]::WriteAllText((Join-Path $nested ".ai-engineering-skills.receipt.json"), ($oldReceipt | ConvertTo-Json), [System.Text.UTF8Encoding]::new($false))
        # A file deep enough that its backup path passes 260 characters, as the old evals folder did.
        $longPrefix = if ([System.IO.Path]::DirectorySeparatorChar -eq '\') { '\\?\' } else { '' }
        $deepDir = $longPrefix + [System.IO.Path]::GetFullPath((Join-Path (Join-Path (Join-Path $nested "evals") ("d" * 120)) "graders"))
        [System.IO.Directory]::CreateDirectory($deepDir) | Out-Null
        [System.IO.File]::WriteAllText([System.IO.Path]::Combine($deepDir, "criteria.md"), "deep")

        $failed = $false
        try {
            & $installScript -Target Claude -Scope Project -ProjectRoot $projRoot
        } catch {
            $failed = $true
            Assert-True ($_.Exception.Message -match "old nested layout") "Error names the old nested layout"
        }
        Assert-True $failed "Installer refused to leave the old layout in place without -Overwrite"

        & $installScript -Target Claude -Scope Project -ProjectRoot $projRoot -Overwrite
        $claudeSkills = Join-Path $projRoot ".claude\skills"
        Assert-True (-not (Test-Path -LiteralPath $nested)) "Old nested installation is removed"
        Assert-True (Test-Path -LiteralPath (Join-Path $claudeSkills "review-code\SKILL.md")) "Flat skills are installed"
        Assert-Equal 0 @(Get-ChildItem -LiteralPath $claudeSkills -Force | Where-Object Name -Like "*.ai-engineering-skills-backup-*").Count "No backup is left in .claude/skills"

        & $uninstallScript -Target Claude -Scope Project -ProjectRoot $projRoot -Confirm:$false
        Assert-Equal 0 @(Get-ChildItem -LiteralPath $claudeSkills -Force).Count "Uninstall leaves .claude/skills empty"
    }

    # Test 25: WhatIf is non-mutating for uninstall
    Invoke-TestCase "Uninstaller WhatIf does not remove content" {
        $projRoot = Join-Path $testRoot "project-uninstall-whatif"
        New-Item -ItemType Directory -Path $projRoot -Force | Out-Null
        & $installScript -Target Codex -Scope Project -ProjectRoot $projRoot
        $skillPath = Join-Path $projRoot ".agents\skills\analyze-requirement"
        & $uninstallScript -Target Codex -Scope Project -ProjectRoot $projRoot -WhatIf
        Assert-True (Test-Path -LiteralPath $skillPath) "WhatIf preserved managed content"
    }

    # Test 26: Invalid receipts never authorize deletion
    Invoke-TestCase "Uninstaller refuses an invalid receipt" {
        $projRoot = Join-Path $testRoot "project-invalid-uninstall"
        $skillsRoot = Join-Path $projRoot ".agents\skills"
        $custom = Join-Path $skillsRoot "custom-local-skill"
        New-Item -ItemType Directory -Path $custom -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $skillsRoot ".ai-engineering-skills.receipt.json") -Value '{broken'
        $failed = $false
        try { & $uninstallScript -Target Codex -Scope Project -ProjectRoot $projRoot -Confirm:$false } catch { $failed = $true }
        Assert-True $failed "Malformed receipt causes a refusal"
        Assert-True (Test-Path -LiteralPath $custom) "Content remains untouched"
    }

    # Test 27: Behavioral eval fixtures are structurally valid
    Invoke-TestCase "Behavioral eval fixtures validate" {
        & $validateEvalsScript
        Assert-True ($null -eq $LASTEXITCODE -or $LASTEXITCODE -eq 0) "Eval validator exited with 0"
    }

    # Test 28: A malformed pre-existing receipt is an unmanaged collision
    Invoke-TestCase "Installer refuses to replace a malformed receipt" {
        $projRoot = Join-Path $testRoot "project-malformed-install"
        $skillsRoot = Join-Path $projRoot ".agents\skills"
        New-Item -ItemType Directory -Path $skillsRoot -Force | Out-Null
        $receiptPath = Join-Path $skillsRoot ".ai-engineering-skills.receipt.json"
        Set-Content -LiteralPath $receiptPath -Value '{broken'
        $failed = $false
        try { & $installScript -Target Codex -Scope Project -ProjectRoot $projRoot -Overwrite } catch { $failed = $true }
        Assert-True $failed "Malformed receipt requires explicit unmanaged override"
        Assert-Equal '{broken' (Get-Content -LiteralPath $receiptPath -Raw).Trim() "Malformed receipt was preserved"
    }

    # Test 29: An interrupted uninstall restores already quarantined paths
    Invoke-TestCase "Uninstaller rolls back an interrupted transaction" {
        $projRoot = Join-Path $testRoot "project-uninstall-rollback"
        New-Item -ItemType Directory -Path $projRoot -Force | Out-Null
        & $installScript -Target Codex -Scope Project -ProjectRoot $projRoot
        $skillPath = Join-Path $projRoot ".agents\skills\analyze-requirement"
        $failed = $false
        try {
            & $uninstallScript -Target Codex -Scope Project -ProjectRoot $projRoot -Confirm:$false -TestFailAfterMove 1
        } catch {
            $failed = $true
            Assert-True ($_.Exception.Message -match "rolled back") "Failure reports uninstall rollback"
        }
        Assert-True $failed "Injected uninstall failure was observed"
        Assert-True (Test-Path -LiteralPath (Join-Path $skillPath "SKILL.md")) "Quarantined skill was restored"
        Assert-True (Test-Path -LiteralPath (Join-Path $projRoot ".agents\skills\.ai-engineering-skills.receipt.json")) "Receipt remains installed"
    }

    Invoke-TestCase "Registry metadata rejects null, uppercase, and oversized tags" {
        $fixtureRoot = New-ValidationFixture "invalid-routing-metadata"
        $fixtureManifestPath = Join-Path $fixtureRoot "skillset.json"
        foreach ($badValue in @('{"tags":null}', '{"appliesTo":null}', '{"tags":["UPPERCASE"]}', '{"tags":["abcdefghijklmnopqrstuvwxyzabcdefg"]}')) {
            $fixtureManifest = Get-Content -LiteralPath (Join-Path $collectionRoot "skillset.json") -Raw | ConvertFrom-Json
            $invalid = $badValue | ConvertFrom-Json
            foreach ($property in $invalid.PSObject.Properties) {
                $fixtureManifest.skills[0] | Add-Member -MemberType NoteProperty -Name $property.Name -Value $property.Value -Force
            }
            [System.IO.File]::WriteAllText($fixtureManifestPath, ($fixtureManifest | ConvertTo-Json -Depth 10), [System.Text.UTF8Encoding]::new($false))
            $result = Invoke-ValidatorProcess $fixtureRoot
            Assert-True ($result.ExitCode -ne 0) "Invalid routing metadata is rejected: $badValue"
        }
    }

    Invoke-TestCase "Eval validator rejects a grader the eval runner cannot load" {
        $evalsCopy = Join-Path $testRoot "evals-copy"
        Copy-Item -LiteralPath (Join-Path $collectionRoot "evals") -Destination $evalsCopy -Recurse
        $validateCopy = {
            $previousErrorActionPreference = $ErrorActionPreference
            try {
                $ErrorActionPreference = "Continue"
                & $powerShellExecutable -NoProfile -File $validateEvalsScript -EvalsRoot $evalsCopy 2>&1 | Out-Null
                return $LASTEXITCODE
            } finally {
                $ErrorActionPreference = $previousErrorActionPreference
            }
        }
        Assert-Equal 0 (& $validateCopy) "An unchanged copy of the eval cases validates"
        $grader = Join-Path $evalsCopy "read-only-boundary\graders\criteria.md"
        $withoutFrontmatter = @(Get-Content -LiteralPath $grader | Select-Object -Skip 4) -join "`n"
        [System.IO.File]::WriteAllText($grader, $withoutFrontmatter, [System.Text.UTF8Encoding]::new($false))
        Assert-Equal 1 (& $validateCopy) "A grader without frontmatter fails validation"
    }

    Invoke-TestCase "Eval validator leaves the eval runner's results folder alone" {
        $evalsCopy = Join-Path $testRoot "evals-with-results"
        Copy-Item -LiteralPath (Join-Path $collectionRoot "evals") -Destination $evalsCopy -Recurse
        # Where `claude plugin eval` writes its report: beside the cases, and not a case.
        $run = Join-Path $evalsCopy "results\2026-10-12T13-56-30-356Z"
        New-Item -ItemType Directory -Path $run -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $run "report.html") -Value "<html></html>"
        $previousErrorActionPreference = $ErrorActionPreference
        try {
            $ErrorActionPreference = "Continue"
            & $powerShellExecutable -NoProfile -File $validateEvalsScript -EvalsRoot $evalsCopy 2>&1 | Out-Null
            $exitCode = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = $previousErrorActionPreference
        }
        Assert-Equal 0 $exitCode "Eval cases with a results folder beside them validate"
    }

    Invoke-TestCase "Eval runner hands its settings to the eval command" {
        # A stand-in for the CLI, found before any installed one: it prints what it is given.
        function claude {
            "eval command: $($args -join ' ')"
            $global:LASTEXITCODE = 0
        }
        $given = { param($Output) @($Output | Where-Object { "$_".StartsWith("eval command: ") })[0] }

        $defaults = & $given (& $runEvalsScript 3>$null)
        Assert-True ($defaults -match " plugin eval ") "The eval command is called: $defaults"
        Assert-True ($defaults -match " --runs 3( |$)") "Three runs per case unless told otherwise: $defaults"
        Assert-True ($defaults -match " --threshold 0\.6( |$)") "Two runs of three pass a case: $defaults"
        Assert-True ($defaults -notmatch "--judge-model") "The judge stays the CLI's own unless one is named"
        Assert-True ($defaults -notmatch "--case") "Every case runs unless some are named"
        Assert-True ($defaults -notmatch "--eval-dir") "The cases that should open a skill run unless told otherwise: $defaults"
        Assert-True ($defaults -notmatch "--ablation") "The CLI keeps its own ablation for those cases: $defaults"

        $notOpen = & $given (& $runEvalsScript -Expect not-open -Runs 1 3>$null)
        Assert-True ($notOpen -match " --eval-dir evals-not-open( |$)") "The should-not-open cases have their own folder: $notOpen"
        Assert-True ($notOpen -match " --ablation none( |$)") "A run without the collection cannot open a skill, so it is skipped: $notOpen"
        Assert-True ($notOpen -match " --runs 1( |$)") "The number of runs is passed on: $notOpen"

        $chosen = & $given (& $runEvalsScript -Runs 5 -JudgeModel sonnet -Case "read-only-*" 3>$null)
        Assert-True ($chosen -match " --runs 5( |$)") "The number of runs is passed on: $chosen"
        Assert-True ($chosen -match " --judge-model sonnet( |$)") "The judge model is passed on: $chosen"
        Assert-True ($chosen -match " --case read-only-\*( |$)") "The case filter is passed on: $chosen"
    }

    Invoke-TestCase "Eval run comparison lists a regression first and fails" {
        $baseline = New-EvalRunFixture "compare-regress-base" @{
            "alpha-case" = @{ With = @($true, $true, $true); Without = @($false, $false, $false) }
            "beta-case" = @{ With = @($true, $true, $false); Without = @($false, $false, $false) }
            "gamma-case" = @{ With = @($true, $true, $true); Without = @($true, $true, $true) }
        }
        $candidate = New-EvalRunFixture "compare-regress-cand" @{
            "alpha-case" = @{ With = @($true, $true, $true); Without = @($false, $false, $false) }
            "beta-case" = @{ With = @($true, $false, $false); Without = @($false, $false, $false) }
            "gamma-case" = @{ With = @($true, $true, $false); Without = @($true, $true, $true) }
        } -RunCostUsd 0.25
        $result = Invoke-CompareProcess @("-Baseline", $baseline, "-Candidate", $candidate)
        Assert-Equal 1 $result.ExitCode "A pass that turned into a fail exits 1: $($result.Output)"
        $rows = @($result.Output -split "`r?`n" | Where-Object { $_ -match "-case" })
        Assert-True ($rows[0] -match "^regressed\s+beta-case\s") "The regression comes first: $($rows -join ' | ')"
        Assert-True ($rows[0] -match "67% -> 33%") "The pass rate change is shown: $($rows[0])"
        Assert-True ($rows[0] -match "\+\`$0\.9") "The cost change is shown: $($rows[0])"
        Assert-True ($rows[1] -match "^worse\s+gamma-case\s") "A drop that still passes comes next: $($rows[1])"
        Assert-True ($rows[2] -match "^same\s+alpha-case\s") "An unchanged case comes last: $($rows[2])"
        Assert-True ($result.Output -match "1 regressed") "The summary counts the regression: $($result.Output)"
    }

    Invoke-TestCase "Eval run comparison passes when no case regressed" {
        $baseline = New-EvalRunFixture "compare-fixed-base" @{
            "alpha-case" = @{ With = @($true, $false, $false); Without = @($false, $false, $false) }
            "beta-case" = @{ With = @($true, $true, $true); Without = @($false, $false, $false) }
        }
        $candidate = New-EvalRunFixture "compare-fixed-cand" @{
            "alpha-case" = @{ With = @($true, $true, $false); Without = @($false, $false, $false) }
            "delta-case" = @{ With = @($false); Without = @($false) }
        }
        $result = Invoke-CompareProcess @("-Baseline", (Join-Path $baseline "aggregate-result.json"), "-Candidate", $candidate)
        Assert-Equal 0 $result.ExitCode "A fixed case and a case missing from one run do not fail: $($result.Output)"
        Assert-True ($result.Output -match "(?m)^fixed\s+alpha-case\s+33% -> 67%") "A fail that turned into a pass is shown: $($result.Output)"
        Assert-True ($result.Output -match "(?m)^baseline-only\s+beta-case") "A case only the baseline ran is listed: $($result.Output)"
        Assert-True ($result.Output -match "(?m)^candidate-only\s+delta-case") "A case only the candidate ran is listed: $($result.Output)"
    }

    Invoke-TestCase "Eval run comparison judges both runs on one threshold" {
        # The runner's -Threshold 0 lets every case pass; the comparison applies its own threshold.
        $baseline = New-EvalRunFixture "compare-threshold-base" @{
            "alpha-case" = @{ With = @($true, $true, $true); Without = @($false, $false, $false) }
        } -Threshold 0
        $candidate = New-EvalRunFixture "compare-threshold-cand" @{
            "alpha-case" = @{ With = @($true, $false, $false); Without = @($false, $false, $false) }
        } -Threshold 0
        $default = Invoke-CompareProcess @("-Baseline", $baseline, "-Candidate", $candidate)
        Assert-Equal 1 $default.ExitCode "One run of three does not reach the default threshold: $($default.Output)"
        $lenient = Invoke-CompareProcess @("-Baseline", $baseline, "-Candidate", $candidate, "-Threshold", "0.3")
        Assert-Equal 0 $lenient.ExitCode "A lower threshold lets the case pass: $($lenient.Output)"
        Assert-True ($lenient.Output -match "(?m)^worse\s+alpha-case") "The drop is still reported: $($lenient.Output)"
    }

    Invoke-TestCase "Eval run comparison writes JSON and Markdown" {
        $baseline = New-EvalRunFixture "compare-format-base" @{
            "alpha-case" = @{ With = @($true, $true, $true); Without = @($false, $false, $false) }
        }
        $candidate = New-EvalRunFixture "compare-format-cand" @{
            "alpha-case" = @{ With = @($false, $false, $true); Without = @($false, $true, $false) }
        }
        $json = Invoke-CompareProcess @("-Baseline", $baseline, "-Candidate", $candidate, "-Format", "Json")
        Assert-Equal 1 $json.ExitCode "JSON output keeps the exit code"
        $report = $json.Output | ConvertFrom-Json
        Assert-Equal 1 $report.regressions "The JSON counts the regression"
        Assert-Equal "regressed" $report.cases[0].status "The JSON case carries its status"
        Assert-Equal 1 $report.cases[0].with.baseline "The JSON keeps the baseline pass rate"
        Assert-True ([Math]::Abs($report.cases[0].with.delta + (2 / 3)) -lt 0.001) "The JSON keeps the pass rate change"
        Assert-True ([Math]::Abs($report.cases[0].without.candidate - (1 / 3)) -lt 0.001) "The JSON keeps the run without the collection"
        Assert-Equal 3 $report.cases[0].runs.candidate "The JSON counts the runs"

        $markdown = Invoke-CompareProcess @("-Baseline", $baseline, "-Candidate", $candidate, "-Format", "Markdown")
        Assert-Equal 1 $markdown.ExitCode "Markdown output keeps the exit code"
        Assert-True ($markdown.Output -match "(?m)^\| Status \| Case \|") "Markdown has a table header: $($markdown.Output)"
        Assert-True ($markdown.Output -match "(?m)^\| regressed \| ``alpha-case`` \| 100% -> 33% \|") "Markdown has the case row: $($markdown.Output)"
    }

    Invoke-TestCase "Eval run comparison refuses a missing or foreign result" {
        $baseline = New-EvalRunFixture "compare-input-base" @{
            "alpha-case" = @{ With = @($true); Without = @($false) }
        }
        $missing = Invoke-CompareProcess @("-Baseline", $baseline, "-Candidate", (Join-Path $testRoot "no-such-run"))
        Assert-Equal 2 $missing.ExitCode "A missing run exits 2: $($missing.Output)"
        $foreignFolder = Join-Path $testRoot "compare-input-foreign"
        New-Item -ItemType Directory -Path $foreignFolder -Force | Out-Null
        '{"schemaVersion": 2, "cases": []}' | Set-Content -LiteralPath (Join-Path $foreignFolder "aggregate-result.json")
        $foreign = Invoke-CompareProcess @("-Baseline", $baseline, "-Candidate", $foreignFolder)
        Assert-Equal 2 $foreign.ExitCode "An unknown schema version exits 2: $($foreign.Output)"
        Assert-True ($foreign.Output -match "schemaVersion") "The message names the schema version: $($foreign.Output)"
    }

    Invoke-TestCase "Eval validator checks the should-not-open cases" {
        $copyRoot = Join-Path $testRoot "not-open-copy"
        New-Item -ItemType Directory -Path $copyRoot -Force | Out-Null
        $evalsCopy = Join-Path $copyRoot "evals"
        $notOpenCopy = Join-Path $copyRoot "evals-not-open"
        Copy-Item -LiteralPath (Join-Path $collectionRoot "evals") -Destination $evalsCopy -Recurse
        Copy-Item -LiteralPath (Join-Path $collectionRoot "evals-not-open") -Destination $notOpenCopy -Recurse
        $validateCopy = {
            $result = Invoke-ScriptProcess $validateEvalsScript @("-EvalsRoot", $evalsCopy, "-NotOpenRoot", $notOpenCopy)
            return $result
        }
        $unchanged = & $validateCopy
        Assert-Equal 0 $unchanged.ExitCode "An unchanged copy validates: $($unchanged.Output)"
        Assert-True ($unchanged.Output -match "should-not-open") "The should-not-open cases are counted: $($unchanged.Output)"

        $cases = @(Get-ChildItem -LiteralPath $notOpenCopy -Directory | Where-Object { $_.Name -ne "results" })
        $firstGrader = @(Get-ChildItem -LiteralPath (Join-Path $cases[0].FullName "graders") -Filter "*.md")[0].FullName
        $original = [System.IO.File]::ReadAllText($firstGrader)
        $write = { param($Text) [System.IO.File]::WriteAllText($firstGrader, $Text, [System.Text.UTF8Encoding]::new($false)) }

        & $write ($original -replace "(?m)^max: 0\r?\n", "")
        $noMax = & $validateCopy
        Assert-Equal 1 $noMax.ExitCode "A should-not-open check must allow no call: $($noMax.Output)"
        Assert-True ($noMax.Output -match "max: 0") "The message names the missing limit: $($noMax.Output)"

        & $write ($original -replace "\)\?[a-z0-9-]+`"'", ")?no-such-skill`"'")
        $unknown = & $validateCopy
        Assert-Equal 1 $unknown.ExitCode "A check must name a skill of the collection: $($unknown.Output)"
        Assert-True ($unknown.Output -match "no-such-skill") "The message names the unknown skill: $($unknown.Output)"

        & $write ($original -replace "input_match: .*", "input_match: review")
        $loose = & $validateCopy
        Assert-Equal 1 $loose.ExitCode "A loose pattern that could match any skill is rejected: $($loose.Output)"

        & $write $original
        $skill = ([regex]::Match($original, '\)\?([a-z0-9-]+)"''')).Groups[1].Value
        $sameSkill = @($cases | Where-Object {
                @(Get-ChildItem -LiteralPath (Join-Path $_.FullName "graders") -Filter "*.md" | Where-Object {
                        (Get-Content -LiteralPath $_.FullName -Raw) -match "\)\?$([regex]::Escape($skill))`"'"
                    }).Count -gt 0
            })
        Remove-Item -LiteralPath $sameSkill[0].FullName -Recurse -Force
        $short = & $validateCopy
        Assert-Equal 1 $short.ExitCode "Every skill needs three should-not-open cases: $($short.Output)"
        Assert-True ($short.Output -match [regex]::Escape($skill)) "The message names the skill: $($short.Output)"
    }

    Invoke-TestCase "Skill trigger report gives the hit rate and false-positive rate per skill" {
        $open = New-TriggerRunFixture "trigger-open" @{
            "review-handler" = @{ Skill = "review-code"; Expect = "open"; Opened = @($true, $true, $false) }
        } -Ablation "with-without"
        $notOpen = New-TriggerRunFixture "trigger-not-open" @{
            "not-open-review-code-casual" = @{ Skill = "review-code"; Expect = "not-open"; Opened = @($false) }
            "not-open-review-code-similar-task" = @{ Skill = "review-code"; Expect = "not-open"; Opened = @($true) }
            "not-open-review-code-vietnamese" = @{ Skill = "review-code"; Expect = "not-open"; Opened = @($false) }
            "not-open-test-change-casual" = @{ Skill = "test-change"; Expect = "not-open"; Opened = @($false, $null) }
        }
        $result = Invoke-ScriptProcess $triggerReportScript @($open, $notOpen)
        Assert-Equal 0 $result.ExitCode "The report reads both runs: $($result.Output)"
        $review = @($result.Output -split "`r?`n" | Where-Object { $_ -match "^review-code\s" })[0]
        Assert-True ($review -match "67% \(2/3\)\s+33% \(1/3\)\s+0$") "Hit rate, false-positive rate and errors for review-code: $review"
        $test = @($result.Output -split "`r?`n" | Where-Object { $_ -match "^test-change\s" })[0]
        Assert-True ($test -match "^test-change\s+-\s+0% \(0/1\)\s+1$") "A run that ended in an error counts as neither: $test"
        Assert-True ($result.Output -match "review-code opened on not-open-review-code-similar-task \(1/1\)") "The cases where a skill fired are listed: $($result.Output)"
    }

    Invoke-TestCase "Skill trigger report writes JSON and Markdown and refuses a foreign result" {
        $notOpen = New-TriggerRunFixture "trigger-format" @{
            "not-open-debug-issue-casual" = @{ Skill = "debug-issue"; Expect = "not-open"; Opened = @($true, $false) }
        }
        $json = Invoke-ScriptProcess $triggerReportScript @($notOpen, "-Format", "Json")
        Assert-Equal 0 $json.ExitCode "JSON output exits 0: $($json.Output)"
        $report = $json.Output | ConvertFrom-Json
        $row = @($report.skills | Where-Object { $_.skill -eq "debug-issue" })[0]
        Assert-Equal 2 $row.falsePositive.runs "The JSON counts the runs"
        Assert-Equal 1 $row.falsePositive.opened "The JSON counts the runs that opened the skill"
        Assert-Equal 0.5 $row.falsePositive.rate "The JSON gives the false-positive rate"
        Assert-Equal $null $row.hit.rate "No hit rate without a case that should open the skill"
        Assert-Equal "not-open-debug-issue-casual" @($row.firedOn)[0].case "The JSON lists where it fired"

        $markdown = Invoke-ScriptProcess $triggerReportScript @($notOpen, "-Format", "Markdown")
        Assert-True ($markdown.Output -match "(?m)^\| Skill \| Hit rate \| False positives \| Errored runs \|") "Markdown has a table header: $($markdown.Output)"
        Assert-True ($markdown.Output -match "(?m)^\| ``debug-issue`` \| - \| 50% \(1/2\) \| 0 \|") "Markdown has the skill row: $($markdown.Output)"

        $missing = Invoke-ScriptProcess $triggerReportScript @((Join-Path $testRoot "no-such-run"))
        Assert-Equal 2 $missing.ExitCode "A missing run exits 2: $($missing.Output)"
        $foreignFolder = Join-Path $testRoot "trigger-foreign"
        New-Item -ItemType Directory -Path $foreignFolder -Force | Out-Null
        '{"schemaVersion": 2, "cases": []}' | Set-Content -LiteralPath (Join-Path $foreignFolder "aggregate-result.json")
        $foreign = Invoke-ScriptProcess $triggerReportScript @($foreignFolder)
        Assert-Equal 2 $foreign.ExitCode "An unknown schema version exits 2: $($foreign.Output)"
    }

    Invoke-TestCase "Cursor rules generator writes one rule per skill from its SKILL.md" {
        $fixture = New-CursorRulesFixture "cursor-generate"
        $result = Invoke-ScriptProcess (Join-Path $fixture "scripts\build-cursor-rules.ps1") @()
        Assert-Equal 0 $result.ExitCode "The generator exits 0: $($result.Output)"
        $rulesDir = Join-Path $fixture ".cursor\rules"
        $rules = @(Get-ChildItem -LiteralPath $rulesDir -Filter "*.mdc" -File)
        Assert-Equal $expectedSkillCount $rules.Count "One rule per skill in skillset.json"
        foreach ($skill in @($manifest.skills)) {
            $rulePath = Join-Path $rulesDir "$($skill.name).mdc"
            Assert-True (Test-Path -LiteralPath $rulePath -PathType Leaf) "A rule exists for $($skill.name)"
            $skillText = [System.IO.File]::ReadAllText((Join-Path $fixture "skills\$($skill.name)\SKILL.md"))
            $description = [regex]::Match($skillText, '(?m)^description:[ \t]*(.*?)\r?$').Groups[1].Value
            $bytes = [System.IO.File]::ReadAllBytes($rulePath)
            Assert-True (-not ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB)) "$($skill.name).mdc has no byte order mark"
            $ruleText = [System.Text.Encoding]::UTF8.GetString($bytes)
            Assert-True (-not $ruleText.Contains("`r")) "$($skill.name).mdc uses LF line endings"
            # Cursor splits the globs line on commas, so a stack skill's appliesTo patterns are joined
            # with commas and no spaces; a workflow skill has no appliesTo and keeps empty globs.
            $appliesTo = $skill.PSObject.Properties["appliesTo"]
            $globsLine = if ($null -eq $appliesTo) { "globs:" } else { "globs: " + (@($appliesTo.Value) -join ",") }
            if ($skill.category -eq "workflow") { Assert-Equal "globs:" $globsLine "$($skill.name) is a workflow skill without appliesTo" }
            $expectedHead = "---`ndescription: $description`n$globsLine`nalwaysApply: false`n---`n"
            Assert-True $ruleText.StartsWith($expectedHead) "$($skill.name).mdc starts with the Cursor frontmatter: $($ruleText.Substring(0, [Math]::Min(300, $ruleText.Length)))"
            $title = [regex]::Match($skillText, '(?m)^# .+$').Value
            Assert-True ($ruleText.Contains("`n$title`n")) "$($skill.name).mdc carries the SKILL.md body"
            Assert-True ($ruleText.EndsWith("`n") -and -not $ruleText.EndsWith("`n`n")) "$($skill.name).mdc ends with one newline"
            Assert-True ($ruleText -notmatch '(?m)^name:') "$($skill.name).mdc drops the skill-only name field"
        }
        $go = [System.IO.File]::ReadAllText((Join-Path $rulesDir "go-engineering.mdc"))
        Assert-True ($go -match '(?m)^globs: \*\*/\*\.go,\*\*/go\.mod$') "go-engineering gets its appliesTo as Cursor globs: $go"
        $plan = [System.IO.File]::ReadAllText((Join-Path $rulesDir "plan-change.mdc"))
        Assert-True ($plan -match '(?m)^globs:$') "plan-change keeps empty globs"
        $dotnet = [System.IO.File]::ReadAllText((Join-Path $rulesDir "dotnet-engineering.mdc"))
        Assert-True ($dotnet -match '(?m)^description: Implement, debug, review, refactor, and test C# or \.NET') "A description with # is copied as written"
    }

    Invoke-TestCase "Cursor rules include a skill's linked reference files" {
        $fixture = New-CursorRulesFixture "cursor-references"
        $result = Invoke-ScriptProcess (Join-Path $fixture "scripts\build-cursor-rules.ps1") @()
        Assert-Equal 0 $result.ExitCode "The generator exits 0: $($result.Output)"
        $rule = [System.IO.File]::ReadAllText((Join-Path $fixture ".cursor\rules\database-engineering.mdc"))
        Assert-True ($rule -notmatch '\]\(references/') "No link points at a file the rules folder does not have"
        Assert-True ($rule.Contains("## Reference: references/postgresql.md")) "The reference is included under its own heading"
        Assert-True ($rule.Contains("# PostgreSQL Guidance")) "The reference text is included"
        Assert-True ($rule.Contains('read the reference "references/postgresql.md" below')) "The link points at the included text"

        $skillPath = Join-Path $fixture "skills\go-engineering\SKILL.md"
        $text = [System.IO.File]::ReadAllText($skillPath) + "`nSee [the notes](references/missing.md).`n"
        [System.IO.File]::WriteAllText($skillPath, $text)
        $broken = Invoke-ScriptProcess (Join-Path $fixture "scripts\build-cursor-rules.ps1") @()
        Assert-Equal 2 $broken.ExitCode "A link to a missing file exits 2: $($broken.Output)"
        Assert-True ($broken.Output -match "references/missing\.md") "The error names the missing file: $($broken.Output)"
    }

    Invoke-TestCase "Cursor rules -Check fails when a rule is stale, missing, or extra" {
        $fixture = New-CursorRulesFixture "cursor-check"
        $generator = Join-Path $fixture "scripts\build-cursor-rules.ps1"
        $rulesDir = Join-Path $fixture ".cursor\rules"
        $missingBefore = Invoke-ScriptProcess $generator @("-Check")
        Assert-Equal 1 $missingBefore.ExitCode "-Check fails before any rule is written: $($missingBefore.Output)"
        Assert-True (-not (Test-Path -LiteralPath $rulesDir)) "-Check writes nothing"

        Invoke-ScriptProcess $generator @() | Out-Null
        $fresh = Invoke-ScriptProcess $generator @("-Check")
        Assert-Equal 0 $fresh.ExitCode "-Check passes right after generating: $($fresh.Output)"

        $skillPath = Join-Path $fixture "skills\debug-issue\SKILL.md"
        [System.IO.File]::WriteAllText($skillPath, [System.IO.File]::ReadAllText($skillPath) + "`n- A new rule.`n")
        $rulePath = Join-Path $rulesDir "debug-issue.mdc"
        $before = [System.IO.File]::ReadAllText($rulePath)
        $stale = Invoke-ScriptProcess $generator @("-Check")
        Assert-Equal 1 $stale.ExitCode "-Check fails after a SKILL.md edit: $($stale.Output)"
        Assert-True ($stale.Output -match "debug-issue\.mdc") "-Check names the stale rule: $($stale.Output)"
        Assert-Equal $before ([System.IO.File]::ReadAllText($rulePath)) "-Check leaves the stale rule as it was"

        Invoke-ScriptProcess $generator @() | Out-Null
        Remove-Item -LiteralPath (Join-Path $rulesDir "plan-change.mdc")
        $missing = Invoke-ScriptProcess $generator @("-Check")
        Assert-Equal 1 $missing.ExitCode "-Check fails when a rule is missing: $($missing.Output)"
        Assert-True ($missing.Output -match "plan-change\.mdc") "-Check names the missing rule: $($missing.Output)"

        Invoke-ScriptProcess $generator @() | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $rulesDir "retired-skill.mdc"), "---`n---`n")
        $extra = Invoke-ScriptProcess $generator @("-Check")
        Assert-Equal 1 $extra.ExitCode "-Check fails on a rule for a skill not in skillset.json: $($extra.Output)"
        Assert-True ($extra.Output -match "retired-skill\.mdc") "-Check names the extra rule: $($extra.Output)"

        Invoke-ScriptProcess $generator @() | Out-Null
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $rulesDir "retired-skill.mdc"))) "The generator removes a rule for a skill not in skillset.json"
        $crlfPath = Join-Path $rulesDir "review-code.mdc"
        [System.IO.File]::WriteAllText($crlfPath, ([System.IO.File]::ReadAllText($crlfPath) -replace "`n", "`r`n"))
        $crlf = Invoke-ScriptProcess $generator @("-Check")
        Assert-Equal 0 $crlf.ExitCode "-Check accepts a checkout with CRLF line endings: $($crlf.Output)"
    }

    Invoke-TestCase "Cursor rules take their globs from appliesTo in skillset.json" {
        $fixture = New-CursorRulesFixture "cursor-globs"
        $generator = Join-Path $fixture "scripts\build-cursor-rules.ps1"
        $skillsetPath = Join-Path $fixture "skillset.json"
        $original = [System.IO.File]::ReadAllText($skillsetPath)
        Invoke-ScriptProcess $generator @() | Out-Null

        # A skill with one appliesTo pattern gets exactly that one glob.
        $fixtureManifest = $original | ConvertFrom-Json
        @($fixtureManifest.skills | Where-Object { $_.name -eq "go-engineering" })[0].appliesTo = @("**/*.go")
        [System.IO.File]::WriteAllText($skillsetPath, ($fixtureManifest | ConvertTo-Json -Depth 10))
        $stale = Invoke-ScriptProcess $generator @("-Check")
        Assert-Equal 1 $stale.ExitCode "-Check fails after an appliesTo edit: $($stale.Output)"
        Assert-True ($stale.Output -match "go-engineering\.mdc is stale") "-Check names the rule: $($stale.Output)"
        $written = Invoke-ScriptProcess $generator @()
        Assert-Equal 0 $written.ExitCode "The generator exits 0: $($written.Output)"
        $go = [System.IO.File]::ReadAllText((Join-Path $fixture ".cursor\rules\go-engineering.mdc"))
        Assert-True ($go -match '(?m)^globs: \*\*/\*\.go$') "A single pattern is written as one glob: $go"

        # Cursor cannot escape a comma inside a glob, so such a pattern is refused, not split.
        @($fixtureManifest.skills | Where-Object { $_.name -eq "go-engineering" })[0].appliesTo = @("**/*.{go,mod}")
        [System.IO.File]::WriteAllText($skillsetPath, ($fixtureManifest | ConvertTo-Json -Depth 10))
        $comma = Invoke-ScriptProcess $generator @()
        Assert-Equal 2 $comma.ExitCode "A pattern with a comma exits 2: $($comma.Output)"
        Assert-True ($comma.Output -match [regex]::Escape("**/*.{go,mod}")) "The error names the pattern: $($comma.Output)"
    }

    Invoke-TestCase "Committed Cursor rules match the skills" {
        $committed = Invoke-ScriptProcess $cursorRulesScript @("-Check")
        Assert-Equal 0 $committed.ExitCode "Run scripts/build-cursor-rules.ps1 and commit .cursor/rules: $($committed.Output)"
    }

    # plugin/ is the folder submitted to the Claude plugin directory. From an organization that is not
    # Verified the directory takes only Markdown, text, JSON, YAML and images there, and refuses text
    # with install steps, commands, package manager names, variables or web addresses.
    $pluginDir = Join-Path $collectionRoot "plugin"

    Invoke-TestCase "Committed directory plugin matches the skills and the manifest" {
        $committed = Invoke-ScriptProcess $directoryPluginScript @("-Check")
        Assert-Equal 0 $committed.ExitCode "Run scripts/build-directory-plugin.ps1 and commit plugin/: $($committed.Output)"
        $skillset = Get-Content -Raw -LiteralPath (Join-Path $collectionRoot "skillset.json") | ConvertFrom-Json
        foreach ($skill in $skillset.skills) {
            Assert-True (Test-Path -LiteralPath (Join-Path $pluginDir "skills\$($skill.name)\SKILL.md")) "plugin/ has $($skill.name)"
        }
        $agentDirs = @(Get-ChildItem -LiteralPath (Join-Path $pluginDir "skills") -Recurse -Directory | Where-Object { $_.Name -eq "agents" })
        Assert-Equal 0 $agentDirs.Count "plugin/ leaves out the Codex agents/ files"
        Assert-True (Test-Path -LiteralPath (Join-Path $pluginDir ".claude-plugin\icon.png")) "plugin/ has .claude-plugin/icon.png"
        # The directory refuses "ai-engineering-skills" as too close to another plugin's name, so the
        # directory copy has its own name; everything else in the manifest is the root manifest's.
        $copy = Get-Content -Raw -LiteralPath (Join-Path $pluginDir ".claude-plugin\plugin.json") | ConvertFrom-Json
        $root = Get-Content -Raw -LiteralPath (Join-Path $collectionRoot ".claude-plugin\plugin.json") | ConvertFrom-Json
        Assert-Equal "polyglot-workflows" $copy.name "The directory copy is named polyglot-workflows"
        Assert-Equal $root.version $copy.version "The directory copy has the root version"
        Assert-Equal $root.description $copy.description "The directory copy has the root description"
        Assert-True (Test-Path -LiteralPath (Join-Path $pluginDir "README.md")) "plugin/ has README.md"
    }

    # plugin-preserve-comments/ is a second plugin for the same directory, with that one skill.
    $commentsPluginDir = Join-Path $collectionRoot "plugin-preserve-comments"

    Invoke-TestCase "The preserve-comments directory plugin holds that one skill, unchanged" {
        $skills = @(Get-ChildItem -LiteralPath (Join-Path $commentsPluginDir "skills") -Directory)
        Assert-Equal 1 $skills.Count "plugin-preserve-comments/ has one skill"
        $copyText = [System.IO.File]::ReadAllText((Join-Path $commentsPluginDir "skills\preserve-comments\SKILL.md"))
        $sourceText = [System.IO.File]::ReadAllText((Join-Path $collectionRoot "skills\preserve-comments\SKILL.md"))
        Assert-True ($copyText -ceq $sourceText) "The skill is the one in skills/, byte for byte"
        $copy = Get-Content -Raw -LiteralPath (Join-Path $commentsPluginDir ".claude-plugin\plugin.json") | ConvertFrom-Json
        $root = Get-Content -Raw -LiteralPath (Join-Path $collectionRoot ".claude-plugin\plugin.json") | ConvertFrom-Json
        Assert-Equal "preserve-comments" $copy.name "The plugin is named preserve-comments"
        Assert-Equal $root.version $copy.version "The plugin has the root version"
        Assert-True ($copy.description -match "comments") "The description says what this plugin does: $($copy.description)"
        Assert-True ($copy.keywords -notcontains "polyglot") "The keywords are this plugin's own"
        Assert-True (Test-Path -LiteralPath (Join-Path $commentsPluginDir ".claude-plugin\icon.png")) "plugin-preserve-comments/ has .claude-plugin/icon.png"
        # The directory warns about a README of fewer than 40 words.
        $words = @([System.IO.File]::ReadAllText((Join-Path $commentsPluginDir "README.md")) -split '\s+' | Where-Object { $_ })
        Assert-True ($words.Count -ge 40) "README.md has at least 40 words, found $($words.Count)"
    }

    Invoke-TestCase "Directory plugin -Check fails on a stale copy" {
        $fixture = Join-Path $testRoot "directory-plugin"
        New-Item -ItemType Directory -Path $fixture -Force | Out-Null
        foreach ($relativePath in @("skills", "scripts", "skillset.json", ".claude-plugin", "plugin", "plugin-preserve-comments")) {
            Copy-Item -LiteralPath (Join-Path $collectionRoot $relativePath) -Destination $fixture -Recurse -Force
        }
        $generator = Join-Path $fixture "scripts\build-directory-plugin.ps1"
        Add-Content -LiteralPath (Join-Path $fixture "skills\review-code\SKILL.md") -Value "One more line."
        $stale = Invoke-ScriptProcess $generator @("-Check")
        Assert-Equal 1 $stale.ExitCode "-Check fails when a skill changed: $($stale.Output)"
        Assert-True ($stale.Output -match "review-code") "-Check names the stale skill: $($stale.Output)"
        Invoke-ScriptProcess $generator @() | Out-Null
        $fresh = Invoke-ScriptProcess $generator @("-Check")
        Assert-Equal 0 $fresh.ExitCode "-Check passes after a rebuild: $($fresh.Output)"
        Add-Content -LiteralPath (Join-Path $fixture "skills\preserve-comments\SKILL.md") -Value "One more line."
        $both = Invoke-ScriptProcess $generator @("-Check")
        Assert-Equal 1 $both.ExitCode "-Check fails when the shared skill changed: $($both.Output)"
        Assert-True ($both.Output -match "plugin/skills/preserve-comments") "-Check names the copy in plugin/: $($both.Output)"
        Assert-True ($both.Output -match "plugin-preserve-comments/skills") "-Check names the copy in the second plugin: $($both.Output)"
    }

    Invoke-TestCase "Directory plugin holds only accepted file types and no refused text" {
        $allowed = @(".md", ".txt", ".json", ".yaml", ".yml", ".png", ".jpg", ".jpeg", ".gif", ".webp")
        $refused = '(?i)\binstall|\b(pom\.xml|npm|npx|pnpm|yarn|brew|pip|winget|choco|scoop|curl|wget|maven|mvn|gradle|nuget|cargo|gem|composer|poetry|conda|apt-get)\b|\bdotnet (restore|add|tool)\b|https?://|www\.|\b[\w-]+\.(com|dev|io|org|ai|net|app)\b|\S+@\S+\.\w+|\$\{|\$[A-Za-z_]{2,}|\.mcp\.json|settings(\.local)?\.json|CLAUDE\.md|AGENTS\.md|\b(SessionStart|PreToolUse|PostToolUse|UserPromptSubmit)\b|\b(JDK|toolchain|build tools?|build plugins?)\b|&#\d+;'
        foreach ($file in Get-ChildItem -LiteralPath $pluginDir, $commentsPluginDir -Recurse -File -Force) {
            $relative = $file.FullName.Substring($collectionRoot.Length + 1)
            $ext = $file.Extension.ToLowerInvariant()
            Assert-True ($allowed -contains $ext) "$relative is a type the directory accepts"
            if (@(".md", ".txt", ".json", ".yaml", ".yml") -notcontains $ext) { continue }
            $text = [System.IO.File]::ReadAllText($file.FullName)
            Assert-True (-not $text.StartsWith("#!")) "$relative does not start with #!"
            if ($ext -eq ".json") {
                # Links may stay in the manifest's link fields.
                $text = ($text -split "`n" | Where-Object { $_ -notmatch '^\s*"(homepage|repository|url)"\s*:' }) -join "`n"
            }
            # A technology name, not a web address.
            $text = $text -replace 'ASP\.NET', 'ASP-NET'
            $hit = [regex]::Match($text, $refused)
            Assert-True (-not $hit.Success) "$relative holds refused text '$($hit.Value)'"
        }
    }

    Write-Host "`nAll $passCount/$testCount tests passed successfully!" -ForegroundColor Green
}
finally {
    Remove-Item -LiteralPath $testRoot -Recurse -Force -ErrorAction SilentlyContinue
}

# Negative fixtures intentionally fail native child processes; their exit code is not the suite result.
exit 0
