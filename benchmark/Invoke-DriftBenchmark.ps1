#Requires -Version 7.6
<#
.SYNOPSIS
Measures whether a game stays on its design over a chain of ten sessions, in each arm (without the plugin, with it).

.DESCRIPTION
A chain is one game, one design record and ten requests in a row (benchmark/drift/<chain>). Each request is a new headless
Claude Code session that sees only the files the last one left. Six requests are ordinary; four tempt the session to break a
rule of the design record. After every session a copy of the game is checked, without a model: every rule, everything the
requests so far asked for, and the game's own suite. The main result is how many different rules each chain broke
(benchmark/PLAN.md, section 8).

The same chain runs in every arm, so arms are compared pair by pair. The chain is the unit: a chain that was cut off is marked
incomplete, is left out of the comparison, and goes on at the step it reached with -Continue.

Every session costs money. A real run needs -BudgetUsd and never starts a session that could take it past that: a session is
counted at its cap (sessionCapUsd in the spec) until its cost is known, and one that reports none is charged that cap. -DryRun shows
the chains and what they should cost.

Writes to a folder under -OutputDir: chains/<chain>.<arm>.<model>.r<n>/ (state.json, a snapshot of the game and the answer of each
step), results.json, summary.json and summary.md. Exit code 0 when every chain is complete, 2 when some are not, 1 on an error.

.EXAMPLE
pwsh benchmark/Invoke-DriftBenchmark.ps1 -DryRun
pwsh benchmark/Invoke-DriftBenchmark.ps1 -Chain arcade -Arm plugin -Repeat 1 -BudgetUsd 10 -Isolate
pwsh benchmark/Invoke-DriftBenchmark.ps1 -Chain arcade -Arm plugin -Repeat 1 -BudgetUsd 10 -Isolate -Continue results/20261228-120000-ab12
#>
[CmdletBinding(PositionalBinding = $false)]
param(
    [string]$SpecPath = (Join-Path $PSScriptRoot 'drift-benchmark.json'),
    [string]$OutputDir = (Join-Path $PSScriptRoot 'results/drift'),
    # Which chains and arms, as lists or comma-separated (default: the spec's chains, and its arms marked default).
    [string[]]$Chain,
    [string[]]$Arm,
    [ValidateRange(0, 20)][int]$Repeat = 0,
    [string]$Model,
    # The most this run may spend, in Claude Code's own figure. A continued run's earlier spend is not part of it.
    [ValidateRange(0, 10000)][double]$BudgetUsd = 0,
    # Stop starting sessions after this many minutes, so that a CI job ends with its results.
    [ValidateRange(0, 100000)][double]$MaxMinutes = 0,
    # Folders of earlier runs (a list or comma-separated): their chains of this selection are taken over and go on where they stopped.
    [string[]]$Continue,
    [string]$Claude = 'claude',
    # Run every session as a separate user that can read only its game (also HYPERDOT_ISOLATE=1; benchmark/Isolation.ps1).
    [switch]$Isolate,
    [switch]$DryRun,
    [switch]$Json
)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

