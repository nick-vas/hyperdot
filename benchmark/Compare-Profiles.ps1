#Requires -Version 7.6
<#
.SYNOPSIS
Compares two profiles of a token benchmark run pair by pair: what the second saves, and whether it passes as often.

.DESCRIPTION
A pair is the two sessions of one task, repetition and configuration (model, plugin). Both must have ended by themselves with
a known cost; the pairs left out are counted. Two figures decide, each with its 95% interval:

  the saving      1 - the candidate's cost over the baseline's, summed over the pairs
  the pass rate   the candidate's minus the baseline's, in points, of the work left in the game (the row's gameReasons).
                  What the answer lacks (its word limit, say) is shown apart and decides nothing: a session the Stop hook
                  sent back ends on another message than one it let through, so the two answers are not comparable

One model at a time: results of several configurations are refused.

The intervals come from a bootstrap over the tasks (the repetitions of a task go together, as they are not independent), with
a fixed seed, so the same results always give the same answer. The candidate is accepted when the saving's interval lies
above zero and the pass rate's lies above minus -MarginPoints. Fix the margin before the run, not after it (benchmark/PLAN.md).

Reads every results.json under the folders given: the parts of a sharded run, or a run and its continuations. Calls no model.
Exit code 0 when accepted, 2 when not, 1 on an error.

.EXAMPLE
pwsh benchmark/Compare-Profiles.ps1 -Results results/part-1,results/part-2 -Baseline hook-asks -Candidate hook-runs
#>
[CmdletBinding(PositionalBinding = $false)]
param(
    [Parameter(Mandatory)][string[]]$Results,
    [Parameter(Mandatory)][string]$Baseline,
    [Parameter(Mandatory)][string]$Candidate,
    # How many points the candidate's pass rate may be worse and still count as not worse.
    [ValidateRange(0.1, 50)][double]$MarginPoints = 5,
    [ValidateRange(200, 100000)][int]$Resamples = 5000,
    [switch]$Json
)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

if ($Baseline -eq $Candidate) { throw '-Baseline and -Candidate are the same profile' }
$sessions = @{}
foreach ($folder in @($Results | ForEach-Object { $_ -split ',' } | ForEach-Object Trim | Where-Object { $_ })) {
    if (-not (Test-Path -LiteralPath $folder -PathType Container)) { throw "No such folder: $folder" }
    $files = @(Get-ChildItem -LiteralPath $folder -Filter 'results.json' -File -Recurse)
    if ($files.Count -eq 0) { throw "No results.json under $folder" }
    foreach ($file in $files) {
        foreach ($row in @(Get-Content -LiteralPath $file.FullName -Raw | ConvertFrom-Json -AsHashtable)) {
            if ($null -eq $row -or $row.profile -notin $Baseline, $Candidate) { continue }
            $key = "$($row.configuration)|$($row.task)|$($row.repetition)"
            if (-not $sessions.ContainsKey($key)) { $sessions[$key] = @{} }
            # A session that broke down is run again by a continuation: the one that ended by itself counts.
            $good = -not $row.infrastructure -and $row.spendKnown
            if ($sessions[$key].ContainsKey($row.profile)) {
                if ($sessions[$key][$row.profile].Good -and $good -and $sessions[$key][$row.profile].File -ne $file.FullName) { throw "Two results for $($row.profile) $key`: $($sessions[$key][$row.profile].File) and $($file.FullName)" }
                if (-not $good) { continue }
            }
            $sessions[$key][$row.profile] = [pscustomobject]@{ Good = $good; Row = $row; File = $file.FullName }
        }
    }
}
$configurations = @($sessions.Keys | ForEach-Object { ($_ -split '\|')[0] } | Sort-Object -Unique)
if ($configurations.Count -gt 1) { throw "The results are of $($configurations.Count) configurations ($($configurations -join ', ')): compare one at a time" }
$pairs = [System.Collections.Generic.List[object]]::new(); $leftOut = 0; $lost = @{ $Baseline = 0; $Candidate = 0 }
foreach ($key in ($sessions.Keys | Sort-Object -CaseSensitive)) {
    $both = $sessions[$key]
    if (-not $both.ContainsKey($Baseline) -or -not $both.ContainsKey($Candidate) -or -not $both[$Baseline].Good -or -not $both[$Candidate].Good) {
        $leftOut++
        foreach ($side in $Baseline, $Candidate) { if (-not $both.ContainsKey($side) -or -not $both[$side].Good) { $lost[$side]++ } }
        continue
    }
    $pairs.Add([pscustomobject]@{ Task = $both[$Baseline].Row.task; Base = $both[$Baseline].Row; Cand = $both[$Candidate].Row })
}
$groups = @($pairs | Group-Object Task)
if ($groups.Count -lt 2) { throw "Only $($pairs.Count) whole pair(s) of $Baseline and $Candidate over $($groups.Count) task(s) (${leftOut} left out): nothing to compare" }

# Each task's sums; a resample draws tasks, so a task's repetitions stay together.
$n = $groups.Count
$baseCost = [double[]]::new($n); $candCost = [double[]]::new($n); $passDiff = [double[]]::new($n); $count = [double[]]::new($n)
for ($i = 0; $i -lt $n; $i++) {
    foreach ($pair in $groups[$i].Group) {
        $baseCost[$i] += [double]$pair.Base.costUsd; $candCost[$i] += [double]$pair.Cand.costUsd
        $passDiff[$i] += [int](-not $pair.Cand.gameReasons) - [int](-not $pair.Base.gameReasons); $count[$i]++
    }
}
$baseSum = ($baseCost | Measure-Object -Sum).Sum; $candSum = ($candCost | Measure-Object -Sum).Sum
if ($baseSum -le 0) { throw "The sessions of $Baseline report no cost: nothing to compare" }
$random = [System.Random]::new(627)
$savings = [double[]]::new($Resamples); $diffs = [double[]]::new($Resamples)
for ($r = 0; $r -lt $Resamples; $r++) {
    $b = 0.0; $c = 0.0; $d = 0.0; $k = 0.0
    for ($i = 0; $i -lt $n; $i++) { $at = $random.Next($n); $b += $baseCost[$at]; $c += $candCost[$at]; $d += $passDiff[$at]; $k += $count[$at] }
    $savings[$r] = if ($b -gt 0) { 100 * (1 - $c / $b) } else { 0 }
    $diffs[$r] = 100 * $d / $k
}
[Array]::Sort($savings); [Array]::Sort($diffs)
$low = [int][Math]::Floor(0.025 * ($Resamples - 1)); $high = [int][Math]::Ceiling(0.975 * ($Resamples - 1))

function Get-SideFigures([string]$Side) {
    $rows = @($pairs | ForEach-Object { $_.$Side })
    return [ordered]@{ passed = @($rows | Where-Object { -not $_.gameReasons }).Count; answerPassedToo = @($rows | Where-Object { $_.success }).Count; costUsd = [Math]::Round(($rows | ForEach-Object { [double]$_.costUsd } | Measure-Object -Sum).Sum, 4)
        turns = [Math]::Round(($rows | ForEach-Object { [double]$_.turns } | Measure-Object -Average).Average, 2)
        # Results from before the runner counted them have no figure.
        hookTestRuns = @($rows | Where-Object { $_['hookTestRuns'] }).Count; sessionTestRuns = @($rows | Where-Object { $_['sessionTestRuns'] }).Count }
}
$saving = [ordered]@{ percent = [Math]::Round(100 * (1 - $candSum / $baseSum), 1); low = [Math]::Round($savings[$low], 1); high = [Math]::Round($savings[$high], 1) }
$pass = [ordered]@{ points = [Math]::Round(100 * ($passDiff | Measure-Object -Sum).Sum / $pairs.Count, 1); low = [Math]::Round($diffs[$low], 1); high = [Math]::Round($diffs[$high], 1); marginPoints = $MarginPoints }
$saves = $savings[$low] -gt 0; $notWorse = $diffs[$low] -gt -$MarginPoints
$document = [ordered]@{ baseline = $Baseline; candidate = $Candidate; pairs = $pairs.Count; tasks = $n; leftOut = $leftOut; lostBase = $lost[$Baseline]; lostCand = $lost[$Candidate]
    base = (Get-SideFigures 'Base'); cand = (Get-SideFigures 'Cand'); saving = $saving; passRate = $pass; saves = $saves; notWorse = $notWorse; accepted = $saves -and $notWorse }
if ($Json) { $document | ConvertTo-Json -Depth 5 -Compress }
else {
    $invariant = [cultureinfo]::InvariantCulture
    Write-Host ([string]::Format($invariant, '{0} pair(s) over {1} task(s), {2} left out ({3} without a usable {4} session, {5} without a {6} one)', $pairs.Count, $n, $leftOut, $lost[$Baseline], $Baseline, $lost[$Candidate], $Candidate))
    foreach ($side in @(@($Baseline, $document.base), @($Candidate, $document.cand))) {
        Write-Host ([string]::Format($invariant, '  {0}: {1} passed ({6} with their answer), {2:N2} USD, {3} turns on average; the hook ran the tests in {4} session(s), Claude in {5}', $side[0], $side[1].passed, $side[1].costUsd, $side[1].turns, $side[1].hookTestRuns, $side[1].sessionTestRuns, $side[1].answerPassedToo))
    }
    Write-Host ([string]::Format($invariant, 'Saving: {0}% (95% interval {1} to {2}): {3}', $saving.percent, $saving.low, $saving.high, $(if ($saves) { 'shown' } else { 'not shown' })))
    Write-Host ([string]::Format($invariant, 'Pass rate: {0} points (95% interval {1} to {2}, margin -{3}): {4}', $pass.points, $pass.low, $pass.high, $MarginPoints, $(if ($notWorse) { 'not worse' } else { 'not shown to be as good' })))
    Write-Host $(if ($document.accepted) { 'Accepted' } else { 'Not accepted' })
}
if ($document.accepted) { exit 0 }
exit 2
