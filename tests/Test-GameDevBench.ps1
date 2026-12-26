#!/usr/bin/env pwsh
# Self-test for benchmark/gamedevbench/Invoke-GameDevBench.ps1 with a stand-in for the harness: no model, no Godot. The pairs and
# their order, the budget it never passes, a session of unknown cost, the stop after three broken sessions, what the rows
# leave out, the summary's arithmetic, and the comparison's own file.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$runner = Join-Path $root 'benchmark/gamedevbench/Invoke-GameDevBench.ps1'
$work = Join-Path ([IO.Path]::GetTempPath()) "gamedevbench-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$Message) { if ($Condition) { Write-Host "ok   $Message" } else { Write-Host "FAIL $Message" -ForegroundColor Red; $failures.Add($Message) } }

$null = New-Item -ItemType Directory -Force (Join-Path $work 'plugin/.claude-plugin')
Set-Content -LiteralPath (Join-Path $work 'plugin/.claude-plugin/plugin.json') -Value '{}'
# The stand-in: a passes only with the plugin, b always, c times out, the rest fail. MODE makes every session broken or dear.
$standIn = Join-Path $work 'session.ps1'
Set-Content -LiteralPath $standIn -Value @'
$task = $args[-1]; $plugin = $env:GDB_PLUGIN -eq '1'
if ($env:MODE -eq 'broken') { [Console]::Error.WriteLine('no such thing'); exit 1 }
$cost = if ($env:MODE -eq 'dear') { [double]$env:GDB_MAX_BUDGET_USD + 0.25 } elseif ($env:MODE -eq 'outage') { 0.02 } elseif ($plugin) { 0.2 } else { 0.1 }
$late = $task -eq 'task_c'
Write-Output 'Imported project resources'
[ordered]@{ task_name = $task; success = ($task -eq 'task_b' -or ($task -eq 'task_a' -and $plugin)); message = 'SECRET grader text'; solver_success = -not ($late -or $env:MODE -in 'outage', 'link', 'outer')
    solver_message = $(if ($env:MODE -eq 'outage') { 'Error invoking Claude Code: credit balance is too low SECRET text' } elseif ($env:MODE -eq 'link') { 'Solver workspace contains a forbidden symlink: SECRET' } elseif ($env:MODE -eq 'outer') { 'Confined solver exceeded outer timeout (9s)' } elseif ($late) { 'Claude Code execution timed out after 9s' } else { 'SECRET answer' }); solver_duration = 10; is_rate_limited = $false
    input_tokens = 1; output_tokens = 2; cache_read_tokens = 3; cache_write_tokens = 4; cost_usd = $(if ($late) { 0 } else { $cost }); result_dir = $(if ($env:MODE -eq 'trace') { 'trace' } else { '' }) } | ConvertTo-Json
