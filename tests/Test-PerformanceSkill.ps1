#!/usr/bin/env pwsh
# The performance skill's rendering.md (#419) drawn under Forward+ and Mobile (Vulkan) and Compatibility (OpenGL) by
# tests/performance/batching.gd: its two batching tables (draw calls for 24 boxes and for 100 sprites, read from the skill),
# and its table of render passes: the four slowest passes of a lit scene under --gpu-profile are among those it names for
# that renderer. Every Class.property and project setting the skill names exists in Godot.
# Needs Godot (GODOT_BIN, or the kit installs it), a display (DISPLAY=:99 with Xvfb on Linux) and Vulkan (a GPU driver, or
# Mesa's lavapipe: apt-get install mesa-vulkan-drivers).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
if ($IsLinux -and -not $env:DISPLAY) { Write-Host 'FAILED no display: start Xvfb :99 and set DISPLAY=:99'; exit 1 }
. (Join-Path $root 'ci/godot/lib/Common.ps1')
. (Join-Path $root 'ci/godot/lib/Measure.ps1')

$skill = [System.IO.File]::ReadAllLines((Join-Path $root '.agents/skills/performance/rendering.md'))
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

$rows3d = @{ '24 boxes, each its own mesh and material' = 'own'; '24 boxes sharing one mesh and one material' = 'shared'; 'One `MultiMeshInstance3D` of 24' = 'multimesh' }
$rows2d = @{ '100 sprites, one texture' = 'one_texture'; '100 sprites, ten textures taking turns in drawing order' = 'ten_alternating'
    "100 sprites, ten textures, each texture's sprites drawn together" = 'ten_grouped'; '100 sprites, one texture, each with its own `CanvasItemMaterial`' = 'own_materials' }
$table3d = Get-SkillTable '3D'
$table2d = Get-SkillTable '2D'
$passTable = Get-SkillTable 'Renderer'
Assert-True ($table3d.Count -eq 3 -and @($table3d | Where-Object { -not $rows3d.ContainsKey($_[0]) }).Count -eq 0 -and
    $table2d.Count -eq 4 -and @($table2d | Where-Object { -not $rows2d.ContainsKey($_[0]) }).Count -eq 0) "the skill's batching tables have their rows ($($table3d.Count) and $($table2d.Count))"
$columns = @{ forward_plus = 1; mobile = 2; gl_compatibility = 3 }
$passRows = @{ forward_plus = 'Forward+'; mobile = 'Mobile'; gl_compatibility = 'Compatibility' }

