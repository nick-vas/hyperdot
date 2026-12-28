#!/usr/bin/env pwsh
# Self-test of the GDScript sync test (ci/godot/templates/determinism/sync_test.gd): tests/sync-test-fixture runs it under
# GUT on a small simulation over 3,600 ticks. A complete one repeats at depth 1 and 7; a draw from the global generator is
# named at tick 1; a value refreshed every 8 ticks that save() leaves out passes at depth 1 and is named at depth 7;
# another order of a dictionary, an object in the state and values one bit apart are reported. Then the negative controls:
# a depth that is ignored must fail the stale value, and kept states that are not copied the stray draw.
# Needs Godot (GODOT_BIN, or the kit installs it).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$template = Join-Path $root 'ci/godot/templates/determinism/sync_test.gd'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}

# A game uses the template as a copy next to its tests; Find and Replace break the copy for a negative control.
function Invoke-SyncFixture([string]$Filter = '', [string]$Find = '', [string]$Replace = '') {
    $game = Join-Path ([IO.Path]::GetTempPath()) "synctest-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
    try {
        Copy-Item -Recurse -LiteralPath (Join-Path $PSScriptRoot 'sync-test-fixture') -Destination $game
        $text = Get-Content -LiteralPath $template -Raw
        if ($Find -and -not $text.Contains($Find)) { throw "the negative control's patch no longer applies: $Find" }
        [IO.File]::WriteAllText((Join-Path $game 'test/sync_test.gd'), $(if ($Find) { $text.Replace($Find, $Replace) } else { $text }))
        $results = Join-Path $game 'r'
        $arguments = @('test', '-Json', '-Quiet', '-Project', $game, '-Runners', 'gut', '-Results', $results)
        if ($Filter) { $arguments += '-Filter', $Filter }
        $json = pwsh -NoProfile -NonInteractive -File $kit @arguments 2>$null | ConvertFrom-Json
        $result = @($json.runnerResults | Where-Object runner -eq 'gut')
        $log = Join-Path $results 'gut/gut.log'
        return [pscustomobject]@{
            Ok = [bool]$json.ok; Passed = $(if ($result.Count) { $result[0].passed } else { 0 })
            Failures = @(if ($result.Count) { $result[0].failures | ForEach-Object { "$($_.name) $($_.message)" } })
            Log = $(if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log -Raw } else { "$($json | ConvertTo-Json -Depth 6)" })
        }
    } finally { if (Test-Path -LiteralPath $game) { Remove-Item -LiteralPath $game -Recurse -Force } }
}

$whole = Invoke-SyncFixture
Assert-True ($whole.Ok -and $whole.Passed -eq 6) "every scenario passes ($($whole.Passed) of 6): $($whole.Failures -join '; ')"
foreach ($line in [regex]::Matches($whole.Log, 'sync_test: .*')) { Write-Host "       $($line.Value.Trim())" }
$shallow = Invoke-SyncFixture 'test_a_stale_value_needs_the_whole_window' 'states.size() > depth + 1' 'states.size() > 2'
Assert-True (-not $shallow.Ok -and @($shallow.Failures -match 'stale_value').Count -gt 0) "a depth that is ignored fails the stale value: $($shallow.Failures -join '; ')"
$shared = Invoke-SyncFixture 'test_a_stray_random_draw_is_named' 'return state.duplicate(true) if state is Dictionary or _is_list(state) else state' 'return state'
Assert-True (-not $shared.Ok -and @($shared.Failures -match 'stray_random_draw').Count -gt 0) "states that are not copied fail the stray draw: $($shared.Failures -join '; ')"

if ($failures.Count) { Write-Host "`n$($failures.Count) sync test check(s) failed" -ForegroundColor Red; exit 1 }
Write-Host "`nsync test: all checks passed"
# The negative controls end with a kit run that fails on purpose; GitHub's pwsh wrapper would exit with its code.
exit 0
