#!/usr/bin/env pwsh
# Self-test of the water templates' C# twins (ci/godot/templates/water/WaterWaves.cs and Buoyancy.cs, #412) on
# tests/water-fixture-cs, through gdUnit4 (5 cases): the same heights as the GDScript twin at tests/water/points.json's
# points, the rest point found for every point of a grid, defaults equal to water.gdshader's, the waves read from the
# material and its wave_time driven from the CPU, and a ballasted box floating upright about 0.25 m over the waves. tests/Test-Water.ps1 holds the GDScript twin to the same points and to the GPU.
# Needs Godot mono (the kit installs it) and .NET.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}

$game = Join-Path ([IO.Path]::GetTempPath()) "water-cs-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
try {
    Copy-Item -Recurse -LiteralPath (Join-Path $PSScriptRoot 'water-fixture-cs') -Destination $game
    $templates = Join-Path $root 'ci/godot/templates/water'
    foreach ($file in 'WaterWaves.cs', 'Buoyancy.cs', 'water.gdshader', 'water_waves.gdshaderinc') {
        Copy-Item -LiteralPath (Join-Path $templates $file) (Join-Path $game "test/$file")
    }
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'water/points.json') (Join-Path $game 'test/points.json')
    $results = Join-Path $game 'r'
    $stderr = Join-Path $game 'kit.stderr'
    $raw = @(pwsh -NoProfile -NonInteractive -File $kit test -Json -Quiet -Project $game -Runners gdunit4 -Results $results 2>$stderr) -join "`n"
    # A kit that failed before its tests may print an error document, or nothing: the summary below says which.
    $json = try { $raw | ConvertFrom-Json } catch { $null }
    $run = @(if ($json -and $json.PSObject.Properties['runnerResults']) { $json.runnerResults | Where-Object runner -eq 'gdunit4' })
    $summary = if ($run.Count) {
        "$($run[0].passed) of $($run[0].total) passed$(if (@($run[0].failures).Count) { ': ' + (@($run[0].failures | ForEach-Object { "$($_.name) $($_.message)" }) -join '; ') })"
    } else { "no runner result: $(if ($json -and $json.PSObject.Properties['error']) { "$($json.error.code) $($json.error.message)" })`n$(@(Get-Content -LiteralPath $stderr -Tail 15) -join "`n")" }
    Assert-True ($null -ne $json -and [bool]$json.ok -and $run.Count -eq 1 -and $run[0].total -eq 5 -and $run[0].passed -eq 5) "C#: WaterWaves gives the GDScript twin's heights, finds rest points, and drives the material, and Buoyancy floats a ballasted box upright ($summary)"
} finally {
    if (Test-Path -LiteralPath $game) { Remove-Item -LiteralPath $game -Recurse -Force }
}
if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed"; exit 1 }
Write-Host 'water C#: WaterWaves agrees with the GDScript twin'
exit 0
