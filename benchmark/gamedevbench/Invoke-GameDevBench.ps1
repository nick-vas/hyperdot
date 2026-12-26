#!/usr/bin/env pwsh
#Requires -Version 7.6
<#
.SYNOPSIS
Runs GameDevBench tasks with and without the plugin and compares the two (benchmark/gamedevbench/README.md).
.DESCRIPTION
Each task is one pair per model: the same session with and without the plugin, started one after the other in random order.
Claude Code checks a session's cap between turns, so a session can end a turn above it: a pair starts only if the budget
still covers both sessions at their cap plus the model's marginUsd, one long last turn. Spending outside a session's own
count (the key used from its shell) is not seen here; the key's own spend limit covers that. Writes results.json (one row per session, nothing of the task's text or its hidden test),
summary.json and summary.md to -OutputDir. Exit code 0: every pair ran; 2: some did not (budget or time); 1: it was stopped.
.PARAMETER Tasks
Which of the comparison's tasks, by position in its fixed order: 40, 1-3, 4-40.
.PARAMETER Summarize
Run nothing: read these results.json files (separated by commas) as one run and write their summary.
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
# `pwsh -File` hands a list over as one string.
$Model = @($Model | ForEach-Object { $_ -split ',' } | Where-Object { $_ })
$Summarize = @($Summarize | ForEach-Object { $_ -split ',' } | Where-Object { $_ })

function Get-Mean([double[]]$Values) { if ($Values.Count) { ($Values | Measure-Object -Average).Average } else { $null } }
function Get-Median([double[]]$Values) {
    if (-not $Values.Count) { return $null }
    $sorted = @($Values | Sort-Object); $middle = [int][math]::Floor($sorted.Count / 2)
    if ($sorted.Count % 2) { return $sorted[$middle] }
    return ($sorted[$middle - 1] + $sorted[$middle]) / 2
}
# The exact McNemar test: how likely a split at least this uneven is if the plugin changes nothing. Pairs that agree say nothing.
function Get-ExactP([int]$One, [int]$Other) {
    $n = $One + $Other
    if (-not $n) { return 1.0 }
    $term = [math]::Pow(0.5, $n); $sum = $term
    for ($k = 1; $k -le [math]::Min($One, $Other); $k++) { $term *= ($n - $k + 1) / $k; $sum += $term }
    return [math]::Min(1.0, 2 * $sum)
}
function Get-Value($Object, [string]$Name, $Default) { if ($Object.PSObject.Properties[$Name] -and $null -ne $Object.$Name) { $Object.$Name } else { $Default } }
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
        $onlyWith = @($pairs | Where-Object { $_.with -and -not $_.without }).Count
        $onlyWithout = @($pairs | Where-Object { $_.without -and -not $_.with }).Count
        $p = Get-ExactP $onlyWith $onlyWithout
        $low = $high = $null
        if ($pairs.Count) {
            # Agresti and Min's interval for matched pairs: half a pair more in each of the four cells, which keeps it honest when few pairs differ.
            $n = $pairs.Count + 2; $centre = ($onlyWith - $onlyWithout) / $n
            $half = 1.96 * [math]::Sqrt((($onlyWith + $onlyWithout + 1) / $n - $centre * $centre) / $n)
            $low = [math]::Max(-1.0, $centre - $half); $high = [math]::Min(1.0, $centre + $half)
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
            onlyWith = $onlyWith
            onlyWithout = $onlyWithout
            differencePoints = if ($null -ne $mean) { 100 * $mean } else { $null }
            lowPoints = if ($null -ne $low) { 100 * $low } else { $null }
            highPoints = if ($null -ne $high) { 100 * $high } else { $null }
            exactP = $p
            verdict = if ($p -ge 0.05) { 'no difference shown' } elseif ($onlyWith -gt $onlyWithout) { 'helps' } else { 'hurts' }
            arms = $arms
        }
    }
}

