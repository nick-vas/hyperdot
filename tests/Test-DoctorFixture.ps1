#!/usr/bin/env pwsh
# Self-test of doctor's scene and script checks on tests/doctor-fixture, each way: OccluderInstance3D nodes with occlusion
# culling off (level.tscn), files with the same content (coin.svg and coin_old.svg), and physics bodies moved in
# _physics_process / _PhysicsProcess with physics interpolation off (player.gd, Crate.cs; sleeper.gd only reads its
# position). Copies of the fixture then turn each setting on, cap the frame rate at the tick rate in project.godot or in
# code, or cap it elsewhere, and the warnings go or stay. No Godot needed (doctor reads files only).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$fixture = Join-Path $PSScriptRoot 'doctor-fixture'
$work = Join-Path ([System.IO.Path]::GetTempPath()) "doctor-fixture-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
function Get-DoctorChecks([string]$Project) {
    $out = & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') doctor -Json -Project $Project 2>$null
    return @((($out -join "`n") | ConvertFrom-Json).checks | ForEach-Object { "$($_.status) $($_.message)" })
}
# A copy of the fixture with project.godot changed by $Edit and, optionally, a script added.
function New-FixtureCopy([string]$Name, [scriptblock]$Edit, [string]$Script = '') {
    $copy = Join-Path $work $Name
    Copy-Item -Recurse $fixture $copy
    $godot = Join-Path $copy 'project.godot'
    Set-Content -LiteralPath $godot (& $Edit (Get-Content -LiteralPath $godot -Raw)) -NoNewline
    if ($Script) { Set-Content -LiteralPath (Join-Path $copy 'frame_cap.gd') $Script }
    return $copy
}
$physics = '^WARN Physics bodies moved in _physics_process with physics/common/physics_interpolation off'

