# soak: one headless server and -Clients headless clients of the game on this machine for -Seconds, to find what only
# time and load show: crashes, engine errors, memory that keeps growing, and failures the game detects itself (a desync,
# a lost connection). The game takes part through a small contract of command-line flags and printed lines:
#   started with   --soak-role=server|client --soak-port=<port>, and
#                  the server --soak-clients=<processes> --soak-players=<clients x -PlayersPerClient>,
#                  each client --soak-id=<n> --soak-players=<-PlayersPerClient>  (plus -GameArgs)
#                  with -StopByFile, the server --soak-stop-file=<path>: it stops, with 0, once that file exists
#   prints         [soak] ready            once listening (server) or connected (client)
#                  [soak] metric <name> <number>
#                  [soak] fail <reason>
# Each process writes its own log (Godot's --log-file), so dozens of them never fight over one pipe.
# The kit reads each log at every memory sample, so a metric is a series as well as a last value: processes[].metricGrowth
# is its growth per hour, the same three slopes as memory, and -MaxMetricGrowth name=limit fails a run whose metric grows
# faster (soak-metric-growth). The game prints no times: a value is dated when the kit read it, right to one sample interval.

# A port free for UDP (ENet) and TCP (WebSocket) alike: the kit does not know which the game listens on.
function Get-FreeSoakPort {
    foreach ($attempt in 1..20) {
        $udp = [System.Net.Sockets.UdpClient]::new(0)
        try {
            $port = ([System.Net.IPEndPoint]$udp.Client.LocalEndPoint).Port
            $tcp = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Any, $port)
            try { $tcp.Start(); return $port }
            catch [System.Net.Sockets.SocketException] { Write-Verbose "Port $port is free for UDP, not for TCP (try $attempt)" }
            finally { $tcp.Stop() }
        } finally { $udp.Dispose() }
    }
    Stop-GodotCi 'No port is free for both UDP and TCP on this machine' 'soak-failed'
}

# Whether anything on this machine listens for UDP on a port: the junk flood means nothing against a WebSocket server.
function Test-UdpListener([int]$Port) {
    $listeners = [System.Net.NetworkInformation.IPGlobalProperties]::GetIPGlobalProperties().GetActiveUdpListeners()
    return @($listeners | Where-Object { $_.Port -eq $Port }).Count -gt 0
}

# The "[soak] metric <name> <value>" lines of a process's log: the values as numbers (the last one of each name), and the
# lines whose value is not one. The value is the whole next word, read in the invariant culture, so Godot's 1e-07 is a
# number, and 1.2.3 (or inf, nan) is reported rather than cut short or thrown on.
function ConvertFrom-SoakMetrics([string[]]$Lines) {
    $metrics = [ordered]@{}
    $unparsed = [System.Collections.Generic.List[string]]::new()
    foreach ($line in $Lines) {
        if ($line -notmatch '^\[soak\] metric (?<n>\S+) (?<v>\S+)') { continue }
        $value = 0.0
        $ok = [double]::TryParse($Matches.v, [System.Globalization.NumberStyles]::Float, [cultureinfo]::InvariantCulture, [ref]$value)
        if ($ok -and [double]::IsFinite($value)) { $metrics[$Matches.n] = $value }
        else { $unparsed.Add($line) }
    }
    return [pscustomobject]@{ Metrics = $metrics; Unparsed = $unparsed.ToArray() }
}

