#!/usr/bin/env pwsh
# The godot-shaders-vfx skill's foliage page (.agents/skills/godot-shaders-vfx/foliage.md, #413) and the templates in
# ci/godot/templates/foliage, measured in Godot 4.8 under Forward+ and Mobile (Vulkan) and Compatibility:
#   - tests/foliage/foliage.gd: leaf edges with alpha scissor, hash and alpha to coverage, with and without MSAA (soft
#     pixels, and pixels flipping as the camera creeps); light through a leaf from behind and on its back face; a
#     material's pixel-dither distance fade both ways and a visibility range's fade as the camera backs away;
#     foliage.gdshader's lean against the wind on the CPU, roots still, vertex-colour weights (and none painted), and
#     pushers on a mesh and a MultiMesh instance; terrain.gdshaderinc's height blend against a plain fade, with
#     rock_blend.gdshader drawn; scatter.gd's points, rules and chunks (tests/Test-FoliageCs.ps1 holds Scatter.cs to the
#     same numbers); and the names and defaults the page quotes;
#   - bench -Sweep count=10000,40000,160000 on tests/foliage/grass_field.tscn (triangles and draw calls);
#   - two shots of tests/foliage/sway_pair.tscn 60 frames apart: the tops move, the roots do not, and shot -Baseline
#     reports the change.
# Every number checked here is one the page quotes. Needs Godot (GODOT_BIN, or the kit installs it), a display (DISPLAY
# on Linux) and Vulkan (Linux without a GPU: Mesa's lavapipe, apt-get install mesa-vulkan-drivers).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = [System.Collections.Generic.List[string]]::new()
function Test-Near([double]$Value, [double]$Want, [double]$Within) { return [math]::Abs($Value - $Want) -le $Within }
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}

