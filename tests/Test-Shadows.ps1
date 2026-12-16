#!/usr/bin/env pwsh
# The lighting skill's shadow, AO and reflection advice drawn, not only described (#408), under Forward+ and Mobile (Vulkan)
# and Compatibility (OpenGL):
#   - shadow acne and peter-panning: a 1 m box on a plane under a low (10 degree) and a mid (45 degree) sun, with the bias
#     at 0, at Godot's defaults, raised to 2.0 and with the normal bias raised to 15. Each picture is compared with the
#     same view with shadows off, pixel by pixel, against where the box's shadow falls geometrically.
#   - which screen-space effects each renderer draws: SSAO, SSR and SSIL switched on one at a time.
#   - the kit's planar reflection template (ci/godot/templates/reflection): the mirror image of a red and a green box is
#     where the reflection of each should be, on the correct side.
# It prints frame times for a ReflectionProbe updated once and every frame, and for the planar reflection; on Mesa's
# software renderer those are CPU numbers, not a GPU's, so only what is drawn is checked. Contact shadows are not here:
# on lavapipe they fail to build their compute pipeline (docs/roadmap.md).
# Needs Godot (GODOT_BIN, or the kit installs it), a display (DISPLAY=:99 with Xvfb on Linux) and Vulkan (a GPU driver, or
# Mesa's lavapipe: apt-get install mesa-vulkan-drivers).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$failures = @()
function Assert-True([bool]$Condition, [string]$Name) {
    if ($Condition) { Write-Host "ok     $Name" } else { Write-Host "FAIL   $Name"; $script:failures += $Name }
}
if ($IsLinux -and -not $env:DISPLAY) { Write-Host 'FAIL   no display: start Xvfb :99 and set DISPLAY=:99'; exit 1 }

$game = Join-Path ([System.IO.Path]::GetTempPath()) "shadows-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
New-Item -ItemType Directory $game | Out-Null
try {
    Set-Content -LiteralPath (Join-Path $game 'project.godot') -Value @('config_version=5', '', '[application]', '', 'config/name="Shadows"', '',
        '[display]', '', 'window/size/viewport_width=640', 'window/size/viewport_height=360', 'window/vsync/vsync_mode=0')
    foreach ($file in 'planar_reflection.gd', 'planar_reflection.gdshader') {
        Copy-Item -LiteralPath (Join-Path $root "ci/godot/templates/reflection/$file") -Destination $game
    }
    Set-Content -LiteralPath (Join-Path $game 'shadows.gd') -Value @'
extends SceneTree

const BOX := AABB(Vector3(-0.5, 0, -0.5), Vector3(1, 1, 1))
var camera: Camera3D
var world: Node3D

func _init() -> void:
	_run.call_deferred()

func _frames(n: int) -> void:
	for i in n:
		await process_frame

func _picture() -> Image:
	await _frames(10)
	return root.get_texture().get_image()

func _timed(frames: int) -> float:
	await _frames(10)
	var start := Time.get_ticks_usec()
	await _frames(frames)
	return (Time.get_ticks_usec() - start) / 1000.0 / frames

func _box(size: Vector3, at: Vector3, colour: Color, unshaded := false) -> MeshInstance3D:
	var box := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	var material := StandardMaterial3D.new()
	material.albedo_color = colour
	if unshaded:
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mesh.material = material
	box.mesh = mesh
	box.position = at
	world.add_child(box)
	return box

func _plane(size: float, material: Material) -> MeshInstance3D:
	var ground := MeshInstance3D.new()
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(size, size)
	ground.mesh = mesh
	ground.material_override = material
	world.add_child(ground)
	return ground

func _environment(ambient: Color) -> Environment:
	var holder := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.1, 0.1, 0.1)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = ambient
	holder.environment = environment
	world.add_child(holder)
	return environment

