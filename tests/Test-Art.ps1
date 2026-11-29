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
foreach ($name in 'Title', 'Body', 'Rogue') {
    Copy-Item -LiteralPath (Join-Path $root 'examples/csharp/game/addons/gut/fonts/CourierPrime-Regular.ttf') (Join-Path $project "fonts/$name.ttf")
}
$info = [pscustomobject]@{ ProjectDir = $project }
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

    # --- strict: the art lock -------------------------------------------------------------------------------------------------
    $results = Join-Path $temp 'results'
    New-Item -ItemType Directory -Force $results | Out-Null
    $null = Invoke-ArtRunner $info $results
    [xml]$junit = Get-Content -LiteralPath (Join-Path $results 'art.junit.xml') -Raw
    $saved = @(Get-Content -LiteralPath (Join-Path $results 'findings.json') -Raw | ConvertFrom-Json)
    Assert-True (@($junit.SelectNodes('//failure')).Count -eq 0 -and $saved.Count -eq 10 -and @($saved | Where-Object severity -ne 'warning').Count -eq 0) "before the art lock: 10 warnings, no failed case (got $($saved.Count))"
    Assert-True ((Test-Path -LiteralPath (Join-Path $results 'art-inventory.json')) -and @(Get-Content -LiteralPath (Join-Path $results 'art-inventory.json') -Raw | ConvertFrom-Json).Count -eq $inventory.Count) 'the runner writes art-inventory.json'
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
        $history = @(Get-Content -LiteralPath (Join-Path $project '.godot/hyperdot-history.jsonl') | ConvertFrom-Json | Where-Object command -eq 'test')
        Assert-True ($history.Count -eq 1 -and $history[0].runnerWarnings.art -eq 10) 'the history line records the art warning count'
        $status = pwsh -NoProfile -NonInteractive -File $kit status -Json -Project $project 2>$null | ConvertFrom-Json
        Assert-True (@($status.suggestedCommands | Where-Object { $_.PSObject.Properties['skill'] -and $_.skill -eq 'look' }).Count -eq 1) 'status -Json suggests the look skill'
        $text = pwsh -NoProfile -NonInteractive -File $kit status -Project $project 2>&1 | Out-String
        Assert-True ($text -match 'Run next: /look \(') 'plain status prints Run next: /look'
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
