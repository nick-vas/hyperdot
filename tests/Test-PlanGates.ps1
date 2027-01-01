#!/usr/bin/env pwsh
# Self-test of the plan gates that read as results (#483): `tests` (the newest full test run passed on the current files,
# with the gate's minCoverage) and `runner:<name>` (that runner passed in its last run), and `test-framework`, which only
# wants one set up; and that `verdict:`, `ci` and `placeholders` do not pass on a template's wording, a commented-out call
# or a table without outer pipes (#674). First from made-up history lines in a small git repository, then with real runs
# of a copy of examples/gdscript: a failing GUT test leaves the gates open with the reason, a green full run closes them,
# an edit opens tests again. -NoGodot leaves the real runs out. Needs git, and Godot (GODOT_BIN, or the kit installs it)
# for the real runs.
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
    $info = [pscustomobject]@{ ProjectDir = $dir; Solution = ''; Runners = @('validate', 'gut', 'playthrough', 'dotnet'); Presets = @() }
    function Set-History([object[]]$Lines) {
        Set-Content -LiteralPath (Join-Path $dir '.godot/hyperdot-history.jsonl') -Value @($Lines | ForEach-Object { $_ | ConvertTo-Json -Compress -Depth 5 })
    }
    function New-Run([int]$Minute, [string[]]$Failing = @(), [string[]]$Runners = @('dotnet', 'gut', 'playthrough', 'validate'), [string]$Filter = '', $Coverage = $null) {
        $scope = [ordered]@{ runners = @($Runners); filter = $Filter }
        if ($Runners.Count -eq 4 -and -not $Filter) { $scope.full = $true }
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
    Set-History @((New-Run 1 @('gut')), (New-Run 2 @() @('gut')), (New-Run 3 @() @('dotnet', 'gut', 'playthrough', 'validate') 'one_test'))
    Assert-True (-not (Get-TestsGate $info).met) 'tests, a green run of one runner or with -Filter does not close it'
    Set-History @((New-Run 1 -Coverage 61.5))
    Assert-True ((Get-TestsGate $info 60).met) 'tests, coverage at the floor'
    $g = Get-TestsGate $info 70
    Assert-True (-not $g.met -and $g.detail -match '61\.5%.*below the gate''s 70%.*-MinCoverage 70') "tests, coverage below the floor: $($g.detail)"
    Set-History @((New-Run 1))
    $g = Get-TestsGate $info 60
    Assert-True (-not $g.met -and $g.detail -match 'measured no coverage') "tests, a floor and no coverage: $($g.detail)"
    Set-History @((New-Run 1 -Coverage 80), (New-Run 2))
    Assert-True ((Get-TestsGate $info 60).met) 'tests, a plain test after one that measured the same files keeps its coverage'
    Set-History @((New-Run 1 -Coverage 'abc'))
    Assert-True ((Get-TestsGate $info 60).detail -match 'measured no coverage') 'tests, a coverage that is no number is none'
    $below = New-Run 1 -Coverage 40; $below.ok = $false; $below.code = 'coverage-below-minimum'
    Set-History @($below)
    $g = Get-TestsGate $info 60
    Assert-True (-not $g.met -and $g.detail -match "The suite passed, but line coverage is 40%, below the gate's 60%" -and (Get-TestsGate $info).met) "tests, a run that failed on its coverage alone: $($g.detail)"
    $noReport = New-Run 1; $noReport.ok = $false; $noReport.code = 'coverage-tool-failed'
    Set-History @($noReport)
    $g = Get-TestsGate $info 60
    Assert-True (-not $g.met -and $g.detail -match 'measured no coverage' -and (Get-TestsGate $info).met) "tests, a run whose coverage report could not be made: $($g.detail)"
    $gdscript = [pscustomobject]@{ ProjectDir = $dir; Solution = ''; Runners = @('validate', 'gut'); Presets = @() }
    Assert-True ((Get-TestsGate $gdscript 60).detail -match 'only the C# runners') 'tests, a floor in a game without a runner that measures says so'
    $flaky = New-Run 1; $flaky.flaky = @('gut|a'); $flaky.quarantined = @('gut|b', 'gut|c')
    Set-History @($flaky)
    Assert-True ((Get-TestsGate $info).detail -match 'passed \(1 flaky, 2 quarantined\)') 'tests, flaky and quarantined tests are named'
    $flakyPlan = [pscustomobject]@{ wipLimit = 2; tasks = @(); phases = @([pscustomobject]@{ id = 'beta'; name = 'Beta'; goal = 'g'; gates = @([pscustomobject]@{ id = 'beta.tests'; text = 't'; check = 'tests' }) }) }
    $said = @((Get-PlanState $flakyPlan $info).warnings | Where-Object { $_ -match "'beta\.tests'" })
    Assert-True ($said.Count -eq 1 -and $said[0] -match 'is met, but 2 failing tests are in quarantine\.json and did not count: b, c$') "and a met gate warns of the quarantined ones: $($said -join ' | ')"
    Set-History @((New-Run 1))
    Assert-True (@((Get-PlanState $flakyPlan $info).warnings | Where-Object { $_ -match 'quarantine' }).Count -eq 0) 'a clean run warns of nothing'
    Set-History @((New-Run 1), 5, 'text', @{}, @{ command = 'test' }, @{ command = 'test'; ok = $true; time = 'never' })
    Assert-True ((Get-TestsGate $info).met -and (Get-RunnerGate $info 'gut').met) 'damaged lines are skipped'
    Set-CommandDeadline 1; $script:CommandDeadline.Seconds = 0; $script:TreeCache = @{}
    $g = Get-TestsGate $info
    Set-CommandDeadline 0; $script:TreeCache = $null
    Assert-True (-not $g.met -and -not $g.recorded -and $g.detail -match '^Not checked') "tests, the time limit ran out: $($g.detail)"

    # A run that failed before its runners (a build error) records no scope: it is the last word on every runner until one passes again.
    $noBuild = [ordered]@{ time = '2026-12-01T10:05:00Z'; started = '2026-12-01T10:05:00Z'; command = 'test'; ok = $false; code = 'build-failed' }
    Set-History @((New-Run 1), $noBuild)
    $g = Get-RunnerGate $info 'playthrough'
    Assert-True (-not $g.met -and $g.recorded -and $g.detail -match '10:05 UTC failed before the playthrough runner could run \(build-failed\)') "runner, the build failed after it passed: $($g.detail)"
    Assert-True (-not (Get-TestsGate $info).met) 'tests, the build failed after it passed'
    Set-History @($noBuild, (New-Run 6 @() @('playthrough')))
    Assert-True ((Get-RunnerGate $info 'playthrough').met) 'runner, it passed once the build was repaired'

    # A line from before scope existed: its runners ran, so it says nothing of one it does not name.
    $old = [ordered]@{ time = '2026-12-01T10:05:00Z'; command = 'test'; ok = $false; code = 'tests-failed'; failedRunners = @('gut') }
    Set-History @((New-Run 1), $old)
    Assert-True ((Get-RunnerGate $info 'playthrough').met) 'runner, an old line without a scope names another runner'

    # Trimming keeps the lines the gates read.
    $full = New-Run 1 -Coverage 80
    Set-History @((New-Run 0), $full)
    $filler = '{"time":"2026-12-01T11:00:00Z","command":"test","ok":true,"code":"","failedRunners":[],"scope":{"runners":["gut"],"filter":"x"}}'
    Add-Content -LiteralPath (Join-Path $dir '.godot/hyperdot-history.jsonl') -Value @(1..2499 | ForEach-Object { $filler })
    Start-RunHistory 'doctor' $dir
    Add-RunHistory $true ''
    Assert-True (@(Get-Content -LiteralPath (Join-Path $dir '.godot/hyperdot-history.jsonl')).Count -eq 2001 -and (Get-TestsGate $info 60).met -and (Get-RunnerGate $info 'playthrough').met) 'trimming the history keeps the runs the gates read, and only those'
    # The damaged line after the failed build must not be kept in its place.
    Set-History @((New-Run 1 -Coverage 80), $noBuild)
    Add-Content -LiteralPath (Join-Path $dir '.godot/hyperdot-history.jsonl') -Value '{"time":"never","command":"test","ok":false,"code":"build-failed"}', '{"time":"2026-12-01T10:06:00Z","command":"test","ok":false,"code":"buil'
    Add-Content -LiteralPath (Join-Path $dir '.godot/hyperdot-history.jsonl') -Value @(1..2499 | ForEach-Object { $filler })
    Start-RunHistory 'doctor' $dir
    Add-RunHistory $true ''
    Assert-True (-not (Get-RunnerGate $info 'playthrough').met) 'trimming the history does not drop the failed build and keep the pass before it'
    Set-History @((New-Run 1 -Coverage 80), (New-Run 2 @('gut') -Coverage 80), (New-Run 3))
    Add-Content -LiteralPath (Join-Path $dir '.godot/hyperdot-history.jsonl') -Value @(1..2499 | ForEach-Object { $filler })
    Start-RunHistory 'doctor' $dir
    Add-RunHistory $true ''
    Assert-True ((Get-TestsGate $info 60).met) 'trimming the history keeps the coverage of a run that passed, not of a red one'
    Set-History @((New-Run 1))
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
    $plan.phases[0].gates[0] | Add-Member -NotePropertyName minCoverage -NotePropertyValue 101
    Assert-True ((@(Get-PlanProblems $plan) -join ' ') -match "'slice\.tests': minCoverage must be a number from 0 to 100") 'minCoverage is 0 to 100'
    $plan.phases[0].gates[0].minCoverage = 60
    $plan.phases[2].PSObject.Properties.Remove('startedAt')
    Assert-True ((Get-PlanState $plan $info).current.id -eq 'slice') 'slice.tests with a minCoverage asks for the suite'
    $plan.phases[1].gates[0] | Add-Member -NotePropertyName minCoverage -NotePropertyValue 'sixty'
    Assert-True ((@(Get-PlanProblems $plan) -join ' ') -match "'beta\.tests': minCoverage must be a number") 'minCoverage must be a number'

    # Phase clocks in a plan made before #483: launch has none, and beta was finished long ago.
    $new = { param($LaunchGates) [pscustomobject]@{ wipLimit = 2; tasks = @(); phases = @(
                [pscustomobject]@{ id = 'concept'; name = 'Concept'; goal = 'g'; startedAt = '2026-08-01T00:00:00Z'; gates = @([pscustomobject]@{ id = 'c'; text = 't'; done = $true }) },
                [pscustomobject]@{ id = 'beta'; name = 'Beta'; goal = 'g'; gates = @([pscustomobject]@{ id = 'beta.tests'; text = 't'; check = 'tests' }, [pscustomobject]@{ id = 'beta.play'; text = 't'; done = $true }) },
                [pscustomobject]@{ id = 'launch'; name = 'Launch'; goal = 'g'; gates = @($LaunchGates) }) } }
    $go = [pscustomobject]@{ id = 'launch.go'; text = 't' }
    $clock = { param($Plan, [string]$Phase) $p = $Plan.phases | Where-Object id -eq $Phase; [bool]($p.PSObject.Properties['startedAt'] -and $p.startedAt) }
    Set-History @()
    $old = & $new $go
    Assert-True (-not (Start-PlanPhaseClock $old $info 'beta') -and -not (& $clock $old 'beta')) 'a phase that waits only for a run gets no false clock'
    $old.phases[1].gates[0].check = 'runner:gut'
    Assert-True (-not (Start-PlanPhaseClock $old $info)) 'nor one that waits only for a runner'
    $old.phases[1].gates[1].done = $false
    Assert-True ((Start-PlanPhaseClock $old $info) -and (& $clock $old 'beta')) 'one with a gate of another kind open does'
    $old = & $new ([pscustomobject]@{ id = 'launch.tests'; text = 't'; check = 'tests' })
    $old.phases[1].gates = @([pscustomobject]@{ id = 'beta.play'; text = 't'; done = $true })
    $old.phases[2] | Add-Member -NotePropertyName startedAt -NotePropertyValue $null
    Assert-True ((Start-PlanPhaseClock $old $info 'beta') -and (& $clock $old 'launch')) 'a command that closed the phase before starts it all the same, also over "startedAt": null'

    # Going back to a phase, or on to one whose own work was done before, dates nothing; going on to a phase of runs alone does.
    $old = & $new $go
    $old.phases[1].gates[1].done = $false
    Assert-True (-not (Start-PlanPhaseClock $old $info 'launch') -and -not (& $clock $old 'beta')) 'going back to an earlier phase starts no clock'
    $old = & $new $go
    Assert-True (-not (Start-PlanPhaseClock $old $info 'concept') -and -not (& $clock $old 'beta')) 'nor does going on to one that was finished but for a run'
    $old.phases[1].gates = @($old.phases[1].gates[0])
    Assert-True (Start-PlanPhaseClock $old $info 'concept') 'going on to a phase of runs alone does'

    # The kit on that plan: `plan` starts launch while the green run covers the game, and an edit is then no way back.
    Set-Content -LiteralPath (Join-Path $dir 'test_a.gd') -Value "extends GutTest`n`nfunc test_a() -> void:`n`tpass_test('')`n"
    $planPath = Join-Path $dir 'plan/plan.json'
    $ask = { param([string[]]$More = @()) & pwsh -NoProfile -NonInteractive -File $ci plan -Json -Project $dir @More 2>$null | Out-String | ConvertFrom-Json }
    & $new $go | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $planPath
    $afterRun = { param($Plan, [switch]$Recorded)
        $Plan | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $planPath
        $wrote = Start-PlanPhaseAfterRun $info -Recorded:$Recorded
        [pscustomobject]@{ wrote = $wrote; plan = (Get-Content -LiteralPath $planPath -Raw | ConvertFrom-Json -Depth 10) } }
    $saved = Get-Content -LiteralPath $planPath -Raw
    Set-History @((New-Run 1))
    $r = & $afterRun (& $new ([pscustomobject]@{ id = 'launch.x'; text = 't'; check = 'runner:flows' }))
    Assert-True ($r.wrote -eq $true -and (& $clock $r.plan 'launch')) 'a passing run starts a next phase that itself waits for a run'
    $r = & $afterRun (& $new ([pscustomobject]@{ id = 'launch.x'; text = 't'; check = 'runner:flows' })) -Recorded
    Assert-True ($r.wrote -eq $true -and (& $clock $r.plan 'launch')) 'and so does plan, for a run from before'
    $r = & $afterRun (& $new @([pscustomobject]@{ id = 'launch.x'; text = 't'; check = 'runner:flows' }, [pscustomobject]@{ id = 'launch.y'; text = 't'; done = $true })) -Recorded
    Assert-True ($r.wrote -eq $false) 'but not one that was finished but for a run'
    $far = & $new $go
    $far.phases = @($far.phases[0], $far.phases[1], [pscustomobject]@{ id = 'polish'; name = 'Polish'; goal = 'g'; gates = @([pscustomobject]@{ id = 'polish.x'; text = 't'; done = $true }) }, $far.phases[2])
    $r = & $afterRun $far -Recorded
    Assert-True ($r.wrote -eq $true -and (& $clock $r.plan 'launch') -and -not (& $clock $r.plan 'polish')) 'the gate may be further back than the phase before'
    $framework = & $new $go
    $framework.phases[1].gates[0].id = 'slice.tests'
    Set-History @()
    $r = & $afterRun $framework -Recorded
    Assert-True ($r.wrote -eq $false -and -not (& $clock $r.plan 'launch')) 'an older slice.tests, read as test-framework, is no run'
    Set-Content -LiteralPath $planPath -Value $saved
    $before = Get-Content -LiteralPath $planPath -Raw
    $p = & $ask
    Assert-True ($p.ok -and $p.currentPhase.id -eq 'beta' -and (Get-Content -LiteralPath $planPath -Raw) -ceq $before) 'an older plan without a run waits in beta, and plan writes nothing'
    $p = & $ask @('-Do', 'add', '-Title', 'x')
    Assert-True ($p.ok -and (Test-Path -LiteralPath (Join-Path $dir 'plan/PLAN.md'))) 'a plan without game and pitch can be changed'
    $null = & $ask @('-Do', 'move', '-Id', 't1', '-Column', 'todo')
    $saved = Get-Content -LiteralPath $planPath -Raw | ConvertFrom-Json -Depth 10
    Assert-True (@($saved.tasks).Count -eq 1 -and $saved.tasks[0].column -eq 'todo' -and -not (& $clock $saved 'beta')) 'moving a task there saves no false start date'
    Set-History @((New-Run 1 @() @('architecture', 'gut', 'validate')))
    $p = & $ask
    $saved = Get-Content -LiteralPath $planPath -Raw | ConvertFrom-Json -Depth 10
    Assert-True ($p.ok -and $p.currentPhase.id -eq 'launch' -and (& $clock $saved 'launch') -and -not (& $clock $saved 'beta')) "with a green run recorded, plan starts launch: $($p.currentPhase.id)"
    $two = & $new $go
    $two.phases[2].gates = @([pscustomobject]@{ id = 'launch.go'; text = 't'; done = $true })
    $two.phases += [pscustomobject]@{ id = 'after'; name = 'After'; goal = 'g'; gates = @([pscustomobject]@{ id = 'after.x'; text = 't' }) }
    $kept = Get-Content -LiteralPath $planPath -Raw
    $two | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $planPath
    $p = & $ask @('-Do', 'reopen', '-Id', 'launch.go')
    $reopened = Get-Content -LiteralPath $planPath -Raw | ConvertFrom-Json -Depth 10
    Assert-True ($p.ok -and $p.currentPhase.id -eq 'launch' -and -not (& $clock $reopened 'launch')) 'reopening a gate of a finished phase gives it no date'
    Set-Content -LiteralPath $planPath -Value $kept
    Add-Content -LiteralPath (Join-Path $dir 'player.gd') -Value '# edited again'
    $p = & $ask
    Assert-True ($p.ok -and $p.currentPhase.id -eq 'launch') 'and the next edit does not send it back to beta'

    # 2. Gates that must not pass on a template's wording, a commented-out call or an oddly drawn table (#674).
    $texts = Join-Path $work 'texts'
    New-Item -ItemType Directory -Force (Join-Path $texts 'docs'), (Join-Path $texts 'plan'), (Join-Path $texts '.github/workflows') | Out-Null
    $textInfo = [pscustomobject]@{ ProjectDir = $texts; Solution = ''; Runners = @(); Presets = @() }
    foreach ($case in @(
            @('PROCEED | PIVOT | KILL', $false), @('PROCEED; PIVOT; KILL', $false), @('PROCEED - PIVOT - KILL', $false), @('PROCEED, or PIVOT, or KILL', $false),
            @("PROCEED $([char]0x2013) PIVOT", $false), @('**PROCEED** | **PIVOT** | **KILL**', $false), @('PROCEED - PIVOT (owner to pick)', $false), @('PROCEED - PIVOT?', $false), @('PROCEED - PIVOT and KILL', $false),
            @('PROCEED', $true), @('PROCEED, though we may pivot the art', $true), @('**KILL** - not fun', $true), @('PROCEED - the core works', $true),
            @('PROCEED - pivot the art, keep the loop', $true), @('PIVOT; the boss is not fun', $true), @('KILL; pivot was considered and rejected', $true), @('PROCEED, kill the second boss', $true))) {
        Set-Content -LiteralPath (Join-Path $texts 'docs/DECISIONS.md') -Value "Verdict: $($case[0])"
        Assert-True ((Get-VerdictGate $textInfo 'docs/DECISIONS.md').met -eq $case[1]) "verdict '$($case[0])' $($case[1] ? 'is a decision' : 'is still a placeholder')"
    }
    $ciGate = [pscustomobject]@{ id = 'x.ci'; check = 'ci' }
    $call = 'uses: nick-vas/hyperdot/.github/workflows/godot.yml@v1'
    foreach ($case in @(@("  test:`n    # $call", $false, 'a commented-out call'), @("  test:`n    runs-on: ubuntu-latest # was $call", $false, 'a call in a comment after a value'),
            @("  # the kit's workflow`n  test:`n    $call # pinned", $true, 'a call between comments'), @("  test: { name: `"Build #1`", $call }", $true, 'a call after a # in quotes'))) {
        Set-Content -LiteralPath (Join-Path $texts '.github/workflows/test.yml') -Value "jobs:`n$($case[0])"
        Assert-True ((Test-PlanGate $ciGate $textInfo) -eq $case[1]) "ci, $($case[2]) $($case[1] ? 'counts' : 'does not count')"
    }
    foreach ($case in @(
            @("File | Replaces it`n--- | ---`nhero.png | the final hero`nsong.ogg | a mix", 'hero.png,song.ogg', 'rows without outer pipes'),
            @("File | Replaces it`n:-- | --:`n`nAsk Ana | Bob about the rest.", '', 'prose with a pipe below an empty table'),
            @("Stand-ins | see below.`n`n| File | Replaces it |`n|---|---|`n| hero.png | the final hero |", 'hero.png', 'prose with a pipe above the table'),
            @("File | Replaces it`n---|---`nhero.png`n- see a | b", 'hero.png', 'a row without any pipe, then a list'),
            @("| File | Due |`n|---|---|`n| | |`n`n| Text | Due |`n|---|---|`n| intro | beta |", 'intro', 'two tables'),
            @("| File | Replaces it |`n|---|---|`n| | |", '', 'the empty row of the template'),
            @("| File | Replaces it |`n| hero.png | the final hero |", 'hero.png', 'a table without its |---| line'))) {
        Set-Content -LiteralPath (Join-Path $texts 'docs/TECH-DEBT.md') -Value "# Debt`n`n## Placeholders`n`n$($case[0])`n`n## Other`n`na | b"
        $found = @((Get-PlanPlaceholders $texts $texts).items | ForEach-Object { $_ -replace '^docs/TECH-DEBT\.md: ', '' }) -join ','
        Assert-True ($found -ceq $case[1]) "placeholders, $($case[2]): '$found'"
    }

    # 3. Real runs.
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
        # Only the gates under test, so that their phase is the current one, and a phase after it.
        $doc.phases = @($doc.phases | Where-Object { @($_.gates.id) -contains 'beta.tests' }) + @([pscustomobject]@{ id = 'after'; name = 'After'; goal = 'g'; timeboxWeeks = 1; gates = @([pscustomobject]@{ id = 'after.go'; text = 'go'; check = 'manual' }) })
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
        Assert-True ($run.ok -and $p.ok -and $p.currentPhase.id -eq 'after' -and (Get-Content -LiteralPath $planFile -Raw | ConvertFrom-Json -Depth 10).phases[1].PSObject.Properties['startedAt']) "after a green full run: closed, and the next phase has begun ($($run.ok ? 'ok' : $run.error.message); $(& $detail $p 'beta.tests'))"
        Add-Content -LiteralPath $bad -Value '# edited'
        $p = Invoke-Kit @('plan')
        Assert-True ($p.ok -and $p.currentPhase.id -eq 'after' -and @($p.warnings | Where-Object { $_ -match "'beta\.tests'.*stays met.*test_plan_gate\.gd" }).Count -eq 1) 'after an edit: no way back, a warning'
        # The same edit while the phase after has not begun: open, with the reason in status.
        $doc = Get-Content -LiteralPath $planFile -Raw | ConvertFrom-Json -Depth 10
        $doc.phases[1].PSObject.Properties.Remove('startedAt')
        $doc | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $planFile
        # Without a time limit, which the working tree's comparison must take too.
        $status = Invoke-Kit @('status', '-TimeoutSec', '0')
        $gates = @($status.plan.openGates)
        Assert-True ($status.ok -and (@($gates.id) -join ',') -eq 'beta.tests' -and $gates[0].detail -match 'test_plan_gate\.gd') "an edit before it began, in status: $($gates[0].detail)"
    }
} finally {
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
}
if ($failed) { throw "$failed plan gate check(s) failed" }
Write-Host 'plan gates self-test passed'
# A kit run failed on purpose; GitHub's pwsh wrapper would exit with its code.
exit 0
