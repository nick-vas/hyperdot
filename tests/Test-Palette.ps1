#!/usr/bin/env pwsh
# Self-test of shot's palette check (lib/Palette.ps1, tools/Palette.cs). The first part needs no Godot: CIEDE2000 against
# Sharma, Wu and Dalal's published test pairs, the Palette table read from docs/STYLE.md (and the problems reported when
# there is none), and generated pictures: one in the palette with anti-aliased edges blended in sRGB and in linear light
# passes, one with an extra colour is off by the share it covers, scattered single pixels are not counted, and the marked
# picture shows where. The second part runs shot -MaxOffPalettePercent on a copy of tests/colorvision-fixture with a
# docs/STYLE.md, palette groups too (-Palette, art.json "groups"), and needs Godot (GODOT_BIN, or the kit installs it) and a
# display (Xvfb :99, DISPLAY=:99); -NoGodot runs
# only the first part.
param([switch]$NoGodot)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
foreach ($lib in 'Common', 'Assets', 'Palette') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
# The first item of a list that may be empty (strict mode refuses an index past the end), and a run's error code.
function Get-First($List) { foreach ($item in @($List)) { return $item }; return $null }
function Get-Code($Run) { if ($Run -and $Run.PSObject.Properties['error']) { $Run.error.code } else { 'none' } }
$temp = Join-Path ([System.IO.Path]::GetTempPath()) "palette-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
New-Item -ItemType Directory -Force $temp | Out-Null
Import-PaletteCheck

# --- CIEDE2000: pairs 1, 2, 7, 17, 25 and 33 of Sharma, Wu and Dalal (2005), Table 1 -----------------------------------
$pairs = @(
    @(50, 2.6772, -79.7751, 50, 0, -82.7485, 2.0425), @(50, 3.1571, -77.2803, 50, 0, -82.7485, 2.8615),
    @(50, 0, 0, 50, -1, 2, 2.3669), @(50, 2.5, 0, 73, 25, -18, 27.1492),
    @(60.2574, -34.0099, 36.2677, 60.4626, -34.1751, 39.4387, 1.2644), @(2.0776, 0.0795, -1.1350, 0.9033, -0.0636, -0.5514, 0.9082)
)
foreach ($p in $pairs) {
    $d = [GodotCi.ColorMath]::DeltaE2000([GodotCi.Lab]::new($p[0], $p[1], $p[2]), [GodotCi.Lab]::new($p[3], $p[4], $p[5]))
    Assert-True ([math]::Abs($d - $p[6]) -lt 0.00005) ("CIEDE2000 ({0}, {1}, {2}) to ({3}, {4}, {5}) is {6:F4} (got {7:F4})" -f $p[0], $p[1], $p[2], $p[3], $p[4], $p[5], $p[6], $d)
}

# --- The palette in docs/STYLE.md ---------------------------------------------------------------------------------------
$template = Read-StylePalette (Join-Path $root 'ci/godot/templates/STYLE.md')
Assert-True ($null -eq $template.problem -and ($template.colours -join ',') -eq '#1E1E24,#F2F2F2,#FF8A5B,#F2555A') "the template's Palette table gives its four colours (got $($template.colours -join ','))"
$style = Join-Path $temp 'STYLE.md'
Set-Content -LiteralPath $style -Value @(
    '# Game: style guide', '', 'Avoid #00FF00 anywhere.', '', '## Palette', '', 'Not a row: #123456.', '',
    '| Role | Colour |', '|---|---|', '| Ramp | #1a1c2c #5D275D #b13e53 |', '| Glass | #41A6F680 |', '| Again | #1A1C2C |', '',
    '### Notes', '', '| Extra | #FFCD75 |', '', '## Type', '', '| Body | #333C57 |'
)
$custom = Read-StylePalette $style
Assert-True (($custom.colours -join ',') -eq '#1A1C2C,#5D275D,#B13E53,#41A6F6,#FFCD75') "only the Palette section's table rows count, a ramp in one cell, alpha dropped, no duplicates (got $($custom.colours -join ','))"
Set-Content -LiteralPath $style -Value @('# Game: style guide', '', '## Palette', '', 'Warm, muted, few colours.', '', '## Type')
$empty = Read-StylePalette $style
Assert-True ($empty.problem -match 'no #RRGGBB colours' -and $empty.colours.Count -eq 0) "a Palette section without colours is reported: $($empty.problem)"
Set-Content -LiteralPath $style -Value @('# Game: style guide', '', 'Resolutions: 1920x1080')
Assert-True ((Read-StylePalette $style).problem -match "no '## Palette' section") 'a style guide without a Palette section is reported'
Assert-True ((Read-StylePalette (Join-Path $temp 'missing.md')).problem -match 'no docs/STYLE.md') 'a missing style guide is reported'

