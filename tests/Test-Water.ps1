#!/usr/bin/env pwsh
# The water section of godot-shaders-vfx (#412, .agents/skills/godot-shaders-vfx/water.md) and its templates in
# ci/godot/templates/water, drawn under Forward+ and Mobile (Vulkan) and Compatibility (OpenGL) by tests/water/water.gd:
#   - water_waves.gd's search for the rest point under a point lands within 0.1 mm, where the naive displacement(p).y is
#     off by about 19 cm; its heights at tests/water/points.json's points (the C# twin, tests/Test-WaterCs.ps1, is held to
#     the same) and its defaults equal water_waves.gdshaderinc's;
#   - the GPU's waves read back from a curtain's top edge agree with the CPU within a pixel (8 mm), on every renderer;
#   - water.gdshader at a shore: foam at the shore that goes with shore_foam 0, crest foam, a green box under the water
#     showing through, no red smeared from a box over the water (and a copy without the depth test that smears it), and
#     colour by depth that grows away from the floor's and does not change with the camera's near and far planes;
#   - buoyancy.gd floats a ballasted box 0.25 m above the surface, upright, and rolls one without ballast over (headless);
#   - shot draws the shore scene the probe saves.
# Costs are printed, not checked: on Mesa's software renderers they are CPU times.
# Needs Godot (GODOT_BIN, or the kit installs it), a display (DISPLAY=:99 with Xvfb on Linux) and Vulkan (a GPU driver, or
# Mesa's lavapipe: apt-get install mesa-vulkan-drivers).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
function Test-Near([double]$Value, [double]$Want, [double]$Within) { return [math]::Abs($Value - $Want) -le $Within }
if ($IsLinux -and -not $env:DISPLAY) { Write-Host 'FAILED no display: start Xvfb :99 and set DISPLAY=:99'; exit 1 }

$templates = Join-Path $root 'ci/godot/templates/water'
$skill = [System.IO.File]::ReadAllText((Join-Path $root '.agents/skills/godot-shaders-vfx/water.md'))
$points = @((Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'water/points.json') | ConvertFrom-Json).points)
$include = [System.IO.File]::ReadAllText((Join-Path $templates 'water_waves.gdshaderinc'))