# A loopback-only junk flood for measuring how an ENet server holds up when packets crowd its socket buffer. It sends
# small UDP datagrams to 127.0.0.1 on the server's own port (never any other host) at about -JunkPps a second for the
# run, in a child process so the pacing does not steal the sampler's thread. The child writes how many it sent to a file.
function Start-JunkFlood([int]$Port, [int]$Pps, [double]$Seconds, [string]$ResultsDir) {
    $countFile = Join-Path $ResultsDir 'junk.count'
    if (Test-Path -LiteralPath $countFile) { Remove-Item -LiteralPath $countFile }
    $floodScript = Join-Path $ResultsDir 'junk-flood.ps1'
    # 127.0.0.1 is hard-coded: the flood can only reach a server on this machine, the one soak just started.
    @'
param([int]$Port, [int]$Pps, [double]$Seconds, [string]$CountFile)
$ErrorActionPreference = 'Stop'
$socket = [System.Net.Sockets.Socket]::new('InterNetwork', 'Dgram', 'Udp')
$socket.Connect([System.Net.IPEndPoint]::new([System.Net.IPAddress]::Loopback, $Port))
$buffer = [byte[]]::new(16)
$clock = [System.Diagnostics.Stopwatch]::StartNew()
$sent = [long]0
while ($clock.Elapsed.TotalSeconds -lt $Seconds) {
    $target = [long]($Pps * $clock.Elapsed.TotalSeconds)
    if ($sent -lt $target) {
        $batch = [Math]::Min(500, $target - $sent)
        for ($i = 0; $i -lt $batch; $i++) { [void]$socket.Send($buffer) }
        $sent += $batch
    } else { Start-Sleep -Milliseconds 1 }
}
$socket.Dispose()
[System.IO.File]::WriteAllText($CountFile, $sent.ToString())
'@ | Set-Content -LiteralPath $floodScript -Encoding utf8
    $info = [System.Diagnostics.ProcessStartInfo]::new((Get-Process -Id $PID).Path)
    foreach ($a in @('-NoProfile', '-File', $floodScript, '-Port', $Port, '-Pps', $Pps, '-Seconds', $Seconds, '-CountFile', $countFile)) {
        $info.ArgumentList.Add([string]$a)
    }
    $info.UseShellExecute = $false
    Set-KitRunEnvironment $info
    # Keep the child's streams off the parent's stdout so a -Json run stays one clean document (the flood prints nothing).
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $tie = Open-KitTie
    $script:SoakTies.Add($tie)
    $process = [System.Diagnostics.Process]::Start($info)
    Register-KitChild $tie $process
    return [pscustomobject]@{ Process = $process; CountFile = $countFile }
}

# The "[soak] metric" values a process has logged since the last read, each dated $T, added to its Series (name -> list of
# @{ T; V }). Only whole lines are read: a line Godot is still writing waits for the next read. -Discard moves past what is
# there without keeping it: the values of the warm-up.
function Read-SoakMetricSeries($Proc, [double]$T, [switch]$Discard) {
    $path = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Proc.Log)
    if (-not [System.IO.File]::Exists($path)) { return }
    try {
        $stream = [System.IO.FileStream]::new($path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try {
            if ($stream.Length -le $Proc.LogOffset) { return }
            [void]$stream.Seek($Proc.LogOffset, [System.IO.SeekOrigin]::Begin)
            $buffer = [byte[]]::new($stream.Length - $Proc.LogOffset)
            $total = 0
            while ($total -lt $buffer.Length) {
                $n = $stream.Read($buffer, $total, $buffer.Length - $total)
                if ($n -le 0) { break }
                $total += $n
            }
        } finally { $stream.Dispose() }
    } catch [System.IO.IOException] { Write-Verbose "$($Proc.Name): log not readable now"; return }
    if ($total -eq 0) { return }
    $lastNewline = [Array]::LastIndexOf($buffer, [byte]10, $total - 1)
    if ($lastNewline -lt 0) { return }
    $Proc.LogOffset += $lastNewline + 1
    if ($Discard) { return }
    foreach ($line in [System.Text.Encoding]::UTF8.GetString($buffer, 0, $lastNewline + 1) -split "`r?`n") {
        if ($line -notmatch '^\[soak\] metric (?<n>\S+) (?<v>\S+)') { continue }
        $value = 0.0
        if (-not [double]::TryParse($Matches.v, [System.Globalization.NumberStyles]::Float, [cultureinfo]::InvariantCulture, [ref]$value) -or -not [double]::IsFinite($value)) { continue }
        if (-not $Proc.Series.Contains($Matches.n)) { $Proc.Series[$Matches.n] = [System.Collections.Generic.List[object]]::new() }
        $Proc.Series[$Matches.n].Add([pscustomobject]@{ T = $T; V = $value })
    }
}

