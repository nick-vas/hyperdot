#!/usr/bin/env pwsh
#Requires -Version 7.6
<#
.SYNOPSIS
Runs GameDevBench tasks with and without the plugin and compares the two (benchmark/gamedevbench/README.md).
.DESCRIPTION
Each task is one pair per model: the same session with and without the plugin, started one after the other in random order.
A pair starts only if the budget still covers both sessions at their cap, so the spend cannot pass -BudgetUsd by more than
the last turn of a capped session. Writes results.json (one row per session, nothing of the task's text or its hidden test),
summary.json and summary.md to -OutputDir. Exit code 0: every pair ran; 2: some did not (budget or time); 1: it was stopped.
.PARAMETER Tasks
Which of the comparison's tasks, by position in its fixed order: 40, 1-3, 4-40.
.PARAMETER Summarize
Run nothing: read these results.json files as one run and write their summary.
#>
param(
    [string]$HarnessDir = '',
    [string]$PluginDir = '',
    [string]$Tasks = '1-3',
    [string[]]$Model = @(),
    [double]$BudgetUsd = 0,
    [int]$MaxMinutes = 285,
    [string]$OutputDir = '',
    [string[]]$Summarize = @(),
    [string]$SpecPath = (Join-Path $PSScriptRoot 'comparison.json'),
    # The program that runs one session: the harness's Python, or a stand-in script in the self-test.
    [string]$SessionScript = '',
    [switch]$DryRun
)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$inv = [cultureinfo]::InvariantCulture
$spec = Get-Content -LiteralPath $SpecPath -Raw | ConvertFrom-Json

function Get-Mean([double[]]$Values) { if ($Values.Count) { ($Values | Measure-Object -Average).Average } else { $null } }
function Get-Median([double[]]$Values) {
    if (-not $Values.Count) { return $null }
    $sorted = @($Values | Sort-Object); $middle = [int][math]::Floor($sorted.Count / 2)
    if ($sorted.Count % 2) { return $sorted[$middle] }
    return ($sorted[$middle - 1] + $sorted[$middle]) / 2
}
function Format-Number($Value, [string]$Format) { if ($null -eq $Value) { '-' } else { ([double]$Value).ToString($Format, $inv) } }

# What the rows say, per model: only pairs whose two sessions both ran count towards the pass rates.
function Get-Comparison([object[]]$Rows) {
    foreach ($name in @($Rows | ForEach-Object model | Sort-Object -Unique)) {
        $own = @($Rows | Where-Object { $_.model -eq $name })
        $pairs = @(foreach ($group in @($own | Where-Object { -not $_.infrastructure } | Group-Object task)) {
            $with = @($group.Group | Where-Object plugin); $without = @($group.Group | Where-Object { -not $_.plugin })
            if ($with.Count -eq 1 -and $without.Count -eq 1) { [pscustomobject]@{ with = [int][bool]$with[0].passed; without = [int][bool]$without[0].passed } }
        })
        $differences = [double[]]@($pairs | ForEach-Object { $_.with - $_.without })
        $mean = Get-Mean $differences
        $half = $null
        if ($differences.Count -gt 1) {
            $variance = ($differences | ForEach-Object { ($_ - $mean) * ($_ - $mean) } | Measure-Object -Sum).Sum / ($differences.Count - 1)
            $half = 1.96 * [math]::Sqrt($variance / $differences.Count)
        }
        $arms = [ordered]@{}
        foreach ($plugin in $false, $true) {
            $arm = @($own | Where-Object { [bool]$_.plugin -eq $plugin })
            $known = @($arm | Where-Object { $_.costKnown })
            $arms[$(if ($plugin) { 'with' } else { 'without' })] = [ordered]@{
                sessions = $arm.Count
                infrastructure = @($arm | Where-Object infrastructure).Count
                timedOut = @($arm | Where-Object timedOut).Count
                capped = @($arm | Where-Object capped).Count
                meanUsd = Get-Mean ([double[]]@($known | ForEach-Object costUsd))
                medianUsd = Get-Median ([double[]]@($known | ForEach-Object costUsd))
                maxUsd = if ($known.Count) { ($known | Measure-Object costUsd -Maximum).Maximum } else { $null }
                medianSeconds = Get-Median ([double[]]@($arm | ForEach-Object seconds))
                usedSkill = @($arm | Where-Object { @($_.skills).Count -gt 0 }).Count
                ranKit = @($arm | Where-Object { $_.kitRuns -gt 0 }).Count
            }
        }
        [ordered]@{
            model = $name
            pairs = $pairs.Count
            passedWith = @($pairs | Where-Object { $_.with }).Count
            passedWithout = @($pairs | Where-Object { $_.without }).Count
            onlyWith = @($pairs | Where-Object { $_.with -and -not $_.without }).Count
            onlyWithout = @($pairs | Where-Object { $_.without -and -not $_.with }).Count
            differencePoints = if ($null -ne $mean) { 100 * $mean } else { $null }
            halfWidthPoints = if ($null -ne $half) { 100 * $half } else { $null }
            arms = $arms
        }
    }
}

function Write-Results([object[]]$Rows, [string]$State, [double]$Charged) {
    $null = New-Item -ItemType Directory -Force $OutputDir
    $compared = @(Get-Comparison $Rows)
    $summary = [ordered]@{ schema = 'hyperdot-gamedevbench/1'; state = $State; sessions = $Rows.Count; chargedUsd = $Charged; harness = $spec.harness.commit; godot = $spec.godot; claudeCode = $spec.claudeCode; effort = $spec.effort; models = $compared }
    ConvertTo-Json -InputObject @($Rows) -Depth 6 | Set-Content -LiteralPath (Join-Path $OutputDir 'results.json')
    ConvertTo-Json -InputObject $summary -Depth 8 | Set-Content -LiteralPath (Join-Path $OutputDir 'summary.json')
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add("## GameDevBench with and without the plugin`n")
    $lines.Add("$State. $($Rows.Count) sessions, `$$(Format-Number $Charged '0.00') counted against the budget (a session of unknown cost counts at its cap).`n")
    $lines.Add('| Model | Pairs | Passed without | Passed with | Only with | Only without | Difference (points, 95%) |'); $lines.Add('|---|---:|---:|---:|---:|---:|---:|')
    foreach ($m in $compared) { $lines.Add("| $($m.model) | $($m.pairs) | $($m.passedWithout) | $($m.passedWith) | $($m.onlyWith) | $($m.onlyWithout) | $(Format-Number $m.differencePoints '+0.0;-0.0;0.0') ± $(Format-Number $m.halfWidthPoints '0.0') |") }
    $lines.Add(''); $lines.Add('| Arm | Sessions | Mean cost | Median cost | Highest | Median time | Timed out | Stopped at the cap | Not run properly | Used a skill | Ran the kit |'); $lines.Add('|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|')
    foreach ($m in $compared) { foreach ($arm in 'without', 'with') {
        $a = $m.arms[$arm]
        $lines.Add("| $($m.model) $arm | $($a.sessions) | `$$(Format-Number $a.meanUsd '0.000') | `$$(Format-Number $a.medianUsd '0.000') | `$$(Format-Number $a.maxUsd '0.000') | $(Format-Number $a.medianSeconds '0') s | $($a.timedOut) | $($a.capped) | $($a.infrastructure) | $($a.usedSkill) | $($a.ranKit) |")
    } }
    Set-Content -LiteralPath (Join-Path $OutputDir 'summary.md') -Value $lines
}

if (-not $OutputDir) { $OutputDir = Join-Path $PSScriptRoot "../results/gamedevbench-$([datetime]::UtcNow.ToString('yyyyMMdd-HHmmss', $inv))" }
$OutputDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDir)

