#!/usr/bin/env pwsh
# Self-test of the netsim harness (ci/godot/templates/netsim): Godot's SceneMultiplayer, MultiplayerSpawner,
# MultiplayerSynchronizer and RPCs for a host and clients in one process, over a simulated network from one seed.
# tests/netsim-fixture runs the GDScript harness under GUT (13 scenarios), tests/netsim-fixture-cs its C# twin under
# gdUnit4 (12): the same seed gives the same traffic, a late joiner gets the world, a property left out of the replication
# config shows as differences, reliable broadcasts run once on every peer the caller knew, moving players never freeze,
# outages and hitches recover under the timeout and disconnect past it, leaving and closing reach the others, and a
# synchronizer interval (timed by the wall clock) is refused. Then the negative controls: a harness that loses reliable
# packets must fail the RPC scenario, and one that ignores the seed must fail the traffic scenario, each by name.
# Needs Godot (GODOT_BIN, or the kit installs it); the C# half needs .NET and Godot mono.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$templates = Join-Path $root 'ci/godot/templates/netsim'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}

# A game uses the harness as a copy next to its tests. File, Find and Replace break the copy for a negative control.
function Invoke-NetSim([string]$Fixture, [string]$Pattern, [string]$Runner, [string]$Filter, [string]$File = '', [string]$Find = '', [string]$Replace = '') {
    $game = Join-Path ([IO.Path]::GetTempPath()) "netsim-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
    Copy-Item -Recurse (Join-Path $PSScriptRoot $Fixture) $game
    foreach ($template in @(Get-ChildItem -LiteralPath $templates -File -Filter $Pattern)) {
        Copy-Item -LiteralPath $template.FullName (Join-Path $game "test/$($template.Name)")
    }
    if ($File) {
        $path = Join-Path $game "test/$File"
        $text = Get-Content -LiteralPath $path -Raw
        if (-not $text.Contains($Find)) { throw "the negative control's patch no longer applies to $File`: $Find" }
        [IO.File]::WriteAllText($path, $text.Replace($Find, $Replace))
    }
    $results = Join-Path $game 'r'
    $arguments = @('test', '-Json', '-Quiet', '-Project', $game, '-Runners', $Runner, '-Results', $results)
    if ($Filter) { $arguments += '-Filter', $Filter }
    $json = pwsh -NoProfile -NonInteractive -File $kit @arguments 2>$null | ConvertFrom-Json
    $result = @($json.runnerResults | Where-Object runner -eq $Runner)
    # GUT's log has what the tests print. (gdUnit4 keeps a test's output in the .trx only now and then: on a fresh
    # project it was missing, so the C# speed scenario asserts its own limit instead of printing for this script.)
    $log = Join-Path $results "$Runner/$Runner.log"
    $failed = [System.Collections.Generic.List[string]]::new()
    foreach ($failure in @(if ($result.Count) { $result[0].failures })) { $failed.Add("$($failure.name) $($failure.message)") }
    $run = [pscustomobject]@{
        Ok = [bool]$json.ok; Error = $(if ($json.PSObject.Properties['error']) { $json.error } else { $null })
        Runner = $(if ($result.Count) { $result[0] } else { $null }); Failures = $failed
        Log = $(if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log -Raw } else { '' })
    }
    Remove-Item -LiteralPath $game -Recurse -Force
    return $run
}

function Get-Counts($Run) {
    if ($null -eq $Run.Runner) { return "no $($Run.Error.code) $($Run.Error.message)" }
    return "$($Run.Runner.passed) of $($Run.Runner.total) passed$(if ($Run.Failures.Count) { ': ' + ($Run.Failures -join '; ') })"
}

# --- GDScript, GUT -----------------------------------------------------------------------------------------------------
$gd = Invoke-NetSim 'netsim-fixture' '*.gd' 'gut' ''
Assert-True ($gd.Ok -and $gd.Runner.total -eq 13 -and $gd.Runner.passed -eq 13) "GDScript: every scenario passes ($(Get-Counts $gd))"
$speed = [regex]::Match($gd.Log, 'netsim: (\d+) frames, 4 peers, (\d+) ms')
Assert-True ($speed.Success -and [int]$speed.Groups[1].Value -ge 700) "GDScript: 700 frames of 4 peers run and are timed ($($speed.Value))"
# A clean teardown frees every node, peer and SceneMultiplayer: nothing leaks and the engine reports nothing.
$engine = @($gd.Log -split "`r?`n" | Where-Object { $_ -match '^(ERROR|WARNING|SCRIPT ERROR):|leaked at exit|Leaked instance' })
Assert-True ($engine.Count -eq 0) "GDScript: no engine error, warning or leak$(if ($engine.Count) { ': ' + ($engine -join ' | ') })"

$lossy = Invoke-NetSim 'netsim-fixture' '*.gd' 'gut' 'test_reliable_broadcast_runs_once_on_every_peer_the_caller_knew' 'net_sim.gd' "`tif not reliable:" "`tif true:"
Assert-True (-not $lossy.Ok -and @($lossy.Failures -match 'ran 0 times on peer').Count -gt 0) "GDScript: a harness that loses reliable packets fails the RPC scenario ($(Get-Counts $lossy))"
$unseeded = Invoke-NetSim 'netsim-fixture' '*.gd' 'gut' 'test_same_seed_same_traffic' 'net_sim.gd' '_rng.seed = seed_value' '_rng.randomize()'
Assert-True (-not $unseeded.Ok -and @($unseeded.Failures -match 'the same seed gives the same traffic').Count -gt 0) "GDScript: a harness that ignores the seed fails the traffic scenario ($(Get-Counts $unseeded))"

# --- C#, gdUnit4 -------------------------------------------------------------------------------------------------------
$cs = Invoke-NetSim 'netsim-fixture-cs' '*.cs' 'gdunit4' ''
Assert-True ($cs.Ok -and $cs.Runner.total -eq 12 -and $cs.Runner.passed -eq 12) "C#: every scenario passes ($(Get-Counts $cs))"

$lossy = Invoke-NetSim 'netsim-fixture-cs' '*.cs' 'gdunit4' 'FullyQualifiedName~Reliable_broadcast' 'NetSim.cs' 'if (!reliable)' 'if (true)'
Assert-True (-not $lossy.Ok -and @($lossy.Failures -match 'ran 0 times on peer').Count -gt 0) "C#: a harness that loses reliable packets fails the RPC scenario ($(Get-Counts $lossy))"

if ($failures.Count) {
    Write-Host "`n$($failures.Count) netsim check(s) failed" -ForegroundColor Red
    exit 1
}
Write-Host "`nnetsim: all checks passed"