# --- Palette groups, named ramp steps and the Grading table (docs/art-checks.md section 2) -------------------------------
Set-Content -LiteralPath $style -Value @(
    '# Game: style guide', '', '## Palette', '',
    '| Group | Role | Colour | On Background | Use |', '|---|---|---|---|---|',
    '| UI | Background | #1E1E24 | | |',
    '| World area 1 | ramp | Dark #1A1410 Shadow #3B2E26 Mid #6E5A4A | | stone |',
    '| World area 1 | Danger | #E0533A | | hazards |',
    '| World area 2 | ramp | #112233 #445566 | | |',
    '| | Spare | #ABCDEF | | |', '',
    '## Grading', '',
    '| Group | Setting | Allowed | Why |', '|---|---|---|---|',
    '| | Environment.tonemap_exposure | 0.9 to 1.1 | one exposure |',
    '| default | Environment.tonemap_mode | one of filmic, aces | |',
    '| default | Environment.glow_enabled | on | |',
    '| World area 1 | DirectionalLight3D.light_color | group World area 1 | |',
    '| default | Shader:grade.vignette | 0.5 to 0.7 | |',
    '| default | CanvasModulate.color | #F2F2F2 | |',
    '| default | bad setting | 1 to 2 | |',
    '| default | Environment.fog_density | 2 to 1 | |',
    '| default | Environment.glow_intensity | maybe | |'
)
$rows = Read-StylePaletteRows $style
Assert-True (($rows.groups -join ';') -eq 'UI;World area 1;World area 2;default') "groups in table order, an empty Group cell is default (got $($rows.groups -join ';'))"
$named = @($rows.rows | ForEach-Object { "$($_.group)/$($_.role):" + (@($_.colours | ForEach-Object { "$($_.name)=$($_.hex)" }) -join ',') }) -join ' | '
Assert-True ($named -eq 'UI/Background:Background=#1E1E24 | World area 1/ramp:Dark=#1A1410,Shadow=#3B2E26,Mid=#6E5A4A | World area 1/Danger:Danger=#E0533A | World area 2/ramp:1=#112233,2=#445566 | default/Spare:Spare=#ABCDEF') "rows: a ramp's shades by name or position, a single colour by its role (got $named)"
Assert-True (((Read-StylePalette $style).colours -join ',') -eq '#1E1E24,#1A1410,#3B2E26,#6E5A4A,#E0533A,#112233,#445566,#ABCDEF') 'the flat list stays every colour, for shot without groups'
Assert-True (((Get-StylePaletteColours $rows 'World area 1') -join ',') -eq '#1E1E24,#1A1410,#3B2E26,#6E5A4A,#E0533A') "a group's colours are its own and UI's (got $((Get-StylePaletteColours $rows 'World area 1') -join ','))"
Assert-True (((Get-StylePaletteColours $rows '') -join ',') -eq '#1E1E24,#ABCDEF') 'no group: UI and default'
$plain = Read-StylePaletteRows (Join-Path $root 'ci/godot/templates/STYLE.md')
Assert-True (($plain.groups -join ';') -eq 'UI' -and @(Get-StylePaletteColours $plain '').Count -eq 4) "the template is one UI group of four colours (got $($plain.groups -join ';'))"
$oldStyle = Join-Path $temp 'OLD.md'
Set-Content -LiteralPath $oldStyle -Value @('## Palette', '', '| Role | Colour |', '|---|---|', '| Ink | #000000 |', '| Paper | #FFFFFF |')
$old = Read-StylePaletteRows $oldStyle
Assert-True (($old.groups -join ';') -eq 'default' -and @(Get-StylePaletteColours $old 'Anything').Count -eq 2) 'a table without a Group column is one default group, every colour counts'
$grading = Read-StyleGrading $style
$parsed = @($grading.rows | ForEach-Object { "$($_.group)|$($_.setting)|$($_.kind)" }) -join ' '
Assert-True ($parsed -eq 'default|Environment.tonemap_exposure|range default|Environment.tonemap_mode|oneOf default|Environment.glow_enabled|flag World area 1|DirectionalLight3D.light_color|group default|Shader:grade.vignette|range default|CanvasModulate.color|colour') "Grading rows parse with their kinds (got $parsed)"
$range = Get-First $grading.rows
$groupRule = @($grading.rows | Where-Object { $_.kind -eq 'group' })[0]
Assert-True ($range.min -eq 0.9 -and $range.max -eq 1.1 -and $groupRule.palette -eq 'World area 1' -and $groupRule.group -eq 'World area 1') 'a range keeps its numbers; a group rule names its palette group apart from the row group'
Assert-True (@($grading.problems).Count -eq 3 -and $grading.problems[0] -match "'bad setting' is not" -and $grading.problems[1] -match 'high to low' -and $grading.problems[2] -match "'maybe' is not") "bad Grading rows are reported with their line (got $($grading.problems -join ' | '))"
$artProject = Join-Path $temp 'artgame'
New-Item -ItemType Directory -Force $artProject | Out-Null
Set-Content -LiteralPath (Join-Path $artProject 'art.json') -Value '{ "groups": { "res://levels/area1/**": "World area 1", "levels/*.tscn": "World area 2" } }'
Assert-True ((Get-ArtSceneGroup $artProject 'res://levels/area1/cave/Cave.tscn') -eq 'World area 1' -and (Get-ArtSceneGroup $artProject 'res://levels/Hub.tscn') -eq 'World area 2' -and $null -eq (Get-ArtSceneGroup $artProject 'res://ui/Menu.tscn')) 'art.json groups map a scene by its first matching glob, res:// or not'
Assert-True ($null -eq (Get-ArtSceneGroup $temp 'res://main.tscn')) 'without art.json a scene has no group'

