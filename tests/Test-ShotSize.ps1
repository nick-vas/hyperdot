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
# The cause logic on its own (no Godot): a size changed back, a size changed twice, and a scene's own change seen again in a locale pass.
. (Join-Path $root 'ci/godot/lib/Common.ps1')
. (Join-Path $root 'ci/godot/lib/Measure.ps1')
function New-TestShot([string]$Scene, [string]$File, [string]$Before, [string]$At, [int]$Width, [int]$Height) {
    return [ordered]@{ scene = $Scene; file = $File; width = $Width; height = $Height; sizeMatches = ("${Width}x$Height" -eq '640x360')
        window = [ordered]@{ before = $Before; atPicture = $At; contentScaleBefore = '640x360'; contentScaleAtPicture = '640x360' } }
}
$back = @((New-TestShot 'res://a.tscn' 'a.png' '640x360' '400x240' 400 240), (New-TestShot 'res://b.tscn' 'b.png' '400x240' '640x360' 640 360), (New-TestShot 'res://c.tscn' 'c.png' '640x360' '640x360' 500 360))
$null = Set-ShotSizeCause $back '640x360' 'stretch'
if ($back[2].sizeCause.kind -ne 'stretch') { $failures += "a size changed back is not carried into a later scene: $($back[2].sizeCause.kind)" }
$twice = @((New-TestShot 'res://a.tscn' 'a.png' '640x360' '400x240' 400 240), (New-TestShot 'res://b.tscn' 'b.png' '400x240' '800x450' 800 450), (New-TestShot 'res://c.tscn' 'c.png' '800x450' '800x450' 800 450))
$null = Set-ShotSizeCause $twice '640x360' 'stretch'
if ($twice[2].sizeCause.kind -ne 'carried' -or $twice[2].sizeCause.scene -ne 'res://b.tscn' -or $twice[2].sizeCause.to -ne '800x450') { $failures += "a size changed twice names the latest change: $($twice[2].sizeCause | ConvertTo-Json -Depth 3 -Compress)" }
$passes = @((New-TestShot 'res://a.tscn' 'a.png' '640x360' '400x240' 400 240), (New-TestShot 'res://a.tscn' 'a.fr.png' '400x240' '400x240' 400 240))
$passLines = @(Set-ShotSizeCause $passes '640x360' 'stretch')
if ($passLines[1] -notmatch 'carried over from this scene, in an earlier pass') { $failures += "a locale pass of the scene that changed the size says so: $($passLines[1])" }
$run = 0
function Invoke-KitShot([string[]]$More, [switch]$NoResolution) {
    $script:run++
    $err = Join-Path $temp "stderr-$script:run.txt"
    $json = & pwsh -NoProfile -NonInteractive -File $kit shot -Project $project @(if (-not $NoResolution) { '-Resolution'; '640x360' }) @(if ($More -notcontains '-Frames') { '-Frames'; '5' }) -Output (Join-Path $temp "out-$script:run") -Json @More 2>$err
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
    if (-not $shrink -or -not $shrink.PSObject.Properties['window'] -or $shrink.window.before -ne '640x360' -or $shrink.window.atPicture -ne '400x240' -or $shrink.sizeCause.kind -ne 'scene') { $failures += "shrink.png's window and sizeCause: $($shrink | ConvertTo-Json -Depth 4 -Compress)" }
    if (-not $plain -or -not $plain.PSObject.Properties['window'] -or $plain.window.before -ne '400x240' -or $plain.sizeCause.kind -ne 'carried' -or $plain.sizeCause.scene -ne 'res://shrink.tscn') { $failures += "plain.png's window and sizeCause: $($plain | ConvertTo-Json -Depth 4 -Compress)" }
}
$warned = Invoke-KitShot @('-Scene', 'res://shrink.tscn,res://plain.tscn')
if (-not $warned.ok -or $warned.Stderr -notmatch 'WARN: 2 picture\(s\) are not 640x360' -or $warned.Stderr -notmatch 'res://shrink\.tscn set the window') { $failures += "without -RequireResolution the size is a warning naming the scene: $($warned.error.message)" }
$forced = Invoke-KitShot @('-Scene', 'res://shrink.tscn,res://plain.tscn', '-RequireResolution', '-ForceResolution')
if (-not $forced.ok) { $failures += "-ForceResolution should keep both pictures at 640x360: $($forced.error.code) $($forced.error.message)" }
elseif (@($forced.shots | Where-Object { $_.width -ne 640 -or $_.height -ne 360 }).Count) { $failures += "-ForceResolution pictures: $(@($forced.shots | ForEach-Object { "$($_.width)x$($_.height)" }) -join ', ')" }
# A size set on a later frame (a timer, a settings autoload) is put back before the picture too.
$late = Invoke-KitShot @('-Scene', 'res://late.tscn,res://plain.tscn', '-Frames', '10', '-RequireResolution', '-ForceResolution')
if (-not $late.ok) { $failures += "-ForceResolution should also undo a size set on a later frame: $($late.error.message)" }
$lateOff = Invoke-KitShot @('-Scene', 'res://late.tscn', '-Frames', '10', '-RequireResolution')
if ($lateOff.ok -or $lateOff.error.message -notmatch 'late\.png is 400x240: res://late\.tscn set the window from 640x360 to 400x240') { $failures += "a size set on a later frame should be named: $($lateOff.error.message)" }
# An autoload that restores a saved size at startup: named as startup, and -ForceResolution puts the size asked for back.
$withAutoload = Join-Path $temp 'autoload'
Copy-Item -LiteralPath $project -Destination $withAutoload -Recurse
Add-Content -LiteralPath (Join-Path $withAutoload 'project.godot') -Value (@('', '[autoload]', '', 'Settings="*res://settings.gd"') -join "`n")
$saved = $project; $project = $withAutoload
try {
    $startup = Invoke-KitShot @('-Scene', 'res://plain.tscn', '-RequireResolution')
    if ($startup.ok -or $startup.error.message -notmatch 'plain\.png is 400x240: the window was already 400x240 when the first scene started') { $failures += "an autoload sizing the window should be named as startup: $($startup.error.message)" }
    $forcedStartup = Invoke-KitShot @('-Scene', 'res://plain.tscn', '-RequireResolution', '-ForceResolution')
    if (-not $forcedStartup.ok) { $failures += "-ForceResolution should put back the size asked for, not the autoload's: $($forcedStartup.error.message)" }
} finally { $project = $saved }
$noSize = Invoke-KitShot @('-Scene', 'res://plain.tscn', '-ForceResolution') -NoResolution
if ($noSize.ok -or $noSize.error.code -ne 'invalid-arguments') { $failures += "-ForceResolution without -Resolution should be refused: $($noSize.error.code)" }
$alone = Invoke-KitShot @('-Scene', 'res://plain.tscn', '-RequireResolution')
if (-not $alone.ok -or @($alone.shots)[0].PSObject.Properties['sizeCause']) { $failures += "the plain scene alone is the size asked for, with no sizeCause: $($alone | ConvertTo-Json -Depth 4 -Compress)" }

Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
if ($failures) {
    foreach ($failure in $failures) { Write-Host "FAIL $failure" }
    exit 1
}
Write-Host 'shot-size names the scene that changed the window and the scenes it carried into, -ForceResolution keeps the size asked for, and a plain scene is unaffected'
exit 0