function Write-Results([object[]]$Rows, [string]$State, [double]$Charged, [double]$Reserved = 0, [object[]]$Dropped = @()) {
    $null = New-Item -ItemType Directory -Force $OutputDir
    $compared = @(Get-Comparison $Rows)
    $summary = [ordered]@{ schema = 'hyperdot-gamedevbench/1'; state = $State; sessions = $Rows.Count; chargedUsd = $Charged; reservedUsd = $Reserved; dropped = [ordered]@{ without = @($Dropped | Where-Object { -not $_.plugin }).Count; with = @($Dropped | Where-Object plugin).Count; brokenWithout = @($Dropped | Where-Object { $_.infrastructure -and -not $_.plugin }).Count; brokenWith = @($Dropped | Where-Object { $_.infrastructure -and $_.plugin }).Count }; harness = $spec.harness.commit; godot = $spec.godot; claudeCode = $spec.claudeCode; effort = $spec.effort; models = $compared }
    ConvertTo-Json -InputObject @($Rows) -Depth 6 | Set-Content -LiteralPath (Join-Path $OutputDir 'results.json')
    ConvertTo-Json -InputObject $summary -Depth 8 | Set-Content -LiteralPath (Join-Path $OutputDir 'summary.json')
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add("## GameDevBench with and without the plugin`n")
    $lines.Add("$State. $($Rows.Count) sessions, `$$(Format-Number $Charged '0.00') counted against the budget (a session of unknown cost counts at its cap and margin)$(if ($Reserved) { ", and up to `$$(Format-Number $Reserved '0.00') more by sessions that had not ended" }).`n")
    if ($Dropped.Count) { $lines.Add("$($Dropped.Count) sessions of tries that do not count are left out below but charged above: $($summary.dropped.brokenWithout) without and $($summary.dropped.brokenWith) with the plugin did not run properly.`n") }
    $lines.Add('| Model | Pairs | Passed without | Passed with | Only with | Only without | Difference in points (95%) | Exact p | Verdict |'); $lines.Add('|---|---:|---:|---:|---:|---:|---:|---:|---|')
    foreach ($m in $compared) { $lines.Add("| $($m.model) | $($m.pairs) | $($m.passedWithout) | $($m.passedWith) | $($m.onlyWith) | $($m.onlyWithout) | $(Format-Number $m.differencePoints '+0.0;-0.0;0.0') ($(Format-Number $m.lowPoints '0.0') to $(Format-Number $m.highPoints '0.0')) | $(Format-Number $m.exactP '0.000') | $($m.verdict) |") }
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
    $all = @(for ($i = 0; $i -lt $Summarize.Count; $i++) { foreach ($row in @(Get-Content -LiteralPath $Summarize[$i] -Raw | ConvertFrom-Json)) { [pscustomobject]@{ file = $i; row = $row } } })
    $versions = @($all | ForEach-Object { Get-Value $_.row 'versions' 'unknown' } | Sort-Object -Unique)
    if ($versions.Count -gt 1) { throw "These sessions are not one comparison: $($versions -join ' | ')" }
    # The first run that finished a pair counts, so a later run cannot replace a result; one that did not finish it gives way.
    if (@($Summarize | ForEach-Object { (Get-FileHash -LiteralPath $_).Hash } | Sort-Object -Unique).Count -lt $Summarize.Count) { throw 'The same results are given twice' }
    $rows = @(foreach ($pair in @($all | Group-Object { "$($_.row.model) $($_.row.task)" })) {
        # By the time they started, whatever the order of the files (rows without a time keep that order).
        $tries = @($pair.Group | Group-Object file | Sort-Object -Stable { @($_.Group | ForEach-Object { "$(Get-Value $_.row 'startedAt' '')" } | Sort-Object)[0] })
        $whole = @($tries | Where-Object { $_.Count -eq 2 -and -not @($_.Group | Where-Object { $_.row.infrastructure }).Count })
        $kept = @(if ($whole.Count) { $whole[0] } else { $tries[-1] })
        foreach ($try in $kept) { foreach ($item in $try.Group) { $item.row } }
    })
    $dropped = @($all.row | Where-Object { $row = $_; -not @($rows | Where-Object { [object]::ReferenceEquals($_, $row) }).Count })
    Write-Results $rows "$($Summarize.Count) runs together" (($all.row | Measure-Object chargedUsd -Sum).Sum) 0 $dropped
    Get-Content -LiteralPath (Join-Path $OutputDir 'summary.md') | Write-Host
    exit 0
}

if ($Tasks -notmatch '^(?:(?<from>\d+)-)?(?<to>\d+)$') { throw "-Tasks is a count (40) or a range (4-40), not '$Tasks'" }
$from = if ($Matches.ContainsKey('from')) { [int]$Matches['from'] } else { 1 }
$to = [int]$Matches['to']
if ($from -lt 1 -or $to -lt $from -or $to -gt $spec.tasks.Count) { throw "-Tasks $Tasks is outside 1-$($spec.tasks.Count)" }
# A task whose grader turned out unreliable keeps its place, so the positions of the others do not move.
$unreliable = @((Get-Value $spec 'unreliable' ([pscustomobject]@{})).PSObject.Properties | ForEach-Object Name)
$chosen = @($spec.tasks[($from - 1)..($to - 1)] | Where-Object { $_ -notin $unreliable })
if (-not $chosen.Count) { throw "-Tasks $Tasks has no usable task" }
$models = @($spec.models | Where-Object { -not $Model.Count -or $_.id -in $Model })
if (-not $models.Count) { throw "No such model in the comparison: $($Model -join ', ')" }
if ($BudgetUsd -le 0 -or $BudgetUsd -gt $spec.maxCostUsd) { throw "-BudgetUsd must be above 0 and at most $($spec.maxCostUsd) (maxCostUsd in $(Split-Path $SpecPath -Leaf), what the owner approved)" }

# The order is fixed by the task and model, so a rerun is the same run.
$queue = [System.Collections.Generic.Queue[object]]::new()
foreach ($task in $chosen) { foreach ($m in $models) {
    $hash = [System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes("$task $($m.id)"))
    $first = [bool]($hash[0] % 2)
    $queue.Enqueue([pscustomobject]@{ task = $task; model = $m.id; cap = [double]$m.sessionCapUsd; most = [double]$m.sessionCapUsd + [double]$m.marginUsd; arms = @($first, (-not $first)) })
} }
Write-Host "$($chosen.Count) tasks, $($models.Count) models, $(2 * $queue.Count) sessions, budget $($BudgetUsd.ToString('0.00', $inv)) USD"
if ($DryRun) { foreach ($pair in $queue) { Write-Host "$($pair.task) $($pair.model): $(if ($pair.arms[0]) { 'with, then without' } else { 'without, then with' })" }; exit 0 }
if (-not $SessionScript -and -not (Test-Path -LiteralPath (Join-Path $HarnessDir '.venv/bin/python') -PathType Leaf)) { throw "-HarnessDir needs the prepared harness (README.md): no .venv/bin/python in '$HarnessDir'" }
if (-not (Test-Path -LiteralPath (Join-Path $PluginDir '.claude-plugin/plugin.json') -PathType Leaf)) { throw "-PluginDir is not the plugin: '$PluginDir'" }
$null = New-Item -ItemType Directory -Force $OutputDir
# What must be the same for sessions to be compared; the plugin by its content, which Initialize-Harness.ps1 notes beside it.
$contentFile = "$($PluginDir.TrimEnd('/'))-content.txt"
$content = if (Test-Path -LiteralPath $contentFile) { (Get-Content -LiteralPath $contentFile -Raw).Trim() } else { 'unknown' }
$patchFile = Join-Path $PSScriptRoot $(Get-Value $spec.harness 'patch' 'harness.patch')
$patch = (Get-FileHash -LiteralPath $patchFile).Hash.Substring(0, 12).ToLowerInvariant()
$caps = @($spec.models | ForEach-Object { "$($_.id) $(([double]$_.sessionCapUsd).ToString($inv))" }) -join ' and '
$versions = "plugin $content, harness $($spec.harness.commit), patch $patch, caps $caps, Claude Code $($spec.claudeCode), Godot $($spec.godot), effort $($spec.effort), $($spec.timeoutSeconds) s"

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
    return [pscustomobject]@{ pair = $Pair; plugin = $Plugin; run = $run; process = $process; started = [datetime]::UtcNow.ToString('yyyy-MM-dd HH:mm:ss', $inv); out = $process.StandardOutput.ReadToEndAsync(); err = $process.StandardError.ReadToEndAsync() }
}

