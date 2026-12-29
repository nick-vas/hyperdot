#!/usr/bin/env pwsh
# Self-test of the netsim harness (ci/godot/templates/netsim): Godot's SceneMultiplayer, MultiplayerSpawner,
# MultiplayerSynchronizer and RPCs for a host and clients in one process, over a simulated network from one seed.
# tests/netsim-fixture runs the GDScript harness under GUT (22 scenarios, and 7 of lag_proxy.gd: a real WebSocket server with an auth_callback behind the TCP relay), tests/netsim-fixture-cs its C# twin under
# gdUnit4 (18): the same seed gives the same traffic, a late joiner gets the world, a property left out of the replication
# config shows as differences, reliable broadcasts run once on every peer the caller knew, moving players never freeze,
# nor do players that stop and start, outages and hitches recover under the timeout and disconnect past it (outages at
# both ends of a link add up, and catch packets on their way), leaving and closing reach the others, a client that leaves
# while joining never arrives, stalls and a slow upload settle, a misspelled property and a synchronizer interval (timed
# by the wall clock) are reported. Then the negative controls: a harness that loses reliable packets must fail the RPC
# scenario, one that ignores the seed the traffic scenario (both languages), and one that counts every still frame the
# stop-and-start scenario, each by name.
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
    try {
        return Invoke-NetSimCopy $game $Fixture $Pattern $Runner $Filter $File $Find $Replace
    }
    finally {
        if (Test-Path -LiteralPath $game) { Remove-Item -LiteralPath $game -Recurse -Force }
    }
}

function Invoke-NetSimCopy([string]$Game, [string]$Fixture, [string]$Pattern, [string]$Runner, [string]$Filter, [string]$File, [string]$Find, [string]$Replace) {
    $game = $Game
    Copy-Item -Recurse -LiteralPath (Join-Path $PSScriptRoot $Fixture) -Destination $game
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
    # The kit's log goes to stderr; kept, so a run that never reached its tests says why.
    $stderr = Join-Path $game 'kit.stderr'
    $json = pwsh -NoProfile -NonInteractive -File $kit @arguments 2>$stderr | ConvertFrom-Json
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
        Stderr = (@(Get-Content -LiteralPath $stderr -Tail 15) -join "`n")
    }
    return $run
}

function Get-Counts($Run) {
    if ($null -eq $Run.Runner) { return "no runner result: $($Run.Error.code) $($Run.Error.message)`n$($Run.Stderr)" }
    return "$($Run.Runner.passed) of $($Run.Runner.total) passed$(if ($Run.Failures.Count) { ': ' + ($Run.Failures -join '; ') })"
}

# --- GDScript, GUT -----------------------------------------------------------------------------------------------------
$gd = Invoke-NetSim 'netsim-fixture' '*.gd' 'gut' ''
Assert-True ($gd.Ok -and $gd.Runner.total -eq 29 -and $gd.Runner.passed -eq 29) "GDScript: every scenario passes ($(Get-Counts $gd))"
$speed = [regex]::Match($gd.Log, 'netsim: (\d+) frames, 4 peers, (\d+) ms')
Assert-True ($speed.Success -and [int]$speed.Groups[1].Value -ge 700) "GDScript: 700 frames of 4 peers run and are timed ($($speed.Value))"
# A clean teardown frees every node, peer and SceneMultiplayer: nothing leaks and the engine reports nothing.
$engine = @($gd.Log -split "`r?`n" | Where-Object { $_ -match '^(ERROR|WARNING|SCRIPT ERROR):|leaked at exit|Leaked instance' })
Assert-True ($engine.Count -eq 0) "GDScript: no engine error, warning or leak$(if ($engine.Count) { ': ' + ($engine -join ' | ') })"

