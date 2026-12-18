#!/usr/bin/env pwsh
# Self-test of the audio templates' C# twins (ci/godot/templates/audio/Footsteps.cs and Soundscape.cs, #417) on
# tests/audio-space-fixture-cs, through gdUnit4 (2 cases): Footsteps over five floors that each name their surface another
# way (metadata, a GridMap item, a group, a physics material, nothing) and a 2 m gap with no step; Soundscape's one-shots
# inside its intervals, distances and heights, its bed playing, and the same with one seed. tests/Test-AudioSpace.ps1
# runs the GDScript twins.
# Needs Godot mono (the kit installs it) and .NET.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}

$game = Join-Path ([IO.Path]::GetTempPath()) "audio-space-cs-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
try {
    Copy-Item -Recurse -LiteralPath (Join-Path $PSScriptRoot 'audio-space-fixture-cs') -Destination $game
    foreach ($file in 'Footsteps.cs', 'Soundscape.cs') {
        Copy-Item -LiteralPath (Join-Path $root "ci/godot/templates/audio/$file") (Join-Path $game "test/$file")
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
    Assert-True ($null -ne $json -and [bool]$json.ok -and $run.Count -eq 1 -and $run[0].total -eq 2 -and $run[0].passed -eq 2) "C#: Footsteps follows the ground and Soundscape keeps its ranges ($summary)"
} finally {
    if (Test-Path -LiteralPath $game) { Remove-Item -LiteralPath $game -Recurse -Force }
}
if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed"; exit 1 }
Write-Host 'audio space C#: Footsteps and Soundscape work as the GDScript twins do'
exit 0
