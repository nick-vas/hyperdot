#!/usr/bin/env pwsh
# Self-test of the foot placement templates' C# twins (ci/godot/templates/animation/FootPlacement.cs and FootAlign.cs, #415) on
# tests/foot-ik-fixture-cs, through gdUnit4: the scenes of tests/Test-Rigging.ps1 (flat, a slope across with the feet turned
# out, a slope along with one foot forward, a step, the step on a rig scaled 0.01), each ankle within 0.1 mm of its place,
# the sole on the slope, the foot keeping its turn, the knee bent forward, and the feet off without the modifiers.
# Needs Godot mono (the kit installs it) and .NET.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}

$game = Join-Path ([IO.Path]::GetTempPath()) "foot-ik-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
try {
    Copy-Item -Recurse -LiteralPath (Join-Path $PSScriptRoot 'foot-ik-fixture-cs') -Destination $game
    foreach ($file in 'FootPlacement.cs', 'FootAlign.cs') {
        Copy-Item -LiteralPath (Join-Path $root "ci/godot/templates/animation/$file") (Join-Path $game "test/$file")
    }
    $results = Join-Path $game 'r'
    $stderr = Join-Path $game 'kit.stderr'
    $raw = @(pwsh -NoProfile -NonInteractive -File $kit test -Json -Quiet -Project $game -Runners gdunit4 -Results $results 2>$stderr) -join "`n"
    # A kit that failed before its tests may print an error document, or nothing: the summary below says which.
    $json = try { $raw | ConvertFrom-Json } catch { $null }
    $run = @(if ($json -and $json.PSObject.Properties['runnerResults']) { $json.runnerResults | Where-Object runner -eq 'gdunit4' })
    $summary = if ($run.Count) {
        "$($run[0].passed) of $($run[0].total) passed$(if (@($run[0].failures).Count) { ': ' + (@($run[0].failures | ForEach-Object { "$($_.name) $($_.message)" }) -join '; ') })"
    } else { "no runner result: $(if ($json -and $json.PSObject.Properties['error']) { "$($json.error.code) $($json.error.message)" })`n$(@(Get-Content -LiteralPath $stderr -Tail 15) -join "`n")" }
    Assert-True ($null -ne $json -and [bool]$json.ok -and $run.Count -eq 1 -and $run[0].total -eq 5 -and $run[0].passed -eq 5) "C#: both feet on the ground on all five scenes ($summary)"
} finally {
    if (Test-Path -LiteralPath $game) { Remove-Item -LiteralPath $game -Recurse -Force }
}
if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed"; exit 1 }
Write-Host 'foot IK C#: the templates place the feet as the GDScript ones do'
exit 0
