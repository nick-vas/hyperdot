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
$cost = if ($env:MODE -eq 'dear') { [double]$env:GDB_MAX_BUDGET_USD } elseif ($plugin) { 0.2 } else { 0.1 }
$late = $task -eq 'task_c'
Write-Output 'Imported project resources'
[ordered]@{ task_name = $task; success = ($task -eq 'task_b' -or ($task -eq 'task_a' -and $plugin)); message = 'SECRET grader text'; solver_success = -not $late
    solver_message = $(if ($late) { 'Claude Code execution timed out after 9s' } else { 'SECRET answer' }); solver_duration = 10; is_rate_limited = $false
    input_tokens = 1; output_tokens = 2; cache_read_tokens = 3; cache_write_tokens = 4; cost_usd = $(if ($late) { 0 } else { $cost }); result_dir = '' } | ConvertTo-Json
'@
$specFile = Join-Path $work 'spec.json'
@{ harness = @{ commit = 'x' }; godot = '1'; claudeCode = '1'; effort = 'high'; timeoutSeconds = 9; parallel = 3; maxCostUsd = 45; models = @(@{ id = 'model-one'; sessionCapUsd = 1 }); tasks = @('task_a', 'task_b', 'task_c', 'task_d', 'task_e', 'task_f') } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $specFile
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
    # Differences 1, 0, 0, 0: mean 25 points, sd 0.5, half width 1.96 * 0.5 / 2 = 49 points.
    Assert-True ($m.differencePoints -eq 25 -and [math]::Abs($m.halfWidthPoints - 49) -lt 0.01) "the difference and its interval: $($m.differencePoints) and $($m.halfWidthPoints)"
    Assert-True ($m.arms.with.timedOut -eq 1 -and [math]::Abs($m.arms.with.meanUsd - 0.2) -lt 1e-9 -and [math]::Abs($r.summary.chargedUsd - 2.9) -lt 1e-9) "a timed-out session is left out of the mean and charged at its cap: $($r.summary.chargedUsd)"
    Assert-True (-not (Select-String -Path (Join-Path $r.folder '*') -Pattern 'SECRET' -Quiet) -and $r.text -notmatch 'SECRET') 'the grader''s message and the answer are in no output'

    $r = Invoke-Runner 'dear' 'dear' @('-Tasks', '6', '-BudgetUsd', '7')
    Assert-True ($r.code -eq 2 -and $r.summary.chargedUsd -le 7 -and $r.summary.sessions -eq 6 -and $r.summary.state -match 'budget.* 3 pairs left') "at full price a budget of 7 buys three pairs and stops: $($r.summary.state)"
    $r = Invoke-Runner 'broken' 'broken' @('-Tasks', '6', '-BudgetUsd', '45')
    Assert-True ($r.code -eq 1 -and $r.summary.state -match '^Stopped' -and $r.summary.sessions -le 5 -and $r.summary.models[0].pairs -eq 0) "three broken sessions stop the run: $($r.summary.state), $($r.summary.sessions) sessions"
    $r = Invoke-Runner 'over' '' @('-Tasks', '1', '-BudgetUsd', '46')
    Assert-True ($r.code -ne 0 -and $null -eq $r.summary -and $r.text -match 'at most 45') 'a budget over the approved limit is refused'
    $r = Invoke-Runner 'range' '' @('-Tasks', '5-9', '-BudgetUsd', '5')
    Assert-True ($r.code -ne 0 -and $r.text -match 'outside 1-6') 'a range past the list is refused'

    $r = Invoke-Runner 'late' '' @('-Tasks', '5-6', '-BudgetUsd', '20')
    $both = Join-Path $work 'both'
    $text = & pwsh -NoProfile -NonInteractive -Command "& '$runner' -SpecPath '$specFile' -OutputDir '$both' -Summarize '$work/all/results.json','$work/late/results.json'" 2>&1 | Out-String
    $sum = Get-Content -LiteralPath (Join-Path $both 'summary.json') -Raw | ConvertFrom-Json
    Assert-True ($sum.sessions -eq 12 -and $sum.models[0].pairs -eq 6) "two runs are summed up as one: $($sum.sessions) sessions"
    $text = & pwsh -NoProfile -NonInteractive -Command "& '$runner' -SpecPath '$specFile' -OutputDir '$both' -Summarize '$work/all/results.json','$work/all/results.json'" 2>&1 | Out-String
    Assert-True ($LASTEXITCODE -ne 0 -and $text -match 'more than one file') 'the same session twice is refused'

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