$lossy = Invoke-NetSim 'netsim-fixture' '*.gd' 'gut' 'test_reliable_broadcast_runs_once_on_every_peer_the_caller_knew' 'net_sim.gd' "`tif not reliable:" "`tif true:"
Assert-True (-not $lossy.Ok -and @($lossy.Failures -match 'ran 0 times on peer').Count -gt 0) "GDScript: a harness that loses reliable packets fails the RPC scenario ($(Get-Counts $lossy))"
$unseeded = Invoke-NetSim 'netsim-fixture' '*.gd' 'gut' 'test_same_seed_same_traffic' 'net_sim.gd' '_rng.seed = seed_value' '_rng.randomize()'
Assert-True (-not $unseeded.Ok -and @($unseeded.Failures -match 'the same seed gives the same traffic').Count -gt 0) "GDScript: a harness that ignores the seed fails the traffic scenario ($(Get-Counts $unseeded))"
# Counting every frame a peer saw a node still, not only those its authority moved it, flags a player that stops and starts.
$still = Invoke-NetSim 'netsim-fixture' '*.gd' 'gut' 'test_players_that_stop_and_start_are_not_frozen' 'net_sim.gd' "`t`t`t`telif moved:" "`t`t`t`telse:"
Assert-True (-not $still.Ok -and @($still.Failures -match 'stand still for').Count -gt 0) "GDScript: a harness that counts every still frame fails the stop-and-start scenario ($(Get-Counts $still))"

# The relay: one that adds no delay fails the round trip, one that lets data through a blackout fails that scenario.
$noLag = Invoke-NetSim 'netsim-fixture' '*.gd' 'gut' 'test_websocket_with_auth_sees_the_latency' 'lag_proxy.gd' '(latency + randf() * jitter)' '(0.0)'
Assert-True (-not $noLag.Ok -and @($noLag.Failures -match "the round trip has the relay's 300 ms").Count -gt 0) "GDScript: a relay that adds no latency fails the round trip ($(Get-Counts $noLag))"
$noBlackout = Invoke-NetSim 'netsim-fixture' '*.gd' 'gut' 'test_a_blackout_drops_nobody_and_loses_nothing' 'lag_proxy.gd' 'if now < _blackout_until:' 'if false:'
Assert-True (-not $noBlackout.Ok -and @($noBlackout.Failures -match 'nothing passes during the blackout').Count -gt 0) "GDScript: a relay with no blackout fails that scenario ($(Get-Counts $noBlackout))"

# --- C#, gdUnit4 -------------------------------------------------------------------------------------------------------
$cs = Invoke-NetSim 'netsim-fixture-cs' '*.cs' 'gdunit4' ''
Assert-True ($cs.Ok -and $cs.Runner.total -eq 24 -and $cs.Runner.passed -eq 24) "C#: every scenario passes ($(Get-Counts $cs))"

$lossy = Invoke-NetSim 'netsim-fixture-cs' '*.cs' 'gdunit4' 'FullyQualifiedName~Reliable_broadcast' 'NetSim.cs' 'if (!reliable)' 'if (true)'
Assert-True (-not $lossy.Ok -and @($lossy.Failures -match 'ran 0 times on peer').Count -gt 0) "C#: a harness that loses reliable packets fails the RPC scenario ($(Get-Counts $lossy))"
$unseeded = Invoke-NetSim 'netsim-fixture-cs' '*.cs' 'gdunit4' 'FullyQualifiedName~Same_seed_same_traffic' 'NetSim.cs' '_rng = new Random(Settings.Seed);' '_rng = new Random();'
Assert-True (-not $unseeded.Ok -and @($unseeded.Failures -match 'the same seed gives the same traffic').Count -gt 0) "C#: a harness that ignores the seed fails the traffic scenario ($(Get-Counts $unseeded))"

if ($failures.Count) {
    Write-Host "`n$($failures.Count) netsim check(s) failed" -ForegroundColor Red
    exit 1
}
Write-Host "`nnetsim: all checks passed"
# The negative controls end with a kit run that fails on purpose; GitHub's pwsh wrapper would exit with its code.
exit 0