func _new_world(from: Vector3, to: Vector3) -> void:
	if world:
		world.free()
	world = Node3D.new()
	root.add_child(world)
	camera = Camera3D.new()
	world.add_child(camera)
	camera.look_at_from_position(from, to)

func _ground(pixel: Vector2) -> Variant:
	var origin := camera.project_ray_origin(pixel)
	var direction := camera.project_ray_normal(pixel)
	if direction.y >= -0.0001:
		return null
	return origin + direction * (-origin.y / direction.y)

# Does the ray from p toward the sun hit the box? (a slab test)
func _shadowed(p: Vector3, to_sun: Vector3) -> bool:
	var near := 0.0
	var far := 1e9
	for axis in 3:
		if absf(to_sun[axis]) < 1e-9:
			if p[axis] < BOX.position[axis] or p[axis] > BOX.end[axis]:
				return false
		else:
			var t1 := (BOX.position[axis] - p[axis]) / to_sun[axis]
			var t2 := (BOX.end[axis] - p[axis]) / to_sun[axis]
			near = maxf(near, minf(t1, t2))
			far = minf(far, maxf(t1, t2))
	return near <= far

# acne: the share of open ground (out of the box's shadow) that the shadow map darkens. cover: the share of the box's
# geometric shadow that is drawn dark. foot: how lit the ground within 0.3 m of the box is inside its shadow (1 = fully lit:
# the shadow has come away from the box, peter-panning).
func _measure(lit: Image, shaded: Image, to_sun: Vector3) -> Dictionary:
	var acne := 0
	var open := 0
	var foot := 0.0
	var feet := 0
	var dark := 0
	var shadow := 0
	for y in range(0, lit.get_height(), 3):
		for x in range(0, lit.get_width(), 3):
			var hit = _ground(Vector2(x, y))
			if hit == null or absf(hit.x) > 30 or absf(hit.z) > 30:
				continue
			var p: Vector3 = hit
			if BOX.grow(0.02).has_point(p + Vector3(0, 0.01, 0)):
				continue
			var before := lit.get_pixel(x, y).get_luminance()
			var now := shaded.get_pixel(x, y).get_luminance()
			if _shadowed(p + Vector3(0, 0.001, 0), to_sun):
				var dx := maxf(maxf(BOX.position.x - p.x, p.x - BOX.end.x), 0.0)
				var dz := maxf(maxf(BOX.position.z - p.z, p.z - BOX.end.z), 0.0)
				if sqrt(dx * dx + dz * dz) < 0.3:
					feet += 1
					foot += now / maxf(before, 0.001)
				shadow += 1
				if now < 0.85 * before:
					dark += 1
			else:
				open += 1
				if now < 0.85 * before:
					acne += 1
	return { "acne": snappedf(float(acne) / maxi(open, 1), 0.001), "foot": snappedf(foot / maxi(feet, 1), 0.01), "cover": snappedf(float(dark) / maxi(shadow, 1), 0.01) }

func _acne() -> Array:
	_new_world(Vector3(4, 3, 4), Vector3.ZERO)
	# Godot's default material: on Mesa 25.2's lavapipe, Mobile loses a shadowed sun's light on a StandardMaterial3D (docs/roadmap.md).
	_plane(60, null)
	_box(Vector3.ONE, Vector3(0, 0.5, 0), Color.WHITE)
	_environment(Color(0.2, 0.2, 0.2))
	var sun := DirectionalLight3D.new()
	world.add_child(sun)
	var rows := []
	for elevation in [10.0, 45.0]:
		sun.rotation_degrees = Vector3(-elevation, -60, 0)
		var to_sun := sun.global_transform.basis.z.normalized()
		sun.shadow_enabled = false
		var lit := await _picture()
		sun.shadow_enabled = true
		for bias in [[0.0, 0.0], [0.1, 2.0], [2.0, 2.0], [0.1, 15.0]]:
			sun.shadow_bias = bias[0]
			sun.shadow_normal_bias = bias[1]
			var row := _measure(lit, await _picture(), to_sun)
			row.merge({ "elevation": elevation, "bias": bias[0], "normal": bias[1] })
			rows.append(row)
	return rows

