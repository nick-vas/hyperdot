#!/usr/bin/env pwsh
# Self-test of the physics templates' C# twins (ci/godot/templates/physics/DebrisPool.cs, Impacts.cs and Vehicle.cs, #416)
# on tests/physics-fixture-cs, through gdUnit4 (3 cases): DebrisPool's cap, recycling, shrinking, parking and shatter;
# Impacts' surfaces from the Footsteps table and its caps; Vehicle's fixes for a car that rolls over under GodotPhysics,
# its righting and its braking, against the numbers tests/Test-Physics.ps1 checks from the GDScript twins.
# Needs Godot mono (the kit installs it) and .NET.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}

$game = Join-Path ([IO.Path]::GetTempPath()) "physics-cs-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
try {
    Copy-Item -Recurse -LiteralPath (Join-Path $PSScriptRoot 'physics-fixture-cs') -Destination $game
    foreach ($file in 'physics/DebrisPool.cs', 'physics/Impacts.cs', 'physics/Vehicle.cs', 'audio/Footsteps.cs') {
        Copy-Item -LiteralPath (Join-Path $root "ci/godot/templates/$file") (Join-Path $game "test/$(Split-Path $file -Leaf)")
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
    Assert-True ($null -ne $json -and [bool]$json.ok -and $run.Count -eq 1 -and $run[0].total -eq 3 -and $run[0].passed -eq 3) "C#: DebrisPool, Impacts and Vehicle give the GDScript twins' numbers ($summary)"
} finally {
    if (Test-Path -LiteralPath $game) { Remove-Item -LiteralPath $game -Recurse -Force }
}
if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed"; exit 1 }
Write-Host 'physics C#: DebrisPool, Impacts and Vehicle work as the GDScript twins do'
exit 0