# Each metric's series as processes[].metricGrowth: samples, first and last value, and its growth per hour as memory's
# (the smallest of the three slopes, and each), rounded to 0.01. Names in ordinal order.
function Get-SoakMetricGrowth($Series) {
    $growth = [ordered]@{}
    $names = [string[]]@($Series.Keys)
    [Array]::Sort($names, [StringComparer]::Ordinal)
    foreach ($name in $names) {
        $points = @($Series[$name])
        $slopes = Get-GrowthSlopes $points 'V' 2
        $growth[$name] = [ordered]@{
            samples = $points.Count; first = $points[0].V; last = $points[-1].V
            growthPerHour = $slopes.Smallest; growthWholeWindowPerHour = $slopes.Whole
            growthFirstHalfPerHour = $slopes.First; growthSecondHalfPerHour = $slopes.Second
        }
    }
    return $growth
}

# -MaxMetricGrowth "name=limit,name=limit" as an ordered name -> limit (a metric's growth per hour).
function ConvertFrom-MetricLimits([string]$Text) {
    $limits = [ordered]@{}
    foreach ($part in @($Text -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })) {
        $value = 0.0
        $ok = $part -match '^(?<n>[^=\s]+)=(?<v>\S+)$' -and [double]::TryParse($Matches.v, [System.Globalization.NumberStyles]::Float, [cultureinfo]::InvariantCulture, [ref]$value) -and [double]::IsFinite($value)
        if (-not $ok) { Stop-GodotCi "-MaxMetricGrowth takes name=limit pairs, comma-separated (a [soak] metric's growth per hour, such as managed_heap_after_gc_mb=5), not '$part'" 'invalid-arguments' }
        $limits[$Matches.n] = $value
    }
    return $limits
}

# What soak-leak says of one leaking process: its memory, and, when it printed a heap metric, how that heap grew over the
# same window (issue 310): flat means the growth is outside that heap (native memory, or freed memory the runtime holds),
# growing means a leak in it. Without one, nothing: the message then suggests printing one.
function Get-SoakLeakText($Process) {
    $text = "$($Process.name) +$($Process.memoryMb.growthPerHour) MB/h (all resident memory +$($Process.memoryMb.residentGrowthPerHour) MB/h)"
    $heaps = @($Process.metricGrowth.Keys | Where-Object { $_ -match 'heap' })
    foreach ($h in $heaps) {
        $g = $Process.metricGrowth[$h]
        $text += "; its $h went $($g.first) to $($g.last), $('{0:+0.##;-0.##;0}' -f $g.growthPerHour)/h (flat: the growth is outside that heap, native memory or freed memory the runtime holds; growing: a leak in it)"
    }
    return $text
}

# The ties of the soak's processes to the kit (#462), undone once the soak has stopped them.
$script:SoakTies = [System.Collections.Generic.List[object]]::new()
function Start-SoakProcess([string]$ProjectDir, [string]$Log, [string[]]$UserArgs) {
    $info = [System.Diagnostics.ProcessStartInfo]::new($env:GODOT_BIN)
    foreach ($a in @('--headless', '--path', $ProjectDir, '--log-file', $Log, '--') + @($UserArgs)) { $info.ArgumentList.Add($a) }
    $info.UseShellExecute = $false
    Set-KitRunEnvironment $info
    # The log file holds the output; the pipes are drained and discarded so a chatty process never blocks on a full pipe.
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    # Ended with the kit if the kit is killed (#462); the soak stops its processes itself on every other way out, then unties them.
    $tie = Open-KitTie
    $script:SoakTies.Add($tie)
    $process = [System.Diagnostics.Process]::Start($info)
    Register-KitChild $tie $process
    $process.BeginOutputReadLine()
    $process.BeginErrorReadLine()
    return $process
}

# Least-squares slope of memory over time for the samples as given, in MB per hour.
function Get-SlopeMbPerHour($Points, [string]$Field) {
    if ($Points.Count -lt 3) { return 0.0 }
    $meanT = ($Points | Measure-Object -Property T -Average).Average
    $meanM = ($Points | Measure-Object -Property $Field -Average).Average
    $num = 0.0; $den = 0.0
    foreach ($p in $Points) { $num += ($p.T - $meanT) * ($p.$Field - $meanM); $den += ($p.T - $meanT) * ($p.T - $meanT) }
    if ($den -eq 0) { return 0.0 }
    return $num / $den * 3600
}

