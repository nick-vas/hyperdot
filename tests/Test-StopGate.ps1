#!/usr/bin/env pwsh
# Self-test of the plugin's Stop hook (hooks/stop-gate.ps1) with crafted hook input and run history in temporary git
# copies of examples/gdscript. Only a passing full test run lets changed code through: not `-Runners none`, `-Runners
# validate` or a `-Filter` run. Changes count when a script was deleted, when they were committed after the run, when
# Claude works in a folder below the project, when a name is not ASCII, and for data files (.json); empty hook input
# still gates. A run tests the files as they were when it started, so an edit made while it ran is not covered; a run that
# left detected runners out (`-Runners gut`) is no full run; every project below the working folder is gated; when the time
# budget runs out the hook blocks once per session, and a hook that breaks says so. A `-Runners content` run covers changes to scenes and resources that add no behaviour, and only those: not
# scripts, embedded scripts, autoloads (by path or uid), scripted resources, changed signal connections or node scripts, nor
# method tracks, nor wiring removed since the tested tree or committed when no full run is on record, whatever the user's
# diff settings; a file copied in with an old date is still a change. A reply that presents pictures the godot-verifier
# did not pass (FAIL, DON'T SHOW or NOT RUN, the newest verdict) is blocked once, unless it opens with the verdict; older pictures, earlier
# turns and replies without a picture are not. Needs git, not Godot.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$hook = Join-Path $root 'hooks/stop-gate.ps1'
$example = Join-Path $root 'examples/gdscript'
$temp = Join-Path ([System.IO.Path]::GetTempPath()) "stop-gate-$PID"
$failures = @()
. (Join-Path $root 'ci/godot/lib/WorkingTree.ps1')
$env:HYPERDOT_STOP_GATE = $null
$env:HYPERDOT_STOP_RUN = 'off'   # what the hook asks Claude for; its own run is Test-StopRun.ps1's

# A committed copy of the example; -NoTests leaves out its GUT tests and flows, so it has no test runner of its own.
function New-Game([string]$Name, [switch]$NoTests) {
    $game = Join-Path $temp $Name
    New-Item -ItemType Directory -Force $game | Out-Null
    foreach ($item in Get-ChildItem -LiteralPath $example -Force | Where-Object { $_.Name -notin '.godot', 'addons', 'test-results' }) {
        if ($NoTests -and $item.Name -eq 'test') { continue }
        Copy-Item -LiteralPath $item.FullName -Destination $game -Recurse
    }
    & git -C $game init -q
    & git -C $game -c user.name=ci -c user.email=ci@example.com add -A
    & git -C $game -c user.name=ci -c user.email=ci@example.com commit -qm base
    return $game
}

function Get-Commit([string]$Game) { return "$(@(& git -C $Game rev-parse --short HEAD)[0])".Trim() }

# One passing test line as the kit writes it; -NoScope is a run that reached no runner (`-Runners none`), -Missing the detected
# runners an explicit -Runners left out (without any, and without -Filter or -Content, the run is a full one), -Started when
# the run began (default: $Time).
function Add-TestRun([string]$Game, [datetime]$Time, [string[]]$Runners = @('architecture', 'flows', 'gut', 'smoke', 'validate'),
    [string]$Filter = '', [switch]$NoScope, [bool]$Ok = $true, [string]$Tree = '', [switch]$Content,
    [string[]]$Missing = @(), [datetime]$Started = $Time) {
    $line = [ordered]@{ time = $Time.ToUniversalTime().ToString('o'); started = $Started.ToUniversalTime().ToString('o'); command = 'test'; ok = $Ok; code = $(if ($Ok) { '' } else { 'tests-failed' }); seconds = 1 }
    if (-not $NoScope) {
        $line.failedRunners = @(); $line.scope = [ordered]@{ runners = @($Runners | Sort-Object); filter = $Filter }
        if ($Content) { $line.scope.content = $true }
        elseif ($Missing.Count) { $line.scope.missing = $Missing }
        elseif (-not $Filter) { $line.scope.full = $true }
        $line.failures = @(); $line.failuresTruncated = $false
    }
    $line.commit = Get-Commit $Game
    if ($Tree) { $line.tree = $Tree }
    $line.errorKeys = @()
    $file = Join-Path $Game '.godot/hyperdot-history.jsonl'
    New-Item -ItemType Directory -Force (Split-Path $file) | Out-Null
    Add-Content -LiteralPath $file -Value ($line | ConvertTo-Json -Compress -Depth 4)
}

# The hook's decision: 'block' or 'allow', and its reason. -Transcript names the session's transcript in the hook input.
function Invoke-Gate([string]$Cwd, [string]$Transcript, [switch]$Empty, [string]$Session, [switch]$Again) {
    Push-Location $Cwd
    try {
        $hookInput = [ordered]@{ cwd = $Cwd -replace '\\', '/'; stop_hook_active = [bool]$Again }
        if ($Session) { $hookInput.session_id = $Session }
        if ($Transcript) { $hookInput.transcript_path = $Transcript }
        $out = if ($Empty) { @() | pwsh -NoProfile -NonInteractive -File $hook }
        else { $hookInput | ConvertTo-Json -Compress -Depth 4 | pwsh -NoProfile -NonInteractive -File $hook }
    } finally { Pop-Location }
    $text = (@($out) -join "`n").Trim()
    if (-not $text) { return [pscustomobject]@{ Decision = 'allow'; Reason = ''; Message = '' } }
    $doc = $text | ConvertFrom-Json
    if ($doc.PSObject.Properties['systemMessage']) { return [pscustomobject]@{ Decision = 'allow'; Reason = ''; Message = $doc.systemMessage } }
    return [pscustomobject]@{ Decision = $doc.decision; Reason = $doc.reason; Message = '' }
}

function Assert-Gate([string]$Case, $Result, [string]$Expected, [string]$ReasonPattern = '') {
    # A hook that breaks lets the turn end with a message: never what a case here expects unasked.
    if ($Result.Message -and -not $ReasonPattern) { $script:failures += "${Case}: unexpected message: $($Result.Message)"; return }
    if ($Result.Decision -ne $Expected) { $script:failures += "${Case}: expected $Expected, got $($Result.Decision) ($($Result.Reason))"; return }
    if ($ReasonPattern -and "$($Result.Reason)$($Result.Message)" -notmatch $ReasonPattern) { $script:failures += "${Case}: reason should match '$ReasonPattern': $($Result.Reason)" }
}

