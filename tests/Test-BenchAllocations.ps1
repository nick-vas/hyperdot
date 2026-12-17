#!/usr/bin/env pwsh
# Self-test of bench's per-frame allocations (issue 392) on tests/bench-alloc-fixture-cs, a C# game that registers the
# monitors hyperdot/allocated_bytes and hyperdot/allocated_bytes_main in an autoload: a scene that allocates nothing
# reports 0 frames allocating on the main thread, --alloc (16 characters a frame on the main thread) allocates in every
# measured frame and fails -MaxAllocBytesPerFrame 0 with bench-over-allocations, though no gen-0 collection need happen,
# --alloc-worker allocates on another thread only and passes a 0 limit with a warning (allocations.otherThreadsWarning), and a sweep marks the value over the limit instead
# of failing. The limit judges the main thread: the count on every thread includes the runtime's own threads (its
# background JIT compiler), which can allocate a few KB in any frame, so every check that expects 0 bytes reads the
# main-thread fields; a check on every thread would fail at random (it did on CI, on the sweep's 0-byte row). bench.csv gains the
# allocation columns, an older file's header with them. A GDScript game has no allocations field, and a limit there is
# refused (bench-subject-missing); a limit below -1 is refused (invalid-arguments). Headless, so it needs Godot .NET
# (GODOT_BIN) and the .NET SDK but no display.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$fixture = Join-Path $PSScriptRoot 'bench-alloc-fixture-cs'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
$temp = Join-Path ([IO.Path]::GetTempPath()) "bench-alloc-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
function Invoke-KitBench([string]$Project, [string]$Results, [string[]]$Arguments) {
    $out = pwsh -NoProfile -NonInteractive -File $kit bench -Json -Quiet -Project $Project -Results $Results -Headless -Warmup 1 -Seconds 2 @Arguments 2>$null
    return $(if ($out) { $out | ConvertFrom-Json } else { $null })
}
function Read-BenchFile([string]$Results) {
    $file = Join-Path $Results 'bench.json'
    return $(if (Test-Path -LiteralPath $file) { Get-Content -LiteralPath $file -Raw | ConvertFrom-Json } else { $null })
}
function Format-Error($Doc) { if ($Doc -and $Doc.PSObject.Properties['error']) { $Doc.error | ConvertTo-Json -Depth 5 -Compress } else { 'no output' } }