# --- Generated pictures, 320x180, in the template's palette -------------------------------------------------------------
$bg = 0x1E1E24; $text = 0xF2F2F2; $accent = 0xFF8A5B; $danger = 0xF2555A
$palette = @('#1E1E24', '#F2F2F2', '#FF8A5B', '#F2555A')
# A blend of two colours by coverage t, in sRGB (Godot's 2D) or in linear light (3D, MSAA, HDR 2D), rounded to 8 bits.
function Get-Mix([int]$A, [int]$B, [double]$T, [bool]$Linear) {
    $out = 0
    foreach ($shift in 16, 8, 0) {
        $x = (($A -shr $shift) -band 255) / 255; $y = (($B -shr $shift) -band 255) / 255
        $m = if ($Linear) {
            [GodotCi.ColorMath]::ToSrgb([GodotCi.ColorMath]::ToLinear($x) + $T * ([GodotCi.ColorMath]::ToLinear($y) - [GodotCi.ColorMath]::ToLinear($x)))
        } else { $x + $T * ($y - $x) }
        $out = $out -bor ([int][math]::Round($m * 255) -shl $shift)
    }
    return $out
}
# A disc with an anti-aliased edge: coverage is the share of a pixel inside the circle, about radius - distance + 0.5.
function Add-Disc($Image, [double]$Cx, [double]$Cy, [double]$Radius, [int]$Colour, [bool]$Linear) {
    for ($y = [int][math]::Floor($Cy - $Radius - 1); $y -le [math]::Ceiling($Cy + $Radius + 1); $y++) {
        for ($x = [int][math]::Floor($Cx - $Radius - 1); $x -le [math]::Ceiling($Cx + $Radius + 1); $x++) {
            $d = [math]::Sqrt(($x + 0.5 - $Cx) * ($x + 0.5 - $Cx) + ($y + 0.5 - $Cy) * ($y + 0.5 - $Cy))
            $t = [math]::Min(1.0, [math]::Max(0.0, $Radius - $d + 0.5))
            if ($t -gt 0) { $Image.SetPixel($x, $y, (Get-Mix $Image.GetPixel($x, $y) $Colour $t $Linear)) }
        }
    }
}
function New-Scene {
    $image = [GodotCi.PngImage]::new(320, 180)
    $image.FillRect(0, 0, 320, 180, $bg)
    Add-Disc $image 90 80 40 $accent $false
    Add-Disc $image 230 80 40 $danger $true
    # A thin white stroke, like text: one pixel wide, anti-aliased along a shallow slope.
    for ($x = 10; $x -lt 310; $x++) {
        $yc = 150 + 0.3 * ($x - 10) / 10
        foreach ($y in ([int][math]::Floor($yc) - 1)..([int][math]::Floor($yc) + 2)) {
            $t = [math]::Min(1.0, [math]::Max(0.0, 1.0 - [math]::Abs($y + 0.5 - $yc)))
            if ($t -gt 0) { $image.SetPixel($x, $y, (Get-Mix $image.GetPixel($x, $y) $text $t $false)) }
        }
    }
    return $image
}

