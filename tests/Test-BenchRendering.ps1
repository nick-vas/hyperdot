#!/usr/bin/env pwsh
# Self-test of bench's warm-up and first-use report (#419) on tests/bench-fixture's first_use.tscn, which draws a new
# material 2 seconds after it starts. Under Forward+ and Mobile (Vulkan, from an override.cfg in a copy of the fixture)
# its pipelines compile in the measured run: "pipelines.measured" counts them, and the hitch that frame made carries the
# count (hitches[].pipelines). Under Compatibility Godot counts no pipelines, and the same first use shows only as a hitch.
# "warmup" reports the frames bench leaves out of the measured run. "systemsMs" splits the frame: render CPU and GPU per
# frame, and the physics tick (the scene's costs 3 ms) as Godot's monitor gives it once a second. -GpuProfile adds the
# GPU time of each render pass Godot timed (gpuPasses[]; it leaves out those near zero) on every renderer; headless is refused.
# Needs Godot (GODOT_BIN, or the kit installs it), a display (on Linux `Xvfb :99 &` and DISPLAY=:99) and Vulkan (Mesa's
# lavapipe on a machine without a GPU: apt-get install mesa-vulkan-drivers).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
if ($IsLinux -and -not $env:DISPLAY) { throw 'bench needs a display: start Xvfb :99 & and set DISPLAY=:99' }
$env:LP_NUM_THREADS = '0'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
$temp = Join-Path ([IO.Path]::GetTempPath()) "bench-rendering-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
function Invoke-Bench([string]$Project, [string]$Label) {
    $out = pwsh -NoProfile -NonInteractive -File $kit bench -Json -Quiet -Project $Project -Results (Join-Path $temp "results-$Label") -Scene res://first_use.tscn -Uncapped -Warmup 1 -Seconds 4 -GpuProfile 2>$null
    $json = if ($out) { $out | ConvertFrom-Json } else { $null }
    if (-not $json -or -not $json.ok) { throw "bench ($Label) failed: $(if ($json) { $json.error | ConvertTo-Json -Depth 10 -Compress } else { 'no JSON result' })" }
    return $json.bench
}

# The material appears 2 s after the scene's first frame, 1 s into the measured run after a 1 s warm-up. A hitch's t is
# when its frame ended, so a long compile ends late: the frame started at t - ms.
function Test-Near([double]$Value, [double]$Want, [double]$Tolerance) { return [math]::Abs($Value - $Want) -le $Tolerance }
function Test-FirstUse($Hitch) {
    $started = [double]$Hitch.t - [double]$Hitch.ms / 1000
    return $started -ge 0.7 -and $started -le 1.5
}