# A transcript as Claude Code writes it: each item is 'user: <text>', 'tool: <result>' or 'assistant: <text>', stamped
# now; an item that starts with 'early ' is stamped an hour ago.
function New-Transcript([string]$Path, [string[]]$Turns) {
    $lines = foreach ($turn in $Turns) {
        $time = (Get-Date).ToUniversalTime().AddMinutes(5)
        if ($turn.StartsWith('early ')) { $turn = $turn.Substring(6); $time = $time.AddHours(-1) }
        $role, $text = $turn -split ': ', 2
        $entry = switch ($role) {
            'user' { [ordered]@{ type = 'user'; message = [ordered]@{ role = 'user'; content = $text } } }
            'tool' { [ordered]@{ type = 'user'; message = [ordered]@{ role = 'user'; content = @([ordered]@{ type = 'tool_result'; content = $text }) } } }
            'assistant' { [ordered]@{ type = 'assistant'; message = [ordered]@{ role = 'assistant'; content = @([ordered]@{ type = 'text'; text = $text }) } } }
        }
        $entry.timestamp = $time.ToString('o')
        $entry | ConvertTo-Json -Compress -Depth 6
    }
    Set-Content -LiteralPath $Path -Value $lines
}

# A verifier verdict in the handoff log, as `status -Handoff godot-verifier` writes it.
function Add-Verdict([string]$Game, [datetime]$Time, [string]$Verdict, [string]$Checked = 'shot -Json -Quiet -Scene res://main.tscn') {
    $file = Join-Path $Game '.godot/hyperdot-handoffs.jsonl'
    New-Item -ItemType Directory -Force (Split-Path $file) | Out-Null
    $entry = [ordered]@{ time = $Time.ToUniversalTime().ToString('o'); subagent = 'godot-verifier'; checked = $Checked; verdict = $Verdict; commit = '' }
    Add-Content -LiteralPath $file -Value ($entry | ConvertTo-Json -Compress -Depth 4)
}

function Set-Script([string]$Path, [string]$Text) {
    New-Item -ItemType Directory -Force (Split-Path $Path) | Out-Null
    Set-Content -LiteralPath $Path -Value $Text -NoNewline
}

