#!/usr/bin/env pwsh
# The asset-pipeline skill's geometry page (.agents/skills/asset-pipeline/geometry.md, #410) and the template in
# ci/godot/templates/geometry, measured in Godot 4.8 under a display, on Forward+ and Compatibility:
#   - tests/geometry/geometry.gd: the HLOD example tests/geometry/hlod.tscn walked out to 56 m and back, with its details
#     following the proxy (visibility_parent), the proxy fading its dependencies, each detail with its own range, and
#     visibility_parent cleared at run time; 10,000 MeshInstance3D nodes against one MultiMeshInstance3D (objects, draw
#     calls, render CPU time); impostor.gd's box, bake, quad and swap against the tree it stands for; LODs generated at run
#     time; and every class and setting the page names;
#   - the LOD recipe: tests/geometry/lod_field.tscn through `bench -Sweep lod=0,1,8` (triangles at each threshold).
# tests/Test-GeometryCs.ps1 runs the C# twin; tests/Test-DoctorFixture.ps1 the doctor rule. Every number checked here is
# one the page or the skill quotes. Needs Godot (GODOT_BIN, or the kit installs it), a display (DISPLAY on Linux) and Vulkan
# for Forward+ (Linux without a GPU: Mesa's lavapipe, apt-get install mesa-vulkan-drivers).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
# The walk's [distance, objects, triangles] rows as "distance:triangles" pairs.
function Join-Walk($Rows) { return (@($Rows | ForEach-Object { "$($_[0]):$($_[2])" }) -join ' ') }

