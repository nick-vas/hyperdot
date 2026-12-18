#!/usr/bin/env pwsh
# game-audio's space.md (#417) and the templates in ci/godot/templates/audio, measured in Godot 4.8:
#   - tests/audio-space/space.gd under Movie Maker (a display and OpenGL; the mix is the same every run): the attenuation
#     models per doubling of distance, max_distance's fade, Godot's defaults (unit_size 10, max_db 3, the centre pan's
#     3 dB), panning_strength, the distance filter, a low-pass bus for occlusion, Doppler towards and away at a tenth of
#     the speed of sound and with tracking off, and an Area3D's reverb bus with area_mask at its default 0 and at 1;
#   - tests/audio-space/patterns.gd headless: footsteps.gd over five floors naming their surface five ways and a gap, and
#     soundscape.gd's one-shots inside their intervals, distances and heights, the same with one seed.
# tests/Test-AudioSpaceCs.ps1 runs the C# twins. Every number checked here is one space.md quotes.
# Needs Godot (GODOT_BIN, or the kit installs it) and a display (DISPLAY=:99 with Xvfb on Linux).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
function Test-Near([double]$Value, [double]$Want, [double]$Within) { return [math]::Abs($Value - $Want) -le $Within }
function Get-Db([double]$Linear) { return 20 * [math]::Log10($Linear) }
if ($IsLinux -and -not $env:DISPLAY) { Write-Host 'FAILED no display: start Xvfb :99 and set DISPLAY=:99'; exit 1 }

