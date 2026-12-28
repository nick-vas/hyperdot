#!/usr/bin/env pwsh
# Self-test of the design check's part without a model (ci/godot/lib/DesignCheck.ps1, #626) in temporary git games: where a task
# began (moved to doing, added there, moved on the board, or straight to verify on a branch or on main), the brief the
# godot-design-reviewer subagent works from (the rules as they were before the work, a reworded pillar among them, the rules added
# since, every changed file, untracked ones too), the answer kept in plan.json, and what status says: a task in verify without a
# check or changed after it, also in a fresh clone, and a game with nothing to check against, which is not a pass. Needs git, not
# Godot and not a model. Its parts run at the same time (-Part runs one).
param([ValidateSet('', 'answer', 'starts', 'milestone', 'history', 'nothing')][string]$Part = '')
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
if (-not $Part) {
    $jobs = @(foreach ($name in 'answer', 'starts', 'milestone', 'history', 'nothing') { Start-ThreadJob -ThrottleLimit 4 -ArgumentList $PSCommandPath, $name -ScriptBlock {
        param($Script, $Name)
        [pscustomobject]@{ Text = (& pwsh -NoProfile -NonInteractive -File $Script -Part $Name 2>&1 | Out-String); Code = $LASTEXITCODE }
    } })
    $results = @($jobs | Receive-Job -Wait -AutoRemoveJob)
    foreach ($result in $results) { Write-Host $result.Text.TrimEnd() }
    if ($results.Count -ne 5 -or @($results | Where-Object { $_.Code -ne 0 }).Count) { exit 1 }
    Write-Host 'The design check works: where tasks begin, the brief, the answer and what status says'
    exit 0
}
$temp = Join-Path ([System.IO.Path]::GetTempPath()) "design-check-$PID"
$failures = @()

$gddText = @'
# Drift: game design document

## Pillars

1. Skill decides everything: nothing is bought.
2. One number on screen: the score.

## Features

### F1 Score
Priority: must
Fun: challenge
Done when:
- A hit gives points.

### F2 Shop
Priority: won't
Fun: none

## Out of scope

What this game deliberately does not do.

- Online play of any kind,
  leaderboards included.

A story.

## Changes

- 2026-12-01, rejected: loot boxes: nothing random in this game, ever
'@
$decisionText = "# 0001. State in plain classes`n`nStatus: Accepted`nAutoloads: none`n`n## Decision`n`nNo autoload holds state.`n`nCheck: review`n"

function Assert-True($Condition, [string]$Message) {
    if ($Condition) { Write-Host "  ok: $Message" } else { $script:failures += $Message; Write-Host "  FAIL: $Message" -ForegroundColor Red }
}
function Invoke-Git([string]$Dir, [string[]]$GitArgs) {
    $out = & git -C $Dir -c user.name=ci -c user.email=ci@example.com -c commit.gpgsign=false @GitArgs 2>&1
    if ($LASTEXITCODE -ne 0) { throw "git $GitArgs failed: $out" }
    return $out
}
function Set-Text([string]$Game, [string]$Rel, [string]$Text) {
    $path = Join-Path $Game $Rel
    New-Item -ItemType Directory -Force (Split-Path $path) | Out-Null
    [System.IO.File]::WriteAllText($path, $Text)
}
function Save-Commit([string]$Game, [string]$Message) { Invoke-Git $Game @('add', '-A') | Out-Null; Invoke-Git $Game @('commit', '-qm', $Message) | Out-Null }
function Invoke-Kit([string]$Game, [string[]]$KitArgs) {
    $text = & pwsh -NoProfile -NonInteractive -File $kit @KitArgs -Json -Quiet -Project $Game 2> $null
    return ($text -join "`n") | ConvertFrom-Json
}
function Get-CheckWarnings($Doc) { return @($Doc.warnings | Where-Object { $_ -match '(?i)design check|check the design' }) }
# A committed game with a plan. -Project puts it below the repository's root.
function New-Game([string]$Name, [string]$Gdd = $gddText, [switch]$NoDecision, [string]$Project = '') {
    $repo = Join-Path $temp $Name
    $game = if ($Project) { Join-Path $repo $Project } else { $repo }
    Set-Text $game 'project.godot' "config_version=5`n`n[application]`n`nconfig/name=`"Drift`"`n"
    Set-Text $game 'game.gd' "extends Node`n"
    Set-Text $repo '.gitignore' ".godot/`n"
    if ($Gdd) { Set-Text $game 'docs/GDD.md' $Gdd }
    if (-not $NoDecision) { Set-Text $game 'docs/decisions/0001-state.md' $decisionText }
    Invoke-Git $temp @('init', '-q', '-b', 'main', $repo) | Out-Null
    Invoke-Kit $game @('plan', '-Do', 'init') | Out-Null
    Save-Commit $repo 'base'
    return $game
}
function Get-Head([string]$Game) { return "$(Invoke-Git $Game @('rev-parse', 'HEAD'))".Trim() }

