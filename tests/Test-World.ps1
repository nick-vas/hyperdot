#!/usr/bin/env pwsh
# The world skill (#418) and the templates in ci/godot/templates/world, measured in Godot 4.8:
#   - tests/world/streaming.gd headless: chunk_streamer.gd's loaded square at rest and after a step, no reloads across a
#     border crossed back and forth, the most chunks loaded in a flight, a missing chunk skipped, the synchronous mode, the
#     floating origin's shift, float32 positions far out, road_ribbon.gd's width, centre, UVs, trims and faces, what a data
#     layer's collisions do hidden and disabled, and every class and property the skill names;
#   - the bench recipe: tests/world/flight.tscn flies a camera at 40 m/s over heavy chunks (tests/world/make_chunks.gd,
#     about 1 MB of text scene each), through `bench -Sweep streaming=threaded,sync`, headless: the main-thread loads
#     hitch at every border, the threaded ones do not.
# tests/Test-WorldCs.ps1 runs the C# twins. Every number checked here is one the skill quotes.
# Needs Godot (GODOT_BIN, or the kit installs it); no display.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
function Join-Coords($List) { return (@($List | ForEach-Object { "$($_[0]),$($_[1])" }) -join ' ') }

$skill = [System.IO.File]::ReadAllText((Join-Path $root '.agents/skills/world/SKILL.md'))
$game = Join-Path ([System.IO.Path]::GetTempPath()) "world-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
New-Item -ItemType Directory $game | Out-Null
try {
    Set-Content -LiteralPath (Join-Path $game 'project.godot') -Value @('config_version=5', '', '[application]', '', 'config/name="World"')
    foreach ($file in 'streaming.gd', 'make_chunks.gd', 'flight.gd', 'flight.tscn') { Copy-Item -LiteralPath (Join-Path $PSScriptRoot "world/$file") -Destination $game }
    foreach ($file in 'chunk_streamer.gd', 'road_ribbon.gd') { Copy-Item -LiteralPath (Join-Path $root "ci/godot/templates/world/$file") -Destination $game }
    if (-not $env:GODOT_BIN -or -not (Test-Path -LiteralPath $env:GODOT_BIN)) {
        $null = & pwsh -NoProfile -NonInteractive -File $kit setup -Json -Quiet -Project (Join-Path $root 'examples/gdscript') 2>$null
        $env:GODOT_BIN = @(Get-ChildItem -LiteralPath $(if ($env:GODOT_TOOLS_DIR) { $env:GODOT_TOOLS_DIR } else { Join-Path $HOME '.hyperdot' }) -Recurse -File |
            Where-Object { $_.Name -match '^Godot_v[\d.]+-stable(_mono)?_(linux\.x86_64|linux\.arm64|win64\.exe)$' } | Sort-Object { $_.Name -match '_mono' } |
            Select-Object -First 1 | ForEach-Object FullName) | Select-Object -First 1
    }
    $godot = $env:GODOT_BIN
    & $godot --path $game --import --headless *> $null

    $out = @(& $godot --headless --fixed-fps 60 --path $game -s res://streaming.gd 2>&1 | ForEach-Object { "$_" })
    $errors = @($out | Where-Object { $_ -match '^ERROR:|SCRIPT ERROR' })
    $line = @($out | Where-Object { $_.StartsWith('STREAMING ') })
    Assert-True ($line.Count -eq 1 -and $errors.Count -eq 0) "streaming.gd ran without errors$(if ($errors.Count -or -not $line.Count) { ': ' + ((@($errors) + @($out | Select-Object -Last 5)) -join ' | ') })"
    if ($line.Count) {
        $s = $line[0].Substring(10) | ConvertFrom-Json
        $st = $s.settle
        Assert-True ((Join-Coords $st.settle.loaded) -eq '-1,-1 -1,0 -1,1 0,-1 0,0 0,1 1,-1 1,0 1,1' -and [int]$st.settle.most_per_frame -eq 1) "at rest, load_radius 1 loads the 3 x 3 square, one chunk added a frame ($(Join-Coords $st.settle.loaded))"
        Assert-True ((@($st.settle.setup_done) -join ' ') -eq 'False True False') "setup_done is true once the square is there, and never without a target ($(@($st.settle.setup_done) -join ' '))"
        Assert-True ([int]$st.step.loads -eq 12 -and [int]$st.step.frees -eq 0 -and @($st.step.loaded).Count -eq 12) "a step into the next chunk loads its new column and frees nothing (unload_radius 2): $($st.step.loads) loads, $($st.step.frees) frees"
        Assert-True ([int]$st.border.loads -eq 0 -and [int]$st.border.frees -eq 0) "40 crossings back and forth over one border load and free nothing ($($st.border.loads), $($st.border.frees))"
        Assert-True ([int]$st.flight.most -le 25 -and [int]$st.flight.farthest -le 2 -and [bool]$st.flight.has_3x3 -and -not [bool]$st.flight.gap_loaded) "flying 10 chunks: at most $($st.flight.most) loaded (of (2 x 2 + 1)^2 = 25), the 3 x 3 square at the end, nothing past unload_radius, the missing chunk skipped"
        Assert-True ([int]$s.sync.after_one_frame -eq 9) "threaded off, all 9 are there after one frame ($($s.sync.after_one_frame)): the frame the hitch lands on"
        $o = $s.origin
        Assert-True ((@($o.shifts) -join ',') -eq '160' -and [double]$o.target -eq -10 -and [double]$o.target_world -eq 150 -and [double]$o.other -eq 40 -and [double]$o.chunk_4_0 -eq -32 -and (@($o.centre) -join ',') -eq '4,0') "origin_shift_distance 100: at x 150 the world shifts by 160 m (5 chunks); the target is at -10 (150 in the world), a floating_origin node at 200 at 40, chunk (4, 0) at -32"
        $ne = $s.nested
        Assert-True ([double]$ne.player -eq -10 -and [double]$ne.camera -eq -10 -and [double]$ne.camera_local -eq 0 -and [double]$ne.camera_world -eq 150) "a camera (the target) under a player in floating_origin: both move once, the player to -10 with the camera still on it ($($ne | ConvertTo-Json -Depth 3 -Compress))"
        Assert-True ([bool]$s.freed.reloaded -and [int]$s.freed.loaded -eq 9 -and [int]$s.freed.after_target_freed -eq 9) "a chunk freed by other code loads again; with the target freed the streamer stops, keeping what it has ($($s.freed | ConvertTo-Json -Depth 3 -Compress))"
        $p = $s.precision
        Assert-True ([double]$p.'1' -eq 0.977 -and [double]$p.'10' -eq 0.977 -and [double]$p.'100' -eq 0 -and [double]$p.'100_5mm' -eq 7.813) "float32: 1 mm is 0.977 mm at 1 and 10 km and lost at 100 km, where 5 mm moves 7.813 ($($p | ConvertTo-Json -Depth 5 -Compress))"
        $r = $s.roads
        Assert-True ([int]$r.straight.sections -eq 101 -and [double]$r.straight.width_min -eq 6 -and [double]$r.straight.width_max -eq 6 -and [double]$r.straight.v_end -eq 25 -and [int]$r.straight.normals_not_up -eq 0) "a straight 100 m road: 101 sections 6 m wide, v 25 at the end (4 m a repeat), every face up by Godot's winding ($($r.straight | ConvertTo-Json -Depth 5 -Compress))"
        Assert-True ([double]$r.bend.width_min -ge 5.99 -and [double]$r.bend.width_max -le 6.01 -and [double]$r.bend.stray -le 0.05) "on a bend it stays 6 m wide and centred on the curve ($($r.bend.width_min) to $($r.bend.width_max) m, $($r.bend.stray) m off)"
        Assert-True ([double]$r.trimmed.first_z -eq -5 -and [double]$r.trimmed.last_z -eq -95 -and [double]$r.trimmed.v_end -eq 22.5 -and [int]$r.too_short.surfaces -eq 0) "trimmed 5 m at each end for a junction it runs from 5 to 95 m; trimmed to less than a step it is empty"
        $l = $s.layers
        Assert-True ([int]$l.disable_mode -eq 0 -and [bool]$l.shown -and [bool]$l.hidden -and -not [bool]$l.disabled -and [bool]$l.enabled_again) "a data layer: hidden, its collisions stay; process_mode disabled removes them (disable_mode remove, the default), and enabling it brings them back"
        $n = $s.names
        Assert-True (@($n.missing).Count -eq 0 -and [math]::Abs([double]$n.bake_interval - 0.2) -lt 0.0001 -and (@($n.cell_size) -join ',') -eq '2,2,2' -and [double]$n.path_interval -eq 1) "every class and property the skill names exists; Curve3D.bake_interval 0.2, GridMap.cell_size 2 m, CSGPolygon3D.path_interval 1$(if (@($n.missing).Count) { ': missing ' + (@($n.missing) -join ', ') })"
    }

    # The bench recipe: heavy chunks, then the flight with the chunks loaded on a thread and on the main thread.
    $made = @(& $godot --headless --path $game -s res://make_chunks.gd 2>&1 | ForEach-Object { "$_" } | Where-Object { $_.StartsWith('CHUNKS ') })
    Assert-True ($made.Count -eq 1 -and $made[0] -match '^CHUNKS 39 (?<bytes>\d+)$' -and [int]$Matches.bytes -gt 500000) "make_chunks.gd saved 39 heavy chunks ($($made -join ''))"
    & $godot --path $game --import --headless *> $null
    $results = Join-Path $game 'bench'
    $bench = pwsh -NoProfile -NonInteractive -File $kit bench -Json -Quiet -Project $game -Results $results -Scene res://flight.tscn -Headless -Warmup 1 -Seconds 6 -Sweep streaming=threaded,sync -Expect monitor:world/streaming=sweep 2>$null
    $b = if ($bench) { $bench | ConvertFrom-Json } else { $null }
    Assert-True ($b -and $b.ok -and @($b.sweep.rows).Count -eq 2) "bench -Sweep streaming=threaded,sync ran$(if ($b -and -not $b.ok) { ': ' + $b.error.message })"
    if ($b -and $b.ok) {
        $threaded, $sync = @($b.sweep.rows)
        $syncRun = Get-Content -LiteralPath (Join-Path $results 'bench.streaming-sync.json') -Raw | ConvertFrom-Json
        $threadedRun = Get-Content -LiteralPath (Join-Path $results 'bench.streaming-threaded.json') -Raw | ConvertFrom-Json
        $atBorders = @($syncRun.hitches | Where-Object { ([double]$_.pos[0] % 32) -lt 1.5 })
        Assert-True ([double]$sync.maxMs -gt 100 -and [int]$syncRun.hitchCount -ge 4 -and $atBorders.Count -eq @($syncRun.hitches).Count) "on the main thread every border is a hitch: $($syncRun.hitchCount) frames up to $($sync.maxMs) ms, each within 1.5 m past a border ($(@($syncRun.hitches | ForEach-Object { $_.pos[0] }) -join ', '))"
        Assert-True ([double]$threaded.maxMs -lt [double]$sync.maxMs / 4 -and [int]$threadedRun.hitchCount -le 2) "on a thread the worst frame is $($threaded.maxMs) ms with $($threadedRun.hitchCount) hitch(es), against $($sync.maxMs) ms"
    }

    foreach ($quote in 'load_threaded_request', 'unload_radius', 'max_adds_per_frame', 'origin_shift_distance', 'floating_origin', '0.977 mm',
        '7.8 mm', '-Sweep streaming=threaded,sync', 'process_mode', 'still collides', 'CSGPolygon3D', 'MODE_PATH', 'bake_interval', '0.2',
        'road_ribbon.gd', 'start_trim', 'GridMap', 'cell_size', 'World Partition', 'over 100 ms', 'within 1.5 m') {
        Assert-True ($skill.Contains($quote)) "the world skill quotes $quote"
    }
} finally {
    if (Test-Path -LiteralPath $game) { Remove-Item -LiteralPath $game -Recurse -Force }
}
if ($failures.Count) { Write-Host "$($failures.Count) world check(s) failed"; exit 1 }
Write-Host 'world self-test passed'
exit 0
