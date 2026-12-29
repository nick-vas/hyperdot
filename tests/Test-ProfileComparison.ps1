#!/usr/bin/env pwsh
# Self-test of comparing two profiles of the game programme (benchmark/Invoke-TokenBenchmark.ps1, benchmark/Compare-Profiles.ps1).
# First the figures, on made-up results: a clear saving, none, a pass rate that drops, broken sessions, parts and
# continuations. Then the runner, with a stand-in for Claude Code that fixes the game and calls the plugin's real Stop hook as
# Claude Code would: with the game's history the hook runs the tests itself for one profile and asks for them for the other,
# and the runner counts whose run it was. The second part needs Godot (GODOT_BIN, or the kit installs it). Calls no model.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$bench = Join-Path $root 'benchmark/Invoke-TokenBenchmark.ps1'
$compare = Join-Path $root 'benchmark/Compare-Profiles.ps1'
$work = Join-Path ([IO.Path]::GetTempPath()) "profile-comparison-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
New-Item -ItemType Directory -Force $work | Out-Null
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
# PowerShell wraps an error to the console's width, with a bar before each line: the words of the message as one line.
function Get-PlainError([string]$Text) {
    return ($Text -replace '\x1b\[[\d;]*m') -replace '\s*\r?\n[\s\d]*\|?\s*', ' '
}
function New-Row([string]$Side, [int]$Task, [int]$Repetition, [double]$Cost, [bool]$Success, [bool]$Broke = $false) {
    return [ordered]@{ profile = $Side; task = "T$Task"; repetition = $Repetition; configuration = 'm + plugin'; success = $Success; costUsd = $Cost; turns = 5
        gameReasons = $(if ($Success) { '' } else { 'tests fail: x' }); infrastructure = $Broke; spendKnown = -not $Broke; hookTestRuns = [int]($Side -eq 'new'); sessionTestRuns = [int]($Side -eq 'old') }
}
function Save-Rows([string]$Name, [object[]]$Rows) {
    $folder = Join-Path $work $Name
    New-Item -ItemType Directory -Force $folder | Out-Null
    ConvertTo-Json -InputObject $Rows -Depth 4 | Set-Content -LiteralPath (Join-Path $folder 'results.json') -Encoding utf8
    return $folder
}
function Invoke-Compare([string]$Folders) {
    $out = @(& pwsh -NoProfile -NonInteractive -File $compare -Results $Folders -Baseline old -Candidate new -Resamples 1000 -Json 2>&1)
    $code = $LASTEXITCODE
    $line = @($out | Where-Object { "$_" -match '^\{' }) | Select-Object -Last 1
    return [pscustomobject]@{ Code = $code; Doc = $(if ($line) { "$line" | ConvertFrom-Json }); Text = ($out -join "`n") }
}
# Forty tasks, two repetitions; the new side costs $Factor of the old one, give or take a tenth.
function New-Rows([double]$Factor, [int]$NewFails = 0) {
    return @(foreach ($task in 1..40) { foreach ($r in 1, 2) {
                New-Row 'old' $task $r (0.01 * $task) $true
                New-Row 'new' $task $r (0.01 * $task * ($Factor + 0.1 * (($task + $r) % 3 - 1))) ($task -gt $NewFails)
            } })
}