if ($Summarize.Count) {
    $rows = @(foreach ($file in $Summarize) { Get-Content -LiteralPath $file -Raw | ConvertFrom-Json | ForEach-Object { $_ } })
    $twice = @($rows | Group-Object { "$($_.model) $($_.task) $($_.plugin)" } | Where-Object Count -gt 1)
    if ($twice.Count) { throw "The same session is in more than one file: $($twice[0].Name)" }
    Write-Results $rows "$($Summarize.Count) runs together" (($rows | Measure-Object chargedUsd -Sum).Sum)
    Get-Content -LiteralPath (Join-Path $OutputDir 'summary.md') | Write-Host
    exit 0
}

if ($Tasks -notmatch '^(?:(?<from>\d+)-)?(?<to>\d+)$') { throw "-Tasks is a count (40) or a range (4-40), not '$Tasks'" }
$from = if ($Matches.ContainsKey('from')) { [int]$Matches['from'] } else { 1 }
$to = [int]$Matches['to']
if ($from -lt 1 -or $to -lt $from -or $to -gt $spec.tasks.Count) { throw "-Tasks $Tasks is outside 1-$($spec.tasks.Count)" }
$chosen = @($spec.tasks[($from - 1)..($to - 1)])
$models = @($spec.models | Where-Object { -not $Model.Count -or $_.id -in $Model })
if (-not $models.Count) { throw "No such model in the comparison: $($Model -join ', ')" }
if ($BudgetUsd -le 0 -or $BudgetUsd -gt $spec.maxCostUsd) { throw "-BudgetUsd must be above 0 and at most $($spec.maxCostUsd) (maxCostUsd in $(Split-Path $SpecPath -Leaf), what the owner approved)" }

