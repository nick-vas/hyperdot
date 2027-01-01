#!/usr/bin/env pwsh
# Self-test of which scene shot starts and pictures, on tests/shot-scene-fixture: a scene that uses current_scene in _enter_tree and
# _ready starts without an error, as in a normal start; a boot or splash scene that hands over to the menu (at once, after a few frames, or by hand
# without setting current_scene) gives a picture of the menu, with movedTo and a warning, instead of a run that never ends. Needs Godot
# (GODOT_BIN, or the kit installs it) and a display (Xvfb :99, DISPLAY=:99).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
$temp = Join-Path ([System.IO.Path]::GetTempPath()) "shotscene-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
$err = Join-Path $temp 'stderr.txt'
$scenes = 'current', 'boot', 'late', 'by_hand', 'blank', 'last_frame', 'forever'
$limit = $env:HYPERDOT_TIMEOUT
try {
    New-Item -ItemType Directory -Force $temp | Out-Null
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'shot-scene-fixture') -Destination (Join-Path $temp 'game') -Recurse
    $env:HYPERDOT_TIMEOUT = '120'   # a run that hangs fails here, not after half an hour
    $json = & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') shot -Project (Join-Path $temp 'game') `
        -Scene (@($scenes | ForEach-Object { "res://$_.tscn" }) -join ',') -Resolution 320x180 -Frames 10 -Output (Join-Path $temp 'out') -Json 2>$err
    $result = $json | Out-String | ConvertFrom-Json
    $log = Get-Content -LiteralPath $err -Raw
    Assert-True ([bool]$result.ok) "every scene is pictured without an error: $(if (-not $result.ok) { "$($result.error.code) $($result.error.message) $(if ($result.PSObject.Properties['engineErrors']) { @($result.engineErrors | ForEach-Object message) -join '; ' })" })"
    $shots = @{}
    foreach ($shot in @($result.shots)) { $shots[[IO.Path]::GetFileNameWithoutExtension($shot.file)] = $shot }
    Assert-True ($shots.Count -eq $scenes.Count) "one picture each: $($shots.Keys -join ', ')"
    $moved = { param($Name) if ($shots.ContainsKey($Name) -and $shots[$Name].PSObject.Properties['movedTo']) { $shots[$Name].movedTo } }
    foreach ($name in 'current', 'blank', 'forever') { Assert-True ($null -eq (& $moved $name)) "${name}.tscn stayed, or came back: no movedTo ($(& $moved $name))" }
    foreach ($name in 'boot', 'late', 'by_hand', 'last_frame') {
        Assert-True ((& $moved $name) -eq 'res://menu.tscn') "${name}.tscn went to the menu: movedTo '$(& $moved $name)'"
        Assert-True ($log -match "WARN: $name\.png: res://$name\.tscn had handed over to res://menu\.tscn") "and the log warns about $name.png"
    }
    # The menu's label is off screen: its text is checked too, however the game went there.
    foreach ($name in 'boot', 'by_hand') { Assert-True ($shots.ContainsKey($name) -and @($shots[$name].text | Where-Object problem -eq 'off screen').Count -eq 1) "$name.png: the menu's text is checked" }
    # The menu fills the window with red, the boot scenes are empty.
    foreach ($lib in 'Common', 'Palette') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
    Import-PaletteCheck
    foreach ($name in 'boot', 'late', 'by_hand', 'last_frame', 'blank') {
        if (-not $shots.ContainsKey($name)) { continue }
        $stats = [GodotCi.PictureValues]::Measure([GodotCi.PngImage]::Read($shots[$name].file))
        # blank.tscn comes after by_hand.tscn, whose menu must be gone by then.
        if ($name -eq 'blank') { Assert-True ($stats.ChromaticPercent -lt 1) "blank.png shows nothing of the menu before it ($($stats.ChromaticPercent)% in colour)" }
        else { Assert-True ($stats.ChromaticPercent -gt 99) "$name.png shows the menu ($($stats.ChromaticPercent)% in colour)" }
    }
} finally {
    $env:HYPERDOT_TIMEOUT = $limit
    if ($failures.Count -and (Test-Path -LiteralPath $err)) { Get-Content -LiteralPath $err -Tail 15 | Write-Host }
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}
if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed"; exit 1 }
Write-Host 'shot starts a scene as the game does and pictures the scene a boot scene hands over to'
exit 0
