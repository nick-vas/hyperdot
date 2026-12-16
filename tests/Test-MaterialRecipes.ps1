#!/usr/bin/env pwsh
# The materials skill's recipes (.agents/skills/materials/recipes.md) drawn, not only compiled: each ```glsl block on a large
# up-facing plane filling a 1280x720 window under the Compatibility renderer, with generated textures (FastNoiseLite: a
# colour, a normal map, a grey mask), after a StandardMaterial3D with albedo, normal and roughness textures as the baseline.
# It fails on a shader or engine error, a picture that is black or blown out, or a recipe over 4 times the baseline's frame
# time, and prints each recipe's cost against the baseline (the numbers recipes.md quotes, from Mesa's software renderer).
# Needs Godot (GODOT_BIN, or the kit installs it) and a display (DISPLAY=:99 with Xvfb on Linux).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$failures = @()
function Assert-True([bool]$Condition, [string]$Name) {
    if ($Condition) { Write-Host "ok     $Name" } else { Write-Host "FAIL   $Name"; $script:failures += $Name }
}
if ($IsLinux -and -not $env:DISPLAY) { Write-Host 'FAIL   no display: start Xvfb :99 and set DISPLAY=:99'; exit 1 }

$game = Join-Path ([System.IO.Path]::GetTempPath()) "material-recipes-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
New-Item -ItemType Directory $game | Out-Null
try {
    Set-Content -LiteralPath (Join-Path $game 'project.godot') -Value @('config_version=5', '', '[application]', '', 'config/name="Material recipes"', '',
        '[display]', '', 'window/size/viewport_width=1280', 'window/size/viewport_height=720', 'window/vsync/vsync_mode=0', '',
        '[rendering]', '', 'renderer/rendering_method="gl_compatibility"', 'renderer/rendering_method.mobile="gl_compatibility"')
    $text = Get-Content -LiteralPath (Join-Path $root '.agents/skills/materials/recipes.md') -Raw
    $names = [System.Collections.Generic.List[string]]::new()
    foreach ($m in [regex]::Matches($text, '(?ms)^## (?<name>[^\r\n]+)\r?\n(?:(?!^## ).)*?^```glsl\r?\n(?<code>.*?)^```')) {
        $names.Add($m.Groups['name'].Value)
        Set-Content -LiteralPath (Join-Path $game "recipe_$($names.Count).gdshader") -Value $m.Groups['code'].Value -NoNewline
    }
    Assert-True ($names.Count -ge 7) "recipes.md has a shader per recipe ($($names.Count))"
    Set-Content -LiteralPath (Join-Path $game 'recipes.gd') -Value @'
extends SceneTree

const WARMUP := 20
const FRAMES := 90

func _init() -> void:
	_run.call_deferred()

func _noise(seed_value: int, frequency: float) -> Image:
	var noise := FastNoiseLite.new()
	noise.seed = seed_value
	noise.frequency = frequency
	var image := noise.get_seamless_image(512, 512)
	image.convert(Image.FORMAT_RGBA8)
	return image

func _texture(image: Image) -> ImageTexture:
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)

func _measure() -> Dictionary:
	for i in WARMUP:
		await process_frame
	var start := Time.get_ticks_usec()
	for i in FRAMES:
		await process_frame
	var ms := (Time.get_ticks_usec() - start) / 1000.0 / FRAMES
	var picture := root.get_texture().get_image()
	var total := 0.0
	var count := 0
	for y in range(0, picture.get_height(), 16):
		for x in range(0, picture.get_width(), 16):
			total += picture.get_pixel(x, y).get_luminance()
			count += 1
	return { "ms": ms, "luma": total / count }