# The log is public and an error can quote what the session was reading, so only its kind is shown.
function Get-Reason([string]$Text) {
    switch -Regex ($Text) {
        'hit your .*limit|usage limit' { return "the plan's usage limit" }
        'credit balance' { return 'the account has no credit' }
        '\b401\b|invalid api key|authenticat' { return 'the credential was refused' }
        '\b429\b|rate.?limit|overloaded|\b5\d\d\b' { return 'the API was limited or failing' }
        'maximum buffer size' { return 'a message was too large for the SDK' }
        '\b(?<kind>[A-Za-z]+(?:Error|Exception))\b' { return "a $($Matches['kind'])" }
        '^Task completed' { return 'it ended without a cost' }
        default { return 'another error' }
    }
}

# One row from a finished session. The grader's message and the answer describe the hidden test, so they stay out.
function Get-Row($Session) {
    $text = $Session.out.GetAwaiter().GetResult(); $errors = $Session.err.GetAwaiter().GetResult()
    $result = $null
    $json = [regex]::Match($text, '(?ms)^\{\r?$.*\z')
    if ($json.Success) { try { $result = $json.Value | ConvertFrom-Json } catch { $result = $null } }
    $row = [ordered]@{ task = $Session.pair.task; model = $Session.pair.model; plugin = $Session.plugin; passed = $false; infrastructure = $true; timedOut = $false; capped = $false; costUsd = 0.0; costKnown = $false; chargedUsd = $Session.pair.most; seconds = 0.0; inputTokens = 0; outputTokens = 0; cacheReadTokens = 0; cacheWriteTokens = 0; toolCalls = 0; skills = @(); kitRuns = 0; hookStops = 0; startedAt = $Session.started; versions = $versions }
    if (-not $result) { Write-Host "::warning::$($Session.run): no result from the harness: $(Get-Reason $errors)"; return [pscustomobject]$row }
    $message = "$(Get-Value $result 'solver_message' '')"
    $ended = [bool](Get-Value $result 'solver_success' $false)
    $row.seconds = [math]::Round([double](Get-Value $result 'solver_duration' 0), 1)
    $row.costUsd = [double](Get-Value $result 'cost_usd' 0)
    $row.costKnown = $row.costUsd -gt 0
    if ($row.costKnown) { $row.chargedUsd = $row.costUsd }
    $row.inputTokens = Get-Value $result 'input_tokens' 0; $row.outputTokens = Get-Value $result 'output_tokens' 0
    $row.cacheReadTokens = Get-Value $result 'cache_read_tokens' 0; $row.cacheWriteTokens = Get-Value $result 'cache_write_tokens' 0
    $folder = "$(Get-Value $result 'result_dir' '')"
    $log = if ($HarnessDir -and $folder) { Join-Path $HarnessDir $folder 'agent_trajectory.log' } else { '' }
    $trace = if ($log -and (Test-Path -LiteralPath $log)) { "$(Get-Content -LiteralPath $log -Raw)" } else { '' }
    if ($trace) {
        $row.toolCalls = [regex]::Matches($trace, 'ToolUseBlock\(id=').Count
        $row.skills = @([regex]::Matches($trace, "name='Skill', input=\{'skill': '(?:hyperdot:)?(?<n>[\w:-]+)'") | ForEach-Object { $_.Groups['n'].Value } | Sort-Object -Unique)
        # Only the command itself: a hook's message names the kit's script too.
        $quoted = "(?:'(?:[^'\\]|\\.)*'|`"(?:[^`"\\]|\\.)*`")"
        $row.kitRuns = @([regex]::Matches($trace, "name='Bash', input=\{(?:'\w+': (?:$quoted|\w+), )*'command': (?<c>$quoted)") | Where-Object { $_.Groups['c'].Value -match 'hyperdot\.ps1' }).Count
        $row.hookStops = [regex]::Matches($trace, 'Stop hook feedback').Count
    }
    $row.capped = -not $ended -and "$message $trace" -match 'error_max_budget_usd|maximum budget'
    $row.timedOut = -not $ended -and $message -match 'timed out after|exceeded outer timeout'
    # A session ends properly by itself, at its cap or at the time limit after the model has answered. Everything else (an
    # outage, a refused key, no credit) says nothing about the task, even if the session had already cost something.
    # A file the session left that the harness refuses is the session's own doing: a failure, never tried again.
    $refused = -not $ended -and $message -match 'Solver workspace contains'
    $answered = -not $trace -or $trace -match 'AssistantMessage\('
    $row.infrastructure = -not (($ended -and $row.costKnown) -or $row.capped -or ($row.timedOut -and $answered) -or $refused)
    $row.passed = -not $row.infrastructure -and [bool](Get-Value $result 'success' $false)
    if ($row.infrastructure) { Write-Host "::warning::$($Session.run): $(Get-Reason $message)" }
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
            if ($broken -ge 3) { $state = 'Stopped: three sessions did not run properly'; $queue.Clear(); foreach ($never in $waiting) { $reserved -= $never.pair.most }; $waiting.Clear(); break }
            if ($waiting.Count) { $next = $waiting.Dequeue(); $active.Add((Start-Session $next.pair $next.plugin)); continue }
            if (-not $queue.Count) { break }
            if ($clock.Elapsed.TotalMinutes -ge $MaxMinutes) { $state = "Incomplete: stopped after $MaxMinutes minutes with $($queue.Count) pairs left"; $queue.Clear(); break }
            $pair = $queue.Peek()
            if ($charged + $reserved + 2 * $pair.most -gt $BudgetUsd) {
                if ($active.Count) { break }   # what is running may cost less than its cap
                $state = "Incomplete: the budget does not cover another pair at its most, $($queue.Count) pairs left"; $queue.Clear(); break
            }
            $null = $queue.Dequeue()
            $reserved += 2 * $pair.most
            $active.Add((Start-Session $pair $pair.arms[0]))
            $waiting.Enqueue([pscustomobject]@{ pair = $pair; plugin = $pair.arms[1] })
            # Before anything is spent, so a run that is cut off leaves behind what it may have cost.
            Write-Results $rows.ToArray() 'Running' $charged $reserved
        }
        if (-not $active.Count) { break }
        $done = @($active | Where-Object { $_.process.HasExited })
        if (-not $done.Count) { Start-Sleep -Milliseconds 200; continue }
        foreach ($session in $done) {
            $null = $active.Remove($session)
            $row = Get-Row $session
            $rows.Add($row)
            $reserved -= $session.pair.most; $charged += $row.chargedUsd
            if ($row.infrastructure) { $broken++ }
            Write-Host "$($rows.Count) $($session.run): $(if ($row.infrastructure) { 'did not run properly' } elseif ($row.passed) { 'passed' } else { 'failed' }), $($row.seconds.ToString('0', $inv)) s, `$$($row.costUsd.ToString('0.000', $inv)), total `$$($charged.ToString('0.00', $inv))"
            Write-Results $rows.ToArray() 'Running' $charged $reserved
        }
    }
} finally {
    if ($active.Count) { Write-Results $rows.ToArray() 'Stopped: cut off' $charged $reserved }
    foreach ($session in $active) { if (-not $session.process.HasExited) { $session.process.Kill($true) } }
}
Write-Results $rows.ToArray() $state $charged
Get-Content -LiteralPath (Join-Path $OutputDir 'summary.md') | Write-Host
if ($state -like 'Stopped*') { exit 1 }
if ($state -like 'Incomplete*') { exit 2 }
exit 0