try {
    $null = New-Item -ItemType Directory -Path $temp
    foreach ($method in 'forward_plus', 'mobile', 'gl_compatibility') {
        $copy = Join-Path $temp $method
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'bench-fixture') -Destination $copy -Recurse
        if ($method -ne 'gl_compatibility') {
            Set-Content -LiteralPath (Join-Path $copy 'override.cfg') -Value @('[rendering]', '', "renderer/rendering_method=`"$method`"", 'rendering_device/driver.linuxbsd="vulkan"', 'rendering_device/driver.windows="vulkan"')
        }
        $b = Invoke-Bench $copy $method
        if ($b.renderer -ne $method) { Assert-True $false "bench ran $($b.renderer), not ${method}: no Vulkan here? (Linux: apt-get install mesa-vulkan-drivers)"; continue }
        $w = $b.warmup
        $slowest = @($w.slowest | ForEach-Object { [double]$_.ms })
        Assert-True ($w.frames -gt 10 -and $slowest.Count -ge 1 -and $slowest.Count -le 5 -and [math]::Abs($slowest[0] - [double]$w.maxMs) -le 0.01 -and
            (($slowest | Sort-Object -Descending) -join ',') -eq ($slowest -join ',')) "${method}: warmup reports its $($w.frames) frames, the slowest $($w.maxMs) ms first, at most five"
        $s = $b.systemsMs
        Assert-True ((Test-Near $s.physicsTick.avg 3.0 1.5) -and $s.physicsTick.samples -ge 3 -and $s.renderCpu.samples -eq $b.frames -and $s.renderGpu.samples -eq $b.frames -and [double]$s.renderGpu.avg -gt 0) "${method}: systemsMs has the 3 ms physics tick ($($s.physicsTick.avg) ms over $($s.physicsTick.samples) seconds) and render CPU ($($s.renderCpu.avg)) and GPU ($($s.renderGpu.avg)) every frame"
        $passes = @($b.gpuPasses)
        $percent = ($passes | Measure-Object -Property percent -Sum).Sum
        $names = @($passes | ForEach-Object pass)
        $own = @{ forward_plus = 'Render Opaque Pass'; mobile = 'Render Opaque + Transparent + Tonemap'; gl_compatibility = 'Depth Prepass' }[$method]
        Assert-True ($names -contains $own -and (Test-Near $percent 100 1) -and
            [double]$passes[0].avgMs -ge [double]$passes[-1].avgMs -and $passes[0].profiles -ge 2) "${method}: -GpuProfile reports each pass, slowest first, adding up to 100%, with '$own' ($($passes.Count) passes over $(if ($passes.Count) { $passes[0].profiles }) profiles; first $(if ($passes.Count) { "$($passes[0].pass) $($passes[0].avgMs) ms" }))"
        $p = $b.pipelines
        $kinds = @('canvas', 'mesh', 'surface', 'draw', 'specialization')
        $sums = @(foreach ($part in 'load', 'warmup', 'measured') { $total = 0; foreach ($k in $kinds) { $total += [int]$p.$part.$k }; [int]$p.$part.total -eq $total })
        Assert-True (@($sums | Where-Object { -not $_ }).Count -eq 0) "${method}: each part's total is the sum of the five monitors"
        $compiledHitches = @($b.hitches | Where-Object { $_.pipelines -gt 0 })
        if ($method -eq 'gl_compatibility') {
            $late = @($b.hitches | Where-Object { (Test-FirstUse $_) -and $_.ms -gt 4 * [double]$b.frameMs.p50 })
            Assert-True ([int]$p.load.total + [int]$p.warmup.total + [int]$p.measured.total -eq 0 -and $compiledHitches.Count -eq 0) "${method}: Godot counts no pipeline compilations ($([int]$p.measured.total) measured)"
            Assert-True ($late.Count -ge 1) "${method}: the first use is still a hitch about 1 s into the run ($(@($late | ForEach-Object { "$($_.ms) ms at $($_.t) s" }) -join ', '))"
        } else {
            Assert-True ([int]$p.measured.total -ge 2 -and [int]$p.measured.surface -ge 1 -and [int]$p.measuredFrames -ge 1 -and [int]$p.measuredHitches -ge 1) "${method}: the new material's pipelines compile in the measured run ($($p.measured | ConvertTo-Json -Depth 5 -Compress)), in $($p.measuredFrames) frame(s), $($p.measuredHitches) a hitch"
            Assert-True ($compiledHitches.Count -ge 1 -and (Test-FirstUse $compiledHitches[0]) -and $compiledHitches[0].ms -gt 4 * [double]$b.frameMs.p50) "${method}: the hitch at the first use, about 1 s into the run, carries them ($(@($compiledHitches | ForEach-Object { "$($_.pipelines) at $($_.t) s, $($_.ms) ms" }) -join ', '))"
        }
    }
    $out = pwsh -NoProfile -NonInteractive -File $kit bench -Json -Quiet -Project (Join-Path $PSScriptRoot 'bench-fixture') -Results (Join-Path $temp 'results-headless') -Headless -GpuProfile -Seconds 1 2>$null
    $json = if ($out) { $out | ConvertFrom-Json } else { $null }
    Assert-True ($json -and -not $json.ok -and $json.error.code -eq 'invalid-arguments') "-GpuProfile with -Headless is refused: $(if ($json) { $json.error.code })"
} finally {
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures.Count) { throw "$($failures.Count) bench rendering check(s) failed" }
Write-Host 'bench warm-up, first-use pipelines, systems and GPU passes self-test passed'
exit 0