try {
    # Nothing allocated per frame, with an older bench.csv already in the folder: its header gains the new columns.
    $results = Join-Path $temp 'idle'
    New-Item -ItemType Directory -Force $results | Out-Null
    Set-Content -LiteralPath (Join-Path $results 'bench.csv') -Value @('"time","label","frames"', '"2026-01-01T00:00:00","old","100"')
    $d = Invoke-KitBench $fixture $results @('-MaxAllocBytesPerFrame', '0', '-Label', 'idle')
    Assert-True ($d -and $d.ok) "a scene that allocates nothing passes -MaxAllocBytesPerFrame 0: $(Format-Error $d)"
    $a = if ($d -and $d.ok) { $d.bench.allocations } else { $null }
    # Main thread only: the runtime's threads may have allocated in some frame, and that must not fail the 0 limit above.
    Assert-True ($a -and $a.mainFramesAllocating -eq 0 -and $a.mainBytesPerFrame.max -eq 0 -and $a.mainTotalBytes -eq 0 -and
        $a.framesAllocating -le $d.bench.frames) "no frame allocated on the main thread: $($a | ConvertTo-Json -Depth 4 -Compress)"
    Assert-True ($d -and $d.ok -and $d.bench.maxAllocBytesPerFrame -eq 0) 'the limit is in the result'
    $rows = @(Import-Csv -LiteralPath (Join-Path $results 'bench.csv'))
    $columns = if ($rows.Count -gt 0) { @($rows[0].PSObject.Properties.Name) } else { @() }
    Assert-True ($rows.Count -eq 2 -and $rows[0].label -eq 'old' -and $rows[0].frames -eq '100' -and $rows[1].label -eq 'idle' -and
        @('allocMaxBytes', 'allocFrames', 'allocMainMaxBytes', 'p99Ms' | Where-Object { $_ -notin $columns }).Count -eq 0 -and
        $rows[1].allocMainMaxBytes -eq '0' -and $rows[1].allocMaxBytes -ne '' -and $rows[0].allocMaxBytes -eq '') "an older bench.csv keeps its row and gains the columns: $($columns -join ',')"

    # 16 characters a frame on the main thread: every measured frame allocates, and a 0 limit fails naming the worst frames.
    $results = Join-Path $temp 'alloc'
    $d = Invoke-KitBench $fixture $results @('-MaxAllocBytesPerFrame', '0', '-GameArgs', '--alloc')
    Assert-True ($d -and -not $d.ok -and $d.error.code -eq 'bench-over-allocations') "allocating every frame fails a 0 limit: $(Format-Error $d)"
    Assert-True ($d -and -not $d.ok -and $d.error.message -match 'none is allowed' -and $d.error.message -match 'per-frame-alloc' -and $d.error.message -match 'on the main thread') "the message names the worst frames and the rule: $(if ($d) { $d.error.message })"
    $b = Read-BenchFile $results
    $a = if ($b) { $b.allocations } else { $null }
    Assert-True ($a -and $a.framesAllocating -eq $b.frames -and $a.mainFramesAllocating -eq $b.frames -and $a.bytesPerFrame.max -gt 0 -and
        $a.firstAllocatingSeconds -lt 0.1 -and @($a.worstFrames).Count -eq 10) "every one of the $(if ($b) { $b.frames }) frames allocated: $(if ($a) { "$($a.framesAllocating) frames, at most $($a.bytesPerFrame.max) B" })"
    # The collection count lags: small steady garbage need not collect in a short run, which is why the bytes are counted.
    $gen0 = if ($b -and $b.customMonitors.PSObject.Properties['game/gc_gen0']) { $b.customMonitors.'game/gc_gen0'.delta } else { $null }
    Write-Host "       game/gc_gen0 rose by $gen0 in the same run"
    $d = Invoke-KitBench $fixture (Join-Path $temp 'alloc-limit') @('-MaxAllocBytesPerFrame', '1024', '-GameArgs', '--alloc')
    Assert-True ($d -and $d.ok) "the same scene passes a limit above what it allocates: $(Format-Error $d)"


    # Another thread allocates, the main thread does not: counted on every thread, and the limit, which judges the main
    # thread, passes at 0.
    $results = Join-Path $temp 'worker'
    $d = Invoke-KitBench $fixture $results @('-GameArgs', '--alloc-worker', '-MaxAllocBytesPerFrame', '0')
    $a = if ($d -and $d.ok) { $d.bench.allocations } else { $null }
    Assert-True ($a -and $a.framesAllocating -gt 0 -and $a.mainFramesAllocating -eq 0 -and $a.mainBytesPerFrame.max -eq 0 -and $a.mainTotalBytes -eq 0) "a worker thread's allocations are not the main thread's, and pass a 0 limit: $(if ($a) { "$($a.framesAllocating) frames, main $($a.mainFramesAllocating)" } else { Format-Error $d })"
    # The worker allocates every millisecond, so in every frame: the limit does not judge it, and the warning says so.
    Assert-True ($a -and 2 * $a.otherFramesAllocating -gt $d.bench.frames -and $a.otherBytesPerFrame.max -gt 0 -and
        $a.otherThreadsWarning -match 'judges the main thread only') "the worker's garbage is named in a warning: $(if ($a) { $a.otherThreadsWarning })"

    # A sweep marks the value over the limit and carries the largest frame per row. The 0-byte row's main thread allocates
    # nothing (exactly 0); its count on every thread may not be 0 (the runtime's threads), and is not what the limit judges.
    # The 4096-byte row allocates an array of 4096 bytes and its header on the main thread every frame.
    $results = Join-Path $temp 'sweep'
    $d = Invoke-KitBench $fixture $results @('-Sweep', 'bytes=0,4096', '-MaxAllocBytesPerFrame', '1024')
    Assert-True ($d -and $d.ok -and $d.sweep.maxAllocBytesPerFrame -eq 1024) "a sweep over the allocation limit still passes: $(Format-Error $d)"
    if ($d -and $d.ok) {
        $first, $second = @($d.sweep.rows)
        Assert-True ($first.withinLimits -and $first.allocMainMaxBytes -eq 0 -and $null -ne $first.allocMaxBytes) "the 0-byte value is within the limit, 0 B on the main thread: $($first | Select-Object value, withinLimits, code, allocMaxBytes, allocMainMaxBytes | ConvertTo-Json -Depth 3 -Compress)"
        Assert-True (-not $second.withinLimits -and $second.code -eq 'bench-over-allocations' -and $second.allocMainMaxBytes -ge 4096 -and $second.allocMaxBytes -ge $second.allocMainMaxBytes) "the 4096-byte value is marked over: $($second | Select-Object value, withinLimits, code, allocMaxBytes, allocMainMaxBytes | ConvertTo-Json -Depth 3 -Compress)"
        Assert-True ((@($d.sweep.withinLimits) -join ',') -eq '0') "withinLimits: $(@($d.sweep.withinLimits) -join ',')"
    }

    # A GDScript game registers no monitor: no allocations, and a limit would measure nothing, so it is refused.
    $gd = Join-Path $PSScriptRoot 'bench-fixture'
    $results = Join-Path $temp 'gd'
    $d = Invoke-KitBench $gd $results @('-Scene', 'res://sweep.tscn')
    Assert-True ($d -and $d.ok -and $null -eq $d.bench.allocations) "without the monitor there is no allocations field: $(Format-Error $d)"
    $d = Invoke-KitBench $gd (Join-Path $temp 'gd-limit') @('-Scene', 'res://sweep.tscn', '-MaxAllocBytesPerFrame', '0')
    Assert-True ($d -and -not $d.ok -and $d.error.code -eq 'bench-subject-missing' -and $d.error.message -match 'hyperdot/allocated_bytes') "a limit without the monitor is refused: $(Format-Error $d)"
    $d = Invoke-KitBench $gd (Join-Path $temp 'gd-bad') @('-Scene', 'res://sweep.tscn', '-MaxAllocBytesPerFrame', '-2')
    Assert-True ($d -and -not $d.ok -and $d.error.code -eq 'invalid-arguments') "a limit below -1 is refused: $(Format-Error $d)"
} finally {
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures.Count -gt 0) {
    Write-Host "$($failures.Count) check(s) failed" -ForegroundColor Red
    exit 1
}
Write-Host 'All bench allocation checks passed'
# The last kit run failed on purpose; its exit code is not this test's.
exit 0
