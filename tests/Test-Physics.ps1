#!/usr/bin/env pwsh
# The physics skill (.agents/skills/physics/SKILL.md, #416), the particles page of godot-shaders-vfx
# (.agents/skills/godot-shaders-vfx/particles.md) and the templates in ci/godot/templates/physics, measured in Godot 4.8:
#   - tests/physics/physics.gd, headless at 60 ticks a second, with physics/3d/physics_engine "GodotPhysics3D", "DEFAULT",
#     not set, and "Jolt Physics": the defaults, sleeping, continuous collision, layers and contacts; a car's roll by
#     wheel_roll_influence and its fixes; vehicle.gd's fixes, righting and braking; the cost of a heap of boxes and of
#     cloth; debris_pool.gd's cap, recycling and shatter; impacts.gd's surfaces (footsteps.gd's table) and caps. DEFAULT
#     and no setting must behave exactly as GodotPhysics3D. tests/Test-PhysicsCs.ps1 holds the C# twins to the numbers.
#   - tests/physics/particles.gd under Forward+ and Mobile (Vulkan) and Compatibility: flipbook frames, proximity fade,
#     GPU particle collision and attractors, decals, and the defaults the page quotes;
#   - bench -Sweep debris=100,400,1600 on tests/physics/debris_field.tscn under GodotPhysics and Jolt.
# Every number checked here is one a page quotes. Needs Godot (GODOT_BIN, or the kit installs it), a display (DISPLAY on
# Linux) and Vulkan (Linux without a GPU: Mesa's lavapipe, apt-get install mesa-vulkan-drivers).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = [System.Collections.Generic.List[string]]::new()
function Test-Near([double]$Value, [double]$Want, [double]$Within) { return [math]::Abs($Value - $Want) -le $Within }
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}