$names = 'HYPERDOT_STOP_RUN', 'FAKE_LOG', 'GODOT_BIN'
$saved = @{}; foreach ($name in $names) { $saved[$name] = [Environment]::GetEnvironmentVariable($name) }
try {
    $clear = Save-Rows 'clear' (New-Rows 0.8)
    $got = Invoke-Compare $clear
    Assert-True ($got.Code -eq 0 -and $got.Doc.accepted -and $got.Doc.pairs -eq 80 -and $got.Doc.tasks -eq 40) "a clear saving is accepted ($($got.Text))"
    Assert-True ([Math]::Abs($got.Doc.saving.percent - 20) -lt 2 -and $got.Doc.saving.low -gt 10 -and $got.Doc.saving.high -lt 30) 'the saving is 20%, inside its interval'
    Assert-True ($got.Doc.base.sessionTestRuns -eq 80 -and $got.Doc.base.hookTestRuns -eq 0 -and $got.Doc.cand.hookTestRuns -eq 80) 'the sessions whose tests the hook or Claude ran are counted'
    Assert-True ((Invoke-Compare $clear).Text -eq $got.Text) 'the same results give the same answer'
    $got = Invoke-Compare (Save-Rows 'none' (New-Rows 1.0))
    Assert-True ($got.Code -eq 2 -and -not $got.Doc.saves -and $got.Doc.notWorse) "no saving is not accepted ($($got.Text))"
    $got = Invoke-Compare (Save-Rows 'worse' (New-Rows 0.8 4))
    Assert-True ($got.Code -eq 2 -and $got.Doc.saves -and -not $got.Doc.notWorse -and $got.Doc.passRate.points -eq -10) "a saving that costs a tenth of the passes is not accepted ($($got.Text))"

    # A longer answer is not worse work, and two models are two comparisons.
    $rows = New-Rows 0.8
    foreach ($row in @($rows | Where-Object profile -EQ 'new' | Select-Object -First 30)) { $row.success = $false }
    $got = Invoke-Compare (Save-Rows 'answers' $rows)
    Assert-True ($got.Doc.accepted -and $got.Doc.passRate.points -eq 0 -and $got.Doc.cand.answerPassedToo -eq 50) 'an answer over its word limit is shown and does not decide'
    foreach ($row in @($rows | Select-Object -First 8)) { $row.configuration = 'n + plugin' }
    $got = Invoke-Compare (Save-Rows 'models' $rows)
    Assert-True ($got.Code -eq 1 -and (Get-PlainError $got.Text) -match 'compare one at a time') 'results of two models are refused'

    # A broken session takes its pair out, unless a continuation ran it again.
    $rows = New-Rows 0.8
    $broken = @($rows | ForEach-Object { if ($_.task -eq 'T7' -and $_.repetition -eq 1 -and $_.profile -eq 'new') { New-Row 'new' 7 1 0 $false $true } else { $_ } })
    $first = Save-Rows 'broken' $broken
    Assert-True ((Invoke-Compare $first).Doc.pairs -eq 79 -and (Invoke-Compare $first).Doc.lostCand -eq 1 -and (Invoke-Compare $first).Doc.lostBase -eq 0) 'a pair with a broken session is left out and counted'
    $again = Save-Rows 'again' @(New-Row 'new' 7 1 0.06 $true)
    Assert-True ((Invoke-Compare "$first,$again").Doc.pairs -eq 80) 'a continuation completes it'
    $got = Invoke-Compare "$clear,$first"
    Assert-True ($got.Code -eq 1 -and (Get-PlainError $got.Text) -match 'Two results for') 'two results for one session are refused'

    # The programme's own optional profiles: not in a plain run, together in a shard when they are named.
    $programme = Join-Path $root 'benchmark/game-programme.json'
    $optional = @((Get-Content -LiteralPath $programme -Raw | ConvertFrom-Json -AsHashtable).profiles | Where-Object { $_['optional'] } | ForEach-Object { $_.id })
    $dry = @('-NoProfile', '-NonInteractive', '-File', $bench, '-SpecPath', $programme, '-Genre', 'arcade', '-Language', 'gdscript', '-Stage', 'prototype', '-TaskId', 'arcade.prototype.gdscript.*', '-Repeat', '2', '-Plugin', '-DryRun', '-Json')
    $plain = & pwsh @dry 2>$null | Select-Object -Last 1 | ConvertFrom-Json
    $named = & pwsh @dry -ProfileId ($optional -join ',') 2>$null | Select-Object -Last 1 | ConvertFrom-Json
    Assert-True ($optional.Count -eq 2 -and $plain.calls -eq 8 -and $named.calls -eq 12) "optional profiles run only when named ($($plain.calls) and $($named.calls) sessions)"
    $shards = @(foreach ($k in 1..3) { & pwsh @dry -ProfileId ($optional -join ',') -Shard "$k/3" 2>$null | Select-Object -Last 1 | ConvertFrom-Json })
    $split = @(foreach ($s in $shards) { $s.sessions | Group-Object | Where-Object Count -NE 2 })
    Assert-True ($split.Count -eq 0 -and ($shards.calls | Measure-Object -Sum).Sum -eq 12) 'both sessions of a pair are in the same shard'

    # What the compared profiles take out of the prompts must leave nothing that sends Claude to the tests by itself.
    $listed = (Get-Content -LiteralPath $programme -Raw | ConvertFrom-Json -AsHashtable).profiles | Where-Object { $_['optional'] }
    Assert-True (($listed[0].without -join '|') -ceq ($listed[1].without -join '|') -and ($listed[0].skipTasks -join '|') -ceq ($listed[1].skipTasks -join '|')) 'both profiles get the same tasks and prompts'
    $still = @(foreach ($file in Get-ChildItem -LiteralPath (Join-Path $root 'benchmark/templates') -Filter *.json) {
            if (@($listed[0].skipTasks | Where-Object { "x.$($file.BaseName)" -like $_ }).Count) { continue }
            $text = (Get-Content -LiteralPath $file.FullName -Raw | ConvertFrom-Json).prompt
            foreach ($phrase in $listed[0].without) { $text = $text.Replace($phrase, '') }
            if ($text -match "(?i)\b(run|pass|with) the game's|must pass|(tests|checks) and") { "$($file.BaseName): $text" }
        })
    Assert-True ($still.Count -eq 0) "no prompt of theirs asks for a test run $($still -join ' | ')"

    # A session whose cost is unknown is of no use to a pair, so a continuation runs it again.
    $doneFolder = Join-Path $work 'done/1'
    New-Item -ItemType Directory -Force $doneFolder | Out-Null
    $done = @(foreach ($id in $optional) { [ordered]@{ configuration = 'haiku + plugin'; profile = $id; task = 'arcade.prototype.gdscript.fix-bug'; repetition = 1; tokensTotal = 10; infrastructure = $false; spendKnown = $id -eq $optional[0] } })
    ConvertTo-Json -InputObject $done -Depth 4 | Set-Content -LiteralPath (Join-Path $doneFolder 'results.json') -Encoding utf8
    $rest = & pwsh @dry -Model haiku -ProfileId ($optional -join ',') -SkipDone (Join-Path $work 'done') 2>$null | Select-Object -Last 1 | ConvertFrom-Json
    Assert-True ($rest.skipped -eq 1 -and $rest.calls -eq 11) "a session of unknown cost runs again ($($rest.skipped) skipped, $($rest.calls) left)"

    # The workflow's own planning step: the budget is that of the whole run, and its jobs share it.
    $yaml = (Get-Content -LiteralPath (Join-Path $root '.github/workflows/token-benchmark.yml') -Raw) -replace "`r"
    $step = [regex]::Match($yaml, '(?ms)^ +id: matrix\n.*?^ +run: \|\n(?<run>(?:          [^\n]*\n|\n)+)').Groups['run'].Value -replace '(?m)^          '
    $stepFile = Join-Path $work 'plan-step.ps1'
    Set-Content -LiteralPath $stepFile -Value ("Set-Location -LiteralPath '$root'`n`$ErrorActionPreference = 'Stop'`n" + $step) -Encoding utf8
    foreach ($case in @(@('5', '2', '2.5,2.5'), @('2.6', '1', '2.6'), @('2', '1', ''))) {
        $written = Join-Path $work "output-$($case[0]).txt"
        $inputs = @{ PROGRAMME = 'staged'; CONFIGURATIONS = 'one'; MODEL = 'haiku'; PLUGIN = 'true'; TIER = ''; GENRE = 'arcade,cards,racing'; STAGE = ''; LANGUAGE = 'gdscript'; REPEAT = '1'
            PROFILES = $optional -join ','; TASKS = ''; CONTINUE_RUN = ''; BUDGET = $case[0]; SHARDS = $case[1]; GITHUB_OUTPUT = $written; GITHUB_STEP_SUMMARY = Join-Path $work 'step-summary.md' }
        $before = @{}
        foreach ($key in $inputs.Keys) { $before[$key] = [Environment]::GetEnvironmentVariable($key); [Environment]::SetEnvironmentVariable($key, $inputs[$key]) }
        try { & pwsh -NoProfile -NonInteractive -File $stepFile *> $null; $code = $LASTEXITCODE }
        finally { foreach ($key in $before.Keys) { [Environment]::SetEnvironmentVariable($key, $before[$key]) } }
        $line = if (Test-Path -LiteralPath $written) { @(Get-Content -LiteralPath $written | Where-Object { $_ -like 'matrix=*' }) | Select-Object -First 1 }
        $budgets = if ($line) { @(($line.Substring(7) | ConvertFrom-Json).include | ForEach-Object { $_.budget }) -join ',' } else { '' }
        Assert-True (($code -eq 0) -eq [bool]$case[2] -and $budgets -eq $case[2]) "a budget of $($case[0]) USD over $($case[1]) job(s) gives '$budgets' (exit $code)"
    }

    # A profile may set the kit's own variables and nothing else.
    $doc = Get-Content -LiteralPath (Join-Path $root 'benchmark/game-benchmark.json') -Raw | ConvertFrom-Json -AsHashtable
    $doc.profiles = @(@{ id = 'P'; env = @{ PATH = '/x' } })
    $spec = Join-Path $work 'spec.json'
    $doc | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $spec -Encoding utf8
    $out = (& pwsh -NoProfile -NonInteractive -File $bench -SpecPath $spec -DryRun 2>&1) -join "`n"
    Assert-True ($LASTEXITCODE -ne 0 -and (Get-PlainError $out) -match 'only HYPERDOT_ variables') 'a profile that sets PATH is refused'

    # The runner, with the real hook.
    if (-not $env:GODOT_BIN -or -not (Test-Path -LiteralPath $env:GODOT_BIN)) {
        & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') setup -Json -Quiet -Project (Join-Path $root 'examples/gdscript') *> $null
        $env:GODOT_BIN = @(Get-ChildItem -LiteralPath $(if ($env:GODOT_TOOLS_DIR) { $env:GODOT_TOOLS_DIR } else { Join-Path $HOME '.hyperdot' }) -Recurse -File |
            Where-Object { $_.Name -match '^Godot_v[\d.]+-stable(_mono)?_(linux\.x86_64|win64_console\.exe)$' } | Sort-Object { $_.Name -match '_mono' } | ForEach-Object FullName) | Select-Object -First 1
    }
    $fake = Join-Path $work 'fake-claude.ps1'
    Set-Content -LiteralPath $fake -Encoding utf8 -Value @'
if ($args -contains '--version') { '9.9.9 (Claude Code)'; exit 0 }
[void][Console]::In.ReadToEnd()
$plugin = $args[[Array]::IndexOf($args, '--plugin-dir') + 1]
$file = Join-Path $PWD 'score.gd'
$began = Test-Path -LiteralPath '.godot/hyperdot-history.jsonl'
[IO.File]::WriteAllText($file, [IO.File]::ReadAllText($file).Replace('combo / 6', 'combo / 5'))
function Invoke-Hook([bool]$Again) {
    $said = @{ cwd = "$PWD"; stop_hook_active = $Again; permission_mode = 'default'; session_id = 's' } | ConvertTo-Json -Compress -Depth 3 |
        & pwsh -NoProfile -NonInteractive -File (Join-Path $plugin 'hooks/stop-gate.ps1') 2>$null
    return "$said"
}
$first = Invoke-Hook $false
$blocked = $first -match '"decision"\s*:\s*"block"'
if ($blocked) {
    & pwsh -NoProfile -NonInteractive -File (Join-Path $plugin 'ci/godot/hyperdot.ps1') test -Json -Quiet *> $null
    [void](Invoke-Hook $true)
}
[ordered]@{ began = $began; stopRun = "$env:HYPERDOT_STOP_RUN"; blocked = $blocked; said = $first } | ConvertTo-Json -Compress -Depth 3 | Add-Content -LiteralPath $env:FAKE_LOG
[ordered]@{ type = 'result'; subtype = 'success'; is_error = $false; result = 'Fixed.'; num_turns = $(if ($blocked) { 6 } else { 4 }); total_cost_usd = $(if ($blocked) { 0.02 } else { 0.01 })
    usage = @{ input_tokens = 3; cache_read_input_tokens = 5000; output_tokens = 40 } } | ConvertTo-Json -Compress -Depth 4
'@
    $programmeProfiles = @((Get-Content -LiteralPath $programme -Raw | ConvertFrom-Json -AsHashtable).profiles | Where-Object { $_['optional'] })
    $doc.profiles = $programmeProfiles
    $doc | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $spec -Encoding utf8
    $env:FAKE_LOG = Join-Path $work 'fake.jsonl'
    # What this machine has set must not reach the profile that leaves it alone.
    $env:HYPERDOT_STOP_RUN = 'off'
    $out = @(& pwsh -NoProfile -NonInteractive -File $bench -SpecPath $spec -Claude $fake -OutputDir (Join-Path $work 'runs') -ProfileId ($optional -join ',') -TaskId GAME-FIX-001 -Repeat 1 -Plugin 2>&1)
    $code = $LASTEXITCODE
    $results = @(Get-ChildItem -LiteralPath (Join-Path $work 'runs') -Filter results.json -Recurse -ErrorAction SilentlyContinue)
    $rows = @(if ($results.Count) { Get-Content -LiteralPath $results[0].FullName -Raw | ConvertFrom-Json })
    $said = @(if (Test-Path -LiteralPath $env:FAKE_LOG) { Get-Content -LiteralPath $env:FAKE_LOG })
    Assert-True ($code -eq 0 -and $rows.Count -eq 2 -and @($rows | Where-Object success).Count -eq 2) "both sessions run and their work passes (exit $code): $(if ($rows.Count -ne 2) { $out -join "`n" })$($rows.reasons)"
    $asks = @($rows | Where-Object profile -EQ $optional[0]); $runs = @($rows | Where-Object profile -EQ $optional[1])
    Assert-True ($asks.Count -eq 1 -and $asks[0].hookTestRuns -eq 0 -and $asks[0].sessionTestRuns -eq 1) "with the hook's runs off Claude ran the tests, once: $($asks | ConvertTo-Json -Compress -Depth 3)"
    Assert-True ($runs.Count -eq 1 -and $runs[0].hookTestRuns -eq 1 -and $runs[0].sessionTestRuns -eq 0) "with them on the hook did, once: $($runs | ConvertTo-Json -Compress -Depth 3) $($said -join "`n")"
    $log = @($said | ConvertFrom-Json)
    Assert-True (@($log | Where-Object began).Count -eq 2) 'both start with a passing run on record'
    Assert-True ((@($log.stopRun | Sort-Object) -join ',') -eq ',off') "only the first has the hook's runs off"
} finally {
    foreach ($name in $names) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed" -ForegroundColor Red; exit 1 }
Write-Host 'Profile comparison self-test passed'
exit 0
