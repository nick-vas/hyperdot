#!/usr/bin/env pwsh
# The lighting skill's atmosphere page (.agents/skills/lighting/atmosphere.md, #411) and the templates in
# ci/godot/templates/atmosphere, measured in Godot 4.8 under Forward+ and Mobile (Vulkan) and Compatibility:
#   - tests/atmosphere/atmosphere.gd: which fog each renderer draws (exponential, depth, height, volumetric, a FogVolume,
#     fog only inside the volume) and the warnings it prints for the rest; god rays from the sun's volumetric fog energy;
#     the GPU's wind and cloud cover (tests/atmosphere/readback.gdshader) against wind.gd and clouds.gd; the share of an
#     upward view that clouds_sky.gdshader covers at each coverage; cloud_shadow.gdshader's light on the ground against
#     clouds.gd's light_at(); the CPU twins at fixed points (tests/Test-AtmosphereCs.ps1 expects the same from the C#
#     ones); and the names and defaults the page quotes;
#   - shot on tests/atmosphere/physical.tscn and procedural.tscn: the fog, sky, FogVolume and light values it records
#     where a scene writes none are the defaults art assumes (lib/Art.ps1), so a Grading row reads the same both ways.
# tests/Test-Art.ps1 checks art's reading of them and tests/Test-DoctorFixture.ps1 the renderer rule. Every number checked
# here is one the page quotes. Needs Godot (GODOT_BIN, or the kit installs it), a display (DISPLAY on Linux) and Vulkan
# (Linux without a GPU: Mesa's lavapipe, apt-get install mesa-vulkan-drivers).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = [System.Collections.Generic.List[string]]::new()
function Test-Near([double]$Value, [double]$Want, [double]$Within) { return [math]::Abs($Value - $Want) -le $Within }
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
foreach ($lib in 'Common', 'Assets', 'Palette', 'Art') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }

