#!/usr/bin/env pwsh
# Self-test of shot's size causes (#463) on tests/shot-size-fixture: shrink.tscn sets its window to 400x240 in _ready, and
# plain.tscn, taken after it, inherits the size. With -RequireResolution, shot-size names shrink.tscn for both pictures (the
# second as carried over) and not the stretch aspect; shots[].window and sizeCause say the same; -ForceResolution puts the
# size back so both pictures are the size asked for; the plain scene alone is the right size. Needs Godot (GODOT_BIN, or the
# kit installs it) and a display (Xvfb :99, DISPLAY=:99).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = @()
$temp = Join-Path ([System.IO.Path]::GetTempPath()) "shotsize-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
$project = Join-Path $temp 'game'
New-Item -ItemType Directory -Force $project | Out-Null
Copy-Item -Path (Join-Path $PSScriptRoot 'shot-size-fixture/*') -Destination $project -Recurse
$run = 0
function Invoke-KitShot([string[]]$More) {
    $script:run++
    $err = Join-Path $temp "stderr-$script:run.txt"
    $json = & pwsh -NoProfile -NonInteractive -File $kit shot -Project $project -Resolution 640x360 -Frames 5 -Output (Join-Path $temp "out-$script:run") -Json @More 2>$err
    try { $result = $json | Out-String | ConvertFrom-Json }
    catch { throw "shot $($More -join ' ') printed no JSON: $((Get-Content -LiteralPath $err -Raw) -replace '\s+$', '')" }
    $result | Add-Member -NotePropertyName Stderr -NotePropertyValue (Get-Content -LiteralPath $err -Raw)
    return $result
}

$strict = Invoke-KitShot @('-Scene', 'res://shrink.tscn,res://plain.tscn', '-RequireResolution')
if ($strict.ok -or $strict.error.code -ne 'shot-size') { $failures += "a scene that shrinks its window should fail -RequireResolution with shot-size: $($strict.error.code) $($strict.error.message)" }
else {
    $message = $strict.error.message
    if ($message -notmatch 'shrink\.png is 400x240: res://shrink\.tscn set the window from 640x360 to 400x240') { $failures += "shot-size should name shrink.tscn as where the size changed: $message" }
    if ($message -notmatch 'plain\.png is 400x240: carried over from res://shrink\.tscn') { $failures += "shot-size should say the plain scene's size carried over from shrink.tscn: $message" }
    if ($message -match 'aspect keep the game renders') { $failures += "shot-size should not blame the stretch aspect: $message" }
    if ($message -notmatch 'HYPERDOT_RUN' -or $message -notmatch '-ForceResolution') { $failures += "shot-size should point to HYPERDOT_RUN and -ForceResolution: $message" }
    $byName = @{}; foreach ($shot in @($strict.shots)) { $byName[(Split-Path $shot.file -Leaf)] = $shot }
    $shrink = $byName['shrink.png']; $plain = $byName['plain.png']
    if (-not $shrink -or $shrink.window.before -ne '640x360' -or $shrink.window.atPicture -ne '400x240' -or $shrink.sizeCause.kind -ne 'scene') { $failures += "shrink.png's window and sizeCause: $($shrink | ConvertTo-Json -Depth 4 -Compress)" }
    if (-not $plain -or $plain.window.before -ne '400x240' -or $plain.sizeCause.kind -ne 'carried' -or $plain.sizeCause.scene -ne 'res://shrink.tscn') { $failures += "plain.png's window and sizeCause: $($plain | ConvertTo-Json -Depth 4 -Compress)" }
}
$warned = Invoke-KitShot @('-Scene', 'res://shrink.tscn,res://plain.tscn')
if (-not $warned.ok -or $warned.Stderr -notmatch 'WARN: 2 picture\(s\) are not 640x360' -or $warned.Stderr -notmatch 'res://shrink\.tscn set the window') { $failures += "without -RequireResolution the size is a warning naming the scene: $($warned.error.message)" }
$forced = Invoke-KitShot @('-Scene', 'res://shrink.tscn,res://plain.tscn', '-RequireResolution', '-ForceResolution')
if (-not $forced.ok) { $failures += "-ForceResolution should keep both pictures at 640x360: $($forced.error.code) $($forced.error.message)" }
elseif (@($forced.shots | Where-Object { $_.width -ne 640 -or $_.height -ne 360 }).Count) { $failures += "-ForceResolution pictures: $(@($forced.shots | ForEach-Object { "$($_.width)x$($_.height)" }) -join ', ')" }
$alone = Invoke-KitShot @('-Scene', 'res://plain.tscn', '-RequireResolution')
if (-not $alone.ok -or @($alone.shots)[0].PSObject.Properties['sizeCause']) { $failures += "the plain scene alone is the size asked for, with no sizeCause: $($alone | ConvertTo-Json -Depth 4 -Compress)" }

Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
if ($failures) {
    foreach ($failure in $failures) { Write-Host "FAIL $failure" }
    exit 1
}
Write-Host 'shot-size names the scene that changed the window and the scenes it carried into, -ForceResolution keeps the size asked for, and a plain scene is unaffected'
