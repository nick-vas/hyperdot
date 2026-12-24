#!/usr/bin/env pwsh
# Self-test of validate's stale-key check on tests/tres-fixture: bad.tres still has "spead", an export since renamed to
# "speed", and must fail with that key named; good.tres (with editor metadata) and the scripts must pass. The same for a
# sub-resource (bad_sub.tres) and for the nodes of a scene (bad_node.tscn: plain, inherited script, instanced, a child of an
# instance; bad_inherited.tscn), each named. The other good_* files hold what must stay silent: scripts with _set or
# _get_property_list, a value for a variable no longer exported, metadata, theme overrides, shader parameters, animation
# tracks, a built-in script and texts whose lines look like keys. Needs Godot.
# Before that, synthetic validate logs (no Godot): each error goes to the file the logger tied it to, and a file that
# crashed Godot fails rather than being dropped.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$failures = @()
foreach ($lib in 'Common', 'Runners') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
$log = Join-Path ([IO.Path]::GetTempPath()) "validate-log-$PID.log"
function Get-Cases([string[]]$Lines) {
    Set-Content -LiteralPath $log -Value $Lines
    $map = [ordered]@{}
    foreach ($case in @(ConvertFrom-ValidateLog $log)) { $map[$case.Name] = $case.Failure }
    return $map
}
# Godot 4.5+: a.gd's error reached stderr late, between b.gd's markers; the logger's line says it is a.gd's.
$cases = Get-Cases @('@@validate begin res://a.gd', '@@validate error SCRIPT ERROR: Parse Error: x (res://a.gd:3)', '@@validate end res://a.gd ok',
    '@@validate begin res://b.gd', 'SCRIPT ERROR: Parse Error: x', '   at: GDScript::reload (res://a.gd:3)', '@@validate end res://b.gd ok')
if ($cases['res://a.gd'] -notmatch 'Parse Error' -or $cases['res://b.gd'] -or $cases.Contains('project startup')) {
    $failures += "a late stderr error is a.gd's, not b.gd's: $($cases | ConvertTo-Json -Depth 10 -Compress)"
}
# Without the logger (before Godot 4.5), errors between a file's markers are still that file's.
$cases = Get-Cases @('@@validate begin res://a.gd', 'ERROR: broken', '@@validate end res://a.gd ok', '@@validate begin res://b.gd', '@@validate end res://b.gd ok')
if ($cases['res://a.gd'] -ne 'ERROR: broken' -or $cases['res://b.gd']) { $failures += "without the logger, errors stay with their file: $($cases | ConvertTo-Json -Depth 10 -Compress)" }
# A crash inside crash.tscn: no end marker; the file fails and names the crash.
$cases = Get-Cases @('@@validate begin res://a.gd', '@@validate end res://a.gd ok', '@@validate begin res://crash.tscn', 'ERROR: validate crash test',
    '   at: crash (core/core_bind.cpp:349)', 'handle_crash: Program crashed with signal 4')
if (-not $cases.Contains('res://crash.tscn') -or $cases['res://crash.tscn'] -notmatch 'signal 4' -or $cases['res://crash.tscn'] -notmatch 'validate crash test' -or $cases.Contains('project startup')) {
    $failures += "a file that crashed Godot fails: $($cases | ConvertTo-Json -Depth 10 -Compress)"
}
Remove-Item -LiteralPath $log

# A results folder holds no game files: a broken editor_settings .tres under test-results/ or TestResults/ (where a session
# once pointed Godot's config folder) is skipped. The results go elsewhere, so the kit adds no .gdignore that would hide it.
$fixture = Join-Path $PSScriptRoot 'tres-fixture'
$planted = foreach ($folder in 'test-results', 'TestResults') { Join-Path $fixture "$folder/cfg/godot/editor_settings-4.7.tres" }
$resultsOut = Join-Path ([IO.Path]::GetTempPath()) "tres-results-$PID"
try {
    foreach ($file in $planted) {
        New-Item -ItemType Directory -Force (Split-Path $file -Parent) | Out-Null
        Set-Content -LiteralPath $file -Value "[gd_resource type=`"Resource`" format=3]`n[resource]`nbroken = Vector2(`n"
    }
    $json = & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') test -Project $fixture -Runners validate -Results $resultsOut -Json 2>$null
} finally {
    foreach ($folder in 'test-results', 'TestResults') { Remove-Item -LiteralPath (Join-Path $fixture $folder) -Recurse -Force -ErrorAction SilentlyContinue }
    Remove-Item -LiteralPath $resultsOut -Recurse -Force -ErrorAction SilentlyContinue
}
$result = $json | Out-String | ConvertFrom-Json
$run = @($result.runnerResults)[0]
$failed = @($run.failures | ForEach-Object { "$($_.file): $($_.message)" })
if ($result.ok) { $failures += 'validate should fail on the bad_* files' }
$expected = [ordered]@{
    'bad.tres'            = @('keeps spead, which EnemyStats no longer has')
    'bad_sub.tres'        = @('sub-resource Resource_inner keeps spead, which EnemyStats no longer has')
    'bad_inherited.tscn'  = @('node Base keeps speed, which TresMover no longer has')
    'bad_node.tscn'       = @('node Level keeps speed, which TresMover no longer has', 'node A keeps speed, which TresMover no longer has',
        'node A/Fast keeps speed, which faster_mover.gd no longer has', 'node Placed keeps speed, which TresMover no longer has',
        'node Placed/Arm keeps speed, which TresMover no longer has', 'sub-resource Resource_stats keeps spead, which EnemyStats no longer has')
}
$tail = ' (a renamed or removed export?): the value is dropped on load and lost on the next save'
foreach ($file in $expected.Keys) {
    $want = "${file}: $($expected[$file] -join '; ')$tail"
    if ($failed -cnotcontains $want) { $failures += "expected '$want'" }
}
if ($failed.Count -ne $expected.Count) { $failures += "expected only the $($expected.Count) bad files to fail: $($failed -join ' | ')" }
if ($run.passed -lt 5) { $failures += "the good files and the scripts should pass: $($run.passed) passed" }
if ($failures) { $failures | ForEach-Object { Write-Host "FAIL $_" -ForegroundColor Red }; exit 1 }
Write-Host "validate fails a resource, sub-resource or node that keeps a renamed export's old key, passes the rest and skips the results folders"
exit 0
