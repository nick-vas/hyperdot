#!/usr/bin/env pwsh
# Self-test of validate's check of a scene's structure on tests/orphan-fixture, what a bad merge leaves: each bad_*.tscn must fail and
# name what is wrong, with its file and line, and every other file must pass, good_uses_bad.tscn among them, which only
# instances a broken scene, and good_recovered.tscn, whose moved node Godot finds again by its unique id. Needs Godot.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$results = Join-Path ([IO.Path]::GetTempPath()) "orphan-results-$PID"
$expected = [ordered]@{
    'bad_merge.tscn'              = @(5, 'node N is saved under P')
    'bad_order.tscn'              = @(5, 'node N is saved under P')
    'bad_deep.tscn'               = @(7, 'node N is saved under A/Gone')
    'bad_instance_child.tscn'     = @(9, 'node Glove is saved under Part/Leg')
    'bad_inherited.tscn'          = @(7, 'node Glove is saved under Leg')
    'bad_instance_override.tscn'  = @(9, 'the scene changes Part/Leg')
    'bad_inherited_override.tscn' = @(7, 'the scene changes Leg')
    'bad_twins.tscn'              = @(7, 'the scene saves two nodes at A')
    'bad_connection.tscn'         = @(8, 'the connection of pressed to hide() names Panel/Quit')
}
try {
    $json = & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') test -Project (Join-Path $PSScriptRoot 'orphan-fixture') -Runners validate -Results $results -Json 2>$null
} finally { Remove-Item -LiteralPath $results -Recurse -Force -ErrorAction SilentlyContinue }
$run = @(($json | Out-String | ConvertFrom-Json).runnerResults)[0]
$failures = [System.Collections.Generic.List[string]]::new()
$found = @{}
foreach ($f in @($run.failures)) { $found[[IO.Path]::GetFileName("$($f.file)")] = $f }
foreach ($name in $expected.Keys) {
    if (-not $found.ContainsKey($name)) { $failures.Add("$name should fail"); continue }
    $line, $says = $expected[$name]
    if ($found[$name].line -ne $line -or -not "$($found[$name].message)".Contains($says)) { $failures.Add("${name}: expected line $line and '$says', got line $($found[$name].line): $($found[$name].message)") }
}
foreach ($name in $found.Keys) { if (-not $expected.Contains($name)) { $failures.Add("$name should pass: $($found[$name].message)") } }
if ($failures.Count) { $failures | ForEach-Object { Write-Host "FAIL $_" -ForegroundColor Red }; exit 1 }
Write-Host "validate fails the $($expected.Count) broken scenes with their file and line, and passes the $($run.passed) other files"
exit 0
