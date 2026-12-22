#!/usr/bin/env pwsh
# Self-test of the plan gates that read as results (#483): `tests` (the newest full test run passed on the current files, with
# the gate's minCoverage) and `runner:<name>` (that runner passed in its last run), and `test-framework`, which only wants one
# set up. First from made-up history lines in a small git repository, then with real runs of a copy of examples/gdscript: a
# failing GUT test leaves the gates open with the reason, a green full run closes them, an edit opens tests again. -NoGodot
# leaves the real runs out. Needs git, and Godot (GODOT_BIN, or the kit installs it) for the real runs.
param([switch]$NoGodot)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$ci = Join-Path $root 'ci/godot/hyperdot.ps1'
$failed = 0
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $script:failed++ }
}
foreach ($lib in 'Common', 'WorkingTree', 'Detect', 'Report', 'Assets', 'Palette', 'Status', 'Plan', 'Content') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
$work = Join-Path ([System.IO.Path]::GetTempPath()) "plan-gates-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
try {
    # 1. Made-up history.
    $dir = Join-Path $work 'made-up'
    New-Item -ItemType Directory -Force (Join-Path $dir '.godot'), (Join-Path $dir 'plan') | Out-Null
    Set-Content -LiteralPath (Join-Path $dir 'project.godot') -Value 'config_version=5'
    Set-Content -LiteralPath (Join-Path $dir 'player.gd') -Value 'extends Node'
    Set-Content -LiteralPath (Join-Path $dir '.gitignore') -Value '.godot/'
    git -C $dir init -q 2>$null
    $info = [pscustomobject]@{ ProjectDir = $dir; Solution = ''; Runners = @('validate', 'gut', 'playthrough'); Presets = @() }
    function Set-History([object[]]$Lines) {
        Set-Content -LiteralPath (Join-Path $dir '.godot/hyperdot-history.jsonl') -Value @($Lines | ForEach-Object { $_ | ConvertTo-Json -Compress -Depth 5 })
    }
    function New-Run([int]$Minute, [string[]]$Failing = @(), [string[]]$Runners = @('gut', 'playthrough', 'validate'), [string]$Filter = '', $Coverage = $null) {
        $scope = [ordered]@{ runners = @($Runners); filter = $Filter }
        if ($Runners.Count -eq 3 -and -not $Filter) { $scope.full = $true }
        $time = "2026-12-01T10:$($Minute.ToString('00')):00Z"
        return [ordered]@{ time = $time; started = $time; command = 'test'; ok = ($Failing.Count -eq 0); code = $(if ($Failing.Count) { 'tests-failed' } else { '' })
            failedRunners = @($Failing); scope = $scope; coverage = $Coverage; tree = (Get-WorkingTreeId $dir) }
    }
    Set-History @()
    $g = Get-TestsGate $info
    Assert-True (-not $g.met -and -not $g.recorded -and $g.detail -match '^No full test run is recorded on this machine\. Run: .*test$') "tests, no run: $($g.detail)"
    $g = Get-RunnerGate $info 'playthrough'
    Assert-True (-not $g.met -and $g.detail -match 'set up, but no result') "runner, no run: $($g.detail)"
    Set-History @((New-Run 1))
    $g = Get-TestsGate $info
    Assert-True ($g.met -and $g.detail -match '2026-12-01 10:01 UTC passed') "tests, a green full run: $($g.detail)"
    Assert-True ((Get-RunnerGate $info 'playthrough').met) 'runner, it passed'
    Set-History @((New-Run 1), (New-Run 2 @('gut')), (New-Run 3 @('gut', 'validate')))
    $g = Get-TestsGate $info
    Assert-True (-not $g.met -and $g.detail -match 'red since the full test run of 2026-12-01 10:02 UTC \(now: gut, validate\)') "tests, red twice: $($g.detail)"
    Assert-True ((Get-RunnerGate $info 'playthrough').met) 'runner, it passed in a red run'
    Set-History @((New-Run 1), (New-Run 2 @('playthrough') @('playthrough')))
    $g = Get-RunnerGate $info 'playthrough'
    Assert-True (-not $g.met -and $g.detail -match 'failed in its last run, on 2026-12-01 10:02 UTC') "runner, it failed: $($g.detail)"
    Assert-True ((Get-TestsGate $info).met) 'tests, a failed run of one runner is not the suite'
    Set-History @((New-Run 1 @('gut')), (New-Run 2 @() @('gut')), (New-Run 3 @() @('gut', 'playthrough', 'validate') 'one_test'))
    Assert-True (-not (Get-TestsGate $info).met) 'tests, a green run of one runner or with -Filter does not close it'
    Set-History @((New-Run 1 -Coverage 61.5))
    Assert-True ((Get-TestsGate $info 60).met) 'tests, coverage at the floor'
    $g = Get-TestsGate $info 70
    Assert-True (-not $g.met -and $g.detail -match '61\.5%.*below the gate''s 70%.*-MinCoverage 70') "tests, coverage below the floor: $($g.detail)"
    Set-History @((New-Run 1))
    $g = Get-TestsGate $info 60
    Assert-True (-not $g.met -and $g.detail -match 'measured no coverage') "tests, a floor and no coverage: $($g.detail)"
    Set-Content -LiteralPath (Join-Path $dir 'plan/plan.json') -Value '{}'
    Assert-True ((Get-TestsGate $info).met) 'tests, a change of the plan is not a change of the game'
    Add-Content -LiteralPath (Join-Path $dir 'player.gd') -Value '# edited'
    $g = Get-TestsGate $info
    Assert-True (-not $g.met -and $g.detail -match 'changed since the last full test run passed.*player\.gd') "tests, an edit since: $($g.detail)"
    Assert-True ((Get-RunnerGate $info 'playthrough').met) 'runner, an edit does not open it'
    $bare = [pscustomobject]@{ ProjectDir = $dir; Solution = ''; Runners = @('validate'); Presets = @() }
    Assert-True ((Get-TestsGate $bare).detail -match '^No test framework' -and (Get-RunnerGate $bare 'playthrough').detail -match 'not set up') 'nothing set up: both open'

    # In a plan: open while the phase is the current one, a warning once a later one has begun; older plans' slice.tests.
    $plan = [pscustomobject]@{ wipLimit = 2; tasks = @(); phases = @(
            [pscustomobject]@{ id = 'slice'; name = 'Slice'; goal = 'g'; gates = @([pscustomobject]@{ id = 'slice.tests'; text = 't'; check = 'tests' }) },
            [pscustomobject]@{ id = 'beta'; name = 'Beta'; goal = 'g'; gates = @([pscustomobject]@{ id = 'beta.tests'; text = 't'; check = 'tests' }) },
            [pscustomobject]@{ id = 'launch'; name = 'Launch'; goal = 'g'; gates = @([pscustomobject]@{ id = 'launch.go'; text = 't' }) }) }
    $state = Get-PlanState $plan $info
    Assert-True ($state.current.id -eq 'beta' -and $state.current.gates[0].detail -match 'changed since') "an older plan keeps its slice and waits in beta: $($state.current.id)"
    Assert-True (@($state.warnings | Where-Object { $_ -match "'slice\.tests'.*test-framework" }).Count -eq 1) 'and is told to use test-framework'
    $plan.phases[2] | Add-Member -NotePropertyName startedAt -NotePropertyValue '2026-12-02T00:00:00Z'
    $state = Get-PlanState $plan $info
    Assert-True ($state.current.id -eq 'launch' -and @($state.warnings | Where-Object { $_ -match "'beta\.tests'.*stays met" }).Count -eq 1) 'a later phase has begun: a warning, not a way back'
    Set-History @()
    $state = Get-PlanState $plan $info
    Assert-True ($state.current.id -eq 'launch' -and @($state.warnings | Where-Object { $_ -match 'beta\.tests' }).Count -eq 0) 'nor a warning in a clone without runs'
    $plan.phases[1].gates[0] | Add-Member -NotePropertyName minCoverage -NotePropertyValue 'sixty'
    Assert-True ((@(Get-PlanProblems $plan) -join ' ') -match "'beta\.tests': minCoverage must be a number") 'minCoverage must be a number'

    # 2. Real runs.
    if ($NoGodot) { Write-Host 'skipped the real runs (-NoGodot)' }
    else {
        $game = Join-Path $work 'game'
        Copy-Item -Recurse (Join-Path $root 'examples/gdscript') $game
        if (Test-Path -LiteralPath (Join-Path $game '.godot')) { Remove-Item -LiteralPath (Join-Path $game '.godot') -Recurse -Force }
        git -C $game init -q 2>$null
        if (-not (Test-Path -LiteralPath (Join-Path $game '.gitignore'))) { Set-Content -LiteralPath (Join-Path $game '.gitignore') -Value ".godot/`ntest-results/" }
        function Invoke-Kit([string[]]$Arguments) {
            return (& pwsh -NoProfile -NonInteractive -File $ci @Arguments -Json -Project $game 2>$null | Out-String | ConvertFrom-Json)
        }
        $test = @('test', '-Quiet', '-Results', (Join-Path $work 'results'))
        $bad = Join-Path $game 'test/test_plan_gate.gd'
        Set-Content -LiteralPath $bad -Value "extends GutTest`n`nfunc test_red() -> void:`n`tassert_true(false)`n"
        $null = Invoke-Kit @('plan', '-Do', 'init')
        $planFile = Join-Path $game 'plan/plan.json'
        $doc = Get-Content -LiteralPath $planFile -Raw | ConvertFrom-Json -Depth 10
        # Only the gate under test, so that its phase is the current one.
        $doc.phases = @($doc.phases | Where-Object { @($_.gates.id) -contains 'beta.tests' })
        $doc.phases[0].gates = @($doc.phases[0].gates | Where-Object id -eq 'beta.tests') + @([pscustomobject]@{ id = 'x.gut'; text = 'GUT passes'; check = 'runner:gut' }, [pscustomobject]@{ id = 'x.framework'; text = 'GUT is there'; check = 'test-framework' })
        $doc | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $planFile
        $detail = { param($Result, [string]$Id) "$(@($Result.nextActions | Where-Object id -eq $Id | ForEach-Object detail) -join '')" }
        $p = Invoke-Kit @('plan')
        Assert-True ($p.ok -and (& $detail $p 'beta.tests') -match 'No full test run' -and (& $detail $p 'x.gut') -match 'no result' -and 'x.framework' -notin @($p.nextActions.id)) "a new plan with a failing test: open ($(& $detail $p 'beta.tests'))"
        $run = Invoke-Kit $test
        $p = Invoke-Kit @('plan')
        Assert-True (-not $run.ok -and (& $detail $p 'beta.tests') -match 'red since.*gut' -and (& $detail $p 'x.gut') -match 'failed in its last run') "after the red run: $(& $detail $p 'beta.tests')"
        Set-Content -LiteralPath $bad -Value "extends GutTest`n`nfunc test_green() -> void:`n`tassert_true(true)`n"
        $run = Invoke-Kit $test
        $p = Invoke-Kit @('plan')
        Assert-True ($run.ok -and $p.ok -and $null -eq $p.currentPhase) "after a green full run: closed ($($run.ok ? 'ok' : $run.error.message); $(& $detail $p 'beta.tests'))"
        Add-Content -LiteralPath $bad -Value '# edited'
        # Without a time limit, which the working tree's comparison must take too.
        $status = Invoke-Kit @('status', '-TimeoutSec', '0')
        $gates = @($status.plan.openGates)
        Assert-True ($status.ok -and (@($gates.id) -join ',') -eq 'beta.tests' -and $gates[0].detail -match 'test_plan_gate\.gd') "after an edit, in status: $($gates[0].detail)"
    }
} finally {
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
}
if ($failed) { throw "$failed plan gate check(s) failed" }
Write-Host 'plan gates self-test passed'
# A kit run failed on purpose; GitHub's pwsh wrapper would exit with its code.
exit 0