$scene = New-Scene
$onFile = Join-Path $temp 'on.png'
$scene.Write($onFile)
$back = [GodotCi.PngImage]::Read($onFile)
Assert-True ([Convert]::ToBase64String($scene.Rgba) -eq [Convert]::ToBase64String($back.Rgba)) 'a written PNG reads back pixel for pixel'
$on = Measure-ShotPalette $onFile $palette 3 (Join-Path $temp 'on.palette.png')
Assert-True ($on.offPalettePercent -eq 0 -and $on.scatteredPercent -eq 0 -and $on.colours.Count -eq 0) "on the palette with anti-aliased edges: 0% off, 0% scattered (got $($on.offPalettePercent)%, $($on.scatteredPercent)%)"
Assert-True ($on.blendPercent -gt 0.5 -and $on.distinctColours -gt 20) "the edges are blends of two palette colours: $($on.blendPercent)% of $($on.distinctColours) colours"
Assert-True ($null -eq $on.image -and -not (Test-Path -LiteralPath (Join-Path $temp 'on.palette.png'))) 'nothing off the palette, so no marked picture'

# One level off the background everywhere (8-bit rounding, dithering) is still the background.
$near = New-Scene
$near.FillRect(0, 0, 320, 40, 0x1F1F25)
$nearFile = Join-Path $temp 'near.png'
$near.Write($nearFile)
$nearResult = Measure-ShotPalette $nearFile $palette 3 (Join-Path $temp 'near.palette.png')
Assert-True ($nearResult.offPalettePercent -eq 0) "a colour one level off a palette colour counts as on it (got $($nearResult.offPalettePercent)% off)"

# An extra colour: a 40x30 box (2.08% of the picture) in a green that is not in the palette.
$extra = New-Scene
$extra.FillRect(140, 130, 40, 30, 0x2EC27E)
$extraFile = Join-Path $temp 'extra.png'
$extra.Write($extraFile)
$mark = Join-Path $temp 'extra.palette.png'
$off = Measure-ShotPalette $extraFile $palette 3 $mark
Assert-True ($off.offPalettePercent -ge 2 -and $off.offPalettePercent -le 2.2) "an extra green box is off the palette by its share, about 2.08% (got $($off.offPalettePercent)%)"
$top = Get-First $off.colours
Assert-True ($null -ne $top -and $off.offPaletteColours -eq 1 -and $top.hex -eq '#2EC27E' -and $top.counted -and $top.deltaE -gt 10) "the off-palette colour is #2EC27E, far from its nearest palette colour (got $(if ($top) { "$($top.hex), $($top.percent)%, nearest $($top.nearest), dE00 $($top.deltaE)" }))"
$marked = [GodotCi.PngImage]::Read($mark)
Assert-True ($off.image -eq $mark -and $marked.GetPixel(150, 140) -eq 0xFF00FF -and $marked.GetPixel(5, 5) -ne 0xFF00FF) 'the marked picture shows the box in magenta and the rest dimmed'
# A wider tolerance takes it in; the narrowest one still passes the generated edges.
Assert-True ((Measure-ShotPalette $extraFile $palette 40 '').offPalettePercent -eq 0) 'with a tolerance of 40 the green counts as near the palette'
Assert-True ((Measure-ShotPalette $onFile $palette 0.5 '').offPalettePercent -eq 0) 'at a tolerance of 0.5 the generated blends still pass'

# Scattered pixels: 200 single pixels of random colours (0.35%) are noise, listed apart and not counted.
$speckled = New-Scene
$random = [System.Random]::new(7)
foreach ($i in 1..200) { $speckled.SetPixel($random.Next(320), $random.Next(180), $random.Next(0x1000000)) }
$speckledFile = Join-Path $temp 'speckled.png'
$speckled.Write($speckledFile)
$noise = Measure-ShotPalette $speckledFile $palette 3 ''
Assert-True ($noise.offPalettePercent -eq 0 -and $noise.scatteredPercent -gt 0.2) "single scattered pixels are not counted as off the palette (off $($noise.offPalettePercent)%, scattered $($noise.scatteredPercent)%)"
Assert-True (@($noise.colours | Where-Object { $_.counted }).Count -eq 0) 'none of the scattered colours is counted'

