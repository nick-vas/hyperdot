#!/usr/bin/env pwsh
# Self-test of the art runner (lib/Art.ps1, docs/art-checks.md) on tests/art-fixture: Theme, override, ColorRect and
# StyleBoxFlat colours against the palette group of the scenes that use them; theme overrides on nodes; fonts against the
# Type table; the lineup; addons/, tests/ and exceptions skipped; art.json read and refused when wrong; warnings until the
# art lock (plan.json beta.artlock, or art.json "strict" without a plan); the colour inventory; doctor's notes. Then, with
# Godot (GODOT_BIN, or the kit installs it), `test -Runners art` end to end: runnerResults[].warnings and .inventory, the
# history's runnerWarnings, and status suggesting /look. -NoGodot stops before that part.
param([switch]$NoGodot)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = @()
function Assert-True([bool]$Condition, [string]$Name) {
    if ($Condition) { Write-Host "ok     $Name" } else { Write-Host "FAIL   $Name"; $script:failures += $Name }
}
foreach ($lib in 'Common', 'Report', 'Status', 'Assets', 'Palette', 'Plan', 'Workflow', 'Art') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }

# A copy of the fixture with real fonts (GUT's, OFL), so Godot can import it too; Caption.ttf stays missing on purpose.
$temp = Join-Path ([System.IO.Path]::GetTempPath()) "art-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
$project = Join-Path $temp 'game'
Copy-Item -Recurse -LiteralPath (Join-Path $PSScriptRoot 'art-fixture') $project
New-Item -ItemType Directory -Force (Join-Path $project 'fonts') | Out-Null
# The C# example has GUT once a run of the kit set it up there; on a fresh checkout (this test alone, or a CI part that runs
# no such step first) the test installs the same GUT release into a folder of its own instead.
$font = Join-Path $root 'examples/csharp/game/addons/gut/fonts/CourierPrime-Regular.ttf'
if (-not (Test-Path -LiteralPath $font)) {
    . (Join-Path $root 'ci/godot/lib/Setup.ps1')
    $exampleGodot = [regex]::Match((Get-Content -LiteralPath (Join-Path $root 'examples/csharp/game/project.godot') -Raw), 'config/features=PackedStringArray\("(\d+\.\d+)"').Groups[1].Value
    $gutHome = Join-Path $temp 'gut'
    # Before the try below: a failed download removes the copy of the fixture here, then stops the test. CatchStops makes
    # Stop-GodotCi throw instead of exiting, so the catch runs.
    $script:CatchStops = $true
    try { Install-Addon $gutHome "gut@$(Get-GutTag $exampleGodot)" }
    catch { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue; throw }
    finally { $script:CatchStops = $false }
    $font = Join-Path $gutHome 'addons/gut/fonts/CourierPrime-Regular.ttf'
}
foreach ($name in 'Title', 'Body', 'Rogue') {
    Copy-Item -LiteralPath $font (Join-Path $project "fonts/$name.ttf")
}
$info = [pscustomobject]@{ ProjectDir = $project }
# A PNG written byte by byte (colour type, palette, tRNS, interlace), for the source-image checks.
function New-TestPng([string]$Path, [int]$W, [int]$H, [int]$Type, [byte[][]]$Rows, [byte[]]$Plte, [byte[]]$Trns, [int]$Interlace = 0) {
    $crc = { param([byte[]]$b) $t = [uint32]::MaxValue; foreach ($x in $b) { $t = $t -bxor $x; for ($k = 0; $k -lt 8; $k++) { $t = if ($t -band 1) { [uint32](0xEDB88320u -bxor ($t -shr 1)) } else { [uint32]($t -shr 1) } } }; [uint32]($t -bxor [uint32]::MaxValue) }
    $be = { param([uint32]$v) [byte[]]@((($v -shr 24) -band 255), (($v -shr 16) -band 255), (($v -shr 8) -band 255), ($v -band 255)) }
    $out = [System.IO.MemoryStream]::new()
    $out.Write([byte[]]@(137, 80, 78, 71, 13, 10, 26, 10), 0, 8)
    $chunk = { param([string]$Name, [byte[]]$Data) $n = [System.Text.Encoding]::ASCII.GetBytes($Name); $out.Write((& $be ([uint32]$Data.Length)), 0, 4); $out.Write($n, 0, 4); if ($Data.Length) { $out.Write($Data, 0, $Data.Length) }; $out.Write((& $be (& $crc ([byte[]]($n + $Data)))), 0, 4) }
    & $chunk 'IHDR' ([byte[]]((& $be $W) + (& $be $H) + @(8, $Type, 0, 0, $Interlace)))
    if ($null -ne $Plte) { & $chunk 'PLTE' $Plte }
    if ($null -ne $Trns) { & $chunk 'tRNS' $Trns }
    $raw = [System.IO.MemoryStream]::new()
    foreach ($row in $Rows) { $raw.WriteByte(0); $raw.Write($row, 0, $row.Length) }
    $z = [System.IO.MemoryStream]::new(); $zs = [System.IO.Compression.ZLibStream]::new($z, [System.IO.Compression.CompressionMode]::Compress)
    $bytes = $raw.ToArray(); $zs.Write($bytes, 0, $bytes.Length); $zs.Dispose()
    & $chunk 'IDAT' $z.ToArray()
    & $chunk 'IEND' ([byte[]]@())
    [System.IO.File]::WriteAllBytes($Path, $out.ToArray())
}
# The shapes and icons project (#423): a project Theme with a rounded Panel, a square Button and a nine-patch PanelContainer;
# a menu whose Play button keeps Godot's default hover, pressed, disabled and focus boxes (radius 3), a Quit button with a
# shadow and a PanelContainer with a flat box set on the nodes; icons from a sheet, a file and code, against Shapes and Icons
# tables with one mistake of each kind.
function New-ShapesProject([string]$Dir) {
    New-Item -ItemType Directory -Force (Join-Path $Dir 'ui/icons'), (Join-Path $Dir 'ui/frames'), (Join-Path $Dir 'docs'), (Join-Path $Dir 'scripts') | Out-Null
    Set-Content -LiteralPath (Join-Path $Dir 'project.godot') -Value @('config_version=5', '', '[gui]', '', 'theme/custom="res://ui/theme.tres"', '', '[rendering]', '', 'renderer/rendering_method="gl_compatibility"')
    Set-Content -LiteralPath (Join-Path $Dir 'art.json') -Value '{ "classes": { "icons": { "glob": "ui/icons/**", "icons": true } } }'
    Import-PaletteCheck
    foreach ($png in @(@('ui/icons/heart.png', 16, 16), @('ui/icons/heart_empty.png', 16, 16), @('ui/icons/sheet.png', 32, 16), @('ui/icons/star.png', 16, 16), @('ui/icons/bolt.png', 16, 16), @('ui/frames/wood.png', 12, 12))) {
        $image = [GodotCi.PngImage]::new($png[1], $png[2]); $image.FillRect(0, 0, $png[1], $png[2], 0x806040); $image.Write((Join-Path $Dir $png[0]))
    }
    Set-Content -LiteralPath (Join-Path $Dir 'docs/STYLE.md') -Value @('# Shapes fixture', '', '## Shapes', '',
        '| Style | Box | Corner radius | Border | Shadow | Anti-aliasing | Textures | Why |', '|---|---|---|---|---|---|---|---|',
        '| * | StyleBoxFlat | 0 | 0 to 2 | 0 | off | | pixel-ruled boxes |',
        '| PanelContainer/panel | StyleBoxTexture | | | | | res://ui/frames/*.png | nine-patch frames |', '',
        '## Icons', '', '| Meaning | Icon | Use |', '|---|---|---|',
        '| Health | res://ui/icons/heart.png, res://ui/icons/heart_empty.png | full and empty |',
        '| Armour | res://ui/icons/sheet.png [0, 0, 16, 16] | |',
        '| Block chance | res://ui/icons/sheet.png [0, 0, 16, 16] | |',
        '| Gold | res://ui/icons/sheet.png [32, 0, 16, 16] | |',
        '| health | res://ui/icons/heart.png | |',
        '| Speed | res://ui/icons/missing.png | |')
    Set-Content -LiteralPath (Join-Path $Dir 'ui/theme.tres') -Value @('[gd_resource type="Theme" load_steps=5 format=3]', '',
        '[ext_resource type="Texture2D" path="res://ui/frames/wood.png" id="1_wood"]', '',
        '[sub_resource type="StyleBoxFlat" id="StyleBoxFlat_round"]', 'bg_color = Color(0.2, 0.2, 0.2, 1)', 'corner_radius_top_left = 4', 'corner_radius_top_right = 4', 'corner_radius_bottom_right = 4', 'corner_radius_bottom_left = 4', '',
        '[sub_resource type="StyleBoxFlat" id="StyleBoxFlat_square"]', 'border_width_left = 2', 'border_width_top = 2', 'border_width_right = 2', 'border_width_bottom = 2', '',
        '[sub_resource type="StyleBoxTexture" id="StyleBoxTexture_frame"]', 'texture = ExtResource("1_wood")', '',
        '[resource]', 'Button/styles/normal = SubResource("StyleBoxFlat_square")', 'Panel/styles/panel = SubResource("StyleBoxFlat_round")', 'PanelContainer/styles/panel = SubResource("StyleBoxTexture_frame")')
    Set-Content -LiteralPath (Join-Path $Dir 'ui/menu.tscn') -Value @('[gd_scene load_steps=8 format=3]', '',
        '[ext_resource type="Texture2D" path="res://ui/icons/heart.png" id="1_heart"]', '[ext_resource type="Texture2D" path="res://ui/icons/sheet.png" id="2_sheet"]', '[ext_resource type="Texture2D" path="res://ui/icons/star.png" id="3_star"]', '',
        '[sub_resource type="StyleBoxFlat" id="StyleBoxFlat_shadow"]', 'shadow_size = 4', '',
        '[sub_resource type="StyleBoxFlat" id="StyleBoxFlat_odd"]', '',
        '[sub_resource type="AtlasTexture" id="AtlasTexture_shield"]', 'atlas = ExtResource("2_sheet")', 'region = Rect2(0, 0, 16, 16)', '',
        '[sub_resource type="AtlasTexture" id="AtlasTexture_coin"]', 'atlas = ExtResource("2_sheet")', 'region = Rect2(16, 0, 16, 16)', '',
        '[node name="Menu" type="Control"]', '',
        '[node name="Play" type="Button" parent="."]', 'icon = ExtResource("3_star")', '',
        '[node name="Quit" type="Button" parent="."]', 'theme_override_styles/normal = SubResource("StyleBoxFlat_shadow")', '',
        '[node name="Frame" type="PanelContainer" parent="."]', '',
        '[node name="Odd" type="PanelContainer" parent="."]', 'theme_override_styles/panel = SubResource("StyleBoxFlat_odd")', '',
        '[node name="Hp" type="TextureRect" parent="Frame"]', 'texture = ExtResource("1_heart")', '',
        '[node name="Shield" type="TextureRect" parent="Frame"]', 'texture = SubResource("AtlasTexture_shield")', '',
        '[node name="Coin" type="TextureRect" parent="Frame"]', 'texture = SubResource("AtlasTexture_coin")', '',
        '[node name="Pop" type="PopupPanel" parent="."]', '',
        '[node name="Help" type="Label" parent="."]', 'tooltip_text = "Help"')
    # A box local to the scene is copied when the scene is made, so it has no path: judged once, at its section.
    Set-Content -LiteralPath (Join-Path $Dir 'ui/local.tscn') -Value @('[gd_scene load_steps=2 format=3]', '',
        '[sub_resource type="StyleBoxFlat" id="StyleBoxFlat_local"]', 'resource_local_to_scene = true', 'shadow_size = 4', '',
        '[node name="Local" type="Button"]', 'theme_override_styles/normal = SubResource("StyleBoxFlat_local")')
    # A tooltip under a parent's Theme that styles PopupPanel: square, so not the default theme's; a button that cannot take
    # focus never draws its focus box.
    Set-Content -LiteralPath (Join-Path $Dir 'ui/tip_theme.tres') -Value @('[gd_resource type="Theme" load_steps=2 format=3]', '',
        '[sub_resource type="StyleBoxFlat" id="StyleBoxFlat_tip"]', '', '[resource]', 'PopupPanel/styles/panel = SubResource("StyleBoxFlat_tip")')
    Set-Content -LiteralPath (Join-Path $Dir 'ui/tips.tscn') -Value @('[gd_scene load_steps=2 format=3]', '',
        '[ext_resource type="Theme" path="res://ui/tip_theme.tres" id="1_theme"]', '',
        '[node name="Tips" type="Control"]', 'theme = ExtResource("1_theme")', '',
        '[node name="Ask" type="Button" parent="."]', 'focus_mode = 0', 'tooltip_text = "Ask"')
    Set-Content -LiteralPath (Join-Path $Dir 'scripts/hud.gd') -Value @('extends Control', '', 'const HEART := preload("res://ui/icons/heart.png")', '', 'func _ready() -> void:', "`t`$Icon.texture = load(""res://ui/icons/bolt.png"")", "`t`$Star.texture = load('res://ui/icons/star.png')", '', 'const ICONS := "res://ui/icons/"', 'func icon(n: String) -> Texture2D:', "`treturn load(""res://ui/icons/%s.png"" % n)")
}
function Get-Lines($Result, [string]$Rule) { return @($Result.Findings | Where-Object Rule -eq $Rule | ForEach-Object { "$($_.File):$($_.Line)" } | Sort-Object) }