# The order is fixed by the task and model, so a rerun is the same run.
$queue = [System.Collections.Generic.Queue[object]]::new()
foreach ($task in $chosen) { foreach ($m in $models) {
    $hash = [System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes("$task $($m.id)"))
    $first = [bool]($hash[0] % 2)
    $queue.Enqueue([pscustomobject]@{ task = $task; model = $m.id; cap = [double]$m.sessionCapUsd; arms = @($first, (-not $first)) })
} }
Write-Host "$($chosen.Count) tasks, $($models.Count) models, $(2 * $queue.Count) sessions, budget $($BudgetUsd.ToString('0.00', $inv)) USD"
if ($DryRun) { foreach ($pair in $queue) { Write-Host "$($pair.task) $($pair.model): $(if ($pair.arms[0]) { 'with, then without' } else { 'without, then with' })" }; exit 0 }
if (-not $SessionScript -and -not (Test-Path -LiteralPath (Join-Path $HarnessDir '.venv/bin/python') -PathType Leaf)) { throw "-HarnessDir needs the prepared harness (README.md): no .venv/bin/python in '$HarnessDir'" }
if (-not (Test-Path -LiteralPath (Join-Path $PluginDir '.claude-plugin/plugin.json') -PathType Leaf)) { throw "-PluginDir is not the plugin: '$PluginDir'" }
$null = New-Item -ItemType Directory -Force $OutputDir

function Start-Session($Pair, [bool]$Plugin) {
    $run = "$($Pair.task)-$($Pair.model)-$(if ($Plugin) { 'with' } else { 'without' })"
    $start = [System.Diagnostics.ProcessStartInfo]::new()
    $arguments = @('--agent', 'claude-code', '--model', $Pair.model, '--effort', $spec.effort, '--run-name', $run, '--solver-timeout', "$($spec.timeoutSeconds)", '--use-runtime-video', 'run', $Pair.task)
    if ($SessionScript) { $start.FileName = 'pwsh'; $arguments = @('-NoProfile', '-NonInteractive', '-File', $SessionScript) + $arguments }
    else { $start.FileName = Join-Path $HarnessDir '.venv/bin/python'; $start.WorkingDirectory = $HarnessDir; $arguments = @('-m', 'gamedevbench.src.benchmark_runner') + $arguments }
    foreach ($argument in $arguments) { $start.ArgumentList.Add($argument) }
    $start.RedirectStandardOutput = $true; $start.RedirectStandardError = $true
    $start.Environment['GDB_PLUGIN'] = if ($Plugin) { '1' } else { '0' }
    $start.Environment['GDB_PLUGIN_DIR'] = (Resolve-Path -LiteralPath $PluginDir).Path
    $start.Environment['GDB_MAX_BUDGET_USD'] = $Pair.cap.ToString($inv)
    $process = [System.Diagnostics.Process]::Start($start)
    return [pscustomobject]@{ pair = $Pair; plugin = $Plugin; run = $run; process = $process; out = $process.StandardOutput.ReadToEndAsync(); err = $process.StandardError.ReadToEndAsync() }
}