try {
    $earlier = (Get-Date).AddMinutes(-30)
    $later = (Get-Date).AddMinutes(30)

    # A passing run that ran no tests, only the load check, or a filtered subset does not cover a change after it.
    $game = New-Game 'scope'
    Set-Script (Join-Path $game 'score.gd') "extends RefCounted`n"
    Add-TestRun $game $later -NoScope
    Assert-Gate '-Runners none' (Invoke-Gate $game) 'block' 'no passing full test run'
    Remove-Item -LiteralPath (Join-Path $game '.godot') -Recurse -Force
    Add-TestRun $game $later -Runners 'validate' -Missing 'architecture', 'gut', 'flows', 'smoke'
    Assert-Gate '-Runners validate' (Invoke-Gate $game) 'block'
    Remove-Item -LiteralPath (Join-Path $game '.godot') -Recurse -Force
    Add-TestRun $game $later -Runners 'gut', 'validate' -Filter 'test_combo'
    Assert-Gate '-Filter' (Invoke-Gate $game) 'block'
    # Nor does one of the game's tests alone; the block names what it left out.
    Remove-Item -LiteralPath (Join-Path $game '.godot') -Recurse -Force
    Add-TestRun $game $later -Runners 'gut' -Missing 'validate', 'flows', 'smoke'
    Assert-Gate '-Runners gut' (Invoke-Gate $game) 'block' 'newest run left out validate, flows, smoke'
    Remove-Item -LiteralPath (Join-Path $game '.godot') -Recurse -Force
    Add-TestRun $game $later
    Assert-Gate 'full run' (Invoke-Gate $game) 'allow'

    # An edit made while a full run was going: started before it, ended after it, with and without a recorded tree.
    $game = New-Game 'mid-run'
    $tree = Get-WorkingTreeId $game
    Set-Script (Join-Path $game 'score.gd') "extends RefCounted`nvar broken = `n"
    Add-TestRun $game $later -Started $earlier -Tree $tree
    Assert-Gate 'edited mid-run' (Invoke-Gate $game) 'block' 'full test run started .*score\.gd'
    Remove-Item -LiteralPath (Join-Path $game '.godot') -Recurse -Force
    Add-TestRun $game $later -Started $earlier
    Assert-Gate 'edited mid-run, no tree recorded' (Invoke-Gate $game) 'block' 'score\.gd'
    # What an import adds beside the game files (.uid, .import) is not a change; nor is a document or the plan.
    $game = New-Game 'import-files'
    Add-TestRun $game $later -Started $earlier -Tree (Get-WorkingTreeId $game)
    foreach ($made in 'score.gd.uid', 'icon.png.import', 'docs/NOTES.md', 'plan/plan.json') { Set-Script (Join-Path $game $made) "x`n" }
    Assert-Gate 'files the import makes, documents and the plan' (Invoke-Gate $game) 'allow'
    # An untracked script the full run tested is not a change since.
    $game = New-Game 'untracked-tested'
    Set-Script (Join-Path $game 'enemy.gd') "extends Node`n"
    Add-TestRun $game $earlier -Tree (Get-WorkingTreeId $game)
    Set-Script (Join-Path $game 'score.gd') "extends RefCounted`n"
    $result = Invoke-Gate $game
    Assert-Gate 'untracked but tested' $result 'block' 'score\.gd'
    if ($result.Reason -match 'enemy\.gd') { $failures += "a tested untracked file is listed as changed: $($result.Reason)" }

    # Two projects in one repository: the second is gated too, each with its own -Project.
    $pair = Join-Path $temp 'pair'
    foreach ($name in 'game', 'tools/editor') { New-Item -ItemType Directory -Force (Join-Path $pair $name) | Out-Null }
    foreach ($name in 'game', 'tools/editor') {
        Set-Script (Join-Path $pair "$name/project.godot") "config_version=5`n"
        Set-Script (Join-Path $pair "$name/main.gd") "extends Node`n"
    }
    Set-Script (Join-Path $pair '.gitignore') ".godot/`n"
    & git -C $pair init -q
    & git -C $pair -c user.name=ci -c user.email=ci@example.com add -A
    & git -C $pair -c user.name=ci -c user.email=ci@example.com commit -qm base
    Assert-Gate 'two projects, nothing changed' (Invoke-Gate $pair) 'allow'
    Set-Script (Join-Path $pair 'tools/editor/main.gd') "extends Node2D`n"
    $result = Invoke-Gate $pair
    Assert-Gate 'the second project changed' $result 'block' 'tools/editor/main\.gd.*-Project "[^"]*tools/editor"'
    if ($result.Reason -match 'game"') { $failures += "the unchanged project is not to be tested: $($result.Reason)" }
    # One project that cannot be checked does not hide what the other needs, nor count it as told.
    New-Item -ItemType Directory -Force (Join-Path $pair 'game/.godot/hyperdot-stop-gate') | Out-Null
    foreach ($name in 'game', 'tools/editor') { Set-Script (Join-Path $pair "$name/main.gd") "extends Node3D`n" }
    Assert-Gate 'a fault in the first project' (Invoke-Gate $pair) 'block' '(?s)tools/editor/main\.gd.*failed on [^\n]*game'
    # A project inside a project belongs to itself only.
    $outer = New-Game 'outer'
    Set-Script (Join-Path $outer 'sample/project.godot') "config_version=5`n"
    Set-Script (Join-Path $outer 'sample/demo.gd') "extends Node`n"
    & git -C $outer -c user.name=ci -c user.email=ci@example.com add -A
    & git -C $outer -c user.name=ci -c user.email=ci@example.com commit -qm sample
    Add-TestRun $outer $earlier -Tree (Get-WorkingTreeId $outer)
    Set-Script (Join-Path $outer 'sample/demo.gd') "extends Node2D`n"
    $result = Invoke-Gate $outer
    Assert-Gate 'a project inside the game' $result 'block' '-Project "[^"]*sample"'
    if (@($result.Reason -split "`n`n").Count -ne 1) { $failures += "the outer game did not change: $($result.Reason)" }

    # No time left: one block per session that says so, then a message to the user; and never two blocks in a row.
    $game = New-Game 'slow'
    Set-Script (Join-Path $game 'score.gd') "extends RefCounted`n"
    $env:HYPERDOT_STOP_GATE_SECONDS = '0'
    try {
        Assert-Gate 'no time left, stopping again' (Invoke-Gate $game -Session 'a' -Again) 'allow' 'could not check .*unchecked'
        Assert-Gate 'no time left' (Invoke-Gate $game -Session 'a') 'block' 'could not check in 0 s'
        Assert-Gate 'no time left, same session' (Invoke-Gate $game -Session 'a') 'allow' 'unchecked'
        Assert-Gate 'no time left, next session' (Invoke-Gate $game -Session 'b') 'block' 'could not check'
    } finally { $env:HYPERDOT_STOP_GATE_SECONDS = $null }
    Assert-Gate 'time enough again' (Invoke-Gate $game -Session 'a') 'block' 'Game files changed'
    # A git that hangs is stopped when the time is up.
    if (-not $IsWindows) {
        $game = New-Game 'hung-git'
        $bin = Join-Path $temp 'bin'
        New-Item -ItemType Directory -Force $bin | Out-Null
        Set-Script (Join-Path $bin 'git') "#!/bin/sh`nsleep 60`n"
        & chmod +x (Join-Path $bin 'git')
        $path = $env:PATH
        $env:HYPERDOT_STOP_GATE_SECONDS = '2'
        $env:PATH = "${bin}:$path"
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        try { $result = Invoke-Gate $game -Session 'a' } finally { $env:PATH = $path; $env:HYPERDOT_STOP_GATE_SECONDS = $null }
        Assert-Gate 'git hangs' $result 'block' 'could not check in 2 s'
        # A git that ends but leaves a child holding its output.
        Set-Script (Join-Path $bin 'git') "#!/bin/sh`nsleep 60 &`necho x`n"
        $env:HYPERDOT_STOP_GATE_SECONDS = '2'
        $env:PATH = "${bin}:$path"
        try { $result = Invoke-Gate $game -Session 'b' } finally { $env:PATH = $path; $env:HYPERDOT_STOP_GATE_SECONDS = $null }
        Assert-Gate 'git leaves a child' $result 'block' 'could not check in 2 s'
        if ($clock.Elapsed.TotalSeconds -gt 30) { $failures += "a hung git held the hook for $([int]$clock.Elapsed.TotalSeconds) s" }
    }
    # A fault in the hook lets the turn end, and says it did not check; a damaged history line is only skipped.
    $game = New-Game 'fault'
    New-Item -ItemType Directory -Force (Join-Path $game '.godot/hyperdot-stop-gate') | Out-Null
    Set-Script (Join-Path $game 'score.gd') "extends RefCounted`n"
    Assert-Gate 'a state file it cannot read' (Invoke-Gate $game) 'allow' 'not checked'
    Remove-Item -LiteralPath (Join-Path $game '.godot/hyperdot-stop-gate')
    Set-Content -LiteralPath (Join-Path $game '.godot/hyperdot-history.jsonl') -Value '{"command":"test"}', '{"command":"test","ok":true,"time":"yesterday"}', '"test"', '{"test"'
    Assert-Gate 'damaged history lines' (Invoke-Gate $game) 'block' 'score\.gd'

    # Committed edits with no full run on record: against the widest passing run of an older kit (no `full`), whatever ran since.
    $game = New-Game 'upgrade'
    $old = { param($Names, $Time) [ordered]@{ time = $Time.ToUniversalTime().ToString('o'); command = 'test'; ok = $true; code = ''; seconds = 1
        scope = [ordered]@{ runners = $Names; filter = '' }; commit = (Get-Commit $game); tree = (Get-WorkingTreeId $game) } | ConvertTo-Json -Compress -Depth 4 }
    New-Item -ItemType Directory -Force (Join-Path $game '.godot') | Out-Null
    Add-Content -LiteralPath (Join-Path $game '.godot/hyperdot-history.jsonl') -Value (& $old @('architecture', 'flows', 'gut', 'smoke', 'validate') $earlier)
    Assert-Gate 'nothing changed since an older kit''s full run' (Invoke-Gate $game) 'allow'
    Set-Script (Join-Path $game 'score.gd') "extends RefCounted`n"
    & git -C $game -c user.name=ci -c user.email=ci@example.com commit -qam change
    Add-Content -LiteralPath (Join-Path $game '.godot/hyperdot-history.jsonl') -Value (& $old @('gut') $earlier.AddMinutes(1))
    Add-TestRun $game $later -Runners 'gut' -Filter 'test_combo'
    Assert-Gate 'committed after an older kit''s full run, then -Filter' (Invoke-Gate $game) 'block' '^Game files changed and no passing full.*score\.gd.*had a -Filter'
    # Never a full run: said once, not on every turn.
    $game = New-Game 'never-full'
    Set-Script (Join-Path $game 'score.gd') "extends RefCounted`n"
    & git -C $game -c user.name=ci -c user.email=ci@example.com commit -qam change
    Assert-Gate 'committed, no test ever ran' (Invoke-Gate $game) 'allow'
    Add-TestRun $game $later -Runners 'gut' -Missing 'validate'
    Assert-Gate 'committed, then only -Runners gut' (Invoke-Gate $game) 'block' 'no full test run is recorded'
    Assert-Gate 'the same, next turn' (Invoke-Gate $game) 'allow'

    # Tests that write a game file change it on every run: blocked for that once, then the turn ends with a message.
    $game = New-Game 'writes'
    foreach ($round in 1..3) {
        $started = (Get-Date).AddSeconds(-2)
        $tree = Get-WorkingTreeId $game
        Set-Script (Join-Path $game 'save.json') "{ `"round`": $round }"
        Add-TestRun $game (Get-Date).AddSeconds(1) -Started $started -Tree $tree
        $result = Invoke-Gate $game -Again:($round -gt 1)
        if ($round -eq 1) { Assert-Gate 'a run that writes a game file' $result 'block' 'save\.json changed while the newest run was going.*user://' }
        else { Assert-Gate "a run that writes a game file, round $round" $result 'allow' 'changed again while the full test run.*save\.json' }
    }

    # Reached through a link, git's paths do not start with the project's.
    if (-not $IsWindows) {
        $game = New-Game 'linked'
        Add-TestRun $game $earlier -Tree (Get-WorkingTreeId $game)
        Set-Script (Join-Path $game 'score.gd') "extends RefCounted`n"
        $link = Join-Path $temp 'link'
        New-Item -ItemType SymbolicLink -Path $link -Target $game | Out-Null
        Assert-Gate 'through a link' (Invoke-Gate $link) 'block' 'score\.gd'
    }

    # C# code beside the game that its solution builds; an unrelated folder of the repository is not.
    $repo = Join-Path $temp 'solution'
    foreach ($file in @(@('game/project.godot', "config_version=5`n"), @('game/Game.csproj', '<Project />'), @('src/Core/Core.csproj', '<Project />'),
            @('src/Core/Run.cs', 'class Run { }'), @('Game.sln', 'Project("{A}") = "Game", "game\Game.csproj", "{B}"'), @('.gitignore', ".godot/`n"))) {
        Set-Script (Join-Path $repo $file[0]) $file[1]
    }
    & git -C $repo init -q
    & git -C $repo -c user.name=ci -c user.email=ci@example.com add -A
    & git -C $repo -c user.name=ci -c user.email=ci@example.com commit -qm base
    $game = Join-Path $repo 'game'
    Add-TestRun $game $earlier -Tree (Get-WorkingTreeId $game)
    Set-Script (Join-Path $repo 'src/Core/notes.json') '{}'
    Set-Script (Join-Path $repo 'src/Core/obj/Made.cs') 'class Made { }'
    Assert-Gate 'beside the game, not code' (Invoke-Gate $repo) 'allow'
    Set-Script (Join-Path $repo 'src/Core/Run.cs') 'class Run { int a; }'
    Assert-Gate 'C# code of the solution beside the game' (Invoke-Gate $repo) 'block' 'src/Core/Run\.cs'

    # A project its repository ignores: git does not see it, file times do.
    $repo = Join-Path $temp 'ignoring'
    Set-Script (Join-Path $repo '.gitignore') "game/`n"
    & git -C $repo init -q
    & git -C $repo -c user.name=ci -c user.email=ci@example.com add -A
    & git -C $repo -c user.name=ci -c user.email=ci@example.com commit -qm base
    Set-Script (Join-Path $repo 'game/project.godot') "config_version=5`n"
    Set-Script (Join-Path $repo 'game/main.gd') "extends Node`n"
    Add-TestRun (Join-Path $repo 'game') $later
    Assert-Gate 'an ignored project, tested' (Invoke-Gate $repo) 'allow'
    Remove-Item -LiteralPath (Join-Path $repo 'game/.godot') -Recurse -Force
    Add-TestRun (Join-Path $repo 'game') $earlier
    Assert-Gate 'an ignored project, changed' (Invoke-Gate $repo) 'block' 'main\.gd'

    # A submodule moved to another commit.
    $game = New-Game 'submodule'
    $module = New-Game 'module' -NoTests
    Remove-Item -LiteralPath (Join-Path $module 'project.godot')
    & git -C $module -c user.name=ci -c user.email=ci@example.com commit -qam plain
    & git -C $module worktree add -q (Join-Path $game 'shared') 2>$null
    Remove-Item -LiteralPath (Join-Path $game 'shared') -Recurse -Force
    & git clone -q $module (Join-Path $game 'shared')
    Add-TestRun $game $earlier -Tree (Get-WorkingTreeId $game)
    Assert-Gate 'a submodule, unchanged' (Invoke-Gate $game) 'allow'
    Set-Script (Join-Path $game 'shared/score.gd') "extends RefCounted`n"
    & git -C (Join-Path $game 'shared') -c user.name=ci -c user.email=ci@example.com commit -qam change
    Assert-Gate 'a submodule at another commit' (Invoke-Gate $game) 'block' 'shared'

    # Another chat's worktree of the game, in a dot folder.
    $game = New-Game 'worktree'
    Add-Content -LiteralPath (Join-Path $game '.git/info/exclude') -Value '.claude/'
    & git -C $game worktree add -q (Join-Path $game '.claude/worktrees/other')
    Add-TestRun (Join-Path $game '.claude/worktrees/other') $earlier -Tree (Get-WorkingTreeId $game)
    Set-Script (Join-Path $game '.claude/worktrees/other/score.gd') "extends RefCounted`n"
    Assert-Gate 'another chat''s worktree' (Invoke-Gate $game) 'allow'

    # A game without tests of its own: only a run of every runner detection selects counts.
    $game = New-Game 'no-tests' -NoTests
    Set-Script (Join-Path $game 'score.gd') "extends RefCounted`n"
    Add-TestRun $game $later -Runners 'validate', 'smoke' -Missing 'architecture'
    Assert-Gate 'no tests, part of the detected runners' (Invoke-Gate $game) 'block'
    Remove-Item -LiteralPath (Join-Path $game '.godot') -Recurse -Force
    Add-TestRun $game $later -Runners 'validate', 'architecture', 'smoke'
    Assert-Gate 'no tests, every detected runner' (Invoke-Gate $game) 'allow'

    # Scenes and resources that add no behaviour: a content run after them is enough, and the block names it.
    $contentRun = @('architecture', 'flows', 'smoke', 'validate')
    $wired = "[gd_scene format=3]`n`n[node name=`"Level`" type=`"Node2D`"]`n`n[node name=`"Door`" type=`"Area2D`" parent=`".`"]`n`n" +
        "[connection signal=`"body_entered`" from=`"Door`" to=`".`" method=`"open`"]`n"
    $game = New-Game 'content'
    Set-Script (Join-Path $game 'levels/one.tscn') "[gd_scene format=3]`n`n[node name=`"One`" type=`"Node2D`"]`n"
    Set-Script (Join-Path $game 'levels/wired.tscn') $wired
    & git -C $game -c user.name=ci -c user.email=ci@example.com add -A
    & git -C $game -c user.name=ci -c user.email=ci@example.com commit -qm levels
    Add-TestRun $game $earlier
    Set-Script (Join-Path $game 'levels/one.tscn') "[gd_scene format=3]`n`n[node name=`"One`" type=`"Node2D`"]`nposition = Vector2(4, 0)`n"
    Set-Script (Join-Path $game 'ui/theme.tres') "[gd_resource type=`"Theme`" format=3]`n`n[resource]`ndefault_font_size = 18`n"
    # A scene with a connection that did not change is still content.
    Set-Script (Join-Path $game 'levels/wired.tscn') ($wired -replace 'type="Area2D" parent="\."\]', "type=`"Area2D`" parent=`".`"]`nposition = Vector2(8, 0)")
    Assert-Gate 'content, no run since' (Invoke-Gate $game) 'block' '-Runners content'
    Remove-Item -LiteralPath (Join-Path $game '.godot/hyperdot-stop-gate')
    Add-TestRun $game $later -Runners $contentRun -Content
    Assert-Gate 'content, content run after it' (Invoke-Gate $game) 'allow'
    # The same changes with a content run that was filtered, or failed, are not covered.
    Remove-Item -LiteralPath (Join-Path $game '.godot') -Recurse -Force
    Add-TestRun $game $earlier
    Add-TestRun $game $later -Runners $contentRun -Content -Ok $false
    Assert-Gate 'content, failed content run' (Invoke-Gate $game) 'block'
    # A code change after the full run needs the full run, whatever ran since.
    Remove-Item -LiteralPath (Join-Path $game '.godot') -Recurse -Force
    Add-TestRun $game $earlier
    Set-Script (Join-Path $game 'score.gd') "extends RefCounted`n"
    Add-TestRun $game $later -Runners $contentRun -Content
    Assert-Gate 'script and scenes, content run' (Invoke-Gate $game) 'block' 'with the game''s tests'

    # A script changed before the last full run and still uncommitted is covered by that run (the run records its working
    # tree, as the kit does): only later scenes count.
    $game = New-Game 'content-after-full'
    Set-Script (Join-Path $game 'score.gd') "extends RefCounted`n"
    Add-TestRun $game $earlier -Tree (Get-WorkingTreeId $game)
    Set-Script (Join-Path $game 'levels/two.tscn') "[gd_scene format=3]`n`n[node name=`"Two`" type=`"Node2D`"]`n"
    Assert-Gate 'script tested by the full run, then a scene: the block names the scene only' (Invoke-Gate $game) 'block' '^Only levels, props or looks changed .*run started \([^)]*\): levels/two\.tscn \('
    Add-TestRun $game $later -Runners $contentRun -Content
    Assert-Gate 'script tested by the full run, then a scene' (Invoke-Gate $game) 'allow'

    # Scenes and resources that are behaviour: each needs the full run, even after a content run.
    $cases = [ordered]@{
        'embedded GDScript' = @('levels/inline.tscn', "[gd_scene format=3]`n`n[sub_resource type=`"GDScript`" id=`"1`"]`nscript/source = `"extends Node`"`n`n[node name=`"Inline`" type=`"Node`"]`nscript = SubResource(`"1`")`n")
        'scripted resource' = @('data/sword.tres', "[gd_resource type=`"Resource`" script_class=`"Weapon`" format=3]`n`n[ext_resource type=`"Script`" path=`"res://weapon.gd`" id=`"1`"]`n`n[resource]`nscript = ExtResource(`"1`")`ndamage = 4`n")
        'new scene with a connection' = @('levels/new.tscn', $wired)
        'binary scene' = @('levels/baked.scn', 'RSRC')
    }
    foreach ($case in $cases.Keys) {
        $game = New-Game ('behaviour-' + ($case -replace '\W', '-'))
        Add-TestRun $game $earlier
        Set-Script (Join-Path $game $cases[$case][0]) $cases[$case][1]
        Add-TestRun $game $later -Runners $contentRun -Content
        Assert-Gate "$case, content run" (Invoke-Gate $game) 'block' 'with the game''s tests'
    }
    # Changed wiring in a committed scene: a connection, or which script a node uses; also with diff prefixes other than a/ b/.
    $scripted = "[gd_scene format=3]`n`n[ext_resource type=`"Script`" path=`"res://slow.gd`" id=`"1`"]`n`n[node name=`"Mover`" type=`"Node2D`"]`nscript = ExtResource(`"1`")`n"
    $animated = "[gd_scene format=3]`n`n[sub_resource type=`"Animation`" id=`"1`"]`ntracks/0/type = `"method`"`ntracks/0/path = NodePath(`".`")`n" +
        "tracks/0/keys = {`"times`": PackedFloat32Array(0.5), `"transitions`": PackedFloat32Array(1), `"values`": [{`"args`": [], `"method`": &`"open`"}]}`n`n" +
        "[node name=`"Door`" type=`"AnimationPlayer`"]`n"
    $rewires = [ordered]@{
        'changed connection' = @($wired, ($wired -replace 'method="open"', 'method="close"'), '')
        'swapped node script' = @($scripted, ($scripted -replace 'slow\.gd', 'fast.gd'), '')
        'changed method track' = @($animated, ($animated -replace '&"open"', '&"close"'), '')
        'changed connection, mnemonic diff prefixes' = @($wired, ($wired -replace 'method="open"', 'method="close"'), 'diff.mnemonicPrefix')
        'changed connection, no diff prefixes' = @($wired, ($wired -replace 'method="open"', 'method="close"'), 'diff.noprefix')
    }
    foreach ($case in $rewires.Keys) {
        $game = New-Game ('rewired-' + ($case -replace '\W', '-'))
        if ($rewires[$case][2]) { & git -C $game config $rewires[$case][2] true }
        Set-Script (Join-Path $game 'levels/wired.tscn') $rewires[$case][0]
        & git -C $game -c user.name=ci -c user.email=ci@example.com add -A
        & git -C $game -c user.name=ci -c user.email=ci@example.com commit -qm wired
        Add-TestRun $game $earlier
        Set-Script (Join-Path $game 'levels/wired.tscn') $rewires[$case][1]
        Add-TestRun $game $later -Runners $contentRun -Content
        Assert-Gate "$case, content run" (Invoke-Gate $game) 'block' 'with the game''s tests'
    }
    # A connection that the full run tested uncommitted, removed since: compared with the tested tree, not the commit.
    $game = New-Game 'tested-uncommitted-wiring'
    Set-Script (Join-Path $game 'levels/wired.tscn') ($wired -replace '(?s)\[connection .*$', '')
    & git -C $game -c user.name=ci -c user.email=ci@example.com add -A
    & git -C $game -c user.name=ci -c user.email=ci@example.com commit -qm level
    Set-Script (Join-Path $game 'levels/wired.tscn') $wired
    Add-TestRun $game $earlier -Tree (Get-WorkingTreeId $game)
    Set-Script (Join-Path $game 'levels/wired.tscn') (($wired -replace '(?s)\[connection .*$', '') -replace 'type="Area2D" parent="\."\]', "type=`"Area2D`" parent=`".`"]`nposition = Vector2(8, 0)")
    Add-TestRun $game $later -Runners $contentRun -Content
    Assert-Gate 'tested uncommitted connection removed, content run' (Invoke-Gate $game) 'block' 'with the game''s tests'
    # A script copied in after the full run keeps its source's file time: it is still a change, by content.
    $game = New-Game 'copied-script'
    Add-TestRun $game $earlier -Tree (Get-WorkingTreeId $game)
    Set-Script (Join-Path $game 'enemy.gd') "extends Node`n"
    (Get-Item -LiteralPath (Join-Path $game 'enemy.gd')).LastWriteTimeUtc = $earlier.ToUniversalTime().AddDays(-30)
    Set-Script (Join-Path $game 'levels/one.tscn') "[gd_scene format=3]`n`n[node name=`"One`" type=`"Node2D`"]`n"
    Add-TestRun $game $later -Runners $contentRun -Content
    Assert-Gate 'old-dated script copied in, then a scene, content run' (Invoke-Gate $game) 'block' 'with the game''s tests'
    # No full run on record: rewiring committed earlier, then a harmless edit to the same scene. Compared with HEAD only the
    # edit shows; with nothing tested to compare with, the wiring counts as changed.
    $game = New-Game 'rewired-no-full-run'
    Set-Script (Join-Path $game 'levels/wired.tscn') $wired
    & git -C $game -c user.name=ci -c user.email=ci@example.com add -A
    & git -C $game -c user.name=ci -c user.email=ci@example.com commit -qm wired
    Set-Script (Join-Path $game 'levels/wired.tscn') ($wired -replace 'method="open"', 'method="close"')
    & git -C $game -c user.name=ci -c user.email=ci@example.com commit -qam rewired
    Set-Script (Join-Path $game 'levels/wired.tscn') (($wired -replace 'method="open"', 'method="close"') -replace 'type="Area2D" parent="\."\]', "type=`"Area2D`" parent=`".`"]`nposition = Vector2(8, 0)")
    Add-TestRun $game $later -Runners $contentRun -Content
    Assert-Gate 'committed rewiring, no full run ever, content run' (Invoke-Gate $game) 'block' 'with the game''s tests'
    # project.godot with the scenes.
    $game = New-Game 'project-and-scene'
    Add-TestRun $game $earlier
    Set-Script (Join-Path $game 'levels/one.tscn') "[gd_scene format=3]`n`n[node name=`"One`" type=`"Node2D`"]`n"
    Add-Content -LiteralPath (Join-Path $game 'project.godot') -Value "`n[display]`n`nwindow/size/viewport_width=640`n"
    Add-TestRun $game $later -Runners $contentRun -Content
    Assert-Gate 'project.godot and a scene, content run' (Invoke-Gate $game) 'block' 'with the game''s tests'
    # An autoload scene.
    $game = New-Game 'autoload'
    Set-Script (Join-Path $game 'game_state.tscn') "[gd_scene format=3]`n`n[node name=`"State`" type=`"Node`"]`n"
    Add-Content -LiteralPath (Join-Path $game 'project.godot') -Value "`n[autoload]`n`nGameState=`"*res://game_state.tscn`"`n"
    & git -C $game -c user.name=ci -c user.email=ci@example.com add -A
    & git -C $game -c user.name=ci -c user.email=ci@example.com commit -qm autoload
    Add-TestRun $game $earlier
    Set-Script (Join-Path $game 'game_state.tscn') "[gd_scene format=3]`n`n[node name=`"State`" type=`"Node`"]`nprocess_mode = 3`n"
    Add-TestRun $game $later -Runners $contentRun -Content
    Assert-Gate 'autoload scene, content run' (Invoke-Gate $game) 'block' 'with the game''s tests'
    # An autoload that project.godot names by uid.
    $game = New-Game 'autoload-uid'
    Set-Script (Join-Path $game 'game_state.tscn') "[gd_scene format=3 uid=`"uid://bstate123`"]`n`n[node name=`"State`" type=`"Node`"]`n"
    Add-Content -LiteralPath (Join-Path $game 'project.godot') -Value "`n[autoload]`n`nGameState=`"*uid://bstate123`"`n"
    & git -C $game -c user.name=ci -c user.email=ci@example.com add -A
    & git -C $game -c user.name=ci -c user.email=ci@example.com commit -qm autoload
    Add-TestRun $game $earlier
    Set-Script (Join-Path $game 'game_state.tscn') "[gd_scene format=3 uid=`"uid://bstate123`"]`n`n[node name=`"State`" type=`"Node`"]`nprocess_mode = 3`n"
    Add-TestRun $game $later -Runners $contentRun -Content
    Assert-Gate 'autoload by uid, content run' (Invoke-Gate $game) 'block' 'with the game''s tests'
    # A deleted scene.
    $game = New-Game 'deleted-scene'
    Add-TestRun $game $earlier
    Remove-Item -LiteralPath (Join-Path $game 'main.tscn')
    Add-TestRun $game $later -Runners $contentRun -Content
    Assert-Gate 'deleted scene, content run' (Invoke-Gate $game) 'block' '^Game files changed .*main\.tscn \(deleted\).*with the game''s tests'

    # A script deleted after the last passing run.
    $game = New-Game 'deleted'
    Add-TestRun $game $earlier
    Remove-Item -LiteralPath (Join-Path $game 'score.gd')
    Assert-Gate 'deleted script' (Invoke-Gate $game) 'block' 'score\.gd \(deleted\)'

    # A change committed after the last passing run leaves git status clean; one committed before it does not count.
    $game = New-Game 'committed'
    Add-TestRun $game $earlier
    Set-Script (Join-Path $game 'score.gd') "extends RefCounted`n"
    & git -C $game -c user.name=ci -c user.email=ci@example.com commit -qam change
    Assert-Gate 'committed after the run' (Invoke-Gate $game) 'block' 'score\.gd'
    Remove-Item -LiteralPath (Join-Path $game '.godot') -Recurse -Force
    New-Item -ItemType Directory (Join-Path $game '.godot') | Out-Null
    $base = "$(@(& git -C $game rev-parse --short HEAD~1)[0])".Trim()
    Add-Content -LiteralPath (Join-Path $game '.godot/hyperdot-history.jsonl') -Value (
        [ordered]@{ time = $later.ToUniversalTime().ToString('o'); command = 'test'; ok = $true; code = ''; seconds = 1
            scope = [ordered]@{ runners = @('gut', 'validate'); filter = ''; full = $true }; commit = $base } | ConvertTo-Json -Compress -Depth 4)
    Assert-Gate 'committed before the run' (Invoke-Gate $game) 'allow'

    # Claude working in a folder below the project root.
    $game = New-Game 'below'
    Add-TestRun $game $earlier
    Set-Script (Join-Path $game 'test/test_score.gd') "extends GutTest`n"
    Assert-Gate 'working folder below the project' (Invoke-Gate (Join-Path $game 'test')) 'block' 'test_score\.gd'

    # A new script whose name is not ASCII (git quotes such names unless told not to).
    $game = New-Game 'unicode'
    Add-TestRun $game $earlier
    Set-Script (Join-Path $game "p$([char]0x00FC)nkt.gd") "extends Node`n"
    Assert-Gate 'non-ASCII name' (Invoke-Gate $game) 'block' "p$([char]0x00FC)nkt\.gd"

    # Data files are game content too.
    $game = New-Game 'data'
    Add-TestRun $game $earlier
    Set-Script (Join-Path $game 'enemies.json') '{"slime": {"hp": 3}}'
    Assert-Gate '.json data' (Invoke-Gate $game) 'block' 'enemies\.json'

    # Output folders are skipped at the project root only: a game's own scripts/build/ or levels/bin/ are game content.
    $game = New-Game 'nested-build'
    # The example ignores build/ at any depth, which would hide this folder from git: anchor it.
    Set-Script (Join-Path $game ".gitignore") "`.godot/`naddons/gut/`ntest-results/`n/build/`n"
    & git -C $game -c user.name=ci -c user.email=ci@example.com commit -qam gitignore
    Add-TestRun $game $earlier
    Set-Script (Join-Path $game 'scripts/build/placer.gd') "extends Node`n"
    Assert-Gate 'scripts/build/ is game code' (Invoke-Gate $game) 'block' 'placer\.gd'
    $game = New-Game 'nested-bin'
    Add-TestRun $game $earlier
    Set-Script (Join-Path $game 'levels/bin/x.tscn') "[gd_scene format=3]`n"
    Assert-Gate 'levels/bin/ is game content' (Invoke-Gate $game) 'block' 'x\.tscn'
    foreach ($case in 'build/x.gd', 'addons/gut/x.gd', 'test-results/x.json', 'plan/plan.json') {
        $game = New-Game ('out-' + ($case -replace '\W', '-'))
        Add-TestRun $game $earlier
        Set-Script (Join-Path $game $case) "{}`n"
        Assert-Gate "$case at the project root is not game code" (Invoke-Gate $game) 'allow'
    }
    # C# build output: bin/ and obj/ next to a project file.
    $game = New-Game 'csharp-bin'
    New-Item -ItemType Directory (Join-Path $game 'Foo') | Out-Null
    Set-Script (Join-Path $game 'Foo/Foo.csproj') '<Project />'
    & git -C $game -c user.name=ci -c user.email=ci@example.com add -A
    & git -C $game -c user.name=ci -c user.email=ci@example.com commit -qm csproj
    Add-TestRun $game $earlier
    Set-Script (Join-Path $game 'Foo/bin/x.json') '{}'
    Assert-Gate 'bin/ next to a .csproj is build output' (Invoke-Gate $game) 'allow'
    # Files of the repository outside the game (a monorepo's root) are not the game's.
    $mono = Join-Path $temp 'mono'
    $inner = New-Game 'mono-game'
    New-Item -ItemType Directory (Join-Path $mono 'game') -Force | Out-Null
    Copy-Item -Path (Join-Path $inner '*') -Destination (Join-Path $mono 'game') -Recurse -Force
    Remove-Item -LiteralPath (Join-Path $mono "game/.git") -Recurse -Force -ErrorAction Ignore
    & git -C $mono init -q
    & git -C $mono -c user.name=ci -c user.email=ci@example.com add -A
    & git -C $mono -c user.name=ci -c user.email=ci@example.com commit -qm base
    Add-TestRun (Join-Path $mono 'game') $earlier
    Set-Script (Join-Path $mono 'package.json') '{}'
    Assert-Gate 'monorepo root package.json' (Invoke-Gate (Join-Path $mono 'game')) 'allow'
    Set-Script (Join-Path $mono 'game/score.gd') "extends RefCounted`n"
    Assert-Gate 'game file in a monorepo' (Invoke-Gate (Join-Path $mono 'game')) 'block' 'Game files changed'

    # A tree that passed a full run is tested code, whatever the file times say: the run is stamped with the working tree, and a
    # checkout, pull or merge that brings the same tree back (new file times, same content) is let through; other content is not.
    $game = New-Game 'tree'
    Set-Script (Join-Path $game 'score.gd') "extends RefCounted`n"
    $tested = Get-WorkingTreeId $game
    if (-not $tested) { $failures += 'Get-WorkingTreeId returned nothing in a git repository' }
    Add-TestRun $game $earlier -Tree $tested
    Assert-Gate 'a tree that passed, with newer file times' (Invoke-Gate $game) 'allow'
    (Get-Item -LiteralPath (Join-Path $game 'score.gd')).LastWriteTimeUtc = (Get-Date).ToUniversalTime().AddMinutes(10)
    Assert-Gate 'the same tree, file touched later' (Invoke-Gate $game) 'allow'
    Set-Script (Join-Path $game 'score.gd') "extends RefCounted`nvar changed = 1`n"
    Assert-Gate 'other content than the tested tree' (Invoke-Gate $game) 'block' 'Game files changed'
    $before = $env:GIT_INDEX_FILE
    $index = (Get-Item -LiteralPath (Join-Path $game '.git/index')).LastWriteTimeUtc
    $null = Get-WorkingTreeId $game
    if ((Get-Item -LiteralPath (Join-Path $game '.git/index')).LastWriteTimeUtc -ne $index -or $env:GIT_INDEX_FILE -ne $before) { $failures += 'Get-WorkingTreeId must leave the repository index and the environment as they were' }

    # Pictures the verifier failed: a reply of this turn that names one is blocked once, unless it opens with the verdict.
    $game = New-Game 'pictures'
    $sheet = Join-Path $game 'screenshots/options/sheet.png'
    New-Item -ItemType Directory -Force (Split-Path $sheet) | Out-Null
    [System.IO.File]::WriteAllBytes($sheet, [byte[]](137, 80, 78, 71))
    $old = Join-Path $game 'docs/reference/stone.png'
    New-Item -ItemType Directory -Force (Split-Path $old) | Out-Null
    [System.IO.File]::WriteAllBytes($old, [byte[]](137, 80, 78, 71))
    (Get-Item -LiteralPath $old).CreationTimeUtc = (Get-Date).ToUniversalTime().AddHours(-2)
    (Get-Item -LiteralPath $old).LastWriteTimeUtc = (Get-Date).ToUniversalTime().AddHours(-2)
    Add-Verdict $game (Get-Date).AddMinutes(-60) 'PASS: menu reads'
    Add-Verdict $game (Get-Date).AddMinutes(1) 'FAIL for a..e: near-black, options nearly identical'
    $transcript = Join-Path $temp 'pictures.jsonl'
    New-Transcript $transcript 'user: give me rougher floor options', 'tool: shot ok', 'assistant: Here are the five options: `screenshots/options/sheet.png`. Which one?'
    Assert-Gate 'failed pictures presented' (Invoke-Gate $game -Transcript $transcript) 'block' 'did not pass.*sheet\.png'
    Assert-Gate 'failed pictures, second stop' (Invoke-Gate $game -Transcript $transcript) 'allow'
    Remove-Item -LiteralPath (Join-Path $game '.godot/hyperdot-stop-gate-pictures')
    New-Transcript $transcript 'user: show me the sheet', 'assistant: FAIL: the verifier found every option near-black. The sheet you asked for: sheet.png'
    Assert-Gate 'failed pictures, reply opens with the verdict' (Invoke-Gate $game -Transcript $transcript) 'allow'
    New-Transcript $transcript 'user: options please', 'assistant: Options in sheet.png, pick one.'
    Assert-Gate 'failed pictures named by file name' (Invoke-Gate $game -Transcript $transcript) 'block'
    Remove-Item -LiteralPath (Join-Path $game '.godot/hyperdot-stop-gate-pictures')
    New-Transcript $transcript 'assistant: Options in screenshots/options/sheet.png.', 'user: thanks, now the menu', 'assistant: The menu is done.'
    Assert-Gate 'failed pictures named in an earlier turn' (Invoke-Gate $game -Transcript $transcript) 'allow'
    New-Transcript $transcript 'user: what should the floor look like?', 'assistant: Like the reference, docs/reference/stone.png.'
    Assert-Gate 'a picture older than the check' (Invoke-Gate $game -Transcript $transcript) 'allow'
    New-Transcript $transcript 'user: options please', 'assistant: Two options passed; I am fixing the rest.'
    Assert-Gate 'no picture named' (Invoke-Gate $game -Transcript $transcript) 'allow'
    New-Transcript $transcript 'user: options please', 'early assistant: Sending screenshots/options/sheet.png to the verifier.', 'early tool: FAIL', 'assistant: All five failed; fixing the shades.'
    Assert-Gate 'a picture named before the verdict' (Invoke-Gate $game -Transcript $transcript) 'allow'
    # A new round: its pictures come after the previous verdict.
    (Get-Item -LiteralPath $sheet).LastWriteTimeUtc = (Get-Date).ToUniversalTime().AddSeconds(90)
    Add-Verdict $game (Get-Date).AddMinutes(2) "DON'T SHOW: options b and c are alike"
    New-Transcript $transcript 'user: options please', 'assistant: Here: screenshots/options/sheet.png'
    Assert-Gate "DON'T SHOW" (Invoke-Gate $game -Transcript $transcript) 'block'
    Add-Verdict $game (Get-Date).AddMinutes(3) 'SHOW: a, b and d pass every trait'
    Assert-Gate 'SHOW' (Invoke-Gate $game -Transcript $transcript) 'allow'
    # Nobody looked: the pictures are no more passed than after a FAIL.
    foreach ($verdict in 'NOT RUN: no display', 'BLOCKED: no Godot', 'INCONCLUSIVE') {
        Remove-Item -LiteralPath (Join-Path $game '.godot/hyperdot-stop-gate-pictures') -ErrorAction SilentlyContinue
        (Get-Item -LiteralPath $sheet).LastWriteTimeUtc = (Get-Date).ToUniversalTime().AddSeconds(200)
        Add-Verdict $game (Get-Date).AddMinutes(4) $verdict
        Assert-Gate $verdict (Invoke-Gate $game -Transcript $transcript) 'block' 'did not pass'
    }
    Add-Verdict $game (Get-Date).AddMinutes(4) 'SHOW: a, b and d pass every trait'
    Add-Verdict $game (Get-Date).AddMinutes(4) 'FAIL: tests failed: 3 cases' 'test -Json -Quiet'
    Assert-Gate 'a failed test verdict is not about pictures' (Invoke-Gate $game -Transcript $transcript) 'allow'

    # Rounds: a picture from an earlier failed round stays gated; wordings and path forms the verifier and replies use.
    $game = New-Game 'picture-rounds'
    $roundOne = Join-Path $game 'screenshots/my options/a/floor.png'
    $roundTwo = Join-Path $game 'screenshots/my options/b/floor-b.png'
    foreach ($picture in $roundOne, $roundTwo) {
        New-Item -ItemType Directory -Force (Split-Path $picture) | Out-Null
        [System.IO.File]::WriteAllBytes($picture, [byte[]](137, 80, 78, 71))
    }
    foreach ($pair in @(@($roundOne, -30), @($roundTwo, -10))) {
        (Get-Item -LiteralPath $pair[0]).CreationTimeUtc = (Get-Date).ToUniversalTime().AddMinutes($pair[1])
        (Get-Item -LiteralPath $pair[0]).LastWriteTimeUtc = (Get-Date).ToUniversalTime().AddMinutes($pair[1])
    }
    Add-Verdict $game (Get-Date).AddMinutes(-60) 'PASS: menu reads'
    Add-Verdict $game (Get-Date).AddMinutes(-20) 'FAILED: near-black'
    Add-Verdict $game (Get-Date).AddMinutes(-5) 'Verdict: DO NOT SHOW, b is too dark'
    $state = Join-Path $game '.godot/hyperdot-stop-gate-pictures'
    New-Transcript $transcript 'user: options please', 'assistant: Option a: `screenshots/my options/a/floor.png`.'
    Assert-Gate 'a picture from the first failed round, a folder with a space' (Invoke-Gate $game -Transcript $transcript) 'block' 'floor\.png'
    Remove-Item -LiteralPath $state -ErrorAction SilentlyContinue
    # file:// plus the path with forward slashes and %20 for spaces; one more slash before a Windows drive.
    $url = (Join-Path $game 'screenshots/my options/b/floor-b.png') -replace '\\', '/' -replace ' ', '%20'
    $url = if ($url.StartsWith('/')) { "file://$url" } else { "file:///$url" }
    New-Transcript $transcript 'user: options please', "assistant: Option b: [floor-b]($url)"
    Assert-Gate 'a file:// link with %20' (Invoke-Gate $game -Transcript $transcript) 'block'
    Remove-Item -LiteralPath $state -ErrorAction SilentlyContinue
    New-Transcript $transcript 'user: options please', 'assistant: Three options; none fail the palette check.', 'assistant: res://screenshots/my options/b/floor-b.png'
    Assert-Gate 'the verdict word later in the first line is no verdict' (Invoke-Gate $game -Transcript $transcript) 'block'
    Remove-Item -LiteralPath $state -ErrorAction SilentlyContinue
    New-Transcript $transcript 'user: show me', 'assistant: Verdict: DO NOT SHOW. As asked, floor-b.png'
    Assert-Gate 'a reply starting with "Verdict: DO NOT SHOW"' (Invoke-Gate $game -Transcript $transcript) 'allow'
    Add-Content -LiteralPath (Join-Path $game '.godot/hyperdot-handoffs.jsonl') -Value '{"time":"","subagent":"godot-verifier","checked":"shot","verdict":"FAIL"}'
    New-Transcript $transcript 'user: options please', 'assistant: Option b: floor-b.png'
    Assert-Gate 'a verdict with no time is skipped' (Invoke-Gate $game -Transcript $transcript) 'block'
    Remove-Item -LiteralPath $state -ErrorAction SilentlyContinue
    New-Transcript $transcript 'user: what should it look like?', 'assistant: Like docs/reference/floor-b.png, which I will add.'
    Assert-Gate 'a full path elsewhere that does not exist is not matched by name' (Invoke-Gate $game -Transcript $transcript) 'allow'
    New-Transcript $transcript 'user: options please', 'assistant: Option b: [floor-b](screenshots/my%20options/b/floor-b.png)'
    Assert-Gate 'a relative link with %20' (Invoke-Gate $game -Transcript $transcript) 'block'

    # No hook input at all: the working folder is the current one, and the gate still applies.
    $game = New-Game 'empty-input'
    Add-TestRun $game $earlier
    Set-Script (Join-Path $game 'score.gd') "extends RefCounted`n"
    Assert-Gate 'empty hook input' (Invoke-Gate $game -Empty) 'block'
    # Blocked once: the same changes go through the second time.
    Assert-Gate 'second stop' (Invoke-Gate $game -Empty) 'allow'
} finally {
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Host "FAIL: $_" }
    exit 1
}
Write-Host 'Stop hook self-test passed'
exit 0