func _difference(a: Image, b: Image) -> float:
	var total := 0.0
	var count := 0
	for y in range(0, a.get_height(), 2):
		for x in range(0, a.get_width(), 2):
			total += absf(a.get_pixel(x, y).get_luminance() - b.get_pixel(x, y).get_luminance())
			count += 1
	return total / count

# A glossy floor between a wall and a red box, strong enough that each effect changes the picture where it is drawn.
func _effects() -> Dictionary:
	_new_world(Vector3(3, 2, 3), Vector3(0, 0.3, 0))
	var floor := StandardMaterial3D.new()
	floor.albedo_color = Color(0.5, 0.5, 0.5)
	floor.roughness = 0.05
	floor.metallic = 0.6
	_plane(40, floor)
	_box(Vector3.ONE, Vector3(0, 0.5, 0), Color(0.9, 0.1, 0.1))
	_box(Vector3(1, 2, 0.3), Vector3(1.2, 1, -0.6), Color(0.8, 0.8, 0.8))
	var sun := DirectionalLight3D.new()
	sun.shadow_enabled = true
	world.add_child(sun)
	sun.rotation_degrees = Vector3(-35, -60, 0)
	var environment := _environment(Color(0.5, 0.5, 0.5))
	environment.ssao_intensity = 6.0
	environment.ssil_intensity = 4.0
	var before := await _picture()
	var result := {}
	for effect in ["ssao", "ssr", "ssil"]:
		environment.set(effect + "_enabled", true)
		result[effect] = snappedf(_difference(before, await _picture()), 0.00001)
		environment.set(effect + "_enabled", false)
	# A ReflectionProbe rendered once, then every frame: the cost of UPDATE_ALWAYS (six views a frame).
	var none := await _timed(30)
	var probe := ReflectionProbe.new()
	probe.size = Vector3(8, 4, 8)
	probe.position = Vector3(0, 1, 0)
	world.add_child(probe)
	var once := await _timed(30)
	probe.update_mode = ReflectionProbe.UPDATE_ALWAYS
	var always := await _timed(30)
	result["probe_ms"] = { "none": snappedf(none, 0.01), "once": snappedf(once, 0.01), "always": snappedf(always, 0.01) }
	return result

