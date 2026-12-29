#!/usr/bin/env pwsh
# Self-test of validate's check of a scene's structure on tests/orphan-fixture, what a bad merge leaves: each bad_*.tscn must fail and
# name what is wrong, with its file and line, and every other file must pass, good_uses_bad.tscn among them, which only
# instances a broken scene, and good_recovered.tscn, whose moved node Godot finds again by its unique id. Needs Godot.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$expected = [ordered]@{
    'bad_merge.tscn'              = @(5, 'node N is saved under P')
    'bad_order.tscn'              = @(5, 'node N is saved under P')
    'bad_deep.tscn'               = @(7, 'node N is saved under A/Gone')
    'bad_instance_child.tscn'     = @(9, 'node Glove is saved under Part/Leg')
    'bad_inherited.tscn'          = @(7, 'node Glove is saved under Leg')
    'bad_instance_override.tscn'  = @(9, 'the scene changes Part/Leg')
    'bad_inherited_override.tscn' = @(7, 'the scene changes Leg')
    'bad_twins.tscn'              = @(7, 'the scene saves two nodes at A')
    'bad_shared_handler.tscn'     = @(8, 'the connection of pressed to hide() names Panel/Quit')
    'bad_inherited_twin.tscn'     = @(7, 'the scene saves two nodes at Arm')
    'bad_instance_twin.tscn'      = @(9, 'the scene saves two nodes at Part/Arm')
    'bad_signal.tscn'             = @($null, 'no_such_signal')
    'bad_renamed.tscn'            = @(12, 'the connection of visibility_changed to hide() names Part/Body/Hand')
    'bad_renamed_deep.tscn'       = @(9, 'the connection of visibility_changed to hide() names Mid/Part/Body/Hand')
    'bad_connection.tscn'         = @(8, 'the connection of pressed to hide() names Panel/Quit')
}
$failures = [System.Collections.Generic.List[string]]::new()
$found = @{}; $passed = 0
$work = Join-Path ([IO.Path]::GetTempPath()) "orphan-$PID"
# The result lists ten failures at most: two runs on a copy, each without the other's broken scenes and what instances them.
$second = 'bad_inherited_twin.tscn', 'bad_instance_twin.tscn', 'bad_shared_handler.tscn', 'bad_signal.tscn', 'bad_twins.tscn'
try {
    foreach ($part in 1, 2) {
        $game = Join-Path $work "game$part"
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'orphan-fixture') -Destination (New-Item -ItemType Directory -Force $work) -Recurse
        Rename-Item -LiteralPath (Join-Path $work 'orphan-fixture') -NewName "game$part"
        foreach ($file in @(Get-ChildItem -LiteralPath $game -File -Filter '*.tscn')) {
            if ($(if ($part -eq 1) { $file.Name -in $second } else { $file.Name -notin $second -and $file.Name -ne 'part.tscn' })) { Remove-Item -LiteralPath $file.FullName }
        }
        # A path with a space and parentheses keeps its line too.
        if ($part -eq 2) { New-Item -ItemType Directory (Join-Path $game 'my level (a)') | Out-Null; Move-Item -LiteralPath (Join-Path $game 'bad_shared_handler.tscn') -Destination (Join-Path $game 'my level (a)/bad_shared_handler.tscn') }
        $json = & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') test -Project $game -Runners validate -Results (Join-Path $work "results$part") -Json 2>$null
        $run = @(($json | Out-String | ConvertFrom-Json).runnerResults)[0]
        $passed += $run.passed
        foreach ($f in @($run.failures)) {
            $name = [IO.Path]::GetFileName("$($f.name)")
            $found[$name] = $f
            if ([IO.Path]::GetFileName("$($f.file)") -ne $name) { $failures.Add("${name}: its failure names the file $($f.file)") }
        }
    }
} finally { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
foreach ($name in $expected.Keys) {
    if (-not $found.ContainsKey($name)) { $failures.Add("$name should fail"); continue }
    $line, $says = $expected[$name]
    if ($found[$name].line -ne $line -or -not "$($found[$name].message)".Contains($says)) { $failures.Add("${name}: expected line $line and '$says', got line $($found[$name].line): $($found[$name].message)") }
}
foreach ($name in $found.Keys) { if (-not $expected.Contains($name)) { $failures.Add("$name should pass: $($found[$name].message)") } }
if ($failures.Count) { $failures | ForEach-Object { Write-Host "FAIL $_" -ForegroundColor Red }; exit 1 }
Write-Host "validate fails the $($expected.Count) broken scenes with their file and line, and passes the $passed other files"
exit 0