if ($IsLinux -and -not $env:DISPLAY) { throw 'Test-Foliage needs a display: start Xvfb :99 and set DISPLAY=:99' }
$page = [System.IO.File]::ReadAllText((Join-Path $root '.agents/skills/godot-shaders-vfx/foliage.md')) -replace '\s+', ' '
$skill = [System.IO.File]::ReadAllText((Join-Path $root '.agents/skills/godot-shaders-vfx/SKILL.md'))
$procgen = [System.IO.File]::ReadAllText((Join-Path $root '.agents/skills/procgen/SKILL.md'))
$addons = [System.IO.File]::ReadAllText((Join-Path $root 'docs/addons.md'))
$addonStatus = [System.IO.File]::ReadAllText((Join-Path $root 'ci/godot/addons-status.json'))
$game = Join-Path ([System.IO.Path]::GetTempPath()) "foliage-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
New-Item -ItemType Directory $game | Out-Null
try {
    Set-Content -LiteralPath (Join-Path $game 'project.godot') -Value @('config_version=5', '', '[application]', '', 'config/name="Foliage"')
    Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'foliage') -File | Copy-Item -Destination $game
    Get-ChildItem -LiteralPath (Join-Path $root 'ci/godot/templates/foliage') -File | Where-Object Extension -ne '.cs' | Copy-Item -Destination $game
    foreach ($file in 'wind.gd', 'wind.gdshaderinc') { Copy-Item -LiteralPath (Join-Path $root "ci/godot/templates/atmosphere/$file") -Destination $game }
    if (-not $env:GODOT_BIN -or -not (Test-Path -LiteralPath $env:GODOT_BIN)) {
        $null = & pwsh -NoProfile -NonInteractive -File $kit setup -Json -Quiet -Project (Join-Path $root 'examples/gdscript') 2>$null
        $env:GODOT_BIN = @(Get-ChildItem -LiteralPath $(if ($env:GODOT_TOOLS_DIR) { $env:GODOT_TOOLS_DIR } else { Join-Path $HOME '.hyperdot' }) -Recurse -File |
            Where-Object { $_.Name -match '^Godot_v[\d.]+-stable(_mono)?_(linux\.x86_64|linux\.arm64|win64\.exe)$' } | Sort-Object { $_.Name -match '_mono' } |
            Select-Object -First 1 | ForEach-Object FullName) | Select-Object -First 1
    }
    $godot = $env:GODOT_BIN
    & $godot --path $game --import --headless *> $null

    # scatter.gd's numbers, as tests/foliage-fixture-cs/test/ScatterTest.cs expects them from Scatter.cs.
    $firstPoints = '-4.3836,13.2525|-2.3525,11.7847|-1.2125,9.7794'
    $firstKept = '-1.2125,1.3685,9.7794,-1.0271,0.4382|-3.2951,-2.9875,20.6461,1.0791,0.4481'
    foreach ($renderer in @(@('forward_plus', 'vulkan'), @('mobile', 'vulkan'), @('gl_compatibility', 'opengl3'))) {
        $name = $renderer[0]
        $compat = $name -eq 'gl_compatibility'
        $out = @(& $godot --path $game --rendering-method $name --rendering-driver $renderer[1] --audio-driver Dummy --resolution 640x360 -s res://foliage.gd 2>&1 | ForEach-Object { "$_" })
        $errors = @($out | Where-Object { $_ -match '^ERROR:|SCRIPT ERROR|SHADER ERROR' })
        $line = @($out | Where-Object { $_.StartsWith('FOLIAGE ') })
        Assert-True ($line.Count -eq 1 -and $errors.Count -eq 0) "foliage.gd ran on $name without errors$(if ($errors.Count -or -not $line.Count) { ': ' + ((@($errors) + @($out | Select-Object -Last 5)) -join ' | ') })"
        if (-not $line.Count) { continue }
        $f = $line[0].Substring(8) | ConvertFrom-Json
        if ($f.renderer -ne $name) { Assert-True $false "Godot ran $($f.renderer), not ${name}: no Vulkan here? (Linux: apt-get install mesa-vulkan-drivers)"; continue }

        # Leaf edges.
        $a = $f.alpha
        Assert-True ($a.scissor.partial -eq 0 -and (Test-Near $a.scissor.flips 0.039 0.003) -and (Test-Near $a.scissor_msaa.partial 0.034 0.003) -and (Test-Near $a.scissor_msaa.flips 0.04 0.004)) "${name}: alpha scissor has no soft pixels and 3.9% flip (with MSAA 3.4% soft, about 4% flip): $($a.scissor.flips), $($a.scissor_msaa.partial), $($a.scissor_msaa.flips)"
        if ($compat) {
            Assert-True ($a.coverage_msaa.partial -eq $a.scissor_msaa.partial -and $a.coverage_msaa.flips -eq $a.scissor_msaa.flips -and $a.template_msaa.flips -eq $a.scissor_msaa.flips -and (Test-Near $a.coverage_msaa.flips 0.038 0.003)) "gl_compatibility: alpha to coverage changes nothing (3.4% soft, 3.8% flip, as scissor with MSAA): $($a.coverage_msaa.partial), $($a.coverage_msaa.flips)"
            Assert-True ((Test-Near $a.hash.drawn 2704 5) -and (Test-Near $a.scissor.drawn 1383 5) -and [int]$a.hash.drawn -ge 1.9 * [int]$a.scissor.drawn) "gl_compatibility: an alpha-hash leaf is drawn with no holes (2,704 pixels against 1,383): $($a.hash.drawn), $($a.scissor.drawn)"
        } else {
            Assert-True ((Test-Near $a.coverage_msaa.flips 0.008 0.0015) -and $a.coverage_msaa.flips -lt 0.25 * $a.scissor.flips -and (Test-Near $a.coverage_msaa.partial 0.24 0.02)) "${name}: alpha to coverage with MSAA 4x: 24% soft pixels and 0.8% flip, about a fifth of scissor's ($($a.coverage_msaa.partial), $($a.coverage_msaa.flips))"
            Assert-True ((Test-Near $a.coverage.flips $a.scissor.flips 0.002)) "${name}: without MSAA alpha to coverage flips as many as scissor ($($a.coverage.flips), $($a.scissor.flips))"
            Assert-True ((Test-Near $a.template_msaa.flips 0.0105 0.0015)) "${name}: foliage.gdshader's alpha to coverage with MSAA flips 1.0% ($($a.template_msaa.flips))"
            Assert-True ((Test-Near $a.hash.flips 0.074 0.004) -and $a.hash.partial -eq 0) "${name}: alpha hash flips most, 7.4% ($($a.hash.flips))"
        }

        # Light through the leaf.
        $b = $f.backlight
        Assert-True ((Test-Near $b.front 0.22 0.005) -and (Test-Near $b.back_face 0.22 0.005) -and $b.behind -eq 0 -and $b.template_behind_black -eq 0) "${name}: lit from the front 0.22, its back face as bright, from behind 0 without backlight ($($b.front), $($b.back_face), $($b.behind))"
        Assert-True ((Test-Near $b.behind_backlight $(if ($compat) { 0.11 } else { 0.045 }) 0.004) -and $b.template_behind -gt 0.015) "${name}: backlight 0.5 grey lets $(if ($compat) { '0.11' } else { '0.045' }) through ($($b.behind_backlight)); foliage.gdshader's own $($b.template_behind)"

        # Fades.
        $d = $f.fades
        $in = @('5.0', '12.5', '15.0', '17.5', '25.0' | ForEach-Object { [double]$d.dither.$_ })
        $outward = @('5.0', '12.5', '15.0', '17.5', '25.0' | ForEach-Object { [double]$d.dither_out.$_ })
        Assert-True ($in[0] -eq 0 -and (Test-Near $in[1] 0.08 0.01) -and (Test-Near $in[2] 0.39 0.01) -and (Test-Near $in[3] 0.74 0.01) -and $in[4] -eq 1) "${name}: pixel dither min 10, max 20 draws 0%, 8%, 39%, 74%, 100% at 5, 12.5, 15, 17.5, 25 m ($($in -join ', '))"
        Assert-True ($outward[0] -eq 1 -and (Test-Near $outward[1] 0.92 0.01) -and (Test-Near $outward[2] 0.60 0.01) -and (Test-Near $outward[3] 0.25 0.01) -and $outward[4] -eq 0) "${name}: min 20, max 10 fades out: 100%, 92%, 60%, 25%, 0% ($($outward -join ', '))"
        $range = $d.range
        $state = { param([string]$At) $v = @($range.$At); if ([int]$v[0] -gt 0 -and [int]$v[1] -eq 0) { 'full' } elseif ([int]$v[0] -eq 0 -and [int]$v[1] -gt 0) { 'faded' } elseif ([int]$v[0] + [int]$v[1] -eq 0) { 'gone' } else { 'mixed' } }
        $states = (@('34', '36', '48', '50', '52') | ForEach-Object { & $state $_ }) -join ','
        $want = if ($name -eq 'forward_plus') { 'full,faded,faded,gone,gone' } else { 'full,full,full,full,gone' }
        Assert-True ($states -eq $want) "${name}: a visibility range ending at 40 m with a 10 m margin, fade Self: $want at 34, 36, 48, 50, 52 m ($states)"

        # Wind.
        $s = $f.sway
        $leanOff = [math]::Max([math]::Abs($s.leans[0] - $s.expected[0]), [math]::Abs($s.leans[1] - $s.expected[1]))
        Assert-True ($leanOff -le 0.01 -and [math]::Abs($s.roots[0]) -le 0.012 -and [math]::Abs($s.roots[1]) -le 0.012) "${name}: the top leans as the CPU's wind says (within $leanOff m of $($s.expected -join ', ')), the root within 0.012 m of still ($($s.roots -join ', '))"
        Assert-True ((Test-Near $s.painted_half[1] $s.painted_expected 0.01) -and [math]::Abs($s.painted_half[0]) -le 0.012) "${name}: red 0.5 at the top leans half as far ($($s.painted_half[1]) against $($s.painted_expected))"
        Assert-True ((Test-Near $s.unpainted[0] $s.unpainted_expected[0] 0.01) -and (Test-Near $s.unpainted[1] 0.2 0.01)) "${name}: with no vertex colours the root sways as far as the top ($($s.unpainted -join ', '))"
        Assert-True ((Test-Near $s.tinted_multimesh[0] $s.tinted_expected 0.01) -and (Test-Near $s.tinted_multimesh[1] $s.tinted_expected 0.01)) "${name}: a MultiMesh instance tinted red 0.3 sways 0.3 as far, root and all ($($s.tinted_multimesh -join ', ') against $($s.tinted_expected))"
        Assert-True ((Test-Near $s.push_lean 0.47 0.005) -and (Test-Near $s.pushed[1] $s.pushed_expected 0.01) -and (Test-Near $s.pushed_multimesh[1] $s.pushed_expected 0.01)) "${name}: a pusher 0.3 m away leans the top 0.47 m and the blade stands there, on a mesh and a MultiMesh instance ($($s.pushed[1]), $($s.pushed_multimesh[1]) against $($s.pushed_expected))"
        Assert-True ([math]::Abs($s.pushed_above[1]) -le 0.012) "${name}: the same pusher 2.5 m up pushes nothing ($($s.pushed_above[1]))"

        # Terrain layers.
        $t = $f.terrain
        Assert-True ((Test-Near $t.'0.05'.mixed $(if ($compat) { 0.04 } else { 0.05 }) 0.01) -and (Test-Near $t.'1.0'.mixed $(if ($compat) { 0.76 } else { 0.81 }) 0.01) -and $t.'0.05'.red_side -ge 3 -and $t.'0.05'.green_side -ge 3) "${name}: blend_depth 0.05 leaves $($t.'0.05'.mixed) of the fade mixed, 1 leaves $($t.'1.0'.mixed) ($(if ($compat) { '4% and 76%' } else { '5% and 81%' }))"

        # Scattering.
        $c = $f.scatter
        $points = (@($c.first_points | ForEach-Object { (@($_) | ForEach-Object { [string]([double]$_) }) -join ',' })) -join '|'
        $kept = (@($c.first_kept | ForEach-Object { (@($_) | ForEach-Object { [string]([double]$_) }) -join ',' })) -join '|'
        Assert-True ([int]$c.count -eq 1173 -and $c.same_again -and $c.other_seed_differs -and [double]$c.closest -ge 1.5 -and [int]$c.outside -eq 0) "${name}: Poisson-disc seed 7 over 64 m at 1.5 m: 1,173 points, none closer than 1.5 m, the same again, another seed differs ($($c.count), closest $($c.closest))"
        Assert-True ([int]$c.kept -eq 178 -and [int]$c.broken -eq 0 -and [double]$c.tilt_degrees -gt 5) "${name}: the rules keep 178 plants, every one within them; aligned to the slope a rock tilts $($c.tilt_degrees) degrees"
        Assert-True ([int]$c.chunks -eq 12 -and [int]$c.instances -eq 178 -and [int]$c.stray -eq 0) "${name}: 16 m chunks hold all 178 ($($c.chunks) chunks)"
        Assert-True ($points -eq $firstPoints -and $kept -eq $firstKept) "${name}: scatter.gd gives the numbers Scatter.cs is held to ($points; $kept)"

        # Names and defaults.
        $n = $f.names
        $df = $n.defaults
        Assert-True (@($n.missing).Count -eq 0 -and @($n.engine_terrain).Count -eq 0) "${name}: every property the page names exists, and no class is named terrain, landscape or foliage$(if (@($n.missing).Count + @($n.engine_terrain).Count) { ': ' + ((@($n.missing) + @($n.engine_terrain)) -join ', ') })"
        Assert-True ([int]$df.alpha_antialiasing_mode -eq 0 -and [double]$df.alpha_antialiasing_edge -eq 0.3 -and [double]$df.alpha_scissor_threshold -eq 0.5 -and [double]$df.alpha_hash_scale -eq 1 -and $df.backlight -eq '000000' -and [int]$df.visibility_range_fade_mode -eq 0 -and [int]$df.msaa_3d -eq 0) "${name}: the defaults the page quotes (alpha to coverage off, edge 0.3, scissor 0.5, hash scale 1, backlight black, MSAA off)"
    }

    # The grass field: triangles and draw calls by blade count.
    $results = Join-Path $game 'bench'
    $bench = pwsh -NoProfile -NonInteractive -File $kit bench -Json -Quiet -Project $game -Results $results -Scene res://grass_field.tscn -Warmup 1 -Seconds 3 -Sweep count=10000,40000,160000 -Expect monitor:foliage/blades=sweep 2>$null
    $bj = if ($bench) { $bench | ConvertFrom-Json } else { $null }
    Assert-True ($bj -and $bj.ok -and @($bj.sweep.rows).Count -eq 3) "bench -Sweep count=10000,40000,160000 ran$(if ($bj -and -not $bj.ok) { ': ' + $bj.error.message })"
    if ($bj -and $bj.ok) {
        $runs = @(foreach ($value in '10000', '40000', '160000') { Get-Content -LiteralPath (Join-Path $results "bench.count-$value.json") -Raw | ConvertFrom-Json })
        $tris = @($runs | ForEach-Object { [int]$_.primitives.avg })
        $calls = @($runs | ForEach-Object { [int]$_.drawCalls.avg })
        Assert-True (($tris -join ',') -eq '6252,25002,100002' -and ($calls -join ',') -eq '41,41,41') "the field draws 6,252, 25,002 and 100,002 triangles in 41 draw calls each ($($tris -join ', '); $($calls -join ', '))"
    }

    # The shot pair: the tops move, the roots do not.
    $first = Join-Path $game 'shot-a'
    $second = Join-Path $game 'shot-b'
    $a1 = pwsh -NoProfile -NonInteractive -File $kit shot -Json -Project $game -Scene res://sway_pair.tscn -Resolution 640x360 -Frames 10 -Output $first 2>$null | ConvertFrom-Json
    $a2 = pwsh -NoProfile -NonInteractive -File $kit shot -Json -Project $game -Scene res://sway_pair.tscn -Resolution 640x360 -Frames 70 -Output $second -Baseline $first 2>$null | ConvertFrom-Json
    Assert-True ($a1 -and $a1.ok -and $a2 -and $a2.ok) 'shot took sway_pair.tscn at frames 10 and 70'
    if ($a1 -and $a1.ok -and $a2 -and $a2.ok) {
        $compare = @($a2.shots)[0].compare
        Assert-True ($compare -and [double]$compare.changedPercent -gt 1 -and (Test-Path -LiteralPath $compare.image)) "shot -Baseline reports the wind's change ($($compare.changedPercent)%) and saves the compare image"
        $rows = @(& $godot --headless --path $game -s res://compare.gd -- (Join-Path $first 'sway_pair.png') (Join-Path $second 'sway_pair.png') 2>&1 | ForEach-Object { "$_" } | Where-Object { $_.StartsWith('COMPARE ') })
        $r = if ($rows.Count) { $rows[0].Substring(8) | ConvertFrom-Json } else { $null }
        Assert-True ($r -and [double]$r.top -ge 0.4 -and [double]$r.top -le 0.75 -and [double]$r.roots -le 0.05) "the top tenth of the blades changed ($(if ($r) { $r.top })), the roots' tenth hardly ($(if ($r) { $r.roots }))"
    }

    foreach ($quote in '| 10,000 | 6,252 | 41 |', '| 40,000 | 25,002 | 41 |', '| 160,000 | 100,002 | 41 |', '-Sweep count=10000,40000,160000',
        '| Alpha scissor, no MSAA | 0% | 3.9% |', '| Alpha scissor, MSAA 4x | 3.4% | 4.1% |', '| Alpha scissor + alpha to coverage, MSAA 4x | 24% | 0.8% |',
        '| Alpha hash, no MSAA | 0% | 7.4% |', '(1.0% flipped)', 'the same 3.4% soft pixels and 3.8% flips', '(2,704 pixels against 1,383)',
        '`alpha_antialiasing_edge` 0.3', '`alpha_scissor_threshold` (0.5 by default)', '`alpha_hash_scale` 1 by default', '(`msaa_3d`, off by default)',
        '| Lit from the front (for scale) | 0.22 | 0.22 |', '| From behind, no backlight | 0 | 0 |', '| From behind, `backlight` 0.5 grey | 0.045 | 0.11 |', 'as brightly as from the front (0.22)',
        '| 0% | 8% | 39% | 74% | 100% |', '| 100% | 92% | 60% | 25% | 0% |', 'drawn fully to about 35 m', 'to 48 m, gone by 50 m', 'gone at 52 m',
        'within 0.01 m of', 'within 0.012 m of still', '(0.2 m both)', '0.47 m at 0.3 m', 'swayed 0.3 as far, root and all', 'more than twice its radius above or below', '4% and 76% under Compatibility', '(0.6 m)', '40% to 75% of the top tenth''s pixels changed', 'under 5% of the roots''',
        '`shot -Frames 10 -Output a`', '`shot -Frames 70 -Baseline a`', '`compare.changedPercent`', 'gave 1,173 points, none closer than 1.5 m', '(0.8 to 1.2)',
        '5% of the ground showed mixed colours with `blend_depth` 0.05 and 81% with 1', '(0.4 m)', '0.03 by default') {
        Assert-True ($page.Contains($quote)) "foliage.md quotes $quote"
    }
    foreach ($addon in 'Terrain3D', 'Heightmap terrain', 'TerraBrush', 'ProtonScatter') {
        Assert-True ($page.Contains($addon) -and $addons.Contains($addon) -and -not $addonStatus.Contains($addon)) "foliage.md names $addon, which docs/addons.md lists and addons-status.json does not"
    }
    Assert-True ($skill.Contains('[foliage.md](foliage.md)')) 'the godot-shaders-vfx skill links foliage.md'
    Assert-True ($procgen.Contains('scatter.gd') -and $procgen.Contains('foliage.md')) 'the procgen skill points to scatter.gd and foliage.md'
} finally {
    if (Test-Path -LiteralPath $game) { Remove-Item -LiteralPath $game -Recurse -Force }
}
if ($failures.Count) { Write-Host "$($failures.Count) foliage check(s) failed"; exit 1 }
Write-Host 'foliage self-test passed'
exit 0
