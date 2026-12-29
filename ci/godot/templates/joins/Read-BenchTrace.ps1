#Requires -Version 7.6
# What the game was doing in each hitch bench reported, from the trace recorded in the same run:
#   hyperdot.ps1 bench -Scene ... -GameArgs '--perfetto-trace=C:/x/run.perfetto-trace'   (writes bench-results/bench.json)
#   Read-BenchTrace.ps1 -Bench bench-results/bench.json -Trace run.perfetto-trace -TraceProcessor <trace_processor_shell>
# bench counts from the end of its warm-up and the trace from the game's start, so the offset is found by matching hitches.
param([Parameter(Mandatory)][string]$Bench, [Parameter(Mandatory)][string]$Trace, [Parameter(Mandatory)][string]$TraceProcessor, [double]$ToleranceSec = 0.02)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$invariant = [cultureinfo]::InvariantCulture

function Invoke-Query([string]$Sql) {
    $file = New-TemporaryFile  # --format csv: run by a coding agent, the tool prints Markdown by default
    try {
        Set-Content -LiteralPath $file.FullName -Value $Sql
        $csv = & $TraceProcessor query --format csv -f $file.FullName $Trace 2>$null
        if ($LASTEXITCODE -ne 0) { throw "trace_processor_shell failed with exit code $LASTEXITCODE" }
        return @($csv | ConvertFrom-Csv)
    } finally { Remove-Item -LiteralPath $file.FullName }
}

$result = Get-Content -LiteralPath $Bench -Raw | ConvertFrom-Json
$hitches = @($result.hitches)
if ($hitches.Count -eq 0) { 'bench reported no hitches'; return }

$frames = @(Invoke-Query "select ts, dur, (ts - (select min(ts) from slice)) / 1e9 as start, dur / 1e6 as ms from slice where name = 'frame' and dur / 1e6 > $(($hitches.ms | Measure-Object -Minimum).Minimum * 0.9)")
if ($frames.Count -eq 0) { throw 'No long "frame" slices in the trace: is the Trace autoload in project.godot?' }

# bench stamps a frame when it ends.
$ends = @($frames | ForEach-Object { [double]$_.start + [double]$_.ms / 1000 })
$best = $null  # The last of equal matches: the game quits when bench has measured, so the trace ends there.
foreach ($end in $ends) {
    $offset = $end - $hitches[0].t
    $hits = @($hitches | Where-Object { $t = $_.t + $offset; @($ends | Where-Object { [Math]::Abs($_ - $t) -le $ToleranceSec }).Count }).Count
    if (-not $best -or $hits -ge $best.Hits) { $best = @{ Offset = $offset; Hits = $hits } }
}
"$($best.Hits) of $($hitches.Count) hitches found in the trace, which started $($best.Offset.ToString('0.000', $invariant)) s earlier"
foreach ($hitch in $hitches) {
    $at = $hitch.t + $best.Offset
    $i = [Array]::FindIndex($ends, [Predicate[double]] { param($e) [Math]::Abs($e - $at) -le $ToleranceSec })
    if ($i -lt 0) { "t=$($hitch.t) s, $($hitch.ms) ms: not in the trace"; continue }
    $f = $frames[$i]
    $inside = @(Invoke-Query "select name, sum(dur) / 1e6 as ms from slice where name not in ('frame', 'draw') and ts >= $($f.ts) and ts < $($f.ts) + $($f.dur) and dur > 0 group by name order by ms desc limit 3")
    "t=$($hitch.t) s, $($hitch.ms) ms: " + $(if ($inside.Count) { ($inside | ForEach-Object { "$($_.name) $(([double]$_.ms).ToString('0.0', $invariant))" }) -join ', ' } else { 'nothing the game marked' })
}