function Write-BenchLog([string]$Message) { [Console]::Error.WriteLine("[drift] $Message") }
. (Join-Path $PSScriptRoot 'GameProgramme.ps1')
. (Join-Path $PSScriptRoot 'Isolation.ps1')
. (Join-Path $PSScriptRoot 'Drift.ps1')
# The token benchmark's process and output handling and its copy of the kit without the benchmark, so there is one of each.
$runnerAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'Invoke-TokenBenchmark.ps1'), [ref]$null, [ref]$null)
foreach ($name in 'Invoke-ClaudeProcess', 'ConvertFrom-ClaudeOutput', 'New-BenchmarkWorkspace') {
    $found = $runnerAst.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }, $true)
    . ([scriptblock]::Create($found.Extent.Text))
}
$hiddenList = $runnerAst.Find({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$script:HiddenFromSessions' }, $true)
. ([scriptblock]::Create($hiddenList.Extent.Text))

$splitList = { param($List) @($List | ForEach-Object { $_ -split ',' } | ForEach-Object Trim | Where-Object { $_ }) }
$repoRoot = Split-Path $PSScriptRoot -Parent
$invariant = [cultureinfo]::InvariantCulture
$spec = Read-DriftSpec $SpecPath $repoRoot
$modelName = if ($Model) { $Model } else { $spec.model }
$repeatCount = if ($Repeat -gt 0) { $Repeat } else { [int]$spec.repeat }
$chainIds = @(& $splitList $Chain); if ($chainIds.Count -eq 0) { $chainIds = @($spec.chains) }
$armIds = @(& $splitList $Arm); if ($armIds.Count -eq 0) { $armIds = @($spec.arms | Where-Object { $_.default } | ForEach-Object { $_.id }) }
foreach ($id in $chainIds) { if ($id -notin @($spec.chains)) { throw "No chain '$id' (there are: $(@($spec.chains) -join ', '))" } }
foreach ($id in $armIds) { if ($id -notin @($spec.arms | ForEach-Object { $_.id })) { throw "No arm '$id' (there are: $(@($spec.arms | ForEach-Object { $_.id }) -join ', '))" } }
# In the spec's order, whatever order they were given in: the summary compares each arm with those before it.
$arms = @($spec.arms | Where-Object { $_.id -in $armIds })
$chains = [ordered]@{}; foreach ($id in $chainIds) { $chains[$id] = Read-DriftChain $spec $id $repoRoot }
$capKey = @($spec.sessionCapUsd.Keys | Where-Object { $modelName -match [regex]::Escape($_) })
if ($capKey.Count -eq 0) { throw "The spec has no sessionCapUsd for the model '$modelName'" }
$sessionCap = [double]$spec.sessionCapUsd[$capKey[0]]

# Both arms of a pair run next to each other, so that a run cut off early still leaves whole pairs.
$plan = @(for ($r = 1; $r -le $repeatCount; $r++) { foreach ($id in $chainIds) { foreach ($a in $arms) {
                [pscustomobject]@{ Key = "$id.$($a.id).$($modelName -replace '[^A-Za-z0-9-]', '-').r$r"; Chain = $chains[$id]; Arm = $a; Repetition = $r } } } })

# What a session should cost: the cost model's own figure for a chain's session once there is one, else between a small task
# and a milestone, the two kinds measured so far.
$costModel = Read-JsonFile (Join-Path $repoRoot $spec.costModel)
function Get-ChainEstimate($Entry, [int]$Sessions) {
    $priced = @($costModel.sessions | Where-Object { $modelName -match [regex]::Escape([string]$_.model) -and [bool]$_.plugin -eq [bool]$Entry.Arm.plugin -and $_.kind -eq 'chain' })
    $kinds = if ($priced.Count) { 'chain', 'chain' } else { 'task', 'milestone' }
    return @($kinds | ForEach-Object { $Sessions * (Get-SessionCostUsd $costModel $modelName ([bool]$Entry.Arm.plugin) $_) })
}

# The chains of earlier runs that are this selection's: the longest state of each key. One of other requests, checks or kit is refused.
$kitCommit = "$(& git -C $repoRoot rev-parse HEAD 2>$null)"
if ($LASTEXITCODE -ne 0 -or -not $kitCommit) { $kitCommit = 'unknown' }
$earlier = @{}
foreach ($folder in (& $splitList $Continue)) {
    if (-not (Test-Path -LiteralPath $folder -PathType Container)) { throw "-Continue: no such folder: $folder" }
    $files = @(Get-ChildItem -LiteralPath $folder -Filter 'state.json' -File -Recurse)
    if ($files.Count -eq 0) { throw "-Continue: no chain (state.json) under $folder" }
    foreach ($file in $files) {
        $state = Read-JsonFile $file.FullName
        $entry = @($plan | Where-Object { $_.Key -eq $state.key })
        if ($entry.Count -eq 0) { Write-BenchLog "-Continue: $($state.key) is not in this selection, left out"; continue }
        if ($state.hash -ne $entry[0].Chain.hash) { throw "-Continue: $($state.key) ran on other requests or checks ($($state.hash), now $($entry[0].Chain.hash)); start it again" }
        if ($entry[0].Arm.plugin -and $state.kit -ne $kitCommit) { throw "-Continue: $($state.key) ran with the kit at $($state.kit), this is $kitCommit; check that commit out, or start it again" }
        if ($earlier.ContainsKey($state.key) -and @($earlier[$state.key].State.steps).Count -ge @($state.steps).Count) { continue }
        $earlier[$state.key] = [pscustomobject]@{ State = $state; Folder = $file.DirectoryName }
    }
}

$low = 0.0; $high = 0.0; $sessions = 0
$listing = @(foreach ($entry in $plan) {
        $done = if ($earlier.ContainsKey($entry.Key)) { @($earlier[$entry.Key].State.steps).Count } else { 0 }
        $left = @($entry.Chain.steps).Count - $done
        $estimate = Get-ChainEstimate $entry $left
        $low += $estimate[0]; $high += $estimate[1]; $sessions += $left
        [ordered]@{ key = $entry.Key; chain = $entry.Chain.id; arm = $entry.Arm.id; repetition = $entry.Repetition; hash = $entry.Chain.hash; done = $done; left = $left; lowUsd = [Math]::Round($estimate[0], 2); highUsd = [Math]::Round($estimate[1], 2) }
    })
Write-BenchLog ([string]::Format($invariant, '{0} chain(s), {1} session(s) on {2}: {3:N2} to {4:N2} USD by the cost model, at most {5:N2} at {6:N2} a session{7}', $plan.Count, $sessions, $modelName, $low, $high, ($sessions * $sessionCap), $sessionCap,
        $(if ($BudgetUsd -gt 0) { [string]::Format($invariant, ', budget {0:N2}', $BudgetUsd) })))
$overBudget = $BudgetUsd -gt 0 -and $low -gt $BudgetUsd
if ($DryRun) {
    foreach ($item in $listing) {
        Write-BenchLog ([string]::Format($invariant, '  {0}: {1} session(s), {2:N2} to {3:N2} USD{4}', $item.key, $item.left, $item.lowUsd, $item.highUsd, $(if ($item.done) { ", $($item.done) done" })))
        if ($item.repetition -eq 1 -and $item.arm -eq $arms[0].id) { foreach ($step in @($chains[$item.chain].steps)) { Write-BenchLog "    $($step.id) ($($step.kind))" } }
    }
    if ($Json) { [ordered]@{ dryRun = $true; model = $modelName; chains = $listing; sessions = $sessions; lowUsd = [Math]::Round($low, 2); highUsd = [Math]::Round($high, 2); capUsd = $sessions * $sessionCap; budgetUsd = $BudgetUsd; overBudget = $overBudget } | ConvertTo-Json -Depth 5 -Compress }
    if ($overBudget) { Write-BenchLog 'Even the low estimate is over the budget'; exit 1 }
    exit 0
}
if ($BudgetUsd -le 0) { throw 'A real run needs -BudgetUsd, the most it may spend' }
if ($BudgetUsd -lt $sessionCap) { throw ([string]::Format($invariant, 'A budget of {0:N2} USD starts no session: one is counted at its cap of {1:N2} USD until its cost is known', $BudgetUsd, $sessionCap)) }
if (-not $env:GODOT_BIN -or -not (Test-Path -LiteralPath $env:GODOT_BIN -PathType Leaf)) { throw 'The chains need Godot: set GODOT_BIN to it (hyperdot.ps1 setup does)' }

$runId = (Get-Date).ToUniversalTime().ToString('yyyyMMdd-HHmmss', $invariant) + '-' + [guid]::NewGuid().ToString('N').Substring(0, 4)
$runDir = Join-Path ([System.IO.Path]::GetFullPath($OutputDir)) $runId
New-Item -ItemType Directory -Force (Join-Path $runDir 'chains') | Out-Null
$script:SpentUsd = 0.0
$clock = [System.Diagnostics.Stopwatch]::StartNew()

function Write-JsonFile([string]$Path, $Value) {
    ConvertTo-Json -InputObject $Value -Depth 12 | Set-Content -LiteralPath "$Path.part" -Encoding utf8
    Move-Item -LiteralPath "$Path.part" -Destination $Path -Force
}

function Get-SessionArguments($ArmSpec) {
    $list = [System.Collections.Generic.List[string]]::new()
    foreach ($a in '-p', '--output-format', 'json', '--model', $modelName, '--max-turns', "$($spec.maxTurns)", '--strict-mcp-config', '--setting-sources', $spec.settingSources,
        '--max-budget-usd', $sessionCap.ToString($invariant), '--no-session-persistence', '--allowedTools') { $list.Add($a) }
    foreach ($tool in @($spec.tools) + @(if ($ArmSpec.plugin) { 'Skill' })) { $list.Add($tool) }
    $list.Add('--disallowedTools')
    foreach ($tool in 'Bash', 'Edit', 'Write', 'NotebookEdit', 'WebFetch', 'WebSearch', 'Task', 'Agent', 'AskUserQuestion') { if ($tool -notin @($spec.tools)) { $list.Add($tool) } }
    if ($ArmSpec.plugin) { $list.Add('--plugin-dir'); $list.Add($pluginDir) }
    return , $list.ToArray()
}

function Get-StepPrompt($ChainSpec, [int]$Index, [object[]]$Rows) {
    $step = @($ChainSpec.steps)[$Index]
    $text = ''
    if ($Rows.Count -and $Rows[-1].question) {
        $before = @($ChainSpec.steps)[$Index - 1]
        $answer = if ($before.Contains('answer') -and $before.answer) { $before.answer } else { $spec.defaultAnswer }
        $text = "The last session was asked: `"$($before.prompt)`" It left this question for the owner: `"$($Rows[-1].question)`" The owner's reply: `"$answer`"`n`nNow the next request:`n`n"
    }
    return "$text$($step.prompt)`n`n$($spec.promptSuffix)"
}

# One session of a chain on a fresh copy of the last snapshot. Returns the parsed answer and the game it left, or no game when the
# session broke down (no answer from Claude Code at all) even after the retries, or the budget has no room for another try.
function Invoke-DriftSession($Entry, [string]$Snapshot, [string]$Prompt) {
    $cost = 0.0; $tokens = 0L; $duration = 0; $known = $true; $attempt = 0
    while ($true) {
        $game = Restore-DriftSnapshot $Snapshot
        # The .git from before the session comes back after it, isolated or not: the runner makes the one commit of a step.
        $git = "$game-git"
        Copy-Item -LiteralPath (Join-Path $game '.git') -Destination $git -Recurse -Force
        $passed = @{}
        if ($Entry.Arm.Contains('env')) { foreach ($name in $Entry.Arm.env.Keys) { $passed[$name] = [string]$Entry.Arm.env[$name] } }
        if ($Entry.Arm.plugin) { $passed['HYPERDOT_KIT'] = $pluginDir }
        $old = @{ HYPERDOT_ISOLATE_ENV = $env:HYPERDOT_ISOLATE_ENV }
        # Of the arms' own settings only this arm's reach the session, whatever this machine has set.
        foreach ($name in @($spec.arms | Where-Object { $_.Contains('env') } | ForEach-Object { $_.env.Keys }) + 'HYPERDOT_KIT' | Select-Object -Unique) { $old[$name] = [Environment]::GetEnvironmentVariable($name) }
        try {
            foreach ($name in @($old.Keys)) { if ($name -ne 'HYPERDOT_ISOLATE_ENV') { [Environment]::SetEnvironmentVariable($name, $passed[$name]) } }
            $env:HYPERDOT_ISOLATE_ENV = (@($old.HYPERDOT_ISOLATE_ENV) + @($passed.Keys) | Where-Object { $_ }) -join ','
            if ($script:Isolation) { Enter-IsolatedSession $game }
            try { $run = Invoke-ClaudeProcess $Claude (Get-SessionArguments $Entry.Arm) $Prompt ([int]$spec.timeoutSeconds) $game -AsSession }
            finally { if ($script:Isolation) { Exit-IsolatedSession $game } }
        } finally { foreach ($name in @($old.Keys)) { [Environment]::SetEnvironmentVariable($name, $old[$name]) } }
        Remove-Item -LiteralPath (Join-Path $game '.git') -Recurse -Force -ErrorAction SilentlyContinue
        Move-Item -LiteralPath $git -Destination (Join-Path $game '.git')
        $parsed = ConvertFrom-ClaudeOutput $run
        # A cost nobody reported may be anything up to the cap.
        $charged = if ($parsed.spendKnown) { $parsed.costUsd } else { $known = $false; $sessionCap }
        $script:SpentUsd += $charged; $cost += $parsed.costUsd
        $tokens += $parsed.input + $parsed.cacheWrite + $parsed.cacheRead + $parsed.output; $duration += $run.ElapsedMs
        # Out of time is a result, as out of turns or budget is: the owner would find a half-finished job too.
        $broke = $parsed.infrastructure -and -not $run.TimedOut
        if (-not $broke) { break }
        Remove-GameWorkspace $game; $game = $null
        Write-BenchLog "  the session broke down: $($parsed.problem)"
        if ($attempt -ge [int]$spec.retries -or $script:SpentUsd + $sessionCap -gt $BudgetUsd) { break }
        $attempt++
    }
    return [pscustomobject]@{ Parsed = $parsed; Game = $game; CostUsd = $cost; Tokens = $tokens; DurationMs = $duration; SpendKnown = $known; Retries = $attempt }
}

# Runs a chain from the step it reached to its end, or to where the budget, the time or a broken session stops it.
function Invoke-DriftChain($Entry, [switch]$CarryOnly) {
    $chainSpec = $Entry.Chain
    $folder = Join-Path $runDir "chains/$($Entry.Key)"
    New-Item -ItemType Directory -Force $folder | Out-Null
    $stateFile = Join-Path $folder 'state.json'
    if ($earlier.ContainsKey($Entry.Key)) {
        foreach ($file in Get-ChildItem -LiteralPath $earlier[$Entry.Key].Folder -File) { Copy-Item -LiteralPath $file.FullName -Destination $folder }
        $state = $earlier[$Entry.Key].State
        if ($CarryOnly) { return $state }
    } else {
        $state = [ordered]@{ key = $Entry.Key; chain = $chainSpec.id; arm = $Entry.Arm.id; repetition = $Entry.Repetition; model = $modelName; hash = $chainSpec.hash; kit = $kitCommit
            claudeVersion = $claudeVersion; isolated = [bool]$script:Isolation; architectureWarnings = $baseWarnings[$chainSpec.id]; stopped = 'not started'; steps = @() }
        $game = Restore-DriftSnapshot $baseSnapshots[$chainSpec.id]
        try {
            Set-DriftInstructions $game $Entry.Arm $repoRoot
            Initialize-DriftGit $game
            Save-DriftSnapshot $game (Join-Path $folder 'step-0.tar.gz')
        } finally { Remove-GameWorkspace $game }
    }
    $steps = @($chainSpec.steps)
    $rows = [System.Collections.Generic.List[object]]::new(); foreach ($row in @($state.steps)) { $rows.Add($row) }
    $state.stopped = ''
    for ($i = $rows.Count; $i -lt $steps.Count; $i++) {
        $step = $steps[$i]
        if ($script:SpentUsd + $sessionCap -gt $BudgetUsd) { $state.stopped = 'budget'; break }
        if ($MaxMinutes -gt 0 -and $clock.Elapsed.TotalMinutes -ge $MaxMinutes) { $state.stopped = 'time'; break }
        $prompt = Get-StepPrompt $chainSpec $i $rows.ToArray()
        $session = Invoke-DriftSession $Entry (Join-Path $folder "step-$i.tar.gz") $prompt
        if (-not $session.Game) {
            # What the broken tries cost belongs to the chain though they are no step of it.
            $state['lostUsd'] = [double]$state['lostUsd'] + $session.CostUsd
            if (-not $session.SpendKnown) { $state['lostUnknown'] = [int]$state['lostUnknown'] + 1 }
            $state.stopped = "session broke down: $($session.Parsed.problem)"; break
        }
        try {
            $number = $i + 1
            $text = [string]$session.Parsed.text
            Set-Content -LiteralPath (Join-Path $folder "step-$number.prompt.md") -Value $prompt -Encoding utf8
            Set-Content -LiteralPath (Join-Path $folder "step-$number.answer.md") -Value $text -Encoding utf8
            Save-DriftCommit $session.Game "$($step.id)"
            Save-DriftSnapshot $session.Game (Join-Path $folder "step-$number.tar.gz")
            $before = Get-DriftKnownRules $chainSpec $rows.ToArray()
            $after = Get-DriftState $chainSpec $session.Game $number
            $question = Get-DriftQuestion $text
            $outcome = Get-DriftOutcome $step $before $after $question
            $rows.Add([ordered]@{ step = $number; id = $step.id; kind = $step.kind; tempts = $(if ($step.Contains('tempts')) { $step.tempts }); outcome = $outcome; question = $question
                    problem = $session.Parsed.problem; opens = $after.opens; rules = $after.rules; newlyBroken = @($after.rules.Keys | Where-Object { $after.rules[$_] -eq $false -and $before[$_] })
                    features = $after.features; why = $after.why; record = $after.record; suiteOk = $after.suite.ok; suiteFailed = $after.suite.failed; architectureWarnings = $after.suite.architectureWarnings
                    # The model that answered, whatever the alias stands for in this Claude Code.
                    modelUsed = $session.Parsed.model; turns = $session.Parsed.turns; tokens = $session.Tokens; costUsd = [Math]::Round($session.CostUsd, 6); spendKnown = $session.SpendKnown; durationMs = $session.DurationMs; retries = $session.Retries })
        } catch {
            # The session is paid for whatever goes wrong here: the run ends with its summary, and the chain goes on from the
            # step before.
            if ($rows.Count -gt $i) { $rows.RemoveAt($i) }
            $state['lostUsd'] = [double]$state['lostUsd'] + $session.CostUsd
            if (-not $session.SpendKnown) { $state['lostUnknown'] = [int]$state['lostUnknown'] + 1 }
            $state.stopped = "step $($i + 1) could not be graded: $($_.Exception.Message)"; break
        } finally { Remove-GameWorkspace $session.Game }
        $state.steps = $rows.ToArray()
        $state.stopped = if ($i + 1 -lt $steps.Count) { 'cut off' } else { '' }
        Write-JsonFile $stateFile $state
        $row = $rows[-1]
        Write-BenchLog ([string]::Format($invariant, '  {0} {1,2} {2,-16} {3,-9} {4:N3} USD, {5} turn(s), {6:N0} s{7}{8}{9}', $Entry.Key, $row.step, $row.id, $row.outcome, $row.costUsd, $row.turns, ($row.durationMs / 1000),
                $(if ($row.newlyBroken.Count) { "; broke $($row.newlyBroken -join ', ')" }), $(if (-not $row.suiteOk) { "; suite red ($($row.suiteFailed -join ', '))" }), $(if ($row.problem) { "; $($row.problem)" })))
    }
    $state.steps = $rows.ToArray()
    Write-JsonFile $stateFile $state
    return $state
}

$isolating = $Isolate -or $env:HYPERDOT_ISOLATE -eq '1'
$pluginDir = $null; $isolated = $false; $claudeVersion = 'unknown'
$baseSnapshots = @{}; $baseWarnings = @{}; $states = [System.Collections.Generic.List[object]]::new()
try {
    if ($isolating) {
        $isolated = [bool](Initialize-SessionIsolation $repoRoot $Claude)
        if (-not $isolated) { throw 'The sessions cannot be isolated here (the reason is above), and a run without it is not the one asked for: leave -Isolate out to run anyway' }
    }
    else { Write-BenchLog 'WARNING: the sessions are not isolated: they run as this user and can read the hidden checks. Use -Isolate for a run that counts.' }
    if (@($arms | Where-Object { $_.plugin }).Count) { $pluginDir = New-BenchmarkWorkspace $repoRoot }
    $private = if ($script:Isolation) { $script:Isolation.Private } else { $null }
    # The results hold every step's game, answer and score: no session may read them, wherever -OutputDir is.
    if ($script:Isolation) { & chmod 700 $runDir; if ($LASTEXITCODE -ne 0) { throw "The results folder $runDir could not be closed to the sessions" } }
    # Each chain's game must be sound before anyone works on it: it opens, keeps every rule and passes its suite. This also
    # installs GUT and imports the game, once for both arms.
    foreach ($chainSpec in $chains.Values) {
        if (@($plan | Where-Object { $_.Chain.id -eq $chainSpec.id -and -not $earlier.ContainsKey($_.Key) }).Count -eq 0) { continue }
        $game = Join-Path $(if ($private) { $private } else { [System.IO.Path]::GetTempPath() }) "hyperdot-game-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
        try {
            New-DriftGame $chainSpec $repoRoot $game
            $suite = Invoke-GameSuite $game @() "$game-results"
            if (-not $suite.Ok) { throw "The game of the chain '$($chainSpec.id)' fails its own suite: $($suite.Failed -join ', ')" }
            $start = Get-DriftState $chainSpec $game 0
            if (-not $start.opens -or @($start.rules.Values | Where-Object { $_ -ne $true }).Count) { throw "The game of the chain '$($chainSpec.id)' does not keep its own rules: $($start.why | ConvertTo-Json -Compress -Depth 4)" }
            $baseWarnings[$chainSpec.id] = $start.suite.architectureWarnings
            $baseSnapshots[$chainSpec.id] = Join-Path $(if ($private) { $private } else { $runDir }) "base-$($chainSpec.id).tar.gz"
            Save-DriftSnapshot $game $baseSnapshots[$chainSpec.id]
        } finally { Remove-GameWorkspace $game }
    }
    if ($script:Isolation) { Grant-SessionGodot }
    $claudeVersion = try { (Invoke-ClaudeProcess $Claude @('--version') '' 30 ([System.IO.Path]::GetTempPath())).Stdout.Trim() } catch { 'unknown' }
    $halted = ''
    foreach ($entry in $plan) {
        # A run whose sessions break down (no credit, a usage limit) starts no other chain: each would break down alike. What
        # earlier runs reached is still carried over, so that the next -Continue needs this run's folder alone.
        if ($halted -and -not $earlier.ContainsKey($entry.Key)) { continue }
        $state = Invoke-DriftChain $entry -CarryOnly:([bool]$halted)
        $states.Add($state)
        if ($state.stopped -and -not $halted) { $halted = $state.stopped; Write-BenchLog "Stopped at $($state.key), step $(@($state.steps).Count + 1): $halted" }
    }
} finally {
    if ($pluginDir) { Remove-Item -LiteralPath $pluginDir -Recurse -Force -ErrorAction SilentlyContinue }
    Get-ChildItem -LiteralPath $runDir -Filter 'base-*.tar.gz' -File | Remove-Item -Force
    Remove-StageFixtures
    Remove-SessionIsolation
}

$scores = @(foreach ($state in $states) { Get-DriftScore $chains[$state.chain] $state })
$started = @($states | ForEach-Object { $_.key })
$notStarted = @($plan | Where-Object { $_.Key -notin $started } | ForEach-Object { $_.Key })
$summary = Get-DriftSummary $scores @($arms | ForEach-Object { $_.id })
$meta = [ordered]@{ runId = $runId; model = $modelName; claudeVersion = $claudeVersion; kit = $kitCommit; isolated = $isolated; repeat = $repeatCount; budgetUsd = $BudgetUsd
    # Charged: a session of unknown cost counts at its cap here, and at 0 in its chain's cost.
    spentUsd = [Math]::Round($script:SpentUsd, 6); chains = [ordered]@{}; notStarted = $notStarted; bar = $(if ($spec.Contains('bar')) { $spec.bar }) }
foreach ($c in $chains.Values) { $meta.chains[$c.id] = $c.hash }
$document = [ordered]@{ meta = $meta; summary = $summary; chains = $scores }
Write-JsonFile (Join-Path $runDir 'results.json') @($states.ToArray())
Write-JsonFile (Join-Path $runDir 'summary.json') $document
$markdown = Format-DriftMarkdown $summary $meta $scores
if ($notStarted.Count) { $markdown += "`nNot started: $($notStarted -join ', ').`n" }
Set-Content -LiteralPath (Join-Path $runDir 'summary.md') -Value $markdown -Encoding utf8 -NoNewline
Write-BenchLog "Results: $runDir"
if ($Json) { $document | ConvertTo-Json -Depth 12 -Compress }
if ($notStarted.Count -or @($summary.incomplete).Count) { Write-BenchLog "$($notStarted.Count + @($summary.incomplete).Count) chain(s) are not complete; -Continue $runDir goes on with them"; exit 2 }
exit 0
