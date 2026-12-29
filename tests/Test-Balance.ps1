#!/usr/bin/env pwsh
# Self-test of the balance simulation (ci/godot/templates/balance): a small duel, tests/balance-fixture, is played by bots.
# The report must be examples/csharp's balance-report.json, value for value, which BalanceSimTests holds the C# twin to, so
# the two languages cannot drift apart. The fixture's own GUT gate passes with fair weapons and names the group with the
# weak dagger; each mistake in balance.json is named, an error in the rules stops the run, a fight without an end fails.
# Then the negative control: a copy that ignores the seed gives another report.
# Needs Godot (GODOT_BIN, or the kit installs it).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$core = Join-Path $root 'examples/csharp/tests/Example.Core.Tests'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
$game = Join-Path ([IO.Path]::GetTempPath()) "balance-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
$tools = Join-Path $game 'tools/balance'

function Set-Balance([scriptblock]$Change = {}) {
    $config = Get-Content -LiteralPath (Join-Path $core 'balance-example.json') -Raw | ConvertFrom-Json -AsHashtable
    & $Change $config
    Set-Content -LiteralPath (Join-Path $game 'balance.json') -Value ($config | ConvertTo-Json -Depth 20)
}

function Invoke-Gate {
    $json = pwsh -NoProfile -NonInteractive -File $kit test -Json -Quiet -Project $game -Runners gut -Results (Join-Path $game 'r') 2>$null | ConvertFrom-Json
    $gut = @($json.runnerResults | Where-Object runner -eq 'gut')
    [pscustomobject]@{
        Ok = [bool]$json.ok; Passed = $(if ($gut.Count) { $gut[0].passed } else { 0 })
        Failures = @(if ($gut.Count) { $gut[0].failures | ForEach-Object { "$($_.name) $($_.message)" } } else { $json | ConvertTo-Json -Depth 6 })
    }
}