# Two saturated reds 1.7 apart (CIEDE2000) but several tolerance-sized CIELAB cells apart in b: 700 pixels of each on black,
# 0.07% apiece, under the 0.1% minimum alone, are one colour and count together (0.14%).
$reds = [GodotCi.PngImage]::new(1000, 1000)
$reds.FillRect(0, 0, 1000, 1000, 0x000000)
$reds.FillRect(0, 0, 700, 1, 0xFF0000)
$reds.FillRect(0, 1, 700, 1, 0xFF0011)
$redsResult = [GodotCi.PaletteCheck]::Analyze($reds, [int[]]@(0x000000, 0xFFFFFF), 3.0, 0.1, 5, '')
Assert-True ($redsResult.OffPalettePercent -eq 0.14 -and $redsResult.OffPaletteColourCount -eq 1) "two near reds far apart in CIELAB make one counted colour of 0.14% (got $($redsResult.OffPalettePercent)%, $($redsResult.OffPaletteColourCount) counted)"

# --- shot -MaxOffPalettePercent on the colour-vision fixture's four swatches on grey ------------------------------------
if (-not $NoGodot) {
    $project = Join-Path $temp 'game'
    New-Item -ItemType Directory -Force (Join-Path $project 'docs') | Out-Null
    Copy-Item -Path (Join-Path $PSScriptRoot 'colorvision-fixture/*') -Destination $project -Recurse
    $styleFile = Join-Path $project 'docs/STYLE.md'
    function Set-FixturePalette([string[]]$Hexes) {
        Set-Content -LiteralPath $styleFile -Value (@('# Swatches: style guide', '', '## Palette', '', '| Role | Colour |', '|---|---|') + @($Hexes | ForEach-Object { "| swatch | $_ |" }))
    }
    function Invoke-KitShot([string]$Name, [string[]]$More) {
        $err = Join-Path $temp "$Name.stderr.txt"
        $json = & pwsh -NoProfile -NonInteractive -File $kit shot -Project $project -Resolution 480x270 -Frames 5 -Json -Output (Join-Path $temp $Name) @More 2>$err
        try { return ($json | Out-String | ConvertFrom-Json) }
        catch { throw "shot $Name printed no JSON: $((Get-Content -LiteralPath $err -Raw) -replace '\s+$', '')" }
    }
    Set-FixturePalette @('#808080', '#C84610', '#328200', '#377EB8', '#FF7F00')
    $pass = Invoke-KitShot 'all' @('-MaxOffPalettePercent', '0.5')
    $shot = if ($pass.PSObject.Properties['shots']) { Get-First $pass.shots } else { $null }
    Assert-True ($pass.ok -and $null -ne $shot -and $shot.palette.offPalettePercent -eq 0) "every swatch in the palette: shot passes with 0% off ($(if ($pass.ok) { "$($shot.palette.onPalettePercent)% on" } else { Get-Code $pass }))"
    Assert-True ($pass.ok -and ($pass.palette.colours -join ',') -eq '#808080,#C84610,#328200,#377EB8,#FF7F00' -and $pass.palette.toleranceDeltaE -eq 3 -and $null -eq $pass.palette.problem) 'palette lists the colours read from docs/STYLE.md and the tolerance'

    Set-FixturePalette @('#808080', '#C84610', '#377EB8', '#FF7F00')
    $fail = Invoke-KitShot 'nogreen' @('-MaxOffPalettePercent', '0.5')
    Assert-True ((Get-Code $fail) -eq 'shot-off-palette') "the green swatch off the palette fails with shot-off-palette (got $(Get-Code $fail))"
    $failShot = if ($fail.PSObject.Properties['shots']) { Get-First $fail.shots } else { $null }
    $green = if ($failShot -and $failShot.PSObject.Properties['palette']) { Get-First $failShot.palette.colours } else { $null }
    Assert-True ($null -ne $green -and $green.hex -eq '#328200' -and $green.percent -gt 6 -and $green.percent -lt 10) "the off-palette colour is the green swatch, about 8% of the picture (got $(if ($green) { "$($green.hex) $($green.percent)%" }))"
    Assert-True ($null -ne $green -and $failShot.palette.image -and (Test-Path -LiteralPath $failShot.palette.image)) 'the marked picture is written'
    $warn = Invoke-KitShot 'warn' @()
    Assert-True ($warn.ok -and (Get-First $warn.shots).palette.offPalettePercent -gt 6) 'without -MaxOffPalettePercent the same picture only warns'

    Remove-Item -LiteralPath $styleFile
    $none = Invoke-KitShot 'none' @()
    Assert-True ($none.ok -and $none.palette.problem -match 'no docs/STYLE.md' -and -not (Get-First $none.shots).PSObject.Properties['palette']) 'without docs/STYLE.md shot passes and says why there is no palette check'
    $gate = Invoke-KitShot 'gate' @('-MaxOffPalettePercent', '1')
    Assert-True ((Get-Code $gate) -eq 'no-palette') "-MaxOffPalettePercent without a palette fails with no-palette (got $(Get-Code $gate))"

    # Palette groups: grey is UI, the four swatches are one world's. Mapped by art.json (or named with -Palette), the picture
    # is on its palette; unmapped, it is checked against UI and default only, and the swatches are off.
    Set-Content -LiteralPath $styleFile -Value @('# Swatches: style guide', '', '## Palette', '', '| Group | Role | Colour |', '|---|---|---|',
        '| UI | Grey | #808080 |', '| World a | ramp | Red #C84610 Green #328200 Blue #377EB8 Orange #FF7F00 |')
    $unmapped = Invoke-KitShot 'unmapped' @()
    Assert-True ($unmapped.ok -and (Get-First $unmapped.shots).palette.offPalettePercent -gt 6 -and $null -eq (Get-First $unmapped.shots).palette.group -and ($unmapped.palette.groups -join ';') -eq 'UI;World a') 'a scene in no group is checked against UI only, so the swatches are off'
    $namedShot = Invoke-KitShot 'named' @('-Palette', 'World a', '-MaxOffPalettePercent', '0.5')
    Assert-True ($namedShot.ok -and (Get-First $namedShot.shots).palette.offPalettePercent -eq 0 -and (Get-First $namedShot.shots).palette.group -eq 'World a') "-Palette 'World a' checks against that group and UI ($(Get-Code $namedShot))"
    Set-Content -LiteralPath (Join-Path $project 'art.json') -Value '{ "groups": { "**": "World a" } }'
    $mapped = Invoke-KitShot 'mapped' @('-MaxOffPalettePercent', '0.5')
    Assert-True ($mapped.ok -and (Get-First $mapped.shots).palette.group -eq 'World a') "art.json maps the scene to its group ($(Get-Code $mapped))"
    # One decode serves both: the greyscale view and the palette check of the same picture.
    $both = Invoke-KitShot 'both' @('-MaxOffPalettePercent', '0.5', '-ColorVision', 'achroma')
    $bothShot = Get-First $both.shots
    Assert-True ($both.ok -and $bothShot.palette.offPalettePercent -eq 0 -and (Test-Path -LiteralPath $bothShot.colorVision.achroma)) "-ColorVision achroma with a palette: both from one picture ($(Get-Code $both))"
    # art.json's tolerance is the project's; each off-palette colour names the scene lines that set it (the art inventory).
    Set-Content -LiteralPath (Join-Path $project 'art.json') -Value '{ "tolerance": 2 }'
    $traced = Invoke-KitShot 'traced' @()
    $tracedRed = @((Get-First $traced.shots).palette.colours | Where-Object { $_.counted -and $_.hex -eq '#C84610' })
    Assert-True ($traced.palette.toleranceDeltaE -eq 2 -and $tracedRed.Count -eq 1 -and (@($tracedRed[0].setIn) -join ' ') -match '^res://swatches\.tscn:\d+$') "shot takes art.json's tolerance, and an off colour names where it is set ($(if ($tracedRed.Count) { @($tracedRed[0].setIn) -join ' ' }))"
    $unknown = Invoke-KitShot 'unknown' @('-Palette', 'Nowhere')
    Assert-True ((Get-Code $unknown) -eq 'invalid-arguments' -and $unknown.error.message -match 'groups: UI, World a') "-Palette with an unknown group is refused, naming the groups (got $(Get-Code $unknown))"
}

Remove-Item -Recurse -Force $temp
if ($failures.Count) { throw "$($failures.Count) palette check(s) failed" }
Write-Host "palette self-test passed$(if ($NoGodot) { ' (without Godot)' })"
# The last kit run failed on purpose; GitHub's pwsh wrapper would exit with its code.
exit 0
