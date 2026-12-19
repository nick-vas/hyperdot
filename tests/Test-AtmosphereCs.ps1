#!/usr/bin/env pwsh
# Self-test of the atmosphere templates' C# twins (ci/godot/templates/atmosphere/Wind.cs and Clouds.cs, #411) on
# tests/atmosphere-fixture-cs, through gdUnit4 (3 cases): the wind's direction, velocity and gusts and the clouds' cover
# and light through the layer at the points where tests/Test-Atmosphere.ps1 checks the GDScript twins, and particles
# leaning with the wind. Needs Godot mono (the kit installs it) and .NET.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}

$game = Join-Path ([IO.Path]::GetTempPath()) "atmosphere-cs-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
try {
    Copy-Item -Recurse -LiteralPath (Join-Path $PSScriptRoot 'atmosphere-fixture-cs') -Destination $game
    foreach ($file in 'Wind.cs', 'Clouds.cs') { Copy-Item -LiteralPath (Join-Path $root "ci/godot/templates/atmosphere/$file") (Join-Path $game "test/$file") }
    $results = Join-Path $game 'r'
    $stderr = Join-Path $game 'kit.stderr'
    $raw = @(pwsh -NoProfile -NonInteractive -File $kit test -Json -Quiet -Project $game -Runners gdunit4 -Results $results 2>$stderr) -join "`n"
    # A kit that failed before its tests may print an error document, or nothing: the summary below says which.
    $json = try { $raw | ConvertFrom-Json } catch { $null }
    $run = @(if ($json -and $json.PSObject.Properties['runnerResults']) { $json.runnerResults | Where-Object runner -eq 'gdunit4' })
    $summary = if ($run.Count) {
        "$($run[0].passed) of $($run[0].total) passed$(if (@($run[0].failures).Count) { ': ' + (@($run[0].failures | ForEach-Object { "$($_.name) $($_.message)" }) -join '; ') })"
    } else { "no runner result: $(if ($json -and $json.PSObject.Properties['error']) { "$($json.error.code) $($json.error.message)" })`n$(@(Get-Content -LiteralPath $stderr -Tail 15) -join "`n")" }
    Assert-True ($null -ne $json -and [bool]$json.ok -and $run.Count -eq 1 -and $run[0].total -eq 4 -and $run[0].passed -eq 4) "C#: Wind and Clouds give the GDScript twins' numbers, declare their globals once in the tree, and particles lean with the wind ($summary)"
} finally {
    if (Test-Path -LiteralPath $game) { Remove-Item -LiteralPath $game -Recurse -Force }
}
if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed"; exit 1 }
Write-Host 'atmosphere C#: Wind and Clouds work as the GDScript twins do'
exit 0
