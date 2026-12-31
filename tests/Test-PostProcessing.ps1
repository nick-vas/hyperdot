#!/usr/bin/env pwsh
# The post-processing section of godot-shaders-vfx (#414, .agents/skills/godot-shaders-vfx/post-processing.md) drawn,
# under Forward+ and Mobile (Vulkan) and Compatibility (OpenGL), by tests/postprocessing/post.gd:
#   - the tonemapping table and the bright red, AgX's white and contrast, Mobile clipping at 2, and Compatibility taking an
#     unshaded shader's ALBEDO as displayed;
#   - exposure: tonemap_exposure and exposure_multiplier double the light, ISO and the physical camera do nothing with
#     physical light units off; with them on (a second run, with an override.cfg) the lux table and each stop;
#   - glow from lit, emissive and unshaded surfaces (the skill's table), the adjustments, a 1D and a 3D LUT, and the kit's neutral
#     LUT imported as a Texture3D moving each channel by (v - 0.5) / 31;
#   - the physical camera's field of view; which renderer draws MSAA, FXAA, SMAA, TAA, FSR and depth of field, and that
#     Godot warns about the ones it does not; a Compositor effect's callback;
#   - the templates in ci/godot/templates/post: the vignette, film grain, chromatic aberration and sharpening shaders, and
#     dynamic_resolution.gd, against a model GPU and live;
#   - art's Grading defaults for Environment and the CameraAttributes classes equal Godot's, and every Class.property the
#     skill names exists.
# Costs are printed, not checked: on Mesa's software renderers they are CPU times. tests/Test-PostProcessingCs.ps1 runs the
# C# twin of the dynamic resolution node.
# Needs Godot (GODOT_BIN, or the kit installs it), a display (DISPLAY=:99 with Xvfb on Linux) and Vulkan (a GPU driver, or
# Mesa's lavapipe: apt-get install mesa-vulkan-drivers).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
function Test-Near([double]$Value, [double]$Want, [double]$Within) { return [math]::Abs($Value - $Want) -le $Within }
if ($IsLinux -and -not $env:DISPLAY) { Write-Host 'FAILED no display: start Xvfb :99 and set DISPLAY=:99'; exit 1 }
. (Join-Path $root 'ci/godot/lib/Common.ps1')
. (Join-Path $root 'ci/godot/lib/Art.ps1')

$skillFile = Join-Path $root '.agents/skills/godot-shaders-vfx/post-processing.md'
$skill = [System.IO.File]::ReadAllLines($skillFile)
# A table's rows from the skill, by the text of its header's first cell: each row as its cells.
function Get-SkillTable([string]$FirstHeader) {
    $rows = [System.Collections.Generic.List[object]]::new()
    $inside = $false
    foreach ($line in $skill) {
        if ($line -match "^\| $([regex]::Escape($FirstHeader)) \|") { $inside = $true; continue }
        if (-not $inside) { continue }
        if ($line -match '^\|---') { continue }
        if (-not $line.StartsWith('|')) { break }
        $rows.Add(@($line.Trim('|').Split('|') | ForEach-Object { $_.Trim() }))
    }
    return , $rows
}