# Steady growth of memory over time, in MB per hour: not the noise of one sample, and not a one-time step. A slope over the
# whole window turns a step (a JIT tier, a GC resizing its heap, a pool filling) into a rate: 1.5 MB in the middle of a 20 s
# window reads as 400 MB/h. A leak grows through the whole window, so the growth is the smallest of the slope over all samples
# and over each half; a step shows in one half or between them, a leak in both. $Field picks the sample's value: Mb (the
# memory a leak shows in) or Resident (everything resident).
# All three slopes behind the growth, in MB per hour, rounded to 0.1: over the whole window (Whole), over its first half
# (First) and over its second (Second). With fewer than 8 samples a half is too short to read, so both halves equal the
# whole. Smallest is the gate.
function Get-GrowthSlopes($Samples, [string]$Field = 'Mb', [int]$Digits = 1) {
    $points = @($Samples)
    $whole = Get-SlopeMbPerHour $points $Field
    $first = $whole; $second = $whole
    if ($points.Count -ge 8) {
        $half = [int][Math]::Floor($points.Count / 2)
        $first = Get-SlopeMbPerHour @($points[0..($half - 1)]) $Field
        $second = Get-SlopeMbPerHour @($points[$half..($points.Count - 1)]) $Field
    }
    return [ordered]@{
        Whole = [Math]::Round($whole, $Digits); First = [Math]::Round($first, $Digits); Second = [Math]::Round($second, $Digits)
        Smallest = [Math]::Round([Math]::Min($whole, [Math]::Min($first, $second)), $Digits)
    }
}
function Get-GrowthMbPerHour($Samples, [string]$Field = 'Mb') { return (Get-GrowthSlopes $Samples $Field).Smallest }

# The warning for a process whose smallest slope passes the limit while the whole-window or the second-half slope does not:
# a one-time step, or a leak that started late. $null when there is nothing to say: no limit, a failing gate (soak-leak says
# it), or no slope over the limit. $Growth is a Get-GrowthSlopes result (or a process's memoryMb entry, same numbers).
function Get-SoakGrowthWarning([string]$Name, $Growth, [double]$Limit) {
    if ($Limit -le 0 -or $Growth.Smallest -gt $Limit) { return $null }
    $over = @()
    if ($Growth.Whole -gt $Limit) { $over += "over the whole window ($($Growth.Whole) MB/h)" }
    if ($Growth.Second -gt $Limit) { $over += "in the second half ($($Growth.Second) MB/h)" }
    if (-not $over) { return $null }
    return "$Name's memory grew $($over -join ' and ') against a limit of $Limit MB/h, but the smallest slope is $($Growth.Smallest) MB/h: a one-time step or a leak that started late; soak longer (-Seconds) to tell them apart"
}
# The memory a leak grows, in MB: on Linux the anonymous resident memory (RssAnon: heaps and stacks), not the pages of
# the binary, libraries and .NET assemblies mapped from files, which fill in as code first runs and grew a C# server's
# working set about 370 MB/h for minutes on GitHub's runners with nothing leaking; elsewhere the working set.
function Get-LeakMemoryMb([System.Diagnostics.Process]$Process) {
    if ($IsLinux) {
        try {
            foreach ($line in [System.IO.File]::ReadAllLines("/proc/$($Process.Id)/status")) {
                if ($line -match '^RssAnon:\s+(\d+)\s+kB') { return [double]$Matches[1] / 1024 }
            }
        } catch [System.IO.IOException] { Write-Verbose "$($Process.Id) has no status to read" }
    }
    return $Process.WorkingSet64 / 1MB
}