# The template mirrors the floor exactly (reflectivity 1, no Fresnel): the floor pixel where the red box's mirror image falls
# is red, and the green box, to the red one's left, is reflected on the left.
func _planar() -> Dictionary:
	_new_world(Vector3(2, 2, 4), Vector3(-0.5, 0, 0))
	var material := ShaderMaterial.new()
	material.shader = load("res://planar_reflection.gdshader")
	material.set_shader_parameter("reflectivity", 1.0)
	material.set_shader_parameter("fresnel_strength", 0.0)
	var floor := _plane(20, material)
	floor.layers = 2
	var red_box := _box(Vector3.ONE, Vector3(-1, 1.5, 0), Color(0.9, 0.1, 0.1), true)
	_box(Vector3(0.6, 0.6, 0.6), Vector3(-3, 1.2, 0), Color(0.1, 0.9, 0.1), true)
	var sun := DirectionalLight3D.new()
	world.add_child(sun)
	sun.rotation_degrees = Vector3(-50, 30, 0)
	var none := await _timed(30)
	var reflection: Node3D = load("res://planar_reflection.gd").new()
	reflection.main_camera = camera
	reflection.mirror = floor
	world.add_child(reflection)
	var with := await _timed(30)
	var picture := await _picture()
	var red := picture.get_pixelv(Vector2i(camera.unproject_position(Vector3(-1, -1.5, 0))))
	var green := picture.get_pixelv(Vector2i(camera.unproject_position(Vector3(-3, -1.2, 0))))
	var open := picture.get_pixelv(Vector2i(camera.unproject_position(Vector3(1.5, 0, 1.5))))
	# The camera mirrored in y = 0.5, as tests/reflection-fixture-cs checks the C# twin: the same numbers both ways.
	var script: GDScript = load("res://planar_reflection.gd")
	var view := Transform3D(Basis.IDENTITY, Vector3(2, 2, 4)).looking_at(Vector3(-0.5, 0, 0), Vector3.UP)
	var mirrored: Transform3D = script.reflect(view, 0.5)
	var forward := -view.basis.z
	var twice: Transform3D = script.reflect(mirrored, 0.5)
	var reflect_ok: bool = mirrored.origin.distance_to(Vector3(2, -1, 4)) < 1e-4 and (-mirrored.basis.z).distance_to(Vector3(forward.x, -forward.y, forward.z)) < 1e-4 \
		and absf(mirrored.basis.determinant() - 1.0) < 1e-3 and twice.origin.distance_to(view.origin) < 1e-4 and twice.basis.x.distance_to(view.basis.x) < 1e-4
	# Under a graded Environment the mirror draws linear and without glow: the main camera grades the reflection once.
	var graded := _environment(Color(0.2, 0.2, 0.2))
	graded.tonemap_mode = Environment.TONE_MAPPER_ACES
	graded.glow_enabled = true
	await _frames(2)
	var own: Environment = reflection.mirror_camera.environment
	var graded_once: bool = own != null and own != graded and own.tonemap_mode == Environment.TONE_MAPPER_LINEAR and not own.glow_enabled
	# Exposure on the WorldEnvironment (as the lighting skill advises) applies once too. Exposure scales lighting, so the
	# box is lit for this: halving the exposure halves its mirror image in linear light. Exposed in the mirror and again
	# on the floor, it fell to 0.27x under Forward+ and 0.38x under Mobile; Compatibility does not expose the floor's
	# emission, and with a mirror drawn unexposed it stayed at 1x.
	graded.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	graded.glow_enabled = false
	(red_box.mesh.material as StandardMaterial3D).shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
	var at := Vector2i(camera.unproject_position(Vector3(-1, -1.5, 0)))
	var full := (await _picture()).get_pixelv(at).srgb_to_linear()
	var holder: WorldEnvironment = world.find_children("*", "WorldEnvironment", true, false)[0]
	var attributes := CameraAttributesPractical.new()
	attributes.exposure_multiplier = 0.5
	holder.camera_attributes = attributes
	var half := (await _picture()).get_pixelv(at).srgb_to_linear()
	# A change to the Environment at run time (a time of day) reaches the mirror's copy of it.
	graded.background_color = Color(0.0, 0.9, 0.0)
	graded.ambient_light_energy = 0.25
	await _frames(2)
	var copy: Environment = reflection.mirror_camera.environment
	var follows: bool = copy != null and copy.background_color.is_equal_approx(Color(0.0, 0.9, 0.0)) and is_equal_approx(copy.ambient_light_energy, 0.25) \
		and copy.tonemap_mode == Environment.TONE_MAPPER_LINEAR
	return { "reflect": reflect_ok, "graded_once": graded_once, "exposure": [full.r, half.r], "follows": follows, "red": [red.r, red.g, red.b], "green": [green.r, green.g, green.b], "open": [open.r, open.g, open.b], "ms": { "none": snappedf(none, 0.01), "planar": snappedf(with, 0.01) } }