try {
    New-Item -ItemType Directory $work | Out-Null
    $checks = Get-DoctorChecks $fixture
    Assert-True ([bool]($checks -match '^WARN OccluderInstance3D nodes cull nothing, since rendering/occlusion_culling/use_occlusion_culling is off: res://level\.tscn$')) 'occluders with occlusion culling off warn'
    Assert-True ([bool]($checks -match '^WARN Files with the same content, each imported and shipped on its own: coin\.svg = coin_old\.svg$')) 'files with the same content warn'
    Assert-True ([bool]($checks -match "$physics.*: res://player\.gd, res://Crate\.cs$")) "a CharacterBody2D (GDScript) and a RigidBody3D (C#) moved per tick warn: $($checks -match 'Physics')"
    Assert-True (-not ($checks -match 'sleeper\.gd')) 'a body that only reads its position is not reported'

    # Each setting on, and one of the copies gone: no warning.
    $on = New-FixtureCopy 'on' { param($t) "$t`n[physics]`n`ncommon/physics_interpolation=true`n`n[rendering]`n`nocclusion_culling/use_occlusion_culling=true`n" }
    Remove-Item -LiteralPath (Join-Path $on 'coin_old.svg')
    $checks = Get-DoctorChecks $on
    Assert-True (-not ($checks -match 'OccluderInstance3D|same content|Physics bodies')) "with occlusion culling and physics interpolation on and one copy left, nothing: $($checks -match 'Occluder|same content|Physics')"

    # The frame rate capped at the tick rate in project.godot, or in code with a number or the tick rate itself: quiet.
    $capped = New-FixtureCopy 'capped' { param($t) $t -replace '(?m)^\[application\]\s*$', "[application]`n`nrun/max_fps=60" }
    Assert-True (-not ((Get-DoctorChecks $capped) -match $physics)) 'application/run/max_fps at the tick rate keeps it quiet'
    $ticks = New-FixtureCopy 'ticks' { param($t) "$t`n[physics]`n`ncommon/physics_ticks_per_second=120`n" } "extends Node`n`nfunc _ready() -> void:`n`tEngine.max_fps = 120`n"
    Assert-True (-not ((Get-DoctorChecks $ticks) -match $physics)) 'Engine.max_fps in code at a 120 Hz tick rate keeps it quiet'
    $named = New-FixtureCopy 'named' { param($t) $t } "extends Node`n`nfunc _ready() -> void:`n`tEngine.max_fps = Engine.physics_ticks_per_second`n"
    Assert-True (-not ((Get-DoctorChecks $named) -match $physics)) 'Engine.max_fps set from the tick rate keeps it quiet'
    # Capped at another rate: still judders, still warns.
    $other = New-FixtureCopy 'other' { param($t) $t } "extends Node`n`nfunc _ready() -> void:`n`tEngine.max_fps = 144`n"
    Assert-True ([bool]((Get-DoctorChecks $other) -match $physics)) 'Engine.max_fps at another rate still warns'

    # Input actions: the mouse wheel has no gamepad equivalent to ask for; a key-only action is still named.
    $inputCopy = New-FixtureCopy 'input' { param($t) $t -replace '(?m)^\[input\]\s*$', "[input]`n`nzoom_in={`n`"deadzone`": 0.5,`n`"events`": [Object(InputEventMouseButton,`"resource_local_to_scene`":false,`"button_index`":4,`"pressed`":true,`"canceled`":false)]`n}`nfire={`n`"deadzone`": 0.5,`n`"events`": [Object(InputEventKey,`"resource_local_to_scene`":false,`"physical_keycode`":32,`"echo`":false)]`n}`nclick_fire={`n`"deadzone`": 0.5,`n`"events`": [Object(InputEventMouseButton,`"resource_local_to_scene`":false,`"button_index`":1,`"pressed`":true,`"canceled`":false)]`n}" }
    $pad = @((Get-DoctorChecks $inputCopy) -match '^WARN Input actions with no gamepad binding')
    Assert-True ($pad.Count -eq 1 -and $pad[0] -match 'fire' -and $pad[0] -match 'click_fire' -and $pad[0] -notmatch 'zoom_in') "a wheel-only action is not asked for a gamepad binding: $pad"
    # Godot 4.8 writes each event over several lines with a space after each colon ("button_index": 1): a click action is
    # still asked for a gamepad binding, the wheel still is not.
    $input48 = New-FixtureCopy 'input48' { param($t) $t -replace '(?m)^\[input\]\s*$', "[input]`n`nzoom_in={`n`"deadzone`": 0.5,`n`"events`": [Object(InputEventMouseButton,`n`"resource_local_to_scene`": false,`n`"button_index`": 4,`n`"pressed`": true,`n`"canceled`": false`n)]`n}`nclick_fire={`n`"deadzone`": 0.5,`n`"events`": [Object(InputEventMouseButton,`n`"resource_local_to_scene`": false,`n`"button_index`": 1,`n`"pressed`": true,`n`"canceled`": false`n)]`n}" }
    $pad48 = @((Get-DoctorChecks $input48) -match '^WARN Input actions with no gamepad binding')
    Assert-True ($pad48.Count -eq 1 -and $pad48[0] -match 'click_fire' -and $pad48[0] -notmatch 'zoom_in') "in Godot 4.8's multi-line format a click action is asked for a gamepad binding, the wheel is not: $pad48"

    # Lighting (#407): an unbaked LightmapGI, a temperature with physical light units off, VoxelGI under Compatibility and
    # an area light's shadows there; then units on with and without CameraAttributes, and Forward+ drawing VoxelGI.
    $litScene = "[gd_scene format=3]`n`n[node name=`"Level`" type=`"Node3D`"]`n`n[node name=`"Lightmap`" type=`"LightmapGI`" parent=`".`"]`nquality = 2`n`n[node name=`"Lamp`" type=`"OmniLight3D`" parent=`".`"]`nlight_temperature = 2700.0`n`n[node name=`"Voxels`" type=`"VoxelGI`" parent=`".`"]`n`n[node name=`"Panel`" type=`"AreaLight3D`" parent=`".`"]`nshadow_enabled = true`n"
    $compat = New-FixtureCopy 'compat' { param($t) "$t`n[rendering]`n`nrenderer/rendering_method=`"gl_compatibility`"`n" }
    Set-Content -LiteralPath (Join-Path $compat 'lit.tscn') $litScene -NoNewline
    $lit = @(Get-DoctorChecks $compat)
    Assert-True ([bool]($lit -match '^INFO LightmapGI with no baked lightmap.*res://lit\.tscn:5 Lightmap$')) "an unbaked LightmapGI is noted with its line: $($lit -match 'LightmapGI')"
    Assert-True ([bool]($lit -match '^WARN Physical light units are off, so these do nothing.*res://lit\.tscn:8 Lamp light_temperature$')) "a temperature with physical units off warns: $($lit -match 'units')"
    Assert-True ([bool]($lit -match '^WARN VoxelGI, SDFGI, SSIL, SSR, contact shadows and volumetric fog \(FogVolume too\) are Forward\+ only, but the project draws with Compatibility: .*VoxelGI Voxels$')) "VoxelGI under Compatibility warns: $($lit -match 'Forward\+ only')"
    Assert-True ([bool]($lit -match '^INFO Compatibility \(the project\) does not draw light projectors.*Panel AreaLight3D shadows$')) "an area light's shadows under Compatibility are noted: $($lit -match 'does not draw light')"
    $units = New-FixtureCopy 'units' { param($t) "$t`n[rendering]`n`nlights_and_shadows/use_physical_light_units=true`n" }
    Set-Content -LiteralPath (Join-Path $units 'lit.tscn') $litScene -NoNewline
    $unitChecks = @(Get-DoctorChecks $units)
    Assert-True (-not ($unitChecks -match 'Physical light units are off|Forward\+ only|does not draw light') -and [bool]($unitChecks -match '^WARN Physical light units are on, but no scene or resource has CameraAttributes')) "units on under Forward+: no units, renderer or Compatibility finding, but the missing exposure warns: $($unitChecks -match 'light|renderer')"
    Set-Content -LiteralPath (Join-Path $units 'camera.tres') "[gd_resource type=`"CameraAttributesPhysical`" format=3]`n`n[resource]`nexposure_aperture = 16.0`n" -NoNewline
    Assert-True (-not ((Get-DoctorChecks $units) -match 'CameraAttributes')) 'a CameraAttributesPhysical resource quiets the exposure warning'
    # A Forward+ project exported to Android and the Web draws with Mobile and Compatibility there (Godot's defaults).
    Set-Content -LiteralPath (Join-Path $units 'export_presets.cfg') "[preset.0]`n`nname=`"Android`"`nplatform=`"Android`"`n`n[preset.1]`n`nname=`"Web`"`nplatform=`"Web`"`n" -NoNewline
    $exported = @(Get-DoctorChecks $units)
    Assert-True ([bool]($exported -match '^WARN VoxelGI, SDFGI, SSIL, SSR, contact shadows and volumetric fog \(FogVolume too\) are Forward\+ only, but the Android preset draws with Mobile and the Web preset draws with Compatibility: ') -and [bool]($exported -match '^INFO Compatibility \(the Web preset\) does not draw light projectors')) "a Forward+ game's Android and Web presets are named: $($exported -match 'Forward\+ only|does not draw light')"

    # Shadows, AO and reflections (#408): two probes updated every frame in one scene, SSAO and SSR for a Mobile build, and
    # contact shadows. One Always probe in another scene is fine.
    $probes = New-FixtureCopy 'probes' { param($t) "$t`n[rendering]`n`nrenderer/rendering_method=`"mobile`"`nlights_and_shadows/contact_shadow/enabled=true`n" }
    $probeScene = "[gd_scene load_steps=2 format=3]`n`n[sub_resource type=`"Environment`" id=`"Env`"]`nssao_enabled = true`nssr_enabled = true`n`n[node name=`"Level`" type=`"Node3D`"]`n`n[node name=`"Sky`" type=`"WorldEnvironment`" parent=`".`"]`nenvironment = SubResource(`"Env`")`n`n[node name=`"Car`" type=`"ReflectionProbe`" parent=`".`"]`nupdate_mode = 1`n`n[node name=`"Hall`" type=`"ReflectionProbe`" parent=`".`"]`nupdate_mode = 1`n"
    Set-Content -LiteralPath (Join-Path $probes 'garage.tscn') $probeScene -NoNewline
    Set-Content -LiteralPath (Join-Path $probes 'street.tscn') "[gd_scene format=3]`n`n[node name=`"Street`" type=`"Node3D`"]`n`n[node name=`"Car`" type=`"ReflectionProbe`" parent=`".`"]`nupdate_mode = 1`n" -NoNewline
    $shade = @(Get-DoctorChecks $probes)
    $always = @($shade -match '^WARN More than one ReflectionProbe in a scene file updates every frame')
    Assert-True ($always.Count -eq 1 -and $always[0] -match 'res://garage\.tscn:\d+ Car; res://garage\.tscn:\d+ Hall$') "two Always probes in one scene warn, one in another scene does not: $always"
    Assert-True ([bool]($shade -match '^WARN VoxelGI, SDFGI, SSIL, SSR, contact shadows and volumetric fog \(FogVolume too\) are Forward\+ only, but the project draws with Mobile: project\.godot contact shadows; res://garage\.tscn:\d+ Environment ssr_enabled$')) "SSR and contact shadows under Mobile warn: $($shade -match 'Forward\+ only')"
    Assert-True ([bool]($shade -match '^INFO Mobile \(the project\) does not draw SSAO: res://garage\.tscn:\d+ Environment ssao_enabled$')) "SSAO under Mobile is noted: $($shade -match 'SSAO')"

    # Atmosphere (#411): volumetric fog and a FogVolume under Mobile warn; depth and height fog draw everywhere and do not;
    # the same scene under Forward+ is quiet.
    $fogScene = "[gd_scene load_steps=3 format=3]`n`n[sub_resource type=`"Environment`" id=`"Env`"]`nfog_enabled = true`nfog_height_density = 0.2`nvolumetric_fog_enabled = true`n`n[sub_resource type=`"FogMaterial`" id=`"Mist`"]`n`n[node name=`"Valley`" type=`"Node3D`"]`n`n[node name=`"Sky`" type=`"WorldEnvironment`" parent=`".`"]`nenvironment = SubResource(`"Env`")`n`n[node name=`"Mist`" type=`"FogVolume`" parent=`".`"]`nmaterial = SubResource(`"Mist`")`n"
    $fogMobile = New-FixtureCopy 'fog-mobile' { param($t) "$t`n[rendering]`n`nrenderer/rendering_method=`"mobile`"`n" }
    Set-Content -LiteralPath (Join-Path $fogMobile 'valley.tscn') $fogScene -NoNewline
    $fogWarn = @(@(Get-DoctorChecks $fogMobile) -match 'are Forward\+ only')
    Assert-True ($fogWarn.Count -eq 1 -and $fogWarn[0] -match 'but the project draws with Mobile: res://valley\.tscn:\d+ Environment volumetric_fog_enabled; res://valley\.tscn:\d+ FogVolume Mist$' -and $fogWarn[0] -notmatch 'Environment fog_enabled|fog_height') "volumetric fog and a FogVolume under Mobile warn, depth and height fog do not: $fogWarn"
    $fogForward = New-FixtureCopy 'fog-forward' { param($t) $t }
    Set-Content -LiteralPath (Join-Path $fogForward 'valley.tscn') $fogScene -NoNewline
    Assert-True (-not (@(Get-DoctorChecks $fogForward) -match 'are Forward\+ only')) 'volumetric fog and a FogVolume under Forward+ are fine'
    # Post-processing (#414): TAA and FSR 2.2 in a Forward+ project are fine, and warn once it exports to Android and the
    # Web; FXAA, a CameraAttributesPractical with far blur and glow are noted for the Web (Compatibility) only.
    $post = New-FixtureCopy 'post' { param($t) "$t`n[rendering]`n`nanti_aliasing/quality/use_taa=true`nanti_aliasing/quality/screen_space_aa=1`nscaling_3d/mode=2`n" }
    Set-Content -LiteralPath (Join-Path $post 'view.tscn') "[gd_scene load_steps=3 format=3]`n`n[sub_resource type=`"Environment`" id=`"Env`"]`nglow_enabled = true`n`n[sub_resource type=`"CameraAttributesPractical`" id=`"Lens`"]`ndof_blur_far_enabled = true`n`n[node name=`"View`" type=`"Node3D`"]`n`n[node name=`"Sky`" type=`"WorldEnvironment`" parent=`".`"]`nenvironment = SubResource(`"Env`")`ncamera_attributes = SubResource(`"Lens`")`n" -NoNewline
    $forwardPost = @(Get-DoctorChecks $post)
    Assert-True (-not ($forwardPost -match 'TAA and FSR|draws no FXAA')) "TAA, FSR, FXAA, depth of field and glow under Forward+ alone are fine: $($forwardPost -match 'TAA|FXAA')"
    Set-Content -LiteralPath (Join-Path $post 'export_presets.cfg') "[preset.0]`n`nname=`"Android`"`nplatform=`"Android`"`n`n[preset.1]`n`nname=`"Web`"`nplatform=`"Web`"`n" -NoNewline
    $exportedPost = @(Get-DoctorChecks $post)
    Assert-True ([bool]($exportedPost -match '^WARN TAA and FSR upscaling are Forward\+ only, but the Android preset draws with Mobile and the Web preset draws with Compatibility, which draws without them \(FSR as bilinear\): project\.godot TAA \(anti_aliasing/quality/use_taa\); project\.godot FSR 2\.2 \(scaling_3d/mode\)$')) "TAA and FSR 2.2 warn for the Android and Web presets: $($exportedPost -match 'TAA')"
    $compatPost = @($exportedPost -match '^INFO Compatibility \(the Web preset\) draws no FXAA, SMAA or depth of field')
    $overridden = New-FixtureCopy 'post-overrides' { param($t) "$t`n[rendering]`n`nanti_aliasing/quality/use_taa=true`nanti_aliasing/quality/use_taa.mobile=false`nanti_aliasing/quality/use_taa.web=false`nanti_aliasing/quality/screen_space_aa=1`nanti_aliasing/quality/screen_space_aa.web=0`nscaling_3d/mode=2`nscaling_3d/mode.android=1`nscaling_3d/mode.mobile=0`nscaling_3d/mode.web=0`n" }
    Set-Content -LiteralPath (Join-Path $overridden 'export_presets.cfg') "[preset.0]`n`nname=`"Android`"`nplatform=`"Android`"`n`n[preset.1]`n`nname=`"Web`"`nplatform=`"Web`"`n" -NoNewline
    $overriddenPost = @(Get-DoctorChecks $overridden)
    Assert-True ([bool]($overriddenPost -match '^WARN TAA and FSR upscaling are Forward\+ only, but the Android preset draws with Mobile, which draws without them \(FSR as bilinear\): project\.godot FSR 1\.0 \(scaling_3d/mode\)$') -and -not ($overriddenPost -match 'TAA \(anti_aliasing|Web preset draws with Compatibility, which|draws no FXAA')) "feature-tag overrides (.mobile, .web) turn TAA, FSR and FXAA off for those presets, and .android wins over .mobile: $($overriddenPost -match 'TAA|FXAA')"
    Assert-True ($compatPost.Count -eq 1 -and $compatPost[0] -match 'project\.godot FXAA' -and $compatPost[0] -match 'res://view\.tscn:\d+ Environment glow_enabled \(hardly from lit surfaces\)' -and $compatPost[0] -match 'res://view\.tscn:\d+ CameraAttributesPractical dof_blur_far_enabled') "FXAA, far blur and glow are noted for the Web preset: $compatPost"

    # Set in scripts (#481), as a quality tier does: the reproduction warns once a Web preset draws with Compatibility and names
    # the script's line; false, a comment, a string, a comparison, the script's own variable and an add-on are no uses.
    $web = "[preset.0]`n`nname=`"Web`"`nplatform=`"Web`"`n"
    $tier = New-FixtureCopy 'tier' { param($t) $t }
    Set-Content -LiteralPath (Join-Path $tier 'tiers.gd') "extends Node`n`nfunc _ready() -> void:`n`tget_viewport().world_3d.environment.sdfgi_enabled = true`n" -NoNewline
    Assert-True (-not (@(Get-DoctorChecks $tier) -match 'Forward\+ only')) 'SDFGI turned on in a script is fine while every target draws with Forward+'
    Set-Content -LiteralPath (Join-Path $tier 'export_presets.cfg') $web -NoNewline
    $tierWarn = @(@(Get-DoctorChecks $tier) -match '^WARN .*are Forward\+ only')
    Assert-True ($tierWarn.Count -eq 1 -and $tierWarn[0] -match 'the Web preset draws with Compatibility: res://tiers\.gd:4 sdfgi_enabled$') "SDFGI turned on in a script warns for a Web preset, with its line: $tierWarn"
    Set-Content -LiteralPath (Join-Path $tier 'tiers.gd') "extends Node`n`"`"`"env.ssr_enabled = true`n`"`"`"`nvar ssr_enabled := true  # env.ssr_enabled = true`nfunc low(env: Environment) -> void:`n`tself.ssr_enabled = true`n`tenv.sdfgi_enabled = false`n`tenv.set(`"ssil_enabled`", false)`n`tRenderingServer.environment_set_glow(env.get_rid(), false)`n`tif env.ssr_enabled == true:`n`t`tprint(`"env.ssr_enabled = true`")`n" -NoNewline
    Set-Content -LiteralPath (Join-Path $tier 'Low.cs') "using Godot;`n/* env.SsrEnabled = true; */`npublic partial class Low : Node { void A(Environment env) { env.SsrEnabled = false; env.SdfgiEnabled = false; } } // env.SsrEnabled = true`n" -NoNewline
    New-Item -ItemType Directory (Join-Path $tier 'addons/sky') | Out-Null
    Set-Content -LiteralPath (Join-Path $tier 'addons/sky/sky.gd') "extends Node`nfunc a(env):`n`tenv.sdfgi_enabled = true`n" -NoNewline
    $lowTier = @(Get-DoctorChecks $tier)
    Assert-True (-not ($lowTier -match 'Forward\+ only|its glow takes')) "effects a script turns off, and comments, strings, comparisons, its own variables and add-ons, are no uses: $($lowTier -match 'Forward\+ only|its glow takes')"
    # Every way to turn one on, in both languages.
    Set-Content -LiteralPath (Join-Path $tier 'tiers.gd') "extends Node`nfunc high(env: Environment, on: bool) -> void:`n`tenv.set(`"volumetric_fog_enabled`", true)`n`tenv.ssil_enabled = on`n`tRenderingServer.environment_set_ssr(env.get_rid(), true, 64, 0.1, 0.2, 0.2)`n" -NoNewline
    $ways = @(@(Get-DoctorChecks $tier) -match '^WARN .*are Forward\+ only')
    Assert-True ($ways.Count -eq 1 -and $ways[0] -match 'res://tiers\.gd:3 volumetric_fog_enabled; res://tiers\.gd:4 ssil_enabled; res://tiers\.gd:5 ssr_enabled$') "set(), a value that may be true and the RenderingServer count: $ways"
    Set-Content -LiteralPath (Join-Path $tier 'tiers.gd') "extends Node`nfunc high(view: Viewport) -> void:`n`tview.use_taa = true`n`tview.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR`n" -NoNewline
    Set-Content -LiteralPath (Join-Path $tier 'Low.cs') "using Godot;`npublic partial class High : Node {`n  Environment _env = new() {`n    SdfgiEnabled = true, GlowEnabled = true };`n  void A() {`n    GetViewport().Scaling3DMode = Viewport.Scaling3DModeEnum.Fsr2;`n    GetViewport().ScreenSpaceAA = Viewport.ScreenSpaceAAEnum.Smaa;`n    AddChild(new FogVolume()); } }`n" -NoNewline
    $high = @(Get-DoctorChecks $tier)
    Assert-True ([bool]($high -match '^WARN VoxelGI.*: res://Low\.cs:4 sdfgi_enabled; res://Low\.cs:8 FogVolume$')) "a C# initializer and a node made in code warn: $($high -match '^WARN VoxelGI')"
    Assert-True ([bool]($high -match '^WARN TAA and FSR upscaling.*: res://Low\.cs:6 scaling_3d_mode; res://tiers\.gd:3 use_taa$')) "TAA and FSR set in scripts warn, bilinear scaling does not: $($high -match 'TAA and FSR')"
    Assert-True ([bool]($high -match '^INFO Compatibility \(the Web preset\) draws no FXAA.*: res://Low\.cs:4 glow_enabled; res://Low\.cs:7 screen_space_aa$')) "glow and SMAA set in scripts are noted: $($high -match 'draws no FXAA')"
    # A script that asks for the renderer may already leave it off: a note, no warning.
    Remove-Item -LiteralPath (Join-Path $tier 'Low.cs')
    Set-Content -LiteralPath (Join-Path $tier 'tiers.gd') "extends Node`nfunc high(env: Environment) -> void:`n`tif RenderingServer.get_current_rendering_method() == `"forward_plus`":`n`t`tenv.sdfgi_enabled = true`n" -NoNewline
    $guardedTier = @(Get-DoctorChecks $tier)
    Assert-True (-not ($guardedTier -match '^WARN .*Forward\+ only') -and [bool]($guardedTier -match '^INFO Scripts that ask for the renderer or the platform.*: res://tiers\.gd:4 sdfgi_enabled$')) "a script that asks for the renderer is noted, not warned about: $($guardedTier -match 'Forward\+ only')"
    # The rest on the scan itself, in this process: what counts as a use, at which line, and what does not.
    foreach ($lib in 'Common', 'WorkingTree', 'Doctor') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
    function Assert-Effects([string]$What, [System.Collections.IDictionary]$Files, [string]$Expected, [bool]$Attributes = $false) {
        $game = Join-Path $work "effects-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
        New-Item -ItemType Directory $game | Out-Null
        foreach ($name in $Files.Keys) { [System.IO.File]::WriteAllText((Join-Path $game $name), $Files[$name]) }
        $scan = Get-ScriptRenderEffects $game
        $got = @($scan.Uses | ForEach-Object { "$($_.Item -replace '^res://', '')$(if ($_.Guarded) { ' guarded' })" }) -join '; '
        Assert-True ($got -ceq $Expected -and $scan.Attributes -eq $Attributes) "script effects, ${What}: [$got] attributes $($scan.Attributes)"
    }
    $gd = "extends Node`nfunc a(env):`n"
    Assert-Effects 'the renderer read from the project setting' @{ 'a.gd' = "$gd`tif ProjectSettings.get_setting_with_override(`"rendering/renderer/rendering_method`") == `"forward_plus`":`n`t`tenv.sdfgi_enabled = true" } 'a.gd:4 sdfgi_enabled guarded'
    Assert-Effects 'a C# platform define' @{ 'A.cs' = "class A {`n#if !GODOT_WEB`nvoid B() { env.SsrEnabled = true; }`n#endif`n}" } 'A.cs:3 ssr_enabled guarded'
    Assert-Effects 'a comment that names the renderer asks for nothing' @{ 'a.gd' = "$gd`t# rendering_method`n`tenv.ssr_enabled = true" } 'a.gd:4 ssr_enabled'
    Assert-Effects 'a settings object of the game is no Environment' @{ 's.gd' = "extends Node`nvar ssr_enabled := false`nfunc set_glow_enabled(on): pass`n"; 'm.gd' = "extends Node`nfunc a(on):`n`tGameSettings.ssr_enabled = on`n`tSettings.set_glow_enabled(on)`n`tget_viewport().world_3d.environment.ssr_enabled = GameSettings.ssr_enabled" } 'm.gd:5 ssr_enabled'
    Assert-Effects 'nor is one in C#' @{ 'S.cs' = "class Preset { public bool SsrEnabled { get; set; }`npublic Preset() { SsrEnabled = true; }`nstatic Preset High = new() { SsrEnabled = true };`nEnvironment e = new() { SsrEnabled = true }; }" } 'S.cs:4 ssr_enabled'
    Assert-Effects 'false in brackets, over two lines and in a chain' @{ 'a.gd' = "$gd`tenv.sdfgi_enabled = \`n`t`tfalse`n`tenv.ssr_enabled = (false)`n"; 'A.cs' = 'class A { void B() { env.SsrEnabled = env.SsilEnabled = false; } }' } ''
    Assert-Effects 'line numbers after calls over several lines' @{ 'a.gd' = "$gd`tn.set(`n`t`t`"position`", 1)`n`tenv.ssr_enabled = true`n`tenv.set(`n`t`t`"ssil_enabled`", true)" } 'a.gd:5 ssr_enabled; a.gd:7 ssil_enabled'
    Assert-Effects 'PropertyName and new()' @{ 'A.cs' = "class A { void B() { env.Set(Environment.PropertyName.SdfgiEnabled, true);`nFogVolume f = new(); } }" } 'A.cs:1 sdfgi_enabled; A.cs:2 FogVolume'
    Assert-Effects 'a server call with calls inside' @{ 'a.gd' = "$gd`tRenderingServer.environment_set_ssr(get_env(get_world(0)).get_rid(), true)" } 'a.gd:3 ssr_enabled'
    Assert-Effects 'CameraAttributes in a C# field, made later' @{ 'A.cs' = "class A { CameraAttributesPhysical _a;`nvoid B() { _a = new(); } }" } '' $true
    Assert-Effects 'CameraAttributes only named' @{ 'A.cs' = 'class A { [Export] public CameraAttributesPhysical E { get; set; } }' } ''
    # CameraAttributes made in code are an exposure; the kit's mirror's neutral one is not the player's.
    $codeUnits = New-FixtureCopy 'code-units' { param($t) "$t`n[rendering]`n`nlights_and_shadows/use_physical_light_units=true`n" }
    Copy-Item -LiteralPath (Join-Path $root 'ci/godot/templates/reflection/planar_reflection.gd') -Destination $codeUnits
    Assert-True ([bool](@(Get-DoctorChecks $codeUnits) -match '^WARN Physical light units are on, but no scene or resource has CameraAttributes and no script makes one')) 'physical units with only the mirror''s neutral exposure still warn'
    Set-Content -LiteralPath (Join-Path $codeUnits 'exposure.gd') "extends Camera3D`nfunc _ready() -> void:`n`tattributes = CameraAttributesPhysical.new()`n" -NoNewline
    Assert-True (-not (@(Get-DoctorChecks $codeUnits) -match 'white screen')) 'CameraAttributes made in a script quiet the white-screen warning'

    # Deprecated animation APIs (#415): SkeletonIK3D in a scene, a GDScript and a C# file, and Skeleton3D's pose override
    # and a _process_modification override in each language. A comment that names them, and an add-on's or a test's use,
    # are not reported.
    $before = @(Get-DoctorChecks $fixture)
    Assert-True (-not ($before -match 'SkeletonIK3D|_process_modification|pose override')) "the fixture has no deprecated animation API: $($before -match 'SkeletonIK3D|_process_modification|pose override')"
    $rig = New-FixtureCopy 'rig' { param($t) $t }
    Set-Content -LiteralPath (Join-Path $rig 'hero.tscn') "[gd_scene format=3]`n`n[node name=`"Hero`" type=`"Node3D`"]`n`n[node name=`"Skeleton3D`" type=`"Skeleton3D`" parent=`".`"]`n`n[node name=`"ArmIK`" type=`"SkeletonIK3D`" parent=`"Skeleton3D`"]`n" -NoNewline
    Set-Content -LiteralPath (Join-Path $rig 'reach.gd') "extends Node3D`n`nvar ik: SkeletonIK3D`n" -NoNewline
    Set-Content -LiteralPath (Join-Path $rig 'Grab.cs') "using Godot;`npublic partial class Grab : Node3D { SkeletonIK3D? _ik; }`n" -NoNewline
    Set-Content -LiteralPath (Join-Path $rig 'sway.gd') "extends SkeletonModifier3D`n`nfunc _process_modification() -> void:`n`tpass`n" -NoNewline
    Set-Content -LiteralPath (Join-Path $rig 'Sway.cs') "using Godot;`npublic partial class Sway : SkeletonModifier3D { public override void _ProcessModification() { } }`n" -NoNewline
    Set-Content -LiteralPath (Join-Path $rig 'lean.gd') "extends Node3D`n`nfunc _process(_delta: float) -> void:`n`t`$Skeleton3D.set_bone_global_pose_override(0, Transform3D(), 1.0, true)`n" -NoNewline
    Set-Content -LiteralPath (Join-Path $rig 'Lean.cs') "using Godot;`npublic partial class Lean : Node3D { public override void _Process(double d) => GetNode<Skeleton3D>(`"S`").ClearBonesGlobalPoseOverride(); }`n" -NoNewline
    Set-Content -LiteralPath (Join-Path $rig 'note.gd') "extends Node`n# Not SkeletonIK3D: it is deprecated.`n# func _process_modification():`n# skeleton.set_bone_global_pose_override(0, pose, 1.0)`nvar ik_name := `"SkeletonIK3D`"  # was SkeletonIK3D`nvar hint := 'call set_bone_global_pose_override(0)' # 'quoted'`n" -NoNewline
    Set-Content -LiteralPath (Join-Path $rig 'Note.cs') "using Godot;`npublic partial class Note : Node { string _old = `"SkeletonIK3D`"; } // was SkeletonIK3D, SetBoneGlobalPoseOverride(`n" -NoNewline
    New-Item -ItemType Directory (Join-Path $rig 'addons/old_ik') | Out-Null
    Set-Content -LiteralPath (Join-Path $rig 'addons/old_ik/ik.gd') "extends SkeletonIK3D`n" -NoNewline
    $deprecated = @(Get-DoctorChecks $rig)
    $ikWarn = @($deprecated -match '^WARN SkeletonIK3D is deprecated since Godot 4\.0: ')
    Assert-True ($ikWarn.Count -eq 1 -and $ikWarn[0] -match 'Grab\.cs' -and $ikWarn[0] -match 'hero\.tscn' -and $ikWarn[0] -match 'reach\.gd' -and $ikWarn[0] -notmatch 'note\.gd|Note\.cs|addons') "SkeletonIK3D in a scene, GDScript and C# warns, a comment, a string and an add-on do not: $ikWarn"
    $modWarn = @($deprecated -match '^WARN _process_modification is deprecated since Godot 4\.5: ')
    Assert-True ($modWarn.Count -eq 1 -and $modWarn[0] -match 'Sway\.cs' -and $modWarn[0] -match 'sway\.gd' -and $modWarn[0] -notmatch 'note\.gd') "a _process_modification override in GDScript and C# warns: $modWarn"
    $overrideWarn = @($deprecated -match "^WARN Skeleton3D's global pose override is deprecated since Godot 4\.3: ")
    Assert-True ($overrideWarn.Count -eq 1 -and $overrideWarn[0] -match 'Lean\.cs' -and $overrideWarn[0] -match 'lean\.gd' -and $overrideWarn[0] -notmatch 'note\.gd|Note\.cs') "the pose override in GDScript and C# warns, a comment and a string do not: $overrideWarn"
    Set-Content -LiteralPath (Join-Path $rig 'sway.gd') "extends SkeletonModifier3D`n`nfunc _process_modification_with_delta(delta: float) -> void:`n`tpass`n" -NoNewline
    Remove-Item -LiteralPath (Join-Path $rig 'Sway.cs')
    Assert-True (-not ((Get-DoctorChecks $rig) -match '_process_modification is deprecated')) '_process_modification_with_delta quiets the warning'

    # The shader baker (#419): a Forward+ project's Linux and Android presets with it off are named, one with it on, a
    # dedicated server and a Web preset (neither can bake) are not; an Android preset drawing with Compatibility that turns
    # it on bakes nothing.
    Assert-True (-not (@(Get-DoctorChecks $fixture) -match 'shader baker')) "no presets, no shader baker note"
    $bake = New-FixtureCopy 'baker' { param($t) $t }
    Set-Content -LiteralPath (Join-Path $bake 'export_presets.cfg') ("[preset.0]`n`nname=`"Linux`"`nplatform=`"Linux`"`n`n[preset.0.options]`n`nshader_baker/enabled=false`n`n" +
        "[preset.1]`n`nname=`"Phone`"`nplatform=`"Android`"`n`n[preset.1.options]`n`n" +
        "[preset.2]`n`nname=`"Windows`"`nplatform=`"Windows Desktop`"`n`n[preset.2.options]`n`nshader_baker/enabled=true`n`n" +
        "[preset.3]`n`nname=`"Server`"`nplatform=`"Linux`"`ndedicated_server=true`n`n[preset.3.options]`n`n" +
        "[preset.4]`n`nname=`"Web`"`nplatform=`"Web`"`n`n[preset.4.options]`n") -NoNewline
    $baker = @(@(Get-DoctorChecks $bake) -match 'shader baker')
    Assert-True ($baker.Count -eq 1 -and $baker[0] -match "^INFO The shader baker is off in 'Linux', 'Phone': players compile each shader pipeline the first time it is drawn") "the Linux and Android presets are named, not the one with it on, the dedicated server or the Web one: $baker"
    $compatBake = New-FixtureCopy 'baker-compat' { param($t) "$t`n[rendering]`n`nrenderer/rendering_method.mobile=`"gl_compatibility`"`n" }
    Set-Content -LiteralPath (Join-Path $compatBake 'export_presets.cfg') "[preset.0]`n`nname=`"Phone`"`nplatform=`"Android`"`n`n[preset.0.options]`n`nshader_baker/enabled=true`n" -NoNewline
    $compatBaker = @(@(Get-DoctorChecks $compatBake) -match 'shader baker')
    Assert-True ($compatBaker.Count -eq 1 -and $compatBaker[0] -match "^INFO The shader baker is on in 'Phone', which draws with Compatibility") "a Compatibility preset with the baker on is told it bakes nothing: $compatBaker"

    # Scattered copies (#410): in forest.tscn 120 rocks share a mesh file and a material, 120 trees are instances of
    # one .glb; 120 more rocks split over two other materials (60 each), 120 with a script and 99 boxes stay under the line,
    # 100 more of the same rock inside RigidBody3D crates and 100 two levels under a node with a script move, so are not
    # counted (the scene's root has a script too, which hides nothing), and an add-on's scene is not the game's. The fixture
    # itself has none.
    Assert-True (-not (@(Get-DoctorChecks $fixture) -match 'MultiMeshInstance3D')) 'the fixture has no scattered copies'
    $forest = New-FixtureCopy 'forest' { param($t) $t }
    $scene = [System.Text.StringBuilder]::new()
    [void]$scene.Append("[gd_scene load_steps=7 format=3]`n`n[ext_resource type=`"ArrayMesh`" path=`"res://rock.res`" id=`"1_rock`"]`n[ext_resource type=`"PackedScene`" uid=`"uid://btree`" path=`"res://tree.glb`" id=`"2_tree`"]`n[ext_resource type=`"Script`" path=`"res://wobble.gd`" id=`"3_wobble`"]`n[ext_resource type=`"Material`" path=`"res://moss.tres`" id=`"4_moss`"]`n[ext_resource type=`"Material`" path=`"res://wet.tres`" id=`"5_wet`"]`n[ext_resource type=`"Material`" path=`"res://dry.tres`" id=`"6_dry`"]`n`n[sub_resource type=`"BoxMesh`" id=`"BoxMesh_crate`"]`n`n[node name=`"Forest`" type=`"Node3D`"]`nscript = ExtResource(`"3_wobble`")`n")
    foreach ($i in 1..120) { [void]$scene.Append("`n[node name=`"Rock$i`" type=`"MeshInstance3D`" parent=`".`"]`ntransform = Transform3D(1, 0, 0, 0, 1, 0, 0, 0, 1, $i, 0, 0)`nmesh = ExtResource(`"1_rock`")`nsurface_material_override/0 = ExtResource(`"4_moss`")`n") }
    foreach ($i in 1..120) { [void]$scene.Append("`n[node name=`"Tree$i`" parent=`".`" instance=ExtResource(`"2_tree`")]`ntransform = Transform3D(1, 0, 0, 0, 1, 0, 0, 0, 1, $i, 0, 5)`n") }
    foreach ($i in 1..120) { [void]$scene.Append("`n[node name=`"Stone$i`" type=`"MeshInstance3D`" parent=`".`"]`nmesh = ExtResource(`"1_rock`")`nsurface_material_override/0 = ExtResource(`"$(if ($i % 2) { '5_wet' } else { '6_dry' })`")`n") }
    foreach ($i in 1..120) { [void]$scene.Append("`n[node name=`"Wobbly$i`" type=`"MeshInstance3D`" parent=`".`"]`nmesh = SubResource(`"BoxMesh_crate`")`nscript = ExtResource(`"3_wobble`")`n") }
    foreach ($i in 1..100) { [void]$scene.Append("`n[node name=`"Body$i`" type=`"RigidBody3D`" parent=`".`"]`n`n[node name=`"Mesh`" type=`"MeshInstance3D`" parent=`"Body$i`"]`nmesh = ExtResource(`"1_rock`")`nsurface_material_override/0 = ExtResource(`"4_moss`")`n") }
    [void]$scene.Append("`n[node name=`"Spinner`" type=`"Node3D`" parent=`".`"]`nscript = ExtResource(`"3_wobble`")`n`n[node name=`"Arm`" type=`"Node3D`" parent=`"Spinner`"]`n")
    foreach ($i in 1..100) { [void]$scene.Append("`n[node name=`"Blade$i`" type=`"MeshInstance3D`" parent=`"Spinner/Arm`"]`nmesh = ExtResource(`"1_rock`")`nsurface_material_override/0 = ExtResource(`"4_moss`")`n") }
    foreach ($i in 1..99) { [void]$scene.Append("`n[node name=`"Crate$i`" type=`"MeshInstance3D`" parent=`".`"]`nmesh = SubResource(`"BoxMesh_crate`")`n") }
    Set-Content -LiteralPath (Join-Path $forest 'forest.tscn') $scene.ToString() -NoNewline
    New-Item -ItemType Directory (Join-Path $forest 'addons/scatter') | Out-Null
    Copy-Item -LiteralPath (Join-Path $forest 'forest.tscn') (Join-Path $forest 'addons/scatter/demo.tscn')
    $scatter = @(@(Get-DoctorChecks $forest) -match 'MultiMeshInstance3D')
    Assert-True ($scatter.Count -eq 1 -and $scatter[0] -match '^INFO At least 100 copies of one mesh in a scene file' -and $scatter[0] -match 'res://forest\.tscn 120 x res://rock\.res \(surface_material_override/0=ExtResource\("4_moss"\)\); res://forest\.tscn 120 x res://tree\.glb instances$') "120 rocks with one mesh and material and 120 .glb trees are noted; split materials, scripted copies, copies in bodies or under a script, 99 boxes and an add-on are not: $scatter"
    # 100 crates (the line) are noted.
    Add-Content -LiteralPath (Join-Path $forest 'forest.tscn') "`n[node name=`"Crate100`" type=`"MeshInstance3D`" parent=`".`"]`nmesh = SubResource(`"BoxMesh_crate`")`n"
    Assert-True ([bool]((@(Get-DoctorChecks $forest) -match 'MultiMeshInstance3D') -match 'res://forest\.tscn 100 x SubResource\("BoxMesh_crate"\)')) 'the 100th crate crosses the line'

    # Foliage (#413): with MSAA on (the desktop draws with Forward+, phones with Mobile), a leaf material cut by alpha
    # scissor (leaf.tres) and grass by alpha hash (a sub-resource of meadow.tscn) without alpha to coverage, and spatial
    # shaders setting ALPHA_SCISSOR_THRESHOLD without render_mode alpha_to_coverage (a file, and one saved in the scene)
    # are noted; bark.tres with alpha to coverage, a shader with it, a canvas_item shader and an add-on's leaf are not.
    # Without MSAA nothing is; a .mobile override of msaa_3d counts for phones, a .web one does not (the web draws with
    # Compatibility, which ignores alpha to coverage), nor does a Compatibility project. The 120 grass blades are also
    # MultiMesh candidates.
    $meadow = New-FixtureCopy 'meadow' { param($t) "$t`n[rendering]`n`nanti_aliasing/quality/msaa_3d=2`n" }
    Set-Content -LiteralPath (Join-Path $meadow 'leaf.tres') "[gd_resource type=`"StandardMaterial3D`" format=3]`n`n[resource]`ntransparency = 2`ncull_mode = 2`n" -NoNewline
    Set-Content -LiteralPath (Join-Path $meadow 'bark.tres') "[gd_resource type=`"StandardMaterial3D`" format=3]`n`n[resource]`ntransparency = 2`nalpha_antialiasing_mode = 1`n" -NoNewline
    Set-Content -LiteralPath (Join-Path $meadow 'grass.gdshader') "shader_type spatial;`nrender_mode cull_disabled;`n`nvoid fragment() {`n`tALPHA = 0.5;`n`tALPHA_SCISSOR_THRESHOLD = 0.5;`n}`n" -NoNewline
    Set-Content -LiteralPath (Join-Path $meadow 'smooth.gdshader') "shader_type spatial;`nrender_mode cull_disabled, alpha_to_coverage;`n`nvoid fragment() {`n`tALPHA = 0.5;`n`tALPHA_SCISSOR_THRESHOLD = 0.5;`n}`n" -NoNewline
    Set-Content -LiteralPath (Join-Path $meadow 'flat.gdshader') "shader_type canvas_item;`n`nvoid fragment() {`n`tCOLOR.a = 0.5;`n}`n" -NoNewline
    $grass = [System.Text.StringBuilder]::new()
    [void]$grass.Append("[gd_scene load_steps=4 format=3]`n`n[sub_resource type=`"StandardMaterial3D`" id=`"StandardMaterial3D_blade`"]`ntransparency = 3`n`n[sub_resource type=`"QuadMesh`" id=`"QuadMesh_blade`"]`nmaterial = SubResource(`"StandardMaterial3D_blade`")`n`n[sub_resource type=`"Shader`" id=`"Shader_fern`"]`ncode = `"shader_type spatial;\nrender_mode cull_disabled;\n\nvoid fragment() {\n\tALPHA = 0.5;\n\tALPHA_SCISSOR_THRESHOLD = 0.5;\n}\n`"`n`n[node name=`"Meadow`" type=`"Node3D`"]`n")
    foreach ($i in 1..120) { [void]$grass.Append("`n[node name=`"Blade$i`" type=`"MeshInstance3D`" parent=`".`"]`ntransform = Transform3D(1, 0, 0, 0, 1, 0, 0, 0, 1, $i, 0, 0)`nmesh = SubResource(`"QuadMesh_blade`")`n") }
    Set-Content -LiteralPath (Join-Path $meadow 'meadow.tscn') $grass.ToString() -NoNewline
    New-Item -ItemType Directory (Join-Path $meadow 'addons/trees') | Out-Null
    Copy-Item -LiteralPath (Join-Path $meadow 'leaf.tres') (Join-Path $meadow 'addons/trees/leaf.tres')
    $meadowChecks = @(Get-DoctorChecks $meadow)
    $edges = @($meadowChecks -match 'alpha to coverage')
    Assert-True ($edges.Count -eq 1 -and $edges[0] -match '^INFO MSAA is on for 3D on the desktop and phones, but 4 materials cut leaves or grass with alpha scissor or hash without alpha to coverage' -and $edges[0] -match 'res://leaf\.tres:1' -and $edges[0] -match 'res://grass\.gdshader' -and $edges[0] -match 'res://meadow\.tscn:3 StandardMaterial3D_blade' -and $edges[0] -match 'res://meadow\.tscn:9 Shader_fern' -and $edges[0] -notmatch 'bark|smooth|flat|addons') "with MSAA on, the leaf, the hashed grass and the shaders without alpha to coverage (a file and one in the scene) are noted, not the bark, the smooth shader, the canvas shader or the add-on: $edges"
    Assert-True ([bool](($meadowChecks -match 'MultiMeshInstance3D') -match 'res://meadow\.tscn 120 x SubResource\("QuadMesh_blade"\)')) 'the 120 grass blades are MultiMesh candidates'
    $plainMeadow = Join-Path $work 'meadow-no-msaa'
    Copy-Item -Recurse -LiteralPath $meadow $plainMeadow
    $plainGodot = Join-Path $plainMeadow 'project.godot'
    Set-Content -LiteralPath $plainGodot ((Get-Content -LiteralPath $plainGodot -Raw) -replace '(?m)^anti_aliasing/quality/msaa_3d=2\s*$', '') -NoNewline
    Assert-True (-not (@(Get-DoctorChecks $plainMeadow) -match 'alpha to coverage')) 'without MSAA the leaves are not noted'
    Set-Content -LiteralPath $plainGodot ((Get-Content -LiteralPath $plainGodot -Raw) + "anti_aliasing/quality/msaa_3d.web=1`n") -NoNewline
    Assert-True (-not (@(Get-DoctorChecks $plainMeadow) -match 'alpha to coverage')) 'an msaa_3d.web override does not: the web draws with Compatibility'
    Set-Content -LiteralPath $plainGodot ((Get-Content -LiteralPath $plainGodot -Raw) + "anti_aliasing/quality/msaa_3d.mobile=1`n") -NoNewline
    Assert-True ([bool](@(Get-DoctorChecks $plainMeadow) -match '^INFO MSAA is on for 3D on phones, but')) 'an msaa_3d.mobile override turns the note on for phones'
    $compatMeadow = Join-Path $work 'meadow-compat'
    Copy-Item -Recurse -LiteralPath $meadow $compatMeadow
    $compatGodot = Join-Path $compatMeadow 'project.godot'
    Set-Content -LiteralPath $compatGodot ((Get-Content -LiteralPath $compatGodot -Raw) + "renderer/rendering_method=`"gl_compatibility`"`nrenderer/rendering_method.mobile=`"gl_compatibility`"`n") -NoNewline
    Assert-True (-not (@(Get-DoctorChecks $compatMeadow) -match 'alpha to coverage')) 'a Compatibility project with MSAA on is not noted: Compatibility ignores alpha to coverage'
    # Physics (#416): scripts that make RigidBody3D nodes (new, or a scene whose root is one, by path or uid) and free
    # nothing are noted; one that frees them (also as a Callable), one instancing a grenade whose own script frees it, a
    # DebrisPool and an add-on's are not. With no physics engine set, or DEFAULT, the bodies'
    # files are named as running GodotPhysics3D; with Jolt set, or with only a script that extends RigidBody3D (the base
    # fixture's Crate.cs), nothing is.
    Assert-True (-not ($checks -match 'run on GodotPhysics3D|RigidBody3D nodes at runtime')) "the base fixture (Crate.cs extends RigidBody3D, nothing makes one) gets no physics note: $($checks -match 'GodotPhysics3D|at runtime')"
    $yard = New-FixtureCopy 'yard' { param($t) $t }
    Set-Content -LiteralPath (Join-Path $yard 'debris.gd') "extends Node3D`n`nfunc _on_hit() -> void:`n`tvar body := RigidBody3D.new()`n`tadd_child(body)`n"
    Set-Content -LiteralPath (Join-Path $yard 'tidy.gd') "extends Node3D`n`nfunc _on_hit() -> void:`n`tvar body := RigidBody3D.new()`n`tadd_child(body)`n`tget_tree().create_timer(5.0).timeout.connect(body.queue_free)`n"
    Set-Content -LiteralPath (Join-Path $yard 'rock.tscn') "[gd_scene format=3]`n`n[node name=`"Rock`" type=`"RigidBody3D`"]`n"
    Set-Content -LiteralPath (Join-Path $yard 'Thrower.cs') "using Godot;`n`npublic partial class Thrower : Node3D`n{`n    static readonly PackedScene Rock = GD.Load<PackedScene>(`"res://rock.tscn`");`n    public void Throw() => AddChild(Rock.Instantiate());`n}`n"
    Set-Content -LiteralPath (Join-Path $yard 'grenade.gd') "extends RigidBody3D`n`nfunc _on_body_entered(_body: Node) -> void:`n`tqueue_free()`n"
    Set-Content -LiteralPath (Join-Path $yard 'grenade.tscn') "[gd_scene format=3]`n`n[ext_resource type=`"Script`" path=`"res://grenade.gd`" id=`"1_g`"]`n`n[node name=`"Grenade`" type=`"RigidBody3D`"]`nscript = ExtResource(`"1_g`")`n"
    Set-Content -LiteralPath (Join-Path $yard 'lobber.gd') "extends Node3D`n`nfunc lob() -> void:`n`tadd_child(preload(`"res://grenade.tscn`").instantiate())`n"
    Set-Content -LiteralPath (Join-Path $yard 'boulder.tscn') "[gd_scene format=3 uid=`"uid://b0ulder416`"]`n`n[node name=`"Boulder`" type=`"RigidBody3D`"]`n"
    Set-Content -LiteralPath (Join-Path $yard 'slinger.gd') "extends Node3D`n`nfunc sling() -> void:`n`tadd_child(preload(`"uid://b0ulder416`").instantiate())`n"
    Set-Content -LiteralPath (Join-Path $yard 'pool.gd') "class_name DebrisPool`nextends Node3D`n`nfunc _ready() -> void:`n`tadd_child(RigidBody3D.new())`n"
    New-Item -ItemType Directory (Join-Path $yard 'addons/boom') | Out-Null
    Copy-Item -LiteralPath (Join-Path $yard 'debris.gd') (Join-Path $yard 'addons/boom/spawn.gd')
    $yardChecks = @(Get-DoctorChecks $yard)
    $piles = @($yardChecks -match 'RigidBody3D nodes at runtime')
    Assert-True ($piles.Count -eq 1 -and $piles[0] -match '^INFO 3 scripts make RigidBody3D nodes at runtime and free none: made more than once \(each hit, shot or wave\), they pile up without a cap: ' -and $piles[0] -match 'res://debris\.gd' -and $piles[0] -match 'res://Thrower\.cs' -and $piles[0] -match 'res://slinger\.gd' -and $piles[0] -notmatch 'tidy|pool|lobber|addons') "the script that makes bodies and those that instance a body scene by path or uid, freeing nothing, are noted; one that frees, one lobbing a self-freeing grenade, the pool and the add-on are not: $piles"
    $engineNote = @($yardChecks -match 'run on GodotPhysics3D')
    Assert-True ($engineNote.Count -eq 1 -and $engineNote[0] -match '^INFO 3D bodies \(' -and $engineNote[0] -match 'physics/3d/physics_engine is not set, and that is GodotPhysics, not Jolt$' -and $engineNote[0] -match 'and \d+ more\)|res://rock\.tscn') "with no engine set, the bodies run on GodotPhysics3D: $engineNote"
    $yardGodot = Join-Path $yard 'project.godot'
    $yardText = Get-Content -LiteralPath $yardGodot -Raw
    Set-Content -LiteralPath $yardGodot "$yardText`n[physics]`n`n3d/physics_engine=`"DEFAULT`"`n" -NoNewline
    Assert-True ([bool](@(Get-DoctorChecks $yard) -match 'physics/3d/physics_engine is DEFAULT, and that is GodotPhysics')) 'DEFAULT is named as GodotPhysics too'
    Set-Content -LiteralPath $yardGodot "$yardText`n[physics]`n`n3d/physics_engine=`"Jolt Physics`"`n" -NoNewline
    Assert-True (-not (@(Get-DoctorChecks $yard) -match 'run on GodotPhysics3D')) 'with Jolt set there is no engine note'

    # A game saved by a Godot the kit has no version for runs on the kit's own (#537): a warning with both, and none for a
    # version chosen with GODOT_BIN (below) or for the fixture, which the kit's Godot saved.
    $kitVersion = [regex]::Match((Get-Content -LiteralPath (Join-Path $root 'ci/godot/lib/Detect.ps1') -Raw), "KitGodotVersion = '(?<v>\d+\.\d+)").Groups['v'].Value
    $saved43 = New-FixtureCopy 'saved43' { param($t) $t -replace '(?m)^config/features=PackedStringArray\("\d+\.\d+"', 'config/features=PackedStringArray("4.3"' }
    $ownBin = $env:GODOT_BIN; $env:GODOT_BIN = $null
    try {
        $old = @(Get-DoctorChecks $saved43)
        Assert-True ([bool]($old -match "^WARN .*Godot 4\.3\b.*Godot $([regex]::Escape($kitVersion))\b")) "a game saved by 4.3 warns with both versions: $($old -match 'Godot 4\.3')"
        Assert-True (-not (@(Get-DoctorChecks $fixture) -match '^WARN .*was saved by Godot')) "a game saved by the kit's Godot does not"
    } finally { $env:GODOT_BIN = $ownBin }

    # GODOT_BIN: a project that pins "4.7" (the kit reads it as 4.7.2) accepts Godot 4.7.2, and a 4.6 one is refused (a stand-in that prints its version).
    if (-not $IsWindows) {
        $fake = Join-Path $work 'fake-godot'
        # The user's own GODOT_BIN: CI's setup step leaves HYPERDOT_INSTALLED=1, which marks GODOT_BIN as the kit's.
        $savedInstalled = $env:HYPERDOT_INSTALLED
        function Get-GodotBinChecks([string]$Version, [string]$Project = $fixture, [string]$Installed = '') {
            Set-Content -LiteralPath $fake -Value "#!/bin/sh`necho '$Version'`n" -NoNewline
            chmod +x $fake
            $saved = $env:GODOT_BIN; $env:GODOT_BIN = $fake; $env:HYPERDOT_INSTALLED = $Installed
            try { return @(Get-DoctorChecks $Project) } finally { $env:GODOT_BIN = $saved; $env:HYPERDOT_INSTALLED = $savedInstalled }
        }
        # The fixture is GDScript and saved by the kit's Godot (config/features moves with it, Update-Versions.ps1).
        $savedBy = [regex]::Match((Get-Content -LiteralPath (Join-Path $fixture 'project.godot') -Raw), '(?m)^config/features=PackedStringArray\("(?<v>\d+\.\d+)"').Groups['v'].Value
        Assert-True ($savedBy -and $savedBy -ne '4.7') "the fixture is saved by a Godot after 4.7: '$savedBy'"
        Assert-True (-not ((Get-GodotBinChecks "$savedBy.stable.official.6b1d9928d") -match 'GODOT_BIN is Godot')) "a project saved by $savedBy accepts GODOT_BIN $savedBy"
        Assert-True ([bool]((Get-GodotBinChecks '4.7.2.stable.official.abcdef123') -match "^FAIL GODOT_BIN is Godot 4\.7\.2\.stable\S*, but the project needs $([regex]::Escape($savedBy))")) "a project saved by $savedBy refuses GODOT_BIN 4.7.2"
        # One still saved by 4.7 keeps 4.7.2, the last 4.7 the kit was verified on, until a newer Godot saves it.
        $saved47 = New-FixtureCopy 'saved47' { param($t) $t.Replace("config/features=PackedStringArray(`"$savedBy`"", 'config/features=PackedStringArray("4.7"') }
        Assert-True (-not ((Get-GodotBinChecks '4.7.2.stable.official.abcdef123' $saved47) -match 'GODOT_BIN is Godot')) 'a project saved by 4.7 accepts GODOT_BIN 4.7.2'
        # A pin of only major.minor (a Godot.NET.Sdk/4.7.0 pin reads as 4.7) is met by Godot 4.7.2.
        Set-Content -LiteralPath $fake -Value "#!/bin/sh`necho '4.7.2.stable.official.abcdef123'`n" -NoNewline
        chmod +x $fake
        $savedBin = $env:GODOT_BIN; $env:GODOT_BIN = $fake; $env:HYPERDOT_INSTALLED = ''
        try { $minor = @((& pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') doctor -Json -GodotVersion 4.7 -Project $fixture 2>$null | Out-String | ConvertFrom-Json).checks | ForEach-Object message) } finally { $env:GODOT_BIN = $savedBin; $env:HYPERDOT_INSTALLED = $savedInstalled }
        Assert-True (-not ($minor -match 'GODOT_BIN is Godot')) "a pin of only 4.7 accepts GODOT_BIN 4.7.2: $($minor -match 'GODOT_BIN')"
        Assert-True ([bool]((Get-GodotBinChecks '4.6.1.stable.official.abcdef123') -match '^FAIL GODOT_BIN is Godot 4\.6\.1')) "a project saved by $savedBy refuses GODOT_BIN 4.6.1"
        # The user's own Godot is their choice on a game the kit has no version for: its own minor or the kit's, not a third.
        # But a Godot older than the oldest the kit supports has no GUT release the kit can install for it (#731), so
        # GUT tests cannot run on it: that is a warning, not an OK.
        $patchTable = [regex]::Match((Get-Content -LiteralPath (Join-Path $root 'ci/godot/lib/Detect.ps1') -Raw), '(?s)GodotPatchByMinor = @\{(?<t>[^}]*)\}').Groups['t'].Value
        $oldestMinor = @([regex]::Matches($patchTable, "'(\d+\.\d+)'\s*=") | ForEach-Object { $_.Groups[1].Value } | Sort-Object { [version]$_ })[0]
        Assert-True ($oldestMinor -and [version]$oldestMinor -gt [version]'4.3') "the fixture assumes an oldest supported minor above 4.3, got '$oldestMinor'"
        $own43 = Get-GodotBinChecks '4.3.stable.official.abcdef123' $saved43
        Assert-True ([bool]($own43 -match "^WARN GODOT_BIN is Godot 4\.3\.stable\S*, older than the oldest Godot this kit supports \($([regex]::Escape($oldestMinor))\)")) "a game saved by 4.3 accepts GODOT_BIN 4.3 with a warning: $own43"
        Assert-True (-not ($own43 -match 'was saved by Godot') -and -not ($own43 -match '^OK Godot 4\.3')) 'the 4.3 warning stands alone, not as an OK'
        $saved42 = New-FixtureCopy 'saved42' { param($t) $t -replace '(?m)^config/features=PackedStringArray\("\d+\.\d+"', 'config/features=PackedStringArray("4.2"' }
        $own42 = Get-GodotBinChecks '4.2.2.stable.official.abcdef123' $saved42
        Assert-True ([bool]($own42 -match "^WARN GODOT_BIN is Godot 4\.2\.2\.stable\S*, older than the oldest Godot this kit supports \($([regex]::Escape($oldestMinor))\)")) 'a game saved by 4.2 with GODOT_BIN 4.2.2 gets the same warning: ' + $own42
        $ownKit = Get-GodotBinChecks "$savedBy.stable.official.abcdef123" $saved43
        Assert-True (-not ($ownKit -match 'GODOT_BIN is Godot|was saved by Godot') -and [bool]($ownKit -match "^OK Godot $([regex]::Escape($savedBy))\.stable")) "a game saved by 4.3 accepts GODOT_BIN ${savedBy} with no warning: $($ownKit -match 'Godot')"
        Assert-True ([bool]((Get-GodotBinChecks '4.6.1.stable.official.abcdef123' $saved43) -match '^FAIL GODOT_BIN is Godot 4\.6\.1\S*, but the project needs 4\.3')) 'a game saved by 4.3 refuses GODOT_BIN 4.6.1'
        # A Godot the kit installed for another project (CI's setup on the examples, then a benchmark game on 4.7.2) is
        # not checked as this one's: the project's commands install its own.
        $kitOther = Get-GodotBinChecks '4.6.1.stable.official.abcdef123' $fixture '1'
        Assert-True (-not ($kitOther -match 'GODOT_BIN is Godot') -and [bool]($kitOther -match "^INFO GODOT_BIN is not checked while HYPERDOT_INSTALLED")) "a kit-installed GODOT_BIN for another project is not refused: $($kitOther -match 'GODOT_BIN')"
    }
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures.Count) { throw "$($failures.Count) doctor fixture check(s) failed" }
Write-Host 'doctor fixture self-test passed'
# The doctor runs above may fail on purpose; GitHub's pwsh wrapper would exit with their code.
exit 0
