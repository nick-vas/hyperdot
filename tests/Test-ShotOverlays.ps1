#!/usr/bin/env pwsh
# Self-test of shot -HideGroup and -Wait (#465) on tests/shot-overlay-fixture: a level whose floor is covered by a red banner
# in group hud (top, with a clipped Score label) and a green title card a 3 s Timer hides (bottom), plus a hud node its script
# shows every frame. By default the hud group is hidden (shots[].hidden), the re-shown node is reported (shownAgain), the
# Score label is still text-checked, and the card is still there; -Wait 4 passes the card; -HideGroup none keeps the banner; a
# scene whose root is in hud keeps its picture; bad values are refused. Needs Godot (GODOT_BIN, or the kit installs it) and a
# display (Xvfb :99, DISPLAY=:99).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
. (Join-Path $root 'ci/godot/lib/Common.ps1')
. (Join-Path $root 'ci/godot/lib/Palette.ps1')
Import-PaletteCheck
$failures = @()
$temp = Join-Path ([System.IO.Path]::GetTempPath()) "shotoverlay-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
$project = Join-Path $temp 'game'
$run = 0
function Invoke-KitShot([string[]]$More, [string]$Scene = 'res://level.tscn') {
    $script:run++
    $err = Join-Path $temp "stderr-$script:run.txt"
    $out = Join-Path $temp "out-$script:run"
    $json = & pwsh -NoProfile -NonInteractive -File $kit shot -Project $project -Scene $Scene -Resolution 320x180 -Frames 5 -Output $out -Json @More 2>$err
    try { $result = $json | Out-String | ConvertFrom-Json }
    catch { throw "shot $($More -join ' ') printed no JSON: $((Get-Content -LiteralPath $err -Raw) -replace '\s+$', '')" }
    $result | Add-Member -NotePropertyName Stderr -NotePropertyValue (Get-Content -LiteralPath $err -Raw)
    return $result
}
# The colour at the top band (the banner), the middle (the floor) and the bottom band (the card), as red, blue, green or other.
function Get-Bands($Result) {
    $image = [GodotCi.PngImage]::Read(@($Result.shots)[0].file)
    $x = [int]($image.Width / 2)
    return @(foreach ($y in 20, [int]($image.Height / 2), ($image.Height - 20)) {
        $rgb = $image.GetPixel($x, $y)
        $r = ($rgb -shr 16) -band 255; $g = ($rgb -shr 8) -band 255; $b = $rgb -band 255
        if ($r -gt 180 -and $g -lt 80) { 'red' } elseif ($g -gt 150 -and $r -lt 80) { 'green' } elseif ($b -gt 150 -and $r -lt 100) { 'blue' } else { "#{0:x6}" -f $rgb }
    }) -join ','
}
function Test-ScoreChecked($Result) { return @(@($Result.shots)[0].text | Where-Object { $_.node -eq 'Hud/Score' -and $_.problem -eq 'cut off' }).Count -eq 1 }

try {
    New-Item -ItemType Directory -Force $project | Out-Null
    Copy-Item -Path (Join-Path $PSScriptRoot 'shot-overlay-fixture/*') -Destination $project -Recurse
    $default = Invoke-KitShot @()
    if (-not $default.ok) { $failures += "the default run failed: $($default.error.code) $($default.error.message)" }
    else {
        $bands = Get-Bands $default
        if ($bands -ne 'blue,blue,green') { $failures += "by default the hud banner should be hidden and the card still shown (blue,blue,green): $bands" }
        $shot = @($default.shots)[0]
        if (-not $shot.PSObject.Properties['hidden'] -or $shot.hidden.hud -ne 1) { $failures += "shots[].hidden should count the hud layer still hidden at the picture: $($shot | ConvertTo-Json -Depth 4 -Compress)" }
        if (-not $shot.PSObject.Properties['shownAgain'] -or $shot.shownAgain.hud -ne 1) { $failures += "shots[].shownAgain should count the prompt the game shows every frame: $($shot | ConvertTo-Json -Depth 4 -Compress)" }
        if ($default.Stderr -notmatch 'showed 1 node\(s\) of group hud again') { $failures += 'the log should warn about the node shown again' }
        if (-not (Test-ScoreChecked $default)) { $failures += "the clipped Score label in the hidden HUD should still be text-checked: $($shot.text | ConvertTo-Json -Depth 3 -Compress)" }
        if ($default.Stderr -notmatch 'Hidden before each picture \(-HideGroup; none keeps them\): hud \(1 node') { $failures += 'the log should say what was hidden' }
    }
    $waited = Invoke-KitShot @('-Wait', '4')
    if (-not $waited.ok -or (Get-Bands $waited) -ne 'blue,blue,blue') { $failures += "-Wait 4 should pass the title card (blue,blue,blue): $(if ($waited.ok) { Get-Bands $waited } else { $waited.error.message })" }
    $kept = Invoke-KitShot @('-HideGroup', 'none')
    if (-not $kept.ok -or (Get-Bands $kept) -ne 'red,blue,green') { $failures += "-HideGroup none should keep the banner and the card (red,blue,green): $(if ($kept.ok) { Get-Bands $kept } else { $kept.error.message })" }
    elseif (@($kept.shots)[0].PSObject.Properties['hidden']) { $failures += 'without groups to hide, shots[] has no hidden field' }
    elseif (-not (Test-ScoreChecked $kept)) { $failures += 'with -HideGroup none the Score label is text-checked as before' }
    $missing = Invoke-KitShot @('-HideGroup', 'overlay,hud', '-Wait', '4')
    if (-not $missing.ok -or (Get-Bands $missing) -ne 'blue,blue,blue' -or @($missing.shots)[0].hidden.overlay -ne 0) { $failures += "a group with no nodes counts 0 and the rest still hides: $($missing | ConvertTo-Json -Depth 5 -Compress)" }
    # A scene whose own root is in hud (a HUD scene shot on its own) keeps its picture.
    $hudOnly = Invoke-KitShot @() 'res://hud_only.tscn'
    if (-not $hudOnly.ok -or (Get-Bands $hudOnly) -ne 'red,red,red') { $failures += "a scene whose root is in hud should stay in its picture (red,red,red): $(if ($hudOnly.ok) { Get-Bands $hudOnly } else { $hudOnly.error.message })" }
    foreach ($bad in @(@('-Wait', '-1'), @('-Wait', 'NaN'), @('-HideGroup', 'none,hud'), @('-HideGroup', 'a=b'), @('-HideGroup', 'a|b'), @('-HideGroup', 'hyperdot_foreground'))) {
        $refused = Invoke-KitShot $bad
        if ($refused.ok -or $refused.error.code -ne 'invalid-arguments') { $failures += "shot $($bad -join ' ') should be refused with invalid-arguments: $($refused.error.code)" }
    }
    $notShot = & pwsh -NoProfile -NonInteractive -File $kit doctor -Project $project -HideGroup hud -Json 2>$null | Out-String | ConvertFrom-Json
    if ($notShot.ok -or $notShot.error.code -ne 'invalid-arguments') { $failures += "-HideGroup on another command should be refused: $($notShot.error.code)" }
} finally {
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}
if ($failures) {
    foreach ($failure in $failures) { Write-Host "FAIL $failure" }
    exit 1
}
Write-Host 'shot hides the hud group by default but not a scene root (shots[].hidden, shownAgain), still checks its text, -Wait passes a timed title card, -HideGroup none keeps them, and bad values are refused'
exit 0
