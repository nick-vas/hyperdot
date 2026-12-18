#!/usr/bin/env pwsh
# Self-test of the world templates' C# twins (ci/godot/templates/world/ChunkStreamer.cs and RoadRibbon.cs, #418) on
# tests/world-fixture-cs, through gdUnit4 (5 cases): ChunkStreamer's 3 x 3 square at rest, a step that frees nothing, a
# border crossed 40 times without reloads and the synchronous mode; its floating origin shifting by whole chunks, a camera under the player moved once; a freed chunk loaded again and a freed target stopping it; RoadRibbon's
# sections, width, UVs, faces and trims. tests/Test-World.ps1 runs the GDScript twins.
# Needs Godot mono (the kit installs it) and .NET.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}

$game = Join-Path ([IO.Path]::GetTempPath()) "world-cs-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
try {
    Copy-Item -Recurse -LiteralPath (Join-Path $PSScriptRoot 'world-fixture-cs') -Destination $game
    foreach ($file in 'ChunkStreamer.cs', 'RoadRibbon.cs') {
        Copy-Item -LiteralPath (Join-Path $root "ci/godot/templates/world/$file") (Join-Path $game "test/$file")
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
    Assert-True ($null -ne $json -and [bool]$json.ok -and $run.Count -eq 1 -and $run[0].total -eq 5 -and $run[0].passed -eq 5) "C#: ChunkStreamer keeps its square and shifts the origin, RoadRibbon follows its curve ($summary)"
} finally {
    if (Test-Path -LiteralPath $game) { Remove-Item -LiteralPath $game -Recurse -Force }
}
if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed"; exit 1 }
Write-Host 'world C#: ChunkStreamer and RoadRibbon work as the GDScript twins do'
exit 0