func _run() -> void:
	Engine.max_fps = 0
	var report := { "renderer": RenderingServer.get_current_rendering_method() }
	report["acne"] = await _acne()
	report["effects"] = await _effects()
	report["planar"] = await _planar()
	print("SHADOWS " + JSON.stringify(report))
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
    foreach ($renderer in @(@('forward_plus', 'vulkan'), @('mobile', 'vulkan'), @('gl_compatibility', 'opengl3'))) {
        $name = $renderer[0]
        $out = @(& $godot --path $game --rendering-method $name --rendering-driver $renderer[1] --audio-driver Dummy --resolution 640x360 -s res://shadows.gd 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
        $errors = @($out | Where-Object { $_ -match 'SHADER ERROR|^ERROR:|SCRIPT ERROR' })
        Assert-True ($code -eq 0 -and $errors.Count -eq 0) "$name draws every scene without errors (exit $code$(if ($errors.Count) { ': ' + (($errors | Select-Object -First 5) -join ' | ') }))"
        $line = @($out | Where-Object { $_.StartsWith('SHADOWS ') })
        if ($line.Count -eq 0) { Assert-True $false "$name reported its pictures ($(($out | Select-Object -Last 8) -join ' | '))"; continue }
        $run = $line[0].Substring(8) | ConvertFrom-Json
        if ($run.renderer -ne $name) {
            Assert-True $false "Godot ran $($run.renderer), not ${name}: no Vulkan here? (Linux: apt-get install mesa-vulkan-drivers)"
            continue
        }
        $vulkan = $name -ne 'gl_compatibility'

        # Bias: none gives acne, the defaults none; a large bias lifts the shadow off its caster, a large normal bias thins it.
        foreach ($row in @($run.acne)) {
            Write-Host ("       {0,-16} sun {1,2} deg  bias {2,3} normal {3,4}  acne {4,5:0.000}  cover {5,4:0.00}  foot {6,4:0.00}" -f $name, $row.elevation, $row.bias, $row.normal, [double]$row.acne, [double]$row.cover, [double]$row.foot)
        }
        foreach ($elevation in 10, 45) {
            $rows = @($run.acne | Where-Object { [double]$_.elevation -eq $elevation })
            $zero = $rows | Where-Object { [double]$_.bias -eq 0 -and [double]$_.normal -eq 0 } | Select-Object -First 1
            $defaults = $rows | Where-Object { [double]$_.bias -eq 0.1 -and [double]$_.normal -eq 2 } | Select-Object -First 1
            $high = $rows | Where-Object { [double]$_.bias -eq 2 } | Select-Object -First 1
            $normal = $rows | Where-Object { [double]$_.normal -eq 15 } | Select-Object -First 1
            if ($null -eq $zero -or $null -eq $defaults -or $null -eq $high -or $null -eq $normal) { Assert-True $false "${name}, sun at $elevation deg: every bias was measured ($($rows.Count) of 4 rows)"; continue }
            Assert-True ([double]$zero.acne -gt 0.05) "${name}, sun at $elevation deg: no bias gives shadow acne ($([double]$zero.acne) of the open ground darkened)"
            Assert-True ([double]$defaults.acne -lt 0.01 -and [double]$defaults.cover -gt 0.8) "${name}, sun at $elevation deg: Godot's default bias gives no acne ($([double]$defaults.acne)) and a whole shadow (cover $([double]$defaults.cover))"
            Assert-True ([double]$normal.cover -lt [double]$defaults.cover - 0.1) "${name}, sun at $elevation deg: normal bias 15 thins the shadow (cover $([double]$normal.cover) against $([double]$defaults.cover))"
            if ($vulkan) {
                Assert-True ([double]$high.foot -gt 0.9) "${name}, sun at $elevation deg: bias 2 lifts the shadow off the box's foot (peter-panning: foot lit $([double]$high.foot))"
            }
        }
        if (-not $vulkan) {
            $shift = @($run.acne | Where-Object { [double]$_.bias -eq 2 } | ForEach-Object { [double]$_.foot })
            Write-Host "note   Compatibility: bias 2 leaves the foot at $($shift -join ' and ') (its shadow_bias moves the shadow little; the normal bias does the work)"
        }

        # What each renderer draws: Forward+ all three, Mobile none, Compatibility SSAO only.
        $fx = $run.effects
        $expected = switch ($name) {
            'forward_plus' { @{ ssao = $true; ssr = $true; ssil = $true } }
            'mobile' { @{ ssao = $false; ssr = $false; ssil = $false } }
            default { @{ ssao = $true; ssr = $false; ssil = $false } }
        }
        foreach ($effect in 'ssao', 'ssr', 'ssil') {
            $change = [double]$fx.$effect
            if ($expected[$effect]) {
                Assert-True ($change -gt 0.0003) "${name}: $($effect.ToUpperInvariant()) changes the picture ($change)"
            } else {
                Assert-True ($change -lt 0.00005) "${name}: $($effect.ToUpperInvariant()) draws nothing ($change)"
            }
        }
        # Godot names the effects a renderer does not draw, once each, as warnings.
        foreach ($effect in 'ssao', 'ssr', 'ssil') {
            $label = @{ ssao = 'SSAO'; ssr = 'SSR'; ssil = 'SSIL' }[$effect]
            $warned = @($out | Where-Object { $_ -match "^WARNING: .*\($label\) .*only available" }).Count -gt 0
            Assert-True ($warned -ne $expected[$effect]) "${name}: Godot $(if ($warned) { 'warns' } else { 'does not warn' }) that $label is not drawn"
        }
        $probe = $fx.probe_ms
        Write-Host ("       {0,-16} ReflectionProbe: none {1:0.00} ms, update once {2:0.00} ms, every frame {3:0.00} ms ({4:0.0}x)" -f $name, [double]$probe.none, [double]$probe.once, [double]$probe.always, ([double]$probe.always / [double]$probe.none))

        # The planar reflection: red under the red box, green under the green one, the open floor neither.
        $planar = $run.planar
        $red = @($planar.red | ForEach-Object { [double]$_ })
        $green = @($planar.green | ForEach-Object { [double]$_ })
        Write-Host ("       {0,-16} planar reflection: red image {1}, green image {2}, open floor {3}; {4:0.00} ms a frame against {5:0.00} ms without" -f $name, ($red -join ','), ($green -join ','), (@($planar.open) -join ','), [double]$planar.ms.planar, [double]$planar.ms.none)
        Assert-True ($red[0] -gt 0.6 -and $red[1] -lt 0.3 -and $red[2] -lt 0.3) "${name}: the planar reflection draws the red box's mirror image under it"
        Assert-True ([bool]$planar.graded_once) "${name}: under a graded Environment the mirrored camera draws linear and without glow (the main camera grades the reflection once)"
        $exposure = @($planar.exposure | ForEach-Object { [double]$_ })
        $ratio = if ($exposure[0] -gt 0.005) { $exposure[1] / $exposure[0] } else { 0 }
        Assert-True ($exposure[0] -gt 0.005 -and $exposure[0] -lt 0.95 -and [math]::Abs($ratio - 0.5) -lt 0.08) "${name}: exposure 0.5 on the WorldEnvironment halves the lit box's mirror image, not quarters it (linear red $([math]::Round($exposure[0], 4)) then $([math]::Round($exposure[1], 4)): $([math]::Round($ratio, 2))x)"
        Assert-True ([bool]$planar.follows) "${name}: a change to the Environment at run time reaches the mirror's copy of it, still without the grade"
        Assert-True ([bool]$planar.reflect) "${name}: reflect() mirrors the camera in the plane as the C# twin's test expects (place, forward, a right-handed basis, twice gives it back)"
        Assert-True ($green[1] -gt 0.6 -and $green[0] -lt 0.3 -and $green[2] -lt 0.3) "${name}: the planar reflection draws the green box on the correct side (not mirrored left to right)"
    }
} finally {
    Remove-Item -Recurse -Force -LiteralPath $game -ErrorAction SilentlyContinue
}
if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed"; exit 1 }
Write-Host 'shadows: bias, screen-space effects and the planar reflection draw as the skill says'
exit 0