if ($IsLinux -and -not $env:DISPLAY) { throw 'Test-Atmosphere needs a display: start Xvfb :99 and set DISPLAY=:99' }
$page = [System.IO.File]::ReadAllText((Join-Path $root '.agents/skills/lighting/atmosphere.md')) -replace '\s+', ' '
$skill = [System.IO.File]::ReadAllText((Join-Path $root '.agents/skills/lighting/SKILL.md'))
$game = Join-Path ([System.IO.Path]::GetTempPath()) "atmosphere-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
New-Item -ItemType Directory $game | Out-Null
try {
    Set-Content -LiteralPath (Join-Path $game 'project.godot') -Value @('config_version=5', '', '[application]', '', 'config/name="Atmosphere"')
    Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'atmosphere') -File | Copy-Item -Destination $game
    Get-ChildItem -LiteralPath (Join-Path $root 'ci/godot/templates/atmosphere') -File | Where-Object Extension -ne '.cs' | Copy-Item -Destination $game
    if (-not $env:GODOT_BIN -or -not (Test-Path -LiteralPath $env:GODOT_BIN)) {
        $null = & pwsh -NoProfile -NonInteractive -File $kit setup -Json -Quiet -Project (Join-Path $root 'examples/gdscript') 2>$null
        $env:GODOT_BIN = @(Get-ChildItem -LiteralPath $(if ($env:GODOT_TOOLS_DIR) { $env:GODOT_TOOLS_DIR } else { Join-Path $HOME '.hyperdot' }) -Recurse -File |
            Where-Object { $_.Name -match '^Godot_v[\d.]+-stable(_mono)?_(linux\.x86_64|linux\.arm64|win64\.exe)$' } | Sort-Object { $_.Name -match '_mono' } |
            Select-Object -First 1 | ForEach-Object FullName) | Select-Object -First 1
    }
    $godot = $env:GODOT_BIN
    & $godot --path $game --import --headless *> $null

    # The CPU twins at fixed points, as tests/atmosphere-fixture-cs/test/AtmosphereTest.cs expects them.
    $cpuWant = '5.328,-3.0761,0.0381,0,0.8433|6.9894,-4.0353,0.5177,0,1|7.0309,-4.0593,0.5296,0.5314,0.4'
    $fogWarning = 'Volumetric fog is only available when using the Forward+ renderer.'
    foreach ($renderer in @(@('forward_plus', 'vulkan'), @('mobile', 'vulkan'), @('gl_compatibility', 'opengl3'))) {
        $name = $renderer[0]
        $out = @(& $godot --path $game --rendering-method $name --rendering-driver $renderer[1] --audio-driver Dummy --resolution 640x360 -s res://atmosphere.gd 2>&1 | ForEach-Object { "$_" })
        # The renderers that skip volumetric fog say so; Compatibility cannot compile a FogVolume's fog shader. Nothing else.
        $expected = if ($name -eq 'gl_compatibility') { '^ERROR: shader type fog not supported in OpenGL renderer$' } else { '^$' }
        $errors = @($out | Where-Object { $_ -match '^ERROR:|SCRIPT ERROR|SHADER ERROR' -and $_ -notmatch $expected })
        $line = @($out | Where-Object { $_.StartsWith('ATMOSPHERE ') })
        Assert-True ($line.Count -eq 1 -and $errors.Count -eq 0) "atmosphere.gd ran on $name without other errors$(if ($errors.Count -or -not $line.Count) { ': ' + ((@($errors) + @($out | Select-Object -Last 5)) -join ' | ') })"
        if (-not $line.Count) { continue }
        $a = $line[0].Substring(11) | ConvertFrom-Json
        if ($a.renderer -ne $name) { Assert-True $false "Godot ran $($a.renderer), not ${name}: no Vulkan here? (Linux: apt-get install mesa-vulkan-drivers)"; continue }
        $warned = @($out | Where-Object { $_.Contains($fogWarning) }).Count -gt 0
        Assert-True ($warned -eq ($name -ne 'forward_plus')) "${name}: Godot $(if ($name -eq 'forward_plus') { 'does not warn' } else { 'warns' }) that volumetric fog is Forward+ only"
        $f = $a.fog
        $none = [double]$f.none
        Assert-True ([double]$f.exponential -gt 1.2 * $none -and [double]$f.depth -gt 1.2 * $none -and [double]$f.height -gt 1.2 * $none) "${name}: exponential, depth and height fog draw ($($f.exponential), $($f.depth), $($f.height) against $none)"
        Assert-True ([double]$f.fog_volume_alone -eq $none) "${name}: a FogVolume with the Environment's volumetric fog off draws nothing ($($f.fog_volume_alone))"
        if ($name -eq 'forward_plus') {
            Assert-True ([double]$f.volumetric -gt 1.3 * $none -and [double]$f.fog_volume -gt [double]$f.volumetric * 0.9) "forward_plus: volumetric fog draws ($($f.volumetric) against $none), and with a FogVolume ($($f.fog_volume))"
            Assert-True ((Test-Near $f.volumetric 0.49 0.03) -and (Test-Near $f.volumetric_no_sun 0.18 0.03)) "forward_plus: the sun's volumetric fog energy lights the fog: $($f.volumetric) with it, $($f.volumetric_no_sun) at 0"
            Assert-True ([double]$f.volume_only -gt 1.1 * [double]$f.density_zero) "forward_plus: with the Environment's density at 0 the FogVolume still draws ($($f.volume_only) against $($f.density_zero))"
        } else {
            Assert-True ([double]$f.volumetric -eq $none -and [double]$f.volumetric_no_sun -eq $none -and [double]$f.fog_volume -eq $none) "${name}: volumetric fog and a FogVolume draw nothing ($($f.volumetric), $($f.fog_volume) against $none)"
        }
        $r = $a.readback
        Assert-True ([int]$r.samples -eq 880 -and [double]$r.speed_error -le 0.1 -and [double]$r.cover_error -le 0.01 -and [double]$r.gust_error -le 0.01) "${name}: the GPU's wind and cloud cover agree with wind.gd and clouds.gd (speed within $($r.speed_error) m/s, cover $($r.cover_error), gust $($r.gust_error), over $($r.samples) points)"
        $s = $a.sky
        Assert-True ([double]$s.'0.0' -eq 0 -and [double]$s.'0.3' -ge 0.05 -and [double]$s.'0.3' -le 0.15 -and [double]$s.'0.6' -ge 0.75 -and [double]$s.'0.6' -le 0.9 -and [double]$s.'0.9' -ge 0.99) "${name}: an upward view is cloud $($s.'0.0'), $($s.'0.3'), $($s.'0.6'), $($s.'0.9') at coverage 0, 0.3, 0.6, 0.9"
        $sh = $a.shadows
        Assert-True ([int]$sh.shaded -ge 100 -and [int]$sh.open -ge 100 -and [double]$sh.p95_error -le 0.02 -and [double]$sh.shaded_luma -lt 0.6 * [double]$sh.open_luma) "${name}: the clouds' shadows fall where clouds.gd says (95% of $([int]$sh.shaded + [int]$sh.open)+ samples within $($sh.p95_error) of light_at(); shaded $($sh.shaded_luma) against open $($sh.open_luma))"
        $rad = $a.radiance
        $stale = @(foreach ($m in 'automatic', 'realtime') { $v = @($rad."${m}_global"); if (-not ((Test-Near $v[0] 0.15 0.01) -and (Test-Near $v[1] $v[0] 0.01))) { "${m}_global $($v -join '->')" } })
        $fresh = @(foreach ($m in 'automatic_material', 'automatic_camera', 'realtime_material', 'realtime_camera') { $v = @($rad.$m); if (-not ((Test-Near $v[0] 0.15 0.01) -and (Test-Near $v[1] 0.95 0.02))) { "$m $($v -join '->')" } })
        Assert-True ($stale.Count -eq 0 -and $fresh.Count -eq 0) "${name}: a mirror ball keeps the clear sky (about 0.15) when only the clouds' global changes, and shows the clouds (about 0.95) when the sky's material is touched or the camera moves, Automatic and Real-Time alike$(if ($stale.Count + $fresh.Count) { ': ' + ((@($stale) + @($fresh)) -join ', ') })"
        $cpu = (@($a.cpu | ForEach-Object { (@($_) | ForEach-Object { [string]([double]$_) }) -join ',' })) -join '|'
        Assert-True ($cpu -eq $cpuWant) "${name}: wind.gd and clouds.gd give the numbers the C# twins are held to ($cpu)"
        Assert-True ((@($a.wind.direction_60) -join ',') -eq '0.866,-0.5') "${name}: direction_degrees 60 blows toward (0.866, -0.5) in x, z"
        $n = $a.names
        $d = $n.defaults
        Assert-True (@($n.missing).Count -eq 0) "${name}: every class and property the page names exists$(if (@($n.missing).Count) { ': missing ' + (@($n.missing) -join ', ') })"
        Assert-True ((Test-Near $d.fog_density 0.01 1e-6) -and [double]$d.fog_depth_begin -eq 10 -and [double]$d.fog_depth_end -eq 100 -and (Test-Near $d.volumetric_fog_density 0.05 1e-6) -and [double]$d.volumetric_fog_length -eq 64 -and (Test-Near $d.volumetric_fog_temporal_reprojection_amount 0.9 1e-6) -and [double]$d.turbidity -eq 10 -and [double]$d.rayleigh_coefficient -eq 2 -and (Test-Near $d.mie_coefficient 0.005 1e-6) -and [double]$d.light_volumetric_fog_energy -eq 1 -and [int]$d.sky_process_mode -eq 0) "${name}: the defaults the page quotes"
    }

    # shot records, where the scenes write nothing, the defaults art assumes.
    $shots = Join-Path $game 'shots'
    $doc = pwsh -NoProfile -NonInteractive -File $kit shot -Json -Project $game -Scene res://physical.tscn,res://procedural.tscn -Resolution 320x180 -Frames 5 -Output $shots 2>$null | ConvertFrom-Json
    Assert-True ($doc -and $doc.ok -and @($doc.shots).Count -eq 2) "shot took both scenes$(if ($doc -and -not $doc.ok) { ': ' + $doc.error.message })"
    if ($doc -and $doc.ok) {
        $differ = [System.Collections.Generic.List[string]]::new()
        $compare = {
            param([string]$What, $Recorded, [hashtable]$Defaults)
            foreach ($key in $Defaults.Keys) {
                $want = $Defaults[$key]
                if (-not $Recorded.PSObject.Properties[$key]) { $differ.Add("$What.$key missing"); continue }
                $got = $Recorded.$key
                $same = if ($want -is [bool] -or $want -is [string]) { "$got" -eq "$want" } else { $got -isnot [string] -and [math]::Abs([double]$got - [double]$want) -lt 1e-5 }
                if (-not $same) { $differ.Add("$What.$key shot $got, art $want") }
            }
        }
        $fogKeys = @{}
        foreach ($key in $script:ArtGradingDefaults.Environment.Keys) { if ($key -like 'fog_*' -or $key -like 'volumetric_fog_*') { $fogKeys[$key] = $script:ArtGradingDefaults.Environment[$key] } }
        foreach ($shot in @($doc.shots)) {
            $look = Get-Content -LiteralPath $shot.look.file -Raw | ConvertFrom-Json
            & $compare "$($shot.scene) Environment" $look.environment.values $fogKeys
            & $compare "$($shot.scene) $($look.sky.class)" $look.sky.values $script:ArtGradingDefaults[$look.sky.class]
            if ($shot.scene -match 'physical') {
                & $compare 'DirectionalLight3D' @($look.lights)[0].values @{ light_volumetric_fog_energy = $script:ArtGradingDefaults.Light3D.light_volumetric_fog_energy }
                Assert-True (@($look.fogVolumes).Count -eq 1) "shot records the FogVolume ($(@($look.fogVolumes).Count))"
                if (@($look.fogVolumes).Count) {
                    & $compare 'FogVolume' $look.fogVolumes[0].values $script:ArtGradingDefaults.FogVolume
                    & $compare 'FogMaterial' $look.fogVolumes[0].values $script:ArtGradingDefaults.FogMaterial
                }
            } else {
                Assert-True (@($look.PSObject.Properties.Name) -contains 'fogVolumes' -and @($look.fogVolumes).Count -eq 0) 'a scene with no FogVolume records none'
            }
        }
        Assert-True ($differ.Count -eq 0) "shot and art agree on the fog, sky, FogVolume and light defaults$(if ($differ.Count) { ': ' + ($differ -join '; ') })"
    }

    foreach ($quote in 'Volumetric fog is only available when using the Forward+ renderer.', 'shader type fog not supported in OpenGL renderer',
        '`fog_density` 0.01', '`fog_depth_begin` 10 to `fog_depth_end` 100 m', '`volumetric_fog_density` 0.05', '`volumetric_fog_length` 64 m', 'at 0.9',
        '`light_volumetric_fog_energy` (1 by default)', '0.49 with it and', '0.18 with', '`turbidity` 10', '`rayleigh_coefficient` 2', '`mie_coefficient` 0.005',
        '| `coverage` | 0.45 |', '| `cloud_size` | 600 m |', '| `height` | 1500 m |', '| `softness` | 0.15 |', 'between 5% and 15%',
        '(75% to 90%)', '95% of the', 'within 2% of it', 'within 0.01', 'within 0.1 m/s', '(about 0.15 before and after)', '(about 0.95)', 'Automatic (the default) or Real-Time alike', '24 m long', '0 blows toward -Z, 90 toward', 'GPUParticlesCollisionHeightField3D',
        '`collision_base_size`', '`night_sky`', 'Shader Globals', '`addons-status.json`') {
        Assert-True ($page.Contains($quote)) "atmosphere.md quotes $quote"
    }
    Assert-True ($skill.Contains('[atmosphere.md](atmosphere.md)')) 'the lighting skill links atmosphere.md'
} finally {
    if (Test-Path -LiteralPath $game) { Remove-Item -LiteralPath $game -Recurse -Force }
}
if ($failures.Count) { Write-Host "$($failures.Count) atmosphere check(s) failed"; exit 1 }
Write-Host 'atmosphere self-test passed'
exit 0