if ($IsLinux -and -not $env:DISPLAY) { throw 'Test-Physics needs a display: start Xvfb :99 and set DISPLAY=:99' }
$skill = [System.IO.File]::ReadAllText((Join-Path $root '.agents/skills/physics/SKILL.md')) -replace '\s+', ' '
$page = [System.IO.File]::ReadAllText((Join-Path $root '.agents/skills/godot-shaders-vfx/particles.md')) -replace '\s+', ' '
$vfx = [System.IO.File]::ReadAllText((Join-Path $root '.agents/skills/godot-shaders-vfx/SKILL.md'))
$game = Join-Path ([System.IO.Path]::GetTempPath()) "physics-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
New-Item -ItemType Directory $game | Out-Null
$godotFile = Join-Path $game 'project.godot'
function Set-Engine([string]$Engine) {
    $lines = @('config_version=5', '', '[application]', '', 'config/name="Physics"')
    if ($Engine) { $lines += @('', '[physics]', '', "3d/physics_engine=`"$Engine`"") }
    Set-Content -LiteralPath $godotFile -Value $lines
}
try {
    Set-Engine ''
    Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'physics') -File | Copy-Item -Destination $game
    Get-ChildItem -LiteralPath (Join-Path $root 'ci/godot/templates/physics') -File | Where-Object Extension -ne '.cs' | Copy-Item -Destination $game
    Copy-Item -LiteralPath (Join-Path $root 'ci/godot/templates/audio/footsteps.gd') -Destination $game
    if (-not $env:GODOT_BIN -or -not (Test-Path -LiteralPath $env:GODOT_BIN)) {
        $null = & pwsh -NoProfile -NonInteractive -File $kit setup -Json -Quiet -Project (Join-Path $root 'examples/gdscript') 2>$null
        $env:GODOT_BIN = @(Get-ChildItem -LiteralPath $(if ($env:GODOT_TOOLS_DIR) { $env:GODOT_TOOLS_DIR } else { Join-Path $HOME '.hyperdot' }) -Recurse -File |
            Where-Object { $_.Name -match '^Godot_v[\d.]+-stable(_mono)?_(linux\.x86_64|linux\.arm64|win64\.exe)$' } | Sort-Object { $_.Name -match '_mono' } |
            Select-Object -First 1 | ForEach-Object FullName) | Select-Object -First 1
    }
    $godot = $env:GODOT_BIN
    & $godot --path $game --import --headless *> $null

    # Physics, under each engine setting.
    $runs = [ordered]@{}
    foreach ($engine in 'GodotPhysics3D', 'DEFAULT', '', 'Jolt Physics') {
        Set-Engine $engine
        $label = if ($engine) { $engine } else { 'no setting' }
        $out = @(& $godot --headless --path $game --fixed-fps 60 -s res://physics.gd 2>&1 | ForEach-Object { "$_" })
        $errors = @($out | Where-Object { $_ -match '^ERROR:|SCRIPT ERROR' })
        $line = @($out | Where-Object { $_.StartsWith('PHYSICS ') })
        Assert-True ($line.Count -eq 1 -and $errors.Count -eq 0) "physics.gd ran with $label without errors$(if ($errors.Count -or -not $line.Count) { ': ' + ((@($errors) + @($out | Select-Object -Last 5)) -join ' | ') })"
        if ($line.Count) { $runs[$label] = $line[0].Substring(8) | ConvertFrom-Json }
    }
    Set-Engine ''
    foreach ($label in @($runs.Keys)) {
        $r = $runs[$label]
        $jolt = $label -eq 'Jolt Physics'
        Assert-True ($r.setting -eq $(if ($label -eq 'no setting') { 'DEFAULT' } else { $label }) -and $r.server_class -eq 'PhysicsServer3D') "${label}: the setting reads '$($r.setting)' and the server's class is $($r.server_class)"
        $d = $r.defaults
        Assert-True ($d.mass -eq 1 -and $d.gravity_scale -eq 1 -and $d.linear_damp -eq 0 -and $d.angular_damp -eq 0 -and $d.can_sleep -and -not $d.continuous_cd -and -not $d.contact_monitor -and $d.max_contacts_reported -eq 0 -and
            $d.default_linear_damp -eq 0.1 -and $d.default_angular_damp -eq 0.1 -and $d.sleep_threshold_linear -eq 0.1 -and (Test-Near $d.sleep_threshold_angular ([math]::PI * 8 / 180) 0.0001) -and $d.time_before_sleep -eq 0.5 -and $d.ticks_per_second -eq 60) "${label}: RigidBody3D and project defaults as quoted"
        Assert-True ($d.wheel_radius -eq 0.5 -and (Test-Near $d.wheel_rest_length 0.15 0.001) -and (Test-Near $d.suspension_travel 0.2 0.001) -and (Test-Near $d.suspension_stiffness 5.88 0.001) -and $d.suspension_max_force -eq 6000 -and
            (Test-Near $d.damping_compression 0.83 0.001) -and (Test-Near $d.damping_relaxation 0.88 0.001) -and $d.wheel_friction_slip -eq 10.5 -and (Test-Near $d.wheel_roll_influence 0.1 0.001)) "${label}: VehicleWheel3D defaults as quoted"
        Assert-True ($r.sleep.rest_y -eq 0.5 -and (Test-Near $r.sleep.asleep_tick 64 1)) "${label}: the dropped box rests at 0.5 m and sleeps on tick 64 ($($r.sleep.rest_y), $($r.sleep.asleep_tick))"
        Assert-True ($r.ccd.'60_plain' -eq 'through' -and $r.ccd.'300_plain' -eq 'through' -and $r.ccd.'60_ccd' -eq 'stopped' -and $r.ccd.'300_ccd' -eq 'stopped') "${label}: the 5 cm ball goes through the wall without continuous_cd and stops with it, at 60 and 300 m/s"
        Assert-True ($r.layers.same -eq 'landed' -and $r.layers.body_mask_only -eq 'landed' -and $r.layers.floor_mask_only -eq 'fell' -and $r.layers.neither -eq 'fell') "${label}: the box lands only when its own mask holds the floor's layer"
        Assert-True ($r.contacts.both -eq 1 -and $r.contacts.monitor_only -eq 0 -and $r.contacts.reports_only -eq 0 -and $r.contacts.off -eq 0) "${label}: body_entered fires only with contact_monitor and max_contacts_reported ($($r.contacts | ConvertTo-Json -Compress -Depth 3))"
        $roll = $r.roll
        if ($jolt) {
            Assert-True ($roll.'0.0'.roll -le 0.5 -and $roll.'0.1'.roll -le 0.5 -and (Test-Near $roll.'0.5'.roll 3.7 1.5) -and $roll.'1.0'.roll -le 1 -and $roll.'1.0'.up -gt 0.99) "${label}: roll influence 0, 0.1, 0.5, 1.0 roll the car 0, 0, 3.7 and 0 degrees ($($roll.'0.0'.roll), $($roll.'0.1'.roll), $($roll.'0.5'.roll), $($roll.'1.0'.roll))"
        } else {
            Assert-True ($roll.'0.0'.roll -le 0.5 -and $roll.'0.1'.roll -le 0.5 -and (Test-Near $roll.'0.5'.roll 10 1.5) -and $roll.'1.0'.roll -gt 80 -and $roll.'1.0'.up -lt 0) "${label}: roll influence 0, 0.1, 0.5, 1.0 roll the car 0.1, 0.1, 10 and 88 degrees, on its roof ($($roll.'0.0'.roll), $($roll.'0.1'.roll), $($roll.'0.5'.roll), $($roll.'1.0'.roll))"
        }
        Assert-True ((Test-Near $r.straight.top 20.15 0.15) -and $r.low_turn.roll -le 1 -and $r.low_turn.up -gt 0.99 -and $r.slip_turn.roll -le 1 -and (Test-Near $r.slip_turn.top 17.4 0.3)) "${label}: with roll influence 1.0, a centre of mass 0.3 m low or friction slip 2 (top $($r.slip_turn.top) m/s) keeps the car upright"
        $v = $r.vehicle
        if ($jolt) {
            Assert-True ($v.no_fixes.roll -lt 10 -and $v.no_fixes.righted -eq 0) "${label}: vehicle.gd without its fixes does not roll over ($($v.no_fixes.roll) degrees)"
        } else {
            Assert-True ($v.no_fixes.roll -gt 80 -and $v.no_fixes.righted -eq 1 -and $v.no_fixes.up -gt 0.99 -and $v.drop_only.roll -lt 5 -and $v.narrow_only.roll -lt 5) "${label}: vehicle.gd with roll influence 1 and full lock rolls over without the centre drop and the narrowing (and is righted), not with either ($($v.no_fixes.roll), $($v.drop_only.roll), $($v.narrow_only.roll))"
        }
        Assert-True ((Test-Near $v.upside_down.righted_tick 150 3) -and $v.upside_down.up -gt 0.99) "${label}: vehicle.gd dropped on its roof is righted 2.5 s later (tick $($v.upside_down.righted_tick))"
        Assert-True ((Test-Near $v.straight.top 20.15 0.15) -and (Test-Near $v.straight.stop_m 14.9 0.3) -and (Test-Near $v.straight.stop_s 1.49 0.05)) "${label}: vehicle.gd brakes from 20 m/s in 1.5 s and 15 m ($($v.straight.stop_s) s, $($v.straight.stop_m) m)"
        $p = $r.pool
        Assert-True ($p.active -eq 8 -and $p.recycled_early -eq 12 -and $p.children -eq 8 -and $p.first_reused_x -eq 8 -and (Test-Near $p.shrinking 0.67 0.02) -and $p.active_after_life -eq 0 -and $p.parked_frozen) "${label}: debris_pool.gd keeps 8 of 20 spawns, recycles 12, shrinks and parks them"
        Assert-True ($p.shatter.thrown -eq 8 -and $p.shatter.active -eq 8 -and $p.shatter.whole_hidden -and (Test-Near $p.shatter.speed 3.9 0.1) -and $p.shatter.on_floor -eq 8) "${label}: shatter throws 8 cells at 4 m/s that land and lie on the floor ($($p.shatter.on_floor))"
        $i = $r.impacts
        Assert-True ($i.metal -eq 'metal' -and $i.wood -eq 'wood' -and $i.stone -eq 'stone' -and $i.bursts -eq 5 -and $i.decals -eq 4 -and $i.voices -eq 3 -and $i.decal_down -eq 1 -and $i.bursts_later -eq 0) "${label}: impacts.gd finds metadata, group and material surfaces, caps bursts, decals and voices, and faces decals into the surface"
    }
    if ($runs.Contains('GodotPhysics3D') -and $runs.Contains('DEFAULT') -and $runs.Contains('no setting')) {
        $same = { param($a) ($a.roll | ConvertTo-Json -Compress -Depth 5) + ($a.vehicle.no_fixes | ConvertTo-Json -Compress -Depth 3) }
        $want = & $same $runs['GodotPhysics3D']
        Assert-True ((& $same $runs['DEFAULT']) -eq $want -and (& $same $runs['no setting']) -eq $want) 'DEFAULT and no setting roll the cars exactly as GodotPhysics3D does'
    }
    if ($runs.Contains('GodotPhysics3D') -and $runs.Contains('Jolt Physics')) {
        $g = $runs['GodotPhysics3D'].cost
        $j = $runs['Jolt Physics'].cost
        Assert-True ($j.pile_1600 -lt 0.5 * $g.pile_1600 -and $j.soft_64 -lt 0.5 * $g.soft_64) "Jolt takes under half GodotPhysics' time for 1,600 boxes ($($j.pile_1600) against $($g.pile_1600) ms) and a 64 x 64 cloth ($($j.soft_64) against $($g.soft_64) ms)"
    }

    # Particles and decals, on each renderer.
    foreach ($renderer in @(@('forward_plus', 'vulkan'), @('mobile', 'vulkan'), @('gl_compatibility', 'opengl3'))) {
        $name = $renderer[0]
        $compat = $name -eq 'gl_compatibility'
        $out = @(& $godot --path $game --rendering-method $name --rendering-driver $renderer[1] --audio-driver Dummy --resolution 640x360 -s res://particles.gd 2>&1 | ForEach-Object { "$_" })
        $errors = @($out | Where-Object { $_ -match '^ERROR:|SCRIPT ERROR|SHADER ERROR' })
        $line = @($out | Where-Object { $_.StartsWith('PARTICLES ') })
        Assert-True ($line.Count -eq 1 -and $errors.Count -eq 0) "particles.gd ran on $name without errors$(if ($errors.Count -or -not $line.Count) { ': ' + ((@($errors) + @($out | Select-Object -Last 5)) -join ' | ') })"
        if (-not $line.Count) { continue }
        $f = $line[0].Substring(10) | ConvertFrom-Json
        if ($f.renderer -ne $name) { Assert-True $false "Godot ran $($f.renderer), not ${name}: no Vulkan here? (Linux: apt-get install mesa-vulkan-drivers)"; continue }
        $d = $f.defaults
        Assert-True ($d.proximity_fade_distance -eq 1 -and -not $d.proximity_fade_enabled -and $d.particles_anim_h_frames -eq 1 -and $d.particles_anim_v_frames -eq 1 -and $d.anim_speed_max -eq 0 -and $d.collision_mode -eq 0 -and
            ($d.direction -join ',') -eq '1,0,0' -and ($d.decal_size -join ',') -eq '2,2,2') "${name}: the defaults the page quotes"
        $b = $f.flipbook
        Assert-True ($b.gpu_frame0.red -eq 1 -and $b.gpu_frame1.green -eq 1 -and $b.cpu_frame0.red -eq 1 -and $b.cpu_frame1.green -eq 1 -and $b.gpu_frame1.lit -gt 1000) "${name}: anim_offset 0 shows the first frame and 0.75 the second, GPU and CPU"
        Assert-True ($b.plain_billboard.red -eq 0.5 -and $b.plain_billboard.green -eq 0.5 -and $b.no_frames.red -eq 0.5 -and $b.no_frames.green -eq 0.5) "${name}: a plain billboard with frames, or Particle Billboard without them, draws the whole sheet"
        $s = $f.soft
        Assert-True ($s.plain.near -eq 1 -and $s.plain.high -eq 1 -and $s.fade.high -eq 1 -and (Test-Near $s.fade.near $(if ($compat) { 0.26 } else { 0.49 }) 0.03)) "${name}: proximity fade 0.5 m dims the quad 5 cm above the floor to $(if ($compat) { '0.26' } else { '0.49' }) ($($s.fade.near)), not 0.8 m up"
        $c = $f.collision
        Assert-True ($c.none.below -gt 100 -and $c.none.above -eq 0 -and $c.collider.below -eq 0 -and $c.collider.above -gt 100) "${name}: particles fall through the floor line without a collider and none do over a GPUParticlesCollisionBox3D ($($c.none.below), $($c.collider.below))"
        $ratio = [double]$f.attractor.attractor / [math]::Max([double]$f.attractor.none, 1)
        Assert-True ($ratio -ge 0.4 -and $ratio -le 0.65) "${name}: the attractor about halves the particles' mean distance ($($f.attractor.none) to $($f.attractor.attractor) pixels)"
        Assert-True ($f.decal.r -eq 1 -and $f.decal.g -eq 0) "${name}: a red Decal draws on the floor"
    }

    # The debris sweep, under each engine.
    $p50 = @{}
    foreach ($engine in 'GodotPhysics3D', 'Jolt Physics') {
        Set-Engine $engine
        $results = Join-Path $game "bench-$($engine -replace '\W', '')"
        $bench = pwsh -NoProfile -NonInteractive -File $kit bench -Json -Quiet -Project $game -Results $results -Scene res://debris_field.tscn -Warmup 2 -Seconds 3 -Sweep debris=100,400,1600 2>$null
        $bj = if ($bench) { $bench | ConvertFrom-Json } else { $null }
        Assert-True ($bj -and $bj.ok -and @($bj.sweep.rows).Count -eq 3) "bench -Sweep debris=100,400,1600 ran under $engine$(if ($bj -and -not $bj.ok) { ': ' + $bj.error.message })"
        if (-not ($bj -and $bj.ok)) { continue }
        $benchRuns = @(foreach ($value in '100', '400', '1600') { Get-Content -LiteralPath (Join-Path $results "bench.debris-$value.json") -Raw | ConvertFrom-Json })
        $active = @($benchRuns | ForEach-Object { [int]$_.customMonitors.'debris/active'.end })
        Assert-True (($active -join ',') -eq '100,400,1600') "${engine}: the pool held 100, 400 and 1,600 pieces ($($active -join ', '))"
        $p50[$engine] = @($benchRuns | ForEach-Object { [double]$_.frameMs.p50 })
        Assert-True ($p50[$engine][2] -gt $p50[$engine][0]) "${engine}: 1,600 pieces cost more than 100 (p50 $($p50[$engine] -join ', ') ms)"
    }
    Set-Engine ''
    if ($p50.Count -eq 2) {
        Assert-True ($p50['Jolt Physics'][2] -lt $p50['GodotPhysics3D'][2]) "1,600 pieces: Jolt's frames are shorter than GodotPhysics' ($($p50['Jolt Physics'][2]) against $($p50['GodotPhysics3D'][2]) ms)"
    }

    # What the pages quote.
    foreach ($quote in '**No setting, or `DEFAULT`, runs GodotPhysics3D**', 'At runtime both report `PhysicsServer3D`', '`mass` 1 kg', '`default_linear_damp` 0.1',
        '`time_before_sleep` 0.5 s', '`sleep_threshold_linear` 0.1 m/s', '8 degrees a second', 'came to rest at 0.5 m and slept on tick 64', 'a 5 cm ball at 60 m/s went through a 10 cm wall',
        'at 60 and at 300 m/s, in both engines', 'landed only when its own mask held the floor''s layer', 'fired `body_entered` only with `contact_monitor` on',
        '`wheel_radius` 0.5 m, `wheel_rest_length` 0.15 m, `suspension_travel` 0.2 m', '`suspension_stiffness` 5.88, `suspension_max_force` 6000, `damping_compression` 0.83, `damping_relaxation` 0.88',
        '`wheel_friction_slip` 10.5, `wheel_roll_influence` 0.1', '| 0.5 | 10 degrees | 3.7 degrees |', '| 1.0 | 88 degrees, on its roof | 0 degrees |',
        '| 0.1 (default) | 0.1 degrees | 0 degrees |', '`center_of_mass` (0, -0.3, 0)', '`wheel_friction_slip` 2 (it slid, and reached 17.4 m/s instead of 20)',
        'righted 2.5 s later', 'stopped it from 20 m/s in 1.5 s and 15 m', '| 1,600 | 18 | 3.4 |', '| 64 x 64 | 4.7 | 1.2 |', 'so 20 spawns into 8 pieces kept 8 and recycled 12',
        '8 cells at 4 m/s landed and lay on the floor', '`bench -Sweep debris=100,400,1600`', 'frames of 12.6 ms at 100 pieces', '1,600 82 ms under GodotPhysics against 43 ms under Jolt',
        '`max_bursts` 16', '`max_decals` 32 and `max_voices` 8', 'tests/Test-PhysicsCs.ps1') {
        Assert-True ($skill.Contains($quote)) "the physics skill says: $quote"
    }
    foreach ($quote in '`anim_offset` 0 showed only red, 0.75 only green, on GPU and CPU particles and all three renderers', 'drew the whole sheet (half red, half green)',
        '`proximity_fade_distance` (1 m by default)', '| With it | 0.49 | 0.26 |', '0.8 m up it stayed 1.0', 'over a `GPUParticlesCollisionBox3D` none did, in all three renderers',
        'mean distance from it had about halved', '2 x 2 x 2 m by default', 'A red decal on a white floor drew red in all three renderers',
        'the default, (1, 0, 0), sprays sideways', '`particles_anim_h_frames` / `particles_anim_v_frames` set to the grid (both 1 by default)', '0 by default, a still frame') {
        Assert-True ($page.Contains($quote)) "the particles page says: $quote"
    }
    Assert-True ($vfx.Contains('particles.md')) 'godot-shaders-vfx points at the particles page'
} finally {
    if (Test-Path -LiteralPath $game) { Remove-Item -LiteralPath $game -Recurse -Force }
}
if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed"; exit 1 }
Write-Host 'physics: engines, rigid bodies, vehicles, debris, impacts and particles measure as the pages say'
exit 0