'@
$specFile = Join-Path $work 'spec.json'
@{ harness = @{ commit = 'x' }; godot = '1'; claudeCode = '1'; effort = 'high'; timeoutSeconds = 9; parallel = 3; maxCostUsd = 45; models = @(@{ id = 'model-one'; sessionCapUsd = 1; marginUsd = 0.25 }); tasks = @('task_a', 'task_b', 'task_c', 'task_d', 'task_e', 'task_f') } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $specFile
function Invoke-Runner([string]$Name, [string]$Mode, [string[]]$More) {
    $env:MODE = $Mode
    $out = Join-Path $work $Name
    $text = & pwsh -NoProfile -NonInteractive -File $runner -SpecPath $specFile -SessionScript $standIn -PluginDir (Join-Path $work 'plugin') -OutputDir $out @More 2>&1 | Out-String
    $code = $LASTEXITCODE
    $summary = if (Test-Path -LiteralPath (Join-Path $out 'summary.json')) { Get-Content -LiteralPath (Join-Path $out 'summary.json') -Raw | ConvertFrom-Json } else { $null }
    return [pscustomobject]@{ code = $code; text = $text; summary = $summary; folder = $out }
}
try {
    $r = Invoke-Runner 'all' '' @('-Tasks', '1-4', '-BudgetUsd', '20')
    Assert-True ($r.code -eq 0 -and $r.summary.sessions -eq 8 -and $r.summary.state -eq 'Complete') "four tasks are eight sessions: $($r.text.Trim() -split "`n" | Select-Object -Last 1)"
    $m = $r.summary.models[0]
    Assert-True ($m.pairs -eq 4 -and $m.passedWith -eq 2 -and $m.passedWithout -eq 1 -and $m.onlyWith -eq 1 -and $m.onlyWithout -eq 0) 'the pairs are counted per task'
    # One of four pairs differs: (1 - 0) / 6 = 16.7 points, half width 1.96 * sqrt((2/6 - 1/36) / 6) = 44.2 points.
    Assert-True ($m.differencePoints -eq 25 -and [math]::Abs($m.lowPoints + 27.5) -lt 0.1 -and [math]::Abs($m.highPoints - 60.9) -lt 0.1) "the difference and its interval: $($m.differencePoints), $($m.lowPoints) to $($m.highPoints)"
    Assert-True ($m.exactP -eq 1 -and $m.verdict -eq 'no difference shown') "one pair that differs decides nothing: p $($m.exactP)"
    Assert-True ($m.arms.with.timedOut -eq 1 -and [math]::Abs($m.arms.with.meanUsd - 0.2) -lt 1e-9 -and [math]::Abs($r.summary.chargedUsd - 3.4) -lt 1e-9) "a timed-out session is left out of the mean and charged at its cap and margin: $($r.summary.chargedUsd)"
    Assert-True (-not (Select-String -Path (Join-Path $r.folder '*') -Pattern 'SECRET' -Quiet) -and $r.text -notmatch 'SECRET') 'the grader''s message and the answer are in no output'

    $r = Invoke-Runner 'dear' 'dear' @('-Tasks', '6', '-BudgetUsd', '8')
    Assert-True ($r.code -eq 2 -and $r.summary.chargedUsd -le 8 -and $r.summary.sessions -eq 6 -and $r.summary.state -match 'budget.* 3 pairs left') "when every session passes its cap a budget of 8 buys three pairs and stops: $($r.summary.state)"
    $r = Invoke-Runner 'broken' 'broken' @('-Tasks', '6', '-BudgetUsd', '45')
    Assert-True ($r.code -eq 1 -and $r.summary.state -match '^Stopped' -and $r.summary.sessions -le 5 -and $r.summary.models[0].pairs -eq 0) "three broken sessions stop the run: $($r.summary.state), $($r.summary.sessions) sessions"
    $r = Invoke-Runner 'outage' 'outage' @('-Tasks', '6', '-BudgetUsd', '45')
    Assert-True ($r.code -eq 1 -and $r.summary.models[0].pairs -eq 0) "sessions an outage ended after they had cost something are not failures of the model: $($r.summary.state)"
    Assert-True ($r.text -match 'the account has no credit' -and $r.text -notmatch 'SECRET') 'the log names the kind of error and quotes nothing'
    foreach ($mode in 'link', 'outer') {
        $r = Invoke-Runner $mode $mode @('-Tasks', '2-2', '-BudgetUsd', '20')
        Assert-True ($r.code -eq 0 -and $r.summary.models[0].pairs -eq 1 -and $r.summary.models[0].arms.with.infrastructure -eq 0) "a session's own fault counts as its failure ($mode)"
    }
    $null = New-Item -ItemType Directory -Force (Join-Path $work 'harness/trace')
    Set-Content -LiteralPath (Join-Path $work 'harness/trace/agent_trajectory.log') -Value @'
AssistantMessage(content=[ToolUseBlock(id='1', name='Bash', input={'command': 'ls'})])UserMessage(content='Stop hook feedback: run hyperdot.ps1 test')AssistantMessage(content=[ToolUseBlock(id='2', name='Bash', input={'description': "the kit's test", 'command': 'pwsh -File /x/hyperdot.ps1 test'})])AssistantMessage(content=[ToolUseBlock(id='3', name='Skill', input={'skill': 'hyperdot:look'})])
'@
    $r = Invoke-Runner 'trace' 'trace' @('-Tasks', '1', '-BudgetUsd', '20', '-HarnessDir', (Join-Path $work 'harness'))
    $row = (Get-Content -LiteralPath (Join-Path $r.folder 'results.json') -Raw | ConvertFrom-Json)[0]
    Assert-True ($row.kitRuns -eq 1 -and $row.toolCalls -eq 3 -and "$($row.skills)" -eq 'look' -and $row.hookStops -eq 1) "the kit is counted by the commands run, not by a hook that names it: $($row.kitRuns)"
    $r = Invoke-Runner 'over' '' @('-Tasks', '1', '-BudgetUsd', '46')
    Assert-True ($r.code -ne 0 -and $null -eq $r.summary -and $r.text -match 'at most 45') 'a budget over the approved limit is refused'
    $skipFile = Join-Path $work 'skip.json'
    $skip = Get-Content -LiteralPath $specFile -Raw | ConvertFrom-Json
    $skip | Add-Member -NotePropertyName unreliable -NotePropertyValue ([pscustomobject]@{ task_b = 'why' })
    ConvertTo-Json -InputObject $skip -Depth 6 | Set-Content -LiteralPath $skipFile
    $text = & pwsh -NoProfile -NonInteractive -File $runner -SpecPath $skipFile -Tasks 1-3 -BudgetUsd 5 -DryRun 2>&1 | Out-String
    Assert-True ($LASTEXITCODE -eq 0 -and $text -match '2 tasks' -and $text -match 'task_c' -and $text -notmatch 'task_b') 'a task with an unreliable grader is left out and the others keep their places'
    $r = Invoke-Runner 'range' '' @('-Tasks', '5-9', '-BudgetUsd', '5')
    Assert-True ($r.code -ne 0 -and $r.text -match 'outside 1-6') 'a range past the list is refused'

    $r = Invoke-Runner 'late' '' @('-Tasks', '5-6', '-BudgetUsd', '20')
    $both = Join-Path $work 'both'
    $text = & pwsh -NoProfile -NonInteractive -File $runner -SpecPath $specFile -OutputDir $both -Summarize "$work/all/results.json,$work/late/results.json" 2>&1 | Out-String
    $sum = Get-Content -LiteralPath (Join-Path $both 'summary.json') -Raw | ConvertFrom-Json
    Assert-True ($sum.sessions -eq 12 -and $sum.models[0].pairs -eq 6) "two runs are summed up as one: $($sum.sessions) sessions"
    $text = & pwsh -NoProfile -NonInteractive -File $runner -SpecPath $specFile -OutputDir $both -Summarize "$work/all/results.json,$work/all/results.json" 2>&1 | Out-String
    Assert-True ($LASTEXITCODE -ne 0 -and $text -match 'given twice') 'the same results twice are refused'

    $other = Join-Path $work 'other.json'
    # The first run lost one half of task_a; the second has the whole pair.
    $lost = @(Get-Content -LiteralPath (Join-Path $work 'all/results.json') -Raw | ConvertFrom-Json)
    foreach ($row in $lost) { if ($row.task -eq 'task_a' -and $row.plugin) { $row.infrastructure = $true; $row.passed = $false } }
    ConvertTo-Json -InputObject $lost -Depth 6 | Set-Content -LiteralPath $other
    $r = Invoke-Runner 'again' '' @('-Tasks', '1-1', '-BudgetUsd', '20')
    $null = & pwsh -NoProfile -NonInteractive -File $runner -SpecPath $specFile -OutputDir $both -Summarize "$other,$work/again/results.json" 2>&1
    $sum = Get-Content -LiteralPath (Join-Path $both 'summary.json') -Raw | ConvertFrom-Json
    Assert-True ($sum.sessions -eq 8 -and $sum.models[0].pairs -eq 4 -and $sum.models[0].onlyWith -eq 1 -and [math]::Abs($sum.chargedUsd - 3.7) -lt 1e-9) "a pair that broke is replaced by its second try, and both are charged: $($sum.sessions) sessions, $($sum.chargedUsd)"
    Assert-True ($sum.dropped.with -eq 1 -and $sum.dropped.without -eq 1 -and $sum.dropped.brokenWith -eq 1 -and $sum.dropped.brokenWithout -eq 0) 'the summary says which tries were dropped'
    # The same pair with the opposite results: the earlier run counts in either order.
    $early = Join-Path $work 'early.json'
    $flipped = @(Get-Content -LiteralPath (Join-Path $work 'again/results.json') -Raw | ConvertFrom-Json)
    foreach ($row in $flipped) { $row.passed = -not $row.passed; $row.startedAt = '2000-01-01 00:00:00' }
    ConvertTo-Json -InputObject $flipped -Depth 6 | Set-Content -LiteralPath $early
    $found = foreach ($files in "$early,$work/again/results.json", "$work/again/results.json,$early") {
        $null = & pwsh -NoProfile -NonInteractive -File $runner -SpecPath $specFile -OutputDir $both -Summarize $files 2>&1
        (Get-Content -LiteralPath (Join-Path $both 'summary.json') -Raw | ConvertFrom-Json).models[0].differencePoints
    }
    Assert-True ("$found" -eq '-100 -100') "the earlier run counts, whatever the order of the files: $found"
    (Get-Content -LiteralPath (Join-Path $work 'late/results.json') -Raw).Replace('plugin unknown', 'plugin 123') | Set-Content -LiteralPath $other
    $text = & pwsh -NoProfile -NonInteractive -File $runner -SpecPath $specFile -OutputDir $both -Summarize "$work/all/results.json,$other" 2>&1 | Out-String
    Assert-True ($LASTEXITCODE -ne 0 -and $text -match 'not one comparison') 'runs with different plugins are not summed up'
    # 9 against 1: 2 * (1 + 10) / 1024.
    $made = foreach ($i in 1..12) { foreach ($plugin in $true, $false) { [ordered]@{ task = "t$i"; model = 'm'; plugin = $plugin; passed = $(if ($i -le 9) { $plugin } elseif ($i -eq 10) { -not $plugin } else { $true }); infrastructure = $false; timedOut = $false; capped = $false; costUsd = 0.1; costKnown = $true; chargedUsd = 0.1; seconds = 1; skills = @(); kitRuns = 0 } } }
    ConvertTo-Json -InputObject @($made) -Depth 4 | Set-Content -LiteralPath $other
    $null = & pwsh -NoProfile -NonInteractive -File $runner -SpecPath $specFile -OutputDir $both -Summarize $other 2>&1
    $m = (Get-Content -LiteralPath (Join-Path $both 'summary.json') -Raw | ConvertFrom-Json).models[0]
    Assert-True ([math]::Abs($m.exactP - 0.021484375) -lt 1e-9 -and $m.verdict -eq 'helps') "nine pairs against one decide it: p $($m.exactP)"

    $real = Get-Content -LiteralPath (Join-Path $root 'benchmark/gamedevbench/comparison.json') -Raw | ConvertFrom-Json
    $excluded = @($real.excluded.PSObject.Properties.Name)
    Assert-True ($real.tasks.Count -eq 330 -and @($real.tasks | Sort-Object -Unique).Count -eq 330 -and @($real.tasks | Where-Object { $_ -in $excluded -or $_ -notmatch '^task_\d{4}$' }).Count -eq 0) 'the comparison lists 330 different tasks by id, none of the excluded'
    Assert-True ($real.harness.commit -match '^[0-9a-f]{40}$' -and (Test-Path -LiteralPath (Join-Path $root "benchmark/gamedevbench/$($real.harness.patch)"))) 'the harness is pinned to a commit and its patch is there'
} finally {
    Remove-Item -LiteralPath Env:MODE -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
if ($failures.Count) { Write-Host "`n$($failures.Count) failed" -ForegroundColor Red; exit 1 }
Write-Host "`nAll passed"
exit 0