# One row from a finished session. The grader's message and the answer describe the hidden test, so they stay out.
function Get-Row($Session) {
    $text = $Session.out.GetAwaiter().GetResult(); $errors = $Session.err.GetAwaiter().GetResult()
    $result = $null
    $json = [regex]::Match($text, '(?ms)^\{\r?$.*\z')
    if ($json.Success) { try { $result = $json.Value | ConvertFrom-Json } catch { $result = $null } }
    $row = [ordered]@{ task = $Session.pair.task; model = $Session.pair.model; plugin = $Session.plugin; passed = $false; infrastructure = $true; timedOut = $false; capped = $false; costUsd = 0.0; costKnown = $false; chargedUsd = $Session.pair.cap; seconds = 0.0; inputTokens = 0; outputTokens = 0; cacheReadTokens = 0; cacheWriteTokens = 0; toolCalls = 0; skills = @(); kitRuns = 0; hookStops = 0 }
    if (-not $result) { Write-Host "::warning::$($Session.run): no result from the harness: $(($errors.Trim() -split "`n")[-1])"; return [pscustomobject]$row }
    $message = "$($result.solver_message)"
    $row.passed = [bool]$result.success
    $row.timedOut = $message -match 'timed out after'
    $row.seconds = [math]::Round([double]$result.solver_duration, 1)
    $row.costUsd = [double]$result.cost_usd
    $row.costKnown = $row.costUsd -gt 0
    if ($row.costKnown) { $row.chargedUsd = $row.costUsd }
    $row.inputTokens = $result.input_tokens; $row.outputTokens = $result.output_tokens; $row.cacheReadTokens = $result.cache_read_tokens; $row.cacheWriteTokens = $result.cache_write_tokens
    # A session that reported no tokens and did not run out of time never reached the model.
    $row.infrastructure = -not $row.timedOut -and ([bool]$result.is_rate_limited -or -not $row.costKnown)
    if ($row.infrastructure) { Write-Host "::warning::$($Session.run): $($message.Substring(0, [math]::Min(300, $message.Length)))" }
    $log = if ($HarnessDir -and "$($result.result_dir)") { Join-Path $HarnessDir $result.result_dir 'agent_trajectory.log' } else { '' }
    if ($log -and (Test-Path -LiteralPath $log)) {
        $trace = Get-Content -LiteralPath $log -Raw
        $row.toolCalls = [regex]::Matches($trace, 'ToolUseBlock\(id=').Count
        $row.skills = @([regex]::Matches($trace, "name='Skill', input=\{'skill': '(?:hyperdot:)?(?<n>[\w:-]+)'") | ForEach-Object { $_.Groups['n'].Value } | Sort-Object -Unique)
        $row.kitRuns = [regex]::Matches($trace, "name='Bash', input=\{(?:(?!ToolUseBlock).)*?hyperdot\.ps1").Count
        $row.hookStops = [regex]::Matches($trace, 'Stop hook feedback').Count
        $row.capped = $trace -match 'error_max_budget_usd'
    }
    return [pscustomobject]$row
}

$rows = [System.Collections.Generic.List[object]]::new()
$active = [System.Collections.Generic.List[object]]::new()
$waiting = [System.Collections.Generic.Queue[object]]::new()   # the second session of a pair that has started
$charged = 0.0; $reserved = 0.0; $broken = 0; $state = 'Complete'
$clock = [System.Diagnostics.Stopwatch]::StartNew()
try {
    while ($true) {
        while ($active.Count -lt $spec.parallel) {
            if ($broken -ge 3) { $state = 'Stopped: three sessions did not run properly'; $queue.Clear(); $waiting.Clear(); break }
            if ($waiting.Count) { $next = $waiting.Dequeue(); $active.Add((Start-Session $next.pair $next.plugin)); continue }
            if (-not $queue.Count) { break }
            if ($clock.Elapsed.TotalMinutes -ge $MaxMinutes) { $state = "Incomplete: stopped after $MaxMinutes minutes with $($queue.Count) pairs left"; $queue.Clear(); break }
            $pair = $queue.Peek()
            if ($charged + $reserved + 2 * $pair.cap -gt $BudgetUsd) {
                if ($active.Count) { break }   # what is running may cost less than its cap
                $state = "Incomplete: the budget does not cover another pair at its cap, $($queue.Count) pairs left"; $queue.Clear(); break
            }
            $null = $queue.Dequeue()
            $reserved += 2 * $pair.cap
            $active.Add((Start-Session $pair $pair.arms[0]))
            $waiting.Enqueue([pscustomobject]@{ pair = $pair; plugin = $pair.arms[1] })
        }
        if (-not $active.Count) { break }
        $done = @($active | Where-Object { $_.process.HasExited })
        if (-not $done.Count) { Start-Sleep -Milliseconds 200; continue }
        foreach ($session in $done) {
            $null = $active.Remove($session)
            $row = Get-Row $session
            $rows.Add($row)
            $reserved -= $session.pair.cap; $charged += $row.chargedUsd
            if ($row.infrastructure) { $broken++ }
            Write-Host "$($rows.Count) $($session.run): $(if ($row.infrastructure) { 'did not run properly' } elseif ($row.passed) { 'passed' } else { 'failed' }), $($row.seconds.ToString('0', $inv)) s, `$$($row.costUsd.ToString('0.000', $inv)), total `$$($charged.ToString('0.00', $inv))"
            Write-Results $rows.ToArray() 'Running' $charged
        }
    }
} finally {
    foreach ($session in $active) { if (-not $session.process.HasExited) { $session.process.Kill($true) } }
}
Write-Results $rows.ToArray() $state $charged
Get-Content -LiteralPath (Join-Path $OutputDir 'summary.md') | Write-Host
if ($state -like 'Stopped*') { exit 1 }
if ($state -like 'Incomplete*') { exit 2 }
exit 0
