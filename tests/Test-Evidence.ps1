#!/usr/bin/env pwsh
# Self-test of what a test run proves (#484, #485, #531): a runner whose tests were all skipped fails and says so, and so does
# GUT when no test asserted anything (one such test among others is a test-without-assert warning); status calls a
# feature tested and passing only after a passing full run on the game as it is now, with none of its tagged tests skipped,
# quarantined or flaky, and a build-only run (`-Runners none`) hides nothing. The first part is synthetic (JUnit, TRX and run
# history written by hand; git, no Godot). The second runs the kit on a small GUT game and needs Godot (GODOT_BIN, or the kit
# installs it): the same through real runs, and a script edited while the run was going, which the Stop hook then blocks.
# -NoGodot runs only the first part.
param([switch]$NoGodot)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$env:HYPERDOT_STOP_RUN = 'off'   # what the Stop hook asks Claude for; its own run is Test-StopRun.ps1's
$root = Split-Path $PSScriptRoot
foreach ($lib in 'Common', 'Report', 'WorkingTree', 'Status') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
function Invoke-Kit([string[]]$KitArgs) {
    $out = & pwsh -NoProfile -NonInteractive -File $kit @KitArgs -Json -Quiet -Project $game 2>$null | Out-String
    return ($out | ConvertFrom-Json)
}
function Get-Feature { return @((Invoke-Kit @('status')).features | Where-Object { $_.id -eq 'F1' })[0] }
function Set-Text([string]$Name, [string]$Text) {
    $path = Join-Path $game $Name
    New-Item -ItemType Directory -Force (Split-Path $path) | Out-Null
    [System.IO.File]::WriteAllText($path, $Text)
}