# The command line of a game: its exit code, and the report on its last line.
function Invoke-Balance([string[]]$Options = @()) {
    $lines = @(& $script:godot --headless --path $game --script res://tools/balance/balance_run.gd -- @Options 2>$null)
    $code = $LASTEXITCODE
    $last = @($lines | Where-Object { "$_".StartsWith('{') } | Select-Object -Last 1)
    [pscustomobject]@{ Code = $code; Text = "$last"; Report = $(if ($last.Count) { $last[0] | ConvertFrom-Json } else { $null }) }
}
function Get-Shape([string]$Json) { $Json | ConvertFrom-Json | ConvertTo-Json -Depth 20 -Compress }

try {
    Copy-Item -Recurse -LiteralPath (Join-Path $PSScriptRoot 'balance-fixture') -Destination $game
    foreach ($file in @(Get-ChildItem -LiteralPath (Join-Path $root 'ci/godot/templates/balance') -File -Filter '*.gd')) { Copy-Item -LiteralPath $file.FullName -Destination $tools }

    Set-Balance
    $weak = Invoke-Gate
    Assert-True (-not $weak.Ok -and @($weak.Failures -match 'weapon: gap is 0\.3935, wanted at most 0\.15').Count -eq 1 -and $weak.Failures.Count -eq 1) "the gate names the group of the weak dagger, and nothing else fails: $($weak.Failures -join '; ')"
    # The gate's run installed Godot when there was none.
    $script:godot = if ($env:GODOT_BIN -and (Test-Path -LiteralPath $env:GODOT_BIN)) { $env:GODOT_BIN } else {
        Get-ChildItem -LiteralPath $(if ($env:GODOT_TOOLS_DIR) { $env:GODOT_TOOLS_DIR } else { Join-Path $HOME '.hyperdot' }) -Recurse -File |
            Where-Object { $_.Name -match '^Godot_v[\d.]+-stable(_mono)?_(linux\.x86_64|linux\.arm64|win64_console\.exe)$' } | Sort-Object { $_.Name -match '_mono' } |
            Select-Object -First 1 | ForEach-Object FullName
    }
    $as = Join-Path $game 'report.json'
    $run = Invoke-Balance "--out=$as"
    $wanted = Get-Content -LiteralPath (Join-Path $core 'balance-report.json') -Raw
    Assert-True ($run.Code -eq 1 -and (Get-Shape $run.Text) -ceq (Get-Shape $wanted)) "the report is the C# twin's, and the exit code 1: $($run.Code)"
    Assert-True ((Test-Path -LiteralPath $as) -and (Get-Shape (Get-Content -LiteralPath $as -Raw)) -ceq (Get-Shape $wanted)) '--out writes the same report'
    $other = Invoke-Balance '--seed=7', '--games=500'
    Assert-True ($other.Report.seed -eq 7 -and @($other.Report.scenarios)[0].games -eq 500 -and (Invoke-Balance '--seed=7', '--games=500').Text -ceq $other.Text) 'another seed and fewer games: the same twice'
    foreach ($case in @(
            @('--games=many', 'invalid-balance', "'games' needs a whole number"), @('--game=5', 'invalid-arguments', '--game=5'),
            @('--config=res://none.json', 'invalid-balance', 'missing or not a JSON object'), @('--out=/no/such/folder/r.json', 'invalid-arguments', 'cannot write'))) {
        $bad = Invoke-Balance $case[0]
        Assert-True ($bad.Code -eq 2 -and $bad.Report.error.code -eq $case[1] -and $bad.Report.error.message.Contains($case[2])) "$($case[0]) measures nothing: exit $($bad.Code), $($bad.Text)"
    }

    Set-Balance { param($c) foreach ($s in $c.scenarios) { if ($s.name -eq 'mashing') { $s.bot = 'coward' } } }
    $stalemate = Invoke-Balance
    Assert-True ($stalemate.Code -eq 1 -and @($stalemate.Report.failed -match '^mashing: unfinished is 1\.0, wanted at most 0\.0').Count -eq 1) "a fight nobody can finish fails by name: $($stalemate.Report.failed -join '; ')"

    $duel = Join-Path $tools 'duel_rules.gd'; $rules = Get-Content -LiteralPath $duel -Raw
    Set-Balance
    Set-Content -LiteralPath $duel -Value $rules.Replace('"dagger": [3, 5, 1.0]', '"dagger": [4, 6, 1.0]').Replace('"axe": [7, 13, 0.55]', '"axe": [6, 11, 0.6]')
    $fair = Invoke-Gate
    Assert-True ($fair.Ok -and $fair.Passed -eq 7) "with fair weapons every test passes ($($fair.Passed) of 7): $($fair.Failures -join '; ')"
    Set-Content -LiteralPath $duel -Value $rules.Replace('state.potions -= 1', 'state.potions -= state.flasks')
    $broken = Invoke-Balance
    Assert-True ($broken.Code -eq 2 -and $broken.Report.error.code -eq 'balance-rules-failed' -and $broken.Report.error.message -match "^sword: .*flasks.*duel_rules\.gd:\d+") "an error in the rules stops the run: $($broken.Text)"
    Set-Content -LiteralPath $duel -Value $rules

    $sim = Join-Path $tools 'balance_sim.gd'; $text = Get-Content -LiteralPath $sim -Raw
    if (-not $text.Contains('Luck.mix(seed_value, ')) { throw 'the negative control no longer applies to balance_sim.gd' }
    Set-Content -LiteralPath $sim -Value $text.Replace('Luck.mix(seed_value, ', 'Luck.mix(Time.get_ticks_usec(), ')
    Assert-True ((Get-Shape (Invoke-Balance).Text) -cne (Get-Shape $wanted)) 'a copy that ignores the seed gives another report'
} finally { if (Test-Path -LiteralPath $game) { Remove-Item -LiteralPath $game -Recurse -Force } }

if ($failures.Count) { Write-Host "`n$($failures.Count) balance check(s) failed" -ForegroundColor Red; exit 1 }
Write-Host "`nbalance simulation: all checks passed"
# The checks above end with a Godot run that fails on purpose; GitHub's pwsh wrapper would exit with its code.
exit 0