try {
    # --- art.json --------------------------------------------------------------------------------------------------------
    $read = Read-ArtConfig $project
    Assert-True ($read.Problems.Count -eq 0 -and $read.Config.exists -and $read.Config.tolerance -eq 3 -and $read.Config.lineup -eq 'style/lineup.tscn') "the fixture's art.json reads, tolerance 3 by default ($($read.Problems -join '; '))"
    $bad = Join-Path $temp 'bad'
    New-Item -ItemType Directory -Force $bad | Out-Null
    Set-Content -LiteralPath (Join-Path $bad 'art.json') -Value '{ "tolerence": 2, "style": "painterly", "checks": { "colors": false }, "classes": { "x": { "lineup": true } }, "strict": "yes" }'
    $problems = @((Read-ArtConfig $bad).Problems)
    Assert-True ($problems.Count -eq 5 -and $problems[0] -match "'tolerence'.*did you mean 'tolerance'" -and ($problems -join ' ') -match 'painterly' -and ($problems -join ' ') -match "unknown check 'colors'" -and ($problems -join ' ') -match "class 'x' needs a ""glob""" -and ($problems -join ' ') -match '"strict" is true or false') "a wrong art.json gives one problem per mistake ($($problems -join ' | '))"
    Set-Content -LiteralPath (Join-Path $bad 'art.json') -Value '{ "exceptions": { "pallete": ["ui/**"], "palette": ["x/**"], "zzz": ["y/**"] } }'
    $problems = @((Read-ArtConfig $bad).Problems)
    Assert-True ($problems.Count -eq 2 -and $problems[0] -match "unknown rule 'pallete' in ""exceptions"" \(did you mean 'palette'\?\)" -and $problems[1] -match "unknown rule 'zzz'") "a rule name exceptions does not know is a problem ($($problems -join ' | '))"
    Set-Content -LiteralPath (Join-Path $bad 'art.json') -Value '{ nope'
    Assert-True (@((Read-ArtConfig $bad).Problems)[0] -match 'not valid JSON') 'art.json that is not JSON is a problem'
    Set-Content -LiteralPath (Join-Path $bad 'art.json') -Value '{}'
    Assert-True (@((Read-ArtConfig $bad).Problems).Count -eq 0 -and (Read-ArtConfig $bad).Config.exists) '{} is a valid art.json'
    Assert-True ((ConvertFrom-GodotColor 'Color(0.878431, 0.32549, 0.227451, 1)') -eq 0xE0533A -and $null -eq (ConvertFrom-GodotColor 'Color(1, 0, 0, 0)') -and (ConvertFrom-GodotColor 'Color(2, -1, 0.5, 1)') -eq 0xFF0080) 'Godot colours round to 8 bits, clamp, and a transparent one is skipped'

    # --- the checks --------------------------------------------------------------------------------------------------------
    $result = Get-ArtFindings $info $read.Config
    $palette = Get-Lines $result 'palette'
    # The project Theme is used by every scene, so World a (cave.tscn) is allowed in it: its hover colour passes, the green
    # border and World b's water do not. The menu is in no group, so its danger red is off; the cave's lava is World a's.
    # The project Theme is named by uid in project.godot. The instanced swatch's colour (menu.tscn:20) and the inherited menu's
    # backdrop (menu_dark.tscn:8) are ColorRects written without a type; the inherited Warning's modulate is not a fill.
    Assert-True (($palette -join ' ') -eq 'res://ui/menu_dark.tscn:8 res://ui/menu.tscn:12 res://ui/menu.tscn:20 res://ui/theme.tres:13 res://ui/theme.tres:7') "palette: the green border, World b's water in the Theme, World a's red in a menu, and ColorRects of instanced and inherited scenes (got $($palette -join ' '))"
    $water = @($result.Findings | Where-Object { $_.Rule -eq 'palette' -and $_.Line -eq 13 })[0]
    Assert-True ($water.Message -match '#2060C0 is not in the palette \(UI and default, World a\)' -and $water.Message -match 'nearest #') "the finding names the colour, the groups and the nearest colour ($($water.Message))"
    Assert-True (@($result.Findings | Where-Object { $_.File -match 'addons|tests/|legacy' }).Count -eq 0) 'addons/, tests/ and the exception ui/legacy/** are skipped'
    Assert-True ((Get-Lines $result 'override') -join ' ' -eq 'res://ui/menu.tscn:12 res://ui/menu.tscn:13') 'override: the colour and the font set on the Warning label'
    $fonts = @($result.Findings | Where-Object Rule -eq 'font' | ForEach-Object { "$($_.File):$($_.Line)" })
    Assert-True (($fonts -join ' ') -eq 'docs/STYLE.md:19 res://ui/menu.tscn:3') "font: Caption.ttf is in the table but missing, Rogue.ttf is used but not in the table (got $($fonts -join ' '))"
    Assert-True ((Get-Lines $result 'lineup') -join ' ' -eq 'res://chars/goblin.tscn:0') 'lineup: the goblin is a character not in the lineup; the hero and the crate are'
    $inventory = @($result.Inventory)
    $red = @($inventory | Where-Object hex -eq '#E0533A')[0]
    Assert-True ($inventory[0].hex -eq '#1E1E24' -and $red.count -eq 2 -and ($red.setIn -join ' ') -eq 'res://ui/menu.tscn:12 res://ui/theme.tres:12') "the inventory counts each colour with where it is set, most used first ($(@($inventory | ForEach-Object { "$($_.hex)x$($_.count)" }) -join ' '))"
    Assert-True (@(Find-ArtColourSource $inventory '#E1543A' 3) -join ' ' -eq 'res://ui/menu.tscn:12 res://ui/theme.tres:12 res://levels/area1/cave.tscn:11') 'a colour seen on screen is traced to every file setting a colour within the tolerance'

    # A model wrapped in its own scene is in the lineup when the lineup has the wrapper; a font named by uid is resolved.
    $models = Join-Path $temp 'models'
    Copy-Item -Recurse -LiteralPath $project $models
    New-Item -ItemType Directory -Force (Join-Path $models 'models') | Out-Null
    Set-Content -LiteralPath (Join-Path $models 'models/tree.glb') -Value ''
    Set-Content -LiteralPath (Join-Path $models 'models/tree.tscn') -Value @('[gd_scene load_steps=2 format=3]', '', '[ext_resource type="PackedScene" path="res://models/tree.glb" id="1_tree"]', '', '[node name="Tree" instance=ExtResource("1_tree")]')
    Set-Content -LiteralPath (Join-Path $models 'models/rock.glb') -Value ''
    Set-Content -LiteralPath (Join-Path $models 'style/lineup.tscn') -Value ((Get-Content -LiteralPath (Join-Path $models 'style/lineup.tscn') -Raw) -replace '(?m)^\[node name="Lineup"', "[ext_resource type=`"PackedScene`" path=`"res://models/tree.tscn`" id=`"3_tree`"]`n`n[node name=`"Lineup`"")
    Set-Content -LiteralPath (Join-Path $models 'art.json') -Value '{ "classes": { "models": { "glob": "models/**", "lineup": true } }, "lineup": "style/lineup.tscn" }'
    Set-Content -LiteralPath (Join-Path $models 'fonts/Rogue.ttf.import') -Value @('[remap]', '', 'importer="font_data_dynamic"', 'type="FontFile"', 'uid="uid://r0guef0nt"')
    Set-Content -LiteralPath (Join-Path $models 'project.godot') -Value ((Get-Content -LiteralPath (Join-Path $models 'project.godot') -Raw) -replace 'theme/custom_font="res://fonts/Body.ttf"', 'theme/custom_font="uid://r0guef0nt"')
    $modelResult = Get-ArtFindings ([pscustomobject]@{ ProjectDir = $models }) (Read-ArtConfig $models).Config
    Assert-True ((Get-Lines $modelResult 'lineup') -join ' ' -eq 'res://models/rock.glb:0') "a .glb in the lineup through its own scene counts; one that is not is named (got $((Get-Lines $modelResult 'lineup') -join ' '))"
    Assert-True (@($modelResult.Findings | Where-Object { $_.Rule -eq 'font' -and $_.File -eq 'res://project.godot' -and $_.Message -match 'res://fonts/Rogue\.ttf' }).Count -eq 1) 'the project font named by uid is read from its .import file and checked'
    # A later test run of other runners, or with -Filter, does not hide the art runner's last run.
    $history = @(
        [pscustomobject]@{ command = 'test'; scope = [pscustomobject]@{ runners = @('art', 'gut'); filter = '' }; runnerWarnings = [pscustomobject]@{ art = 3 } },
        [pscustomobject]@{ command = 'test'; scope = [pscustomobject]@{ runners = @('gut'); filter = '' }; runnerWarnings = [pscustomobject]@{} },
        [pscustomobject]@{ command = 'test'; scope = [pscustomobject]@{ runners = @('art'); filter = 'x' }; runnerWarnings = [pscustomobject]@{} })
    $byRunner = Get-LastRunnerRuns $history
    Assert-True ($byRunner['test:art'].runnerWarnings.art -eq 3 -and @($byRunner['test:gut'].runnerWarnings.PSObject.Properties).Count -eq 0) 'the art runner''s newest full run is kept apart from later runs of other runners'

    # Import rules per class (#331): pixel style fills in doctor's pixel-art rules and Nearest filtering; a class's own
    # "import" adds to them. The .import files, the nodes' texture_filter (their own, a parent's, the project's) and the
    # defaults of new imports.
    $imports = Join-Path $temp 'imports'
    foreach ($dir in 'sprites', 'ui') { New-Item -ItemType Directory -Force (Join-Path $imports $dir) | Out-Null }
    Set-Content -LiteralPath (Join-Path $imports 'project.godot') -Value @('config_version=5', '', '[importer_defaults]', '', 'texture={', '"compress/mode": 0,', '"mipmaps/generate": false', '}', '', '[rendering]', '', 'textures/canvas_textures/default_texture_filter=0')
    Set-Content -LiteralPath (Join-Path $imports 'art.json') -Value '{ "style": "pixel", "classes": { "sprites": { "glob": "sprites/**" }, "ui": { "glob": "ui/**", "import": { "maxSize": 64, "filter": "linear" } } } }'
    function New-PngHeader([string]$Path, [int]$Size) {
        $bytes = [byte[]]@(0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52, 0, 0, 0, $Size, 0, 0, 0, $Size, 8, 6, 0, 0, 0)
        [System.IO.File]::WriteAllBytes($Path, $bytes)
    }
    function Set-Import([string]$Path, [int]$Mode, [string]$Mipmaps, [int]$Detect, [int]$Limit) {
        Set-Content -LiteralPath "$Path.import" -Value @('[remap]', '', 'importer="texture"', 'type="CompressedTexture2D"', '', '[params]', '',
            "compress/mode=$Mode", "mipmaps/generate=$Mipmaps", "process/size_limit=$Limit", "detect_3d/compress_to=$Detect")
    }
    foreach ($image in @(@('sprites/hero.png', 0, 'true', 0, 0, 128), @('sprites/ok.png', 0, 'false', 0, 0, 128), @('sprites/tile.png', 2, 'false', 1, 0, 128), @('ui/big.png', 0, 'false', 0, 0, 128),
        @('ui/small.png', 0, 'false', 0, 32, 128), @('ui/icon.png', 0, 'false', 0, 2048, 32), @('sprites/run.png', 0, 'false', 0, 0, 128), @('sprites/button.png', 0, 'false', 0, 0, 128))) {
        New-PngHeader (Join-Path $imports $image[0]) $image[5]
        Set-Import (Join-Path $imports $image[0]) $image[1] $image[2] $image[3] $image[4]
    }
    # A SpriteFrames resource, a scene instanced under a linear parent, and one under a CanvasLayer (which ends inheritance).
    Set-Content -LiteralPath (Join-Path $imports 'sprites/run.tres') -Value @('[gd_resource type="SpriteFrames" load_steps=2 format=3]', '', '[ext_resource type="Texture2D" path="res://sprites/run.png" id="1_run"]', '',
        '[resource]', 'animations = [{ "frames": [{ "duration": 1.0, "texture": ExtResource("1_run") }], "loop": true, "name": &"run", "speed": 5.0 }]')
    Set-Content -LiteralPath (Join-Path $imports 'hud.tscn') -Value @('[gd_scene load_steps=2 format=3]', '', '[ext_resource type="Texture2D" path="res://sprites/button.png" id="1_button"]', '',
        '[node name="Hud" type="Control"]', '', '[node name="Pause" type="TextureButton" parent="."]', 'texture_normal = ExtResource("1_button")')
    Set-Content -LiteralPath (Join-Path $imports 'main.tscn') -Value @('[gd_scene load_steps=4 format=3]', '', '[ext_resource type="PackedScene" path="res://hud.tscn" id="1_hud"]', '[ext_resource type="SpriteFrames" path="res://sprites/run.tres" id="2_run"]', '[ext_resource type="Texture2D" path="res://sprites/ok.png" id="3_ok"]', '',
        '[node name="Main" type="Control"]', 'texture_filter = 2', '',
        '[node name="Hud" parent="." instance=ExtResource("1_hud")]', '',
        '[node name="Runner" type="AnimatedSprite2D" parent="."]', 'sprite_frames = ExtResource("2_run")', '',
        '[node name="Layer" type="CanvasLayer" parent="."]', '',
        '[node name="Crisp" type="Sprite2D" parent="Layer"]', 'texture = ExtResource("3_ok")', '',
        '[node name="Billboard" type="Sprite3D" parent="."]', 'texture = ExtResource("3_ok")')
    Set-Content -LiteralPath (Join-Path $imports 'level.tscn') -Value @('[gd_scene load_steps=4 format=3]', '',
        '[ext_resource type="Texture2D" path="res://sprites/hero.png" id="1_hero"]', '[ext_resource type="Texture2D" path="res://sprites/ok.png" id="2_ok"]', '[ext_resource type="Texture2D" path="res://ui/big.png" id="3_big"]', '',
        '[node name="Level" type="Node2D"]', '',
        '[node name="Hero" type="Sprite2D" parent="."]', 'texture = ExtResource("1_hero")', '',
        '[node name="Blurry" type="Sprite2D" parent="."]', 'texture_filter = 2', 'texture = ExtResource("2_ok")', '',
        '[node name="Panel" type="Control" parent="."]', 'texture_filter = 1', '',
        '[node name="Icon" type="TextureRect" parent="Panel"]', 'texture = ExtResource("3_big")')
    $importResult = Get-ArtFindings ([pscustomobject]@{ ProjectDir = $imports }) (Read-ArtConfig $imports).Config
    $importMessages = @($importResult.Findings | Where-Object Rule -eq 'import' | ForEach-Object { "$($_.File) $($_.Message)" })
    Assert-True (@($importMessages | Where-Object { $_ -match '^res://sprites/hero\.png class sprites: mipmaps/generate is true' }).Count -eq 1) "pixel style: a sprite with mipmaps ($($importMessages -join ' | '))"
    Assert-True (@($importMessages | Where-Object { $_ -match '^res://sprites/tile\.png class sprites: (compress/mode is vram|detect_3d/compress_to is on)' }).Count -eq 2) 'pixel style: VRAM compression and Detect 3D'
    Assert-True (@($importMessages | Where-Object { $_ -match '^res://ui/big\.png class ui: the image is 128x128 with no process/size_limit, so it imports at 128 px; the class allows 64' }).Count -eq 1 -and @($importMessages | Where-Object { $_ -match 'small\.png|icon\.png|ok\.png' }).Count -eq 0) "maxSize: an image over it without a size limit; one capped at 32, and a 32 px icon with a limit of 2048, pass ($($importMessages -join ' | '))"
    Assert-True (@($importMessages | Where-Object { $_ -match '^res://project\.godot new texture imports default to detect_3d/compress_to' }).Count -eq 1) 'pixel style: new imports would still get Detect 3D'
    $filters = @($importResult.Findings | Where-Object Rule -eq 'filter' | ForEach-Object { "$($_.Line) $($_.Message)" })
    $filterText = $filters -join ' | '
    Assert-True (@($filters | Where-Object { $_ -match '^14 Blurry draws res://sprites/ok\.png \(class sprites\) through texture with linear filtering from texture_filter on Blurry in res://level\.tscn; the class wants nearest$' }).Count -eq 1 -and @($filters | Where-Object { $_ -match '^20 Icon draws res://ui/big\.png \(class ui\) through texture with nearest filtering from texture_filter on Panel in res://level\.tscn; the class wants linear$' }).Count -eq 1 -and $filterText -notmatch 'Hero ') "filter: a node's own, and a parent's, against the class; the hero inherits the project's Nearest ($filterText)"
    Assert-True (@($filters | Where-Object { $_ -match '^8 Pause draws res://sprites/button\.png .* through texture_normal with linear filtering from texture_filter on the root of res://main\.tscn' }).Count -eq 1) 'filter: a TextureButton in an instanced scene inherits the linear filter of the scene that instances it'
    Assert-True (@($filters | Where-Object { $_ -match '^13 Runner draws res://sprites/run\.png .* through sprite_frames with linear' }).Count -eq 1) 'filter: an AnimatedSprite2D draws its SpriteFrames'' images'
    Assert-True (@($filters | Where-Object { $_ -match 'Crisp' }).Count -eq 0) 'filter: a CanvasLayer ends inheritance, so the sprite under it gets the project''s Nearest'
    Assert-True (@($filters | Where-Object { $_ -match '^21 Billboard .* with linear filtering from Sprite3D texture_filter 3' }).Count -eq 1) 'filter: a Sprite3D reads its own numbers (linear with mipmaps by default)'
    Assert-True ($filters.Count -eq 5) "five filter findings ($($filters.Count))"
    # null takes a rule "style": "pixel" gives back off, for one class.
    Set-Content -LiteralPath (Join-Path $imports 'art.json') -Value '{ "style": "pixel", "classes": { "sprites": { "glob": "sprites/**", "import": { "mipmaps": null, "compress": null, "detect3d": null } } } }'
    Assert-True (@((Get-ArtFindings ([pscustomobject]@{ ProjectDir = $imports }) (Read-ArtConfig $imports).Config).Findings | Where-Object { $_.Rule -eq 'import' -and $_.File -match 'sprites/' }).Count -eq 0) 'null switches the pixel-art import rules off for one class'
    Set-Content -LiteralPath (Join-Path $imports 'art.json') -Value '{ "classes": { "x": { "glob": "x/**", "import": { "mipmap": false, "compress": "jpeg", "maxSize": 0, "filter": "smooth" } } } }'
    $importProblems = @((Read-ArtConfig $imports).Problems)
    Assert-True ($importProblems.Count -eq 4) "a wrong import rule is named: unknown key, compress mode, size, filter ($($importProblems -join ' | '))"
    Set-Content -LiteralPath (Join-Path $imports 'art.json') -Value '{ "classes": { "x": { "glob": "x/**", "import": { "detect3d": true } } } }'
    Assert-True (@((Read-ArtConfig $imports).Problems).Count -eq 1) 'detect3d true is refused: it would check nothing'

    # Source images (#335): opaque pixels against the palette, the grid, semi-transparent pixels in a pixel-art style, tRNS,
    # a file that cannot be read, whole-number scales, and the cache.
    $sources = Join-Path $temp 'sources'
    foreach ($dir in 'chars', 'tiles', 'parallax') { New-Item -ItemType Directory -Force (Join-Path $sources $dir) | Out-Null }
    Set-Content -LiteralPath (Join-Path $sources 'project.godot') -Value 'config_version=5'
    New-Item -ItemType Directory -Force (Join-Path $sources 'docs') | Out-Null
    Set-Content -LiteralPath (Join-Path $sources 'docs/STYLE.md') -Value @('## Palette', '', '| Group | Role | Colour |', '|---|---|---|', '| UI | Ink | #101010 |', '| World a | Lava | #FF0000 |')
    Set-Content -LiteralPath (Join-Path $sources 'art.json') -Value '{ "style": "pixel", "classes": { "chars": { "glob": "chars/**", "palette": true, "grid": 16 }, "tiles": { "glob": "tiles/**", "palette": "World a" } }, "exceptions": { "wholeScale": ["parallax/**"] } }'
    # One 16x16 RGBA sprite: transparent, with lava, 3 green pixels off the palette and 2 half-transparent ones.
    $rows = @(for ($y = 0; $y -lt 16; $y++) {
        , [byte[]]@(for ($x = 0; $x -lt 16; $x++) {
            if ($y -eq 0 -and $x -lt 3) { 0, 255, 0, 255 } elseif ($y -eq 1 -and $x -lt 2) { 255, 0, 0, 128 } elseif ($y -gt 8) { 255, 0, 0, 255 } else { 0, 0, 0, 0 }
        })
    })
    New-TestPng (Join-Path $sources 'chars/hero.png') 16 16 6 $rows
    New-TestPng (Join-Path $sources 'chars/odd.png') 15 16 6 @(for ($y = 0; $y -lt 16; $y++) { , [byte[]]@(for ($x = 0; $x -lt 15; $x++) { 255, 0, 0, 255 }) })
    New-TestPng (Join-Path $sources 'chars/inter.png') 16 16 2 @(for ($y = 0; $y -lt 16; $y++) { , [byte[]]::new(48) }) $null $null 1
    # Indexed, entry 0 made transparent by tRNS: its black is not looked at.
    New-TestPng (Join-Path $sources 'tiles/floor.png') 2 1 3 (, [byte[]]@(0, 1)) ([byte[]]@(0, 0, 0, 255, 0, 0)) ([byte[]]@(0))
    foreach ($name in 'level', 'parallax/far') {
        Set-Content -LiteralPath (Join-Path $sources "$name.tscn") -Value @('[gd_scene format=3]', '', '[node name="Root" type="Node2D"]', '',
            '[node name="Hero" type="Sprite2D" parent="."]', 'scale = Vector2(1.5, 1.5)', '',
            '[node name="Big" type="Sprite2D" parent="."]', 'scale = Vector2(2, 2)', '',
            '[node name="Panel" type="TextureRect" parent="."]', 'scale = Vector2(1.5, 1.5)')
    }
    $sourceInfo = [pscustomobject]@{ ProjectDir = $sources }
    $sourceResult = Get-ArtFindings $sourceInfo (Read-ArtConfig $sources).Config
    $sourceText = @($sourceResult.Findings | Where-Object Rule -eq 'source' | ForEach-Object { "$($_.File) $($_.Message)" })
    Assert-True (@($sourceText | Where-Object { $_ -match '^res://chars/hero\.png class chars: 3 of 115 opaque pixels are off the palette: #00FF00 x3 \(nearest #' }).Count -eq 1) "source: 3 green pixels off the palette, counted among the opaque ones only ($($sourceText -join ' | '))"
    Assert-True (@($sourceText | Where-Object { $_ -match '^res://chars/hero\.png class chars: has 2 semi-transparent pixel' }).Count -eq 1) 'source: semi-transparent pixels in a pixel-art style'
    Assert-True (@($sourceText | Where-Object { $_ -match '^res://chars/odd\.png class chars: is 15x16, not a multiple of the 16 px grid' }).Count -eq 1) 'source: a size off the grid'
    Assert-True (@($sourceText | Where-Object { $_ -match '^res://chars/inter\.png class chars: cannot be read: .*interlaced' }).Count -eq 1) 'source: an interlaced PNG is a finding, not an error'
    Assert-True (@($sourceText | Where-Object { $_ -match 'floor\.png' }).Count -eq 0) 'source: tRNS makes an indexed colour transparent, so it is not judged'
    $scales = @($sourceResult.Findings | Where-Object Rule -eq 'wholeScale' | ForEach-Object { "$($_.File):$($_.Line)" })
    Assert-True (($scales -join ' ') -eq 'res://level.tscn:6') "wholeScale: a Sprite2D at 1.5, not one at 2, not a TextureRect, not under exceptions.wholeScale ($($scales -join ' '))"
    # The cache: a second run reads it (a planted result shows), a changed file is decoded again.
    $cacheFile = Join-Path $sources '.godot/hyperdot-art-cache.json'
    $cached = Get-Content -LiteralPath $cacheFile -Raw | ConvertFrom-Json -AsHashtable
    Assert-True ($cached['version'] -eq 1 -and $cached['files'].Count -eq 4) "the cache holds the 4 images ($($cached['files'].Count))"
    $cached['files']['chars/odd.png']['result']['width'] = 17
    ConvertTo-Json -InputObject $cached -Depth 8 | Set-Content -LiteralPath $cacheFile
    $again = @((Get-ArtFindings $sourceInfo (Read-ArtConfig $sources).Config).Findings | Where-Object { $_.Rule -eq 'source' -and $_.File -match 'odd' } | ForEach-Object Message)
    Assert-True (@($again -match 'is 17x16').Count -eq 1) 'an unchanged image is read from the cache'
    (Get-Item -LiteralPath (Join-Path $sources 'chars/odd.png')).LastWriteTimeUtc = [datetime]::UtcNow.AddMinutes(1)
    $again = @((Get-ArtFindings $sourceInfo (Read-ArtConfig $sources).Config).Findings | Where-Object { $_.Rule -eq 'source' -and $_.File -match 'odd' } | ForEach-Object Message)
    Assert-True (@($again -match 'is 15x16').Count -eq 1) 'a changed image is decoded again'
    Set-Content -LiteralPath (Join-Path $sources 'art.json') -Value '{ "classes": { "tiles": { "glob": "tiles/**", "palette": "World A" } } }'
    $typo = @((Get-ArtFindings $sourceInfo (Read-ArtConfig $sources).Config).Findings | Where-Object Rule -eq 'source' | ForEach-Object { "$($_.File) $($_.Message)" })
    Assert-True ($typo.Count -eq 1 -and $typo[0] -match "^res://art\.json class tiles names the palette group 'World A', which the Palette table") "a palette group the table lacks is named, not used ($($typo -join ' | '))"
    Set-Content -LiteralPath $cacheFile -Value '{"version":1,"files":[1,2]}'
    Set-Content -LiteralPath (Join-Path $sources 'art.json') -Value '{ "classes": { "chars": { "glob": "chars/**", "grid": 16 } } }'
    Assert-True (@((Get-ArtFindings $sourceInfo (Read-ArtConfig $sources).Config).Findings | Where-Object { $_.File -match 'odd' }).Count -eq 1) 'a cache file of the wrong shape is ignored'

    # Grading in scenes (#330): two levels of one group share an Environment .tres; a third embeds its own, leaves the
    # tonemapper to Godot's default (linear) and sets another exposure; a 2D screen's CanvasModulate; camera attributes.
    $grade = Join-Path $temp 'grading'
    foreach ($dir in 'levels', 'docs', 'ui') { New-Item -ItemType Directory -Force (Join-Path $grade $dir) | Out-Null }
    Set-Content -LiteralPath (Join-Path $grade 'project.godot') -Value 'config_version=5'
    Set-Content -LiteralPath (Join-Path $grade 'art.json') -Value '{ "groups": { "levels/**": "World a" } }'
    Set-Content -LiteralPath (Join-Path $grade 'docs/STYLE.md') -Value @('## Palette', '', '| Group | Role | Colour |', '|---|---|---|', '| UI | Ink | #101010 |', '| World a | Sun | #FFF4E0 |', '', '## Grading', '',
        '| Group | Setting | Allowed | Why |', '|---|---|---|---|',
        '| World a | Environment.tonemap_mode | one of filmic, aces | |', '| World a | Environment.tonemap_exposure | 0.9 to 1.1 | |',
        '| default | CanvasModulate.color | #FFFFFF | |', '| default | CameraAttributesPractical.exposure_multiplier | 0.9 to 1.1 | |')
    Set-Content -LiteralPath (Join-Path $grade 'levels/shared.tres') -Value @('[gd_resource type="Environment" format=3]', '', '[resource]', 'tonemap_mode = 2', 'tonemap_exposure = 1.0')
    foreach ($level in 'one', 'two') {
        Set-Content -LiteralPath (Join-Path $grade "levels/$level.tscn") -Value @('[gd_scene load_steps=2 format=3]', '', '[ext_resource type="Environment" path="res://levels/shared.tres" id="1_env"]', '',
            '[node name="Level" type="Node3D"]', '', '[node name="WorldEnvironment" type="WorldEnvironment" parent="."]', 'environment = ExtResource("1_env")')
    }
    Set-Content -LiteralPath (Join-Path $grade 'levels/three.tscn') -Value @('[gd_scene load_steps=3 format=3]', '',
        '[sub_resource type="Environment" id="Environment_own"]', 'tonemap_exposure = 1.5', '',
        '[sub_resource type="CameraAttributesPractical" id="Attrs"]', 'exposure_multiplier = 2.0', '',
        '[node name="Level" type="Node3D"]', '', '[node name="WorldEnvironment" type="WorldEnvironment" parent="."]', 'environment = SubResource("Environment_own")', 'camera_attributes = SubResource("Attrs")')
    Set-Content -LiteralPath (Join-Path $grade 'ui/night.tscn') -Value @('[gd_scene format=3]', '', '[node name="Night" type="Node2D"]', '', '[node name="Tint" type="CanvasModulate" parent="."]', 'color = Color(0.5, 0.5, 0.8, 1)')
    $gradeResult = Get-ArtFindings ([pscustomobject]@{ ProjectDir = $grade }) (Read-ArtConfig $grade).Config
    $gradeText = @($gradeResult.Findings | Where-Object Rule -eq 'environment' | ForEach-Object { "$($_.File):$($_.Line) $($_.Message)" })
    Assert-True (@($gradeText | Where-Object { $_ -match '^res://levels/three\.tscn:12 WorldEnvironment in the level res://levels/three\.tscn embeds its own Environment' }).Count -eq 1 -and @($gradeText | Where-Object { $_ -match 'embeds' }).Count -eq 1) "a level that embeds its Environment is named; the two sharing a .tres are not ($($gradeText -join ' | '))"
    Assert-True (@($gradeText | Where-Object { $_ -match '^res://levels/three\.tscn:3 Environment\.tonemap_mode is linear \(res://levels/three\.tscn:3 \(embedded\), in res://levels/three\.tscn\); the Grading table allows one of filmic, aces \(docs/STYLE\.md line 12\)$' }).Count -eq 1) 'a tonemapper left to Godot''s default (linear) is not one of the allowed, at the Environment that leaves it out'
    Assert-True (@($gradeText | Where-Object { $_ -match '^res://levels/three\.tscn:4 Environment\.tonemap_exposure is 1\.5 ' }).Count -eq 1 -and @($gradeText | Where-Object { $_ -match 'shared\.tres:\d+ Environment' }).Count -eq 0) 'an exposure out of range in the embedded one; the shared .tres passes'
    Assert-True (@($gradeText | Where-Object { $_ -match '^res://docs/STYLE\.md:13 Environment\.tonemap_exposure differs between levels of World a: res://levels/one\.tscn 1; res://levels/three\.tscn 1\.5; res://levels/two\.tscn 1$' }).Count -eq 1) 'the exposure differs between levels of one group, at its Grading row'
    Assert-True (@($gradeText | Where-Object { $_ -match '^res://ui/night\.tscn:6 CanvasModulate\.color is #8080CC' }).Count -eq 1 -and @($gradeText | Where-Object { $_ -match '^res://levels/three\.tscn:7 CameraAttributesPractical\.exposure_multiplier is 2 ' }).Count -eq 1) 'CanvasModulate and camera attributes from the scenes'
    # The review's cases: a shared environment scene instanced by levels, an inherited level overriding its sun, a prop
    # light (not a level), a hidden light, the project default Environment, a light enum by name, shader comments.
    New-Item -ItemType Directory -Force (Join-Path $grade 'common'), (Join-Path $grade 'props'), (Join-Path $grade 'other') | Out-Null
    Set-Content -LiteralPath (Join-Path $grade 'art.json') -Value '{ "groups": { "levels/**": "World a", "other/**": "World b" } }'
    Add-Content -LiteralPath (Join-Path $grade 'docs/STYLE.md') -Value @('| World a | DirectionalLight3D.light_energy | 0.5 to 2 | |', '| World a | DirectionalLight3D.directional_shadow_mode | one of pssm 4 splits (slow) | |',
        '| World b | Environment.tonemap_mode | one of aces | |', '| default | Shader:veil.strength | 0.5 to 0.7 | |')
    Set-Content -LiteralPath (Join-Path $grade 'common/world_env.tscn') -Value @('[gd_scene load_steps=2 format=3]', '', '[sub_resource type="Environment" id="Env"]', 'tonemap_mode = 3', '',
        '[node name="WorldEnvironment" type="WorldEnvironment"]', 'environment = SubResource("Env")')
    Set-Content -LiteralPath (Join-Path $grade 'props/torch.tscn') -Value @('[gd_scene format=3]', '', '[node name="Torch" type="Node3D"]', '', '[node name="Flame" type="OmniLight3D" parent="."]', 'light_energy = 0.6')
    Set-Content -LiteralPath (Join-Path $grade 'levels/base.tscn') -Value @('[gd_scene load_steps=3 format=3]', '', '[ext_resource type="PackedScene" path="res://common/world_env.tscn" id="1_env"]', '[ext_resource type="PackedScene" path="res://props/torch.tscn" id="2_torch"]', '',
        '[node name="Base" type="Node3D"]', '', '[node name="Env" parent="." instance=ExtResource("1_env")]', '',
        '[node name="Sun" type="DirectionalLight3D" parent="."]', 'directional_shadow_mode = 2', '', '[node name="Torch" parent="." instance=ExtResource("2_torch")]', '',
        '[node name="Moon" type="DirectionalLight3D" parent="."]', 'visible = false', 'light_energy = 50.0')
    Set-Content -LiteralPath (Join-Path $grade 'levels/inherited.tscn') -Value @('[gd_scene load_steps=2 format=3]', '', '[ext_resource type="PackedScene" path="res://levels/base.tscn" id="1_base"]', '',
        '[node name="Base" instance=ExtResource("1_base")]', '', '[node name="Sun" parent="." index="1"]', 'light_energy = 9.0')
    Set-Content -LiteralPath (Join-Path $grade 'default_env.tres') -Value @('[gd_resource type="Environment" format=3]', '', '[resource]', 'tonemap_mode = 0')
    Set-Content -LiteralPath (Join-Path $grade 'project.godot') -Value @('config_version=5', '', '[rendering]', '', 'environment/defaults/default_environment="res://default_env.tres"')
    Set-Content -LiteralPath (Join-Path $grade 'other/cave.tscn') -Value @('[gd_scene format=3]', '', '[node name="Cave" type="Node3D"]', '', '[node name="Camera3D" type="Camera3D" parent="."]')
    Set-Content -LiteralPath (Join-Path $grade 'veil.gdshader') -Value @('shader_type canvas_item;', '/* uniform float strength = 0.6; */', 'uniform lowp float strength : hint_range(0.0, 1.0) = 0.9; // the real one', 'void fragment() {}')
    Set-Content -LiteralPath (Join-Path $grade 'other/hud.tscn') -Value @('[gd_scene load_steps=3 format=3]', '', '[ext_resource type="Shader" path="res://veil.gdshader" id="1_veil"]', '', '[sub_resource type="ShaderMaterial" id="Veil"]', 'shader = ExtResource("1_veil")', '',
        '[node name="Hud" type="Control"]', '', '[node name="Veil" type="ColorRect" parent="."]', 'material = SubResource("Veil")', 'anchors_preset = 15', 'anchor_right = 1.0', 'anchor_bottom = 1.0')
    $more = @((Get-ArtFindings ([pscustomobject]@{ ProjectDir = $grade }) (Read-ArtConfig $grade).Config).Findings | Where-Object Rule -eq 'environment' | ForEach-Object { "$($_.File):$($_.Line) $($_.Message)" })
    $moreText = $more -join ' | '
    Assert-True (@($more | Where-Object { $_ -match 'world_env\.tscn:\d+ .*embeds' }).Count -eq 0 -and @($more | Where-Object { $_ -match 'tonemap_mode differs between levels of World a: res://levels/base\.tscn aces; res://levels/inherited\.tscn aces' }).Count -eq 1) "a shared environment scene instanced by a level is the level's environment, and not told to become a .tres ($moreText)"
    Assert-True (@($more | Where-Object { $_ -match '^res://levels/inherited\.tscn:8 DirectionalLight3D\.light_energy is 9 ' }).Count -eq 1) 'an inherited level''s override of its sun is checked, at the line that writes it'
    Assert-True (@($more | Where-Object { $_ -match 'torch\.tscn 0\.6|Moon|is 50 ' }).Count -eq 0 -and @($more | Where-Object { $_ -match 'light_energy differs between levels of World a: res://levels/base\.tscn 1; res://levels/inherited\.tscn 9' }).Count -eq 1) 'a prop''s light is not a level, a hidden light is not drawn; the inherited level''s brighter sun differs from its base'
    Assert-True (@($more | Where-Object { $_ -match 'directional_shadow_mode' }).Count -eq 0) 'a light enum is compared by name, as shot records it (pssm 4 splits (slow))'
    Assert-True (@($more | Where-Object { $_ -match '^res://default_env\.tres:4 Environment\.tonemap_mode is linear .*\(the project default\), in res://other/cave\.tscn' }).Count -eq 1) 'a 3D level without an Environment draws with the project default'
    Assert-True (@($more | Where-Object { $_ -match 'Shader:veil\.strength is 0\.9 ' }).Count -eq 1) 'a shader default after a precision qualifier, with a commented-out uniform ignored'
    $gradeOff = (Read-ArtConfig $grade).Config
    $gradeOff.checks['environment'] = $false
    Assert-True (@((Get-ArtFindings ([pscustomobject]@{ ProjectDir = $grade }) $gradeOff).Findings | Where-Object Rule -eq 'environment').Count -eq 0) '"checks": { "environment": false } turns it off'

    # Materials (#409): StandardMaterial3D and ORMMaterial3D sections, the import of the textures they use, and their albedo.
    $mats = Join-Path $temp 'materials'
    New-Item -ItemType Directory -Force (Join-Path $mats 'tex') | Out-Null
    Set-Content -LiteralPath (Join-Path $mats 'project.godot') -Value 'config_version=5'
    Set-Content -LiteralPath (Join-Path $mats 'art.json') -Value '{}'
    $solid = { param([int]$R, [int]$G, [int]$B) @(for ($y = 0; $y -lt 8; $y++) { , [byte[]]@(for ($x = 0; $x -lt 8; $x++) { $R, $G, $B }) }) }
    # A tangent-space normal map: unit normals tilted a little each way, around 128, 128, 255.
    $bumpRows = @(for ($y = 0; $y -lt 8; $y++) { , [byte[]]@(for ($x = 0; $x -lt 8; $x++) { (118 + 3 * $x), (118 + 3 * $y), 249 }) })
    New-TestPng (Join-Path $mats 'tex/rock_n.png') 8 8 2 $bumpRows
    New-TestPng (Join-Path $mats 'tex/bump.png') 8 8 2 $bumpRows
    New-TestPng (Join-Path $mats 'tex/rock.png') 8 8 2 (& $solid 120 90 60)
    New-TestPng (Join-Path $mats 'tex/height.png') 8 8 2 (& $solid 128 128 128)
    New-TestPng (Join-Path $mats 'tex/coal.png') 8 8 2 (& $solid 8 8 8)
    New-TestPng (Join-Path $mats 'tex/tile.png') 8 8 2 (& $solid 120 120 120)
    New-TestPng (Join-Path $mats 'tex/pixel.png') 8 8 2 (& $solid 120 120 120)
    New-TestPng (Join-Path $mats 'tex/rock_nor_gl_1k.png') 8 8 2 (& $solid 120 90 60)
    # A two-channel normal map: blue 0, Z rebuilt in the shader.
    New-TestPng (Join-Path $mats 'tex/rg.png') 8 8 2 @(for ($y = 0; $y -lt 8; $y++) { , [byte[]]@(for ($x = 0; $x -lt 8; $x++) { (120 + 2 * $x), (120 + 2 * $y), 0 }) })
    New-TestPng (Join-Path $mats 'tex/orm.png') 8 8 2 (& $solid 255 200 0)
    # An interlaced PNG (the decoder refuses it), and a normal map with transparent black padding round its shape.
    New-TestPng (Join-Path $mats 'tex/laced.png') 8 8 2 (& $solid 120 120 120) $null $null 1
    New-TestPng (Join-Path $mats 'tex/leaf_n.png') 8 8 6 @(for ($y = 0; $y -lt 8; $y++) { , [byte[]]@(for ($x = 0; $x -lt 8; $x++) { if ($x -lt 4) { 0, 0, 0, 0 } else { 128, 128, 255, 255 } }) })
    function Set-MaterialImport([string]$Name, [int]$Mode, [int]$Normal, [string]$Mipmaps) {
        Set-Content -LiteralPath (Join-Path $mats "tex/$Name.import") -Value @('[remap]', '', 'importer="texture"', 'type="CompressedTexture2D"', '', '[params]', '',
            "compress/mode=$Mode", "compress/normal_map=$Normal", "mipmaps/generate=$Mipmaps")
    }
    Set-MaterialImport 'rock_n.png' 2 0 'true'
    Set-MaterialImport 'bump.png' 2 1 'true'
    Set-MaterialImport 'rock.png' 2 0 'true'
    Set-MaterialImport 'tile.png' 0 0 'false'
    Set-MaterialImport 'pixel.png' 0 0 'false'
    $ext = @('[ext_resource type="Texture2D" path="res://tex/rock.png" id="1_rock"]', '[ext_resource type="Texture2D" path="res://tex/rock_n.png" id="2_n"]',
        '[ext_resource type="Texture2D" path="res://tex/height.png" id="3_h"]', '[ext_resource type="Texture2D" path="res://tex/bump.png" id="4_bump"]',
        '[ext_resource type="Texture2D" path="res://tex/coal.png" id="5_coal"]', '[ext_resource type="Texture2D" path="res://tex/tile.png" id="6_tile"]',
        '[ext_resource type="Texture2D" path="res://tex/pixel.png" id="7_pixel"]', '[ext_resource type="Texture2D" path="res://tex/rock_nor_gl_1k.png" id="8_haven"]',
        '[ext_resource type="Texture2D" path="res://tex/rg.png" id="9_rg"]', '[ext_resource type="Texture2D" path="res://tex/laced.png" id="10_laced"]',
        '[ext_resource type="Texture2D" path="res://tex/leaf_n.png" id="11_leaf"]')
    $sub = { param([string]$Id, [string[]]$Props) @('', "[sub_resource type=""StandardMaterial3D"" id=""$Id""]") + $Props }
    $lines = @('[gd_scene load_steps=20 format=3]', '') + $ext +
        (& $sub 'Rock' 'albedo_texture = ExtResource("1_rock")', 'normal_texture = ExtResource("2_n")') +
        (& $sub 'Height' 'albedo_texture = ExtResource("1_rock")', 'normal_enabled = true', 'normal_texture = ExtResource("3_h")') +
        (& $sub 'Swap' 'albedo_texture = ExtResource("4_bump")') +
        (& $sub 'Named' 'albedo_texture = ExtResource("2_n")') +
        (& $sub 'Half' 'albedo_color = Color(0.02, 0.02, 0.02, 1)', 'metallic = 0.5') +
        (& $sub 'Steel' 'albedo_color = Color(0.3, 0.3, 0.3, 1)', 'metallic = 1.0') +
        (& $sub 'Coal' 'albedo_texture = ExtResource("5_coal")') +
        (& $sub 'Tile' 'albedo_texture = ExtResource("6_tile")') +
        (& $sub 'Pixel' 'texture_filter = 0', 'albedo_texture = ExtResource("7_pixel")') +
        (& $sub 'Glow' 'albedo_color = Color(0, 0, 0, 1)', 'emission_enabled = true') +
        (& $sub 'Good' 'albedo_color = Color(0.5, 0.4, 0.3, 1)', 'metallic = 0.0') +
        (& $sub 'Haven' 'albedo_texture = ExtResource("8_haven")') +
        (& $sub 'Laced' 'albedo_texture = ExtResource("10_laced")') +
        (& $sub 'Laced2' 'albedo_texture = ExtResource("10_laced")') +
        (& $sub 'Leaf' 'albedo_texture = ExtResource("1_rock")', 'normal_enabled = true', 'normal_texture = ExtResource("11_leaf")') +
        (& $sub 'TwoChannel' 'albedo_texture = ExtResource("1_rock")', 'normal_enabled = true', 'normal_texture = ExtResource("9_rg")') +
        @('', '[node name="Props" type="Node3D"]')
    Set-Content -LiteralPath (Join-Path $mats 'props.tscn') -Value $lines
    Set-Content -LiteralPath (Join-Path $mats 'chalk.tres') -Value @('[gd_resource type="ORMMaterial3D" format=3]', '', '[ext_resource type="Texture2D" path="res://tex/orm.png" id="1_orm"]', '', '[resource]', 'albedo_color = Color(1, 1, 1, 1)', 'orm_texture = ExtResource("1_orm")')
    Set-Content -LiteralPath (Join-Path $mats 'steel_orm.tres') -Value @('[gd_resource type="ORMMaterial3D" format=3]', '', '[ext_resource type="Texture2D" path="res://tex/orm.png" id="1_orm"]', '', '[resource]', 'albedo_color = Color(0.02, 0.02, 0.02, 1)', 'metallic = 1.0', 'orm_texture = ExtResource("1_orm")')
    $lineOf = { param([string]$Text) $i = [array]::IndexOf($lines, $Text); if ($i -lt 0) { -1 } else { $i + 1 } }
    $matResult = Get-ArtFindings ([pscustomobject]@{ ProjectDir = $mats }) (Read-ArtConfig $mats).Config
    $material = @($matResult.Findings | Where-Object Rule -eq 'material' | ForEach-Object { "$($_.File):$($_.Line) $($_.Message)" })
    $albedoFound = @($matResult.Findings | Where-Object Rule -eq 'albedo' | ForEach-Object { "$($_.File):$($_.Line) $($_.Message)" })
    $matText = ($material + $albedoFound) -join ' | '
    $rockLine = & $lineOf 'normal_texture = ExtResource("2_n")'
    Assert-True (@($material | Where-Object { $_ -match "^res://props\.tscn:$rockLine StandardMaterial3D Rock sets normal_texture but not normal_enabled = true" }).Count -eq 1) "material: a texture whose feature flag is off ($matText)"
    Assert-True (@($material | Where-Object { $_ -match '^res://tex/rock_n\.png:0 is a normal map .*compressed for VRAM as colour \(compress/normal_map=0\)' }).Count -eq 1) 'material: a normal map compressed for VRAM as colour, once, on the image'
    Assert-True (@($material | Where-Object { $_ -match 'Height uses res://tex/height\.png as normal_texture, but only 0% of its pixels decode to unit normals' }).Count -eq 1) 'material: a height map in the normal slot, by its pixels'
    Assert-True (@($material | Where-Object { $_ -match 'Swap uses res://tex/bump\.png as albedo_texture, but its pixels are a tangent-space normal map' }).Count -eq 1 -and @($material | Where-Object { $_ -match '^res://tex/bump\.png:0 is imported as a normal map .* uses it as albedo_texture' }).Count -eq 1) 'material: a normal map in the albedo slot, by its pixels and its import'
    Assert-True (@($material | Where-Object { $_ -match 'Named uses res://tex/rock_n\.png as albedo_texture, but its name says it is a normal map' }).Count -eq 1) 'material: a normal map in the albedo slot, by its name'
    Assert-True (@($material | Where-Object { $_ -match "^res://props\.tscn:$(& $lineOf 'metallic = 0.5') .*Half has metallic = 0\.5" }).Count -eq 1) 'material: metallic between metal and not'
    Assert-True (@($material | Where-Object { $_ -match '^res://tex/tile\.png:0 has no mipmaps' }).Count -eq 1 -and $matText -notmatch 'pixel\.png') 'material: no mipmaps under mipmap filtering; nearest filtering needs none'
    Assert-True (@($material | Where-Object { $_ -match 'Haven uses res://tex/rock_nor_gl_1k\.png as albedo_texture, but its name says it is a normal map' }).Count -eq 1) 'material: a Poly Haven normal map name with its resolution'
    Assert-True ($matText -notmatch 'TwoChannel') 'material: a two-channel normal map (blue 0) is a normal map'
    Assert-True ($matText -notmatch 'Leaf') 'material: transparent black padding round a normal map is not counted'
    Assert-True ($matText -notmatch 'Laced' -and @($matResult.Notes | Where-Object { $_ -match '^res://tex/laced\.png cannot be read \(.*interlaced' }).Count -eq 1) "material: an interlaced albedo used twice gives one note and no finding ($($matResult.Notes -join ' | '))"
    Assert-True ($material.Count -eq 9) "nine material findings ($($material.Count))"
    Assert-True (@($albedoFound | Where-Object { $_ -match "^res://props\.tscn:$(& $lineOf 'albedo_color = Color(0.02, 0.02, 0.02, 1)') StandardMaterial3D Half is a metal \(metallic >= 0\.5\) with an albedo of sRGB luminance 5 \(albedo_color" }).Count -eq 1) 'albedo: a near-black colour (metallic 0.5 counts as metal)'
    Assert-True (@($albedoFound | Where-Object { $_ -match 'Steel is a metal \(metallic >= 0\.5\) with an albedo of sRGB luminance 7\d ' }).Count -eq 1) 'albedo: a dark metal'
    Assert-True (@($albedoFound | Where-Object { $_ -match "Coal has an albedo of sRGB luminance 8 \(res://tex/coal\.png\)" }).Count -eq 1) 'albedo: a near-black texture, by its median'
    Assert-True (@($albedoFound | Where-Object { $_ -match '^res://chalk\.tres:6 ORMMaterial3D has an albedo of sRGB luminance 255 ' }).Count -eq 1) 'albedo: pure white in an ORMMaterial3D with an ORM texture and metallic 0; with metallic 1 its texture may make it either, so not judged'
    Assert-True ($albedoFound.Count -eq 4 -and @($albedoFound | Where-Object { $_ -match 'steel_orm|(Glow|Good|Swap|Named|Haven) (has an|is a metal)' }).Count -eq 0) "four albedo findings: not a glowing material, a plausible one or a normal map in the albedo slot ($($albedoFound.Count))"
    Assert-True (Test-Path -LiteralPath (Join-Path $mats '.godot/hyperdot-material-cache.json')) 'material: decoded textures are cached'
    $again = Get-ArtFindings ([pscustomobject]@{ ProjectDir = $mats }) (Read-ArtConfig $mats).Config
    Assert-True (@($again.Findings).Count -eq @($matResult.Findings).Count) 'material: the same findings from the cache'
    Set-Content -LiteralPath (Join-Path $mats 'art.json') -Value '{ "checks": { "albedo": false }, "exceptions": { "material": ["tex/**"] } }'
    $quiet = Get-ArtFindings ([pscustomobject]@{ ProjectDir = $mats }) (Read-ArtConfig $mats).Config
    Assert-True (@($quiet.Findings | Where-Object Rule -eq 'albedo').Count -eq 0 -and @($quiet.Findings | Where-Object Rule -eq 'material').Count -eq 6) "checks.albedo false turns the albedo rule off; an exception on tex/** drops the import findings ($(@($quiet.Findings).Count))"

    # Textures and materials (#459): what the project has, for look's options and asset-pipeline to start from.
    $stock = Join-Path $temp 'stock'
    foreach ($dir in 'tex', 'docs', 'addons/pack', 'mats') { New-Item -ItemType Directory -Force (Join-Path $stock $dir) | Out-Null }
    Set-Content -LiteralPath (Join-Path $stock 'project.godot') -Value 'config_version=5'
    Set-Content -LiteralPath (Join-Path $stock 'art.json') -Value '{}'
    Set-Content -LiteralPath (Join-Path $stock 'docs/STYLE.md') -Value @('## Palette', '', '| Group | Role | Colour |', '|---|---|---|',
        '| Dungeon | ground | Paving #5C5957 Slab #6B6661 |', '| Forest | leaf | #3A7D2C |', '| Crypt | ground | #5C5957 |')
    Set-Content -LiteralPath (Join-Path $stock 'assets.json') -Value '{ "assets": [ { "path": "tex/moss*", "source": "https://example.org/moss", "author": "Ann", "licence": "CC-BY-4.0" }, { "path": "tex/**", "source": "own", "licence": "proprietary" } ] }'
    New-TestPng (Join-Path $stock 'tex/stone.png') 16 8 2 @(for ($y = 0; $y -lt 8; $y++) { , [byte[]]@(for ($x = 0; $x -lt 16; $x++) { 92, 89, 87 }) })
    New-TestPng (Join-Path $stock 'tex/moss.png') 8 8 2 (& $solid 58 125 44)
    New-TestPng (Join-Path $stock 'tex/stone_n.png') 8 8 2 $bumpRows
    # An asset pack under addons/ is listed; a code add-on (plugin.cfg) and tests are not.
    New-TestPng (Join-Path $stock 'addons/pack/grass.png') 8 8 2 (& $solid 58 125 44)
    Set-Content -LiteralPath (Join-Path $stock 'addons/pack/grass.tres') -Value @('[gd_resource type="StandardMaterial3D" format=3]', '',
        '[ext_resource type="Texture2D" path="res://addons/pack/grass.png" id="1_g"]', '', '[resource]', 'albedo_texture = ExtResource("1_g")')
    New-Item -ItemType Directory -Force (Join-Path $stock 'addons/gut'), (Join-Path $stock 'tests') | Out-Null
    Set-Content -LiteralPath (Join-Path $stock 'addons/gut/plugin.cfg') -Value '[plugin]'
    New-TestPng (Join-Path $stock 'addons/gut/icon.png') 8 8 2 (& $solid 200 50 50)
    Set-Content -LiteralPath (Join-Path $stock 'addons/gut/icon.tres') -Value @('[gd_resource type="StandardMaterial3D" format=3]', '', '[resource]', 'albedo_color = Color(1, 0, 0, 1)')
    New-TestPng (Join-Path $stock 'tests/probe.png') 8 8 2 (& $solid 200 50 50)
    Set-Content -LiteralPath (Join-Path $stock 'tex/photo.jpg') -Value 'not decoded'
    Set-Content -LiteralPath (Join-Path $stock 'mats/floor.tres') -Value @('[gd_resource type="StandardMaterial3D" format=3]', '',
        '[ext_resource type="Texture2D" path="res://tex/stone.png" id="1_s"]', '[ext_resource type="Texture2D" path="res://tex/stone_n.png" id="2_n"]', '',
        '[resource]', 'albedo_color = Color(0.5, 0.5, 0.5, 1)', 'albedo_texture = ExtResource("1_s")', 'normal_enabled = true', 'normal_texture = ExtResource("2_n")')
    Set-Content -LiteralPath (Join-Path $stock 'level.tscn') -Value @('[gd_scene load_steps=2 format=3]', '',
        '[sub_resource type="StandardMaterial3D" id="Leaf_1"]', 'albedo_color = Color(0.2275, 0.4902, 0.1725, 1)', '', '[node name="Level" type="Node3D"]')
    $stockResult = Get-ArtFindings ([pscustomobject]@{ ProjectDir = $stock }) (Read-ArtConfig $stock).Config
    $tex = @{}; foreach ($t in @($stockResult.Textures.textures)) { $tex[$t.path] = $t }
    $mat = @{}; foreach ($m in @($stockResult.Textures.materials)) { $mat[$m.path] = $m }
    Assert-True ((($tex.Keys | Sort-Object) -join ',') -eq ((@('res://addons/pack/grass.png', 'res://tex/moss.png', 'res://tex/photo.jpg', 'res://tex/stone.png', 'res://tex/stone_n.png') | Sort-Object) -join ',')) "textures: every image but tests/ and a code add-on's ($($tex.Keys -join ', '))"
    $stone = $tex['res://tex/stone.png']
    Assert-True ($stone -and $stone.width -eq 16 -and $stone.height -eq 8 -and $stone.mean -eq '#5C5957' -and $stone.luma -ge 85 -and $stone.luma -le 95) "textures: size, mean colour and median luma ($($stone | ConvertTo-Json -Depth 4 -Compress))"
    Assert-True ($stone.nearest.name -eq 'Paving' -and $stone.nearest.deltaE -eq 0 -and (@($stone.nearest.groups) -join ',') -eq 'Dungeon,Crypt') 'textures: the nearest palette colour, with every group it is in'
    Assert-True (@($stone.usedBy).Count -eq 1 -and $stone.usedBy[0].material -eq 'res://mats/floor.tres' -and $stone.usedBy[0].slot -eq 'albedo_texture') 'textures: the materials that use it, by slot'
    Assert-True ($stone.licence.licence -eq 'proprietary' -and $tex['res://tex/moss.png'].licence.licence -eq 'CC-BY-4.0' -and $tex['res://tex/moss.png'].licence.author -eq 'Ann') 'textures: the first assets.json entry that matches'
    Assert-True ($tex['res://tex/moss.png'].nearest.name -eq 'leaf' -and (@($tex['res://tex/moss.png'].nearest.groups) -join ',') -eq 'Forest') 'textures: a single colour is named by its role'
    Assert-True ($tex['res://tex/stone_n.png'].normalMap -and $null -eq $tex['res://tex/stone_n.png'].nearest) 'textures: a normal map has no nearest colour'
    Assert-True ($null -eq $tex['res://tex/photo.jpg'].width -and $null -eq $tex['res://tex/photo.jpg'].luma -and $tex['res://tex/photo.jpg'].licence.licence -eq 'proprietary') 'textures: a format that is not decoded is listed without measurements'
    $floor = $mat['res://mats/floor.tres']
    Assert-True ($floor -and $floor.albedoTexture -eq 'res://tex/stone.png' -and $floor.albedoColor -eq '#808080' -and $floor.luma -lt $stone.luma -and $floor.mean -ne $stone.mean) "materials: the albedo texture times albedo_color ($($floor | ConvertTo-Json -Depth 4 -Compress))"
    $leaf = $mat['res://level.tscn::Leaf_1']
    Assert-True ($leaf -and $null -eq $leaf.albedoTexture -and $leaf.mean -eq '#3A7D2C' -and $leaf.nearest.hex -eq '#3A7D2C' -and $null -eq $leaf.licence) "materials: a colour-only material in a scene, by its sub-resource path ($($leaf | ConvertTo-Json -Depth 4 -Compress))"
    Assert-True ($mat.ContainsKey('res://addons/pack/grass.tres') -and -not $mat.ContainsKey('res://addons/gut/icon.tres') -and $tex['res://addons/pack/grass.png'].usedBy[0].material -eq 'res://addons/pack/grass.tres') "materials: a pack's under addons/ are listed, a code add-on's are not ($($mat.Keys -join ', '))"
    Set-Content -LiteralPath (Join-Path $stock 'art.json') -Value '{ "checks": { "textures": false } }'
    Assert-True ($null -eq (Get-ArtFindings ([pscustomobject]@{ ProjectDir = $stock }) (Read-ArtConfig $stock).Config).Textures) 'checks.textures false leaves the inventory out'
    # Past the time budget, images not cached yet are listed unmeasured, with a note; the cache keeps what was measured.
    Set-Content -LiteralPath (Join-Path $stock 'art.json') -Value '{ "checks": { "materials": false, "albedo": false } }'
    Assert-True (@($stockResult.Textures.textures | Where-Object { $_.pending }).Count -eq 0) 'textures: within the budget no image is left for later'
    New-TestPng (Join-Path $stock 'tex/slab.png') 8 8 2 (& $solid 107 102 97)
    $script:ArtTextureBudgetSeconds = 0
    try { $late = Get-ArtFindings ([pscustomobject]@{ ProjectDir = $stock }) (Read-ArtConfig $stock).Config } finally { $script:ArtTextureBudgetSeconds = 10 }
    $lateTex = @{}; foreach ($t in @($late.Textures.textures)) { $lateTex[$t.path] = $t }
    Assert-True ($lateTex['res://tex/slab.png'].pending -and -not $lateTex['res://tex/slab.png'].measured -and $null -eq $lateTex['res://tex/slab.png'].luma -and $lateTex['res://tex/stone.png'].measured -and $lateTex['res://tex/stone.png'].luma -eq $stone.luma) "textures: past the budget a new image waits and a cached one is still read ($($lateTex['res://tex/slab.png'] | ConvertTo-Json -Depth 4 -Compress))"
    Assert-True (@($late.Notes | Where-Object { $_ -match '^art-textures\.json: 1 of 6 image\(s\) and 0 of 3 material\(s\) not measured yet' }).Count -eq 1) "textures: a note says how many wait ($($late.Notes -join ' | '))"
    $next = Get-ArtFindings ([pscustomobject]@{ ProjectDir = $stock }) (Read-ArtConfig $stock).Config
    Assert-True (@($next.Textures.textures | Where-Object { $_.path -eq 'res://tex/slab.png' -and $_.measured -and $_.nearest.name -eq 'Slab' }).Count -eq 1) 'textures: the next run measures it'
    # Files that hold no usable answer, or that break a reader, cost their own entry and never the run.
    $odd = Join-Path $temp 'odd'
    foreach ($dir in 'tex', 'docs/reference', 'addons/pack') { New-Item -ItemType Directory -Force (Join-Path $odd $dir) | Out-Null }
    Set-Content -LiteralPath (Join-Path $odd 'project.godot') -Value 'config_version=5'
    Set-Content -LiteralPath (Join-Path $odd 'docs/STYLE.md') -Value @('## Palette', '', '| Role | Colour |', '|---|---|', '| ground | #5C5957 |')
    New-TestPng (Join-Path $odd 'tex/button_normal.png') 8 8 2 (& $solid 120 120 120)
    New-TestPng (Join-Path $odd 'tex/glass.png') 8 4 6 @(for ($y = 0; $y -lt 4; $y++) { , [byte[]]@(for ($x = 0; $x -lt 8; $x++) { 90, 90, 90, 40 }) })
    New-TestPng (Join-Path $odd 'tex/laced.png') 8 8 2 (& $solid 120 120 120) $null $null 1
    New-TestPng (Join-Path $odd 'docs/reference/photo.png') 8 8 2 (& $solid 120 120 120)
    $resource = { param([string]$Name, [string[]]$Lines) Set-Content -LiteralPath (Join-Path $odd $Name) -Value (@('[gd_resource type="StandardMaterial3D" format=3]', '') + $Lines) }
    & $resource 'slab.material' @('[resource]', 'albedo_color = Color(0.36078432, 0.34901962, 0.34117648, 1)')
    & $resource 'noise.tres' @('[sub_resource type="NoiseTexture2D" id="N"]', '', '[resource]', 'albedo_color = Color(0.36, 0.35, 0.34, 1)', 'albedo_texture = SubResource("N")')
    & $resource 'addons/pack/typo.tres' @('[resource]', 'albedo_color = Color(1e, 0.5, 0.5, 1)')
    [System.IO.File]::WriteAllBytes((Join-Path $odd 'packed.material'), [byte[]](0x52, 0x53, 0x52, 0x43, 0, 0, 0, 0))
    Set-Content -LiteralPath (Join-Path $odd 'rock.glb') -Value 'glTF'
    Set-Content -LiteralPath (Join-Path $odd 'addons/pack/wall.tscn') -Value @('[gd_scene format=3]', '', '[sub_resource type="StandardMaterial3D" id="W"]', '', '[node name="Wall" type="Node3D"]')
    Set-Content -LiteralPath (Join-Path $odd 'addons/pack/empty.tscn') -Value @('[gd_scene format=3]', '', '[node name="Empty" type="Node3D"]')
    New-TestPng (Join-Path $odd 'tex/wall_normal.png') 8 8 2 (& $solid 128 128 0)
    if (-not $IsWindows) { $null = New-Item -ItemType SymbolicLink -Path (Join-Path $odd 'addons/pack/gone.tres') -Target (Join-Path $odd 'nowhere.tres') -Force }
    $oddResult = Get-ArtFindings ([pscustomobject]@{ ProjectDir = $odd }) (Read-ArtConfig $odd).Config
    Assert-True ($null -ne $oddResult.Textures) "textures: a file that cannot be read does not lose the inventory ($($oddResult.Notes -join ' | '))"
    $tex = @{}; foreach ($t in @($oddResult.Textures.textures)) { $tex[$t.path] = $t }
    $mat = @{}; foreach ($m in @($oddResult.Textures.materials)) { $mat[$m.path] = $m }
    if (-not $IsWindows) { Assert-True (@($oddResult.Notes | Where-Object { $_ -match '^res://addons/pack/gone\.tres cannot be read' }).Count -eq 1) 'textures: a dangling link in a pack is a note' }
    Assert-True (-not $tex.ContainsKey('res://docs/reference/photo.png')) 'textures: a reference picture under docs/ is not the game''s'
    Assert-True (-not $tex['res://tex/button_normal.png'].normalMap -and $tex['res://tex/button_normal.png'].nearest.hex -eq '#5C5957') 'textures: a button''s normal state is not a normal map'
    Assert-True $tex['res://tex/wall_normal.png'].normalMap 'textures: an unused two-channel normal map is one'
    Assert-True ($tex['res://tex/glass.png'].width -eq 8 -and $tex['res://tex/glass.png'].height -eq 4 -and -not $tex['res://tex/glass.png'].measured -and -not $tex['res://tex/glass.png'].pending) 'textures: an image with no opaque pixel has its size, and nothing measured'
    Assert-True (-not $tex['res://tex/laced.png'].measured -and -not $tex['res://tex/laced.png'].pending) 'textures: an image that cannot be decoded is neither measured nor pending'
    Assert-True ($mat['res://slab.material'].mean -eq '#5C5957') 'materials: a .material file written as text'
    Assert-True ($mat['res://noise.tres'].albedoColor -eq '#5C5957' -and $null -eq $mat['res://noise.tres'].luma -and $null -eq $mat['res://noise.tres'].nearest -and -not $mat['res://noise.tres'].measured) 'materials: with a texture that is not a file, the tint alone is not what the surface shows'
    Assert-True (@($oddResult.Notes | Where-Object { $_ -match '^res://addons/pack/typo\.tres cannot be read' }).Count -eq 1) "textures: a pack resource that cannot be parsed is a note ($($oddResult.Notes -join ' | '))"
    Assert-True ((@($oddResult.Textures.unread) -join ',') -eq 'res://packed.material,res://addons/pack/wall.tscn,res://rock.glb') "textures: binary resources, models and a pack's scenes with materials are named as unread ($(@($oddResult.Textures.unread) -join ', '))"
    # Changing a material's colour leaves no entry behind for the old one.
    & $resource 'tinted.tres' @('[ext_resource type="Texture2D" path="res://tex/button_normal.png" id="1"]', '', '[resource]', 'albedo_color = Color(0.5, 0.5, 0.5, 1)', 'albedo_texture = ExtResource("1")')
    foreach ($tint in '0.5', '0.6', '0.7') {
        Set-Content -LiteralPath (Join-Path $odd 'tinted.tres') -Value ((Get-Content -LiteralPath (Join-Path $odd 'tinted.tres') -Raw) -replace 'Color\([\d.]+,', { "Color($tint," })
        $null = Get-ArtFindings ([pscustomobject]@{ ProjectDir = $odd }) (Read-ArtConfig $odd).Config
    }
    $entries = @((Get-Content -LiteralPath (Join-Path $odd '.godot/hyperdot-material-cache.json') -Raw | ConvertFrom-Json -AsHashtable)['files'].Keys | Where-Object { $_ -like 'tex/button_normal.png|*' })
    Assert-True ($entries.Count -eq 2) "textures: the cache keeps an image's own entry and its current tint ($($entries -join ', '))"
    # A failure in the inventory itself is a note.
    $realInventory = ${function:Get-ArtTextureInventory}
    try {
        function Get-ArtTextureInventory { throw 'broken on purpose' }
        $broken = Get-ArtFindings ([pscustomobject]@{ ProjectDir = $odd }) (Read-ArtConfig $odd).Config
    } finally { Set-Item -LiteralPath function:Get-ArtTextureInventory -Value $realInventory }
    Assert-True ($null -eq $broken.Textures -and @($broken.Notes | Where-Object { $_ -match '^art-textures\.json was not written: broken on purpose' }).Count -eq 1) 'textures: a failure in the inventory is a note, and the checks still report'

    # Lighting (#407): the sun's elevation and azimuth from its transform, a GI node's enum, the sky's material through the
    # Environment, and the project's light units, against Grading rows; the elevation differing between levels.
    $lit = Join-Path $temp 'lighting'
    foreach ($dir in 'levels', 'docs') { New-Item -ItemType Directory -Force (Join-Path $lit $dir) | Out-Null }
    Set-Content -LiteralPath (Join-Path $lit 'project.godot') -Value @('config_version=5', '', '[rendering]', '', 'lights_and_shadows/use_physical_light_units=true')
    Set-Content -LiteralPath (Join-Path $lit 'art.json') -Value '{ "groups": { "levels/**": "World a" } }'
    Set-Content -LiteralPath (Join-Path $lit 'docs/STYLE.md') -Value @('## Grading', '', '| Group | Setting | Allowed | Why |', '|---|---|---|---|',
        '| World a | DirectionalLight3D.elevation | 25 to 40 | |', '| World a | DirectionalLight3D.azimuth | 100 to 170 | |', '| World a | LightmapGI.quality | one of high, ultra | |',
        '| World a | PhysicalSkyMaterial.turbidity | 5 to 15 | |', '| default | Project.use_physical_light_units | on | |')
    # The sun of the experiment in the skill (rotation -40, 30, 0): it comes from 40 degrees up, bearing 150.
    Set-Content -LiteralPath (Join-Path $lit 'levels/dawn.tscn') -Value @('[gd_scene load_steps=4 format=3]', '',
        '[sub_resource type="PhysicalSkyMaterial" id="SkyMat"]', 'turbidity = 20.0', '',
        '[sub_resource type="Sky" id="Sky_1"]', 'sky_material = SubResource("SkyMat")', '',
        '[sub_resource type="Environment" id="Env"]', 'background_mode = 2', 'sky = SubResource("Sky_1")', '',
        '[node name="Level" type="Node3D"]', '',
        '[node name="WorldEnvironment" type="WorldEnvironment" parent="."]', 'environment = SubResource("Env")', '',
        '[node name="Sun" type="DirectionalLight3D" parent="."]', 'transform = Transform3D(0.8660254, -0.3213938, 0.38302222, 0, 0.76604444, 0.6427876, -0.5, -0.55667037, 0.66341394, 0, 0, 0)', '',
        '[node name="Bake" type="LightmapGI" parent="."]', 'quality = 2')
    Set-Content -LiteralPath (Join-Path $lit 'levels/noon.tscn') -Value @('[gd_scene load_steps=2 format=3]', '',
        '[sub_resource type="Environment" id="Env"]', 'tonemap_mode = 2', '',
        '[node name="Level" type="Node3D"]', '',
        '[node name="WorldEnvironment" type="WorldEnvironment" parent="."]', 'environment = SubResource("Env")', '',
        '[node name="Rig" type="Node3D" parent="."]', 'transform = Transform3D(1, 0, 0, 0, 0.17364818, 0.98480775, 0, -0.98480775, 0.17364818, 0, 10, 0)', '',
        '[node name="Sun" type="DirectionalLight3D" parent="Rig"]', '',
        '[node name="Bake" type="LightmapGI" parent="."]')
    $litText = @((Get-ArtFindings ([pscustomobject]@{ ProjectDir = $lit }) (Read-ArtConfig $lit).Config).Findings | Where-Object Rule -eq 'environment' | ForEach-Object { "$($_.File):$($_.Line) $($_.Message)" })
    $litAll = $litText -join ' | '
    # Noon's sun is unturned under a rig turned -80 degrees about X: its angles are the rig's, at the rig's transform.
    Assert-True (@($litText | Where-Object { $_ -match '^res://levels/noon\.tscn:12 DirectionalLight3D\.elevation is 80 ' }).Count -eq 1 -and @($litText | Where-Object { $_ -match '^res://levels/noon\.tscn:12 DirectionalLight3D\.azimuth is 180 ' }).Count -eq 1 -and $litAll -notmatch 'dawn\.tscn:\d+ DirectionalLight3D\.(elevation|azimuth)') "lighting: the sun's elevation and azimuth through its parents' transforms, 40/150 and 80/180 ($litAll)"
    Assert-True (@($litText | Where-Object { $_ -match 'DirectionalLight3D\.elevation differs between levels of World a: res://levels/dawn\.tscn 40; res://levels/noon\.tscn 80' }).Count -eq 1) 'lighting: the key light''s elevation differs between levels'
    Assert-True (@($litText | Where-Object { $_ -match '^res://levels/noon\.tscn:\d+ LightmapGI\.quality is medium ' }).Count -eq 1 -and $litAll -notmatch 'dawn\.tscn:\d+ LightmapGI') 'lighting: a LightmapGI enum by name, with Godot''s default where unwritten'
    Assert-True (@($litText | Where-Object { $_ -match '^res://levels/dawn\.tscn:4 PhysicalSkyMaterial\.turbidity is 20 ' }).Count -eq 1) 'lighting: the sky material through Environment.sky'
    Assert-True ($litAll -notmatch 'use_physical_light_units') 'lighting: the project''s physical light units are read from project.godot'
    Set-Content -LiteralPath (Join-Path $lit 'project.godot') -Value 'config_version=5'
    $units = @((Get-ArtFindings ([pscustomobject]@{ ProjectDir = $lit }) (Read-ArtConfig $lit).Config).Findings | Where-Object { $_.Message -match 'Project\.use_physical_light_units is False' })
    Assert-True ($units.Count -eq 1 -and $units[0].File -match '(^|/)project\.godot$' -and $units[0].Line -eq 1) "lighting: physical light units off against a row that wants them, once, at project.godot ($(@($units | ForEach-Object { "$($_.File):$($_.Line)" }) -join ', '))"

    # Where Godot's global transform stops (#407): at a parent that is not a Node3D, and at a top_level node. Both suns sit
    # under a rig turned -80 degrees about X, so both come out at elevation 0, as shot records them. The temperature
    # counts only with physical light units on (6500 K by default); off, the one written does nothing and is left out.
    $rig = Join-Path $temp 'rig'
    foreach ($dir in 'levels', 'docs') { New-Item -ItemType Directory -Force (Join-Path $rig $dir) | Out-Null }
    Set-Content -LiteralPath (Join-Path $rig 'project.godot') -Value 'config_version=5'
    Set-Content -LiteralPath (Join-Path $rig 'art.json') -Value '{ "groups": { "levels/**": "World a" } }'
    Set-Content -LiteralPath (Join-Path $rig 'docs/STYLE.md') -Value @('## Grading', '', '| Group | Setting | Allowed | Why |', '|---|---|---|---|',
        '| World a | DirectionalLight3D.elevation | 70 to 90 | |', '| World a | DirectionalLight3D.light_temperature | 2000 to 3000 | |')
    $turned = 'transform = Transform3D(1, 0, 0, 0, 0.17364818, 0.98480775, 0, -0.98480775, 0.17364818, 0, 10, 0)'
    Set-Content -LiteralPath (Join-Path $rig 'levels/folder.tscn') -Value @('[gd_scene format=3]', '', '[node name="Level" type="Node3D"]', '',
        '[node name="Rig" type="Node3D" parent="."]', $turned, '', '[node name="Folder" type="Node" parent="Rig"]', '',
        '[node name="Sun" type="DirectionalLight3D" parent="Rig/Folder"]', 'light_temperature = 2500.0')
    Set-Content -LiteralPath (Join-Path $rig 'levels/top.tscn') -Value @('[gd_scene format=3]', '', '[node name="Level" type="Node3D"]', '',
        '[node name="Rig" type="Node3D" parent="."]', $turned, '', '[node name="Sun" type="DirectionalLight3D" parent="Rig"]', 'top_level = true')
    $rigText = @((Get-ArtFindings ([pscustomobject]@{ ProjectDir = $rig }) (Read-ArtConfig $rig).Config).Findings | Where-Object Rule -eq 'environment' | ForEach-Object { "$($_.File):$($_.Line) $($_.Message)" })
    Assert-True (@($rigText | Where-Object { $_ -match 'levels/folder\.tscn:\d+ DirectionalLight3D\.elevation is 0 ' }).Count -eq 1 -and @($rigText | Where-Object { $_ -match 'levels/top\.tscn:\d+ DirectionalLight3D\.elevation is 0 ' }).Count -eq 1) "lighting: a plain Node parent and top_level stop the rig's turn ($($rigText -join ' | '))"
    Assert-True (-not ($rigText -match 'light_temperature')) 'lighting: with physical light units off the temperature is not judged'
    Set-Content -LiteralPath (Join-Path $rig 'project.godot') -Value @('config_version=5', '', '[rendering]', '', 'lights_and_shadows/use_physical_light_units=true')
    $rigUnits = @((Get-ArtFindings ([pscustomobject]@{ ProjectDir = $rig }) (Read-ArtConfig $rig).Config).Findings | Where-Object { $_.Message -match 'light_temperature' })
    Assert-True ($rigUnits.Count -eq 1 -and $rigUnits[0].Message -match 'light_temperature is 6500 ' -and "$($rigUnits[0].File)" -match 'top\.tscn$') "lighting: with the units on, the written 2500 K passes and the default 6500 K does not ($(@($rigUnits | ForEach-Object Message) -join ' | '))"
    # Shadows, AO and reflections (#408): a class's own defaults over its family's (a spot light's bias is 0.03, an omni
    # light's normal bias 1), a ReflectionProbe's enum, an SSAO default, and the project's shadow settings, written and not.
    $shade = Join-Path $temp 'shadows'
    foreach ($dir in 'levels', 'docs') { New-Item -ItemType Directory -Force (Join-Path $shade $dir) | Out-Null }
    Set-Content -LiteralPath (Join-Path $shade 'project.godot') -Value @('config_version=5', '', '[rendering]', '', 'lights_and_shadows/directional_shadow/soft_shadow_filter_quality=4')
    Set-Content -LiteralPath (Join-Path $shade 'art.json') -Value '{ "groups": { "levels/**": "World a" } }'
    Set-Content -LiteralPath (Join-Path $shade 'docs/STYLE.md') -Value @('## Grading', '', '| Group | Setting | Allowed | Why |', '|---|---|---|---|',
        '| World a | SpotLight3D.shadow_bias | 0.05 to 0.5 | |', '| World a | Light3D.shadow_normal_bias | 1.5 to 3 | |', '| World a | ReflectionProbe.update_mode | one of once (fast) | |',
        '| World a | Environment.ssao_intensity | 0.5 to 1.5 | |', '| default | Project.directional_soft_shadow_quality | one of soft medium (average), soft high (slow) | |',
        '| default | Project.positional_soft_shadow_quality | one of soft medium (average), soft high (slow) | |', '| default | Project.contact_shadow | off | |')
    Set-Content -LiteralPath (Join-Path $shade 'levels/room.tscn') -Value @('[gd_scene load_steps=2 format=3]', '',
        '[sub_resource type="Environment" id="Env"]', 'ssao_enabled = true', '',
        '[node name="Level" type="Node3D"]', '',
        '[node name="WorldEnvironment" type="WorldEnvironment" parent="."]', 'environment = SubResource("Env")', '',
        '[node name="Sun" type="DirectionalLight3D" parent="."]', 'shadow_enabled = true', '',
        '[node name="Lamp" type="SpotLight3D" parent="."]', 'shadow_enabled = true', '',
        '[node name="Bulb" type="OmniLight3D" parent="."]', 'shadow_normal_bias = 2.0', '',
        '[node name="Probe" type="ReflectionProbe" parent="."]', 'update_mode = 1')
    $shadeText = @((Get-ArtFindings ([pscustomobject]@{ ProjectDir = $shade }) (Read-ArtConfig $shade).Config).Findings | Where-Object Rule -eq 'environment' | ForEach-Object { "$($_.File):$($_.Line) $($_.Message)" })
    $shadeAll = $shadeText -join ' | '
    Assert-True (@($shadeText | Where-Object { $_ -match 'room\.tscn:\d+ SpotLight3D\.shadow_bias is 0\.03 ' }).Count -eq 1) "shadows: a spot light's unwritten bias is SpotLight3D's own default, 0.03, not Light3D's 0.1 ($shadeAll)"
    Assert-True (@($shadeText | Where-Object { $_ -match 'Light3D\.shadow_normal_bias is ' }).Count -eq 1 -and $shadeAll -match 'Light3D\.shadow_normal_bias is 1 \(\S+ Lamp \(SpotLight3D\)') "shadows: the sun's default normal bias (2) and the omni light's written 2 pass, the spot light's default 1 does not"
    Assert-True (@($shadeText | Where-Object { $_ -match 'room\.tscn:\d+ ReflectionProbe\.update_mode is always \(slow\) ' }).Count -eq 1) 'shadows: a ReflectionProbe updated every frame, by the name shot records'
    Assert-True (@($shadeText | Where-Object { $_ -match 'Environment\.ssao_intensity is 2 ' }).Count -eq 1) 'shadows: SSAO''s default intensity where the Environment leaves it out'
    $quality = @($shadeText | Where-Object { $_ -match 'soft_shadow_quality' })
    Assert-True ($quality.Count -eq 1 -and $quality[0] -match 'project\.godot:1 Project\.positional_soft_shadow_quality is soft low \(fast\) ' -and $shadeAll -notmatch 'contact_shadow') "shadows: the project's written shadow quality passes, the default one fails once at project.godot, contact shadows default off ($($quality -join ' | '))"

    # Atmosphere (#411): fog values written and left to Godot's defaults, two FogVolume nodes (how many, and one
    # FogMaterial's density and an ellipsoid's shape against the default box), the sun's volumetric fog energy and a
    # ProceduralSkyMaterial's default curve.
    $atm = Join-Path $temp 'atmosphere'
    foreach ($dir in 'levels', 'docs') { New-Item -ItemType Directory -Force (Join-Path $atm $dir) | Out-Null }
    Set-Content -LiteralPath (Join-Path $atm 'project.godot') -Value 'config_version=5'
    Set-Content -LiteralPath (Join-Path $atm 'art.json') -Value '{ "groups": { "levels/**": "World a" } }'
    Set-Content -LiteralPath (Join-Path $atm 'docs/STYLE.md') -Value @('## Grading', '', '| Group | Setting | Allowed | Why |', '|---|---|---|---|',
        '| World a | Environment.fog_density | 0.01 to 0.03 | |', '| World a | Environment.fog_height_density | 0.1 to 1 | |', '| World a | FogVolume.count | 0 to 1 | |',
        '| World a | FogVolume.density | 0.5 to 2 | |', '| World a | FogVolume.shape | one of box (local) | |', '| World a | Light3D.light_volumetric_fog_energy | 0.5 to 2 | |',
        '| World a | ProceduralSkyMaterial.sky_curve | 0.1 to 0.2 | |')
    Set-Content -LiteralPath (Join-Path $atm 'levels/valley.tscn') -Value @('[gd_scene load_steps=5 format=3]', '',
        '[sub_resource type="ProceduralSkyMaterial" id="SkyMat"]', '',
        '[sub_resource type="Sky" id="Sky_1"]', 'sky_material = SubResource("SkyMat")', '',
        '[sub_resource type="Environment" id="Env"]', 'background_mode = 2', 'sky = SubResource("Sky_1")', 'fog_enabled = true', 'fog_density = 0.05', '',
        '[sub_resource type="FogMaterial" id="Thick"]', 'density = 3.0', '',
        '[node name="Level" type="Node3D"]', '',
        '[node name="WorldEnvironment" type="WorldEnvironment" parent="."]', 'environment = SubResource("Env")', '',
        '[node name="Sun" type="DirectionalLight3D" parent="."]', '',
        '[node name="Mist" type="FogVolume" parent="."]', 'material = SubResource("Thick")', '',
        '[node name="Cloud" type="FogVolume" parent="."]', 'shape = 0')
    $atmText = @((Get-ArtFindings ([pscustomobject]@{ ProjectDir = $atm }) (Read-ArtConfig $atm).Config).Findings | Where-Object Rule -eq 'environment' | ForEach-Object { "$($_.File):$($_.Line) $($_.Message)" })
    $atmAll = $atmText -join ' | '
    Assert-True (@($atmText | Where-Object { $_ -match 'valley\.tscn:12 Environment\.fog_density is 0\.05 ' }).Count -eq 1 -and @($atmText | Where-Object { $_ -match 'Environment\.fog_height_density is 0 ' }).Count -eq 1) "atmosphere: a written fog density at its line, and the default height density (0) ($atmAll)"
    Assert-True (@($atmText | Where-Object { $_ -match 'FogVolume\.count is 2 ' }).Count -eq 1) 'atmosphere: two FogVolume nodes against a row of at most one'
    Assert-True (@($atmText | Where-Object { $_ -match 'valley\.tscn:\d+ FogVolume\.density is 3 \(\S+ Mist \(FogVolume\)' }).Count -eq 1 -and $atmAll -notmatch 'FogVolume\.density is 1 ') "atmosphere: the Mist's FogMaterial density 3 fails, the Cloud's default density 1 passes"
    Assert-True (@($atmText | Where-Object { $_ -match 'FogVolume\.shape is ellipsoid \(local\) \(\S+ Cloud' }).Count -eq 1) 'atmosphere: a FogVolume shape by the name shot records, the default box passing'
    Assert-True ($atmAll -notmatch 'light_volumetric_fog_energy|sky_curve') 'atmosphere: the sun''s default volumetric fog energy (1) and the procedural sky''s default curve (0.15) pass'

    # Post-processing (#414): the colour-correction LUT by its res:// path, the physical camera's default aperture, AgX's
    # default white, and the project's anti-aliasing and 3D scaling (an enum written as a number, a default left out).
    $post = Join-Path $temp 'post'
    foreach ($dir in 'levels', 'docs', 'grade') { New-Item -ItemType Directory -Force (Join-Path $post $dir) | Out-Null }
    Set-Content -LiteralPath (Join-Path $post 'project.godot') -Value @('config_version=5', '', '[rendering]', '', 'scaling_3d/mode=2', 'scaling_3d/scale=0.77')
    Set-Content -LiteralPath (Join-Path $post 'art.json') -Value '{ "groups": { "levels/**": "World a" } }'
    Set-Content -LiteralPath (Join-Path $post 'docs/STYLE.md') -Value @('## Grading', '', '| Group | Setting | Allowed | Why |', '|---|---|---|---|',
        '| World a | Environment.adjustment_color_correction | one of res://grade/warm.png | |', '| World a | CameraAttributesPhysical.exposure_aperture | 2 to 8 | |',
        '| World a | Environment.tonemap_agx_white | 4 to 8 | |', '| default | Project.scaling_3d_mode | one of fsr 1.0 (fast) | |',
        '| default | Project.scaling_3d_scale | 0.75 to 0.8 | |', '| default | Project.msaa_3d | one of 2× (average), 4× (slow) | |')
    Set-Content -LiteralPath (Join-Path $post 'levels/dusk.tscn') -Value @('[gd_scene load_steps=4 format=3]', '',
        '[ext_resource type="Texture3D" path="res://grade/cold.png" id="1_lut"]', '',
        '[sub_resource type="Environment" id="Env"]', 'tonemap_mode = 4', 'adjustment_enabled = true', 'adjustment_color_correction = ExtResource("1_lut")', '',
        '[sub_resource type="CameraAttributesPhysical" id="Lens"]', 'exposure_shutter_speed = 50.0', '',
        '[node name="Level" type="Node3D"]', '',
        '[node name="WorldEnvironment" type="WorldEnvironment" parent="."]', 'environment = SubResource("Env")', 'camera_attributes = SubResource("Lens")')
    $postText = @((Get-ArtFindings ([pscustomobject]@{ ProjectDir = $post }) (Read-ArtConfig $post).Config).Findings | Where-Object Rule -eq 'environment' | ForEach-Object { "$($_.File):$($_.Line) $($_.Message)" })
    $postAll = $postText -join ' | '
    Assert-True (@($postText | Where-Object { $_ -match 'dusk\.tscn:\d+ Environment\.adjustment_color_correction is res://grade/cold\.png ' }).Count -eq 1) "post-processing: the LUT is read as its res:// path ($postAll)"
    Assert-True (@($postText | Where-Object { $_ -match 'CameraAttributesPhysical\.exposure_aperture is 16 ' }).Count -eq 1 -and @($postText | Where-Object { $_ -match 'Environment\.tonemap_agx_white is 16\.29 ' }).Count -eq 1) "post-processing: the physical camera's default aperture (16) and AgX's default white (16.29) where the scene leaves them out ($postAll)"
    Assert-True (@($postText | Where-Object { $_ -match 'project\.godot:\d+ Project\.scaling_3d_mode is fsr 2\.2 \(slow\) ' }).Count -eq 1 -and $postAll -notmatch 'scaling_3d_scale') "post-processing: the 3D scaling mode by the name shot records, the written scale passes ($postAll)"
    Assert-True (@($postText | Where-Object { $_ -match 'Project\.msaa_3d is disabled \(fastest\) ' }).Count -eq 1) "post-processing: MSAA's default, off, where project.godot leaves it out ($postAll)"

    # Checks turned off, and a missing STYLE.md: notes, not findings.
    $off = Read-ArtConfig $project
    $off.Config.checks['colours'] = $false; $off.Config.checks['fonts'] = $false; $off.Config.checks['lineup'] = $false
    Assert-True (@((Get-ArtFindings $info $off.Config).Findings).Count -eq 0) 'checks turned off in art.json find nothing'
    $bare = Join-Path $temp 'bare'
    New-Item -ItemType Directory -Force $bare | Out-Null
    Set-Content -LiteralPath (Join-Path $bare 'project.godot') -Value 'config_version=5'
    Set-Content -LiteralPath (Join-Path $bare 'art.json') -Value '{}'
    $noStyle = Get-ArtFindings ([pscustomobject]@{ ProjectDir = $bare }) (Read-ArtConfig $bare).Config
    Assert-True (@($noStyle.Findings).Count -eq 0 -and ($noStyle.Notes -join ' ') -match 'No palette check' -and ($noStyle.Notes -join ' ') -match 'No font check') "a project without STYLE.md gets notes, not findings ($($noStyle.Notes -join ' | '))"

    # A rule that did not run is a skipped case with why, never a passed one (#480); so is one turned off or with nothing to judge by.
    $bareResults = Join-Path $temp 'bare-results'
    New-Item -ItemType Directory -Force $bareResults | Out-Null
    function Get-ArtCases([string]$Project) {
        $null = Invoke-ArtRunner ([pscustomobject]@{ ProjectDir = $Project }) $bareResults
        $cases = [ordered]@{}
        foreach ($case in ([xml](Get-Content -LiteralPath (Join-Path $bareResults 'art.junit.xml') -Raw)).SelectNodes('//testcase')) {
            $skipped = $case.SelectSingleNode('skipped'); $failure = $case.SelectSingleNode('failure')
            $cases[$case.name] = $(if ($failure) { "failed: $($failure.InnerText)" } elseif ($skipped) { "skipped: $($skipped.GetAttribute('message'))" } else { 'passed' })
        }
        return $cases
    }
    $cases = Get-ArtCases $bare
    Assert-True (@('palette', 'font', 'shape', 'icons', 'environment' | Where-Object { $cases[$_] -notmatch '^skipped: .*docs/STYLE\.md' }).Count -eq 0) "without docs/STYLE.md the palette, font, shape, icon and grading cases are skipped with why ($(@($cases.Keys | ForEach-Object { "${_}: $($cases[$_])" }) -join ' | '))"
    Assert-True ($cases['override'] -eq 'passed' -and @('import', 'filter', 'source', 'wholeScale', 'budget', 'density', 'scale', 'material', 'albedo', 'lineup' | Where-Object { $cases[$_] -notmatch '^skipped: ' }).Count -eq 0) 'override ran, and the rules no class or file asks for are skipped'
    # The issue's 3D game: a model with its own materials, and a material with a JPG texture.
    Set-Content -LiteralPath (Join-Path $bare 'crate.glb') -Value 'glTF' -NoNewline
    Set-Content -LiteralPath (Join-Path $bare 'black.jpg') -Value 'jpg' -NoNewline
    Set-Content -LiteralPath (Join-Path $bare 'rock.tres') -Value "[gd_resource type=`"StandardMaterial3D`" load_steps=2 format=3]`n`n[ext_resource type=`"Texture2D`" path=`"res://black.jpg`" id=`"1`"]`n`n[resource]`nalbedo_texture = ExtResource(`"1`")`n"
    $cases = Get-ArtCases $bare
    $saidNotes = @(Get-Content -LiteralPath (Join-Path $bareResults 'art-notes.json') -Raw | ConvertFrom-Json)
    Assert-True ($cases['material'] -eq 'passed' -and $cases['albedo'] -match '^skipped: no material has an albedo' -and @($saidNotes -match '^Materials not read in 1 file\(s\).*res://crate\.glb$').Count -eq 1 -and @($saidNotes -match '^Pixels not read in 1 texture\(s\) that are not PNG.*res://black\.jpg$').Count -eq 1) "a model and a JPG texture the checks cannot read are named in the notes ($($saidNotes -join ' | '))"
    Set-Content -LiteralPath (Join-Path $bare 'art.json') -Value '{ "checks": { "materials": false, "albedo": false } }'
    $cases = Get-ArtCases $bare
    Assert-True ($cases['material'] -eq 'skipped: turned off in art.json ("checks": { "materials": false })' -and @(Get-Content -LiteralPath (Join-Path $bareResults 'art-notes.json') -Raw | ConvertFrom-Json | Where-Object { $_ -match 'not read' }).Count -eq 0) "a check turned off is skipped, and says nothing about files ($($cases['material']))"
    # More models than a note names: all of them in art-unread.json. Classes that ask, with no file in them, judge nothing.
    foreach ($n in 1..24) { Set-Content -LiteralPath (Join-Path $bare "m$n.glb") -Value 'glTF' -NoNewline }
    New-Item -ItemType Directory -Force (Join-Path $bare 'docs') | Out-Null
    Set-Content -LiteralPath (Join-Path $bare 'docs/STYLE.md') -Value @('## Palette', '', '| Role | Hex |', '|---|---|', '| Ink | #101010 |', '', '## Grading', '', '| Setting | Allowed |', '|---|---|', '| Environment.glow_enabled | perhaps |')
    Set-Content -LiteralPath (Join-Path $bare 'line.tscn') -Value "[gd_scene format=3]`n`n[node name=`"Line`" type=`"Node3D`"]`n"
    Set-Content -LiteralPath (Join-Path $bare 'art.json') -Value '{ "lineup": "line.tscn", "classes": { "sprites": { "glob": "sprites/**", "grid": 16, "lineup": true, "import": { "mipmaps": false, "filter": "nearest" } } } }'
    $cases = Get-ArtCases $bare
    $unread = Get-Content -LiteralPath (Join-Path $bareResults 'art-unread.json') -Raw | ConvertFrom-Json
    Assert-True (@($unread.materials).Count -eq 25 -and (@($unread.pixels) -join ',') -eq 'black.jpg' -and @(Get-Content -LiteralPath (Join-Path $bareResults 'art-notes.json') -Raw | ConvertFrom-Json | Where-Object { $_ -match 'in 25 file\(s\).* and 5 more \(all in art-unread\.json\)$' }).Count -eq 1) 'a note names 20 files, art-unread.json all'
    Assert-True (@('import', 'filter', 'source', 'lineup' | Where-Object { $cases[$_] -notmatch '^skipped: no (image|PNG|scene or model) is in a class' }).Count -eq 0) "rules whose class has no file are skipped ($(@('import', 'filter', 'source', 'lineup' | ForEach-Object { "${_}: $($cases[$_])" }) -join ' | '))"
    Assert-True ($cases['environment'] -match "^skipped: no Grading row of docs/STYLE\.md can be read: .*'perhaps'") "a Grading row that cannot be read is the reason, not a missing table ($($cases['environment']))"
    # A rule that compared nothing is skipped, not passed (#576): a palette class without a Palette table, a Grading table without
    # a scene to grade. A grid or a pixel-art style still judges the images, and a note names those whose colours were not.
    $idle = Join-Path $temp 'idle'
    New-Item -ItemType Directory -Force (Join-Path $idle 'art'), (Join-Path $idle 'docs') | Out-Null
    Set-Content -LiteralPath (Join-Path $idle 'project.godot') -Value 'config_version=5'
    New-TestPng (Join-Path $idle 'art/pink.png') 2 2 6 @(for ($y = 0; $y -lt 2; $y++) { , [byte[]]@(255, 0, 255, 255, 255, 0, 255, 255) })
    $getIdle = {
        param([string]$Classes, [string[]]$Style, [string]$More = '')
        Set-Content -LiteralPath (Join-Path $idle 'art.json') -Value "{ $More `"classes`": { `"s`": { `"glob`": `"art/**`", $Classes } } }"
        if ($Style) { Set-Content -LiteralPath (Join-Path $idle 'docs/STYLE.md') -Value $Style } else { Remove-Item -LiteralPath (Join-Path $idle 'docs/STYLE.md') -ErrorAction SilentlyContinue }
        $result = Get-ArtFindings ([pscustomobject]@{ ProjectDir = $idle }) (Read-ArtConfig $idle).Config
        [pscustomobject]@{ Source = "$($result.Skips['source'])"; Environment = "$($result.Skips['environment'])"; Found = @($result.Findings | Where-Object Rule -eq 'source').Count; Notes = @($result.Notes) -join ' | ' }
    }
    $palette = '## Palette', '', '| Role | Hex |', '|---|---|', '| Ink | #101010 |', ''
    $grading = '## Grading', '', '| Setting | Allowed |', '|---|---|', '| Environment.glow_enabled | on |'
    $got = & $getIdle '"palette": true' @()
    Assert-True ($got.Source -match '^there is no docs/STYLE\.md, so no image' -and $got.Notes -match 'colours of 1 image.*art/pink\.png') "source is skipped with no STYLE.md to compare with ($($got | ConvertTo-Json -Depth 4 -Compress))"
    $got = & $getIdle '"palette": true' $grading
    Assert-True ($got.Source -match '^docs/STYLE\.md has no Palette table with colours' -and $got.Environment -match '^no scene has an Environment') "source is skipped with no Palette table, environment with no scene to grade ($($got | ConvertTo-Json -Depth 4 -Compress))"
    $got = & $getIdle '"palette": true' $palette
    Assert-True (-not $got.Source -and $got.Found -eq 1 -and $got.Notes -notmatch 'colours of') "with a palette the image is judged ($($got | ConvertTo-Json -Depth 4 -Compress))"
    $got = & $getIdle '"palette": true, "grid": 16' @()
    Assert-True (-not $got.Source -and $got.Found -eq 1 -and $got.Notes -match 'colours of 1 image') "a class with a grid is judged for it, and the colours left out are in a note ($($got | ConvertTo-Json -Depth 4 -Compress))"
    $got = & $getIdle '"palette": true' @() '"style": "pixel",'
    Assert-True (-not $got.Source -and $got.Notes -match 'colours of 1 image') "a pixel-art style is judged for soft edges ($($got | ConvertTo-Json -Depth 4 -Compress))"
    Set-Content -LiteralPath (Join-Path $idle 'lamp.tscn') -Value "[gd_scene format=3]`n`n[node name=`"Lamp`" type=`"OmniLight3D`"]`n"
    $got = & $getIdle '"palette": true' $grading
    Assert-True ($got.Environment -eq 'no scene has a value that a Grading row is about') "environment is skipped when the scenes hold none of the rows' values ($($got | ConvertTo-Json -Depth 4 -Compress))"
    Set-Content -LiteralPath (Join-Path $idle 'lamp.tscn') -Value "[gd_scene load_steps=2 format=3]`n`n[sub_resource type=`"Environment`" id=`"e`"]`nglow_enabled = true`n`n[node name=`"World`" type=`"WorldEnvironment`"]`nenvironment = SubResource(`"e`")`n"
    $got = & $getIdle '"palette": true' $grading
    Assert-True ($got.Environment -eq '') "environment passes once a value was compared ($($got | ConvertTo-Json -Depth 4 -Compress))"
    # A Godot that stops in the middle fails the case, before the art lock too.
    $crash = Join-Path $temp 'crash'
    New-Item -ItemType Directory -Force (Join-Path $crash 'props'), (Join-Path $crash 'docs') | Out-Null
    Set-Content -LiteralPath (Join-Path $crash 'project.godot') -Value 'config_version=5'
    Set-Content -LiteralPath (Join-Path $crash 'art.json') -Value '{ "classes": { "props": { "glob": "props/**", "maxTriangles": 100 } } }'
    Set-Content -LiteralPath (Join-Path $crash 'props/box.tscn') -Value "[gd_scene format=3]`n`n[node name=`"Box`" type=`"Node3D`"]`n"
    Set-Content -LiteralPath (Join-Path $crash 'docs/STYLE.md') -Value @('## Shapes', '', '| Style | Box | Corner radius |', '|---|---|---|', '| * | StyleBoxFlat | 0 |')
    $savedGodot = $env:GODOT_BIN
    $fakeDone = Join-Path $temp 'godot-done.ps1'
    # Invoke-Logged is replaced for these two runs: a Godot that prints nothing and exits with 139, and one that finishes.
    $realLogged = ${function:Invoke-Logged}
    try {
        Set-Content -LiteralPath $fakeDone -Value ''
        $env:GODOT_BIN = $fakeDone
        ${function:Invoke-Logged} = { param($FilePath, $ArgumentList, $LogFile, $DoneLine) Set-Content -LiteralPath $LogFile -Value 'Godot Engine'; return 139 }
        $cases = Get-ArtCases $crash
        Assert-True ($cases['shape'] -match '^failed: Godot stopped before measuring every scene \(exit 139;' -and $cases['budget'] -match '^failed: Godot stopped after measuring 0 of 1 model\(s\) \(exit 139;' -and $cases['density'] -match '^skipped: ') "a crashed shapes or models run fails its cases before the art lock (shape: $($cases['shape']); budget: $($cases['budget']); density: $($cases['density']))"
        ${function:Invoke-Logged} = { param($FilePath, $ArgumentList, $LogFile, $DoneLine) Set-Content -LiteralPath $LogFile -Value @('@@mesh res://props/box.tscn|12|1|1.0|-1|-1', '@@mesh done', '@@style done'); return 0 }
        $cases = Get-ArtCases $crash
        Assert-True ($cases['shape'] -match '^skipped: no StyleBox' -and $cases['budget'] -eq 'passed') "a run that finishes passes, and with no box drawn the shape rule judged nothing (shape: $($cases['shape']); budget: $($cases['budget']))"
        # A model Godot cannot load counts against every rule its class asks for; one without a texture has no density.
        Set-Content -LiteralPath (Join-Path $crash 'art.json') -Value '{ "strict": true, "classes": { "props": { "glob": "props/**", "maxTriangles": 100, "texelDensity": [1, 2], "height": [1, 2] } } }'
        $cases = Get-ArtCases $crash
        Assert-True ($cases['density'] -match '^skipped: no model of a class with "texelDensity" has a texture' -and $cases['scale'] -eq 'passed') "a model without a texture has no density to judge ($($cases['density']))"
        ${function:Invoke-Logged} = { param($FilePath, $ArgumentList, $LogFile, $DoneLine) Set-Content -LiteralPath $LogFile -Value @('@@mesh error res://props/box.tscn|cannot load', '@@mesh done', '@@style done'); return 0 }
        $cases = Get-ArtCases $crash
        Assert-True (@('budget', 'density', 'scale' | Where-Object { $cases[$_] -notmatch '^failed: .*could not be measured: cannot load' }).Count -eq 0) "a model that cannot be loaded fails each of its rules after the art lock (density: $($cases['density']))"
    } finally { ${function:Invoke-Logged} = $realLogged; $env:GODOT_BIN = $savedGodot }
    $env:GODOT_BIN = ''
    try { $cases = Get-ArtCases $crash } finally { $env:GODOT_BIN = $savedGodot }
    Assert-True ($cases['budget'] -match '^skipped: Godot is not set up here') "without Godot the models are not judged: skipped ($($cases['budget']))"

    # --- strict: the art lock -------------------------------------------------------------------------------------------------
    $results = Join-Path $temp 'results'
    New-Item -ItemType Directory -Force $results | Out-Null
    $null = Invoke-ArtRunner $info $results
    [xml]$junit = Get-Content -LiteralPath (Join-Path $results 'art.junit.xml') -Raw
    $saved = @(Get-Content -LiteralPath (Join-Path $results 'findings.json') -Raw | ConvertFrom-Json)
    Assert-True (@($junit.SelectNodes('//failure')).Count -eq 0 -and $saved.Count -eq 10 -and @($saved | Where-Object severity -ne 'warning').Count -eq 0) "before the art lock: 10 warnings, no failed case (got $($saved.Count))"
    Assert-True ((Test-Path -LiteralPath (Join-Path $results 'art-inventory.json')) -and @(Get-Content -LiteralPath (Join-Path $results 'art-inventory.json') -Raw | ConvertFrom-Json).Count -eq $inventory.Count) 'the runner writes art-inventory.json'
    $texturesFile = Join-Path $results 'art-textures.json'
    Assert-True ((Test-Path -LiteralPath $texturesFile) -and (Get-Content -LiteralPath $texturesFile -Raw | ConvertFrom-Json).PSObject.Properties.Name -join ',' -eq 'textures,materials,unread') 'the runner writes art-textures.json'
    Set-Content -LiteralPath (Join-Path $project 'art.json') -Value ((Get-Content -LiteralPath (Join-Path $project 'art.json') -Raw) -replace '^\{', '{ "strict": true,')
    $null = Invoke-ArtRunner $info $results
    [xml]$junit = Get-Content -LiteralPath (Join-Path $results 'art.junit.xml') -Raw
    $failed = @($junit.SelectNodes('//testcase[failure]') | ForEach-Object { $_.name } | Sort-Object)
    Assert-True (($failed -join ',') -eq 'font,lineup,override,palette' -and @(Get-Content -LiteralPath (Join-Path $results 'findings.json') -Raw | ConvertFrom-Json | Where-Object severity -eq 'error').Count -eq 10) "without a plan, ""strict"": true fails every rule that found something (got $($failed -join ','))"
    # With a plan, the gate decides and "strict" is ignored.
    New-Item -ItemType Directory -Force (Join-Path $project 'plan') | Out-Null
    $planFile = Join-Path $project 'plan/plan.json'
    $plan = Get-Content -LiteralPath (Join-Path $root 'ci/godot/templates/plan.json') -Raw | ConvertFrom-Json -Depth 10
    $plan | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $planFile
    $s = Get-ArtStrictness $info (Read-ArtConfig $project).Config
    Assert-True (-not $s.Strict -and $s.Note -match 'ignored') "with a plan and the art lock open, art.json's strict is ignored and said so ($($s.Source))"
    foreach ($phase in $plan.phases) { foreach ($gate in $phase.gates) { if ($gate.id -eq 'beta.artlock') { $gate | Add-Member -NotePropertyName done -NotePropertyValue $true } } }
    $plan | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $planFile
    Set-Content -LiteralPath (Join-Path $project 'art.json') -Value ((Get-Content -LiteralPath (Join-Path $project 'art.json') -Raw) -replace '"strict": true,', '')
    $s = Get-ArtStrictness $info (Read-ArtConfig $project).Config
    Assert-True ($s.Strict -and $s.Source -match 'art lock') "once beta.artlock is done the findings are failures ($($s.Source))"
    Remove-Item -LiteralPath (Join-Path $project 'plan') -Recurse -Force

    # --- shapes and icons (#423) ----------------------------------------------------------------------------------------------
    $shapes = Join-Path $temp 'shapes'
    New-ShapesProject $shapes
    $savedGodot = $env:GODOT_BIN
    $env:GODOT_BIN = ''
    try { $shapeResult = Get-ArtFindings ([pscustomobject]@{ ProjectDir = $shapes }) (Read-ArtConfig $shapes).Config }
    finally { $env:GODOT_BIN = $savedGodot }
    $shapeText = @($shapeResult.Findings | Where-Object Rule -eq 'shape' | ForEach-Object { "$($_.File):$($_.Line) $($_.Message)" })
    $shapeAll = $shapeText -join ' | '
    Assert-True ($shapeText.Count -eq 4) "without Godot, the shape rule judges the four boxes written in files ($shapeAll)"
    Assert-True (@($shapeText | Where-Object { $_ -match '^res://ui/local\.tscn:3 StyleBoxFlat used as Button/normal: shadow 4;' }).Count -eq 1) 'a box local to the scene, at its section'
    Assert-True (@($shapeText | Where-Object { $_ -match '^res://ui/theme\.tres:5 StyleBoxFlat used as Panel/panel: corner radius 4, anti-aliasing on; the Shapes row \* allows StyleBoxFlat, corner radius 0, border 0 to 2, shadow 0, anti-aliasing off \(docs/STYLE\.md line 7\)$' }).Count -eq 1) 'a rounded StyleBoxFlat in the project Theme, its anti-aliasing drawn on the rounded corners'
    Assert-True (@($shapeText | Where-Object { $_ -match '^res://ui/menu\.tscn:7 StyleBoxFlat used as Button/normal: shadow 4;' }).Count -eq 1) 'a shadow where the row says 0, on a box a scene sets on a node'
    Assert-True (@($shapeText | Where-Object { $_ -match '^res://ui/menu\.tscn:10 StyleBoxFlat used as PanelContainer/panel: a StyleBoxFlat; the Shapes row PanelContainer/panel allows StyleBoxTexture, textures res://ui/frames/\*\.png \(docs/STYLE\.md line 8\)$' }).Count -eq 1) 'a flat box among nine-patches: the most specific row wins'
    Assert-True ($shapeAll -notmatch 'Button/normal: border|StyleBoxTexture used|tip_theme') 'a square box with a 2 px border and the listed nine-patch pass; anti-aliasing on a square box draws nothing, so it is not judged'
    Assert-True ((@(Get-Lines $shapeResult 'override') -join ' ') -eq 'res://ui/local.tscn:8 res://ui/menu.tscn:26 res://ui/menu.tscn:31') 'override covers theme_override_styles: the StyleBoxes set on nodes'
    Assert-True (@($shapeResult.Notes | Where-Object { $_ -match '^Shapes judged from the files only: Godot is not set up here' }).Count -eq 1) 'without Godot, a note says the default theme was not judged'
    $iconText = @($shapeResult.Findings | Where-Object Rule -eq 'icons' | ForEach-Object { "$($_.File):$($_.Line) $($_.Message)" })
    $iconAll = $iconText -join ' | '
    Assert-True ($iconText.Count -eq 8) "the icons rule finds eight problems ($iconAll)"
    Assert-True (@($iconText | Where-Object { $_ -match '^res://scripts/hud\.gd:7 loads res://ui/icons/star\.png' }).Count -eq 1 -and $iconAll -notmatch 'hud\.gd:(9|11)') 'a path in single quotes is an icon; the icon folder and a format string are not'
    Assert-True (@($iconText | Where-Object { $_ -match "^docs/STYLE\.md:16 res://ui/icons/sheet\.png \[0, 0, 16, 16\] is the icon of both 'Armour' \(line 15\) and 'Block chance'" }).Count -eq 1) 'one region of a sheet under two meanings'
    Assert-True (@($iconText | Where-Object { $_ -match "^docs/STYLE\.md:18 'health' already has a row \(line 14\)" }).Count -eq 1 -and $iconAll -notmatch 'heart_empty') 'one meaning in two rows; two variants in one row are not a finding'
    Assert-True (@($iconText | Where-Object { $_ -match "^docs/STYLE\.md:17 the region of 'Gold' \[32, 0, 16, 16\] lies outside res://ui/icons/sheet\.png \(32x16\)$" }).Count -eq 1 -and @($iconText | Where-Object { $_ -match "^docs/STYLE\.md:19 the Icons table names res://ui/icons/missing\.png for 'Speed', which does not exist$" }).Count -eq 1) 'a region outside its sheet and a missing file'
    Assert-True (@($iconText | Where-Object { $_ -match '^res://ui/menu\.tscn:40 Coin texture draws res://ui/icons/sheet\.png \[16, 0, 16, 16\], an icon \(class icons\) the Icons table does not list$' }).Count -eq 1 -and @($iconText | Where-Object { $_ -match '^res://ui/menu\.tscn:23 Play icon draws res://ui/icons/star\.png' }).Count -eq 1) 'an unlisted region and an unlisted file used in a scene'
    Assert-True (@($iconText | Where-Object { $_ -match '^res://scripts/hud\.gd:6 loads res://ui/icons/bolt\.png, an icon \(class icons\) the Icons table does not list$' }).Count -eq 1 -and $iconAll -notmatch 'hud\.gd:3|Shield|Hp ') 'an unlisted icon loaded in code; listed ones (a file, a region, a preload) pass'
    Set-Content -LiteralPath (Join-Path $shapes 'art.json') -Value '{ "checks": { "shapes": false, "icons": false } }'
    $off = Get-ArtFindings ([pscustomobject]@{ ProjectDir = $shapes }) (Read-ArtConfig $shapes).Config
    Assert-True (@($off.Findings | Where-Object { $_.Rule -in 'shape', 'icons' -or ($_.Rule -eq 'override' -and $_.Message -match 'styles') }).Count -eq 0) 'checks.shapes and checks.icons turn the rules off, and the StyleBox overrides with them'
    Set-Content -LiteralPath (Join-Path $shapes 'art.json') -Value '{ "classes": { "icons": { "glob": "ui/icons/**", "icons": "yes" } } }'
    Assert-True (@(@((Read-ArtConfig $shapes).Problems) -match 'classes\.icons\.icons is true or false').Count -eq 1) 'art.json: a class''s "icons" is true or false'
    $rowsFile = Join-Path $temp 'shape-rows.md'
    Set-Content -LiteralPath $rowsFile -Value @('## Shapes', '', '| Style | Box | Corner radius | Border | Shadow | Anti-aliasing |', '|---|---|---|---|---|---|', '| Button/normal | StyleBoxFlat | 2 px | 1 to 3 | | |', '| Button | | 4 to 2 | | | maybe |', '| a/b/c | | | | | |', '| Button | | 0 | | | |', '| Danger | | 0 to 8 | | | |', '| * | | 0 | | | |')
    $shapeRows = Read-ArtShapeRows $rowsFile
    $pick = { param([string[]]$Types, [string]$Name) (Select-ArtShapeRow $shapeRows.Rows ([pscustomobject]@{ Types = $Types; Name = $Name })).Target }
    Assert-True ((& $pick @('OptionButton', 'Button', 'BaseButton', 'Control') 'normal') -eq 'Button/normal' -and (& $pick @('OptionButton', 'Button', 'BaseButton', 'Control') 'hover') -eq 'Button') 'a row naming a class covers its subclasses, as a Theme''s entries do'
    Assert-True ((& $pick @('Danger', 'Button') 'normal') -eq 'Danger' -and (& $pick @('Danger', 'Button') 'hover') -eq 'Danger' -and (& $pick @('Button') 'normal') -eq 'Button/normal' -and (& $pick @('Button') 'hover') -eq 'Button' -and (& $pick @('Label') 'normal') -eq '*' -and (& $pick @() '') -eq '*') 'the most specific row: a type variation''s over its base class''s, then the style name, then *'
    Assert-True ($shapeRows.Rows.Count -eq 4 -and $shapeRows.Rows[0].Rank -eq 3 -and $shapeRows.Rows[0].Radius[0] -eq 2 -and $shapeRows.Rows[0].Border[1] -eq 3 -and $null -eq $shapeRows.Rows[0].Shadow -and @($shapeRows.Problems).Count -eq 3) "Shapes rows: '2 px' and 'a to b' read, a reversed range, a wrong anti-aliasing and a bad style name are problems ($(@($shapeRows.Problems | ForEach-Object Message) -join ' | '))"

    # --- workflow: runner-warnings sends status to /look ---------------------------------------------------------------------
    $table = Read-WorkflowTable
    $now = [datetime]'2026-10-20T12:00:00Z'
    $withWarnings = [ordered]@{ 'test:art' = [pscustomobject]@{ ok = $true; time = '2026-10-20T11:00:00Z'; runnerWarnings = [pscustomobject]@{ art = 4 } }
        doctor = [pscustomobject]@{ ok = $true; time = '2026-10-20T11:00:00Z' } }
    $withWarnings['test'] = $withWarnings['test:art']
    $got = @(Get-SuggestedCommands $table $withWarnings @() 0 $now)
    Assert-True ($got.Count -eq 1 -and $got[0].skill -eq 'look' -and $null -eq $got[0].command -and $got[0].rule -eq 'look.art') "art warnings in the latest test run suggest /look (got $(@($got | ForEach-Object { $_.rule }) -join ','))"
    $quiet = [ordered]@{ 'test:art' = [pscustomobject]@{ ok = $true; time = '2026-10-20T11:00:00Z'; runnerWarnings = [pscustomobject]@{ architecture = 2 } }
        doctor = [pscustomobject]@{ ok = $true; time = '2026-10-20T11:00:00Z' } }
    $quiet['test'] = $quiet['test:art']
    Assert-True (@(Get-SuggestedCommands $table $quiet @() 0 $now).Count -eq 0) "another runner's warnings, or none, suggest nothing"

    if (-not $NoGodot) {
        # --- end to end: test -Runners art, the history, status ----------------------------------------------------------------
        New-Item -ItemType Directory -Force (Join-Path $project '.godot') | Out-Null
        $run = pwsh -NoProfile -NonInteractive -File $kit test -Json -Project $project -Runners art 2>$null | ConvertFrom-Json
        $art = if ($run) { @($run.runnerResults | Where-Object runner -eq 'art')[0] } else { $null }
        Assert-True ($run.ok -and $art -and @($art.warnings).Count -eq 10 -and @($art.inventory).Count -eq $inventory.Count) "test -Runners art passes with 10 warnings and the inventory ($(if ($run -and -not $run.ok) { $run.error.message }))"
        Assert-True (@($art.notes | Where-Object { $_ }).Count -gt 0 -and $art.skipped -gt 0 -and @($art.skippedTests).Count -eq $art.skipped) "-Json has the art runner's notes and names the rules that did not run ($(@($art.skippedTests) -join ', '); $(@($art.notes) -join ' | '))"
        $history = @(Get-Content -LiteralPath (Join-Path $project '.godot/hyperdot-history.jsonl') | ConvertFrom-Json | Where-Object command -eq 'test')
        Assert-True ($history.Count -eq 1 -and $history[0].runnerWarnings.art -eq 10) 'the history line records the art warning count'
        $status = pwsh -NoProfile -NonInteractive -File $kit status -Json -Project $project 2>$null | ConvertFrom-Json
        Assert-True (@($status.suggestedCommands | Where-Object { $_.PSObject.Properties['skill'] -and $_.skill -eq 'look' }).Count -eq 1) 'status -Json suggests the look skill'
        $text = pwsh -NoProfile -NonInteractive -File $kit status -Project $project 2>&1 | Out-String
        Assert-True ($text -match 'Run next: /look \(') 'plain status prints Run next: /look'
        # 3D (#339, tools/meshes.gd): boxes of known size and a 256x256 texture, measured in Godot. The reference door measures 4 m and
        # art.json says 2 m, so every height is read at half: the 2 m box is 1 m, the 12 m tower 6 m.
        $meshes = Join-Path $temp 'meshes'
        New-Item -ItemType Directory -Force (Join-Path $meshes 'props'), (Join-Path $meshes 'ref') | Out-Null
        Set-Content -LiteralPath (Join-Path $meshes 'project.godot') -Value @('config_version=5', '', '[rendering]', '', 'renderer/rendering_method="gl_compatibility"')
        Import-PaletteCheck
        $checker = [GodotCi.PngImage]::new(256, 256)
        # Mid greys, so the albedo rule (#409) has nothing to say about the boxes.
        $checker.FillRect(0, 0, 256, 256, 0x606060)
        $checker.FillRect(0, 0, 128, 128, 0xC0C0C0)
        $checker.Write((Join-Path $meshes 'checker.png'))
        foreach ($spec in @(@('props/box', '2, 2, 2', 0, ''), @('props/big', '1, 1, 1', 10, ''), @('props/tall', '1, 6, 1', 0, 'transform = Transform3D(2, 0, 0, 0, 2, 0, 0, 0, 2, 0, 0, 0)'), @('ref/door', '1, 4, 0.2', 0, ''))) {
            Set-Content -LiteralPath (Join-Path $meshes "$($spec[0]).tscn") -Value @('[gd_scene load_steps=4 format=3]', '', '[ext_resource type="Texture2D" path="res://checker.png" id="1_tex"]', '',
                '[sub_resource type="StandardMaterial3D" id="Mat"]', 'albedo_texture = ExtResource("1_tex")', '',
                '[sub_resource type="BoxMesh" id="Box"]', 'material = SubResource("Mat")', "size = Vector3($($spec[1]))", "subdivide_width = $($spec[2])", "subdivide_height = $($spec[2])", "subdivide_depth = $($spec[2])", '',
                '[node name="Root" type="Node3D"]', '', '[node name="Mesh" type="MeshInstance3D" parent="."]', 'mesh = SubResource("Box")', $spec[3])
        }
        # A hidden giant inside the box counts for nothing; a marker that frees itself in _ready is reported, and Godot still
        # ends; Godot imports an .obj as a mesh, which is measured too.
        Add-Content -LiteralPath (Join-Path $meshes 'props/box.tscn') -Value @('', '[node name="Hidden" type="MeshInstance3D" parent="."]', 'visible = false', 'mesh = SubResource("Box")', 'transform = Transform3D(50, 0, 0, 0, 50, 0, 0, 0, 50, 0, 0, 0)')
        Set-Content -LiteralPath (Join-Path $meshes 'marker.gd') -Value @('extends Node3D', '', 'func _ready() -> void:', "`tqueue_free()")
        Set-Content -LiteralPath (Join-Path $meshes 'props/marker.tscn') -Value @('[gd_scene load_steps=2 format=3]', '', '[ext_resource type="Script" path="res://marker.gd" id="1_s"]', '', '[node name="Marker" type="Node3D"]', 'script = ExtResource("1_s")')
        New-Item -ItemType Directory -Force (Join-Path $meshes 'models') | Out-Null
        Set-Content -LiteralPath (Join-Path $meshes 'models/tri.obj') -Value @('v 0 0 0', 'v 1 0 0', 'v 0 3 0', 'f 1 2 3')
        Set-Content -LiteralPath (Join-Path $meshes 'art.json') -Value '{ "classes": { "props": { "glob": "props/*.tscn", "maxTriangles": 100, "texelDensity": [40, 60], "height": [0.5, 1.5] }, "models": { "glob": "models/**", "maxTriangles": 1, "height": [1, 2] } }, "reference": { "scene": "ref/door.tscn", "height": 2 } }'
        $meshRun = pwsh -NoProfile -NonInteractive -File $kit test -Json -Project $meshes -Runners art 2>$null | ConvertFrom-Json
        $meshArt = if ($meshRun) { @($meshRun.runnerResults | Where-Object runner -eq 'art')[0] } else { $null }
        $meshFindings = @(if ($meshArt) { $meshArt.warnings | ForEach-Object { "$($_.rule) $($_.file) $($_.message)" } })
        $meshText = $meshFindings -join ' | '
        Assert-True ($meshRun.ok -and @($meshFindings | Where-Object { $_ -match '^scale res://ref/door\.tscn the reference object measures 4 m, art\.json says 2 m' }).Count -eq 1) "the reference door measures 4 m against art.json's 2 ($(if ($meshRun -and -not $meshRun.ok) { $meshRun.error.message } else { $meshText }))"
        Assert-True (@($meshFindings | Where-Object { $_ -match 'box\.tscn' }).Count -eq 0) 'the 2 m box (1 m by the reference) with 12 triangles at 52.3 px/m passes'
        Assert-True (@($meshFindings | Where-Object { $_ -match '^budget res://props/big\.tscn class props: 1452 triangles, over the budget of 100' }).Count -eq 1 -and @($meshFindings | Where-Object { $_ -match '^density res://props/big\.tscn class props: texel density 104\.5 to 104\.5 px/m, outside 40 to 60' }).Count -eq 1) 'a subdivided box is over its triangle budget, and its small faces too dense'
        Assert-True (@($meshFindings | Where-Object { $_ -match '^scale res://props/tall\.tscn class props: 6 m tall \(measured 12, scaled by the reference\), outside 0\.5 to 1\.5 m' }).Count -eq 1 -and @($meshFindings | Where-Object { $_ -match '^density res://props/tall\.tscn .* 25\.1 to 25\.1 px/m' }).Count -eq 1) 'a tower scaled 2x in its scene is too tall and its texture spread thin'
        Assert-True (Test-Path -LiteralPath (Join-Path $meshRun.resultsDir 'art/art-meshes.json')) 'the measurements are kept in art-meshes.json'
        Assert-True (@($meshFindings | Where-Object { $_ -match '^budget res://props/marker\.tscn could not be measured: the scene freed or removed itself' }).Count -eq 1) 'a scene that frees itself is named, and the rest are still measured'
        Assert-True (@($meshFindings | Where-Object { $_ -match 'models/tri\.obj' }).Count -eq 0) 'an .obj (a mesh, not a scene) is measured: one triangle, 1.5 m by the reference'
        # Shapes in Godot (#423, tools/styles.gd): the boxes Godot's default theme gives the Play button, merged into one warning.
        $shapesGodot = Join-Path $temp 'shapes-godot'
        New-ShapesProject $shapesGodot
        $shapeRun = pwsh -NoProfile -NonInteractive -File $kit test -Json -Project $shapesGodot -Runners art 2>$null | ConvertFrom-Json
        $shapeArt = if ($shapeRun) { @($shapeRun.runnerResults | Where-Object runner -eq 'art')[0] } else { $null }
        $shapeWarnings = @(if ($shapeArt) { $shapeArt.warnings | Where-Object rule -eq 'shape' | ForEach-Object { "$($_.file):$($_.line) $($_.message)" } })
        Assert-True ($shapeRun.ok -and $shapeWarnings.Count -eq 7 -and ($shapeWarnings -join ' ') -notmatch 'made in code|local\.tscn:0|Label/focus|embedded_|tips\.tscn') "with Godot, the shape rule adds the default theme's Button, PopupPanel and tooltip boxes to the four in files, once each; never a Label's focus box or a popup's window border, which Godot does not draw ($(if ($shapeRun -and -not $shapeRun.ok) { $shapeRun.error.message } else { $shapeWarnings -join ' | ' }))"
        Assert-True (@($shapeWarnings | Where-Object { $_ -match "^res://ui/local\.tscn:7 Button/hover, pressed, disabled, focus come from Godot's default theme, as no Theme sets them: corner radius 3, anti-aliasing on; the Shapes row \* allows .*; also in 2 other scene\(s\)$" }).Count -eq 1) 'Buttons left on the default theme: radius 3 and anti-aliasing, once for all three scenes, at the first button that draws them'
        Assert-True (@($shapeWarnings | Where-Object { $_ -match "^res://ui/menu\.tscn:42 PopupPanel/panel comes from Godot's default theme" }).Count -eq 1 -and @($shapeWarnings | Where-Object { $_ -match "^res://ui/menu\.tscn:44 TooltipPanel/panel comes from Godot's default theme" }).Count -eq 1) 'a PopupPanel judged by its own class, not its internal Panel; a tooltip''s panel at the control that has one, through its parents'' Themes (none in tips.tscn)'
        $stylesLog = if ($shapeRun) { Join-Path $shapeRun.resultsDir 'art/art-styles.log' } else { '' }
        $styleLines = @(if ($stylesLog -and (Test-Path -LiteralPath $stylesLog)) { Get-Content -LiteralPath $stylesLog | Where-Object { $_ -like '@@style res://ui/tips.tscn|*' } })
        Assert-True (@($styleLines | Where-Object { $_ -like '*|TooltipPanel,PopupPanel,Popup,Window|panel|StyleBoxFlat|res://ui/tip_theme.tres::StyleBoxFlat_tip|*|Ask' }).Count -eq 1 -and @($styleLines | Where-Object { $_ -match '\|focus\|' }).Count -eq 0) 'tools/styles.gd: the tooltip under a parent Theme takes its PopupPanel box, and a button with focus_mode none reports no focus box'
        $doctor = pwsh -NoProfile -NonInteractive -File $kit doctor -Json -Project $bare 2>$null | ConvertFrom-Json
        Assert-True ($null -ne $doctor -and @($doctor.checks | Where-Object { $_.message -match 'art\.json|art runner' }).Count -eq 0) 'doctor says nothing about art on a project with {} and no STYLE.md'
        # doctor: a palette without art.json, art.json problems, and a "strict" the plan overrides.
        Remove-Item -LiteralPath (Join-Path $project 'art.json')
        $doctor = pwsh -NoProfile -NonInteractive -File $kit doctor -Json -Project $project 2>$null | ConvertFrom-Json
        Assert-True (@($doctor.checks | Where-Object { $_.status -eq 'INFO' -and $_.message -match 'no art.json' }).Count -eq 1) 'doctor: STYLE.md has a palette but there is no art.json'
        Set-Content -LiteralPath (Join-Path $project 'art.json') -Value '{ "strict": true, "tolerence": 1 }'
        $doctor = pwsh -NoProfile -NonInteractive -File $kit doctor -Json -Project $project 2>$null | ConvertFrom-Json
        Assert-True (@($doctor.checks | Where-Object { $_.status -eq 'WARN' -and $_.message -match "unknown key 'tolerence'" }).Count -eq 1) 'doctor warns about a wrong art.json'
        Set-Content -LiteralPath (Join-Path $project 'art.json') -Value '{ "strict": true }'
        New-Item -ItemType Directory -Force (Join-Path $project 'plan') | Out-Null
        Copy-Item -LiteralPath (Join-Path $root 'ci/godot/templates/plan.json') (Join-Path $project 'plan/plan.json')
        $doctor = pwsh -NoProfile -NonInteractive -File $kit doctor -Json -Project $project 2>$null | ConvertFrom-Json
        Assert-True (@($doctor.checks | Where-Object { $_.status -eq 'INFO' -and $_.message -match '"strict" is ignored' }).Count -eq 1) 'doctor: with a plan, art.json''s strict is ignored'
    }
} finally {
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures.Count) { Write-Host "$($failures.Count) art check(s) failed"; exit 1 }
Write-Host 'art self-test passed'