$temp = Join-Path ([System.IO.Path]::GetTempPath()) "evidence-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
$game = Join-Path $temp 'game'
$history = Join-Path $game '.godot/hyperdot-history.jsonl'
$passing = "extends GutTest`n`n# GDD:F1`nfunc test_jump():`n`tassert_eq(1, 1)`n"
$failing = "extends GutTest`n`n# GDD:F1`nfunc test_jump():`n`tassert_eq(1, 2)`n"
$pending = "extends GutTest`n`n# GDD:F1`nfunc test_jump():`n`tpending('later')`n"
try {
    # --- A runner whose tests were all skipped -----------------------------------------------------------------------
    $results = Join-Path $temp 'results'
    New-Item -ItemType Directory -Force $results | Out-Null
    $junit = Join-Path $results 'gut.junit.xml'
    Set-Content -LiteralPath $junit '<testsuites><testsuite name="s"><testcase classname="test_a" name="test_x"><skipped /></testcase></testsuite></testsuites>'
    $run = Write-TestSummary 'gut' $results 0
    Assert-True (-not $run.Ok -and $run.Reason -match 'every test was skipped \(1\)' -and ($run.SkippedNames -join ',') -eq 'test_a.test_x') "all skipped (JUnit) fails: $($run.Reason)"
    Set-Content -LiteralPath $junit '<testsuites><testsuite name="s"><testcase classname="test_a" name="test_x"><skipped /></testcase><testcase classname="test_a" name="test_y" /></testsuite></testsuites>'
    $run = Write-TestSummary 'gut' $results 0
    Assert-True ($run.Ok -and $null -eq $run.Reason -and $run.Skipped -eq 1) 'one passed, one skipped: passes'
    Remove-Item -LiteralPath $junit
    Set-Content -LiteralPath (Join-Path $results 'dotnet.trx') ('<TestRun xmlns="http://microsoft.com/schemas/VisualStudio/TeamTest/2010"><Results>' +
        '<UnitTestResult testName="Game.JumpTests.Jumps" outcome="NotExecuted" /></Results></TestRun>')
    $run = Write-TestSummary 'dotnet' $results 0
    Assert-True (-not $run.Ok -and $run.Reason -match 'every test was skipped' -and ($run.SkippedNames -join ',') -eq 'Game.JumpTests.Jumps') "all skipped (TRX) fails: $($run.Reason)"

    $mixed = [pscustomobject]@{ Runner = 'gut'; Ok = $false; Total = 3; Passed = 0; Failed = 1; Skipped = 2; ExitCode = 1; Failures = @([pscustomobject]@{ Name = 'a'; Message = '' }); FailedNames = @('a') }
    $mixed = Set-RunQuarantine $mixed @([pscustomobject]@{ Runner = 'gut'; Name = 'a'; Owner = 'sam'; Until = '2099-01-01'; Reason = ''; Expired = $false })
    Assert-True (-not $mixed.Ok) 'one quarantined failure and the rest skipped: nothing passed, so it fails'

    # --- GUT tests that assert nothing (#531), as GUT 9.7.1 writes them: status "no asserts", assertions 0 --------------
    $risky = '<testcase name="test_x" assertions="0" status="no asserts" classname="test/test_a.gd" time="0.1"></testcase>'
    $asserted = '<testcase name="test_y" assertions="1" status="pass" classname="test/test_a.gd" time="0.1"></testcase>'
    $later = '<testcase name="test_z" assertions="0" status="pending" classname="test/test_a.gd" time="0.1"><skipped message="pending"><![CDATA[later]]></skipped></testcase>'
    function Get-GutRun([string[]]$Cases, [int]$ExitCode = 0) {
        Set-Content -LiteralPath $junit "<testsuites><testsuite name=`"s`">$($Cases -join '')</testsuite></testsuites>"
        return Write-TestSummary 'gut' $results $ExitCode
    }
    Remove-Item -LiteralPath (Join-Path $results 'dotnet.trx')
    $run = Get-GutRun @($risky)
    Assert-True (-not $run.Ok -and $run.Reason -eq 'no test asserted anything (1 without an assert), so nothing was tested') "only a test without an assert fails: $($run.Reason)"
    $run = Get-GutRun @($risky, $later)
    Assert-True (-not $run.Ok -and $run.Reason -match '\(1 without an assert, 1 skipped\)') "one without an assert and one skipped fails: $($run.Reason)"
    $run = Get-GutRun @($risky, $asserted)
    Assert-True ($run.Ok -and $null -eq $run.Reason -and $run.Passed -eq 2) 'one without an assert among others: passes'
    $run = Get-GutRun @($later)
    Assert-True ($run.Reason -match '^every test was skipped \(1\)') "a pending test is skipped, not one without an assert: $($run.Reason)"
    $broken = '<testcase name="test_w" assertions="1" status="fail" classname="test/test_a.gd" time="0.1"><failure message="failed">no</failure></testcase>'
    $held = @([pscustomobject]@{ Runner = 'gut'; Name = 'test/test_a.gd.test_w'; Owner = 'sam'; Until = '2099-01-01'; Reason = ''; Expired = $false })
    Assert-True (-not (Set-RunQuarantine (Get-GutRun @($risky, $broken) 1) $held).Ok) 'one quarantined failure and the rest without an assert: fails'
    Assert-True (Set-RunQuarantine (Get-GutRun @($risky, $asserted, $broken) 1) $held).Ok 'a quarantined failure, one without an assert and one that asserts: passes'

    # --- Which test ids belong to a tagged file -----------------------------------------------------------------------
    $src = Join-Path $temp 'ids'
    New-Item -ItemType Directory -Force (Join-Path $src 'tests') | Out-Null
    Set-Content -LiteralPath (Join-Path $src 'tests/PlayerTests.cs') "namespace Game.Tests;`n// GDD:F1, the class Player`npublic sealed class JumpSuite`n{`n}"
    foreach ($case in @(
            @('dotnet|Game.Tests.JumpSuite.Jumps', 'tests/PlayerTests.cs', $true), @('dotnet|Game.Tests.Player.Jumps', 'tests/PlayerTests.cs', $false),
            @('gut|test/a/test_player.gd.test_x', 'game/test/a/test_player.gd', $true), @('gut|test/b/test_player.gd.test_x', 'game/test/a/test_player.gd', $false),
            @('gut|test/play/test_x.gd.test_y', 'game/test/flows/play.flow.json', $false), @('flows|res://test/flows/play.flow.json', 'game/test/flows/play.flow.json', $true),
            @('gdunit4|test_player.test_x', 'game/test/a/test_player.gd', $true))) {
        Assert-True ((Test-IdOfFile $case[0] $case[1] $src (Join-Path $src 'game')) -eq $case[2]) "$($case[0]) of $($case[1]): $($case[2])"
    }

    # --- status, on a history written by hand -------------------------------------------------------------------------
    Set-Text 'project.godot' "config_version=5`n`n[application]`n`nconfig/name=`"Evidence`"`nrun/main_scene=`"res://main.tscn`"`nconfig/features=PackedStringArray(`"4.8`")`n"
    Set-Text 'main.tscn' "[gd_scene format=3]`n`n[node name=`"Main`" type=`"Node`"]`n"
    Set-Text 'jump.gd' "extends RefCounted`n"
    Set-Text 'test/test_jump.gd' $passing
    Set-Text '.gutconfig.json' '{ "dirs": ["res://test/"], "include_subdirs": true, "should_exit": true }'
    Set-Text '.gitignore' ".godot/`naddons/gut/`ntest-results/`n"
    Set-Text 'docs/GDD.md' "# Evidence`n`n## Pitch`n`nJump.`n`n## Features`n`n### F1 Jump`n`nPriority: must`nFun: challenge`n`nDone when:`n- the player jumps`n"
    & git -C $game init -q
    & git -C $game -c user.name=ci -c user.email=ci@example.com add -A
    & git -C $game -c user.name=ci -c user.email=ci@example.com commit -qm base
    $commit = "$(& git -C $game rev-parse --short HEAD)".Trim()
    $runners = @('architecture', 'gut', 'smoke', 'validate')
    # One line as the kit writes it; $Extra overrides or adds fields.
    function Add-Line([bool]$Ok, [hashtable]$Extra = @{}) {
        $line = [ordered]@{ time = (Get-Date).ToUniversalTime().ToString('o'); started = (Get-Date).ToUniversalTime().ToString('o'); command = 'test'
            ok = $Ok; code = $(if ($Ok) { '' } else { 'tests-failed' }); seconds = 1; scope = [ordered]@{ runners = $runners; filter = ''; full = $true }
            failures = @(); flaky = @(); quarantined = @(); skipped = @(); commit = $commit; tree = (Get-WorkingTreeId $game); errorKeys = @() }
        foreach ($key in $Extra.Keys) { if ($null -eq $Extra[$key]) { $line.Remove($key) } else { $line[$key] = $Extra[$key] } }
        New-Item -ItemType Directory -Force (Split-Path $history) | Out-Null
        Add-Content -LiteralPath $history -Value ($line | ConvertTo-Json -Compress -Depth 4)
    }
    function Assert-Feature([bool]$Proven, [string]$Because, [string]$What) {
        $feature = Get-Feature
        Assert-True ($feature.testedAndPassing -eq $Proven -and "$($feature.notPassingBecause)" -match $Because) "${What}: $($feature.testedAndPassing) $($feature.notPassingBecause)"
    }
    Assert-Feature $false 'no full test run' 'no run'
    Add-Line $true
    Assert-Feature $true '^$' 'a passing full run on this tree'
    Set-Text 'docs/NOTES.md' "notes`n"
    Assert-Feature $true '^$' 'a document written since is not a change of the game'
    Set-Text 'jump.gd' "extends RefCounted`nvar height = 3`n"
    Assert-Feature $false 'changed since .*res://jump\.gd' 'a script changed since'
    Add-Line $true @{ scope = [ordered]@{ runners = @('gut'); filter = ''; missing = @('validate') } }
    Assert-Feature $false 'changed since' 'then -Runners gut'
    Add-Line $false
    Add-Line $true @{ scope = $null; failures = $null }
    Assert-Feature $false 'last full test run failed' 'a failed full run, then a build-only run'
    foreach ($kind in 'skipped', 'quarantined', 'flaky') {
        Add-Line $true @{ $kind = @('gut|test/test_jump.gd.test_jump') }
        Assert-Feature $false "is ${kind}: test/test_jump" "its tagged test $kind"
        Add-Line $true @{ $kind = @('gut|test/test_jump_pad.gd.test_other') }
        Assert-Feature $true '^$' "a test of another file $kind"
    }

    Add-Line $true @{ skipped = @('gut|test/other.gd.test_a'); skippedCount = 300 }
    Assert-Feature $false '300 tests were skipped' 'more skipped tests than the history names'

    # --- The same through real runs -----------------------------------------------------------------------------------
    if (-not $NoGodot) {
        Remove-Item -LiteralPath $history
        $results = @('-Results', (Join-Path $temp 'test-results'))
        Set-Text 'test/test_jump.gd' $pending
        $r = Invoke-Kit (@('test', '-Runners', 'gut') + $results)
        $gut = @($r.runnerResults)[0]
        Assert-True (-not $r.ok -and $r.error.code -eq 'tests-failed' -and $gut.passed -eq 0 -and $gut.reason -match 'every test was skipped' -and
            "$($gut.skippedTests)" -match 'test_jump') "a suite of pending() tests is red: $($r.error.message)"
        # Tests that assert nothing (#531). GUT itself calls three of these risky: not the pending one, pass_test() or a
        # parameterised test of which one set of values asserted.
        Set-Text 'test/test_jump.gd' $passing
        Set-Text 'test/test_empty.gd' (@('extends GutTest', '', 'func test_nothing():', "`tpass", '', 'func test_later():', "`tpending('later')", '',
            'func test_no_crash():', "`tpass_test('got here')", '', 'func test_each(p = use_parameters([1, 2])):', "`tif p == 2:", "`t`tassert_eq(p, 2)", '',
            'func test_none(_p = use_parameters([1, 2])):', "`tpass", '', 'class TestInner:', "`textends GutTest", "`tfunc test_inside():", "`t`tpass", '') -join "`n")
        $r = Invoke-Kit (@('test', '-Runners', 'gut') + $results)
        $gut = @($r.runnerResults)[0]
        $unasserted = @($gut.warnings | Where-Object { $_.rule -eq 'test-without-assert' })
        $named = @($unasserted | ForEach-Object { $_.message -replace ' .*$' } | Sort-Object) -join ','
        Assert-True ([bool]$r.ok -and $gut.passed -eq 6 -and $gut.skipped -eq 1) "a suite with some tests that assert nothing passes ($($gut.passed) passed, $($gut.skipped) skipped)"
        Assert-True ($named -eq 'test_inside,test_none,test_nothing' -and @($unasserted | Where-Object { $_.file -ne 'res://test/test_empty.gd' }).Count -eq 0) "each has a test-without-assert warning with its name and file: $named"
        $log = Get-Content -LiteralPath (Join-Path $temp 'test-results/gut/gut.log') -Raw
        Assert-True ($log -match 'Risky/Pending\s+4\b') "GUT's own count agrees: three risky and one pending"
        Assert-True ((Get-Content -LiteralPath (Join-Path $temp 'test-results/summary.md') -Raw) -match 'test-without-assert.*test_nothing') 'the pull request comment names the test'
        $r = Invoke-Kit (@('test', '-Runners', 'gut', '-Filter', 'test_nothing') + $results)
        $gut = @($r.runnerResults)[0]
        Assert-True (-not $r.ok -and $r.error.code -eq 'tests-failed' -and $gut.reason -match '^no test asserted anything \(1 ' -and @($gut.warnings).Count -eq 1) "a run of only such a test is red: $($r.error.message)"
        Remove-Item -LiteralPath (Join-Path $game 'test/test_empty.gd')
        if (Test-Path -LiteralPath (Join-Path $game 'test/test_empty.gd.uid')) { Remove-Item -LiteralPath (Join-Path $game 'test/test_empty.gd.uid') }
        Set-Text 'test/test_jump.gd' $failing
        $r = Invoke-Kit (@('test') + $results)
        Assert-True (-not $r.ok) 'a failing tagged test'
        $r = Invoke-Kit (@('test', '-Runners', 'none') + $results)
        Assert-True ([bool]$r.ok) '-Runners none builds'
        Assert-Feature $false 'last full test run failed' 'then status, after the build-only run'

        # Edited while the run is going: started before the edit, so the run does not cover it.
        Set-Text 'test/test_jump.gd' $passing
        $job = Start-Process pwsh -PassThru -RedirectStandardOutput (Join-Path $temp 'mid.json') -RedirectStandardError (Join-Path $temp 'mid.log') `
            -ArgumentList "-NoProfile -NonInteractive -File `"$kit`" test -Json -Project `"$game`" -Results `"$(Join-Path $temp 'mid')`""
        # The import starts once the working tree is recorded.
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        while (-not $job.HasExited -and $clock.Elapsed.TotalSeconds -lt 60 -and -not (Select-String -LiteralPath (Join-Path $temp 'mid.log') -Pattern 'Godot import' -Quiet)) { Start-Sleep -Milliseconds 100 }
        Set-Text 'jump.gd' "extends RefCounted`nvar height = 5`n"
        $job.WaitForExit()
        $r = Get-Content -LiteralPath (Join-Path $temp 'mid.json') -Raw | ConvertFrom-Json
        Assert-True ([bool]$r.ok) "the run the edit went into passes ($($r.PSObject.Properties['error'] ? $r.error.message : 'ok'))"
        $line = Get-Content -LiteralPath $history | Select-Object -Last 1 | ConvertFrom-Json
        Assert-True ($line.scope.full -and $line.tree -and $line.tree -ne (Get-WorkingTreeId $game)) 'its history line has scope.full and the tree it started on'
        Assert-Feature $false 'changed since .*jump\.gd' 'status after an edit during the run'
        $gate = [ordered]@{ cwd = $game } | ConvertTo-Json -Compress -Depth 4 | & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'hooks/stop-gate.ps1') | ConvertFrom-Json
        Assert-True ($gate.decision -eq 'block' -and $gate.reason -match 'jump\.gd') "the Stop hook blocks it: $($gate.reason)"
        $r = Invoke-Kit (@('test') + $results)
        Assert-True ([bool]$r.ok) 'a run on the edited files passes'
        Assert-Feature $true '^$' 'and proves the feature'
        $gate = [ordered]@{ cwd = $game } | ConvertTo-Json -Compress -Depth 4 | & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'hooks/stop-gate.ps1') | Out-String
        Assert-True (-not $gate.Trim()) "and the Stop hook lets it through: $gate"
    }
} finally {
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}
if ($failures.Count) { throw "$($failures.Count) evidence check(s) failed" }
Write-Host 'evidence self-test passed'
# Some kit runs failed on purpose; GitHub's pwsh wrapper would exit with the last one's code.
exit 0