$skill = [System.IO.File]::ReadAllText((Join-Path $root '.agents/skills/game-audio/space.md'))
$game = Join-Path ([System.IO.Path]::GetTempPath()) "audio-space-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
New-Item -ItemType Directory $game | Out-Null
try {
    Set-Content -LiteralPath (Join-Path $game 'project.godot') -Value @('config_version=5', '', '[application]', '', 'config/name="AudioSpace"')
    foreach ($file in 'space.gd', 'patterns.gd') { Copy-Item -LiteralPath (Join-Path $PSScriptRoot "audio-space/$file") -Destination $game }
    foreach ($file in 'footsteps.gd', 'soundscape.gd') { Copy-Item -LiteralPath (Join-Path $root "ci/godot/templates/audio/$file") -Destination $game }
    if (-not $env:GODOT_BIN -or -not (Test-Path -LiteralPath $env:GODOT_BIN)) {
        $null = & pwsh -NoProfile -NonInteractive -File $kit setup -Json -Quiet -Project (Join-Path $root 'examples/gdscript') 2>$null
        $env:GODOT_BIN = @(Get-ChildItem -LiteralPath $(if ($env:GODOT_TOOLS_DIR) { $env:GODOT_TOOLS_DIR } else { Join-Path $HOME '.hyperdot' }) -Recurse -File |
            Where-Object { $_.Name -match '^Godot_v[\d.]+-stable(_mono)?_(linux\.x86_64|linux\.arm64|win64\.exe)$' } | Sort-Object { $_.Name -match '_mono' } |
            Select-Object -First 1 | ForEach-Object FullName) | Select-Object -First 1
    }
    $godot = $env:GODOT_BIN
    & $godot --path $game --import --headless *> $null

    # Sound in space, under Movie Maker.
    $movie = Join-Path $game 'space.avi'
    $out = @(& $godot --path $game --rendering-driver opengl3 --resolution 64x64 --audio-driver Dummy --write-movie $movie --fixed-fps 60 -s res://space.gd 2>&1 | ForEach-Object { "$_" })
    $errors = @($out | Where-Object { $_ -match '^ERROR:|SCRIPT ERROR' })
    $line = @($out | Where-Object { $_.StartsWith('SPACE ') })
    Assert-True ($line.Count -eq 1 -and $errors.Count -eq 0) "space.gd measured the mix without errors$(if ($errors.Count -or -not $line.Count) { ': ' + ((@($errors) + @($out | Select-Object -Last 5)) -join ' | ') })"
    if ($line.Count) {
        $s = $line[0].Substring(6) | ConvertFrom-Json
        $n = $s.names
        Assert-True (@($n.missing).Count -eq 0 -and [int]$n.doppler_player -eq 0 -and [int]$n.doppler_camera -eq 0 -and [double]$n.reverb_dry -eq 1) "every class, property and setting space.md names exists; doppler_tracking is off on the player and the camera, and AudioEffectReverb's dry is 1$(if (@($n.missing).Count) { ': missing ' + (@($n.missing) -join ', ') })"
        Assert-True ((Test-Near $s.plain.left 0 0.1) -and (Test-Near $s.plain.right 0 0.1) -and (Test-Near $s.plain.hz 440 3)) "the plain tone is the reference: 0 dB both sides at 440 Hz ($($s.plain.left), $($s.plain.right), $($s.plain.hz) Hz)"

        $perDoubling = [ordered]@{ inverse = 6.02; inverse_square = 12.04; logarithmic = 13.86; disabled = 0 }
        foreach ($model in $perDoubling.Keys) {
            $levels = @($s.attenuation.$model | ForEach-Object { [double]$_ })
            $off = @(for ($i = 0; $i -lt $levels.Count; $i++) { if (-not (Test-Near $levels[$i] (-3.01 - $perDoubling[$model] * $i) 0.15)) { "$([math]::Pow(2, $i)) m: $($levels[$i])" } })
            Assert-True ($levels.Count -eq 5 -and $off.Count -eq 0) "${model}: -3.01 dB at unit_size, then $($perDoubling[$model]) dB less per doubling ($($levels -join ', '))$(if ($off.Count) { ': ' + ($off -join '; ') })"
        }
        $none = @($s.max_distance.none | ForEach-Object { [double]$_ })
        $limited = @($s.max_distance.'20' | ForEach-Object { [double]$_ })
        $distances = @(5, 10, 15, 19)
        $fade = @(for ($i = 0; $i -lt 4; $i++) { if (-not (Test-Near ($limited[$i] - $none[$i]) (Get-Db (1 - $distances[$i] / 20)) 0.15)) { "$($distances[$i]) m: $([math]::Round($limited[$i] - $none[$i], 2))" } })
        Assert-True ($fade.Count -eq 0 -and $limited[4] -lt -100) "max_distance 20 fades by 20 log10(1 - d / 20) (-2.5 dB at 5 m, -6 at 10, -12 at 15) and is silent past it ($(@(for ($i = 0; $i -lt 4; $i++) { [math]::Round($limited[$i] - $none[$i], 2) }) -join ', '); $($limited[4]) at 21 m)"

        $d = $s.defaults
        $levels = @($d.levels_1_4_8_20_40 | ForEach-Object { [double]$_ })
        Assert-True ([double]$d.unit_size -eq 10 -and [double]$d.max_db -eq 3 -and [double]$d.panning_strength -eq 1 -and [double]$d.project_panning_strength -eq 0.5 -and [double]$d.attenuation_filter_cutoff_hz -eq 5000 -and [double]$d.max_distance -eq 0) "Godot's defaults: unit_size 10, max_db 3, panning_strength 1 (project 3d_panning_strength 0.5), attenuation_filter_cutoff_hz 5000, max_distance 0"
        Assert-True ((Test-Near $levels[0] 0 0.1) -and (Test-Near $levels[1] 0 0.1) -and (Test-Near $levels[2] -1.07 0.1) -and (Test-Near $levels[3] -9.03 0.1) -and (Test-Near $levels[4] -15.05 0.1) -and (Test-Near $d.max_db_0_at_1 -3.01 0.1)) "with the defaults a centred sound is 0 dB out to about 7 m (max_db's 3 less the centre's 3), -1.07 at 8 m, -9.03 at 20 and -15.05 at 40; max_db 0 makes it -3 up close ($($levels -join ', '); $($d.max_db_0_at_1))"
        $p = $s.panning
        Assert-True ((Test-Near $p.'0.0'[0] -3.01 0.15) -and (Test-Near $p.'0.0'[1] -3.01 0.15) -and (Test-Near $p.'1.0'[0] -6.99 0.2) -and (Test-Near $p.'1.0'[1] -0.97 0.2) -and [double]$p.'2.0'[0] -lt -100 -and (Test-Near $p.'2.0'[1] 0 0.15)) "a sound to the right: panning_strength 0 gives -3/-3 dB, 1 (the default) -7/-1, 2 silences the left ($($p.'0.0' -join '/'), $($p.'1.0' -join '/'), $($p.'2.0' -join '/'))"
        $f = $s.filter
        Assert-True (@($f.'200' | Where-Object { [double]$_ -lt -0.2 }).Count -eq 0 -and [double]$f.'6000'[0] -gt -0.5 -and (Test-Near $f.'6000'[1] -22 1.5) -and (Test-Near $f.'6000'[2] -26 1.5)) "the distance filter leaves 200 Hz alone and takes 6 kHz down by about 22 dB at 40 m and 26 at 160 (none at 10 m; $($f.'200' -join ', '); $($f.'6000' -join ', '))"
        $o = $s.occlusion
        Assert-True ([double]$o.'200' -gt -1 -and (Test-Near $o.'4000' -29 2)) "an Occluded bus with an 800 Hz AudioEffectLowPassFilter keeps 200 Hz ($($o.'200') dB) and cuts 4 kHz ($($o.'4000') dB)"
        $dp = $s.doppler
        $towards = 440 * 343 / (343 - 34.3)
        $away = 440 * 343 / (343 + 34.3)
        Assert-True ((Test-Near $dp.physics_towards $towards 2) -and (Test-Near $dp.physics_away $away 2) -and (Test-Near $dp.off_towards 440 2) -and (Test-Near $dp.off_away 440 2)) "Doppler at 34.3 m/s with doppler_tracking PHYSICS_STEP on the player and the camera: 440 Hz is heard at $($dp.physics_towards) coming ($([math]::Round($towards, 1)) by 343 m/s) and $($dp.physics_away) going ($([math]::Round($away, 1))); off, $($dp.off_towards) and $($dp.off_away)"
        Assert-True ((Test-Near $dp.player_towards $towards 2) -and (Test-Near $dp.player_away $away 2) -and (Test-Near $dp.camera_towards 440 2) -and (Test-Near $dp.camera_away 440 2)) "the player's doppler_tracking is what shifts it: on the player alone $($dp.player_towards) and $($dp.player_away) Hz, on the camera alone $($dp.camera_towards) and $($dp.camera_away)"
        $r = $s.reverb
        Assert-True ([int]$r.area_mask_default -eq 0 -and [double]$r.mask0_inside.room -lt -100 -and (Test-Near $r.mask0_inside.master 0 0.1)) "area_mask is 0 by default, and an Area3D's reverb bus then takes nothing from a sound inside it (Room $($r.mask0_inside.room) dB)"
        $half = Get-Db 0.5
        Assert-True ((Test-Near $r.mask1_inside.room $half 0.15) -and (Test-Near $r.mask1_inside.master $half 0.15) -and [double]$r.mask1_outside.room -lt -100) "with area_mask 1 the area sends the sound to Room at reverb_bus_amount 0.5 ($($r.mask1_inside.room) dB) instead of its own bus: the mix has only Room's ($($r.mask1_inside.master) dB); outside it, nothing"
    }

    # Footsteps and the soundscape, headless.
    $out = @(& $godot --headless --fixed-fps 60 --path $game -s res://patterns.gd 2>&1 | ForEach-Object { "$_" })
    $errors = @($out | Where-Object { $_ -match '^ERROR:|SCRIPT ERROR' })
    $line = @($out | Where-Object { $_.StartsWith('PATTERNS ') })
    Assert-True ($line.Count -eq 1 -and $errors.Count -eq 0) "patterns.gd ran without errors$(if ($errors.Count -or -not $line.Count) { ': ' + ((@($errors) + @($out | Select-Object -Last 5)) -join ' | ') })"
    if ($line.Count) {
        $pt = $line[0].Substring(9) | ConvertFrom-Json
        $steps = @($pt.footsteps.steps)
        $wrong = @(foreach ($step in $steps) {
            $x = [double]$step.x
            $want = if ($x -lt 4) { 'grass' } elseif ($x -lt 8) { 'wood' } elseif ($x -lt 12) { 'stone' } elseif ($x -lt 16) { 'metal' } elseif ($x -lt 20) { 'default' } elseif ($x -lt 22) { '' } else { 'grass' }
            if ($step.surface -ne $want -or $step.stream -ne $want -or -not [bool]$step.playing) { "$x m: $($step.surface)/$($step.stream)" }
        })
        $order = @($pt.footsteps.order) -join ', '
        Assert-True ($order -eq 'grass, grass, wood, stone') "surface_of takes metadata over a group and a material, metadata over a GridMap item, a GridMap item over a group, and a group over a material ($order)"
        Assert-True ([int]$pt.footsteps.stride_off -eq 0 -and [int]$pt.footsteps.stride_back -eq 3) "stride 0 plays no steps over 1 m ($($pt.footsteps.stride_off)), and set back to 0.7 the steps come back (3 over 2.3 m: $($pt.footsteps.stride_back))"
        Assert-True ($wrong.Count -eq 0 -and $steps.Count -eq 33) "footsteps.gd: $($steps.Count) steps over 23.5 m of floor at a 0.7 m stride, each with the sound of the floor under it named by metadata, a GridMap item, a group, a physics material or nothing (default), none over the gap$(if ($wrong.Count) { ': ' + ($wrong -join '; ') })"
        $sc = $pt.soundscape
        $gaps = @($sc.gaps | ForEach-Object { [double]$_ })
        $shots = @($sc.shots)
        $outside = @($shots | Where-Object { [double]$_.distance -lt 4.999 -or [double]$_.distance -gt 20.001 -or [double]$_.height -lt -0.001 -or [double]$_.height -gt 6.001 })
        Assert-True ([int]$sc.count -eq 14 -and @($gaps | Where-Object { $_ -lt 3.99 -or $_ -gt 12.02 }).Count -eq 0 -and $outside.Count -eq 0 -and [bool]$sc.same_with_seed -and @($sc.beds_playing | Where-Object { -not $_ }).Count -eq 0) "soundscape.gd: $($sc.count) one-shots in 120 s, every gap 4 to 12 s ($(($gaps | Measure-Object -Minimum).Minimum) to $(($gaps | Measure-Object -Maximum).Maximum)), 5 to 20 m away and 0 to 6 m up, its bed playing, the same with one seed"
        $starts = @($sc.bed_starts | ForEach-Object { [double]$_ })
        Assert-True ($starts.Count -eq 2 -and @($starts | Where-Object { $_ -lt [double]$sc.bed_expected -or $_ -gt [double]$sc.bed_expected + 0.02 }).Count -eq 0) "each bed starts at the seed's random point ($($sc.bed_expected) s into its 0.1 s stream, read a mix later: $($starts -join ', ')), and a null bed is skipped"
        Assert-True ([int]$sc.in_hitch -eq 1 -and [int]$sc.after_hitch -eq 0) "after a 30 s hitch the soundscape plays one one-shot ($($sc.in_hitch)), not the ones it skipped (then $($sc.after_hitch) in the next second)"
    }

    foreach ($quote in '6.02 dB', '12.04 dB', '13.86 dB', '-1.07 dB', 'about 7 m', 'area_mask', 'about 489 Hz', '488.9', 'about 400', '400.0', '22 dB', 'about 29 dB', 'under 1 dB', '0.7 m', '33 steps', '14 one-shots', 'on the player alone', '-6.02 dB', '-7 dB left and -1 dB right') {
        Assert-True ($skill.Contains($quote)) "space.md quotes $quote"
    }
} finally {
    if (Test-Path -LiteralPath $game) { Remove-Item -LiteralPath $game -Recurse -Force }
}
if ($failures.Count) { Write-Host "$($failures.Count) audio space check(s) failed"; exit 1 }
Write-Host 'audio space self-test passed'
exit 0