function Invoke-Soak {
    param($Info, [int]$Clients, [double]$Seconds, [double]$Warmup, [string]$ResultsDir, [string[]]$GameArgs, [double]$MaxGrowthMbPerHour, [int]$JunkPps,
        [double]$StopGraceSeconds = 30, [switch]$RequireCleanStop, [int]$PlayersPerClient = 1, [string]$MaxMetricGrowth, [switch]$StopByFile)
    # A 100-player game cannot start 100 Godot processes on one machine (about 16 GB): one client process then holds several
    # players (issue 304). The game reads --soak-players; the server is told the players as well as the processes.
    $players = $Clients * $PlayersPerClient
    $metricLimits = ConvertFrom-MetricLimits $MaxMetricGrowth
    New-Item -ItemType Directory -Force $ResultsDir | Out-Null
    $port = Get-FreeSoakPort
    $stopFile = Join-Path $ResultsDir 'stop-server'
    if (Test-Path -LiteralPath $stopFile) { Remove-Item -LiteralPath $stopFile }
    $stopArgs = @(if ($StopByFile) { "--soak-stop-file=$stopFile" })
    $udpListener = $true
    $extra = @(Split-GameArgs $GameArgs)
    $procs = [System.Collections.Generic.List[object]]::new()
    $flood = $null
    $stop = $null
    $sampleEvery = [Math]::Max(1.0, [Math]::Min(30.0, $Seconds / 20))
    # Growth is a slope, which needs 3 samples (Get-SlopeMbPerHour); the loop checks the clock every 0.25 s. A window too short
    # for them would report 0 MB/h and pass any -MaxGrowthMbPerHour, so refuse it rather than gate on nothing.
    $shortest = 2 * $sampleEvery + 0.5
    if ($MaxGrowthMbPerHour -gt 0 -and $Seconds -lt $shortest) {
        Stop-GodotCi "-MaxGrowthMbPerHour needs at least 3 memory samples, one every $sampleEvery s, so -Seconds of $shortest or more (not $Seconds)" 'invalid-arguments'
    }

    Start-LogGroup "Soak: 1 server and $Clients client(s)$(if ($PlayersPerClient -gt 1) { " of $PlayersPerClient players each ($players players)" }) for $Seconds s (port $port)$(if ($JunkPps) { ", junk flood $JunkPps pps" })"
    try {
        $serverLog = Join-Path $ResultsDir 'server.log'
        $procs.Add([pscustomobject]@{ Name = 'server'; Log = $serverLog; Samples = [System.Collections.Generic.List[object]]::new(); Series = [ordered]@{}; LogOffset = [long]0
            Process = Start-SoakProcess $Info.ProjectDir $serverLog (@('--soak-role=server', "--soak-port=$port", "--soak-clients=$Clients", "--soak-players=$players") + $stopArgs + $extra) })
        Start-Sleep -Milliseconds 500   # the server listens before the first client knocks
        for ($i = 1; $i -le $Clients; $i++) {
            $log = Join-Path $ResultsDir "client-$i.log"
            $procs.Add([pscustomobject]@{ Name = "client-$i"; Log = $log; Samples = [System.Collections.Generic.List[object]]::new(); Series = [ordered]@{}; LogOffset = [long]0
                Process = Start-SoakProcess $Info.ProjectDir $log (@('--soak-role=client', "--soak-port=$port", "--soak-id=$i", "--soak-players=$PlayersPerClient") + $extra) })
        }

        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        $end = $Warmup + $Seconds
        # Flood for the whole run, the warm-up included, so the measured window is entirely under load.
        if ($JunkPps -gt 0) { $flood = Start-JunkFlood $port $JunkPps $end $ResultsDir }
        $nextSample = $Warmup
        $firstSample = $true
        while ($clock.Elapsed.TotalSeconds -lt $end) {
            Start-Sleep -Milliseconds 250
            if (@($procs | Where-Object { $_.Process.HasExited }).Count -gt 0) { break }   # a crash ends the run early
            if ($clock.Elapsed.TotalSeconds -ge $nextSample) {
                $t = $clock.Elapsed.TotalSeconds
                foreach ($p in $procs) {
                    try { $p.Process.Refresh(); $p.Samples.Add([pscustomobject]@{ T = $t; Mb = (Get-LeakMemoryMb $p.Process); Resident = $p.Process.WorkingSet64 / 1MB; Cpu = $p.Process.TotalProcessorTime.TotalSeconds }) }
                    catch [System.InvalidOperationException] { Write-Verbose "$($p.Name) exited while sampled" }
                    # The first read only skips what the warm-up printed: those values would be dated at its end.
                    Read-SoakMetricSeries $p $t -Discard:$firstSample
                }
                if ($firstSample -and $JunkPps -gt 0) { $udpListener = Test-UdpListener $port }
                $firstSample = $false
                $nextSample += $sampleEvery
            }
        }
        $ranFor = [Math]::Round($clock.Elapsed.TotalSeconds, 1)
    } finally {
        # The flood ends with the run; wait a moment for it to write its count, then make sure it is gone.
        if ($flood) {
            $flood.Process.WaitForExit(3000) | Out-Null
            if (-not $flood.Process.HasExited) { try { $flood.Process.Kill($true) } catch [System.InvalidOperationException] { Write-Verbose 'flood already gone' } }
        }
        $exited = @{}
        foreach ($p in $procs) { if ($p.Process.HasExited) { $exited[$p.Name] = $p.Process.ExitCode } }
        # Clients first, so the server does not report them as lost.
        foreach ($p in @($procs | Select-Object -Skip 1)) {
            if (-not $p.Process.HasExited) { try { $p.Process.Kill($true) } catch [System.InvalidOperationException] { Write-Verbose 'already gone' } }
            $p.Process.WaitForExit(5000) | Out-Null
        }
        # Then the server, the way a host stops it: SIGTERM, and a grace period before the kill. Godot has no handler of
        # its own, so without one in the game (C#'s PosixSignalRegistration) it dies at once, mid-match, with 143. A GDScript
        # server cannot have one: with -StopByFile it is asked by a file it polls for instead, which works on Windows too.
        $server = $procs[0].Process
        if (-not $server.HasExited -and ($StopByFile -or -not $IsWindows)) {
            $clock = [System.Diagnostics.Stopwatch]::StartNew()
            if ($StopByFile) { [System.IO.File]::WriteAllText($stopFile, '') } else { & kill -s TERM $server.Id 2>$null }
            $quit = $server.WaitForExit([int]($StopGraceSeconds * 1000))
            if (-not $quit) { try { $server.Kill($true) } catch [System.InvalidOperationException] { Write-Verbose 'already gone' }; $server.WaitForExit(5000) | Out-Null }
            $stop = [ordered]@{
                signal = $StopByFile ? 'file' : 'SIGTERM'; graceSeconds = $StopGraceSeconds
                exitCode = $quit ? $server.ExitCode : $null
                seconds = $quit ? [Math]::Round($clock.Elapsed.TotalSeconds, 2) : $null
                clean = $quit -and $server.ExitCode -eq 0
            }
        } elseif (-not $server.HasExited) {
            try { $server.Kill($true) } catch [System.InvalidOperationException] { Write-Verbose 'already gone' }   # Windows: no SIGTERM to send
            $server.WaitForExit(5000) | Out-Null
        }
        foreach ($tie in $script:SoakTies) { Unregister-KitChild $tie }
        $script:SoakTies.Clear()
        Stop-LogGroup
    }

    $report = @(); $problems = @(); $errors = @(); $errorDetails = @()
    foreach ($p in $procs) {
        # What the process printed after the last sample (and before it was stopped) is dated at the end of the run.
        if (-not $firstSample) { Read-SoakMetricSeries $p $ranFor }
        $lines = if (Test-Path -LiteralPath $p.Log) { @(Get-Content -LiteralPath $p.Log) } else { @() }
        $parsed = ConvertFrom-SoakMetrics $lines
        $metrics = $parsed.Metrics
        foreach ($bad in $parsed.Unparsed) { Write-CiLog "$($p.Name): not a number, so not in metrics: $bad" }
        $fails = @($lines | Where-Object { $_ -match '^\[soak\] fail ' } | ForEach-Object { $_ -replace '^\[soak\] fail ', '' })
        $ready = @($lines | Where-Object { $_ -eq '[soak] ready' }).Count -gt 0
        $samples = @($p.Samples)
        $slopes = Get-GrowthSlopes $samples
        $entry = [ordered]@{
            name = $p.Name; ready = $ready
            exitCode = $exited.ContainsKey($p.Name) ? $exited[$p.Name] : $null
            memoryMb = [ordered]@{
                start = $samples ? [Math]::Round($samples[0].Mb, 1) : $null
                end = $samples ? [Math]::Round($samples[-1].Mb, 1) : $null
                growthPerHour = $slopes.Smallest
                growthWholeWindowPerHour = $slopes.Whole
                growthFirstHalfPerHour = $slopes.First
                growthSecondHalfPerHour = $slopes.Second
                residentGrowthPerHour = Get-GrowthMbPerHour $samples 'Resident'
            }
            cpuPercent = if ($samples.Count -ge 2 -and $samples[-1].T -gt $samples[0].T) { [Math]::Round(100 * ($samples[-1].Cpu - $samples[0].Cpu) / ($samples[-1].T - $samples[0].T), 1) } else { $null }
            metrics = $metrics
            metricGrowth = Get-SoakMetricGrowth $p.Series
            unparsedMetrics = $parsed.Unparsed
            fails = $fails
            log = $p.Log
        }
        $report += $entry
        if ($exited.ContainsKey($p.Name)) { $problems += "$($p.Name) exited with $($exited[$p.Name]) after about $ranFor s" }
        if (-not $ready) { $problems += "$($p.Name) never printed [soak] ready" }
        foreach ($f in $fails) { $problems += "$($p.Name): $f" }
        $errors += @(Select-GodotErrors $lines | ForEach-Object { "$($p.Name): $_" })
        $errorDetails += @(Get-GodotErrorDetails $lines | ForEach-Object { $_.Text = "$($p.Name): $($_.Text)"; $_ })
    }
    $server = $report[0]
    $clientsReport = @($report | Select-Object -Skip 1)
    $summary = [ordered]@{
        clients = $Clients; playersPerClient = $PlayersPerClient; players = $players; seconds = $ranFor; port = $port
        server = $server
        clientMemoryMb = [ordered]@{
            average = $clientsReport ? [Math]::Round((@($clientsReport | ForEach-Object { $_.memoryMb.end } | Where-Object { $null -ne $_ }) | Measure-Object -Average).Average, 1) : $null
        }
        processes = $report
    }
    $growthWarnings = @(foreach ($r in $report) {
        $text = Get-SoakGrowthWarning $r.name ([pscustomobject]@{ Smallest = $r.memoryMb.growthPerHour; Whole = $r.memoryMb.growthWholeWindowPerHour; Second = $r.memoryMb.growthSecondHalfPerHour }) $MaxGrowthMbPerHour
        if ($text) { [ordered]@{ process = $r.name; message = $text } }
    })
    # A run cut short (a crash, a stop) can still end with fewer than 3 samples; then growth reads 0 and gates nothing.
    if ($MaxGrowthMbPerHour -gt 0 -and $procs[0].Samples.Count -lt 3) {
        $growthWarnings += [ordered]@{ process = $server.name; message = "too few samples to measure growth: $($procs[0].Samples.Count) of the 3 needed, so growthPerHour is 0 and -MaxGrowthMbPerHour checked nothing" }
    }
    # -MaxMetricGrowth: a metric no process printed, or printed too seldom for a slope, gates nothing: said, not passed silently.
    $metricOver = @()
    foreach ($name in $metricLimits.Keys) {
        $limit = $metricLimits[$name]
        $reported = @($report | Where-Object { $_.metricGrowth.Contains($name) })
        if (-not $reported.Count) {
            $growthWarnings += [ordered]@{ process = $null; message = "no process printed [soak] metric $name after the warm-up, so -MaxMetricGrowth $name=$limit checked nothing" }
            continue
        }
        foreach ($r in $reported) {
            $g = $r.metricGrowth[$name]
            if ($g.samples -lt 3) { $growthWarnings += [ordered]@{ process = $r.name; message = "$($r.name) printed $name $($g.samples) time(s) after the warm-up, fewer than the 3 a slope needs, so -MaxMetricGrowth $name checked nothing for it; print it every few seconds or soak longer" } }
            elseif ($g.growthPerHour -gt $limit) { $metricOver += "$($r.name) $name +$($g.growthPerHour)/h ($($g.first) to $($g.last))" }
        }
    }
    $summary['warnings'] = $growthWarnings
    $summary['stop'] = $stop
    if ($stop -and -not $stop.clean) {
        $how = if ($null -eq $stop.exitCode) { "it was still running after $StopGraceSeconds s and was killed" } elseif ($stop.exitCode -eq 143) { 'it died at once with 143, so the game has no handler (a GDScript server cannot have one: poll a file, -StopByFile)' } else { "it exited with $($stop.exitCode)" }
        Write-CiLog "The server did not stop cleanly on $($StopByFile ? 'its stop file' : 'SIGTERM'): $how. A deploy or scale-down would end its matches mid-play and lose what was not saved; servers shows both ways to stop."
    }
    if ($JunkPps -gt 0) {
        $sent = if ($flood -and (Test-Path -LiteralPath $flood.CountFile)) { [long](Get-Content -LiteralPath $flood.CountFile -Raw).Trim() } else { 0 }
        $summary['junk'] = [ordered]@{ pps = $JunkPps; packetsSent = $sent }
        if (-not $udpListener) {
            $growthWarnings += [ordered]@{ process = $server.name; message = "nothing listened for UDP on port $port, so -JunkPps measured nothing: the flood is for ENet servers, and a WebSocket server listens on TCP" }
            $summary['warnings'] = $growthWarnings
        }
        Write-CiLog ("Junk flood: {0} pps requested, {1:N0} packets sent to 127.0.0.1:{2}" -f $JunkPps, $sent, $port)
    }
    $summary | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $ResultsDir 'soak.json') -Encoding utf8
    Set-JsonField soak $summary

    Write-CiLog ("Ran {0} s: server {1} MB ({2:+0.0;-0.0} MB/h, {3}% CPU), clients {4} MB each on average" -f
        $ranFor, $server.memoryMb.end, $server.memoryMb.growthPerHour, $server.cpuPercent, $summary.clientMemoryMb.average)
    foreach ($w in $growthWarnings) { Write-CiLog "WARNING: $($w.message)" }
    foreach ($m in $server.metrics.GetEnumerator()) { Write-CiLog "  server $($m.Key): $($m.Value)" }

    # engineErrors[] (and the error keys in the history line) when a process crashed as much as when it only logged errors.
    if ($errorDetails) { Set-EngineErrors $errorDetails }
    if ($problems) { Stop-GodotCi "Soak failed: $(($problems | Select-Object -First 10) -join '; ')" 'soak-failed' }
    if ($RequireCleanStop -and $stop -and -not $stop.clean) {
        Stop-GodotCi "The server did not quit with 0 within $StopGraceSeconds s of $($StopByFile ? 'its stop file appearing' : 'SIGTERM') (exit code $($stop.exitCode))" 'soak-unclean-stop'
    }
    if ($errors) {
        Stop-GodotCi "Soak: $($errors.Count) engine error(s), first: $($errors[0])" 'engine-errors'
    }
    $leaks = @($report | Where-Object { $_.memoryMb.growthPerHour -gt $MaxGrowthMbPerHour })
    if ($MaxGrowthMbPerHour -gt 0 -and $leaks) {
        # Process memory also grows when a runtime only holds what it collected (.NET's GC keeps freed segments): a metric of
        # the game's own heap, printed every few seconds, tells that from a leak (issue 310). It does not replace this gate:
        # a flat managed heap does not rule out a native leak (Godot objects, buffers).
        $hint = if (@($leaks | Where-Object { -not @($_.metrics.Keys | Where-Object { $_ -match 'heap' }).Count }).Count) { '. To tell a held heap from a leak, print the game''s own heap every few seconds ([soak] metric managed_heap_after_gc_mb <MB>, from GC.GetTotalMemory(true) in C#); it is reported under processes[].metrics' } else { '' }
        Stop-GodotCi "Memory keeps growing: $(($leaks | ForEach-Object { Get-SoakLeakText $_ }) -join ', ') (limit $MaxGrowthMbPerHour MB/h)$hint" 'soak-leak'
    }
    if ($metricOver) {
        Stop-GodotCi "A metric keeps growing: $($metricOver -join ', ') (-MaxMetricGrowth $(@($metricLimits.Keys | ForEach-Object { "$_=$($metricLimits[$_])" }) -join ','))" 'soak-metric-growth'
    }
}