$game = Join-Path ([System.IO.Path]::GetTempPath()) "water-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
New-Item -ItemType Directory $game | Out-Null
try {
    Set-Content -LiteralPath (Join-Path $game 'project.godot') -Value @('config_version=5', '', '[application]', '', 'config/name="Water"', '',
        '[display]', '', 'window/size/viewport_width=640', 'window/size/viewport_height=360', 'window/vsync/vsync_mode=0')
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'water/water.gd') -Destination $game
    foreach ($file in 'water.gdshader', 'water_waves.gdshaderinc', 'water_waves.gd', 'buoyancy.gd') {
        Copy-Item -LiteralPath (Join-Path $templates $file) -Destination $game
    }
    if (-not $env:GODOT_BIN -or -not (Test-Path -LiteralPath $env:GODOT_BIN)) {
        $null = & pwsh -NoProfile -NonInteractive -File $kit setup -Json -Quiet -Project (Join-Path $root 'examples/gdscript') 2>$null
        $env:GODOT_BIN = @(Get-ChildItem -LiteralPath $(if ($env:GODOT_TOOLS_DIR) { $env:GODOT_TOOLS_DIR } else { Join-Path $HOME '.hyperdot' }) -Recurse -File |
            Where-Object { $_.Name -match '^Godot_v[\d.]+-stable(_mono)?_(linux\.x86_64|linux\.arm64|win64\.exe)$' } | Sort-Object { $_.Name -match '_mono' } |
            Select-Object -First 1 | ForEach-Object FullName) | Select-Object -First 1
    }
    $godot = $env:GODOT_BIN
    # Twice: the first import registers WaterWaves (class_name) after the scripts that use it were parsed.
    & $godot --path $game --import --headless *> $null
    & $godot --path $game --import --headless *> $null

    $first = $true
    foreach ($renderer in @(@('forward_plus', 'vulkan'), @('mobile', 'vulkan'), @('gl_compatibility', 'opengl3'))) {
        $name = $renderer[0]
        $extra = @(if ($first) { '--', '--save', 'res://shore.tscn' })
        $out = @(& $godot --path $game --rendering-method $name --rendering-driver $renderer[1] --audio-driver Dummy --resolution 640x360 -s res://water.gd @extra 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
        $errors = @($out | Where-Object { $_ -match 'SHADER ERROR|^ERROR:|SCRIPT ERROR' })
        Assert-True ($code -eq 0 -and $errors.Count -eq 0) "$name draws the water without errors (exit $code$(if ($errors.Count) { ': ' + (($errors | Select-Object -First 5) -join ' | ') }))"
        $line = @($out | Where-Object { $_.StartsWith('WATER ') })
        if ($line.Count -eq 0) { Assert-True $false "$name reported its measurements ($(($out | Select-Object -Last 8) -join ' | '))"; continue }
        $run = $line[0].Substring(6) | ConvertFrom-Json
        if ($run.renderer -ne $name) { Assert-True $false "Godot ran $($run.renderer), not ${name}: no Vulkan here? (Linux: apt-get install mesa-vulkan-drivers)"; continue }

        if ($first) {
            # The CPU twin, the same on every renderer.
            $cpu = $run.cpu
            Assert-True ([double]$cpu.residual -lt 0.0001 -and (Test-Near $cpu.naive_error 0.19 0.03) -and (Test-Near $cpu.amplitude 0.55 0.01) -and (Test-Near $cpu.steepness 0.6 0.001)) "the rest point's search lands within 0.1 mm ($([math]::Round([double]$cpu.residual * 1000, 4)) mm), where displacement(p).y is off by $([math]::Round([double]$cpu.naive_error, 3)) m (amplitudes $([math]::Round([double]$cpu.amplitude, 2)) m, steepness $($cpu.steepness))"
            $off = @(for ($i = 0; $i -lt $points.Count; $i++) { if (-not (Test-Near $run.points[$i].height $points[$i].height 0.000001)) { "($($points[$i].x), $($points[$i].z)) at $($points[$i].t) s: $($run.points[$i].height)" } })
            Assert-True ($run.points.Count -eq $points.Count -and $off.Count -eq 0) "water_waves.gd gives points.json's heights$(if ($off.Count) { ': ' + ($off -join '; ') })"
            $wrong = @(foreach ($parameter in 'wave_a', 'wave_b', 'wave_c') {
                $m = [regex]::Match($include, "uniform vec4 $parameter = vec4\(([^)]*)\);")
                $quoted = @(if ($m.Success) { $m.Groups[1].Value.Split(',') | ForEach-Object { [double]::Parse($_.Trim(), [cultureinfo]::InvariantCulture) } })
                $mine = @($run.defaults.$parameter | ForEach-Object { [double]$_ })
                $differ = @(if ($quoted.Count -eq 4) { foreach ($k in 0..3) { if (-not (Test-Near $mine[$k] $quoted[$k] 0.000001)) { $k } } })
                if ($quoted.Count -ne 4 -or $differ.Count) { "$parameter ($($mine -join ', ') against $($quoted -join ', '))" }
            })
            Assert-True ($wrong.Count -eq 0) "water_waves.gd's default waves are the shader's$(if ($wrong.Count) { ': ' + ($wrong -join '; ') })"
            Assert-True (@($run.missing_names).Count -eq 0) "every class, property and setting water.md names exists in Godot, and TIME wraps at 3600 s$(if (@($run.missing_names).Count) { ': missing ' + (@($run.missing_names) -join ', ') })"
            Assert-True ($run.saved -eq 'OK') "the probe saved the shore scene for shot ($($run.saved))"
        }

        $gpu = $run.gpu
        Assert-True ([int]$gpu.columns -ge 100 -and [int]$gpu.missing -eq 0 -and [double]$gpu.max_error -le [double]$gpu.pixel -and [double]$gpu.naive_max_error -gt 10 * [double]$gpu.pixel) "${name}: the GPU's waves agree with the CPU within a pixel ($([math]::Round([double]$gpu.max_error * 1000, 1)) mm over $($gpu.columns) columns; a pixel is $([math]::Round([double]$gpu.pixel * 1000, 1)) mm), and with displacement(p).y they would not ($([math]::Round([double]$gpu.naive_max_error * 1000)) mm)"

        $s = $run.shore
        Assert-True ([int]$s.foam_pixels -ge 200 -and [int]$s.foam_pixels_shore_off * 5 -le [int]$s.foam_pixels -and [int]$s.foam_pixels_crests_low -gt 2 * [int]$s.foam_pixels) "${name}: foam at the shore ($($s.foam_pixels) pixels; $($s.foam_pixels_shore_off) with shore_foam 0) and on crests over crest_foam_height ($($s.foam_pixels_crests_low) at 0.05 m)"
        Assert-True ([int]$s.green_with[1] - [int]$s.green_without[1] -gt 40) "${name}: a green box under the water shows through it ($($s.green_with -join ',') with, $($s.green_without -join ',') without)"
        Assert-True ([int]$s.red_box_pixels -gt 100 -and [int]$s.red_smeared -le 2 -and [int]$s.red_smeared_without_test -ge 30) "${name}: refraction leaves the red box over the water off the water ($($s.red_smeared) pixels smeared; $($s.red_smeared_without_test) without the depth test)"

        $d = $run.depth
        $floor = @($d.floor | ForEach-Object { [int]$_ })
        $distances = @(foreach ($c in $d.colours) { $sum = 0; for ($k = 0; $k -lt 3; $k++) { $sum += [math]::Abs([int]$c[$k] - $floor[$k]) }; $sum })
        $rising = @(for ($i = 1; $i -lt $distances.Count; $i++) { if ($distances[$i] -le $distances[$i - 1]) { $i } }).Count -eq 0
        $moved = @(for ($i = 0; $i -lt $d.colours.Count; $i++) { for ($k = 0; $k -lt 3; $k++) { if (-not (Test-Near $d.colours[$i][$k] $d.other_planes[$i][$k] 2)) { "$($d.depths[$i]) m" } } })
        Assert-True ($rising -and $distances[-1] -gt 100) "${name}: the colour leaves the floor's as the water deepens ($($d.depths -join ', ') m: $($distances -join ', '))"
        Assert-True ($moved.Count -eq 0) "${name}: the colour by depth is the same with near 0.5 and far 60 as with 0.05 and 4000$(if ($moved.Count) { ': not at ' + (($moved | Select-Object -Unique) -join ', ') })"
        Write-Host "       ${name}: the shore costs $([math]::Round([double]$run.cost.water_ms, 2)) ms with the water, $([math]::Round([double]$run.cost.plain_ms, 2)) ms with a StandardMaterial3D plane (software renderer: CPU time)"
        $first = $false
    }

    # Buoyancy: physics only, headless at a fixed 60 frames a second (faster than real time, the same steps).
    $out = @(& $godot --headless --fixed-fps 60 --path $game -s res://water.gd -- --buoyancy 2>&1 | ForEach-Object { "$_" })
    $line = @($out | Where-Object { $_.StartsWith('WATER ') })
    if ($line.Count -eq 0) { Assert-True $false "buoyancy reported ($(($out | Select-Object -Last 8) -join ' | '))" } else {
        $b = ($line[0].Substring(6) | ConvertFrom-Json).buoyancy
        Assert-True ((Test-Near $b.ballast.mean_gap 0.25 0.05) -and [double]$b.ballast.lowest_up -gt 0.6 -and [double]$b.ballast.max_off -lt 0.5 -and [int]$b.ballast.samples -ge 400) "buoyancy.gd floats a ballasted 1 m box with its centre $([math]::Round([double]$b.ballast.mean_gap, 3)) m over the waves (0.25 designed, at most $([math]::Round([double]$b.ballast.max_off, 2)) m off), never tipped past $([math]::Round([math]::Acos([double]$b.ballast.lowest_up) * 180 / [math]::PI)) degrees"
        Assert-True ([double]$b.no_ballast.lowest_up -lt 0) "without ballast the waves roll it over (up $([math]::Round([double]$b.no_ballast.lowest_up, 2)))"
        Assert-True ([bool]$b.ballast.under_below -and -not [bool]$b.ballast.under_above) "is_under is true 5 cm under the surface and false 5 cm over it"
    }

    # shot draws the shore scene with its WaterWaves node (into a folder outside the project, which Godot would import).
    $shots = "$game-shots"
    $shot = pwsh -NoProfile -NonInteractive -File $kit shot -Json -Quiet -Project $game -Scene res://shore.tscn -Output $shots -Results (Join-Path $game 'r') 2>$null | ConvertFrom-Json
    $file = if ($shot -and $shot.PSObject.Properties['shots'] -and @($shot.shots).Count) { @($shot.shots)[0].file } else { $null }
    Assert-True ($shot -and [bool]$shot.ok -and $file -and (Test-Path -LiteralPath $file)) "shot draws the shore ($(if ($file) { Split-Path -Leaf $file } elseif ($shot -and $shot.PSObject.Properties['error']) { "$($shot.error.code) $($shot.error.message)" }))"

    # Every number the skill quotes about the CPU and GPU agreement is the one measured above.
    foreach ($quote in '19 cm', '0.1 mm', '8 mm', '0.25 m', 'at least 30', '0.55 m') {
        Assert-True ($skill.Contains($quote)) "the skill quotes $quote"
    }
} finally {
    foreach ($dir in $game, "$game-shots") { if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force } }
}
if ($failures.Count) { Write-Host "$($failures.Count) water check(s) failed"; exit 1 }
Write-Host 'water self-test passed'
exit 0