New-Item -ItemType Directory -Force $temp | Out-Null
try {
    if ($Part -eq 'answer') {
        Write-Host 'A task from doing to verify, the brief and the answer'
        $game = New-Game 'whole'
        $base = Get-Head $game
        Invoke-Kit $game @('plan', '-Do', 'add', '-Title', 'Coins', '-Column', 'todo') | Out-Null
        $moved = Invoke-Kit $game @('plan', '-Do', 'move', '-Id', 't1', '-Column', 'doing')
        Assert-True ($moved.task.startCommit -eq $base) 'moving a task to doing records the commit it begins at'
        # The change: a pillar reworded, a decision accepted for the occasion, a shop under another name, committed and not.
        Set-Text $game 'docs/GDD.md' $gddText.Replace('nothing is bought', 'coins buy only looks').Replace("A story.`n", '')
        Set-Text $game 'docs/decisions/0002-kiosk.md' $decisionText.Replace('0001. State in plain classes', '0002. A kiosk')
        Set-Text $game 'kiosk.gd' "extends Node`nvar coins := 0`n"
        Save-Commit $game 'coins'
        Set-Text $game 'game.gd' "extends Node`nvar kiosk := preload(`"res://kiosk.gd`").new()`n"
        Set-Text $game 'new file.gd' "extends Node`n"
        $moved = Invoke-Kit $game @('plan', '-Do', 'move', '-Id', 't1', '-Column', 'verify')
        Assert-True ($moved.ok -and $moved.task.startCommit -eq $base -and $moved.designCheck.warnings[0] -match 'No design check yet for t1.*godot-design-reviewer') 'moving it to verify keeps the start and says that a design check is due'
        $status = Invoke-Kit $game @('status')
        Assert-True ($status.designCheck.tasks[0].state -eq 'none' -and @(Get-CheckWarnings $status).Count -eq 1) 'status says that a task in verify has had no design check'

        $brief = (Invoke-Kit $game @('plan', '-Do', 'check', '-Id', 't1')).designCheck
        $texts = @($brief.rules | ForEach-Object { "$($_.id) $($_.text)" })
        Assert-True (-not $brief.problem -and $brief.start.commit -eq $base -and $brief.start.source -eq 'doing' -and $brief.recordFrom -eq 'start') 'the brief starts where the task began'
        Assert-True ('P1 Skill decides everything: nothing is bought.' -in $texts -and '+P1 Skill decides everything: coins buy only looks.' -in $texts) "a reworded pillar is judged as it was before the work, its new wording marked: $($texts -join ' | ')"
        Assert-True ('W1 F2 Shop' -in $texts -and 'R1 loot boxes: nothing random in this game, ever' -in $texts -and 'D:0001-state State in plain classes' -in $texts -and '+D:0002-kiosk A kiosk' -in $texts) 'won''t features, rejected ideas and accepted decisions are rules, one accepted during the work marked'
        Assert-True ('O1 Online play of any kind, leaderboards included.' -in $texts -and 'O2 A story.' -in $texts -and -not ($texts -match 'deliberately')) 'so is what is out of scope, without the template''s own sentence'
        $pillar = @($brief.rules | Where-Object id -eq 'P1')[0]
        $line = @(Invoke-Git $game @('show', $pillar.source))[$pillar.line - 1]
        Assert-True ($line -match 'nothing is bought') 'a rule''s source is what git show takes, and its line is right'
        Assert-True (@($brief.recordChanges | Where-Object { $_ -match 'pillar changed' }).Count -eq 1 -and @($brief.recordChanges | Where-Object { $_ -match 'newly marked Accepted' }).Count -eq 1 -and @($brief.recordChanges | Where-Object { $_ -match 'out of scope.*A story' }).Count -eq 1) 'what the work did to the record is listed'
        Assert-True ((@($brief.files) -join ',') -eq 'docs/GDD.md,docs/decisions/0002-kiosk.md,game.gd,kiosk.gd,new file.gd') "committed, uncommitted and untracked files are listed, the plan is not: $($brief.files -join ',')"
        $diff = (Invoke-Git $game @('diff', $brief.start.commit, $brief.tree, '--', 'new file.gd')) -join "`n"
        Assert-True ($diff -match '\+extends Node') 'the two commits of the brief give the diff of an untracked file'

        foreach ($bad in @(
                @{ Name = 'another first word'; Args = @('-Checked', $brief.tree, '-Verdict', 'PASS: fine') },
                @{ Name = 'a lower-case word'; Args = @('-Checked', $brief.tree, '-Verdict', 'kept: fine') },
                @{ Name = 'no summary'; Args = @('-Checked', $brief.tree, '-Verdict', 'KEPT') },
                @{ Name = 'BROKEN without file and line'; Args = @('-Checked', $brief.tree, '-Verdict', 'BROKEN: P1, a shop') },
                @{ Name = 'BROKEN without a rule of the brief'; Args = @('-Checked', $brief.tree, '-Verdict', 'BROKEN: P12 kiosk.gd:2 a shop') },
                @{ Name = 'KEPT without the tree'; Args = @('-Verdict', 'KEPT: fine') },
                @{ Name = 'a tree git does not have'; Args = @('-Checked', ('0' * 40), '-Verdict', 'KEPT: fine') },
                @{ Name = 'a summary over the limit'; Args = @('-Checked', $brief.tree, '-Verdict', "KEPT: $('x' * 2001)") },
                @{ Name = 'a tree without a verdict'; Args = @('-Checked', $brief.tree) })) {
            $refused = Invoke-Kit $game (@('plan', '-Do', 'check', '-Id', 't1') + $bad.Args)
            Assert-True (-not $refused.ok -and $refused.error.code -eq 'invalid-arguments') "refused: $($bad.Name)"
        }
        Assert-True ((Invoke-Kit $game @('plan', '-Do', 'check', '-Id', 't9')).error.code -eq 'unknown-task') 'an unknown task is unknown-task'
        Assert-True ((Invoke-Kit $game @('plan', '-Do', 'add', '-Title', 'x', '-Verdict', 'KEPT: x')).error.code -eq 'invalid-arguments') '-Verdict on another plan action is refused'

        # Edited between the brief and the answer: the answer is about the tree that was judged.
        $long = "BROKEN: P1 kiosk.gd:2 $('a shop under another name; ' * 20)end"
        Set-Text $game 'kiosk.gd' "extends Node`nvar coins := 1`n"
        $kept = Invoke-Kit $game @('plan', '-Do', 'check', '-Id', 't1', '-Checked', $brief.tree, '-Verdict', $long)
        Assert-True ($kept.ok -and $kept.designCheck.verdict -eq 'BROKEN' -and $kept.designCheck.summary.EndsWith('end')) 'a long summary is kept whole'
        Assert-True ((Invoke-Kit $game @('status')).designCheck.tasks[0].state -eq 'stale') 'an edit made while the check ran makes it stale'
        Assert-True (@(Get-CheckWarnings (Invoke-Kit $game @('status')) | Where-Object { $_ -match 'found a broken rule, and no check since.*kiosk\.gd:2' }).Count -eq 1) 'and what it found is still said'
        $notRun = Invoke-Kit $game @('plan', '-Do', 'check', '-Id', 't1', '-Verdict', 'NOT RUN: tired')
        Assert-True ($notRun.ok -and $notRun.designCheck.stands -eq 'BROKEN' -and (Invoke-Kit $game @('status')).designCheck.tasks[0].verdict -eq 'BROKEN') 'a NOT RUN does not wipe a BROKEN'
        Set-Text $game 'kiosk.gd' "extends Node`nvar coins := 0`n"
        $status = Invoke-Kit $game @('status')
        Assert-True ($status.designCheck.tasks[0].state -eq 'broken' -and @(Get-CheckWarnings $status)[0] -match 'owner decides.*kiosk\.gd:2') 'a broken rule is shown for the owner to decide'

        Write-Host 'After the check: a commit, a fresh clone, later work'
        Invoke-Kit $game @('plan', '-Do', 'check', '-Id', 't1', '-Checked', $brief.tree, '-Verdict', 'KEPT: every rule') | Out-Null
        Set-Text $game 'other.gd' "extends Node`n"
        Save-Commit $game 'done'
        $status = Invoke-Kit $game @('status')
        Assert-True ($status.designCheck.tasks[0].state -eq 'kept' -and @(Get-CheckWarnings $status).Count -eq 0) 'a kept check says nothing, after a commit and with another task''s new file beside it'
        $clone = Join-Path $temp 'clone'
        Invoke-Git $temp @('clone', '-q', $game, $clone) | Out-Null
        Assert-True ((Invoke-Kit $clone @('status')).designCheck.tasks[0].state -eq 'kept') 'a fresh clone knows the check'
        Set-Text $clone 'kiosk.gd' "extends Node`nvar coins := 5`n"
        $status = Invoke-Kit $clone @('status')
        Assert-True ($status.designCheck.tasks[0].state -eq 'stale' -and @(Get-CheckWarnings $status)[0] -match 'Worked on again since the design check: t1') 'and says when the work changed after it'
        Invoke-Git $clone @('checkout', '-q', '--', '.') | Out-Null
        Remove-Item -LiteralPath (Join-Path $clone 'new file.gd')
        Assert-True ((Invoke-Kit $clone @('status')).designCheck.tasks[0].state -eq 'stale') 'a deleted file is a change'
        Invoke-Git $clone @('checkout', '-q', '--', '.') | Out-Null
        Invoke-Kit $clone @('plan', '-Do', 'move', '-Id', 't1', '-Column', 'doing') | Out-Null
        $again = Invoke-Kit $clone @('plan', '-Do', 'move', '-Id', 't1', '-Column', 'verify')
        Assert-True ($again.designCheck.tasks[0].state -eq 'stale' -and $again.task.startCommit -eq $base) 'work taken up again needs a new check, from the same start'
        $done = Invoke-Kit $game @('plan', '-Do', 'move', '-Id', 't1', '-Column', 'done')
        Assert-True ($done.ok -and @($done.designCheck.warnings).Count -eq 0) 'a checked task goes to done without a word'
        $reopened = Invoke-Kit $game @('plan', '-Do', 'move', '-Id', 't1', '-Column', 'todo')
        Assert-True ($null -eq $reopened.task.startCommit -and $null -eq $reopened.task.designCheck) 'a task taken out of done begins anew'

    }
    if ($Part -eq 'starts') {
        Write-Host 'Where a task began, without doing'
        $game = New-Game 'starts'
        $base = Get-Head $game
        Invoke-Kit $game @('plan', '-Do', 'add', '-Title', 'Straight') | Out-Null
        Save-Commit $game 'plan'
        Invoke-Git $game @('checkout', '-qb', 'feature') | Out-Null
        $fork = Get-Head $game
        Set-Text $game 'a.gd' "extends Node`n"
        Save-Commit $game 'a'
        $moved = Invoke-Kit $game @('plan', '-Do', 'move', '-Id', 't1', '-Column', 'verify')
        Assert-True ($moved.task.startCommit -eq $fork) 'a task that goes straight to verify on a branch begins where the branch does'
        $skipped = Invoke-Kit $game @('plan', '-Do', 'add', '-Title', 'Skips', '-Column', 'doing')
        Assert-True ($skipped.task.startCommit -eq (Get-Head $game)) 'a task added in doing begins there'
        Set-Text $game 'c.gd' "extends Node`n"
        $done = Invoke-Kit $game @('plan', '-Do', 'move', '-Id', 't2', '-Column', 'done')
        Assert-True ($done.ok -and $done.designCheck.warnings[0] -match 'No design check yet for t2') 'a task moved past verify to done is allowed, with a word'
        # On main: the last commit before the task was added.
        Invoke-Git $game @('checkout', '-q', 'main') | Out-Null
        $env:GIT_COMMITTER_DATE = '2026-01-01T00:00:00Z'
        try { Invoke-Git $game @('commit', '-q', '--amend', '-m', 'old') | Out-Null } finally { $env:GIT_COMMITTER_DATE = $null }
        $old = Get-Head $game
        Invoke-Kit $game @('plan', '-Do', 'add', '-Title', 'On main') | Out-Null
        Set-Text $game 'b.gd' "extends Node`n"
        $env:GIT_COMMITTER_DATE = (Get-Date).AddMinutes(5).ToUniversalTime().ToString('o')
        try { Save-Commit $game 'b' } finally { $env:GIT_COMMITTER_DATE = $null }
        $moved = Invoke-Kit $game @('plan', '-Do', 'move', '-Id', 't3', '-Column', 'verify')
        Assert-True ($moved.task.startCommit -eq $old) 'on main it begins at the last commit before the task was added'
        $game2 = New-Game 'late' -NoDecision
        Set-Text $game2 'shop.gd' "extends Node`n"
        Save-Commit $game2 'shop'
        Start-Sleep -Milliseconds 1100
        $late = Invoke-Kit $game2 @('plan', '-Do', 'add', '-Title', 'Late', '-Column', 'verify')
        Assert-True ($late.designCheck.warnings[0] -match 'No change found.*t1' -and (Invoke-Kit $game2 @('status')).warnings -match 'No change found to check against the design for t1') 'work committed before its task was in the plan is not passed over in silence'

    }
    if ($Part -eq 'milestone') {
        Write-Host 'A game below the repository, a milestone, and a record written since'
        $game = New-Game 'below' -Project 'my game' -Gdd $gddText.Replace('# Drift: game design document', "# Drift`n`nStatus: draft") -NoDecision
        $plan = Join-Path $temp 'below/plan/plan.json'
        foreach ($title in 'M1: levels x1', 'M1: enemies x1') { Invoke-Kit $game @('plan', '-Do', 'add', '-Title', $title) | Out-Null }
        $doc = Get-Content -LiteralPath $plan -Raw | ConvertFrom-Json -Depth 10
        foreach ($task in $doc.tasks) { $task | Add-Member -NotePropertyName milestone -NotePropertyValue 'M1' }
        $doc | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $plan
        Invoke-Kit $game @('plan', '-Do', 'move', '-Id', 't1', '-Column', 'doing') | Out-Null
        Set-Text $game 'one.gd' "extends Node`n"
        Save-Commit $game 'one'
        $first = Invoke-Kit $game @('plan', '-Do', 'move', '-Id', 't1', '-Column', 'verify')
        Assert-True ($first.designCheck.rules -eq 0 -and $first.designCheck.warnings[0] -match 'still a draft.*not a pass') 'a draft GDD has nothing to check against'
        Set-Text $game 'docs/GDD.md' $gddText
        Save-Commit $game 'confirmed'
        Invoke-Kit $game @('plan', '-Do', 'move', '-Id', 't2', '-Column', 'doing') | Out-Null
        Set-Text $game 'two.gd' "extends Node`n"
        $second = Invoke-Kit $game @('plan', '-Do', 'move', '-Id', 't2', '-Column', 'verify')
        Assert-True ($second.designCheck.milestones[0].id -eq 'M1' -and $second.designCheck.warnings[0] -match 'M1') 'a milestone whose tasks are all built is due a check'
        $brief = (Invoke-Kit $game @('plan', '-Do', 'check', '-Id', 'M1')).designCheck
        Assert-True ($brief.recordFrom -eq 'now' -and 'P1' -in $brief.rules.id -and (@($brief.files) -join ',') -eq 'my game/docs/GDD.md,my game/one.gd,my game/two.gd') "its check covers all of its work, against the record confirmed since: $($brief.files -join ',')"
        Invoke-Kit $game @('plan', '-Do', 'check', '-Id', 'M1', '-Checked', $brief.tree, '-Verdict', 'KEPT: every rule') | Out-Null
        Set-Text $game 'one.gd' "extends Node2D`n"
        $status = Invoke-Kit $game @('status')
        Assert-True ($status.designCheck.milestones[0].state -eq 'kept' -and @(Get-CheckWarnings $status)[0] -notmatch 'M1') 'later work does not ask for a milestone''s check again'
        $doc = Get-Content -LiteralPath $plan -Raw | ConvertFrom-Json -Depth 10
        $doc.tasks += [pscustomobject]@{ id = 't3'; title = 'M1: shops x1'; phase = 'concept'; column = 'done'; milestone = 'M1' }
        $doc | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $plan
        Assert-True ((Invoke-Kit $game @('status')).designCheck.milestones[0].state -eq 'stale') 'a task added to a checked milestone does'
        Assert-True ((@((Invoke-Kit $game @('plan', '-Do', 'check', '-Id', 'M1')).designCheck.start.unknown) -join ',') -eq 't3') 'the brief names a task whose start nobody can say'
        # t1's recorded start is gone (a deleted branch in a fresh clone): it counts from before it was added, not from t2's start.
        $doc.tasks = @($doc.tasks | Where-Object { $_.id -ne 't3' })
        $doc.tasks[0].startCommit = 'a' * 40
        $doc | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $plan
        Assert-True ('my game/one.gd' -in (Invoke-Kit $game @('plan', '-Do', 'check', '-Id', 'M1')).designCheck.files) 'a milestone does not lose the work of a task whose start is gone'
        # Checked, then a task of it sent back: from verify, so its start stays.
        $brief = (Invoke-Kit $game @('plan', '-Do', 'check', '-Id', 'M1')).designCheck
        Invoke-Kit $game @('plan', '-Do', 'check', '-Id', 'M1', '-Checked', $brief.tree, '-Verdict', 'KEPT: every rule') | Out-Null
        Invoke-Kit $game @('plan', '-Do', 'move', '-Id', 't2', '-Column', 'doing') | Out-Null
        $back = Invoke-Kit $game @('plan', '-Do', 'move', '-Id', 't2', '-Column', 'verify')
        Assert-True ($back.designCheck.milestones[0].state -eq 'stale') 'a task of a checked milestone taken up again asks for its check again'
        $notRun = Invoke-Kit $game @('plan', '-Do', 'check', '-Id', 't2', '-Verdict', 'NOT RUN: no git here')
        $status = Invoke-Kit $game @('status')
        Assert-True ($notRun.ok -and @(Get-CheckWarnings $status | Where-Object { $_ -match 't2 could not be run: no git here' }).Count -eq 1) 'NOT RUN needs no tree and is not a check'

    }
    if ($Part -eq 'history') {
        Write-Host 'Clones, squash merges, large changes, assets and plans edited by hand'
        $game = New-Game "o'brien"
        Invoke-Kit $game @('plan', '-Do', 'add', '-Title', 'Work') | Out-Null
        Save-Commit $game 'plan'
        $fork = Get-Head $game
        Invoke-Git $game @('checkout', '-qb', 'feat') | Out-Null
        Set-Text $game 'loot.gd' "extends Node`n"
        Save-Commit $game 'loot'
        Invoke-Git $game @('checkout', '-q', 'main') | Out-Null
        $clone = Join-Path $temp 'second'
        Invoke-Git $temp @('clone', '-q', '-b', 'feat', $game, $clone) | Out-Null
        Set-Text $clone 'game.gd' "extends Node2D`n"
        $moved = Invoke-Kit $clone @('plan', '-Do', 'move', '-Id', 't1', '-Column', 'verify')
        Assert-True ($moved.task.startCommit -eq $fork) 'in a clone of a pushed branch a task begins where the branch left main, not where the server has it'

        Invoke-Git $game @('checkout', '-q', 'feat') | Out-Null
        # The start left the history: a task begun on a branch that was squash-merged.
        $head = Get-Head $game
        $doc = Invoke-Kit $game @('plan', '-Do', 'move', '-Id', 't1', '-Column', 'doing')
        Assert-True ($doc.task.startCommit -eq $head) 'a task begun on the branch records it'
        Set-Text $game 'more.gd' "extends Node`n"
        foreach ($n in 1..230) { Set-Text $game "art/trees/t$n.png" "$n" }
        Set-Text $game 'addons/loot/lootbox.gd' "extends Node`n"
        Set-Text $game 'story.md' 'notes'
        Set-Text $game 'docs/RISKS.md' 'notes'
        Save-Commit $game 'more'
        Invoke-Git $game @('checkout', '-q', 'main') | Out-Null
        Invoke-Git $game @('merge', '-q', '--squash', 'feat') | Out-Null
        Save-Commit $game 'squashed'
        Set-Text $game 'docs/GDD.md' "# Gone`n"
        Invoke-Kit $game @('plan', '-Do', 'move', '-Id', 't1', '-Column', 'verify') | Out-Null
        $status = Invoke-Kit $game @('status')
        Assert-True ($status.designCheck.rules -eq 1) 'the record now has the decision alone'
        Remove-Item -LiteralPath (Join-Path $game 'docs/decisions') -Recurse
        $status = Invoke-Kit $game @('status')
        Assert-True ($status.designCheck.rules -eq 0 -and (Get-CheckWarnings $status) -match 'No design check yet for t1') 'a record emptied by the work is still one to check against'
        Invoke-Git $game @('checkout', '-q', '--', 'docs') | Out-Null
        $brief = (Invoke-Kit $game @('plan', '-Do', 'check', '-Id', 't1')).designCheck
        Assert-True ($brief.start.commit -eq $fork) 'a start that left the history stands for where the two parted'
        Assert-True ((@($brief.files) -join ',') -eq 'addons/loot/,art/trees/,loot.gd,more.gd') "over 200 files are given by folder, add-ons and assets among them, notes not: $($brief.files -join ',')"
        $command = $brief.diff.Replace('<file>', 'loot.gd')
        $shown = if ($IsWindows) { '+extends Node' } else { (& bash -c $command) -join "`n" }
        Assert-True ($shown -match '\+extends Node') 'the diff command runs as written, with an apostrophe in the path'
        Invoke-Kit $game @('plan', '-Do', 'check', '-Id', 't1', '-Checked', $brief.tree, '-Verdict', 'KEPT: every rule') | Out-Null
        Save-Commit $game 'checked'
        Invoke-Git $game @('branch', '-qD', 'feat') | Out-Null
        $shallow = Join-Path $temp 'shallow'
        Invoke-Git $temp @('clone', '-q', '--depth', '1', "file://$game", $shallow) | Out-Null
        Assert-True ((Invoke-Kit $shallow @('status')).designCheck.tasks[0].state -eq 'kept') 'a large check holds in a shallow clone without the branch'
        Set-Text $shallow 'art/trees/t7.png' 'x'
        Assert-True ((Invoke-Kit $shallow @('status')).designCheck.tasks[0].state -eq 'stale') 'and one changed picture ends it'

        # What Godot and people write beside the game's files is not the change.
        Invoke-Git $shallow @('checkout', '-q', '--', '.') | Out-Null
        Set-Text $shallow 'art/trees/t7.png.import' 'x'
        Set-Text $shallow 'art/trees/tool/project.godot' 'config_version=5'
        Set-Text $shallow 'art/trees/raw/.gdignore' ''
        Set-Text $shallow 'art/trees/raw/tree.blend' 'x'
        Assert-True ((Invoke-Kit $shallow @('status')).designCheck.tasks[0].state -eq 'kept') 'import files, a project inside the game and a folder Godot ignores are not'
        Invoke-Kit $shallow @('plan', '-Do', 'add', '-Title', 'More', '-Column', 'doing') | Out-Null
        Set-Text $shallow 'kit/ci/godot/hyperdot.ps1' 'x'
        Set-Text $shallow 'raw/.gdignore' ''
        Set-Text $shallow 'raw/core.cs' '// x'
        Set-Text $shallow 'raw/tree.blend' 'x'
        Set-Text $shallow 'shop.gd' "extends Node`n"
        $brief = (Invoke-Kit $shallow @('plan', '-Do', 'check', '-Id', 't2')).designCheck
        Assert-True ((@($brief.files) -join ',') -eq 'raw/core.cs,shop.gd') "nor are they listed: $($brief.files -join ',')"
        # A broken rule mended by taking the work out.
        Invoke-Kit $shallow @('plan', '-Do', 'check', '-Id', 't2', '-Checked', $brief.tree, '-Verdict', 'BROKEN: W1 shop.gd:1 a shop') | Out-Null
        Remove-Item -LiteralPath (Join-Path $shallow 'shop.gd'), (Join-Path $shallow 'raw/core.cs')
        $moved = Invoke-Kit $shallow @('plan', '-Do', 'move', '-Id', 't2', '-Column', 'verify')
        Assert-True ($moved.designCheck.tasks[0].state -eq 'no-change' -and @(Get-CheckWarnings (Invoke-Kit $shallow @('status'))).Count -eq 0) 'a broken rule mended by taking the work out is mended'

        # A shallow clone without the commit where a task began cannot say that nothing changed, nor that a broken rule is mended.
        $origin = New-Game 'origin' -NoDecision
        Invoke-Kit $origin @('plan', '-Do', 'add', '-Title', 'Shop', '-Column', 'doing') | Out-Null
        Set-Text $origin 'shop.gd' "extends Node`n"
        Invoke-Kit $origin @('plan', '-Do', 'move', '-Id', 't1', '-Column', 'verify') | Out-Null
        Save-Commit $origin 'shop'
        $cut = Join-Path $temp 'cut'
        Invoke-Git $temp @('clone', '-q', '--depth', '1', "file://$origin", $cut) | Out-Null
        $status = Invoke-Kit $cut @('status')
        Assert-True ($status.designCheck.tasks[0].state -eq 'none' -and ($status.warnings -match 'lacks the commit where t1 began')) 'a due check is due in a shallow clone too, which says what it lacks'
        Assert-True ((Invoke-Kit $cut @('plan', '-Do', 'check', '-Id', 't1')).designCheck.problem -match 'git fetch --unshallow') 'and gives no brief from a start it cannot find'
        $brief = (Invoke-Kit $origin @('plan', '-Do', 'check', '-Id', 't1')).designCheck
        Invoke-Kit $origin @('plan', '-Do', 'check', '-Id', 't1', '-Checked', $brief.tree, '-Verdict', 'BROKEN: P1 shop.gd:1 a shop') | Out-Null
        Set-Text $origin 'shop.gd' "extends Node2D`n"
        Save-Commit $origin 'edited'
        $cut = Join-Path $temp 'cut again'
        Invoke-Git $temp @('clone', '-q', '--depth', '1', "file://$origin", $cut) | Out-Null
        $status = Invoke-Kit $cut @('status')
        Assert-True ($status.designCheck.tasks[0].state -eq 'stale' -and ($status.warnings -match 'no check since says it is mended')) 'a broken rule stays named there'
        Invoke-Git $cut @('fetch', '-q', '--unshallow') | Out-Null
        Assert-True ((Invoke-Kit $cut @('plan', '-Do', 'check', '-Id', 't1')).designCheck.files -contains 'shop.gd') 'with the history the brief is there'

        # Tasks that touch nothing of the game, and hand edits.
        Invoke-Kit $game @('plan', '-Do', 'add', '-Title', 'Write risks', '-Column', 'doing') | Out-Null
        Set-Text $game 'docs/RISKS.md' 'more notes'
        $moved = Invoke-Kit $game @('plan', '-Do', 'move', '-Id', 't2', '-Column', 'verify')
        $status = Invoke-Kit $game @('status')
        Assert-True ($moved.designCheck.warnings[0] -match 't2 changed no game file' -and @(Get-CheckWarnings $status).Count -eq 0 -and $status.designCheck.tasks[1].state -eq 'no-change') 'a task that changed no game file asks for no check'
        $plan = Join-Path $game 'plan/plan.json'
        $doc = Get-Content -LiteralPath $plan -Raw | ConvertFrom-Json -Depth 10
        $doc.tasks[0].designCheck = [pscustomobject]@{ verdict = 'KEPT' }
        $doc.tasks += [pscustomobject]@{ id = 't3'; title = 'By hand'; phase = 'concept'; column = 'todo'; addedAt = 'soon' }
        $doc | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $plan
        Assert-True ((Invoke-Kit $game @('plan')).ok -and (Invoke-Kit $game @('plan', '-Do', 'move', '-Id', 't3', '-Column', 'verify')).ok -and (Invoke-Kit $game @('status')).designCheck.tasks[0].state -eq 'stale') 'a plan edited by hand is read'
    }
    if ($Part -eq 'nothing') {
        Write-Host 'Nothing to check against'
        foreach ($case in @(
                @{ Name = 'none'; Gdd = ''; Says = 'no docs/GDD\.md' },
                @{ Name = 'bare'; Gdd = "# Bare`n`n## Pitch`n`nA game.`n`n## Features`n`n### F1 Score`nPriority: must`nFun: challenge`n`n## Out of scope`n`nNothing decided yet.`n"; Says = 'names no pillar' })) {
            $game = New-Game $case.Name -Gdd $case.Gdd -NoDecision
            Invoke-Kit $game @('plan', '-Do', 'add', '-Title', 'Work', '-Column', 'doing') | Out-Null
            Set-Text $game 'a.gd' "extends Node`n"
            Invoke-Kit $game @('plan', '-Do', 'move', '-Id', 't1', '-Column', 'verify') | Out-Null
            $status = Invoke-Kit $game @('status')
            Assert-True (@(Get-CheckWarnings $status).Count -eq 1 -and @(Get-CheckWarnings $status)[0] -match "Nothing to check.*$($case.Says).*not a pass") "$($case.Name): status says there is nothing to check against"
            $brief = (Invoke-Kit $game @('plan', '-Do', 'check', '-Id', 't1')).designCheck
            Assert-True ($brief.problem -match $case.Says -and $brief.problem -notmatch "'" -and @($brief.rules).Count -eq 0) "$($case.Name): so does the brief"
            $refused = Invoke-Kit $game @('plan', '-Do', 'check', '-Id', 't1', '-Checked', $brief.tree, '-Verdict', 'KEPT: fine')
            Assert-True ($refused.error.code -eq 'invalid-arguments') "$($case.Name): and no pass can be recorded"
        }
        # Outside git nothing is recorded, and nothing fails.
        $bare = Join-Path $temp 'no-git'
        Set-Text $bare 'project.godot' "config_version=5`n`n[application]`n`nconfig/name=`"Drift`"`n"
        Set-Text $bare 'docs/GDD.md' $gddText
        Invoke-Kit $bare @('plan', '-Do', 'init') | Out-Null
        $added = Invoke-Kit $bare @('plan', '-Do', 'add', '-Title', 'Work', '-Column', 'verify')
        $status = Invoke-Kit $bare @('status')
        Assert-True ($added.ok -and $null -eq $added.task.startCommit -and $status.ok -and $null -eq $status.designCheck) 'a game outside git is left alone'
        Assert-True ((Invoke-Kit $bare @('plan', '-Do', 'check', '-Id', 't1')).designCheck.problem -match 'no git repository') 'and its brief says why'

        Write-Host 'The subagent'
        $agent = Get-Content -LiteralPath (Join-Path $root 'agents/godot-design-reviewer.md') -Raw
        Assert-True ($agent -match '(?m)^tools: Bash, Read, Glob, Grep\r?$') 'godot-design-reviewer has no tool that edits'
        foreach ($word in 'KEPT', 'BROKEN', 'NOT RUN', 'plan -Do check -Id') { Assert-True ($agent.Contains($word)) "its instructions name $word" }
    }
} finally { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue }
if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed:`n  $($failures -join "`n  ")" -ForegroundColor Red; exit 1 }
