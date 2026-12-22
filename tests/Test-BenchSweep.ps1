#!/usr/bin/env pwsh
# Self-test of bench -Sweep on tests/bench-fixture/sweep.tscn, whose frames take --cost=<ms> longer: one run per value, the
# game getting --cost=<value>, one bench.csv row each labelled "<-Label> cost=<value>", p99 rising with the value, a value
# over -BudgetMs marked rather than failed, a run that prints an engine error failing the sweep (bench-sweep-failed) after
# the other values ran, and -Sweep refused when malformed or given to another command. -Rounds runs the sweep again in
# reverse order, reports medians and each value's p99 range, and says whether a value differs from the first by more than
# its rounds vary; a sweep that no =sweep expectation covers warns (sweep.flagCheck), and a monitor covers values that are
# no counts: their place in the list, or a fraction or negative number as it is; -Rounds outside 1-20 or without -Sweep is refused. Headless (CPU timings), so it needs
# Godot (GODOT_BIN, or the kit installs it) but no display.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$fixture = Join-Path $PSScriptRoot 'bench-fixture'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
$temp = Join-Path ([IO.Path]::GetTempPath()) "bench-sweep-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
function Invoke-Sweep([string]$Results, [string[]]$Arguments) {
    $out = pwsh -NoProfile -NonInteractive -File $kit bench -Json -Quiet -Project $fixture -Results $Results -Scene res://sweep.tscn -Headless -Warmup 0.5 -Seconds 2 @Arguments 2>$null
    return $(if ($out) { $out | ConvertFrom-Json } else { $null })
}

