#Requires -Version 7.6
# What the game was doing in each hitch bench reported, from the trace recorded in the same run:
#   hyperdot.ps1 bench -Scene ... -GameArgs '--perfetto-trace=C:/x/run.perfetto-trace'   (writes bench-results/bench.json)
#   Read-BenchTrace.ps1 -Bench bench-results/bench.json -Trace run.perfetto-trace -TraceProcessor <trace_processor_shell>
# bench counts from the end of its warm-up and the trace from the game's start, so the offset is the one that puts the most
# hitches on long frames. When another fits as well, or only one hitch does, the first line says that the causes are a guess.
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
$pairs = @(for ($h = 0; $h -lt $hitches.Count; $h++) { foreach ($end in $ends) { [pscustomobject]@{ Hitch = $h; Offset = $end - $hitches[$h].t } } }) | Sort-Object Offset
$pairs = @($pairs)
$tries = [System.Collections.Generic.List[object]]::new()
$from = 0
for ($i = 0; $i -lt $pairs.Count; $i++) {
    while ($pairs[$i].Offset - $pairs[$from].Offset -gt $ToleranceSec) { $from++ }
    $seen = [System.Collections.Generic.HashSet[int]]::new()
    for ($k = $from; $k -lt $pairs.Count -and $pairs[$k].Offset - $pairs[$i].Offset -le $ToleranceSec; $k++) { [void]$seen.Add($pairs[$k].Hitch) }
    $tries.Add([pscustomobject]@{ Offset = $pairs[$i].Offset; Hits = $seen.Count })
}
$most = ($tries.Hits | Measure-Object -Maximum).Maximum
$equal = @($tries | Where-Object Hits -eq $most)
$best = $equal[-1]  # The last of equal matches: the game quits when bench has measured, so the trace ends there.
$guess = if (@($equal | Where-Object { $best.Offset - $_.Offset -gt 2 * $ToleranceSec }).Count) { '. Another offset fits as well, so the causes are a guess' }
elseif ($most -lt 2 -and ($hitches.Count -gt 1 -or $frames.Count -gt 1)) { '. Only one hitch fits, so its cause is a guess' }
"$most of $($hitches.Count) hitches found in the trace, which started $($best.Offset.ToString('0.000', $invariant)) s earlier$guess"
foreach ($hitch in $hitches) {
    $at = $hitch.t + $best.Offset
    $i = [Array]::FindIndex($ends, [Predicate[double]] { param($e) [Math]::Abs($e - $at) -le $ToleranceSec })
    if ($i -lt 0) { "t=$($hitch.t) s, $($hitch.ms) ms: not in the trace"; continue }
    $f = $frames[$i]
    $inside = @(Invoke-Query "select name, sum(dur) / 1e6 as ms from slice where name not in ('frame', 'draw') and ts >= $($f.ts) and ts < $($f.ts) + $($f.dur) and dur > 0 group by name order by ms desc limit 3")
    "t=$($hitch.t) s, $($hitch.ms) ms: " + $(if ($inside.Count) { ($inside | ForEach-Object { "$($_.name) $(([double]$_.ms).ToString('0.0', $invariant))" }) -join ', ' } else { 'nothing the game marked' })
}