func _run() -> void:
	Engine.max_fps = 0
	var world := Node3D.new()
	root.add_child(world)
	var camera := Camera3D.new()
	camera.position = Vector3(0, 2, 0)
	camera.rotation_degrees = Vector3(-60, 0, 0)
	world.add_child(camera)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	world.add_child(sun)
	var environment := WorldEnvironment.new()
	environment.environment = Environment.new()
	# A sky, so metals have something to reflect.
	environment.environment.background_mode = Environment.BG_SKY
	environment.environment.sky = Sky.new()
	environment.environment.sky.sky_material = ProceduralSkyMaterial.new()
	world.add_child(environment)
	var plane := MeshInstance3D.new()
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(60, 60)
	plane.mesh = mesh
	world.add_child(plane)
	await process_frame

	var colour := _noise(1, 0.02)
	for y in colour.get_height():
		for x in colour.get_width():
			var v := colour.get_pixel(x, y).r
			colour.set_pixel(x, y, Color(0.35 + 0.3 * v, 0.3 + 0.25 * v, 0.25 + 0.2 * v))
	var albedo := _texture(colour)
	var bumps := _noise(2, 0.05)
	bumps.bump_map_to_normal_map(4.0)
	var normal := _texture(bumps)
	var mask := _texture(_noise(3, 0.01))

	var results := []
	var base := StandardMaterial3D.new()
	base.albedo_texture = albedo
	base.normal_enabled = true
	base.normal_texture = normal
	base.roughness_texture = mask
	plane.material_override = base
	var baseline := await _measure()
	results.append({ "name": "StandardMaterial3D", "ms": baseline.ms, "luma": baseline.luma })
	var index := 1
	while FileAccess.file_exists("res://recipe_%d.gdshader" % index):
		var material := ShaderMaterial.new()
		material.shader = load("res://recipe_%d.gdshader" % index)
		for uniform in material.shader.get_shader_uniform_list():
			if uniform.type != TYPE_OBJECT:
				continue
			var name: String = uniform.name
			if name.contains("normal"):
				material.set_shader_parameter(name, normal)
			elif name.contains("albedo"):
				material.set_shader_parameter(name, albedo)
			else:
				material.set_shader_parameter(name, mask)
		if material.shader.get_shader_uniform_list().any(func(u): return u.name == "wetness"):
			material.set_shader_parameter("wetness", 1.0)
		plane.material_override = material
		var result := await _measure()
		results.append({ "name": "recipe_%d" % index, "ms": result.ms, "luma": result.luma })
		index += 1
	print("RECIPES " + JSON.stringify(results))
	quit()
'@
    if (-not $env:GODOT_BIN -or -not (Test-Path -LiteralPath $env:GODOT_BIN)) {
        $null = & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') setup -Json -Quiet -Project (Join-Path $root 'examples/gdscript') 2>$null
        $env:GODOT_BIN = @(Get-ChildItem -LiteralPath $(if ($env:GODOT_TOOLS_DIR) { $env:GODOT_TOOLS_DIR } else { Join-Path $HOME '.hyperdot' }) -Recurse -File |
            Where-Object { $_.Name -match '^Godot_v[\d.]+-stable(_mono)?_(linux\.x86_64|linux\.arm64|win64\.exe)$' } | Sort-Object { $_.Name -match '_mono' } |
            Select-Object -First 1 | ForEach-Object FullName) | Select-Object -First 1
    }
    $godot = $env:GODOT_BIN
    & $godot --path $game --import --headless *> $null
    $out = @(& $godot --path $game --rendering-driver opengl3 --audio-driver Dummy --resolution 1280x720 -s res://recipes.gd 2>&1 | ForEach-Object { "$_" })
    $code = $LASTEXITCODE
    $errors = @($out | Where-Object { $_ -match 'SHADER ERROR|^ERROR:|SCRIPT ERROR' })
    Assert-True ($code -eq 0 -and $errors.Count -eq 0) "the recipes draw without errors (exit $code$(if ($errors.Count) { ': ' + ($errors | Select-Object -First 5) -join ' | ' }))"
    $line = @($out | Where-Object { $_.StartsWith('RECIPES ') })
    if ($line.Count -eq 0) { Assert-True $false "the scene reported its frame times ($(($out | Select-Object -Last 10) -join ' | '))" }
    else {
        $rows = @($line[0].Substring(8) | ConvertFrom-Json)
        Assert-True ($rows.Count -eq $names.Count + 1) "every recipe was drawn ($($rows.Count - 1) of $($names.Count))"
        $baseMs = [double]$rows[0].ms
        foreach ($row in @($rows | Select-Object -Skip 1)) {
            $n = [int]$row.name.Substring(7)
            $ratio = [double]$row.ms / $baseMs
            $label = "$($names[$n - 1]): $([math]::Round([double]$row.ms, 2)) ms, $($ratio.ToString('0.0', [cultureinfo]::InvariantCulture))x the baseline, mean luminance $([math]::Round([double]$row.luma, 2))"
            Assert-True ([double]$row.luma -gt 0.03 -and [double]$row.luma -lt 0.97 -and $ratio -lt 4) $label
        }
        Write-Host "baseline StandardMaterial3D: $([math]::Round($baseMs, 2)) ms a frame"
    }
} finally {
    Remove-Item -Recurse -Force -LiteralPath $game -ErrorAction SilentlyContinue
}
if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed"; exit 1 }
Write-Host 'material recipes: all draw'
exit 0