if ($IsLinux -and -not $env:DISPLAY) { throw 'Test-Geometry needs a display: start Xvfb :99 and set DISPLAY=:99' }
$page = [System.IO.File]::ReadAllText((Join-Path $root '.agents/skills/asset-pipeline/geometry.md'))
$skill = [System.IO.File]::ReadAllText((Join-Path $root '.agents/skills/asset-pipeline/SKILL.md'))
$game = Join-Path ([System.IO.Path]::GetTempPath()) "geometry-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
New-Item -ItemType Directory $game | Out-Null
try {
    Set-Content -LiteralPath (Join-Path $game 'project.godot') -Value @('config_version=5', '', '[application]', '', 'config/name="Geometry"')
    foreach ($file in 'geometry.gd', 'hlod.tscn', 'lod_field.gd', 'lod_field.tscn') { Copy-Item -LiteralPath (Join-Path $PSScriptRoot "geometry/$file") -Destination $game }
    Copy-Item -LiteralPath (Join-Path $root 'ci/godot/templates/geometry/impostor.gd') -Destination $game
    if (-not $env:GODOT_BIN -or -not (Test-Path -LiteralPath $env:GODOT_BIN)) {
        $null = & pwsh -NoProfile -NonInteractive -File $kit setup -Json -Quiet -Project (Join-Path $root 'examples/gdscript') 2>$null
        $env:GODOT_BIN = @(Get-ChildItem -LiteralPath $(if ($env:GODOT_TOOLS_DIR) { $env:GODOT_TOOLS_DIR } else { Join-Path $HOME '.hyperdot' }) -Recurse -File |
            Where-Object { $_.Name -match '^Godot_v[\d.]+-stable(_mono)?_(linux\.x86_64|linux\.arm64|win64\.exe)$' } | Sort-Object { $_.Name -match '_mono' } |
            Select-Object -First 1 | ForEach-Object FullName) | Select-Object -First 1
    }
    $godot = $env:GODOT_BIN
    & $godot --path $game --import --headless *> $null

    $runs = @{}
    foreach ($renderer in 'forward_plus', 'gl_compatibility') {
        $out = @(& $godot --path $game --rendering-method $renderer --rendering-driver $(if ($renderer -eq 'forward_plus') { 'vulkan' } else { 'opengl3' }) --audio-driver Dummy -s res://geometry.gd 2>&1 | ForEach-Object { "$_" })
        $errors = @($out | Where-Object { $_ -match '^ERROR:|SCRIPT ERROR' })
        $line = @($out | Where-Object { $_.StartsWith('GEOMETRY ') })
        Assert-True ($line.Count -eq 1 -and $errors.Count -eq 0) "geometry.gd ran on $renderer without errors$(if ($errors.Count -or -not $line.Count) { ': ' + ((@($errors) + @($out | Select-Object -Last 5)) -join ' | ') })"
        if ($line.Count) { $runs[$renderer] = $line[0].Substring(9) | ConvertFrom-Json }
    }
    foreach ($renderer in @($runs.Keys | Sort-Object)) {
        $g = $runs[$renderer]
        Assert-True ($g.renderer -eq $renderer) "the run drew with $renderer ($($g.renderer))$(if ($g.renderer -ne $renderer) { ': no Vulkan here? (Linux: apt-get install mesa-vulkan-drivers)' })"
        $h = $g.hlod
        Assert-True ((Join-Walk $h.parent) -eq '10:48 47:48 50:48 53:48 56:20 53:20 50:20 47:20 44:48 10:48') "$($renderer): details following the proxy swap together, at 55 m out and 45 m back ($(Join-Walk $h.parent))"
        Assert-True ((Join-Walk $h.dependencies) -eq '10:48 47:68 50:68 53:68 56:20 53:68 50:68 47:68 44:48 10:48') "$($renderer): the proxy fading its dependencies draws both from 45 to 55 m ($(Join-Walk $h.dependencies))"
        Assert-True ((Join-Walk $h.own) -eq '10:48 47:48 50:48 53:48 56:56 53:56 50:56 47:56 44:48 10:48') "$($renderer): each detail with its own range, the roof goes at 56 m and 3 details stay with the proxy ($(Join-Walk $h.own))"
        Assert-True (@($h.cleared | Where-Object { $_[2] -ne 68 }).Count -eq 0) "$($renderer): visibility_parent cleared at run time leaves the proxy drawn at every distance ($(Join-Walk $h.cleared))"
        $m = $g.multimesh.'10000'
        Assert-True ([int]$m.nodes.objects -eq 10000 -and [int]$m.multimesh.objects -eq 1 -and [int]$m.multimesh.draws -eq 1) "$($renderer): 10,000 nodes are 10,000 objects, one MultiMesh 1 object and 1 draw call"
        $i = $g.impostor
        Assert-True ([bool]$i.baked -and (@($i.size) -join 'x') -eq '256x256' -and [double]$i.corner_alpha -eq 0 -and [double]$i.crown_alpha -eq 1 -and [bool]$i.mipmaps) "$($renderer): the impostor bakes a 256-pixel texture, clear around the tree and opaque on it, with mipmaps"
        Assert-True ((@($i.bounds) -join ',') -eq '0,4,6.5,4' -and [math]::Abs([double]$i.view_size - 6.5) -lt 0.001 -and [int]$i.billboard -eq 2 -and [bool]$i.sibling) "$($renderer): the tree's box is 4 x 6.5 x 4 m from the ground, the quad turns around Y beside it"
        $model = [int]$i.model_pixels; $quad = [int]$i.quad_pixels
        Assert-True ($model -gt 1000 -and [math]::Abs($quad - $model) / $model -lt 0.01) "$($renderer): at 30 m the quad covers $quad pixels against the model's $model (under 1% apart)"
        Assert-True ([math]::Abs([double]$i.view_size_with_lamp - 6.5) -lt 0.001) "$($renderer): a lamp of range 10 m in the tree leaves its box alone ($($i.view_size_with_lamp))"
        Assert-True ((@($i.wide_walk | ForEach-Object { "$($_[0]):$($_[1])" }) -join ' ') -eq '20:2 39:2 41:1 60:1') "$($renderer): a model 30 m wide linked at 40 m swaps as one ($(@($i.wide_walk | ForEach-Object { "$($_[0]):$($_[1])" }) -join ' '))"
        Assert-True ((@($g.names.model_front) -join ',') -eq '0,0,1' -and [double]$g.names.grid_cell -eq 2) "$($renderer): Vector3.MODEL_FRONT is +Z and GridMap's cell_size 2 m"
        Assert-True ((@($i.walk | ForEach-Object { "$($_[0]):$($_[1])" }) -join ' ') -eq '30:2 41:2 43:1 41:1 37:2 30:2') "$($renderer): linked at 40 m with margin 2, the model draws to 42 m going out and returns at 38 m ($(@($i.walk | ForEach-Object { "$($_[0]):$($_[1])" }) -join ' '))"
        Assert-True ([int]$g.lods.triangles -eq 16640 -and [int]$g.lods.lods -eq 11) "$($renderer): a 16,640-triangle sphere gets 11 LOD levels at run time ($($g.lods.lods))"
        $n = $g.names
        Assert-True (@($n.missing).Count -eq 0 -and -not [bool]$n.settings.'rendering/textures/streaming/enabled' -and [int]$n.settings.'rendering/textures/streaming/memory_budget_mb' -eq 512 -and [int]$n.settings.'rendering/textures/streaming/max_lod' -eq 3 -and -not [bool]$n.settings.'rendering/occlusion_culling/use_occlusion_culling') "$($renderer): every class, method and setting the page names exists (MultiMesh colours too); streaming off, 512 MB, max_lod 3; occlusion culling off$(if (@($n.missing).Count) { ': missing ' + (@($n.missing) -join ', ') })"
    }
    if ($runs.ContainsKey('forward_plus')) {
        $m = $runs['forward_plus'].multimesh.'10000'
        # 4.7 to 9.7 times on CI's runners, over 10 on a desktop CPU: the ratio follows the machine, so the claim is 3.
        Assert-True ([int]$m.nodes.draws -eq 1 -and [double]$m.nodes.cpu_ms -gt 3 * [double]$m.multimesh.cpu_ms) "Forward+ merges 10,000 copies into 1 draw call but culls each: $($m.nodes.cpu_ms) ms of render CPU against $($m.multimesh.cpu_ms) for one MultiMesh"
    }
    if ($runs.ContainsKey('gl_compatibility')) {
        $m = $runs['gl_compatibility'].multimesh.'10000'
        Assert-True ([int]$m.nodes.draws -eq 10000 -and [double]$m.nodes.cpu_ms -gt 1.5 * [double]$m.multimesh.cpu_ms) "Compatibility draws 10,000 copies one by one: $($m.nodes.cpu_ms) ms against $($m.multimesh.cpu_ms) for one MultiMesh"
    }

    # The LOD recipe: the field at three thresholds.
    $results = Join-Path $game 'bench'
    $bench = pwsh -NoProfile -NonInteractive -File $kit bench -Json -Quiet -Project $game -Results $results -Scene res://lod_field.tscn -Warmup 1 -Seconds 3 -Sweep lod=0,1,8 -Expect monitor:view/lod_threshold=sweep 2>$null
    $b = if ($bench) { $bench | ConvertFrom-Json } else { $null }
    Assert-True ($b -and $b.ok -and @($b.sweep.rows).Count -eq 3) "bench -Sweep lod=0,1,8 ran$(if ($b -and -not $b.ok) { ': ' + $b.error.message })"
    if ($b -and $b.ok) {
        $tris = @(foreach ($value in '0', '1', '8') { [int](Get-Content -LiteralPath (Join-Path $results "bench.lod-$value.json") -Raw | ConvertFrom-Json).primitives.avg })
        Assert-True (($tris -join ',') -eq '998400,4136,704') "the field draws 998,400 triangles with LOD off, 4,136 at the default threshold and 704 at 8 ($($tris -join ', '))"
    }

    foreach ($quote in 'visibility_parent', '48', '(20)', '(56)', '(68)', '55 m', '45 m', 'Dependencies', 'Clearing `visibility_parent` at run time',
        '16,640', '11 levels', '2,860', '2,838', 'under 1%', '42 m', '38 m', 'BILLBOARD_FIXED_Y', 'ALPHA_CUT_DISCARD', '| 10,000 | 1 | over 3 times the MultiMesh''s |',
        '| 10,000 | 10,000 | over 1.5 times the MultiMesh''s |', '41.8 m', 'lamp''s 10 m range', '`Vector3.MODEL_FRONT`', '2 m, `GridMap`''s default `cell_size`', '100 or more', 'Populate Surface', '998,400', '4,136', '| 8 | 704 |',
        '-Sweep lod=0,1,8', '`memory_budget_mb` (512)', '`max_lod` (3)', '`rendering/textures/streaming/enabled` (false)', 'StreamedTexture2D',
        'TextureStreaming', 'ResourceImporterStreamedTexture', 'Nanite', 'Hi-Z', 'Virtual texturing', 'GPU-driven', 'Hierarchical instanced') {
        Assert-True ($page.Contains($quote)) "geometry.md quotes $quote"
    }
    foreach ($quote in '[geometry.md](geometry.md)', 'visibility_parent', 'within 1%', 'over three times', '`doctor` notes 100 or more', '-Sweep lod=0,1,8') {
        Assert-True ($skill.Contains($quote)) "the skill quotes $quote"
    }
} finally {
    if (Test-Path -LiteralPath $game) { Remove-Item -LiteralPath $game -Recurse -Force }
}
if ($failures.Count) { Write-Host "$($failures.Count) geometry check(s) failed"; exit 1 }
Write-Host 'geometry self-test passed'
exit 0