try {
    # 0, 10 and 60 ms a frame, against a 40 ms budget: the first two within it, the last over it. The margins are wide
    # because the budget is held to p99, which a busy machine stretches.
    $results = Join-Path $temp 'ok'
    $d = Invoke-Sweep $results @('-Sweep', 'cost=0,10,60', '-BudgetMs', '40', '-Label', 'fixture')
    Assert-True ($d -and $d.ok) "a sweep whose last value is over the budget still passes: $(if ($d -and -not $d.ok) { $d.error | ConvertTo-Json -Depth 10 -Compress })"
    $s = $d.sweep
    Assert-True ($s.name -eq 'cost' -and (@($s.values) -join ',') -eq '0,10,60' -and @($s.rows).Count -eq 3) "one row per value: $(@($s.rows | ForEach-Object value) -join ',')"
    # The median follows the value; p99 is only held to the slowest one, since a busy machine stretches the tail of any run.
    $p50 = @($s.rows | ForEach-Object p50Ms); $p99 = @($s.rows | ForEach-Object p99Ms)
    Assert-True ($p50[0] -lt $p50[1] -and $p50[1] -lt $p50[2] -and $p50[1] -ge 10 -and $p50[2] -ge 25 -and $p99[2] -ge 25) "the frame time follows the value: p50 $($p50 -join ', '), p99 $($p99 -join ', ') ms"
    $last = @($s.rows)[2]
    Assert-True ($last.ok -and -not $last.withinLimits -and $last.code -eq 'bench-over-budget') "the value over the budget is marked: $($last | ConvertTo-Json -Depth 10 -Compress)"
    Assert-True ((@($s.withinLimits) -join ',') -eq '0,10' -and "$($s.lastWithinLimits)" -eq '10' -and $s.budgetMs -eq 40) "withinLimits and lastWithinLimits: $(@($s.withinLimits) -join ','), $($s.lastWithinLimits)"
    Assert-True (-not $d.PSObject.Properties['bench']) 'the sweep replaces the single run''s bench object'
    Assert-True ($s.rounds -eq 1 -and @($last.rounds).Count -eq 1 -and $null -eq @($s.rows)[0].vsFirst -and $null -eq $last.vsFirst.withinNoise -and $last.vsFirst.deltaMs -gt 0) "one round: no noise verdict, the difference still given: $($last.vsFirst | ConvertTo-Json -Depth 3 -Compress)"
    $rows = @(Import-Csv -LiteralPath (Join-Path $results 'bench.csv'))
    Assert-True ($rows.Count -eq 3 -and (@($rows | ForEach-Object label) -join '|') -eq 'fixture cost=0|fixture cost=10|fixture cost=60') "bench.csv has a labelled row per value: $(@($rows | ForEach-Object label) -join '|')"
    Assert-True (@('bench.cost-0.json', 'bench.cost-10.json', 'bench.cost-60.log' | Where-Object { -not (Test-Path -LiteralPath (Join-Path $results $_)) }).Count -eq 0 -and $last.result -like '*bench.cost-60.json') 'each run keeps its own result and log'

    # -Rounds 4: A B, B A, A B, B A; each round its own run and CSV row, the value's numbers the median of its rounds. 30 ms
    # a frame against none is a difference no round can blur, and 4 rounds each make it 2.9% likely by chance.
    $results = Join-Path $temp 'rounds'
    $d = Invoke-Sweep $results @('-Sweep', 'cost=0,30', '-Rounds', '4', '-Label', 'ab')
    Assert-True ($d -and $d.ok -and $d.sweep.rounds -eq 4 -and @($d.sweep.rows).Count -eq 2) "-Rounds 4 passes: $(if ($d -and -not $d.ok) { $d.error | ConvertTo-Json -Depth 10 -Compress })"
    $rows = @(Import-Csv -LiteralPath (Join-Path $results 'bench.csv'))
    $order = 'ab cost=0 round 1|ab cost=30 round 1|ab cost=30 round 2|ab cost=0 round 2|ab cost=0 round 3|ab cost=30 round 3|ab cost=30 round 4|ab cost=0 round 4'
    Assert-True ((@($rows | ForEach-Object label) -join '|') -eq $order) "every other round runs in reverse order: $(@($rows | ForEach-Object label) -join '|')"
    Assert-True (@('bench.cost-0-r1.json', 'bench.cost-30-r4.json' | Where-Object { -not (Test-Path -LiteralPath (Join-Path $results $_)) }).Count -eq 0) 'each round keeps its own result'
    if ($d -and $d.ok) {
        $a, $b = @($d.sweep.rows)
        $p50s = @($b.rounds | ForEach-Object p50Ms | Sort-Object)
        Assert-True ((@($b.rounds | ForEach-Object round) -join ',') -eq '1,2,3,4' -and [math]::Abs($b.p50Ms - ($p50s[1] + $p50s[2]) / 2) -lt 0.01) "a value's p50 is the median of its rounds: $($b.p50Ms) from $($p50s -join ', ')"
        Assert-True ($b.p99Range.min -le $b.p99Ms -and $b.p99Ms -le $b.p99Range.max -and $a.p99Range.max -lt $b.p99Range.min) "p99Range holds the rounds: $($a.p99Range | ConvertTo-Json -Depth 3 -Compress) and $($b.p99Range | ConvertTo-Json -Depth 3 -Compress)"
        Assert-True ($null -eq $a.vsFirst -and $b.vsFirst.deltaMs -gt 15 -and $b.vsFirst.withinNoise -eq $false -and $b.vsFirst.chancePercent -eq 2.9) "a difference beyond the noise is called so: $($b.vsFirst | ConvertTo-Json -Depth 3 -Compress)"
    }
    # 2 rounds each: even a clear separation happens by chance a third of the time, so there is no verdict.
    $d = Invoke-Sweep (Join-Path $temp 'two') @('-Sweep', 'cost=0,30', '-Rounds', '2')
    $b = if ($d -and $d.ok) { @($d.sweep.rows)[1] } else { $null }
    Assert-True ($b -and $null -eq $b.vsFirst.withinNoise -and $b.vsFirst.chancePercent -eq 33.3) "2 rounds are too few to tell: $(if ($b) { $b.vsFirst | ConvertTo-Json -Depth 3 -Compress })"

    # A value whose run prints an engine error: the sweep runs every value, then fails naming it.
    $d = Invoke-Sweep (Join-Path $temp 'error') @('-Sweep', 'cost=0,error,5')
    Assert-True ($d -and $d.error.code -eq 'bench-sweep-failed' -and $d.error.message -match 'cost=error failed \(engine-errors\)') "an engine error fails the sweep: $(if ($d) { $d.error | ConvertTo-Json -Depth 10 -Compress })"
    $rows = @($d.sweep.rows)
    Assert-True ($rows.Count -eq 3 -and $rows[0].ok -and -not $rows[1].ok -and $rows[2].ok -and $null -ne $rows[2].p99Ms) "the values after it still ran: $(@($rows | ForEach-Object { "$($_.value)=$($_.ok)" }) -join ', ')"
    Assert-True ($null -eq $d.sweep.lastWithinLimits -or "$($d.sweep.lastWithinLimits)" -eq '0') "lastWithinLimits stops at the failed value: $($d.sweep.lastWithinLimits)"

    # A failing sweep in a folder that already holds an earlier sweep's results must not report that sweep's numbers.
    # A Godot stand-in refuses only the benchmark run (the import and the rest go to the real one).
    if (-not $IsWindows) {
        foreach ($lib in 'Common', 'Setup') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
        $realGodot = $env:GODOT_BIN
        if (-not $realGodot) {
            $detected = pwsh -NoProfile -NonInteractive -File $kit detect -Json -Project $fixture 2>$null | ConvertFrom-Json
            $version, $release = $detected.godotVersion -split '-', 2
            $realGodot = (Get-GodotPaths $version ($release ? $release : 'stable') ([bool]$detected.csharp)).Bin
        }
        $wrapper = Join-Path $temp 'godot-no-bench.sh'
        Set-Content -LiteralPath $wrapper -Value "#!/bin/sh`ncase `"`$*`" in *--bench-seconds*) exit 1;; esac`nexec '$realGodot' `"`$@`"" -Encoding ascii
        chmod +x $wrapper
        $savedBin = $env:GODOT_BIN; $savedInstalled = $env:HYPERDOT_INSTALLED
        try {
            $env:GODOT_BIN = $wrapper; $env:HYPERDOT_INSTALLED = $null
            $d = Invoke-Sweep $results @('-Sweep', 'cost=0,10')
        } finally { $env:GODOT_BIN = $savedBin; $env:HYPERDOT_INSTALLED = $savedInstalled }
        $rows = if ($d -and $d.PSObject.Properties['sweep']) { @($d.sweep.rows) } else { @() }
        Assert-True ($d -and $d.error.code -eq 'bench-sweep-failed' -and $rows.Count -eq 2) "a sweep whose runs all fail fails: $(if ($d) { $d.error | ConvertTo-Json -Depth 10 -Compress })"
        Assert-True (@($rows | Where-Object { $_.ok -or $null -ne $_.p99Ms -or $null -ne $_.result }).Count -eq 0) "failed rows carry no numbers from the earlier sweep: $($rows | ConvertTo-Json -Depth 5 -Compress)"
    }

    # Whether the game read the flag (#482). It reads no --nothing: the sweep is clean, so it must say nothing was checked.
    $d = Invoke-Sweep (Join-Path $temp 'unread') @('-Sweep', 'nothing=1,2')
    $check = if ($d -and $d.PSObject.Properties['sweep']) { $d.sweep.flagCheck } else { $null }
    Assert-True ($d.ok -and $check -and @($check.checkedBy).Count -eq 0 -and $check.warning -match '--nothing' -and $check.warning -match '<group>=sweep') "a sweep nothing checks warns: $($check | ConvertTo-Json -Depth 5 -Compress)"
    $d = Invoke-Sweep (Join-Path $temp 'tier') @('-Sweep', 'tier=low,medium,high', '-Expect', 'monitor:fixture/tier=sweep')
    $check = if ($d -and $d.PSObject.Properties['sweep']) { $d.sweep.flagCheck } else { $null }
    Assert-True ($d.ok -and $check -and $null -eq $check.warning -and $check.mapping -eq 'index' -and (@($check.checkedBy) -join ',') -eq 'monitor:fixture/tier') "words are expected as their place in the list: $(if ($d.ok) { $check | ConvertTo-Json -Depth 5 -Compress } else { $d.error.message })"
    # The game reads --tier, not --quality: its monitor stays at 0, which only the first value expects.
    $d = Invoke-Sweep (Join-Path $temp 'ignored') @('-Sweep', 'quality=low,medium,high', '-Expect', 'monitor:fixture/tier=sweep')
    $rows = if ($d -and $d.PSObject.Properties['sweep']) { @($d.sweep.rows) } else { @() }
    Assert-True ($d.error.code -eq 'bench-sweep-failed' -and $rows.Count -eq 3 -and $rows[0].ok -and $rows[1].code -eq 'bench-subject-missing' -and $rows[2].code -eq 'bench-subject-missing' -and $d.error.message -match '=sweep expects 0 for low, 1 for medium, 2 for high') "a game that ignores a flag of words fails: $($d.error.message)"
    $d = Invoke-Sweep (Join-Path $temp 'same') @('-Sweep', 'scale=1,1.0', '-Expect', 'monitor:fixture/scale=sweep')
    Assert-True ($d.error.code -eq 'invalid-arguments') "values that are one number are refused: $($d.error.message)"
    $d = Invoke-Sweep (Join-Path $temp 'tiny') @('-Sweep', 'scal=0.000005,2', '-GameArgs', '--scale=0', '-Expect', 'monitor:fixture/scale=sweep')
    Assert-True (-not $d.ok -and -not @($d.sweep.rows)[0].ok) "a monitor that reads 0 does not meet a tiny fraction: $($d.error.message)"
    $d = Invoke-Sweep (Join-Path $temp 'scale') @('-Sweep', 'scale=-1.5,0.1,16777216000', '-Expect', 'monitor:fixture/scale=sweep')
    Assert-True ($d.ok -and $d.sweep.flagCheck.mapping -eq 'value') "fractions and negative numbers are expected as they are: $(if (-not $d.ok) { $d.error.message })"

    # Refused before any setup.
    foreach ($bad in @('cost', 'cost=', '=1,2', 'cost=1,1', 'bench-seconds=1,2')) {
        $d = Invoke-Sweep (Join-Path $temp 'bad') @('-Sweep', $bad)
        Assert-True ($d -and $d.error.code -eq 'invalid-arguments') "-Sweep '$bad' is refused: $(if ($d) { $d.error.code })"
    }
    foreach ($bad in @(@('-Rounds', '2'), @('-Sweep', 'cost=0,5', '-Rounds', '0'), @('-Sweep', 'cost=0,5', '-Rounds', '21'))) {
        $d = Invoke-Sweep (Join-Path $temp 'bad') $bad
        Assert-True ($d -and $d.error.code -eq 'invalid-arguments') "$($bad -join ' ') is refused: $(if ($d) { $d.error.message })"
    }
    # The refusal names the values as given ($Matches is overwritten by the space check in between).
    $d = Invoke-Sweep (Join-Path $temp 'bad') @('-Sweep', 'particles=100 0,5000')
    Assert-True ($d -and $d.error.code -eq 'invalid-arguments' -and $d.error.message -match "one with spaces: '100 0,5000'") "the refusal shows the values: $(if ($d) { $d.error.message })"
    $out = pwsh -NoProfile -NonInteractive -File $kit shot -Json -Project $fixture -Sweep 'cost=1,2' 2>$null
    $d = if ($out) { $out | ConvertFrom-Json } else { $null }
    Assert-True ($d -and $d.error.code -eq 'invalid-arguments' -and $d.error.message -match 'for bench') "-Sweep on shot is refused: $(if ($d) { $d.error.message })"
} finally {
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures.Count) { throw "$($failures.Count) bench sweep check(s) failed" }
Write-Host 'bench sweep self-test passed'
# The sweeps above failed on purpose; GitHub's pwsh wrapper would exit with their code.
exit 0
