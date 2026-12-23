# `bench` and `shot`: measure a scene's frame pacing, and save real screenshots of scenes. Both run the game with a window by
# default, because a headless run draws nothing: bench -Headless still works but measures CPU time only, and shot needs a display.

# Linux without a display server cannot open a window. Say so before Godot fails with a less helpful message. The advice is
# to start Xvfb and set DISPLAY, not xvfb-run: xvfb-run merges stderr into stdout, which breaks -Json.
function Assert-Display([string]$What) {
    if ($IsLinux -and -not $env:DISPLAY -and -not $env:WAYLAND_DISPLAY) {
        Stop-GodotCi ("$What needs a display, and this machine has none. Start a virtual one (Xvfb :99 &, then export DISPLAY=:99) " +
            "and run again: $(Format-KitCommand "$What ..."). Not xvfb-run: it mixes stderr into stdout, which breaks -Json") 'no-display'
    }
}

# -GameArgs '--a','--b' arrives as one "--a,--b" string when the script is started with pwsh -File, so split on commas the
# same way -Runners and -Preset are split. A single game argument therefore cannot contain a comma.
function Split-GameArgs([string[]]$GameArgs) {
    @($GameArgs | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

# Engine arguments shared by bench and shot. Audio is replaced by the dummy driver: it is not what is being measured, and on
# machines without a sound device the real driver prints an engine error.
function Get-WindowArgs([string]$Resolution, [switch]$Uncapped, [int]$MaxFps) {
    $arguments = @('--audio-driver', 'Dummy')
    if ($Resolution) {
        if ($Resolution -notmatch '^\d+x\d+$') { Stop-GodotCi "-Resolution must look like 1920x1080, not '$Resolution'" 'invalid-arguments' }
        $arguments += '--resolution', $Resolution
    }
    if ($Uncapped) { $arguments += '--disable-vsync' }
    if ($MaxFps -gt 0) { $arguments += '--max-fps', "$MaxFps" }
    return $arguments
}

function Invoke-Bench {
    param($Info, [string]$Scene, [double]$Seconds, [double]$Warmup, [string]$Resolution, [switch]$Uncapped, [int]$MaxFps,
        [switch]$Headless, [double]$BudgetMs, [string]$Label, [string]$ResultsDir, [string[]]$GameArgs, [double]$HotspotCell,
        [double]$MaxDrawCalls, [double]$MaxLoadMs, [switch]$GpuValidation, [string]$RunName = '', [object[]]$Expect = @(),
        [double]$MaxAllocBytesPerFrame = -1, [switch]$GpuProfile)
    if ($HotspotCell -lt 0) { Stop-GodotCi "-HotspotCell must be a size above 0 (or 0 for the default), not $HotspotCell" 'invalid-arguments' }
    if ($MaxDrawCalls -lt 0) { Stop-GodotCi "-MaxDrawCalls must be 0 (no limit) or more, not $MaxDrawCalls" 'invalid-arguments' }
    if ($MaxLoadMs -lt 0) { Stop-GodotCi "-MaxLoadMs must be 0 (no limit) or more, not $MaxLoadMs" 'invalid-arguments' }
    Assert-MaxAllocBytesPerFrame $MaxAllocBytesPerFrame
    if (-not $Headless) { Assert-Display 'bench' }
    $tool = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../tools/bench.gd')).Path -replace '\\', '/'
    $engine = @('--path', $Info.ProjectDir) + (Get-WindowArgs $Resolution -Uncapped:$Uncapped -MaxFps $MaxFps) + @(Get-GpuValidationArgs -On:$GpuValidation)
    if ($Headless) { $engine = @('--headless') + $engine }
    if ($GpuProfile) {
        if ($Headless) { Stop-GodotCi '-GpuProfile needs a display: nothing is drawn headless' 'invalid-arguments' }
        $engine += '--gpu-profile'
    }
    $user = @("--bench-seconds=$Seconds", "--bench-warmup=$Warmup") + $(if ($Scene) { "--bench-scene=$Scene" }) +
        $(if ($HotspotCell -gt 0) { "--bench-cell=$HotspotCell" }) + $(if ($Resolution) { "--bench-size=$Resolution" }) +
        @(foreach ($e in $Expect) { "--bench-subject=$(if ($e.Exact) { '=' })$($e.Count):$($e.Subject)" }) +
        @(Split-GameArgs $GameArgs)

    New-Item -ItemType Directory -Force $ResultsDir | Out-Null
    # A sweep keeps each run's log and result apart: bench.<run>.log, bench.<run>.json.
    $stem = if ($RunName) { "bench.$RunName" } else { 'bench' }
    $log = Join-Path $ResultsDir "$stem.log"
    Start-LogGroup "Benchmark $(if ($Scene) { $Scene } else { 'main scene' }) for $Seconds s after $Warmup s warm-up"
    # The result is one line, printed as the tool quits: Godot gets a short grace to exit after it, then it is stopped and the
    # result kept (#471), so a game whose shutdown blocks costs a warning, not the time limit and the numbers.
    $code = Invoke-Logged $env:GODOT_BIN (@($engine) + @('-s', $tool, '--') + @($user)) $log -DoneLine '^@@bench \{'
    Stop-LogGroup
    $lateExit = Get-LateExit $code 'the benchmark' 'the result is kept'
    if (-not $lateExit -and $code -ne 0) { Stop-GodotCi "Godot exited with $code during the benchmark" 'bench-failed' }
    # A sweep runs this once per value and round: a later run that exited in time does not hide an earlier one's late exit.
    if ($lateExit -or -not $script:JsonDoc.Contains('lateExit')) { Set-JsonField lateExit $(if ($lateExit) { [ordered]@{ run = $(if ($RunName) { $RunName }) } + $lateExit }) }
    $line = Get-Content -LiteralPath $log | Where-Object { $_ -match '^@@bench ' } | Select-Object -Last 1
    if (-not $line) { Stop-GodotCi "The benchmark printed no result; see $stem.log" 'bench-failed' }
    $result = ($line -replace '^@@bench ', '') | ConvertFrom-Json -AsHashtable
    if ($result.ContainsKey('error')) { Stop-GodotCi "Benchmark: $($result.error)" 'bench-failed' }
    # No frame measured: no numbers, and nothing to hold against -BudgetMs, so the run is not a pass.
    if ($result.frames -le 0) { Stop-GodotCi "The benchmark measured no frames in $Seconds s; see $stem.log" 'bench-failed' }

    $result['label'] = $Label
    $result['budgetMs'] = $BudgetMs
    $result['maxDrawCalls'] = $MaxDrawCalls
    $result['maxLoadMs'] = $MaxLoadMs
    $result['maxAllocBytesPerFrame'] = $MaxAllocBytesPerFrame
    # Assigned in two steps: an if expression unrolls an empty or one-item array (to $null or the item).
    $result['gpuPasses'] = $null
    if ($GpuProfile) { $result['gpuPasses'] = @(Get-BenchGpuPasses @(Get-Content -LiteralPath $log)) }
    if ($result['allocations']) { $result.allocations['otherThreadsWarning'] = Get-BenchOtherThreadsWarning $result.allocations $result.frames $MaxAllocBytesPerFrame }
    $subjects = @(Complete-BenchSubjects @($result['subjects']) @($Expect))
    $result['subjects'] = $subjects
    $short = @($subjects | Where-Object { -not $_.ok })
    # A run of another scene or size than asked for is no measurement of it (#472). Without -Scene the main scene may well be a
    # boot scene that moves on, and an -Expect that was met proves the subject was there: then it is a warning.
    $elsewhere = Get-BenchSceneProblem $result
    $sceneFails = $elsewhere -and $Scene -and ($subjects.Count -eq 0 -or $short.Count -gt 0)
    $result['sceneWarning'] = $(if ($elsewhere -and -not $sceneFails) { $elsewhere })
    $sizeFails = $false -eq $result['sizeMatches']
    $result | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $ResultsDir "$stem.json") -Encoding utf8
    # A run that did not measure its subject keeps its bench.json (subjects[] says why) but adds no row to the trend.
    if ($short.Count -eq 0 -and -not $sceneFails -and -not $sizeFails) { Add-BenchCsvRow (Join-Path $ResultsDir 'bench.csv') $result }
    Set-JsonField bench $result

    $summary = "{0} frames: avg {1} fps, 1% low {2}, 0.1% low {3}, p99 {4} ms, max {5} ms, {6} frame(s) over 33 ms, {7} hitch(es)" -f
        $result.frames, $result.fps.avg, $result.fps.low1, $result.fps.low01, $result.frameMs.p99, $result.frameMs.max, $result.over33ms, $result.hitchCount
    Write-CiLog $summary
    Write-CiLog ("Loaded in {0} ms (resource {1}, instantiate {2}, first frame {3}); {4} draw calls a frame on average, {5} at most" -f
        $result.loadMs, $result.loadBreakdownMs.resource, $result.loadBreakdownMs.instantiate, $result.loadBreakdownMs.firstFrame, $result.drawCalls.avg, $result.drawCalls.max)
    $warm = $result['warmup']
    $pipelines = $result['pipelines']
    if ($warm -and $pipelines) {
        Write-CiLog ("Warm-up (not measured): {0} frame(s), slowest {1} ms, {2} hitch(es); pipelines compiled: {3} loading, {4} warming up, {5} measured" -f
            $warm.frames, $warm.maxMs, $warm.hitchCount, $pipelines.load.total, $pipelines.warmup.total, $pipelines.measured.total)
        if ($pipelines.measured.total -gt 0) {
            Write-CiLog ("First use: {0} measured frame(s) compiled pipelines, {1} of them a hitch (hitches[].pipelines): show it once behind a loading screen, or bake shaders at export" -f
                $pipelines.measuredFrames, $pipelines.measuredHitches)
        }
        if ($result.renderer -eq 'gl_compatibility') { Write-CiLog 'Compatibility: Godot counts no pipeline compilations, so a first-use hitch shows only as a hitch' }
    }
    $systems = $result['systemsMs']
    if ($systems) {
        Write-CiLog ("By system: render CPU {0} ms a frame (p99 {1}), GPU {2} (p99 {3}); slowest physics tick of each second {4} ms on average (max {5}), navigation {6} (max {7})" -f
            $systems.renderCpu.avg, $systems.renderCpu.p99, $systems.renderGpu.avg, $systems.renderGpu.p99,
            $systems.physicsTick.avg, $systems.physicsTick.max, $systems.navigationTick.avg, $systems.navigationTick.max)
    }
    if ($GpuProfile) {
        $passes = @($result['gpuPasses'])
        if ($passes.Count) { Write-CiLog "GPU passes over $($passes[0].profiles) profile(s), slowest first: $(@($passes | Select-Object -First 5 | ForEach-Object { "$($_.pass) $($_.avgMs) ms ($($_.percent)%)" }) -join ', ')" }
        else { Write-CiLog '-GpuProfile: Godot printed no GPU profile in the measured run (it prints about once a second: a shorter run may end before the first)' }
    }
    Write-CiLog "Frame times: $((@($result.frameHistogram) | ForEach-Object { "$(if ($null -eq $_.toMs) { "over $($_.fromMs)" } else { "up to $($_.toMs)" }) ms $($_.percent)%" }) -join ', ')"
    if ($result.display -eq 'headless') { Write-CiLog 'Headless: nothing was drawn, so these are CPU timings only' }
    if ($result.camera -eq 'none') {
        Write-CiLog 'No active Camera3D or Camera2D in the root viewport, so no hotspots: frame times have no place'
    } else {
        Write-CiLog "Slowest places ($($result.camera) camera, cells of $($result.hotspotCell)):"
        foreach ($spot in @($result.hotspots) | Select-Object -First 3) {
            Write-CiLog "  around ($($spot.centre -join ', ')): p99 $($spot.p99Ms) ms, max $($spot.maxMs) ms over $($spot.frames) frames"
        }
    }
    foreach ($monitor in $result.customMonitors.GetEnumerator()) { Write-CiLog "  $($monitor.Key): +$($monitor.Value.delta)" }
    $allocations = $result['allocations']
    if ($allocations) {
        $main = if ($null -ne $allocations.mainBytesPerFrame) { "; main thread: $($allocations.mainFramesAllocating) frame(s), at most $($allocations.mainBytesPerFrame.max) B" } else { '' }
        Write-CiLog ("Allocated: {0} of {1} frame(s), at most {2} B a frame (p99 {3}, avg {4}), {5} B in all{6}" -f
            $allocations.framesAllocating, $result.frames, $allocations.bytesPerFrame.max, $allocations.bytesPerFrame.p99, $allocations.bytesPerFrame.avg, $allocations.totalBytes, $main)
    }
    if ($allocations -and $allocations.otherThreadsWarning) { Write-CiLog "Warning: $($allocations.otherThreadsWarning)" }
    foreach ($subject in $subjects) { Write-CiLog "Subject $(Format-BenchSubject $subject)" }
    if ($result.sceneWarning) { Write-CiLog "WARN: $($result.sceneWarning)" }
    # After the numbers are saved and reported: GPU validation errors, then errors the game printed while measured, still
    # fail the run.
    $validation = if ($GpuValidation) { Get-GpuValidation @(Get-Content -LiteralPath $log) } else { $null }
    if ($validation) { Set-JsonField gpuValidation $validation.Report; Assert-GpuValidation $validation.Report 'The benchmark' }
    Assert-GodotLogClean $log 'The benchmark' -Expected $(if ($validation) { $validation.Lines } else { @() })
    # Numbers of another scene, or size, come before any limit, and before -Expect, whose subject is missing because of it.
    if ($sceneFails) {
        Stop-GodotCi ("$elsewhere. Something sent the game elsewhere (a boot or save autoload, the scene's own _ready): start it where it stays, " +
            'with a flag the game reads (-GameArgs), or, for a run meant to move on, prove what bench measured with -Expect') 'bench-scene-replaced'
    }
    if ($sizeFails) {
        Stop-GodotCi ("The benchmark ran at $($result.resolution), not the $Resolution asked for, in $($result.otherSizeFrames) of $($result.frames) frames: the game set its own window size (a settings autoload " +
            'restoring a saved one, fullscreen), or the screen is too small for it. The game can skip that when OS.get_environment("HYPERDOT_RUN") is "1"') 'bench-size'
    }
    # A run that did not measure its subject has numbers about something else: that comes before any limit.
    if ($short.Count -gt 0) {
        Stop-GodotCi ("The benchmark did not measure what -Expect says it should: $(@($short | ForEach-Object { Format-BenchSubject $_ }) -join '; '). " +
            'The numbers are about a scene without it: check that the scene sets it up, that its nodes are in the group, and that the camera sees them') 'bench-subject-missing'
    }
    # A limit on allocations with nothing counting them would pass by measuring nothing.
    if ($MaxAllocBytesPerFrame -ge 0 -and -not $allocations) {
        Stop-GodotCi ('-MaxAllocBytesPerFrame needs the game to register the monitor hyperdot/allocated_bytes (C#: ' +
            'Performance.AddCustomMonitor("hyperdot/allocated_bytes", Callable.From(() => GC.GetTotalAllocatedBytes(true))) in an ' +
            "autoload's _Ready; the performance skill, C#: zero garbage in the frame loop), and it is not registered") 'bench-subject-missing'
    }
    # Every limit that was crossed is named; the code is the first of them, in this order.
    $over = @(
        if ($BudgetMs -gt 0 -and $result.frameMs.p99 -gt $BudgetMs) { @{ code = 'bench-over-budget'; text = "p99 frame time $($result.frameMs.p99) ms is over the budget of $BudgetMs ms" } }
        if ($MaxDrawCalls -gt 0 -and $result.drawCalls.avg -gt $MaxDrawCalls) { @{ code = 'bench-over-draw-calls'; text = "$($result.drawCalls.avg) draw calls a frame on average is over -MaxDrawCalls $MaxDrawCalls" } }
        if ($MaxLoadMs -gt 0 -and $result.loadMs -gt $MaxLoadMs) { @{ code = 'bench-over-load-time'; text = "the scene took $($result.loadMs) ms to load, over -MaxLoadMs $MaxLoadMs" } }
        if ($MaxAllocBytesPerFrame -ge 0 -and (Get-BenchJudgedAllocBytes $allocations) -gt $MaxAllocBytesPerFrame) { @{ code = 'bench-over-allocations'; text = Format-BenchAllocations $allocations $result.frames $MaxAllocBytesPerFrame } }
    )
    if ($over.Count -gt 0) { Stop-GodotCi (@($over | ForEach-Object { $_.text }) -join '; ') $over[0].code }
}

# Where a benchmark's measured frames were spent when it was not all in the scene asked for, in words; $null when it was. A
# scene that left and came back during the warm-up is fine: the measured frames are what counts.
function Get-BenchSceneProblem($Result) {
    $others = @($Result['scenes'] | Where-Object { $_['scene'] -ne $Result['askedScene'] })
    if ($others.Count -eq 0) { return $null }
    $total = 0.0; $away = 0.0
    foreach ($s in @($Result['scenes'])) { $total += $s['frames'] }
    foreach ($s in $others) { $away += $s['frames'] }
    $where = @($others | ForEach-Object { if ($null -eq $_['scene']) { 'no scene Godot knows of (current_scene was null)' } else { $_['scene'] } }) -join ', '
    return "$([math]::Round(100 * $away / $total))% of the measured frames were not in $($Result['scene']) but in $where (the scene changed $($Result['sceneReplacedAt']) s after it started)"
}

# -MaxAllocBytesPerFrame: -1 is off (the default), 0 allows no allocation at all (unlike -MaxDrawCalls and -MaxLoadMs, where
# 0 is no limit), more allows that many bytes in any one frame.
function Assert-MaxAllocBytesPerFrame([double]$Limit) {
    if ($Limit -lt 0 -and $Limit -ne -1) { Stop-GodotCi "-MaxAllocBytesPerFrame must be -1 (off), 0 (no allocation at all) or more, not $Limit" 'invalid-arguments' }
}

# The bytes -MaxAllocBytesPerFrame judges: the most one frame allocated on the main thread, where _Process, _PhysicsProcess
# and signal handlers run, when the game registers hyperdot/allocated_bytes_main; every thread otherwise. The count on every
# thread includes the runtime's own threads (its background JIT compiler, the thread pool), which can allocate a few KB in
# a frame of a scene that allocates nothing: judged by it, a 0 limit failed at random. The price: the main thread does not
# see the game's own worker threads, so garbage a frame hands to them (Parallel.For, Task.Run, WorkerThreadPool from
# _Process) passes the limit: Get-BenchOtherThreadsWarning says so without failing the run.
function Get-BenchJudgedAllocBytes($Allocations) {
    if ($null -ne $Allocations.mainBytesPerFrame) { return $Allocations.mainBytesPerFrame.max }
    return $Allocations.bytesPerFrame.max
}

# With a limit that judged the main thread: a warning (never a failure) when the other threads allocated more than the
# limit in some frame and allocated in over half the frames, the pattern of work handed out every frame. The runtime's
# own threads allocate in a few frames, not most, so they alone do not raise it. $null otherwise.
function Get-BenchOtherThreadsWarning($Allocations, [int]$Frames, [double]$Limit) {
    if ($Limit -lt 0 -or $null -eq $Allocations.otherBytesPerFrame) { return $null }
    if ($Allocations.otherBytesPerFrame.max -le $Limit -or 2 * $Allocations.otherFramesAllocating -le $Frames) { return $null }
    return ("other threads allocated in $($Allocations.otherFramesAllocating) of $Frames frame(s), at most " +
        "$($Allocations.otherBytesPerFrame.max) B in one: -MaxAllocBytesPerFrame judges the main thread only, so work a frame hands to " +
        'worker threads (Parallel.For, Task.Run, WorkerThreadPool) passes it while its garbage still costs collections')
}

# bench-over-allocations in words: how many frames went over on the thread(s) judged, the worst of them (with the main
# thread's share) and where to look.
function Format-BenchAllocations($Allocations, [int]$Frames, [double]$Limit) {
    $worst = @($Allocations.worstFrames | Select-Object -First 3 | ForEach-Object {
            "$($_.bytes) B at $($_.t) s$(if ($null -ne $_.mainBytes) { " ($($_.mainBytes) B on the main thread)" })" })
    $allowed = if ($Limit -eq 0) { 'none is allowed' } else { "-MaxAllocBytesPerFrame is $Limit" }
    $judged = if ($null -ne $Allocations.mainBytesPerFrame) {
        "$($Allocations.mainFramesAllocating) of $Frames frame(s) allocated on the main thread, at most $($Allocations.mainBytesPerFrame.max) B in one ($allowed); the worst on every thread"
    } else { "$($Allocations.framesAllocating) of $Frames frame(s) allocated on any thread (hyperdot/allocated_bytes_main is not registered), at most $($Allocations.bytesPerFrame.max) B in one ($allowed); the worst" }
    return ("${judged}: $($worst -join ', '). The architecture runner's per-frame-alloc rule names allocations in _Process; a 0 limit may need a longer -Warmup " +
        'for first-use allocations')
}

# bench -Sweep <name>=<v1,v2,...>: the parameter and its values, or a stop (invalid-arguments). -Sweep a=1,2 arrives as
# @('a=1', '2') from PowerShell and as 'a=1,2' through pwsh -File: joined with commas first.
# Also shot -Options (-Flag Options, -Command shot): the same <name>=<values> form.
function ConvertFrom-BenchSweep([string[]]$Sweep, [string]$Flag = 'Sweep', [string]$Command = 'bench') {
    $text = (@($Sweep | ForEach-Object { "$_".Trim() } | Where-Object { $_ }) -join ',')
    if ($text -notmatch '^(?<name>[A-Za-z][A-Za-z0-9_-]*)=(?<values>.+)$') {
        Stop-GodotCi "-$Flag takes <name>=<value1>,<value2>,..., e.g. -$Flag particles=100,1000,10000 (the game gets --particles=100 and so on), not '$text'" 'invalid-arguments'
    }
    $name = $Matches['name']; $valuesText = $Matches['values']
    if ($name -like "$Command-*") { Stop-GodotCi "-$Flag $name would clash with $Command's own --$Command-* flags; name the game's flag" 'invalid-arguments' }
    $values = @($valuesText -split ',' | ForEach-Object { $_.Trim() })
    if (@($values | Where-Object { -not $_ -or $_ -match '\s' }).Count -gt 0) { Stop-GodotCi "-$Flag $name has an empty value or one with spaces: '$valuesText'" 'invalid-arguments' }
    $twice = @($values | Group-Object | Where-Object Count -gt 1 | ForEach-Object Name)
    if ($twice) { Stop-GodotCi "-$Flag $name names $($twice -join ', ') more than once" 'invalid-arguments' }
    return [pscustomobject]@{ Name = $name; Values = $values }
}

# bench -Expect <subject>=<n>[@<percent>]: what the run must have measured, or a stop (invalid-arguments). The subject is a
# node group, counted as the members drawn, or monitor:<name>, a Performance monitor the game registers; n is the count a
# sample must reach, or "sweep" for exactly the -Sweep value of each run (Get-FlagNumbers: a monitor also takes values that
# are not counts); percent is the share of samples that must reach it
# (95 when left out). -Expect wig=16,crowd=8 arrives as one 'wig=16,crowd=8' through pwsh -File: split on commas.
function ConvertFrom-BenchExpect([string[]]$Expect, $Sweep) {
    $entries = @($Expect | ForEach-Object { "$_" -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if (-not $entries.Count) { Stop-GodotCi '-Expect is empty (a variable that was not set?), so it would check nothing' 'invalid-arguments' }
    $parsed = foreach ($entry in $entries) {
        if ($entry -notmatch '^(?<subject>[^=@]+?)=(?<count>\d{1,9}|sweep)(?:@(?<percent>\d{1,3}(?:\.\d+)?))?$') {
            Stop-GodotCi ("-Expect takes <subject>=<count>[@<percent>], e.g. -Expect hair=16 (16 nodes of group hair drawn in 95% of " +
                "samples), monitor:enemies/active=40@80 or wig=sweep (the -Sweep value), not '$entry'") 'invalid-arguments'
        }
        $subject = $Matches['subject'].Trim(); $countText = $Matches['count']; $percentText = $Matches['percent']
        if ($subject -eq 'monitor:') { Stop-GodotCi "-Expect '$entry' names no monitor: monitor:<category>/<name>, as the game registered it" 'invalid-arguments' }
        $percent = if ($percentText) { [double]::Parse($percentText, [cultureinfo]::InvariantCulture) } else { 95.0 }
        if ($percent -le 0 -or $percent -gt 100) { Stop-GodotCi "-Expect '$entry': the share of samples must be above 0 and at most 100, not $percent" 'invalid-arguments' }
        if ($countText -eq 'sweep') {
            if (-not $Sweep) { Stop-GodotCi "-Expect '$entry' takes its count from -Sweep, and there is no -Sweep" 'invalid-arguments' }
            # A group's count is a whole number of nodes; a monitor can read any number, or a value's place in the list.
            $bad = @($Sweep.Values | Where-Object { $_ -notmatch '^\d{1,9}$' })
            if ($bad.Count -gt 0 -and $subject -notlike 'monitor:*') {
                Stop-GodotCi ("-Expect '$entry' counts nodes by the values of -Sweep $($Sweep.Name), which must then be whole numbers, not $($bad -join ', '); " +
                    "expect a monitor the game registers instead (monitor:<name>=sweep), which reads $(Format-FlagNumbers $Sweep.Values)") 'invalid-arguments'
            }
            Assert-FlagNumbersDiffer $Sweep.Values "-Expect '$entry'"
            $count = 'sweep'
        } else {
            $count = [int]::Parse($countText, [cultureinfo]::InvariantCulture)
            if ($count -lt 1) { Stop-GodotCi "-Expect '$entry': a count of 0 is always met, so it proves nothing; expect 1 or more" 'invalid-arguments' }
        }
        [pscustomobject]@{ Subject = $subject; Count = $count; Percent = $percent; Exact = $false }
    }
    $twice = @($parsed | Group-Object Subject -CaseSensitive | Where-Object Count -gt 1 | ForEach-Object Name)
    if ($twice) { Stop-GodotCi "-Expect names $($twice -join ', ') more than once" 'invalid-arguments' }
    return @($parsed)
}

# The number a game's monitor must read for each value of a swept flag or option (bench -Expect monitor:<name>=sweep, shot
# -Expect monitor:<name>=option): the value itself when every one is a number, else each value's place in the list, from 0
# (quality=low,medium,high reads 0, 1, 2). One value that is no number makes it places for all, so no two share a number by
# mixing the two. A monitor with an order of its own (low 0, medium 1, high 2) therefore needs the list in that order, none
# left out. Mapping is 'value' or 'index'; Numbers is value -> number.
function Get-FlagNumbers([string[]]$Values) {
    $numeric = @($Values | Where-Object { $_ -notmatch '^-?\d{1,15}(\.\d{1,9})?$' }).Count -eq 0
    $numbers = [System.Collections.Generic.Dictionary[string, double]]::new([StringComparer]::Ordinal)
    for ($i = 0; $i -lt $Values.Count; $i++) {
        $numbers[$Values[$i]] = if ($numeric) { [double]::Parse($Values[$i], [cultureinfo]::InvariantCulture) } else { $i }
    }
    return [pscustomobject]@{ Mapping = $(if ($numeric) { 'value' } else { 'index' }); Numbers = $numbers }
}

# Values written differently that are one number (1 and 1.0) would both be met by a game that never read the flag.
function Assert-FlagNumbersDiffer([string[]]$Values, [string]$What) {
    $same = @((Get-FlagNumbers $Values).Numbers.GetEnumerator() | Group-Object Value | Where-Object Count -gt 1)
    if ($same.Count) { Stop-GodotCi "$What cannot tell $(@($same[0].Group | ForEach-Object Key) -join ' and ') apart: they are the same number" 'invalid-arguments' }
}

# Those numbers in words: "0 for low, 1 for medium, 2 for high", or "the value itself".
function Format-FlagNumbers([string[]]$Values) {
    $flag = Get-FlagNumbers $Values
    if ($flag.Mapping -eq 'value') { return 'the value itself' }
    return (@($Values | ForEach-Object { "$($flag.Numbers[$_]) for $_" }) -join ', ')
}

# shot -Expect monitor:<name>=<number>, or =option with -Options <name>=...: what a Performance monitor of the game must read
# as each picture is taken, or a stop (invalid-arguments). $OptionName is $null without -Options and for -Options scenes.
function ConvertFrom-ShotExpect([string[]]$Expect, [string]$OptionName, [string[]]$OptionValues) {
    $entries = @($Expect | ForEach-Object { "$_" -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if (-not $entries.Count) { Stop-GodotCi '-Expect is empty (a variable that was not set?), so it would check nothing' 'invalid-arguments' }
    $parsed = foreach ($entry in $entries) {
        if ($entry -notmatch '^monitor:(?<monitor>[^=@]*[^=@\s])=(?<value>-?\d{1,15}(?:\.\d{1,9})?|option)$') {
            Stop-GodotCi ("shot -Expect takes monitor:<name>=<number>, e.g. -Expect monitor:procgen/seed=7 with -GameArgs '--seed=7', or " +
                "monitor:<name>=option with -Options, not '$entry' (counting a node group is for bench)") 'invalid-arguments'
        }
        $monitor = $Matches['monitor'].Trim(); $value = $Matches['value']
        if ($value -eq 'option' -and -not $OptionName) {
            Stop-GodotCi "-Expect '$entry' takes its number from -Options <name>=<v1>,<v2>,..., and this run has none" 'invalid-arguments'
        }
        if ($value -eq 'option') { Assert-FlagNumbersDiffer $OptionValues "-Expect '$entry'" }
        [pscustomobject]@{ Monitor = $monitor; Value = $(if ($value -eq 'option') { 'option' } else { [double]::Parse($value, [cultureinfo]::InvariantCulture) }) }
    }
    $twice = @($parsed | Group-Object Monitor -CaseSensitive | Where-Object Count -gt 1 | ForEach-Object Name)
    if ($twice) { Stop-GodotCi "-Expect names monitor:$($twice -join ', monitor:') more than once" 'invalid-arguments' }
    return @($parsed)
}

# One unmet shot -Expect in words, for the log and for shot-expect-unmet.
function Format-ShotExpect($Expectation) {
    if (-not $Expectation.registered) { return "monitor:$($Expectation.monitor) is not registered: the game never called Performance.add_custom_monitor(`"$($Expectation.monitor)`", ...)" }
    return "monitor:$($Expectation.monitor) read $(if ($null -eq $Expectation.read) { 'no number' } else { $Expectation.read }), not $($Expectation.expected)"
}

# -Expect for one run, its "sweep" counts replaced by that run's -Sweep value, which must then be met exactly: the run
# with hair=0 must draw none, and a game that ignores --hair and always draws 16 fails the runs that ask for fewer.
function Resolve-BenchExpect([object[]]$Expect, [string]$Value, [string[]]$Values) {
    $number = (Get-FlagNumbers $Values).Numbers[$Value]
    @(foreach ($e in $Expect) {
            $sweep = $e.Count -eq 'sweep'
            [pscustomobject]@{ Subject = $e.Subject; Count = $(if ($sweep) { $number } else { $e.Count }); Percent = $e.Percent; Exact = $sweep }
        })
}

# bench.gd's subjects with the verdict added: requiredPercent, metPercent (the share of samples that reached the count) and
# ok. They come back in the order they were passed.
function Complete-BenchSubjects([object[]]$Subjects, [object[]]$Expect) {
    $i = 0
    foreach ($subject in $Subjects) {
        $required = if ($i -lt $Expect.Count) { $Expect[$i].Percent } else { 95.0 }
        $i++
        $met = if ($subject['samples'] -gt 0) { 100.0 * $subject['met'] / $subject['samples'] } else { 0.0 }
        $subject['requiredPercent'] = $required
        $subject['metPercent'] = [math]::Round($met, 1)
        $subject['ok'] = $subject['samples'] -gt 0 -and $met -ge $required -and ($subject['kind'] -ne 'monitor' -or $subject['registered'])
        $subject
    }
}

# One subject in words, for the log and for bench-subject-missing.
function Format-BenchSubject($Subject) {
    $name = $Subject['name']; $count = $Subject['count']
    if ($Subject['kind'] -eq 'monitor' -and -not $Subject['registered']) {
        return "$name is not registered: the game never called Performance.add_custom_monitor(`"$($name.Substring(8))`", ...)"
    }
    if ($Subject['kind'] -eq 'group' -and $Subject['members']['max'] -eq 0 -and -not $Subject['ok']) { return "no node is in group '$name'" }
    $what = if ($Subject['kind'] -eq 'group') { "drawn min {0}, avg {1}, max {2} of up to {3} in the group" } else { 'read min {0}, avg {1}, max {2}' }
    $what = $what -f $count['min'], $count['avg'], $count['max'], $(if ($Subject['kind'] -eq 'group') { $Subject['members']['max'] })
    $verdict = if ($Subject['ok']) { 'ok' } else { "needs $($Subject['requiredPercent'])%" }
    $target = if ($Subject['exact']) { 'exactly' } else { 'at least' }
    return "${name}: $target $($Subject['expected']) in $($Subject['metPercent'])% of $($Subject['samples']) samples ($verdict); $what"
}

# One bench per value of -Sweep, the game getting --<name>=<value> after -GameArgs, labelled "<-Label> <name>=<value>":
# one bench.csv row each, bench.<name>-<value>.json and .log, and the sweep's table in the JSON. A value whose run goes over
# -BudgetMs, -MaxDrawCalls or -MaxLoadMs is marked, not a failure: finding where it crosses is the point. A run that
# cannot be measured (Godot fails, engine errors, no frames, -Expect not met) fails the sweep (bench-sweep-failed) after
# every value ran.
# -Rounds N runs the whole sweep N times, every other round in reverse order (A B, then B A), so a machine that warms up or
# slows down during the sweep weighs on every value alike. Each round is its own run (bench.<name>-<value>-r<round>.json,
# labelled "... round <n>"); a value's numbers are the medians of its rounds, p99Range the lowest and highest p99 among
# them, and vsFirst how far its p99 is from the first value's and whether the rounds tell the two apart (below). A value
# is ok when every round of it is.
function Invoke-BenchSweep {
    param($Info, $Sweep, [string]$Scene, [double]$Seconds, [double]$Warmup, [string]$Resolution, [switch]$Uncapped, [int]$MaxFps,
        [switch]$Headless, [double]$BudgetMs, [string]$Label, [string]$ResultsDir, [string[]]$GameArgs, [double]$HotspotCell,
        [double]$MaxDrawCalls, [double]$MaxLoadMs, [switch]$GpuValidation, [object[]]$Expect = @(), [int]$Rounds = 1,
        [double]$MaxAllocBytesPerFrame = -1, [switch]$GpuProfile)
    # A flag the game does not read gives identical runs that look like a result (#482): only a =sweep expectation tells.
    $checkedBy = @($Expect | Where-Object { $_.Count -eq 'sweep' } | ForEach-Object { $_.Subject })
    $flagCheck = [ordered]@{ checkedBy = $checkedBy; mapping = $(if ($checkedBy.Count) { (Get-FlagNumbers $Sweep.Values).Mapping } else { $null }); warning = $null }
    if ($checkedBy.Count -eq 0) {
        $group = if (@($Sweep.Values | Where-Object { $_ -notmatch '^\d{1,9}$' }).Count -eq 0) { '-Expect <group>=sweep (the nodes drawn) or ' } else { '-Expect ' }
        $flagCheck.warning = "nothing shows that the game read --$($Sweep.Name): if it did not, every run was the same and the table compares nothing. " +
            "Add ${group}monitor:<name>=sweep (a Performance monitor the game registers, reading $(Format-FlagNumbers $Sweep.Values))"
        Write-CiLog "WARNING: $($flagCheck.warning)"
    }
    $limitCodes = 'bench-over-budget', 'bench-over-draw-calls', 'bench-over-load-time', 'bench-over-allocations'
    $values = @($Sweep.Values)
    $runs = @{}
    foreach ($value in $values) { $runs[$value] = [System.Collections.Generic.List[object]]::new() }
    for ($round = 1; $round -le $Rounds; $round++) {
        $order = if ($round % 2 -eq 0) { @($values[($values.Count - 1)..0]) } else { $values }
        foreach ($value in $order) {
            $runName = ConvertTo-SafeName "$($Sweep.Name)-$value$(if ($Rounds -gt 1) { "-r$round" })"
            $runLabel = (@($Label, "$($Sweep.Name)=$value", $(if ($Rounds -gt 1) { "round $round" })) | Where-Object { $_ }) -join ' '
            $run = [ordered]@{ round = $round; ok = $true; withinLimits = $true; code = $null; message = $null
                p50Ms = $null; p99Ms = $null; maxMs = $null; fpsAvg = $null; low1 = $null; drawCallsAvg = $null; loadMs = $null; allocMaxBytes = $null; allocMainMaxBytes = $null
                result = (Join-Path $ResultsDir "bench.$runName.json") }
            Write-CiLog "Sweep $($Sweep.Name)=${value}$(if ($Rounds -gt 1) { ", round $round of $Rounds" })"
            # An earlier sweep in this folder left a file of this name: a run that fails must not report its numbers.
            Remove-Item -LiteralPath $run.result -Force -ErrorAction SilentlyContinue
            $script:CatchStops = $true
            try {
                Invoke-Bench -Info $Info -Scene $Scene -Seconds $Seconds -Warmup $Warmup -Resolution $Resolution -Uncapped:$Uncapped -MaxFps $MaxFps `
                    -Headless:$Headless -BudgetMs $BudgetMs -Label $runLabel -GameArgs (@($GameArgs) + @("--$($Sweep.Name)=$value")) -HotspotCell $HotspotCell `
                    -ResultsDir $ResultsDir -MaxDrawCalls $MaxDrawCalls -MaxLoadMs $MaxLoadMs -GpuValidation:$GpuValidation -GpuProfile:$GpuProfile -RunName $runName `
                    -Expect @(Resolve-BenchExpect $Expect $value $values) -MaxAllocBytesPerFrame $MaxAllocBytesPerFrame
            } catch {
                $run.code = if ($_.Exception.Data.Contains('HyperdotCode')) { $_.Exception.Data['HyperdotCode'] } else { 'unexpected-error' }
                $run.message = $_.Exception.Message
                if ($run.code -in $limitCodes) { $run.withinLimits = $false } else { $run.ok = $false }
            } finally { $script:CatchStops = $false }
            if ($run.ok -and (Test-Path -LiteralPath $run.result)) {
                $r = Get-Content -LiteralPath $run.result -Raw | ConvertFrom-Json
                $run.p50Ms = $r.frameMs.p50; $run.p99Ms = $r.frameMs.p99; $run.maxMs = $r.frameMs.max; $run.fpsAvg = $r.fps.avg
                $run.low1 = $r.fps.low1; $run.drawCallsAvg = $r.drawCalls.avg; $run.loadMs = $r.loadMs
                $run.allocMaxBytes = if ($r.allocations) { $r.allocations.bytesPerFrame.max } else { $null }
                $run.allocMainMaxBytes = if ($r.allocations -and $null -ne $r.allocations.mainBytesPerFrame) { $r.allocations.mainBytesPerFrame.max } else { $null }
            } else { $run.result = $null }
            # An over-limit run that then also printed engine errors is a failed run.
            if (-not $run.ok) { $run.withinLimits = $false }
            $runs[$value].Add($run)
        }
    }

    $rows = [System.Collections.Generic.List[object]]::new()
    foreach ($value in $values) {
        $done = @($runs[$value].ToArray())
        $measured = @($done | Where-Object { $_.ok -and $null -ne $_.p99Ms })
        $failedRun = @($done | Where-Object { -not $_.ok }) | Select-Object -First 1
        $overRun = @($done | Where-Object { -not $_.withinLimits }) | Select-Object -First 1
        $first = if ($failedRun) { $failedRun } else { $overRun }
        $row = [ordered]@{ value = $value; label = (@($Label, "$($Sweep.Name)=$value") | Where-Object { $_ }) -join ' '
            ok = @($done | Where-Object { -not $_.ok }).Count -eq 0; withinLimits = @($done | Where-Object { -not $_.withinLimits }).Count -eq 0
            code = $(if ($first) { $first.code } else { $null }); message = $(if ($first) { $first.message } else { $null }) }
        foreach ($key in 'p50Ms', 'p99Ms', 'maxMs', 'fpsAvg', 'low1', 'drawCallsAvg', 'loadMs', 'allocMaxBytes', 'allocMainMaxBytes') {
            $numbers = @($measured | ForEach-Object { $_[$key] } | Where-Object { $null -ne $_ })
            $row[$key] = if ($numbers.Count -gt 0) { [math]::Round((Get-Median $numbers), 3) } else { $null }
        }
        $p99s = @($measured | ForEach-Object { [double]$_.p99Ms })
        $row['p99Range'] = if ($p99s.Count -gt 0) { [ordered]@{ min = ($p99s | Measure-Object -Minimum).Minimum; max = ($p99s | Measure-Object -Maximum).Maximum } } else { $null }
        $row['vsFirst'] = $null
        $row['rounds'] = $done
        $row['result'] = @($done | Where-Object { $_.result } | ForEach-Object { $_.result }) | Select-Object -First 1
        $rows.Add($row)
    }
    # How far each value is from the first one, and whether the rounds tell them apart: every round of one slower than
    # every round of the other, which two values with no real difference do by chance in 2 of the C(n+m, n) ways their
    # n and m rounds can be ordered (33% with 2 rounds each, 10% with 3, 2.9% with 4, 0.8% with 5). Called a difference
    # only when that chance is at most 5%; with fewer rounds a separation is "too few rounds to tell" (null).
    $base = $rows[0]
    foreach ($row in @($rows | Select-Object -Skip 1)) {
        if ($null -eq $row.p99Ms -or $null -eq $base.p99Ms) { continue }
        $delta = [math]::Round($row.p99Ms - $base.p99Ms, 2)
        $n = @($row.rounds | Where-Object { $null -ne $_.p99Ms }).Count
        $k = @($base.rounds | Where-Object { $null -ne $_.p99Ms }).Count
        $chance = $null; $noise = $null
        if ($n -gt 1 -and $k -gt 1) {
            $ways = 1.0
            for ($i = 1; $i -le $k; $i++) { $ways = $ways * ($n + $i) / $i }
            $chance = [math]::Round([math]::Min(100.0, 200.0 / $ways), 1)
            $overlap = $row.p99Range.min -le $base.p99Range.max -and $base.p99Range.min -le $row.p99Range.max
            $noise = if ($overlap) { $true } elseif ($chance -le 5) { $false } else { $null }
        }
        $row.vsFirst = [ordered]@{ deltaMs = $delta; deltaPercent = $(if ($base.p99Ms -gt 0) { [math]::Round(100 * $delta / $base.p99Ms, 1) } else { $null })
            withinNoise = $noise; chancePercent = $chance }
    }
    # The sweep's own table replaces the last run's bench object.
    if ($script:JsonMode -and $script:JsonDoc.Contains('bench')) { $script:JsonDoc.Remove('bench') }
    $within = @($rows | Where-Object { $_.ok -and $_.withinLimits } | ForEach-Object value)
    $lastWithin = $null
    foreach ($row in $rows) { if ($row.ok -and $row.withinLimits) { $lastWithin = $row.value } else { break } }
    Set-JsonField sweep ([ordered]@{ name = $Sweep.Name; values = $values; rounds = $Rounds; budgetMs = $BudgetMs; maxDrawCalls = $MaxDrawCalls; maxLoadMs = $MaxLoadMs
        maxAllocBytesPerFrame = $MaxAllocBytesPerFrame; flagCheck = $flagCheck; rows = $rows.ToArray(); withinLimits = $within; lastWithinLimits = $lastWithin })
    $width = [math]::Max(5, (@($values | ForEach-Object Length) | Measure-Object -Maximum).Maximum)
    $noiseHeader = if ($Rounds -gt 1) { '  {0,-13}  {1}' -f 'p99 range', 'vs first' } else { '' }
    Write-CiLog ("{0}  {1,8}  {2,8}  {3,8}  {4,10}  {5}{6}" -f $Sweep.Name.PadRight($width), 'p99 ms', 'p50 ms', 'avg fps', 'draw calls', 'result', $noiseHeader)
    foreach ($row in $rows) {
        $verdict = if (-not $row.ok) { "FAILED ($($row.code))" } elseif (-not $row.withinLimits) { "over ($($row.code))" } else { 'ok' }
        $noise = ''
        if ($Rounds -gt 1) {
            $range = if ($row.p99Range) { "$($row.p99Range.min)-$($row.p99Range.max)" } else { '' }
            $versus = if ($null -eq $row.vsFirst) { '' } else {
                '{0:+0.##;-0.##;0} ms {1}' -f $row.vsFirst.deltaMs, $(if ($null -ne $row.vsFirst.withinNoise) { if ($row.vsFirst.withinNoise) { '(within noise)' } else { "(beyond noise, $($row.vsFirst.chancePercent)% by chance)" } }
                    elseif ($null -ne $row.vsFirst.chancePercent) { '(too few rounds to tell; -Rounds 5)' } else { '' })
            }
            $noise = '  {0,-13}  {1}' -f $range, $versus
        }
        Write-CiLog ("{0}  {1,8}  {2,8}  {3,8}  {4,10}  {5}{6}" -f "$($row.value)".PadRight($width), $row.p99Ms, $row.p50Ms, $row.fpsAvg, $row.drawCallsAvg, $(if ($Rounds -gt 1) { $verdict.PadRight(6) } else { $verdict }), $noise)
    }
    $failed = @(foreach ($row in $rows) { foreach ($run in $row.rounds) { if (-not $run.ok) {
                    "$($Sweep.Name)=$($row.value)$(if ($Rounds -gt 1) { " round $($run.round)" }) failed ($($run.code)): $($run.message)" } } })
    # What =sweep asked of a monitor for words is not in the values themselves: say it.
    $asked = if ($flagCheck.mapping -eq 'index' -and @($rows | Where-Object { $_.code -eq 'bench-subject-missing' }).Count) { "; =sweep expects $(Format-FlagNumbers $values)" } else { '' }
    if ($failed.Count -gt 0) { Stop-GodotCi "bench -Sweep: $($failed -join '; ')$asked (see sweep.rows)" 'bench-sweep-failed' }
    $limits = if ($BudgetMs -gt 0 -or $MaxDrawCalls -gt 0 -or $MaxLoadMs -gt 0 -or $MaxAllocBytesPerFrame -ge 0) { "; within the limits up to $($Sweep.Name)=$(if ($null -ne $lastWithin) { $lastWithin } else { 'none' })" } else { '' }
    $roundsText = if ($Rounds -gt 1) { " in $Rounds rounds, every other one in reverse order" } else { '' }
    Write-CiLog "Swept $($Sweep.Name) over $($rows.Count) value(s)$roundsText$limits"
    # Again under the table, where it is read.
    if ($flagCheck.warning) { Write-CiLog "WARNING: $($flagCheck.warning)" }
}

# --gpu-validation turns on the graphics API's validation layers (Vulkan's Khronos layer, D3D12's debug layer), which check
# every call the renderer makes and report misuse: what a driver forgives on one GPU and crashes on another.
# --accurate-breadcrumbs places a barrier between the markers Godot leaves in the command stream, so a GPU reset (device
# lost) names the command that caused it. --gpu-abort is not passed: it crashes at the first error, so a run would report
# one error as a crash instead of listing them all, and release templates ignore it.
# --gpu-profile prints, about once a second, "GPU PROFILE (total <t>ms):" and one "-<pass>: <t>ms" line per render pass
# (every renderer; Mobile draws opaque, transparent and tonemap as one pass, and the end of each viewport is "vp_end_<id>",
# reported as vp_end). The profiles bench.gd printed between its measuring markers, as one entry per pass: pass, avgMs
# (over the profiles; a pass missing from one counts 0 there), maxMs (the highest of those profiles, each Godot's average
# over about a second, not one frame's) and percent of the average total, slowest first. Each profile averages the second
# before it, so the first after the marker, mostly warm-up, is dropped; the part second after the last is not printed.
function Get-BenchGpuPasses([string[]]$Lines) {
    $inside = $false
    $profiles = [System.Collections.Generic.List[hashtable]]::new()
    $current = $null
    foreach ($line in $Lines) {
        if ($line -match '^@@bench-measuring') { $inside = $true; continue }
        if ($line -match '^@@bench-measured') { break }
        if (-not $inside) { continue }
        if ($line -match '^GPU PROFILE \(total [\d.]+ms\)') { $current = @{}; $profiles.Add($current); continue }
        if ($null -ne $current -and $line -match '^\s+-(?<pass>[^:]+):\s*(?<ms>[\d.]+)ms\s*$') {
            $pass = $Matches.pass -replace '^vp_end_\d+$', 'vp_end'
            $current[$pass] = $(if ($current.ContainsKey($pass)) { $current[$pass] } else { 0.0 }) + [double]::Parse($Matches.ms, [cultureinfo]::InvariantCulture)
        }
    }
    if ($profiles.Count -gt 0) { $profiles.RemoveAt(0) }
    if ($profiles.Count -eq 0) { return @() }
    $names = @($profiles | ForEach-Object { $_.Keys } | Sort-Object -Unique)
    $total = 0.0
    $rows = foreach ($name in $names) {
        $values = @(foreach ($p in $profiles) { if ($p.ContainsKey($name)) { $p[$name] } else { 0.0 } })
        $avg = ($values | Measure-Object -Average).Average
        $total += $avg
        [ordered]@{ pass = $name; avgMs = [math]::Round($avg, 3); maxMs = [math]::Round(($values | Measure-Object -Maximum).Maximum, 3); percent = 0.0; profiles = $profiles.Count }
    }
    $sorted = @($rows | Sort-Object { $_.avgMs } -Descending)
    foreach ($row in $sorted) { $row.percent = if ($total -gt 0) { [math]::Round(100 * $row.avgMs / $total, 1) } else { 0.0 } }
    return $sorted
}

function Get-GpuValidationArgs([switch]$On) {
    if ($On) { return @('--gpu-validation', '--accurate-breadcrumbs') }
    return @()
}

# What a run with --gpu-validation printed: the rendering driver (vulkan, opengl3, d3d12, metal; null when nothing was
# drawn, as headless), whether the validation layer loaded (Vulkan: the loader names VK_LAYER_KHRONOS_validation, or the
# layer says it is active; null where the log cannot tell), and the validation errors and warnings. Godot prints Vulkan's
# messages two ways, by the extension the driver offers:
#   ERROR: Vulkan Debug Report: object - 1895558046287548          (VK_EXT_debug_report; the message on the next line)
#   Validation Error: [ VUID-vkCmdDispatch-format-07753 ] Object 0: ... | MessageID = 0x6714bd0c | vkCmdDispatch(): ...
#   ERROR: VALIDATION - Message Id Number: 1729395980 | Message Id Name: VUID-vkCmdDispatch-format-07753   (VK_EXT_debug_utils)
#   	vkCmdDispatch(): the descriptor ...
# D3D12 uses the second form without a name. Messages matching HYPERDOT_IGNORE_ERRORS are left out. Report is the JSON's
# gpuValidation; Lines are the ERROR lines it accounts for, so the engine error check does not count them a second time.
function Get-GpuValidation([string[]]$Lines) {
    $ignore = Get-IgnoredErrorsRegex
    $driver = $null; $layerSeen = $false
    $errors = [System.Collections.Generic.List[object]]::new()
    $handled = [System.Collections.Generic.List[string]]::new()
    $warnings = 0
    $clean = @($Lines | ForEach-Object { $_ -replace "`e\[[0-9;]*m", '' })
    for ($i = 0; $i -lt $clean.Count; $i++) {
        $line = $clean[$i]
        if ($null -eq $driver) {
            if ($line -match '^Vulkan \d') { $driver = 'vulkan' }
            elseif ($line -match '^OpenGL API ') { $driver = 'opengl3' }
            elseif ($line -match '^D3D12 ') { $driver = 'd3d12' }
            elseif ($line -match '^Metal ') { $driver = 'metal' }
        }
        # The loader's messages come before the renderer's line.
        if ($line -match 'VK_LAYER_KHRONOS_validation|Khronos Validation Layer Active') { $layerSeen = $true }
        $header = $null; $id = $null; $message = $null
        if ($line -cmatch '^\s*ERROR: Vulkan Debug Report: object - ') {
            $header = $line.Trim()
            $message = if ($i + 1 -lt $clean.Count) { $clean[$i + 1].Trim() } else { '' }
            $i++
        } elseif ($line -cmatch '^\s*ERROR: (?:[A-Z_]+(?: \| )?)+ - Message Id Number: (?<num>-?\d+)(?: \| Message Id Name: (?<name>.*))?$') {
            $header = $line.Trim()
            $id = if ($Matches.ContainsKey('name') -and $Matches['name'].Trim()) { $Matches['name'].Trim() } else { $Matches['num'] }
            $message = if ($i + 1 -lt $clean.Count -and $clean[$i + 1] -match '^\s') { $clean[$i + 1].Trim() } else { '' }
            $i++
        } elseif ($line -cmatch '^Validation Error: \[') {
            # The layer printing on its own, with no callback of Godot's in between.
            $message = $line.Trim()
        } elseif ($line -cmatch '^\s*WARNING: (Vulkan Debug Report|(?:[A-Z_]+(?: \| )?)+ - Message Id Number:)|^Validation Warning: \[') {
            # A Godot WARNING line carries its message on the next line: one warning, not two.
            $warnings++
            if ($line -cmatch '^\s*WARNING:') { $i++ }
            continue
        } else { continue }
        if (-not $id -and $message -match '^Validation Error: \[ (?<vuid>[^\]]+?) \]') { $id = $Matches.vuid }
        if ($header) { $handled.Add($header) }
        if ("$header $message" -match $ignore) { Write-CiLog "Ignored GPU validation message: $message"; continue }
        $errors.Add([ordered]@{ id = $id; message = $(if ($message.Length -gt 600) { $message.Substring(0, 600) } else { $message }) })
    }
    return [pscustomobject]@{
        Report = [ordered]@{ driver = $driver; layerLoaded = $(if ($driver -eq 'vulkan') { $layerSeen } else { $null }); errorCount = $errors.Count; warningCount = $warnings; errors = @($errors | Select-Object -First 20) }
        Lines = @($handled)
    }
}

# Fails a run whose validation found errors, or that was not validated at all: the Compatibility renderer (OpenGL) and
# headless runs have no validation layers, and on Vulkan the layer must be installed (Linux: vulkan-validationlayers;
# Windows and macOS: the Vulkan SDK). D3D12 and Metal are taken on trust: their logs do not say whether the layer loaded.
function Assert-GpuValidation($Report, [string]$What) {
    if ($Report.errorCount -gt 0) {
        $ids = @($Report.errors | ForEach-Object { if ($_.id) { $_.id } else { $_.message } } | Select-Object -Unique -First 5)
        Write-Console '[hyperdot] GPU validation errors:' -ForegroundColor Red
        foreach ($e in $Report.errors | Select-Object -First 10) { Write-Console "  $(if ($e.id) { "[$($e.id)] " })$($e.message)" }
        Stop-GodotCi "$What made $($Report.errorCount) GPU validation error(s): $($ids -join '; ') (see gpuValidation.errors)" 'gpu-validation-errors'
    }
    $why = if ($null -eq $Report.driver) { 'nothing was drawn (a headless run, or Godot printed no renderer line)' }
        elseif ($Report.driver -eq 'opengl3') { 'the project renders with OpenGL (the Compatibility renderer), which has no validation layers; Forward+ and Mobile use Vulkan' }
        elseif ($Report.layerLoaded -eq $false) { "Vulkan's validation layer is not installed (Linux: the vulkan-validationlayers package; Windows and macOS: the Vulkan SDK)" }
        else { $null }
    if ($why) { Stop-GodotCi "-GpuValidation: nothing was validated, because $why" 'no-gpu-validation' }
    Write-CiLog "GPU validation ($($Report.driver)): no errors, $($Report.warningCount) warning(s)"
}

# One row per run, so runs can be compared over time (label each one: -Label "vsync-on 1080p").
function Add-BenchCsvRow([string]$Path, $Result) {
    $monitors = ($Result.customMonitors.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value.delta)" }) -join ';'
    $row = [ordered]@{
        time = (Get-Date).ToString('s'); label = $Result.label; scene = $Result.scene; resolution = $Result.resolution
        renderer = $Result.renderer; vsync = $Result.vsync; maxFps = $Result.maxFps; display = $Result.display
        frames = $Result.frames; fpsAvg = $Result.fps.avg; low1 = $Result.fps.low1; low01 = $Result.fps.low01
        p50Ms = $Result.frameMs.p50; p99Ms = $Result.frameMs.p99; maxMs = $Result.frameMs.max
        over20ms = $Result.over20ms; over33ms = $Result.over33ms; hitches = $Result.hitchCount
        drawCallsAvg = $Result.drawCalls.avg; customMonitorDeltas = $monitors
    }
    $allocations = $Result['allocations']
    $row['allocMaxBytes'] = if ($allocations) { $allocations.bytesPerFrame.max } else { $null }
    $row['allocFrames'] = if ($allocations) { $allocations.framesAllocating } else { $null }
    $row['allocMainMaxBytes'] = if ($allocations -and $null -ne $allocations.mainBytesPerFrame) { $allocations.mainBytesPerFrame.max } else { $null }
    $exists = Test-Path -LiteralPath $Path
    if ($exists) {
        # Export-Csv -Append drops the columns an older file's header lacks without a word: write the file again with
        # every column first, the old rows empty in the new ones.
        # The header from the first line, so a file whose rows were cleared is upgraded too.
        $first = @(Get-Content -LiteralPath $Path -TotalCount 1)
        $header = if ($first.Count -gt 0 -and $first[0]) { @((@($first[0], $first[0]) | ConvertFrom-Csv)[0].PSObject.Properties.Name) } else { @() }
        $missing = @($row.Keys | Where-Object { $_ -notin $header })
        if ($header.Count -gt 0 -and $missing.Count -gt 0) {
            $old = @(Import-Csv -LiteralPath $Path)
            $columns = @($header) + $missing
            if ($old.Count -gt 0) {
                Export-InvariantCsv @(foreach ($line in $old) { $line | Select-Object -Property $columns }) $Path
            } else {
                Set-Content -LiteralPath $Path -Value (($columns | ForEach-Object { '"' + ($_ -replace '"', '""') + '"' }) -join ',') -Encoding utf8
            }
        }
    }
    Export-InvariantCsv @([pscustomobject]$row) $Path -Append:$exists
}

# The baseline picture a new one was compared with: the same file name, or, for a name that carries the size (main.1920x1080.png, shot -NameBySize),
# the older name without it when that is the picture that was found.
# shot -Options (#459): the subject masks of the run's pictures, by picture, for comparing the options.
$script:ShotSubjectMasks = @{}
$script:ShotRunShots = @()
$script:OptionsSubjectGroup = 'hyperdot_subject'
# How far apart two options' subjects must be in a channel for a pixel to count as changed (shot.gd's 0.1 of 255).
$script:OptionsChangeThreshold = 25

function Get-ShotBaselineFile([string]$BaselineDir, [string]$File) {
    $same = Join-Path $BaselineDir (Split-Path $File -Leaf)
    if (Test-Path -LiteralPath $same) { return $same }
    $plain = Join-Path $BaselineDir ((Split-Path $File -Leaf) -replace '\.\d+x\d+\.png$', '.png')
    if (Test-Path -LiteralPath $plain) { return $plain }
    return $same
}

# A foreground whose median lightness is closer than this to its surround's stands out by hue alone (#333).
$script:MinForegroundLightness = 10
# A silhouette smaller than this share of the picture is too small to read as a shape (#418): 0.03% is a 25x25 px patch
# at 1920x1080.
$script:MinSilhouettePercent = 0.03

# A path with every link in it resolved, folder by folder (ResolveLinkTarget looks at the last part only).
function Get-RealPath([string]$Path) {
    $full = [System.IO.Path]::GetFullPath($Path)
    $real = [System.IO.Path]::GetPathRoot($full)
    foreach ($part in @($full.Substring($real.Length) -split '[\\/]' | Where-Object { $_ })) {
        $real = Join-Path $real $part
        $item = if (Test-Path -LiteralPath $real -PathType Container) { [System.IO.DirectoryInfo]::new($real) } else { [System.IO.FileInfo]::new($real) }
        $target = if ($item.Exists) { $item.ResolveLinkTarget($true) } else { $null }
        if ($target) { $real = [System.IO.Path]::TrimEndingDirectorySeparator($target.FullName) }
    }
    return $real
}

# shot -Flow (#464): the flows to play, checked before setup and build: each a *.flow.json of the project (res://, or a path from here
# or from the project) with at least one "shot" step, no picture name used twice (the second would replace the first). Returns
# for each its res:// path and picture names. Stops with invalid-arguments.
function Resolve-ShotFlows($Info, [string[]]$Flow, [switch]$ForceResolution, [switch]$RequireResolution) {
    $project = [System.IO.Path]::TrimEndingDirectorySeparator([System.IO.Path]::GetFullPath($Info.ProjectDir))
    $compare = if ($IsWindows -or $IsMacOS) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
    $realProject = Get-RealPath $project
    $names = @{}   # case-insensitive, as file names are on Windows and macOS
    $paths = @(foreach ($given in @($Flow | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
        $tries = @(if ($given.StartsWith('res://')) { Join-Path $project $given.Substring(6) }
            elseif ([System.IO.Path]::IsPathRooted($given)) { $given }
            else { (Join-Path (Get-Location -PSProvider FileSystem).ProviderPath $given), (Join-Path $project $given) })
        $files = @($tries | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | ForEach-Object { [System.IO.Path]::GetFullPath($_) })
        if (-not $files.Count) { Stop-GodotCi "-Flow ${given}: no such file (a *.flow.json of the project, such as res://test/flows/options.flow.json)" 'invalid-arguments' }
        # Inside the project, by the path given or with links resolved (a linked project folder, macOS's /tmp).
        $inside = @(foreach ($file in $files) {
            foreach ($pair in @($file, $project), @((Get-RealPath $file), $realProject)) {
                if ($pair[0].StartsWith($pair[1] + [System.IO.Path]::DirectorySeparatorChar, $compare)) { $pair[0].Substring($pair[1].Length + 1); break }
            }
        })
        if (-not $inside.Count) { Stop-GodotCi "-Flow ${given} is not in the project $project" 'invalid-arguments' }
        $file = Join-Path $project $inside[0]
        if (-not $file.EndsWith('.flow.json')) { Stop-GodotCi "-Flow ${given} is not a *.flow.json file" 'invalid-arguments' }
        $res = 'res://' + ($inside[0] -replace '\\', '/')
        if ($res -match '[=|]') { Stop-GodotCi "-Flow ${given}: a path with '=' or '|' cannot be passed to Godot; rename it" 'invalid-arguments' }
        try { $flowData = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json -AsHashtable -Depth 32 } catch { Stop-GodotCi "-Flow ${given} is not valid JSON: $($_.Exception.Message)" 'invalid-arguments' }
        $steps = @(if ($flowData -is [System.Collections.IDictionary] -and $flowData.Contains('steps')) { $flowData['steps'] }) | Where-Object { $_ -is [System.Collections.IDictionary] }
        $shotSteps = @($steps | Where-Object { $_.Contains('shot') })
        if (-not $shotSteps.Count) { Stop-GodotCi "-Flow ${given} has no shot step: add { ""shot"": ""<name>"" } where the picture is wanted" 'invalid-arguments' }
        foreach ($step in $shotSteps) {
            $name = $step['shot']
            if ($name -isnot [string] -or $name -notmatch '^[A-Za-z0-9_-]+$') { Stop-GodotCi "-Flow ${given}: a shot step needs a name for its picture (letters, digits, _ and -), not '$name'" 'invalid-arguments' }
            if ($step.Count -gt 1) { Stop-GodotCi "-Flow ${given}: the shot step '$name' has something else in it ($(@($step.Keys | Where-Object { $_ -ne 'shot' }) -join ', ')); give that a step of its own" 'invalid-arguments' }
            if ($names.ContainsKey($name)) { Stop-GodotCi "-Flow ${given}: the picture name '$name' is used twice (first in $($names[$name])); the second would replace the first" 'invalid-arguments' }
            $names[$name] = $res
        }
        if (($ForceResolution -or $RequireResolution) -and @($steps | Where-Object { $_.Contains('resize') }).Count) {
            $flag, $why = if ($ForceResolution) { '-ForceResolution', 'would undo before each picture' } else { '-RequireResolution', 'would fail for' }
            Stop-GodotCi "-Flow ${given} has a resize step, which $flag $why`: use one of the two" 'invalid-arguments'
        }
        [pscustomobject]@{ Path = $res; Names = @($shotSteps | ForEach-Object { $_['shot'] }) }
    })
    if (-not $paths.Count) { Stop-GodotCi '-Flow needs a flow file, such as res://test/flows/options.flow.json' 'invalid-arguments' }
    return $paths
}

function Invoke-Shot {
    param($Info, [string[]]$Scene, [int]$Frames, [string]$Resolution, [string]$OutputDir, [string[]]$GameArgs, [string]$Baseline, [string[]]$Locale, [switch]$Pseudo,
        [string[]]$ColorVision, [double]$MaxChangedPercent = -1, [double]$MaxOffPalettePercent = -1, [double]$PaletteTolerance = -1, [switch]$GpuValidation, [switch]$RequireResolution, [switch]$NameBySize, [string]$Palette,
        [string]$Subject, [string[]]$HideGroup = @(), [double]$Wait = 0, [switch]$ForceResolution, [switch]$RequireWindow, [object[]]$Flow = @(), [object[]]$Expect = @())
    # What this run saw, for shot -Options (Invoke-ShotOptions): its shots, also when a check below stops it.
    $script:ShotRunShots = @()
    if ($RequireResolution -and -not $Resolution) { Stop-GodotCi '-RequireResolution checks the pictures against -Resolution: give the size, e.g. -Resolution 2560x1080' 'invalid-arguments' }
    if ($MaxChangedPercent -ge 0 -and -not $Baseline) { Stop-GodotCi '-MaxChangedPercent compares with -Baseline: give the folder of the earlier screenshots' 'invalid-arguments' }
    if ($MaxChangedPercent -gt 100) { Stop-GodotCi "-MaxChangedPercent is a percentage of pixels (0 to 100), not $MaxChangedPercent" 'invalid-arguments' }
    if ($MaxOffPalettePercent -gt 100) { Stop-GodotCi "-MaxOffPalettePercent is a percentage of pixels (0 to 100), not $MaxOffPalettePercent" 'invalid-arguments' }
    # art.json is read first: a wrong one stops here, as it stops the art runner, and its "tolerance" is the project's
    # palette tolerance unless -PaletteTolerance (anything but -1) is given for this run.
    $art = Read-ArtConfig $Info.ProjectDir
    if ($art.Problems.Count) { Stop-GodotCi "$($art.Problems -join '; ') (docs/art-checks.md section 3)" 'invalid-arguments' }
    if ($PaletteTolerance -eq -1) { $PaletteTolerance = $art.Config.tolerance }
    if ($PaletteTolerance -lt 0.5 -or $PaletteTolerance -gt 50) { Stop-GodotCi "-PaletteTolerance is a CIEDE2000 distance from 0.5 to 50, not $PaletteTolerance" 'invalid-arguments' }
    # The palette is read before Godot starts, so a gate without a palette stops at once.
    $style = Read-StylePalette (Get-StyleGuidePath $Info)
    if ($MaxOffPalettePercent -ge 0 -and $style.problem) {
        Stop-GodotCi "-MaxOffPalettePercent checks the screenshots against the palette in docs/STYLE.md, but $($style.problem)" 'no-palette'
    }
    # Palette groups (docs/art-checks.md): each picture is checked against UI and its own group, from -Palette or art.json.
    $styleRows = Read-StylePaletteRows (Get-StyleGuidePath $Info)
    if ($Palette) {
        if ($style.problem) { Stop-GodotCi "-Palette $Palette names a group of the palette in docs/STYLE.md, but $($style.problem)" 'no-palette' }
        if ($Palette -cnotin @($styleRows.groups)) {
            Stop-GodotCi "-Palette $Palette is not a group of the Palette table in docs/STYLE.md (groups: $(@($styleRows.groups) -join ', '))" 'invalid-arguments'
        }
    }
    $kinds = @($ColorVision | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim().ToLowerInvariant() } | Where-Object { $_ } | Select-Object -Unique)
    foreach ($kind in $kinds) {
        if ($kind -notin 'protan', 'deutan', 'tritan', 'achroma') { Stop-GodotCi "-ColorVision takes protan, deutan, tritan and achroma, not '$kind'" 'invalid-arguments' }
    }
    # The groups hidden before each picture (#465): "none" keeps everything.
    $hide = @($HideGroup | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ } | Select-Object -Unique)
    if ($hide -contains 'none') {
        if ($hide.Count -gt 1) { Stop-GodotCi "-HideGroup none keeps every group; it cannot be given with others ($($hide -join ', '))" 'invalid-arguments' }
        $hide = @()
    }
    foreach ($group in $hide) {
        if ($group -match '[=|\s]') { Stop-GodotCi "-HideGroup takes group names, without '=', '|' or spaces: '$group'" 'invalid-arguments' }
        if ($group -ceq $art.Config.foreground -or ($Subject -and $group -ceq $Subject)) {
            Stop-GodotCi "-HideGroup $group is the group shot measures (foreground or subject): hiding it would leave nothing to measure" 'invalid-arguments'
        }
    }
    if ($ForceResolution -and -not $Resolution) { Stop-GodotCi '-ForceResolution puts the size asked for back before each picture: give it, e.g. -Resolution 1920x1080' 'invalid-arguments' }
    if ([double]::IsNaN($Wait) -or $Wait -lt 0 -or $Wait -gt 600) { Stop-GodotCi "-Wait is seconds of real time after the frames, 0 to 600, not $Wait" 'invalid-arguments' }
    Assert-Display 'shot'
    $tool = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../tools/shot.gd')).Path -replace '\\', '/'
    $dir = [System.IO.Path]::GetFullPath($OutputDir)
    $baselineDir = $null
    if ($Baseline) {
        $baselineDir = [System.IO.Path]::GetFullPath($Baseline)
        if (-not (Test-Path -LiteralPath $baselineDir)) { Stop-GodotCi "-Baseline $Baseline does not exist; take the 'before' screenshots there first" 'invalid-arguments' }
        if ($baselineDir.TrimEnd('\', '/') -eq $dir.TrimEnd('\', '/')) { Stop-GodotCi '-Baseline must differ from -Output, or the new screenshots would replace the ones they are compared with' 'invalid-arguments' }
    }
    # shot-tolerances.json beside the baselines (issue 393): read before Godot starts, so a wrong one stops at once.
    $tolerances = if ($baselineDir) { Read-ShotTolerances $baselineDir } else { [pscustomobject]@{ File = $null; Rules = @(); Problems = @() } }
    if (@($tolerances.Problems).Count) { Stop-GodotCi "$(@($tolerances.Problems) -join '; ') (docs/shot-tolerances.md)" 'invalid-arguments' }
    New-Item -ItemType Directory -Force $dir | Out-Null
    $engine = @('--path', $Info.ProjectDir) + (Get-WindowArgs $Resolution) + @(Get-GpuValidationArgs -On:$GpuValidation)
    $scenes = @($Scene | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $user = @("--shot-frames=$Frames", "--shot-dir=$($dir -replace '\\', '/')") + $(if ($scenes) { "--shot-scenes=$($scenes -join ',')" }) +
        $(if ($baselineDir) { "--shot-baseline=$($baselineDir -replace '\\', '/')" }) + $(if ($NameBySize) { '--shot-name-by-size=1' }) + @(Split-GameArgs $GameArgs)
    $locales = @(@($Locale | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ }) + @(if ($Pseudo) { 'pseudo' }))
    if ($locales) { $user = @("--shot-locales=$($locales -join ',')") + @($user) }
    # shot.gd simulates the three colour-blind views; achroma (greyscale) is made from the saved picture, in the picture pass.
    $godotKinds = @($kinds | Where-Object { $_ -ne 'achroma' })
    if ($godotKinds) { $user = @("--shot-colorvision=$($godotKinds -join ',')") + @($user) }
    # The foreground group (#333): shot.gd takes the frame again without it, and the picture pass measures how far it stands out.
    $user = @("--shot-foreground=$($art.Config.foreground)") + @($user)
    # shot -Options: the subject the options change, taken with and without the same way (#459).
    if ($Subject) { $user = @("--shot-subject=$Subject") + @($user) }
    if ($hide) { $user = @("--shot-hide=$($hide -join ',')") + @($user) }
    # -ForceResolution (#463): a window size or content scale a scene or autoload sets is put back before each picture.
    if ($ForceResolution) { $user = @("--shot-force-size=$Resolution") + @($user) }
    # -Expect (#482): what the game's monitors must read at each picture.
    $user = @(foreach ($e in $Expect) { "--shot-expect=$($e.Value.ToString([cultureinfo]::InvariantCulture)):$($e.Monitor)" }) + @($user)
    if ($RequireWindow) { $user = @("--shot-window=$Resolution") + @($user) }
    # -Flow (#464): the flows are played instead of scenes loaded, with a picture at each of their shot steps.
    if ($Flow) { $user = @("--shot-flow=$(@($Flow.Path) -join ',')") + @($user) }
    if ($Wait -gt 0) { $user = @("--shot-wait=$($Wait.ToString([cultureinfo]::InvariantCulture))") + @($user) }

    $log = Join-Path $dir 'shot.log'
    Start-LogGroup "Screenshots $(if ($Flow) { "from $(@($Flow.Path) -join ', ')" } else { "after $Frames frames" })$(if ($Resolution) { " at $Resolution" })"
    # After "@@shot done" every picture is saved: Godot gets a short grace to exit, then it is stopped and the pictures are kept (#461).
    $shoot = { Invoke-Logged $env:GODOT_BIN (@($engine) + @('-s', $tool, '--') + @($user)) $log -DoneLine '^@@shot done$' }
    $code = if ($Flow) { Invoke-WithFreshUserFolder $shoot } else { & $shoot }
    $run = $script:LastLoggedRun
    Stop-LogGroup
    # Once the done line is out every picture is saved, so how Godot ended after it (stopped after the grace or at the time
    # limit, or a crash on the way out) costs a warning, not the pictures.
    $lastScene = $null
    if ($code -ne 0 -and $run.DoneSeen) {
        $lastScene = @(foreach ($line in Get-Content -LiteralPath $log) { if ($line -match '^@@shot ok (?<scene>[^|]+)\|') { $Matches.scene } }) | Select-Object -Last 1
    }
    $lateExit = Get-LateExit $code "its last picture$(if ($lastScene) { " (after $lastScene)" })" 'the pictures are kept' -CrashToo
    if ($lateExit) { $lateExit = [ordered]@{ afterScene = $lastScene } + $lateExit }
    elseif ($code -ne 0) { Stop-GodotCi "Godot exited with $code while taking screenshots" 'shot-failed' }
    # shot -Options runs this once per option: a later option that exited in time does not hide an earlier one's late exit.
    if ($lateExit -or -not $script:JsonDoc.Contains('lateExit')) { Set-JsonField lateExit $lateExit }
    $flowFailures = @()
    $shots = @(); $problems = @(); $lookFiles = @{}; $backgrounds = @{}; $silhouettes = @{}; $subjectFrames = @{}
    foreach ($line in Get-Content -LiteralPath $log) {
        if ($line -match '^@@shot ok (?<scene>[^|]+)\|(?<file>[^|]+)\|(?<w>\d+)\|(?<h>\d+)\|(?<locale>[^|]*)$') {
            $shots += [ordered]@{ scene = $Matches.scene; file = [System.IO.Path]::GetFullPath($Matches.file); width = [int]$Matches.w; height = [int]$Matches.h
                locale = $Matches.locale ? $Matches.locale : $null; text = @() }
            if ($hide) { $shots[-1]['hidden'] = [ordered]@{} }
        } elseif ($line -match '^@@shot flow (?<flow>[^|]+)\|(?<name>.+)$' -and $shots) {
            # Printed right after its picture: the flow and the shot step that took it.
            $shots[-1]['flow'] = $Matches.flow; $shots[-1]['name'] = $Matches.name
        } elseif ($line -match '^@@shot flow-failed (?<flow>[^|]+)\|(?<why>.+)$') {
            $flowFailures += "$($Matches.flow): $($Matches.why)"
        } elseif ($line -match '^@@shot window (?<wb>\d+x\d+)\|(?<wa>\d+x\d+)\|(?<sb>\d+x\d+)\|(?<sa>\d+x\d+)$' -and $shots) {
            # Printed right after its picture: the window and content scale sizes before the scene and at the picture (#463).
            $shots[-1]['window'] = [ordered]@{ before = $Matches.wb; atPicture = $Matches.wa; contentScaleBefore = $Matches.sb; contentScaleAtPicture = $Matches.sa }
        } elseif ($line -match '^@@shot expect (?<expected>[^|]+)\|(?<read>[^|]+)\|(?<registered>[01])\|(?<met>[01])\|(?<monitor>.+)$' -and $shots) {
            # Printed right after its picture: what each -Expect monitor read as it was taken (#482).
            if (-not $shots[-1].Contains('expect')) { $shots[-1]['expect'] = @() }
            $shots[-1].expect += [ordered]@{ monitor = $Matches.monitor; expected = [double]::Parse($Matches.expected, [cultureinfo]::InvariantCulture)
                read = $(if ($Matches.read -ne '-') { [double]::Parse($Matches.read, [cultureinfo]::InvariantCulture) } else { $null })
                registered = $Matches.registered -eq '1'; ok = $Matches.met -eq '1' }
        } elseif ($line -match '^@@shot hidden (?<group>[^|]+)\|(?<n>\d+)\|(?<again>\d+)$' -and $shots -and $shots[-1].Contains('hidden')) {
            # Printed right after its picture: how many nodes of each -HideGroup group were still hidden when it was drawn, and
            # how many the game showed again first (it sets visible every frame: those are in the picture).
            $shots[-1].hidden[$Matches.group] = [int]$Matches.n
            if ([int]$Matches.again -gt 0) {
                if (-not $shots[-1].Contains('shownAgain')) { $shots[-1]['shownAgain'] = [ordered]@{} }
                $shots[-1].shownAgain[$Matches.group] = [int]$Matches.again
                Write-CiLog "WARN: $(Split-Path $shots[-1].file -Leaf): the game showed $($Matches.again) node(s) of group $($Matches.group) again before the picture (it sets visible every frame), so they are in it; hide them in the game when HYPERDOT_RUN is set, or leave them out of the group"
            }
        } elseif ($line -match '^@@shot text (?<node>[^|]+)\|(?<kind>[^|]+)\|(?<detail>.*)$' -and $shots) {
            # Printed right after the picture it belongs to.
            $shots[-1].text += [ordered]@{ node = $Matches.node; problem = $Matches.kind; detail = $Matches.detail }
        } elseif ($line -match '^@@shot vision (?<scene>[^|]+)\|(?<file>[^|]+)\|(?<kind>\w+)$' -and $shots) {
            # Also printed right after its picture: the same picture as a protanope, deuteranope or tritanope would see it.
            if (-not $shots[-1].Contains('colorVision')) { $shots[-1]['colorVision'] = [ordered]@{} }
            $shots[-1].colorVision[$Matches.kind] = [System.IO.Path]::GetFullPath($Matches.file)
        } elseif ($line -match '^@@shot compare (?<scene>[^|]+)\|(?<file>[^|]+)\|(?<pct>-?[\d.]+)\|(?<size>[01])$') {
            $shot = $shots | Where-Object { $_.scene -eq $Matches.scene } | Select-Object -Last 1
            if ($shot) {
                $found = $Matches.file -ne '-'
                $shot['compare'] = [ordered]@{
                    baseline = $found ? (Get-ShotBaselineFile $baselineDir $shot.file) : $null
                    changedPercent = $found ? [double]::Parse($Matches.pct, [cultureinfo]::InvariantCulture) : $null
                    sizeChanged = $Matches.size -eq '1'
                    image = $found ? [System.IO.Path]::GetFullPath($Matches.file) : $null
                }
            }
        } elseif ($line -match '^@@shot look (?<file>[^|]+)\|(?<look>.+)$') {
            $lookFiles[[System.IO.Path]::GetFullPath($Matches.file)] = [System.IO.Path]::GetFullPath($Matches.look)
        } elseif ($line -match '^@@shot foreground (?<file>[^|]+)\|(?<with>[^|]+)\|(?<bg>[^|]+)\|(?<group>[^|]+)\|(?<n>\d+)$') {
            $backgrounds[[System.IO.Path]::GetFullPath($Matches.file)] = [pscustomobject]@{ With = [System.IO.Path]::GetFullPath($Matches.with); File = [System.IO.Path]::GetFullPath($Matches.bg); Group = $Matches.group; Nodes = [int]$Matches.n }
        } elseif ($line -match '^@@shot silhouette (?<file>[^|]+)\|(?<group>[^|]+)\|(?<names>\[.*\])$') {
            $silhouettes[[System.IO.Path]::GetFullPath($Matches.file)] = [pscustomobject]@{ Group = $Matches.group; Names = @($Matches.names | ConvertFrom-Json) }
        } elseif ($line -match '^@@shot subject (?<file>[^|]+)\|(?<with>[^|]+)\|(?<bg>[^|]+)\|(?<group>[^|]+)\|(?<n>\d+)$') {
            $subjectFrames[[System.IO.Path]::GetFullPath($Matches.file)] = [pscustomobject]@{ With = [System.IO.Path]::GetFullPath($Matches.with); Without = [System.IO.Path]::GetFullPath($Matches.bg); Group = $Matches.group; Nodes = [int]$Matches.n }
        } elseif ($line -match '^@@shot subject-empty (?<file>[^|]+)\|(?<group>.+)$') {
            $subjectFrames[[System.IO.Path]::GetFullPath($Matches.file)] = [pscustomobject]@{ With = $null; Without = $null; Group = $Matches.group; Nodes = 0 }
        } elseif ($line -match '^@@shot foreground-empty (?<file>[^|]+)\|(?<group>.+)$') {
            Write-CiLog "WARN: $(Split-Path $Matches.file -Leaf): the $($Matches.group) group has nodes, but none draws anything visible (hidden, or plain Nodes with nothing drawn under them)"
        } elseif ($line -match '^@@shot error (?<msg>.+)$') {
            $problems += $Matches.msg
        }
    }
    # Said once, so a picture without its HUD is never a surprise: what -HideGroup hid, the most in any one picture.
    if ($hide -and $shots) {
        $said = @(foreach ($group in $hide) {
            $most = @(foreach ($shot in $shots) { if ($shot.hidden.Contains($group)) { $shot.hidden[$group] } }) | Measure-Object -Maximum
            "$group ($(if ($most.Count) { [int]$most.Maximum } else { 0 }) node(s))"
        })
        Write-CiLog "Hidden before each picture (-HideGroup; none keeps them): $($said -join ', ')"
    }
    # Every picture against the palette in docs/STYLE.md, when it has one.
    Set-JsonField palette ([ordered]@{
        source = $style.source; colours = $style.colours; groups = @($styleRows.groups); toleranceDeltaE = $PaletteTolerance; minColourPercent = $script:PaletteMinColourPercent
        maxOffPalettePercent = $(if ($MaxOffPalettePercent -ge 0) { $MaxOffPalettePercent } else { $null }); problem = $style.problem
    })
    if ($style.problem) { Write-CiLog "No palette check: $($style.problem)" }
    # The picture pass (docs/art-checks.md section 4): each picture is decoded once, in C#, for its value, chroma and hue
    # histograms (always), the greyscale view and the palette check, whichever are wanted; neither waits for a palette. One
    # picture is held at a time, and its pixels never reach shots[] or the JSON.
    $wantGrey = $kinds -contains 'achroma'
    # With art.json, each off-palette colour names the scenes and resources that set it (the art runner's colour inventory).
    $inventory = @(if (-not $style.problem -and (Test-Path -LiteralPath (Join-Path $Info.ProjectDir 'art.json'))) { Get-ArtColourInventory (Read-ArtResourceFiles $Info.ProjectDir) })
    $unread = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $histograms = @{}
    Import-PaletteCheck
    foreach ($shot in $shots) {
        $image = $null
        try { $image = [GodotCi.PngImage]::Read($shot.file) }
        catch { $problems += "reading $($shot.file): $($_.Exception.GetBaseException().Message)"; [void]$unread.Add($shot.file); continue }
        # The comparison at full resolution: every pixel by how far it moved (issue 393). compare.changedPercent stays the
        # quarter-size count shot.gd makes for its picture; the bands see a single pixel.
        if ($shot.Contains('compare') -and $shot.compare.image -and -not $shot.compare.sizeChanged) {
            try {
                $histogram = [GodotCi.PictureDiff]::Histogram([GodotCi.PngImage]::Read($shot.compare.baseline), $image)
                $histograms[$shot.file] = $histogram
                $shot.compare['bands'] = Get-ShotBands $histogram
            } catch { $problems += "comparing $($shot.file) with $($shot.compare.baseline): $($_.Exception.GetBaseException().Message)" }
        }
        # Value, chroma and hue (#338): data for the verifier, compared within each palette group below. Not for pictures in
        # other locales: the language does not change them, and they are not compared.
        if (-not $shot.locale) {
            $stats = [GodotCi.PictureValues]::Measure($image)
            $spread = { param($s) [ordered]@{ bins = @($s.Bins); median = $s.Median; p25 = $s.P25; p75 = $s.P75 } }
            $shot['values'] = [ordered]@{ lightness = (& $spread $stats.Lightness); chroma = (& $spread $stats.Chroma); hue = @($stats.Hue); chromaticPercent = $stats.ChromaticPercent }
            # How far the foreground group stands out from the ring around it (#333): lightness first, as in greyscale.
            if ($backgrounds.ContainsKey($shot.file)) {
                $bg = $backgrounds[$shot.file]
                try {
                    # The two frames shot.gd took back to back for this, not the picture above: nothing moved between them.
                    $standout = [GodotCi.Standout]::Measure([GodotCi.PngImage]::Read($bg.With), [GodotCi.PngImage]::Read($bg.File), 8, 0)
                    $measured = $standout.ForegroundPixels -gt 0 -and $standout.SurroundPixels -gt 0
                    $pick = { param($Value) if ($measured) { $Value } else { $null } }
                    $byHue = $measured -and [math]::Abs($standout.LightnessDifference) -lt $script:MinForegroundLightness
                    $shot['foreground'] = [ordered]@{ group = $bg.Group; nodes = $bg.Nodes; standout = $bg.With; background = $bg.File
                        foregroundPixels = $standout.ForegroundPixels; foregroundPercent = $standout.ForegroundPercent
                        surroundPixels = $standout.SurroundPixels; surroundPercent = $standout.SurroundPercent; ring = $standout.Ring
                        lightness = [ordered]@{ foreground = (& $pick $standout.ForegroundLightness); surround = (& $pick $standout.SurroundLightness); difference = (& $pick $standout.LightnessDifference) }
                        chroma = [ordered]@{ foreground = (& $pick $standout.ForegroundChroma); surround = (& $pick $standout.SurroundChroma); difference = (& $pick $standout.ChromaDifference) }
                        deltaE = (& $pick $standout.DeltaE); readsByHueAlone = $byHue }
                    if ($standout.ForegroundPixels -eq 0) { Write-CiLog "WARN: $($shot.scene): the $($bg.Group) group draws nothing on screen (off screen or covered)" }
                    elseif ($standout.SurroundPixels -eq 0) { Write-CiLog "WARN: $($shot.scene): the $($bg.Group) group changes the whole picture when hidden, so there is no surround to compare it with" }
                    elseif ($byHue) {
                        Write-CiLog "WARN: $($shot.scene): the $($bg.Group) group is L* $($standout.ForegroundLightness) on a surround of $($standout.SurroundLightness): under $($script:MinForegroundLightness) apart, it stands out by hue alone and sinks in greyscale (shot -ColorVision achroma shows it)"
                    }
                } catch { $problems += "measuring the $($bg.Group) group of $($shot.file): $($_.Exception.GetBaseException().Message)" }
            }
            # The subject of shot -Options (#459): its share of the picture and its median L*, from the frames with and
            # without it; its mask stays here for comparing the options, never in the JSON.
            if ($Subject) {
                $subjectPair = if ($subjectFrames.ContainsKey($shot.file)) { $subjectFrames[$shot.file] } else { $null }
                $shot['subject'] = [ordered]@{ group = $Subject; nodes = 0; pixels = 0; percent = 0; lightness = $null; image = $null; missing = $true }
                if ($subjectPair -and $subjectPair.With) {
                    try {
                        $measured = [GodotCi.OptionSheet]::Measure([GodotCi.PngImage]::Read($subjectPair.With), [GodotCi.PngImage]::Read($subjectPair.Without), 8)
                        $shot.subject = [ordered]@{ group = $Subject; nodes = $subjectPair.Nodes; pixels = $measured.Pixels; percent = $measured.Percent
                            lightness = $(if ($measured.Pixels -gt 0) { $measured.Lightness } else { $null }); image = $subjectPair.With; missing = ($measured.Pixels -eq 0) }
                        $script:ShotSubjectMasks[$shot.file] = $measured.Mask
                    } catch { $problems += "measuring the $Subject group of $($shot.file): $($_.Exception.GetBaseException().Message)" }
                }
            }
            # The silhouette pass (#418): each member of the foreground group in a flat colour on black, how big it is
            # and which others it touches. shot.gd's frames are deleted once measured; <name>.silhouette.png stays.
            if ($silhouettes.ContainsKey($shot.file)) {
                $sil = $silhouettes[$shot.file]
                $stem = [System.IO.Path]::ChangeExtension($shot.file, '.silhouette')
                $memberFrames = @(for ($i = 0; $i -lt @($sil.Names).Count; $i++) { "$stem-$i.png" })
                try {
                    $without = [GodotCi.PngImage[]]@($memberFrames | ForEach-Object { [GodotCi.PngImage]::Read($_) })
                    $measured = [GodotCi.Silhouettes]::Measure([GodotCi.PngImage]::Read("$stem-base.png"), $without, 8, "$stem.png")
                    $names = @($sil.Names)
                    $members = @(for ($i = 0; $i -lt $names.Count; $i++) {
                        $m = $measured[$i]
                        [ordered]@{ node = $names[$i]; colour = [GodotCi.ColorMath]::Hex([GodotCi.Silhouettes]::Colours[$i % 12]); pixels = $m.Pixels; percent = $m.Percent
                            box = $(if ($m.Pixels) { [ordered]@{ x = $m.X; y = $m.Y; width = $m.Width; height = $m.Height } } else { $null })
                            touching = @($m.Touching | ForEach-Object { $names[$_] }) }
                    })
                    $shot['silhouettes'] = [ordered]@{ group = $sil.Group; image = "$stem.png"; minPercent = $script:MinSilhouettePercent; members = $members }
                    foreach ($member in $members) {
                        if ($member.pixels -eq 0) { Write-CiLog "WARN: $($shot.scene): $($member.node) shows nothing of itself (covered, or off screen)" }
                        elseif ($member.percent -lt $script:MinSilhouettePercent) { Write-CiLog "WARN: $($shot.scene): $($member.node) is $($member.percent)% of the picture, under $($script:MinSilhouettePercent)%: too small to read as a shape" }
                    }
                    foreach ($member in $members) {
                        foreach ($other in @($member.touching | Where-Object { [string]::CompareOrdinal($_, $member.node) -gt 0 })) {
                            Write-CiLog "WARN: $($shot.scene): $($member.node) and $other touch on screen: in silhouette they are one shape"
                        }
                    }
                } catch { $problems += "measuring the silhouettes of $($shot.file): $($_.Exception.GetBaseException().Message)" }
                foreach ($frame in @("$stem-base.png") + $memberFrames) { if (Test-Path -LiteralPath $frame) { Remove-Item -LiteralPath $frame } }
            }
        }
        if ($wantGrey) {
            $grey = [System.IO.Path]::ChangeExtension($shot.file, '.achroma.png')
            try {
                [GodotCi.ColorMath]::Achroma($image).Write($grey)
                if (-not $shot.Contains('colorVision')) { $shot['colorVision'] = [ordered]@{} }
                $shot.colorVision['achroma'] = $grey
            }
            catch { $problems += "writing $grey`: $($_.Exception.GetBaseException().Message)"; [void]$unread.Add($shot.file) }
        }
        if ($style.problem) { continue }
        $group = if ($Palette) { $Palette } else { Get-ArtSceneGroup $Info.ProjectDir $shot.scene }
        if ($group -and $group -cnotin @($styleRows.groups)) { $problems += "art.json maps $($shot.scene) to the palette group '$group', which the Palette table in docs/STYLE.md does not have"; continue }
        if (-not $group -and @($styleRows.groups | Where-Object { $_ -notin 'UI', 'default' }).Count) {
            Write-CiLog "$($shot.scene) is in no palette group (art.json ""groups"", or -Palette): checked against UI and default only"
        }
        $colours = @(Get-StylePaletteColours $styleRows $group)
        try {
            $shot['palette'] = Measure-ShotPalette $shot.file $colours $PaletteTolerance ([System.IO.Path]::ChangeExtension($shot.file, '.palette.png')) $image
            $shot.palette['group'] = $group
            if ($inventory.Count) { foreach ($colour in $shot.palette.colours) { $colour['setIn'] = @(Find-ArtColourSource $inventory $colour.hex $PaletteTolerance) } }
        }
        catch { $problems += "palette check of $($shot.file): $($_.Exception.GetBaseException().Message)" }
    }
    # The value is kept here: Set-JsonField writes nothing without -Json.
    $valueGroups = Compare-ShotValues @($shots | Where-Object { $_.Contains('values') -and -not $_.locale } | ForEach-Object {
            [pscustomobject]@{ scene = $_.scene; file = $_.file; values = $_.values; group = $(if ($Palette) { $Palette } else { Get-ArtSceneGroup $Info.ProjectDir $_.scene }) } })
    Set-JsonField values $valueGroups
    foreach ($g in @($valueGroups.groups | Where-Object { $_.furthest })) {
        $f = $g.furthest
        Write-CiLog "values: of the $($g.screens) screens of $(if ($g.group) { $g.group } else { 'the run' }), $($f.scene) is the furthest from the others (L* median $($f.differences.lightness.screen) against $($f.differences.lightness.group), chroma median $($f.differences.chroma.screen) against $($f.differences.chroma.group))"
    }
    # A picture of another size than asked for: the engine renders at the project's base size when its stretch aspect is
    # keep (or ignore), with bars around it, so a wide or 4:3 window shows the same pixels as 16:9. Say so, never silently.
    if ($Resolution) {
        $wanted = [regex]::Match($Resolution, '^(?<w>\d+)x(?<h>\d+)$')
        foreach ($shot in $shots) {
            $shot['requested'] = $Resolution
            $shot['sizeMatches'] = ($shot.width -eq [int]$wanted.Groups['w'].Value -and $shot.height -eq [int]$wanted.Groups['h'].Value)
        }
    }
    Set-JsonField shots $shots
    $script:ShotRunShots = $shots
    foreach ($shot in $shots) {
        Write-CiLog "Saved $($shot.file) ($($shot.width)x$($shot.height))$(if ($shot.locale) { " in $($shot.locale)" })"
        foreach ($problem in $shot.text) { Write-CiLog "  text $($problem.problem): $($problem.node): $($problem.detail)" }
        if ($shot.Contains('colorVision')) { foreach ($kind in $shot.colorVision.Keys) { Write-CiLog "  as $kind vision -> $($shot.colorVision[$kind])" } }
        if ($shot.Contains('compare')) {
            if ($shot.compare.image) {
                Write-CiLog "  $($shot.compare.changedPercent)% changed$(if ($shot.compare.sizeChanged) { ', size changed' }) -> $($shot.compare.image)"
                if ($shot.compare.Contains('bands') -and $shot.compare.bands.Count) { Write-CiLog "  pixels off by: $(@($shot.compare.bands.GetEnumerator() | ForEach-Object { "$($_.Key): $($_.Value)" }) -join ', ')" }
            }
            else { Write-CiLog '  no baseline picture to compare with' }
        }
        if ($shot.Contains('palette')) {
            $p = $shot.palette
            Write-CiLog "  palette: $($p.onPalettePercent)% on it, $($p.blendPercent)% blends of two of its colours, $($p.offPalettePercent)% off it ($($p.offPaletteColours) colour(s)), $($p.scatteredPercent)% scattered"
            foreach ($colour in $p.colours) {
                Write-CiLog "    $(if ($colour.counted) { 'off palette' } else { 'small' }): $($colour.hex) $($colour.percent)% (nearest $($colour.nearest), dE00 $($colour.deltaE))$(if ($colour.Contains('setIn') -and @($colour.setIn).Count) { "; set in $(@($colour.setIn | Select-Object -First 3) -join ', ')" })"
            }
            # Without -MaxOffPalettePercent this is a warning only.
            if ($p.offPalettePercent -gt 0 -and $MaxOffPalettePercent -lt 0) { Write-CiLog "  WARN: $($p.offPalettePercent)% of the picture is off the palette in docs/STYLE.md -> $($p.image)" }
        }
    }
    $sizeOff = @($shots | Where-Object { $_.Contains('sizeMatches') -and -not $_.sizeMatches })
    $sizeCauses = @(); $sizeAdvice = $null
    if ($sizeOff) {
        $stretch = Get-StretchSetting $Info
        $why = "the project's stretch is mode $($stretch.mode), aspect $($stretch.aspect)$(if ($stretch.baseSize) { ', base size ' + $stretch.baseSize })"
        $sizeCauses = @(Set-ShotSizeCause $shots $Resolution $why)
        $sizeAdvice = Get-ShotSizeAdvice $shots
        Write-CiLog "WARN: $($sizeOff.Count) picture(s) are not $Resolution"
        foreach ($line in $sizeCauses) { Write-CiLog "  $line" }
        Write-CiLog "  To judge the layout at $Resolution, $sizeAdvice"
    }
    # The renderer the pictures were drawn with: Godot falls back to OpenGL 3 on a machine without Vulkan, and those pictures
    # differ from the project's own renderer in colour, lighting and anti-aliasing.
    $rendering = Get-RenderingInfo @(Get-Content -LiteralPath $log)
    Set-JsonField renderer $rendering
    if ($tolerances.File) { Set-ShotTolerances $shots $tolerances $histograms $rendering $baselineDir $MaxChangedPercent }
    # A limit (-MaxChangedPercent or shot-tolerances.json) judges only pictures that have a baseline (issue 533): the others are
    # named here, and when that is all of them the limit has compared nothing and fails below.
    $limited = $baselineDir -and ($tolerances.File -or $MaxChangedPercent -ge 0)
    $unbased = @(if ($limited) { Get-ShotsWithoutBaseline $shots })
    if ($unbased.Count -and $unbased.Count -lt $shots.Count) {
        $message = "No baseline picture for $($unbased -join ', '): not compared; add $(if ($unbased.Count -eq 1) { 'it' } else { 'them' }) to -Baseline once the look is right"
        Set-JsonField warnings @($message)
        Write-CiLog "WARN: $message"
    }
    if ($rendering.fallbackFromVulkan) {
        Write-CiLog 'This machine has no Vulkan, so Godot drew these pictures with OpenGL 3 (the Compatibility renderer): colours, lighting and anti-aliasing can differ from the project''s own renderer. Compare them only with pictures taken the same way.'
    }
    # The look values are reported before any gate below can stop the run.
    Set-ShotLook $Info $shots $lookFiles $Palette $PaletteTolerance $styleRows ([bool]$rendering.fallbackFromVulkan)
    # The pictures are reported first; then GPU validation, whose errors fail the run before any picture check does.
    $validation = if ($GpuValidation) { Get-GpuValidation @(Get-Content -LiteralPath $log) } else { $null }
    if ($validation) { Set-JsonField gpuValidation $validation.Report; Assert-GpuValidation $validation.Report 'The screenshot run' }
    # A game that quits in the middle of a flow exits like one that finished: the flows after it were not played either.
    if ($Flow -and -not $flowFailures) {
        $begun = @(foreach ($line in Get-Content -LiteralPath $log) { if ($line -match '^@@flow begin (?<flow>.+)$') { $Matches.flow } })
        if (-not $run.DoneSeen) { $flowFailures += "$(if ($begun) { $begun[-1] } else { $Flow[0].Path }): the game quit before the end of the flow" }
        $flowFailures += @(foreach ($f in $Flow) {
            foreach ($locale in @($null) + $locales) {
                $gone = @($f.Names | Where-Object { $name = $_; -not @($shots | Where-Object { $_['flow'] -eq $f.Path -and $_['name'] -ceq $name -and $_.locale -eq $locale }).Count })
                if ($gone) { "$($f.Path): no picture $($gone -join ', ')$(if ($locale) { " in $locale" })" }
            }
        })
    }
    # A flow that stopped before its end: the state its next picture shows was never reached, so there is no such picture.
    if ($flowFailures) {
        $flowFailures = @($flowFailures | Select-Object -Unique)
        # An error the game printed is often why the step failed.
        $printed = @(Get-GodotErrorDetails @(Get-Content -LiteralPath $log) | Where-Object { $_.Text -notin @(if ($validation) { $validation.Lines }) })
        if ($printed) { Set-EngineErrors $printed; $flowFailures += "Godot reported $($printed.Count) error(s) during the run, first: $($printed[0].Text)" }
        Stop-GodotCi "$($flowFailures -join '; '). $(if ($shots) { "The $($shots.Count) picture(s) taken before that are kept" } else { 'No picture was taken' })$(if ($problems) { " ($($problems -join '; '))" })" 'shot-flow-failed'
    }
    if ($RequireResolution -and $sizeOff) {
        Stop-GodotCi "-RequireResolution: not $($Resolution): $($sizeCauses -join '; '). To fix it, $sizeAdvice" 'shot-size'
    }
    # deck (#472): the window must have the size; bars inside it, from a stretch aspect or a content scale, are the game's own choice.
    if ($RequireWindow -and @($sizeOff | Where-Object { -not $_.Contains('window') -or $_.window.atPicture -ne $Resolution }).Count) {
        Stop-GodotCi "Not $($Resolution): $($sizeCauses -join '; '). To fix it, $sizeAdvice" 'shot-size'
    }
    $missing = @(foreach ($shot in $shots) {
        if ($unread.Contains($shot.file)) { continue }  # its problem is reported already
        foreach ($kind in $kinds) { if (-not $shot.Contains('colorVision') -or -not $shot.colorVision.Contains($kind)) { "$($shot.file) has no $kind picture" } }
    })
    $problems += $missing
    if ($problems.Count -gt 0 -or $shots.Count -eq 0) {
        Stop-GodotCi "Screenshots failed: $(if ($problems) { $problems -join '; ' } else { 'no scene produced an image' })" 'shot-failed'
    }
    # A picture of a game that did not act on its flag is of something else (#482): that comes before what the pictures show.
    if ($Expect.Count) {
        $unmet = @(foreach ($shot in $shots) {
            if (-not $shot.Contains('expect')) { "$(Split-Path $shot.file -Leaf): no monitor was read"; continue }
            foreach ($e in $shot.expect) { if (-not $e.ok) { "$(Split-Path $shot.file -Leaf): $(Format-ShotExpect $e)" } }
        })
        if ($unmet) { Stop-GodotCi "The game was not in the state -Expect names: $($unmet -join '; '). Check that it reads the flag, and that the monitor reports what the scene applied" 'shot-expect-unmet' }
    }
    $textProblems = @(foreach ($shot in $shots) { foreach ($problem in $shot.text) { $problem } })
    if ($locales -and $textProblems) {
        Stop-GodotCi "$($textProblems.Count) text problem(s) in the screenshots: cut off, off screen or missing glyphs (see shots[].text)" 'shot-text'
    }
    # A visual regression: more of the picture changed than allowed, or its size changed. A shot with no baseline picture is
    # new, not changed (a warning above), but with no baseline picture at all nothing was compared.
    if ($unbased.Count -and $unbased.Count -eq $shots.Count) { Stop-GodotCi (Format-ShotNoBaseline $unbased $baselineDir) 'shot-no-baseline' }
    if ($tolerances.File) {
        $changed = @(foreach ($shot in $shots) {
            if (-not $shot.Contains('compare') -or -not $shot.compare.image) { continue }
            if ($shot.compare.sizeChanged) { "$(Split-Path $shot.file -Leaf) changed size"; continue }
            $t = $shot.compare['tolerance']
            if ($t -and -not $t.ok) { "$(Split-Path $shot.file -Leaf): $($t.failure)" }
        })
        if ($changed) { Stop-GodotCi "$($changed -join '; '); see each shots[].compare.image and .tolerance, and update -Baseline if the change is wanted" 'shot-changed' }
    } elseif ($MaxChangedPercent -ge 0) {
        $changed = @(foreach ($shot in $shots) {
            if (-not $shot.Contains('compare') -or -not $shot.compare.image) { continue }
            if ($shot.compare.sizeChanged) { "$(Split-Path $shot.file -Leaf) changed size" }
            elseif ($shot.compare.changedPercent -gt $MaxChangedPercent) { "$(Split-Path $shot.file -Leaf) $($shot.compare.changedPercent)% changed" }
        })
        if ($changed) { Stop-GodotCi "$($changed -join '; ') (allowed: $MaxChangedPercent%); see each shots[].compare.image, and update -Baseline if the change is wanted" 'shot-changed' }
    }
    # Palette bloat: more of a picture in colours outside docs/STYLE.md's palette than allowed.
    if ($MaxOffPalettePercent -ge 0) {
        $over = @(foreach ($shot in $shots) {
            if (-not $shot.Contains('palette') -or $shot.palette.offPalettePercent -le $MaxOffPalettePercent) { continue }
            $hexes = @(foreach ($colour in $shot.palette.colours) { if ($colour.counted) { $colour.hex } })
            "$(Split-Path $shot.file -Leaf) $($shot.palette.offPalettePercent)% off palette ($($hexes -join ', '))"
        })
        if ($over) {
            Stop-GodotCi "$($over -join '; ') (allowed: $MaxOffPalettePercent%); see each shots[].palette.image, and add a colour to the palette in docs/STYLE.md only when it is wanted" 'shot-off-palette'
        }
    }
    # After reporting the pictures: a scene that printed errors while it ran still fails the run.
    Assert-GodotLogClean $log 'The screenshot run' -Expected $(if ($validation) { $validation.Lines } else { @() })
}

# shot -Options (#459): the same subject in several versions, one shot each, checked against each other, against the
# palette group's ramp and for how much of the picture the subject fills; the sheet of them side by side is written only
# when every option passes, so a failed set has nothing to show. -Options <name>=<v1>,<v2>,... shoots one scene once per
# value, the game getting --<name>=<value> after -GameArgs; -Options scenes shoots each -Scene as one option. The subject is
# the node group hyperdot_subject. Stops with the first failing option's own code (shot-off-palette, shot-size...), else
# shot-subject-missing, shot-subject-small, shot-options-out-of-range or shot-options-alike, after reporting every option.
# What shot -Options will shoot, checked before setup and build: the argument's name ($null for scenes), the scenes, and
# per option its value, label and folder under -Output. Two values that make one folder name (-15 and 15, a+b and a-b)
# get the option's number in front, so no option overwrites another's pictures; scenes that share a file name are
# labelled by their path. Stops with invalid-arguments.
function Resolve-ShotOptions {
    param([string[]]$Options, [string[]]$Scene, [string[]]$GameArgs, [double]$MinOptionDifference = 3, [double]$RampTolerance = 10, [double]$MinSubjectPercent = 5)
    foreach ($check in @(@('MinOptionDifference', $MinOptionDifference), @('MinSubjectPercent', $MinSubjectPercent))) {
        if ($check[1] -lt 0 -or $check[1] -gt 100) { Stop-GodotCi "-$($check[0]) is a percentage (0 to 100), not $($check[1])" 'invalid-arguments' }
    }
    if ($RampTolerance -lt 0 -or $RampTolerance -gt 100) { Stop-GodotCi "-RampTolerance is in CIE L* (0 to 100), not $RampTolerance" 'invalid-arguments' }
    $scenes = @($Scene | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $text = (@($Options | ForEach-Object { "$_".Trim() } | Where-Object { $_ }) -join ',')
    if ($text -eq 'scenes') {
        if ($scenes.Count -lt 2) { Stop-GodotCi '-Options scenes shoots each -Scene as one option: give two or more, e.g. -Scene res://style/floor_a.tscn,res://style/floor_b.tscn' 'invalid-arguments' }
        $twice = @($scenes | Group-Object | Where-Object Count -gt 1 | ForEach-Object Name)
        if ($twice) { Stop-GodotCi "-Scene names $($twice -join ', ') more than once" 'invalid-arguments' }
        $name = $null; $values = $scenes
    } else {
        $parsed = ConvertFrom-BenchSweep $Options -Flag 'Options' -Command 'shot'
        if ($parsed.Values.Count -lt 2) { Stop-GodotCi "-Options $($parsed.Name) needs two or more values to compare" 'invalid-arguments' }
        if ($scenes.Count -gt 1) { Stop-GodotCi "-Options $($parsed.Name)=... shoots one scene once per value; give one -Scene (or -Options scenes for one option per scene)" 'invalid-arguments' }
        $name = $parsed.Name; $values = @($parsed.Values)
        # The game would get the flag twice, and one that reads the first would show the same option every time.
        $already = @($GameArgs | ForEach-Object { $_ -split ',' } | Where-Object { $_.Trim() -clike "--$name=*" -or $_.Trim() -ceq "--$name" })
        if ($already) { Stop-GodotCi "-GameArgs already sets $($already[0].Trim()); -Options $name=... gives the game --$name=<value> itself" 'invalid-arguments' }
    }
    $stems = @(foreach ($value in $values) { if ($name) { $value } else { $value -replace '^res://', '' -replace '\.t?scn$', '' } })
    $files = @(foreach ($stem in $stems) { Split-Path $stem -Leaf })
    $used = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $list = @(for ($i = 0; $i -lt $values.Count; $i++) {
        $label = if ($name) { "$name=$($values[$i])" }
            elseif (@($stems | Where-Object { $_ -eq $stems[$i] }).Count -gt 1) { $values[$i] }
            elseif (@($files | Where-Object { $_ -eq $files[$i] }).Count -gt 1) { $stems[$i] }
            else { $files[$i] }
        $folder = ConvertTo-SafeName $stems[$i]
        if ($folder -match '^\.*$' -or -not $used.Add($folder)) { $folder = "$($i + 1)-$folder".TrimEnd('-', '.'); [void]$used.Add($folder) }
        [pscustomobject]@{ Value = $values[$i]; Label = $label; Folder = $folder }
    })
    # A numbered folder can still meet a value's own name (an option literally called 2-a): then number them all.
    if (@($list | Group-Object { $_.Folder.ToLowerInvariant() } | Where-Object Count -gt 1).Count) {
        for ($i = 0; $i -lt $list.Count; $i++) { $list[$i].Folder = "$($i + 1)-$(ConvertTo-SafeName $stems[$i])".TrimEnd('-', '.') }
    }
    return [pscustomobject]@{ Name = $name; Scenes = $scenes; Options = $list }
}

function Invoke-ShotOptions {
    param($Info, [string[]]$Options, [string[]]$Scene, [int]$Frames, [string]$Resolution, [string]$OutputDir, [string[]]$GameArgs,
        [string[]]$ColorVision, [double]$MaxOffPalettePercent = -1, [double]$PaletteTolerance = -1, [string]$Palette, [switch]$GpuValidation,
        [switch]$RequireResolution, [switch]$NameBySize, [double]$MinOptionDifference = 3, [double]$RampTolerance = 10, [double]$MinSubjectPercent = 5,
        [string[]]$HideGroup = @(), [double]$Wait = 0, [switch]$ForceResolution, [object[]]$Expect = @())
    $plan = Resolve-ShotOptions -Options $Options -Scene $Scene -GameArgs $GameArgs -MinOptionDifference $MinOptionDifference -RampTolerance $RampTolerance -MinSubjectPercent $MinSubjectPercent
    $name = $plan.Name; $scenes = @($plan.Scenes); $values = @($plan.Options | ForEach-Object { $_.Value })
    # A sheet left by an earlier run must not stand for this one.
    $sheetPath = Join-Path $OutputDir "$(if ($name) { ConvertTo-SafeName $name } else { 'scenes' }).options.png"
    if (Test-Path -LiteralPath $sheetPath) { Remove-Item -LiteralPath $sheetPath -Force }
    # Off-palette colours fail an option unless asked otherwise: 5% by default here, when the style guide has a palette.
    $style = Read-StylePalette (Get-StyleGuidePath $Info)
    if ($MaxOffPalettePercent -lt 0 -and -not $style.problem) { $MaxOffPalettePercent = 5 }
    if ($style.problem) { Write-CiLog "WARN: no palette or ramp to check the options against: $($style.problem)" }
    $styleRows = Read-StylePaletteRows (Get-StyleGuidePath $Info)
    $script:ShotSubjectMasks = @{}
    # -Expect monitor:<name>=option (#482): the number each option's run must read.
    $optionNumbers = if ($name) { (Get-FlagNumbers $values).Numbers } else { $null }
    $optionMonitors = @($Expect | Where-Object { $_.Value -eq 'option' } | ForEach-Object { $_.Monitor })
    $unreadOptions = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)

    $rows = [System.Collections.Generic.List[object]]::new()
    $allShots = [System.Collections.Generic.List[object]]::new()
    foreach ($option in @($plan.Options)) {
        $value = $option.Value; $label = $option.Label
        $out = Join-Path $OutputDir $option.Folder
        $row = [ordered]@{ value = $value; label = $label; ok = $true; code = $null; message = $null; file = $null; group = $null; subject = $null
            closest = $null; changedPercent = $null; problems = @() }
        Write-CiLog "Option $label"
        $script:ShotRunShots = @()
        $script:CatchStops = $true
        try {
            Invoke-Shot -Info $Info -Scene $(if ($name) { $scenes } else { @($value) }) -Frames $Frames -Resolution $Resolution -OutputDir $out `
                -GameArgs $(if ($name) { @($GameArgs) + @("--$name=$value") } else { $GameArgs }) -ColorVision $ColorVision -MaxOffPalettePercent $MaxOffPalettePercent `
                -PaletteTolerance $PaletteTolerance -Palette $Palette -GpuValidation:$GpuValidation -RequireResolution:$RequireResolution -NameBySize:$NameBySize `
                -Subject $script:OptionsSubjectGroup -HideGroup $HideGroup -Wait $Wait -ForceResolution:$ForceResolution `
                -Expect @(foreach ($e in $Expect) { [pscustomobject]@{ Monitor = $e.Monitor; Value = $(if ($e.Value -eq 'option') { $optionNumbers[$value] } else { $e.Value }) } })
        } catch {
            $row.ok = $false
            $row.code = if ($_.Exception.Data.Contains('HyperdotCode')) { $_.Exception.Data['HyperdotCode'] } else { 'unexpected-error' }
            $row.message = $_.Exception.Message
            $row.problems += [ordered]@{ code = $row.code; message = $row.message }
        } finally { $script:CatchStops = $false }
        $shot = @($script:ShotRunShots | Where-Object { -not $_.locale }) | Select-Object -First 1
        if ($shot) {
            $shot['option'] = $label
            $row.file = $shot.file
            $row.group = if ($Palette) { $Palette } else { Get-ArtSceneGroup $Info.ProjectDir $shot.scene }
            if ($shot.Contains('subject')) { $row.subject = $shot.subject }
            if ($shot.Contains('expect') -and @($shot.expect | Where-Object { -not $_.ok -and $_.monitor -cin $optionMonitors }).Count) { [void]$unreadOptions.Add($value) }
        }
        foreach ($s in @($script:ShotRunShots)) { $allShots.Add($s) }
        $rows.Add($row)
    }

    # The ramp of each option's palette group: the L* of its darkest and lightest shades, widened by -RampTolerance.
    $ramps = @{}
    $noRamp = [System.Collections.Generic.List[string]]::new()
    foreach ($row in $rows) {
        if (-not $row.subject -or $row.subject.missing) { continue }
        $key = if ($row.group) { $row.group } else { 'default' }
        if (-not $ramps.ContainsKey($key)) {
            $shades = @(foreach ($r in @($styleRows.rows)) {
                if ($r.group -ne $key -or $r.role -notmatch '^ramp$') { continue }
                foreach ($c in $r.colours) { [ordered]@{ name = $c.name; hex = $c.hex; lightness = [math]::Round(([GodotCi.ColorMath]::FromRgb([Convert]::ToInt32($c.hex.Substring(1), 16))).L, 1) } }
            })
            $ramps[$key] = if ($shades.Count) {
                $ls = @($shades | ForEach-Object { $_.lightness })
                [ordered]@{ group = $key; shades = $shades; low = [math]::Round(($ls | Measure-Object -Minimum).Minimum - $RampTolerance, 1); high = [math]::Round(($ls | Measure-Object -Maximum).Maximum + $RampTolerance, 1) }
            } else { $null }
        }
        $ramp = $ramps[$key]
        if (-not $ramp) { if (-not $noRamp.Contains($key)) { $noRamp.Add($key) }; continue }
        $l = $row.subject.lightness
        if ($null -ne $l -and ($l -lt $ramp.low -or $l -gt $ramp.high)) {
            $row.problems += [ordered]@{ code = 'shot-options-out-of-range'; message = "the subject's median L* is $l, outside $($ramp.low) to $($ramp.high) (the $key ramp's shades, plus or minus $RampTolerance)" }
        }
    }
    foreach ($key in $noRamp) { Write-CiLog "WARN: the palette group $key has no ramp row in docs/STYLE.md: the options' lightness is not checked against one" }
    foreach ($row in $rows) {
        if (-not $row.subject) { continue }
        if ($row.subject.missing) {
            $row.problems += [ordered]@{ code = 'shot-subject-missing'; message = "nothing in the $($script:OptionsSubjectGroup) group is drawn (put the subject the options change in that group)" }
        } elseif ($row.subject.percent -lt $MinSubjectPercent) {
            $row.problems += [ordered]@{ code = 'shot-subject-small'; message = "the subject is $($row.subject.percent)% of the picture, under $MinSubjectPercent% (frame it closer)" }
        }
    }
    # Each pair of options, where either draws its subject: the share of those pixels that differ.
    $measured = @($rows | Where-Object { $_.subject -and -not $_.subject.missing -and $script:ShotSubjectMasks.ContainsKey($_.file) })
    $pictures = @{}
    foreach ($row in $measured) { $pictures[$row.value] = [GodotCi.PngImage]::Read($row.subject.image) }
    for ($i = 0; $i -lt $measured.Count; $i++) {
        for ($j = $i + 1; $j -lt $measured.Count; $j++) {
            $a = $measured[$i]; $b = $measured[$j]
            $pa = $pictures[$a.value]; $pb = $pictures[$b.value]
            if ($pa.Width -ne $pb.Width -or $pa.Height -ne $pb.Height) {
                Write-CiLog "WARN: $($a.label) is $($pa.Width)x$($pa.Height) and $($b.label) $($pb.Width)x$($pb.Height): not compared (add -RequireResolution)"
                continue
            }
            $changed = [GodotCi.OptionSheet]::ChangedWithin($pa, $pb, $script:ShotSubjectMasks[$a.file], $script:ShotSubjectMasks[$b.file], $script:OptionsChangeThreshold)
            foreach ($pair in @(@($a, $b), @($b, $a))) {
                if ($null -eq $pair[0].changedPercent -or $changed -lt $pair[0].changedPercent) { $pair[0].closest = $pair[1].label; $pair[0].changedPercent = $changed }
            }
            if ($changed -lt $MinOptionDifference) {
                # Alike because the game never read the flag, or alike as drawn: only -Expect ...=option tells (#482).
                $unread = if (-not $name) { '' }
                    elseif ($unreadOptions.Contains($a.value) -or $unreadOptions.Contains($b.value)) { ": likely because the game did not act on --$name (shot-expect-unmet)" }
                    elseif (-not $optionMonitors.Count) { "; -Expect monitor:<name>=option would tell whether the game read --$name at all" }
                    else { '' }
                foreach ($pair in @(@($a, $b), @($b, $a))) {
                    $pair[0].problems += [ordered]@{ code = 'shot-options-alike'; message = "only $changed% of the subject differs from $($pair[1].label), under $MinOptionDifference%$unread" }
                }
            }
        }
    }
    foreach ($shot in $allShots) {
        $row = @($rows | Where-Object { $_.file -eq $shot.file }) | Select-Object -First 1
        if ($row) { $shot['options'] = [ordered]@{ value = $row.value; closest = $row.closest; changedPercent = $row.changedPercent } }
    }
    foreach ($row in $rows) { $row.ok = ($row.problems.Count -eq 0) }
    $failed = @($rows | Where-Object { -not $_.ok })
    $sheet = $null
    if ($failed.Count -eq 0) {
        $sheet = $sheetPath
        [GodotCi.OptionSheet]::Write([GodotCi.PngImage[]]@($rows | ForEach-Object { [GodotCi.PngImage]::Read($_.file) }), [string[]]@($rows | ForEach-Object { $_.label }), $sheet, 2400)
    }
    Set-JsonField shots @($allShots)
    $valueGroups = Compare-ShotValues @($allShots | Where-Object { $_.Contains('values') -and -not $_.locale } | ForEach-Object {
            [pscustomobject]@{ scene = $_.scene; file = $_.file; values = $_.values; group = $(if ($Palette) { $Palette } else { Get-ArtSceneGroup $Info.ProjectDir $_.scene }) } })
    Set-JsonField values $valueGroups
    Set-JsonField options ([ordered]@{
        name = $name; values = @($values); subjectGroup = $script:OptionsSubjectGroup
        checks = [ordered]@{ maxOffPalettePercent = $(if ($MaxOffPalettePercent -ge 0) { $MaxOffPalettePercent } else { $null }); minOptionDifference = $MinOptionDifference
            rampTolerance = $RampTolerance; minSubjectPercent = $MinSubjectPercent; changeThreshold = $script:OptionsChangeThreshold }
        ramps = @($ramps.Values | Where-Object { $_ }); rows = @($rows); sheet = $sheet
    })
    foreach ($row in $rows) {
        $s = $row.subject
        $what = if ($s -and -not $s.missing) { "subject $($s.percent)% of the picture, L* $($s.lightness)" } else { 'no subject' }
        $near = if ($row.closest) { "; closest $($row.closest) ($($row.changedPercent)% differs)" } else { '' }
        Write-CiLog "$($row.label): $what$near$(if ($row.problems.Count) { '; ' + (@($row.problems | ForEach-Object { $_.code }) -join ', ') } else { '; passes' })"
    }
    if ($failed.Count -gt 0) {
        $order = @(@($rows | Where-Object { $_.code } | ForEach-Object { $_.code }) + @('shot-subject-missing', 'shot-subject-small', 'shot-options-out-of-range', 'shot-options-alike'))
        $code = $order | Where-Object { $c = $_; @($failed | Where-Object { @($_.problems | Where-Object { $_.code -eq $c }).Count }).Count } | Select-Object -First 1
        $list = @(foreach ($row in $failed) { foreach ($p in $row.problems) { "$($row.label): $($p.message)" } })
        $order = if ($unreadOptions.Count) { "; =option expects $(Format-FlagNumbers $values)" } else { '' }
        Stop-GodotCi "$($failed.Count) of $($rows.Count) options failed, so no sheet was written: $($list -join '; ')$order" $code
    }
    Write-CiLog "Every option passes: $sheet"
}
# Why each picture that is not the size asked for is off (#463), set as its sizeCause: kind "scene" (this scene changed the
# window size or the content scale), "carried" (it started at a size an earlier scene set, as shot.gd takes every scene in one
# Godot: the latest such change is named), "startup" (the window was already off when the first scene started: an autoload or
# a project setting) or "stretch" (nothing changed the size: the stretch aspect keeps the base size), with scene, what, from
# and to where they apply. Returns one line per picture, for the warning and for shot-size.
function Set-ShotSizeCause([object[]]$Shots, [string]$Resolution, [string]$Stretch) {
    # The sizes before the first scene: the window was off already when an autoload or a project setting sized it.
    $first = @($Shots | Where-Object { $_.Contains('window') } | Select-Object -First 1)
    $startSize = if ($first) { $first[0].window.before } else { $null }
    $startScale = if ($first) { $first[0].window.contentScaleBefore } else { $null }
    $latest = $null
    $lines = [System.Collections.Generic.List[string]]::new()
    foreach ($shot in $Shots) {
        $w = if ($shot.Contains('window')) { $shot.window } else { $null }
        $changed = $null
        if ($w -and $w.atPicture -ne $w.before) { $changed = [ordered]@{ what = 'window'; from = $w.before; to = $w.atPicture } }
        elseif ($w -and $w.contentScaleAtPicture -ne $w.contentScaleBefore) { $changed = [ordered]@{ what = 'content scale'; from = $w.contentScaleBefore; to = $w.contentScaleAtPicture } }
        # Started at another size than the first scene did: something before it changed the size and it carried over.
        $inherited = $w -and $startSize -and ($w.before -ne $startSize -or $w.contentScaleBefore -ne $startScale)
        if ($shot.Contains('sizeMatches') -and -not $shot.sizeMatches) {
            $name = Split-Path $shot.file -Leaf
            $cause = if ($changed) {
                [ordered]@{ kind = 'scene'; scene = $(if ($shot.Contains('flow')) { "$($shot.flow) (a resize step, or the game)" } else { $shot.scene }); what = $changed.what; from = $changed.from; to = $changed.to }
            } elseif ($inherited -and $latest) {
                [ordered]@{ kind = 'carried'; scene = $latest.scene; what = $latest.what; from = $latest.from; to = $latest.to }
            } elseif ($startSize -and $startSize -ne $Resolution) {
                [ordered]@{ kind = 'startup'; scene = $null; what = 'window'; from = $Resolution; to = $startSize }
            } else { [ordered]@{ kind = 'stretch'; scene = $null; what = $null; from = $null; to = $null } }
            $shot['sizeCause'] = $cause
            $size = "$name is $($shot.width)x$($shot.height)"
            $line = switch ($cause.kind) {
                'scene' { "${size}: $($cause.scene) set the $($cause.what) from $($cause.from) to $($cause.to)" }
                'carried' {
                    $by = if ($cause.scene -eq $shot.scene) { "this scene, in an earlier pass," } else { $cause.scene }
                    "${size}: carried over from $by, which set the $($cause.what) from $($cause.from) to $($cause.to) (every scene is taken in one Godot)"
                }
                'startup' { "${size}: the window was already $($cause.to) when the first scene started (an autoload, or a project setting)" }
                default { "${size}: $Stretch; with aspect keep the game renders its base size with bars, so that layout is not shown at $Resolution" }
            }
            $lines.Add($line)
        }
        if ($changed) { $latest = [ordered]@{ scene = $shot.scene; what = $changed.what; from = $changed.from; to = $changed.to } }
    }
    return @($lines)
}

# The advice after the causes: for a game that sets its own size, skip it in a kit run or force the size; for the stretch,
# change the aspect.
function Get-ShotSizeAdvice([object[]]$Shots) {
    $kinds = @($Shots | Where-Object { $_.Contains('sizeCause') } | ForEach-Object { $_.sizeCause.kind } | Select-Object -Unique)
    $advice = @()
    if (@($kinds | Where-Object { $_ -ne 'stretch' }).Count) {
        $advice += 'a game that sets its own window size (get_window().size, content_scale_size or DisplayServer.window_set_size, such as a settings autoload restoring a saved resolution) can skip it when OS.get_environment("HYPERDOT_RUN") is "1", or take the pictures with shot -ForceResolution'
    }
    if ($kinds -contains 'stretch') { $advice += 'set Project Settings > Display > Window > Stretch > Aspect to expand (or keep_width, keep_height), or take the picture at the base size' }
    return $advice -join '; '
}

# The stretch settings of project.godot that decide whether a window of another aspect shows more of the game (expand) or
# the same picture with bars (keep): mode, aspect and the base size.
function Get-StretchSetting($Info) {
    $mode = 'disabled'; $aspect = 'keep'; $width = $null; $height = $null
    $file = Join-Path $Info.ProjectDir 'project.godot'
    if (Test-Path -LiteralPath $file) {
        $text = Get-Content -LiteralPath $file -Raw
        $m = [regex]::Match($text, '(?m)^window/stretch/mode="(?<v>[^"]+)"'); if ($m.Success) { $mode = $m.Groups['v'].Value }
        $m = [regex]::Match($text, '(?m)^window/stretch/aspect="(?<v>[^"]+)"'); if ($m.Success) { $aspect = $m.Groups['v'].Value }
        $m = [regex]::Match($text, '(?m)^window/size/viewport_width=(?<v>\d+)'); if ($m.Success) { $width = $m.Groups['v'].Value }
        $m = [regex]::Match($text, '(?m)^window/size/viewport_height=(?<v>\d+)'); if ($m.Success) { $height = $m.Groups['v'].Value }
    }
    return [ordered]@{ mode = $mode; aspect = $aspect; baseSize = $(if ($width -and $height) { "${width}x${height}" } else { $null }) }
}

# The look values that won in each picture (shot.gd's <name>.look.json, docs/art-checks.md section 7) against the Grading
# table of docs/STYLE.md: shots[].look (file, environment, checks[]) and the top-level look (problems, unrecorded). Warnings:
# a value outside its row, or one that differs between scenes of one palette group. Pictures from the OpenGL fallback say so.
function Set-ShotLook($Info, [object[]]$Shots, [hashtable]$LookFiles, [string]$Palette, [double]$Tolerance, $StyleRows, [bool]$Fallback) {
    $styleGuide = Get-StyleGuidePath $Info
    $grading = Read-StyleGrading $styleGuide
    foreach ($problem in @($grading.problems)) { Write-CiLog "WARN: look: docs/STYLE.md: $problem (that row is not checked)" }
    # The look does not change with the language: the pictures in other locales name their look file and are not compared.
    foreach ($shot in $Shots) {
        if ($shot.locale -and $LookFiles.ContainsKey($shot.file)) { $shot['look'] = [ordered]@{ file = $LookFiles[$shot.file]; environment = $null; checks = @() } }
    }
    $read = @(foreach ($shot in $Shots) {
        if ($shot.locale -or -not $LookFiles.ContainsKey($shot.file) -or -not (Test-Path -LiteralPath $LookFiles[$shot.file])) { continue }
        $look = $null
        try { $look = Get-Content -LiteralPath $LookFiles[$shot.file] -Raw | ConvertFrom-Json }
        catch { Write-CiLog "WARN: $($LookFiles[$shot.file]) is not valid JSON: $($_.Exception.Message)"; continue }
        if ($null -eq $look) { Write-CiLog "WARN: $($LookFiles[$shot.file]) is empty"; continue }
        $group = if ($Palette) { $Palette } else { Get-ArtSceneGroup $Info.ProjectDir $shot.scene }
        [pscustomobject]@{ Shot = $shot; file = $shot.file; scene = $shot.scene; locale = $shot.locale; look = $look; group = $group }
    })
    $compared = Compare-ShotLook @($read | ForEach-Object { $_ }) $grading $StyleRows $Tolerance
    for ($i = 0; $i -lt $read.Count; $i++) {
        $environment = $read[$i].look.PSObject.Properties['environment'] -and $read[$i].look.environment ? $read[$i].look.environment.source : $null
        $read[$i].Shot['look'] = [ordered]@{ file = $LookFiles[$read[$i].file]; environment = $environment; checks = @($compared.Shots[$i].Checks) }
    }
    $note = if ($Fallback -and @($grading.rows).Count) { 'These pictures came from the OpenGL fallback (no Vulkan here): judge the grade on pictures from the game''s own renderer' } else { $null }
    Set-JsonField look ([ordered]@{ source = $(if (@($grading.rows).Count) { $styleGuide } else { $null }); rows = @($grading.rows).Count
        problems = @($compared.Problems); unrecorded = @($compared.Unrecorded); gradingProblems = @($grading.problems); note = $note })
    foreach ($problem in $compared.Problems) { Write-CiLog "WARN: look: $problem" }
    if ($compared.Unrecorded.Count) { Write-CiLog "WARN: look: no value recorded for $($compared.Unrecorded -join ', '): a class shot does not record, or a property the object does not have (Environment, CameraAttributes, lights, CanvasModulate and Shader:<file>.<uniform> are recorded)" }
    if ($note) { Write-CiLog "WARN: look: $note" }
}