$game = Join-Path ([System.IO.Path]::GetTempPath()) "post-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
New-Item -ItemType Directory $game | Out-Null
try {
    Set-Content -LiteralPath (Join-Path $game 'project.godot') -Value @('config_version=5', '', '[application]', '', 'config/name="Post"', '',
        '[display]', '', 'window/size/viewport_width=320', 'window/size/viewport_height=180', 'window/vsync/vsync_mode=0')
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'postprocessing/post.gd') -Destination $game
    foreach ($file in @(Get-ChildItem -LiteralPath (Join-Path $root 'ci/godot/templates/post') -File | Where-Object Extension -in '.gdshader', '.gd', '.png')) {
        Copy-Item -LiteralPath $file.FullName -Destination $game
    }
    # The import settings the skill gives for a 3D LUT.
    Set-Content -LiteralPath (Join-Path $game 'neutral_lut_32.png.import') -Value @('[remap]', '', 'importer="3d_texture"', 'type="CompressedTexture3D"', '',
        '[params]', '', 'compress/mode=0', 'mipmaps/generate=false', 'slices/horizontal=32', 'slices/vertical=1')
    if (-not $env:GODOT_BIN -or -not (Test-Path -LiteralPath $env:GODOT_BIN)) {
        $null = & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') setup -Json -Quiet -Project (Join-Path $root 'examples/gdscript') 2>$null
        $env:GODOT_BIN = @(Get-ChildItem -LiteralPath $(if ($env:GODOT_TOOLS_DIR) { $env:GODOT_TOOLS_DIR } else { Join-Path $HOME '.hyperdot' }) -Recurse -File |
            Where-Object { $_.Name -match '^Godot_v[\d.]+-stable(_mono)?_(linux\.x86_64|linux\.arm64|win64\.exe)$' } | Sort-Object { $_.Name -match '_mono' } |
            Select-Object -First 1 | ForEach-Object FullName) | Select-Object -First 1
    }
    $godot = $env:GODOT_BIN
    & $godot --path $game --import --headless *> $null

    $tonemapTable = Get-SkillTable 'Tonemapper'
    $tonemapRows = @{ 'Linear' = @('linear', 'grey'); 'Reinhard, white 1' = @('reinhard', 'grey'); 'Reinhard, white 6' = @('reinhard', 'white_6')
        'Filmic, white 1' = @('filmic', 'grey'); 'Filmic, white 6' = @('filmic', 'white_6'); 'ACES, white 1' = @('aces', 'grey'); 'ACES, white 6' = @('aces', 'white_6'); 'AgX' = @('agx', 'grey') }
    Assert-True ($tonemapTable.Count -eq 8 -and @($tonemapTable | Where-Object { -not $tonemapRows.ContainsKey($_[0]) }).Count -eq 0) "the skill's tonemapping table has its eight rows ($(@($tonemapTable | ForEach-Object { $_[0] }) -join ', '))"
    $glowTable = Get-SkillTable 'Pixels from its centre'
    $glowColumns = @(8, 12, 16, 24, 40)
    $glowRows = @{ 'Forward+' = @('forward_plus', 'lit'); 'Mobile' = @('mobile', 'lit'); 'Compatibility, emissive' = @('gl_compatibility', 'emissive'); 'Compatibility, unshaded `ALBEDO`' = @('gl_compatibility', 'unshaded'); 'Compatibility, lit' = @('gl_compatibility', 'lit') }
    Assert-True ($glowTable.Count -eq 5) "the skill's glow table has its five rows ($($glowTable.Count))"

    $ran = @{}
    foreach ($renderer in @(@('forward_plus', 'vulkan'), @('mobile', 'vulkan'), @('gl_compatibility', 'opengl3'))) {
        $name = $renderer[0]
        $out = @(& $godot --path $game --rendering-method $name --rendering-driver $renderer[1] --audio-driver Dummy --resolution 320x180 -s res://post.gd 2>&1 | ForEach-Object { "$_" })
        $code = $LASTEXITCODE
        $errors = @($out | Where-Object { $_ -match 'SHADER ERROR|^ERROR:|SCRIPT ERROR' })
        Assert-True ($code -eq 0 -and $errors.Count -eq 0) "$name measures every scene without errors (exit $code$(if ($errors.Count) { ': ' + (($errors | Select-Object -First 5) -join ' | ') }))"
        $line = @($out | Where-Object { $_.StartsWith('POST ') })
        if ($line.Count -eq 0) { Assert-True $false "$name reported its measurements ($(($out | Select-Object -Last 8) -join ' | '))"; continue }
        $run = $line[0].Substring(5) | ConvertFrom-Json
        if ($run.renderer -ne $name) { Assert-True $false "Godot ran $($run.renderer), not ${name}: no Vulkan here? (Linux: apt-get install mesa-vulkan-drivers)"; continue }
        $ran[$name] = $run
        $compat = $name -eq 'gl_compatibility'
        $mobile = $name -eq 'mobile'
        $forward = $name -eq 'forward_plus'

        # §1: an unshaded shader's ALBEDO 0.5.
        Assert-True (Test-Near $run.unshaded $(if ($compat) { 128 } else { 188 }) 2) "${name}: an unshaded shader's ALBEDO 0.5 shows as $(if ($compat) { '128 (taken as displayed)' } else { '188 (linear)' }) ($($run.unshaded))"

        # §2: the tonemapping table. Forward+ and Compatibility in full; Mobile up to 0.18, and everything above 2 as 2.
        foreach ($row in $tonemapTable) {
            if (-not $tonemapRows.ContainsKey($row[0])) { continue }
            $source = $tonemapRows[$row[0]]
            $measured = @($run.tonemap.($source[0]).($source[1]) | ForEach-Object { [int]$_ })
            $quoted = @($row | Select-Object -Skip 1 | ForEach-Object { [int]$_ })
            $columns = if ($mobile) { 2 } else { 7 }
            $off = @(for ($i = 0; $i -lt $columns; $i++) { if (-not (Test-Near $measured[$i] $quoted[$i] 3)) { "column $i measured $($measured[$i]), quoted $($quoted[$i])" } })
            Assert-True ($off.Count -eq 0) "${name}: tonemapping '$($row[0])' as the skill's table$(if ($mobile) { ' up to 0.18' }) ($($measured -join ' '))$(if ($off.Count) { ': ' + ($off -join '; ') })"
        }
        $linear = @($run.tonemap.linear.grey | ForEach-Object { [int]$_ })
        $reinhard = @($run.tonemap.reinhard.grey | ForEach-Object { [int]$_ })
        Assert-True (@(for ($i = 0; $i -lt 7; $i++) { if (-not (Test-Near $reinhard[$i] $linear[$i] 1)) { $i } }).Count -eq 0) "${name}: Reinhard at Godot's default white (1) is linear"
        if ($mobile) {
            $agx = @($run.tonemap.agx.grey | ForEach-Object { [int]$_ })
            $white6 = @($run.tonemap.reinhard.white_6 | ForEach-Object { [int]$_ })
            Assert-True ($agx[5] -eq $agx[4] -and $agx[6] -eq $agx[4] -and $white6[5] -eq $white6[4] -and $white6[6] -eq $white6[4] -and $white6[4] -lt 250) "mobile: scene values above 2 show as 2 (AgX $($agx[4..6] -join ' '), Reinhard white 6 $($white6[4..6] -join ' '))"
        } else {
            $quotedRed = @{ linear = @(255, 170, 170); filmic = @(255, 203, 203); agx = @(255, 208, 196); aces = @(255, 252, 234) }
            foreach ($mode in $quotedRed.Keys) {
                $red = @($run.tonemap.$mode.red[1] | ForEach-Object { [int]$_ })
                Assert-True ((Test-Near $red[0] $quotedRed[$mode][0] 3) -and (Test-Near $red[1] $quotedRed[$mode][1] 3) -and (Test-Near $red[2] $quotedRed[$mode][2] 3)) "${name}: a red of (1, 0.05, 0.05) at 8 times shows as ($($quotedRed[$mode] -join ', ')) under $mode ($($red -join ', '))"
            }
            $settings = $run.tonemap.agx.settings
            $contrast = @(@($settings.'16.29/1.0'), @($settings.'16.29/1.25'), @($settings.'16.29/1.5'))
            Assert-True (@($contrast | Where-Object { -not (Test-Near $_[0] 118 2) }).Count -eq 0 -and (Test-Near $contrast[0][1] 196 3) -and (Test-Near $contrast[1][1] 203 3) -and (Test-Near $contrast[2][1] 208 3)) "${name}: AgX contrast 1.0, 1.25 and 1.5 keeps the grey card at 118 and shows 1 as 196, 203 and 208 ($(@($contrast | ForEach-Object { $_ -join '/' }) -join ', '))"
            Assert-True ([int]$settings.'4.0/1.25'[2] -eq 255 -and [int]$settings.'16.29/1.25'[2] -lt 250) "${name}: tonemap_agx_white 4 makes 4 white ($($settings.'4.0/1.25'[2]); $($settings.'16.29/1.25'[2]) at 16.29)"
        }

        # §3: exposure with physical light units off.
        $e = $run.exposure
        Assert-True ((Test-Near $e.base 118 2) -and (Test-Near $e.tonemap_exposure_2 162 3) -and (Test-Near $e.multiplier_2 162 3)) "${name}: the grey card shows 118, and tonemap_exposure 2 and exposure_multiplier 2 each make it 162 ($($e.base), $($e.tonemap_exposure_2), $($e.multiplier_2))"
        Assert-True ($e.practical_iso_200 -eq $e.base -and $e.physical_default -eq $e.base -and $e.physical_f8 -eq $e.base -and $e.physical_1_25 -eq $e.base) "${name}: with physical light units off, ISO 200 and the physical camera at f/16, f/8 and 1/25 s change nothing ($($e.practical_iso_200), $($e.physical_default), $($e.physical_f8), $($e.physical_1_25))"
        $focal = $run.focal
        Assert-True ((Test-Near $focal.'35'.fov 37.85 0.02) -and (Test-Near $focal.'50'.fov 26.99 0.02) -and (Test-Near $focal.'35'.sensor_mm 24 0.01) -and (Test-Near $focal.camera_fov_property 26.99 0.02)) "${name}: the physical camera's 35 mm and 50 mm give 37.85 and 26.99 degrees, a 24 mm sensor, and overwrite Camera3D.fov ($($focal.'35'.fov), $($focal.'50'.fov), $($focal.camera_fov_property))"

        # §4: glow, the adjustments and the LUTs.
        Assert-True ([int]$run.glow.unshaded.'8'[1] -gt 20 -and ([int]$run.glow.unshaded_2.'8'[1] -gt 0) -eq ($name -ne 'gl_compatibility')) "${name}: an unshaded ALBEDO of 4 glows; one of 2 glows only outside Compatibility ($($run.glow.unshaded.'8'[1]), $($run.glow.unshaded_2.'8'[1]))"
        Assert-True (Test-Near $run.glow.emission_half $(if ($name -eq 'gl_compatibility') { 128 } else { 188 }) 2) "${name}: emission of energy 0.5 shows as the skill says ($($run.glow.emission_half))"
        Assert-True ([int]$run.glow.lit_8.'8'[1] -gt 4) "${name}: a card lit to 8 glows ($($run.glow.lit_8.'8'[1]))"
        Assert-True ([int]$run.glow.unshaded_emission.'8'[1] -eq 0 -and [int]$run.glow.unshaded_emission.centre -eq 0) "${name}: EMISSION in an unshaded shader draws nothing ($($run.glow.unshaded_emission.centre))"
        foreach ($row in $glowTable) {
            if (-not $glowRows.ContainsKey($row[0]) -or $glowRows[$row[0]][0] -ne $name) { continue }
            $glowProfile = $run.glow.($glowRows[$row[0]][1])
            $measured = @(foreach ($d in $glowColumns) { [int]$glowProfile."$d"[1] })
            $dark = @(foreach ($d in $glowColumns) { [int]$glowProfile."$d"[0] })
            $quoted = @($row | Select-Object -Skip 1 | ForEach-Object { [int]$_ })
            $off = @(for ($i = 0; $i -lt 5; $i++) { if (-not (Test-Near $measured[$i] $quoted[$i] 4)) { "$($glowColumns[$i]) px measured $($measured[$i]), quoted $($quoted[$i])" } })
            Assert-True ($off.Count -eq 0 -and ($dark | Measure-Object -Maximum).Maximum -eq 0) "${name}: glow '$($row[0])' as the skill's table, black without glow ($($measured -join ' '))$(if ($off.Count) { ': ' + ($off -join '; ') })"
        }
        $g = $run.grading
        $neutralWant = @(for ($c = 0; $c -lt 3; $c++) { $v = [int]$g.no_lut[$c] / 255.0; [int][math]::Round(255 * ($v + ($v - 0.5) / 31)) })
        Assert-True ((Test-Near $g.base 127 2) -and (Test-Near $g.brightness_1_5 195 3)) "${name}: adjustment_brightness 1.5 takes 127 to 195 ($($g.base) to $($g.brightness_1_5))"
        Assert-True ($g.saturation_0[0] -eq $g.saturation_0[1] -and $g.saturation_0[1] -eq $g.saturation_0[2]) "${name}: adjustment_saturation 0 makes an orange grey ($($g.saturation_0 -join ','))"
        Assert-True (@($g.lut_1d_invert | Where-Object { -not (Test-Near $_ (255 - $g.base) 2) }).Count -eq 0) "${name}: a 1D LUT from white to black inverts the displayed 127 ($($g.lut_1d_invert -join ','))"
        Assert-True ((Test-Near $g.lut_3d_swap[0] $g.no_lut[2] 5) -and (Test-Near $g.lut_3d_swap[1] $g.no_lut[1] 3) -and (Test-Near $g.lut_3d_swap[2] $g.no_lut[0] 8)) "${name}: a 3D LUT built to swap red and blue swaps the displayed values ($($g.no_lut -join ',') to $($g.lut_3d_swap -join ','))"
        Assert-True ($g.neutral_depth -eq 32 -and @(for ($c = 0; $c -lt 3; $c++) { if (-not (Test-Near $g.neutral_lut[$c] $neutralWant[$c] 1)) { $c } }).Count -eq 0) "${name}: the kit's neutral LUT imports as 32 slices and moves each channel by (v - 0.5) / 31 ($($g.no_lut -join ',') to $($g.neutral_lut -join ','), expected $($neutralWant -join ','))"

        # §5: anti-aliasing and scaling, and Godot's warning for each one a renderer lacks.
        $edges = $run.edges
        $draws = @{ msaa_4x = $true; fxaa = -not $compat; smaa = -not $compat; taa = $forward; bilinear_0_5 = $true }
        foreach ($k in $draws.Keys) {
            $soft = [double]$edges.$k
            if ($draws[$k]) { Assert-True ($soft -gt 0.1) "${name}: $k softens the staircase ($soft against $($edges.none))" }
            else { Assert-True ($soft -eq [double]$edges.none) "${name}: $k draws nothing ($soft)" }
        }
        foreach ($k in 'fsr1_0_5', 'fsr2_0_5') {
            $same = [math]::Abs([double]$edges.$k - [double]$edges.bilinear_0_5) -lt 0.005
            Assert-True ($same -ne $forward) "${name}: $k at scale 0.5 $(if ($forward) { 'differs from' } else { 'is' }) bilinear ($($edges.$k) against $($edges.bilinear_0_5))"
        }
        Assert-True ([double]$edges.none -eq 0) "${name}: without anti-aliasing the staircase is hard ($($edges.none))"
        $dof = $run.dof
        Assert-True ($(if ($compat) { $dof.far_on -eq $dof.off } else { $dof.far_on -lt $dof.off * 0.5 })) "${name}: far depth of field $(if ($compat) { 'draws nothing' } else { 'blurs the checker 30 m away' }) ($($dof.off) to $($dof.far_on))"
        $warnings = @{ 'TAA is only available' = -not $forward; 'FSR1 3D scaling is only available' = -not $forward; 'FSR2 3D scaling is only available' = -not $forward
            'Screen-space AA is only available' = $compat; 'Depth of field blur is only available' = $compat }
        foreach ($text in $warnings.Keys) {
            $count = @($out | Where-Object { $_ -match "^WARNING: $([regex]::Escape($text))" }).Count
            Assert-True ($(if ($warnings[$text]) { $count -eq 1 } else { $count -eq 0 })) "${name}: Godot $(if ($warnings[$text]) { 'warns once' } else { 'does not warn' }) '$text' ($count)"
        }
        Assert-True (@($out | Where-Object { $_ -match '^WARNING: .*(glow|Glow|Compositor|compositor)' }).Count -eq 0) "${name}: Godot warns about neither glow nor Compositor effects"
        $calls = [int]$run.compositor.calls
        Assert-True ($(if ($compat) { $calls -eq 0 } else { $calls -ge 25 -and [int]$run.compositor.buffers -eq $calls })) "${name}: a Compositor effect's callback runs $(if ($compat) { 'never' } else { 'every frame, with the colour buffer' }) ($calls calls in 30 frames)"

        # §6: the screen shaders on 127 grey.
        $s = $run.shaders
        $flat = [int]$s.flat
        Assert-True (Test-Near $flat 127 2) "${name}: the shaders' grey is 127 ($flat)"
        $v = $s.vignette
        Assert-True ((Test-Near $v.centre $flat 1) -and (Test-Near $v.inside $flat 1) -and (Test-Near $v.corner ($flat * 0.65) 3) -and (Test-Near $v.edge_mid ($flat * 0.7074) 3)) "${name}: vignette 0.35 leaves the corner at 65% ($($v.corner)), the middle of an edge at 71% ($($v.edge_mid)), and inside the radius unchanged ($($v.centre), $($v.inside))"
        $gr = $s.grain
        $darkLuma = [double]$gr.dark_flat / 255
        $darkWant = 0.04 * ((1 - 0.6) + 0.6 * 4 * $darkLuma * (1 - $darkLuma))
        Assert-True ((Test-Near $gr.mid_mean $flat 1) -and (Test-Near $gr.mid_sd 0.04 0.004)) "${name}: grain 0.04 keeps the mean ($($gr.mid_mean)) with a deviation of 0.04 on mid grey ($($gr.mid_sd))"
        Assert-True ((Test-Near $gr.dark_sd $darkWant 0.003) -and (Test-Near $gr.dark_sd 0.029 0.003) -and (Test-Near $gr.dark_flat 39 2)) "${name}: grain is weaker in the dark: $($gr.dark_sd) at $($gr.dark_flat) (midtone_response 0.6 gives $([math]::Round($darkWant, 4)))"
        Assert-True ([double]$gr.changed -gt 0.9 -and [bool]$gr.held_still) "${name}: grain changes over 0.15 s at rate 24 ($($gr.changed) of the pixels) and holds still at rate 0"
        $ab = $s.aberration
        Assert-True ((Test-Near ($ab.red - $ab.line) 2 0.3) -and (Test-Near ($ab.line - $ab.blue) 2 0.3) -and (Test-Near $ab.green $ab.line 0.1)) "${name}: aberration 4 at three quarters across moves red 2 px out ($([math]::Round($ab.red - $ab.line, 2))) and blue 2 px in ($([math]::Round($ab.line - $ab.blue, 2))), green stays"
        $sh = $s.sharpen
        Assert-True ((Test-Near $sh.flat $flat 1) -and (Test-Near $sh.line_peak[0] 127 2) -and (Test-Near $sh.line_peak[1] 143 3)) "${name}: sharpen 0.5 leaves flat grey alone ($($sh.flat)) and raises the edge of a 127 line to 143 ($($sh.line_peak -join ' to '))"
        $st = $run.stack
        Assert-True ((Test-Near $st.one_layer $flat 2) -and (Test-Near $st.two_layers ($flat * 0.65) 3)) "${name}: two screen shaders in one CanvasLayer lose the first (vignette corner $($st.one_layer)); each in its own layer they stack ($($st.two_layers))"
        Write-Host ("       {0,-16} frame {1:0.00} ms; added: vignette {2:0.00}, grain {3:0.00}, sharpen {4:0.00}, aberration {5:0.00} ms (CPU time on a software renderer)" -f $name, [double]$s.base_ms, [double]$v.ms, [double]$gr.ms, [double]$sh.ms, [double]$ab.ms)

        # §5: dynamic resolution.
        $d = $run.dynamic
        $heavy = @($d.heavy_from_1 | ForEach-Object { [double]$_ })
        Assert-True (($heavy[0..5] -join ' ') -eq '1 0.95 0.9 0.85 0.8 0.8' -and @($heavy | Select-Object -Skip 5 | Where-Object { $_ -ne 0.8 }).Count -eq 0) "${name}: dynamic resolution, 25 ms at full scale against 16.6: 1.0 down to 0.8 and stays ($($heavy[0..6] -join ' '))"
        Assert-True ([double]@($d.heavy_from_0_5)[-1] -eq 0.75 -and [double]@($d.heavy_from_0_5)[10] -eq 0.75) "${name}: dynamic resolution from 0.5 climbs to 0.75 and stays ($(@($d.heavy_from_0_5)[0..6] -join ' '))"
        Assert-True ([double]@($d.light_from_0_5)[-1] -eq 1 -and [double]@($d.too_heavy)[-1] -eq 0.5) "${name}: dynamic resolution: a light scene climbs to 1.0, an impossible one stops at 0.5"
        $outside = @($d.outside | ForEach-Object { [double]$_ })
        Assert-True (($outside -join ' ') -eq '0.4 1.2 0.45 1.15') "${name}: dynamic resolution never steps against the budget from outside its limits: 0.4 over budget stays, 1.2 under budget stays, and each steps toward the limits otherwise ($($outside -join ' '))"
        Assert-True ([double]$d.live_over_budget -eq 0.5 -and [double]$d.live_under_budget -eq 1) "${name}: the live node reads the GPU time: over budget it falls to 0.5, under it climbs to 1.0 ($($d.live_over_budget), $($d.live_under_budget))"
        Assert-True ([double]$run.timing.gpu_ms -gt 0) "${name}: Godot measures the viewport's GPU time ($($run.timing.gpu_ms) ms)"
    }

    # §3: physical light units on, from an override.cfg (the setting is read at startup), against the skill's table.
    $luxTable = Get-SkillTable 'Sun'
    Assert-True ($luxTable.Count -eq 3) "the skill's exposure table has its three rows ($($luxTable.Count))"
    Set-Content -LiteralPath (Join-Path $game 'override.cfg') -Value @('[rendering]', '', 'lights_and_shadows/use_physical_light_units=true')
    foreach ($renderer in @(@('forward_plus', 'vulkan'), @('mobile', 'vulkan'), @('gl_compatibility', 'opengl3'))) {
        $name = $renderer[0]
        $out = @(& $godot --path $game --rendering-method $name --rendering-driver $renderer[1] --audio-driver Dummy --resolution 320x180 -s res://post.gd -- --units 2>&1 | ForEach-Object { "$_" })
        $line = @($out | Where-Object { $_.StartsWith('POST ') })
        if ($line.Count -eq 0) { Assert-True $false "$name with physical light units reported ($(($out | Select-Object -Last 8) -join ' | '))"; continue }
        $u = ($line[0].Substring(5) | ConvertFrom-Json).units
        # Mobile's darkest card falls to 0.
        $dark = if ($name -eq 'mobile') { 0 } else { [int]$luxTable[2][1] }
        $lit = if ($name -eq 'mobile') { 18 } else { [int]$luxTable[2][2] }
        Assert-True ((Test-Near $u.sun_100000_f16 $luxTable[0][1] 2) -and (Test-Near $u.sun_10000_f16 $luxTable[1][1] 2) -and (Test-Near $u.sun_1000_f16 $dark 1)) "${name}, units on: an 18% grey card at f/16 1/100 ISO 100 shows $($luxTable[0][1]), $($luxTable[1][1]) and $dark in suns of 100,000, 10,000 and 1,000 lux ($($u.sun_100000_f16), $($u.sun_10000_f16), $($u.sun_1000_f16))"
        # 1,000 lux is too dark to read a ratio from, so four times is a stop count from the 10,000 lux card, 10 / 4 brighter.
        $base = [double]$u.sun_10000_f16 / 255
        $baseLinear = [math]::Pow(($base + 0.055) / 1.055, 2.4) / 10
        foreach ($k in 'sun_1000_f8', 'sun_1000_f16_1_25', 'sun_1000_f16_iso400') {
            $c = [double]$u.$k / 255
            $lin = if ($c -le 0.04045) { $c / 12.92 } else { [math]::Pow(($c + 0.055) / 1.055, 2.4) }
            Assert-True ((Test-Near $u.$k $lit 1) -and [math]::Abs($lin / $baseLinear - 4) -lt $(if ($name -eq 'mobile') { 1 } else { 0.4 })) "${name}, units on: $k is two stops, four times the light ($($u.$k), $([math]::Round($lin / $baseLinear, 2))x)"
        }
        Assert-True ($u.sun_1000_no_attributes -eq 255 -and (Test-Near $u.sun_1000_practical $u.sun_1000_f16 1)) "${name}, units on: without CameraAttributes the card is white; a CameraAttributesPractical exposes like the default physical camera ($($u.sun_1000_no_attributes), $($u.sun_1000_practical))"
    }

    # art's Grading defaults are Godot's, and every Class.property the skill names exists in Godot 4.8.
    $first = @($ran.Values | Select-Object -First 1)
    if ($first.Count) {
        $godotDefaults = $first[0].defaults
        $differ = @(foreach ($class in 'Environment', 'CameraAttributes', 'CameraAttributesPractical', 'CameraAttributesPhysical') {
            if (-not $script:ArtGradingDefaults.ContainsKey($class)) { continue }
            $from = if ($class -eq 'CameraAttributes') { 'CameraAttributesPractical' } else { $class }
            foreach ($key in $script:ArtGradingDefaults[$class].Keys) {
                $want = $script:ArtGradingDefaults[$class][$key]
                $has = $godotDefaults.$from.PSObject.Properties[$key]
                if (-not $has) { "$class.$key (Godot has no such property)"; continue }
                $got = $has.Value
                $same = if ($want -is [bool] -or $want -is [string]) { "$got" -eq "$want" } else { $got -isnot [string] -and [math]::Abs([double]$got - [double]$want) -lt 1e-5 }
                if (-not $same) { "$class.$key art $want, Godot $got" }
            }
        })
        $ps = $godotDefaults.settings
        Assert-True ((Test-Near $ps.smaa_edge_detection_threshold 0.05 1e-5) -and (Test-Near $ps.fsr_sharpness 0.2 1e-5)) "Godot's SMAA edge threshold is 0.05 and FSR sharpness 0.2, as the skill says ($($ps.smaa_edge_detection_threshold), $($ps.fsr_sharpness))"
        Assert-True ($ps.modes -notmatch 'MetalFX' -and $ps.modes_macos -match 'MetalFX' -and $ps.modes_ios -match 'MetalFX') "MetalFX is offered only by rendering/scaling_3d/mode.macos and mode.ios ($($ps.modes))"
        Assert-True ($differ.Count -eq 0) "art's Grading defaults for Environment and the CameraAttributes classes are Godot's ($($differ -join '; '))"
        $names = @([regex]::Matches(($skill -join "`n"), '`(?<c>[A-Z][A-Za-z0-9]+)\.(?<p>[a-z][a-z0-9_]*)`') | Where-Object { $_.Groups['p'].Value -notin 'cs', 'md', 'gd', 'png', 'gdshader', 'tscn', 'tres' } | ForEach-Object { "$($_.Groups['c'].Value).$($_.Groups['p'].Value)" } | Sort-Object -Unique)
        $check = Join-Path $game 'names.gd'
        Set-Content -LiteralPath $check -Value @('extends SceneTree', 'func _init() -> void:', "`tfor n in `"$($names -join ',')`".split(`",`"):",
            "`t`tvar parts := n.split(`".`")", "`t`tif not ClassDB.class_exists(parts[0]) or not (parts[1] in ClassDB.class_get_property_list(parts[0]).map(func(p): return p[`"name`"]) or ClassDB.class_has_method(parts[0], parts[1])):",
            "`t`t`tprint(`"MISSING `" + n)", "`tprint(`"CHECKED `")", "`tquit()")
        $out = @(& $godot --headless --path $game -s res://names.gd 2>&1 | ForEach-Object { "$_" })
        $missing = @($out | Where-Object { $_.StartsWith('MISSING ') } | ForEach-Object { $_.Substring(8) })
        Assert-True (@($out | Where-Object { $_ -eq 'CHECKED ' }).Count -eq 1 -and $missing.Count -eq 0 -and $names.Count -ge 25) "every Class.property the skill names exists in Godot ($($names.Count) checked$(if ($missing.Count) { '; missing: ' + ($missing -join ', ') }))"
        $settings = @([regex]::Matches(($skill -join "`n"), '`(?<s>rendering/[a-z0-9_/.]+)`') | ForEach-Object { $_.Groups['s'].Value } | Sort-Object -Unique)
        Set-Content -LiteralPath $check -Value @('extends SceneTree', 'func _init() -> void:', "`tfor s in `"$($settings -join ',')`".split(`",`"):",
            "`t`tif not ProjectSettings.has_setting(s):", "`t`t`tprint(`"MISSING `" + s)", "`tprint(`"CHECKED `")", "`tquit()")
        $out = @(& $godot --headless --path $game -s res://names.gd 2>&1 | ForEach-Object { "$_" })
        $missing = @($out | Where-Object { $_.StartsWith('MISSING ') } | ForEach-Object { $_.Substring(8) })
        Assert-True (@($out | Where-Object { $_ -eq 'CHECKED ' }).Count -eq 1 -and $missing.Count -eq 0 -and $settings.Count -ge 4) "every project setting the skill names exists in Godot ($($settings.Count) checked$(if ($missing.Count) { '; missing: ' + ($missing -join ', ') }))"
    }
} finally {
    Remove-Item -Recurse -Force -LiteralPath $game -ErrorAction SilentlyContinue
}
if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed"; exit 1 }
Write-Host 'post-processing: tonemapping, exposure, grading, anti-aliasing and the screen shaders draw as the skill says'
exit 0