$game = Join-Path ([System.IO.Path]::GetTempPath()) "perf-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
New-Item -ItemType Directory $game | Out-Null
try {
    Set-Content -LiteralPath (Join-Path $game 'project.godot') -Value @('config_version=5', '', '[application]', '', 'config/name="Performance"', '',
        '[display]', '', 'window/size/viewport_width=320', 'window/size/viewport_height=180', 'window/vsync/vsync_mode=0')
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'performance/batching.gd') -Destination $game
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
        $out = @(& $godot --path $game --rendering-method $name --rendering-driver $renderer[1] --audio-driver Dummy --resolution 320x180 --gpu-profile -s res://batching.gd 2>&1 | ForEach-Object { "$_" })
        $line = @($out | Where-Object { $_.StartsWith('PERF ') })
        if ($line.Count -eq 0) { Assert-True $false "$name reported its counts ($(($out | Select-Object -Last 8) -join ' | '))"; continue }
        $run = $line[0].Substring(5) | ConvertFrom-Json
        if ($run.renderer -ne $name) { Assert-True $false "Godot ran $($run.renderer), not ${name}: no Vulkan here? (Linux: apt-get install mesa-vulkan-drivers)"; continue }
        if ($name -eq 'forward_plus') {
            $said = [regex]::Match(($skill -join "`n"), '`rendering/2d/batching/item_buffer_size` \((?<n>\d+)\)')
            Assert-True ($said.Success -and [int]$said.Groups['n'].Value -eq [int]$run.item_buffer_size) "item_buffer_size's default is $($run.item_buffer_size), as the skill says ($(if ($said.Success) { $said.Groups['n'].Value } else { 'not found' }))"
        }
        foreach ($table in @(@($table3d, $rows3d, '3d'), @($table2d, $rows2d, '2d'))) {
            foreach ($row in $table[0]) {
                $measured = [int]$run.($table[2]).($table[1][$row[0]])
                Assert-True ($measured -eq [int]$row[$columns[$name]]) "${name}: $($row[0]): $($row[$columns[$name]]) draw call(s) as the skill says ($measured)"
            }
        }
        # The profile's lines all print before batching.gd's report; Get-BenchGpuPasses reads between bench's markers and drops
        # the first profile (in bench it covers the warm-up), so an empty one goes first: CI's lavapipe may print only one.
        $passes = @(Get-BenchGpuPasses (@('@@bench-measuring', 'GPU PROFILE (total 0ms):') + @($out | Where-Object { $_ -notmatch '^PERF ' }) + @('@@bench-measured')))
        $named = @($passTable | Where-Object { $_[0] -in $passRows[$name], 'All three' } | ForEach-Object { [regex]::Matches($_[1], '`(?<p>[^`]+)`') | ForEach-Object { $_.Groups['p'].Value } })
        $top = @($passes | Select-Object -First 4 | ForEach-Object pass)
        $unnamed = @($top | Where-Object { $_ -notin $named -and -not ($_ -like 'Process * Compositor Effects' -and $named -contains 'Process ... Compositor Effects') })
        Assert-True ($top.Count -ge 2 -and $unnamed.Count -eq 0) "${name}: the slowest passes ($($top -join ', ')) are among those the skill names for it or for all three$(if ($unnamed.Count) { '; not named: ' + ($unnamed -join ', ') })"
    }

    # Every Class.property, Class.method and project setting the skill names exists in Godot 4.8.
    $names = @([regex]::Matches(($skill -join "`n"), '`(?<c>[A-Z][A-Za-z0-9]+)\.(?<p>[a-z][a-z0-9_]*)`') | Where-Object { $_.Groups['p'].Value -notin 'cs', 'md', 'gd', 'png', 'tscn', 'tres', 'ps1', 'cfg', 'json' } |
        ForEach-Object { "$($_.Groups['c'].Value).$($_.Groups['p'].Value)" } | Sort-Object -Unique)
    $settings = @([regex]::Matches(($skill -join "`n"), '`(?<s>rendering/[a-z0-9_/.]+)`') | ForEach-Object { $_.Groups['s'].Value } | Sort-Object -Unique)
    $check = Join-Path $game 'names.gd'
    Set-Content -LiteralPath $check -Value @('extends SceneTree', 'func _init() -> void:', "`tfor n in `"$($names -join ',')`".split(`",`"):",
        "`t`tvar parts := n.split(`".`")", "`t`tif not ClassDB.class_exists(parts[0]) or not (parts[1] in ClassDB.class_get_property_list(parts[0]).map(func(p): return p[`"name`"]) or ClassDB.class_has_method(parts[0], parts[1]) or ClassDB.class_has_integer_constant(parts[0], parts[1])):",
        "`t`t`tprint(`"MISSING `" + n)", "`tfor s in `"$($settings -join ',')`".split(`",`"):", "`t`tif not ProjectSettings.has_setting(s):", "`t`t`tprint(`"MISSING `" + s)", "`tprint(`"CHECKED `")", "`tquit()")
    $out = @(& $godot --headless --path $game -s res://names.gd 2>&1 | ForEach-Object { "$_" })
    $missing = @($out | Where-Object { $_.StartsWith('MISSING ') } | ForEach-Object { $_.Substring(8) })
    Assert-True (@($out | Where-Object { $_ -eq 'CHECKED ' }).Count -eq 1 -and $missing.Count -eq 0 -and $names.Count -ge 2 -and $settings.Count -ge 2) "every Class.property and project setting the skill names exists in Godot ($($names.Count) names, $($settings.Count) settings$(if ($missing.Count) { '; missing: ' + ($missing -join ', ') }))"
} finally {
    Remove-Item -Recurse -Force -LiteralPath $game -ErrorAction SilentlyContinue
}

if ($failures.Count) { throw "$($failures.Count) performance skill check(s) failed" }
Write-Host 'performance skill: batching and render passes as rendering.md says'
exit 0
