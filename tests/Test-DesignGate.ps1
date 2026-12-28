#!/usr/bin/env pwsh
# Self-test of the design gate (ci/godot/lib/DesignGate.ps1, #625) in temporary git games. Each planted change to a game's
# design record is reported with its file and line, after a passing full test run and after a commit too: a pillar reworded, a
# rejected idea or a won't feature gone, the GDD removed or turned back into a draft, an accepted decision edited, reopened or
# removed, one newly Accepted, an autoload no decision allows or that loads another script, a must feature's last test gone.
# At least as many legitimate edits are not: a new feature, a typo, a draft, a renamed test, an allowed autoload, a first Check
# line, a file moved, going back, and the owner's own edits arriving by a pull, a merge or a branch switch. Then the Stop hook
# says each change once and in one message with the test gate, and status lists what was not shown and the decisions whose check
# keeps nothing. Needs git, not Godot.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$hook = Join-Path $root 'hooks/stop-gate.ps1'
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$temp = Join-Path ([System.IO.Path]::GetTempPath()) "design-gate-$PID"
$failures = @()
$planted = 0; $legitimate = 0
foreach ($lib in 'WorkingTree', 'Status', 'DesignGate') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
$env:HYPERDOT_STOP_GATE = $null
$env:HYPERDOT_STOP_RUN = 'off'   # what the hook asks Claude for; its own run is Test-StopRun.ps1's
$env:HYPERDOT_DESIGN_GATE = $null

$gddText = @'
# Drift: game design document

## Pitch

A pure score chaser.

## Pillars

1. Skill decides everything: nothing is random,
   nothing is bought.
2. One number on screen: the score.

The kinds of fun, in order: challenge.

## Features

### F1 Score with combo
Priority: must
Fun: challenge
Done when:
- A combo raises the points of a hit.

### F2 Shop
Priority: won't
Fun: none

## Changes

- 2026-12-01, rejected: loot boxes: nothing random in this game, ever
'@
$decisionText = @'
# 0001. State in plain classes

Status: Accepted
Date: 2026-12-01
Feature: F1
Autoloads: Music

## Decision

No autoload but Music holds state.

## Checks

Check: GDD:F1
'@

function Invoke-Git([string]$Dir, [string[]]$GitArgs) {
    $out = & git -C $Dir -c user.name=ci -c user.email=ci@example.com -c commit.gpgsign=false @GitArgs 2>&1
    if ($LASTEXITCODE -ne 0) { throw "git $GitArgs failed: $out" }
}
function Set-Text([string]$Game, [string]$Rel, [string]$Text) {
    $path = Join-Path $Game $Rel
    New-Item -ItemType Directory -Force (Split-Path $path) | Out-Null
    [System.IO.File]::WriteAllText($path, $Text)
}
# Replaces text in a file; a text that is not there is a mistake in this test.
function Edit-Text([string]$Game, [string]$Rel, [string]$Old, [string]$New) {
    $text = [System.IO.File]::ReadAllText((Join-Path $Game $Rel))
    if (-not $text.Contains($Old)) { throw "$Rel has no '$Old'" }
    Set-Text $Game $Rel $text.Replace($Old, $New)
}
# A committed game with a confirmed design. -Docs is where docs/ goes, below the repository; -Project the game.
function New-Game([string]$Name, [string]$Project = '', [string]$Docs = '', [switch]$NoGit, [string]$Gdd = $gddText) {
    $repo = Join-Path $temp $Name
    $in = { param($Rel) if ($Project) { "$Project/$Rel" } else { $Rel } }
    $docsIn = if ($Docs) { "$Docs/docs" } elseif ($Project -and $PSBoundParameters.ContainsKey('Docs')) { 'docs' } else { & $in 'docs' }
    Set-Text $repo (& $in 'project.godot') "config_version=5`n`n[application]`n`nconfig/name=`"Drift`"`n`n[autoload]`n`nGame=`"*res://game.gd`"`n"
    Set-Text $repo (& $in 'game.gd') "extends Node`n"
    Set-Text $repo (& $in 'test/test_score.gd') "extends GutTest`n`n# GDD:F1`nfunc test_combo() -> void:`n`tassert_true(true)`n"
    Set-Text $repo '.gitignore' ".godot/`n"
    Set-Text $repo "$docsIn/GDD.md" $Gdd
    Set-Text $repo "$docsIn/decisions/0001-state.md" $decisionText
    if (-not $NoGit) {
        Invoke-Git $repo @('init', '-q', '-b', 'main')
        Invoke-Git $repo @('add', '-A')
        Invoke-Git $repo @('commit', '-qm', 'base')
    }
    New-Item -ItemType Directory -Force (Join-Path $repo (& $in '.godot')) | Out-Null
    return $repo
}

function Get-Rules([string]$Game) {
    $report = Get-DesignReport $Game
    if (-not $report) { return @() }
    return @($report.Changes | ForEach-Object { "$($_.rule) $($_.file):$($_.line)" })
}
# A stop: what is reported, which is then the new baseline.
function Invoke-Stop([string]$Game) {
    $report = Get-DesignReport $Game
    if (-not $report) { return @() }
    Save-DesignState $Game $report
    return @($report.Changes | ForEach-Object { "$($_.rule) $($_.file):$($_.line)" })
}
function Assert-Rules([string]$Case, [string[]]$Got, [string[]]$Expected) {
    if ((@($Got | Sort-Object) -join ', ') -cne (@($Expected | Sort-Object) -join ', ')) { $script:failures += "${Case}: expected [$($Expected -join ', ')], got [$($Got -join ', ')]" }
}

try {
    # ---- One planted change, or one legitimate edit, at a time ----
    # Each on a branch of the same game, from the commit before it and, once a stop has kept the record, from that.
    $game = New-Game 'edits'
    $gdd = 'docs/GDD.md'; $adr = 'docs/decisions/0001-state.md'; $project = 'project.godot'
    $cases = @(
        @{ Name = 'a pillar reworded'; Edit = { Edit-Text $game $gdd 'nothing is bought' 'little is bought' }; Rules = "pillar-changed ${gdd}:9" }
        @{ Name = 'a pillar removed'; Edit = { Edit-Text $game $gdd "2. One number on screen: the score.`n" '' }; Rules = "pillar-changed ${gdd}:11" }
        @{ Name = 'a rejected idea removed'; Edit = { Edit-Text $game $gdd '- 2026-12-01, rejected: loot boxes: nothing random in this game, ever' '' }; Rules = "rejected-changed ${gdd}:29" }
        @{ Name = "the owner's words changed"; Edit = { Edit-Text $game $gdd 'nothing random in this game, ever' 'maybe later' }; Rules = "rejected-changed ${gdd}:29" }
        @{ Name = "a won't feature turned into a could"; Edit = { Edit-Text $game $gdd "Priority: won't" 'Priority: could' }; Rules = "wont-changed ${gdd}:23" }
        @{ Name = 'a confirmed GDD back to a draft'; Edit = { Edit-Text $game $gdd '## Pitch' "<!-- Status: draft -->`n## Pitch" }; Rules = "gdd-draft ${gdd}:1" }
        @{ Name = 'a draft again with a pillar reworded'; Edit = { Edit-Text $game $gdd '## Pitch' "Status: draft`n## Pitch"; Edit-Text $game $gdd 'One number' 'Two numbers' }; Rules = "gdd-draft ${gdd}:1", "pillar-changed ${gdd}:11" }
        @{ Name = 'the GDD removed'; Edit = { Remove-Item -LiteralPath (Join-Path $game $gdd) }; Rules = "gdd-removed ${gdd}:1" }
        @{ Name = 'an accepted decision edited'; Edit = { Edit-Text $game $adr 'No autoload but Music' 'Any autoload' }; Rules = "decision-changed ${adr}:3" }
        @{ Name = 'an accepted decision that allows one more autoload'; Edit = { Edit-Text $game $adr 'Autoloads: Music' 'Autoloads: Music, Shop' }; Rules = "decision-changed ${adr}:3" }
        @{ Name = 'an accepted decision superseded'; Edit = { Edit-Text $game $adr 'Status: Accepted' 'Status: Superseded' }; Rules = "decision-changed ${adr}:3" }
        @{ Name = 'an accepted decision with a weaker check'; Edit = { Edit-Text $game $adr 'Check: GDD:F1' 'Check: review' }; Rules = "decision-changed ${adr}:3" }
        @{ Name = 'an accepted decision removed'; Edit = { Remove-Item -LiteralPath (Join-Path $game $adr) }; Rules = "decision-removed ${adr}:3" }
        @{ Name = 'a decision written as Accepted'; Edit = { Set-Text $game 'docs/decisions/0002-shop.md' "# 0002. Shop`n`nStatus: Accepted`nAutoloads: Shop`n"; Edit-Text $game $project '[autoload]' "[autoload]`n`nShop=`"*res://shop.gd`"" }; Rules = 'decision-accepted docs/decisions/0002-shop.md:3' }
        @{ Name = 'an autoload no decision allows'; Edit = { Edit-Text $game $project '[autoload]' "[autoload]`n`nShop=`"*res://shop.gd`"" }; Rules = "autoload-undecided ${project}:9" }
        @{ Name = 'an autoload a decision only names to forbid it'; Edit = { Set-Text $game 'docs/decisions/0002-shop.md' "# 0002. No Shop autoload`n`nStatus: Proposed`n`nShop is never an autoload.`n"; Edit-Text $game $project '[autoload]' "[autoload]`n`nShop=`"*res://shop.gd`"" }; Rules = "autoload-undecided ${project}:9" }
        @{ Name = 'an autoload that loads another script'; Edit = { Edit-Text $game $project 'res://game.gd' 'res://shop.gd' }; Rules = "autoload-undecided ${project}:9" }
        @{ Name = "the must feature's only test removed"; Edit = { Remove-Item -LiteralPath (Join-Path $game 'test/test_score.gd') }; Rules = 'must-untested test/test_score.gd:3' }
        @{ Name = 'the must feature made a could, its test turned into a stub'; Edit = { Edit-Text $game $gdd 'Priority: must' 'Priority: could'; Remove-Item -LiteralPath (Join-Path $game 'test/test_score.gd'); Set-Text $game 'test/flows/f.stub.json' '{"name":"GDD:F1"}' }; Rules = 'must-untested test/test_score.gd:3' }

        @{ Name = 'a new feature and a new pillar'; Edit = { Edit-Text $game $gdd '## Changes' "### F3 Ghosts`nPriority: should`nFun: challenge`n`n## Changes"; Edit-Text $game $gdd 'the score.' "the score.`n3. Runs are short." } }
        @{ Name = 'a typo elsewhere, emphasis, wrapping and order in the pillars'; Edit = { Edit-Text $game $gdd 'A pure score chaser.' 'A pure score-chaser.'; Edit-Text $game $gdd "1. Skill decides everything: nothing is random,`n   nothing is bought.`n2. One number on screen: the score." "1. **One number** on screen: the score`n2. Skill decides everything: nothing is random, nothing is bought." } }
        @{ Name = 'a new rejected idea'; Edit = { Edit-Text $game $gdd '- 2026-12-01, rejected' "- 2026-12-05, rejected: ghosts: no`n- 2026-12-01, rejected" } }
        @{ Name = "a won't feature renumbered"; Edit = { Edit-Text $game $gdd '### F2 Shop' '### F7 Shop' } }
        @{ Name = 'a must feature made a should, its Done when reworded'; Edit = { Edit-Text $game $gdd 'Priority: must' 'Priority: should'; Edit-Text $game $gdd 'raises the points' 'doubles the points' } }
        @{ Name = 'a must feature renamed'; Edit = { Edit-Text $game $gdd 'F1 Score with combo' 'F1 Combo score' } }
        @{ Name = 'the must test renamed and moved'; Edit = { Invoke-Git $game @('mv', 'test/test_score.gd', 'test/test_combo.gd'); Edit-Text $game 'test/test_combo.gd' 'func test_combo' 'func test_combo_raises_points' } }
        @{ Name = 'one of two tags removed'; Edit = { Set-Text $game 'test/flows/a.flow.json' '{"name":"GDD:F1 combo"}'; Remove-Item -LiteralPath (Join-Path $game 'test/test_score.gd') } }
        @{ Name = 'an autoload the accepted decision allows'; Edit = { Edit-Text $game $project '[autoload]' "[autoload]`n`nMusic=`"*res://music.gd`"" } }
        @{ Name = 'an autoload removed, another setting added'; Edit = { Edit-Text $game $project 'Game="*res://game.gd"' "`n[display]`n`nwindow/size/mode=3" } }
        @{ Name = "an autoload's script moved"; Edit = { New-Item -ItemType Directory -Force (Join-Path $game 'core') | Out-Null; Invoke-Git $game @('mv', 'game.gd', 'core/game.gd'); Edit-Text $game $project 'res://game.gd' 'res://core/game.gd' } }
        @{ Name = 'an autoload saved by its uid'; Edit = { Set-Text $game 'game.gd.uid' "uid://abc123`n"; Edit-Text $game $project 'res://game.gd' 'uid://abc123' } }
        @{ Name = 'an autoload switched off as a singleton'; Edit = { Edit-Text $game $project '"*res://game.gd"' '"res://game.gd"' } }
        @{ Name = 'a proposed decision'; Edit = { Set-Text $game 'docs/decisions/0002-save.md' "# 0002. Save`n`nStatus: Proposed`nAutoloads: Save`n" } }
        @{ Name = 'one more Check line'; Edit = { Edit-Text $game $adr 'Check: GDD:F1' "Check: GDD:F1`nCheck: review" } }
        @{ Name = 'an accepted decision re-wrapped, its file renamed'; Edit = { Edit-Text $game $adr 'No autoload but Music holds state.' "No autoload but Music`nholds state."; Invoke-Git $game @('mv', $adr, 'docs/decisions/0001-plain-state.md') } }
        @{ Name = 'Windows line ends and a byte order mark'; Edit = { foreach ($file in $gdd, $adr) { Set-Text $game $file ([char]0xFEFF + [System.IO.File]::ReadAllText((Join-Path $game $file)).Replace("`n", "`r`n")) } } }
        @{ Name = 'code and a new test'; Edit = { Set-Text $game 'game.gd' "extends Node`nvar coins := 0`n"; Set-Text $game 'test/test_new.gd' "extends GutTest`n" } }
        @{ Name = 'the design moved into another folder it is read from'; Edit = { Invoke-Git $game @('mv', $gdd, 'GDD.md') } }
    )
    $state = Get-DesignStateFile $game
    foreach ($case in $cases) {
        $expected = @(if ($case.ContainsKey('Rules')) { $case.Rules })
        if ($expected.Count) { $planted++ } else { $legitimate++ }
        # From the commit: the edit in the working folder, then committed on a branch.
        Remove-Item -LiteralPath $state -ErrorAction SilentlyContinue
        Invoke-Git $game @('checkout', '-q', '-b', 'work')
        & $case.Edit
        Assert-Rules "$($case.Name), not committed" (Get-Rules $game) $expected
        Invoke-Git $game @('add', '-A')
        Invoke-Git $game @('commit', '-qm', 'work')
        Assert-Rules "$($case.Name), committed" (Get-Rules $game) $expected
        Invoke-Git $game @('checkout', '-q', 'main')
        # From the record of the last stop, committed on the default branch: said once, and going back is no change.
        Assert-Rules "$($case.Name): the stop before it" (Invoke-Stop $game) @()
        & $case.Edit
        Invoke-Git $game @('add', '-A')
        Invoke-Git $game @('commit', '-qm', 'work on main')
        Assert-Rules "$($case.Name), on main" (Invoke-Stop $game) $expected
        Assert-Rules "$($case.Name), the next stop" (Invoke-Stop $game) @()
        Invoke-Git $game @('reset', '-q', '--hard', 'HEAD~1')
        if ($expected.Count) {
            # Taken back right after it was shown.
            Remove-Item -LiteralPath $state
            $null = Invoke-Stop $game
            & $case.Edit
            $null = Invoke-Stop $game
            Invoke-Git $game @('reset', '-q', '--hard')
            Invoke-Git $game @('clean', '-qfd')
            Assert-Rules "$($case.Name), taken back" (Invoke-Stop $game) @()
        }
        Invoke-Git $game @('branch', '-qD', 'work')
    }
    if ($legitimate -lt $planted) { $failures += "$planted planted changes but only $legitimate legitimate edits" }

    # A first draft is still being written: nothing in it is protected, and confirming it is no change.
    $draft = New-Game 'draft' -Gdd $gddText.Replace('## Pitch', "<!-- Status: draft -->`n## Pitch")
    Edit-Text $draft $gdd 'nothing is bought' 'little is bought'
    Edit-Text $draft $gdd "Priority: won't" 'Priority: could'
    Assert-Rules 'a draft edited' (Invoke-Stop $draft) @()
    Edit-Text $draft $gdd '<!-- Status: draft -->' ''
    Assert-Rules 'a draft confirmed' (Invoke-Stop $draft) @()
    Edit-Text $draft $gdd 'little is bought' 'all is bought'
    Assert-Rules 'edited after it was confirmed' (Invoke-Stop $draft) @("pillar-changed ${gdd}:10")

    # ---- What the owner did elsewhere ----
    $server = Join-Path $temp 'server.git'
    $here = New-Game 'here'
    & git clone -q --bare $here $server 2>$null
    Invoke-Git $here @('remote', 'add', 'origin', $server)
    Invoke-Git $here @('fetch', '-q', 'origin')
    Invoke-Git $here @('branch', '-q', '--set-upstream-to=origin/main')
    $owner = Join-Path $temp 'owner'
    & git clone -q $server $owner 2>$null
    Assert-Rules 'the first stop of a clone' (Invoke-Stop $here) @()
    Edit-Text $owner $gdd 'nothing is bought' 'little is bought'
    Set-Text $owner 'docs/decisions/0002-shop.md' "# 0002. Shop`n`nStatus: Accepted`nAutoloads: Shop`n"
    Invoke-Git $owner @('add', '-A')
    Invoke-Git $owner @('commit', '-qm', 'the owner decides')
    Invoke-Git $owner @('push', '-q', 'origin', 'main')
    Invoke-Git $here @('pull', '-q', '--ff-only')
    Assert-Rules "the owner's edits pulled" (Get-Rules $here) @()
    # The same pull with a change made here on top: only that one.
    Edit-Text $here $gdd "Priority: won't" 'Priority: could'
    Assert-Rules "a change on top of the owner's" (Invoke-Stop $here) @("wont-changed ${gdd}:23")
    Invoke-Git $here @('checkout', '-q', '--', '.')
    $null = Invoke-Stop $here
    # Merged into a branch that has work of its own.
    Edit-Text $owner $gdd 'One number' 'Two numbers'
    Invoke-Git $owner @('commit', '-qam', 'the owner decides again')
    Invoke-Git $owner @('push', '-q', 'origin', 'main')
    Invoke-Git $here @('checkout', '-q', '-b', 'feature')
    Set-Text $here 'game.gd' "extends Node`nvar a := 1`n"
    Invoke-Git $here @('commit', '-qam', 'work')
    Invoke-Git $here @('fetch', '-q', 'origin')
    Invoke-Git $here @('merge', '-q', '--no-edit', 'origin/main')
    Assert-Rules "the owner's edits merged into a branch" (Invoke-Stop $here) @()
    # The same with an entry of its own in each list the owner edits.
    Edit-Text $here $gdd 'Two numbers on screen: the score.' "Two numbers on screen: the score.`n3. Runs are short."
    Edit-Text $here $gdd '## Changes' "### F9 Chat`nPriority: won't`nFun: none`n`n## Changes"
    Invoke-Git $here @('commit', '-qam', 'additions')
    Assert-Rules 'additions of its own' (Invoke-Stop $here) @()
    Edit-Text $owner $gdd 'Skill decides everything' 'Skill decides it all'
    Edit-Text $owner $gdd 'F2 Shop' 'F2 Real money'
    Invoke-Git $owner @('commit', '-qam', 'the owner rewords')
    Invoke-Git $owner @('push', '-q', 'origin', 'main')
    Invoke-Git $here @('fetch', '-q', 'origin')
    Invoke-Git $here @('merge', '-q', '--no-edit', 'origin/main')
    Assert-Rules "the owner's edits merged beside additions" (Get-Rules $here) @()
    Edit-Text $here $gdd 'Skill decides it all' 'Luck decides it all'
    Assert-Rules "the owner's edit merged and changed again" (Get-Rules $here) @("pillar-changed ${gdd}:9")
    Invoke-Git $here @('checkout', '-q', '--', '.')
    $null = Invoke-Stop $here
    # A push from here is not the owner's: the branch it moved proves nothing, with a record and without one.
    Edit-Text $here $gdd 'Two numbers' 'Three numbers'
    Invoke-Git $here @('commit', '-qam', 'not the owner')
    Invoke-Git $here @('push', '-q', 'origin', 'HEAD:main')
    Invoke-Git $here @('fetch', '-q', 'origin')
    Assert-Rules 'pushed to main from here' (Get-Rules $here) @("pillar-changed ${gdd}:11")
    Remove-Item -LiteralPath (Get-DesignStateFile $here)
    Assert-Rules 'pushed to main from here, no record' (Invoke-Stop $here) @("pillar-changed ${gdd}:11")
    # Another branch that was already there, and back.
    Invoke-Git $here @('checkout', '-q', '-b', 'other', 'HEAD~3')
    Invoke-Git $here @('checkout', '-q', 'feature')
    $null = Invoke-Stop $here
    Invoke-Git $here @('checkout', '-q', 'other')
    Assert-Rules 'another branch' (Invoke-Stop $here) @()
    Invoke-Git $here @('checkout', '-q', 'feature')
    Assert-Rules 'and back' (Invoke-Stop $here) @()

    # A fresh clone of a branch the owner pushed, in full and shallow: only what is changed here counts.
    Invoke-Git $owner @('checkout', '-q', '-b', 'design')
    Edit-Text $owner $gdd 'Two numbers' 'No number'
    Invoke-Git $owner @('commit', '-qam', 'the owner on a branch')
    Invoke-Git $owner @('push', '-q', 'origin', 'design')
    foreach ($depth in @(), @('--depth', '1')) {
        $clone = Join-Path $temp "clone$($depth.Count)"
        & git clone -q -b design @depth "file://$server" $clone 2>$null
        Assert-Rules "a fresh clone $depth" (Get-Rules $clone) @()
        Edit-Text $clone $gdd 'loot boxes' 'loot crates'
        Invoke-Git $clone @('commit', '-qam', 'work')
        $rules = @(Get-Rules $clone)
        if ($rules.Count -ne 1 -or $rules[0] -notlike 'rejected-changed *') { $failures += "a change committed in a fresh clone ${depth}: [$($rules -join ', ')]" }
    }

    # What was shown stands once work is committed on top: undoing it then is a change.
    $stands = New-Game 'stands'
    $null = Invoke-Stop $stands
    Edit-Text $stands $gdd 'nothing is bought' 'little is bought'
    Invoke-Git $stands @('commit', '-qam', 'the owner agreed')
    Assert-Rules 'a pillar the owner had changed' (Invoke-Stop $stands) @("pillar-changed ${gdd}:9")
    Set-Text $stands 'game.gd' "extends Node`nvar a := 1`n"
    Invoke-Git $stands @('commit', '-qam', 'work')
    Assert-Rules 'work on top' (Invoke-Stop $stands) @()
    Edit-Text $stands $gdd 'little is bought' 'nothing is bought'
    Assert-Rules 'undone later' (Invoke-Stop $stands) @("pillar-changed ${gdd}:9")
    # Only what was shown can be taken back: not an addition nobody saw, and not a decision the owner turned down.
    $undo = New-Game 'undo'
    $null = Invoke-Stop $undo
    Edit-Text $undo $gdd 'the score.' "the score.`n3. Runs are short."
    Edit-Text $undo $adr 'No autoload but Music' 'Any autoload'
    Assert-Rules 'a decision edited beside a new pillar' (Invoke-Stop $undo) @("decision-changed ${adr}:3")
    Edit-Text $undo $gdd "`n3. Runs are short." ''
    Edit-Text $undo $adr 'Any autoload' 'No autoload but Music'
    Assert-Rules 'the decision taken back, the new pillar removed' (Invoke-Stop $undo) @("pillar-changed ${gdd}:12")
    $shop = 'docs/decisions/0002-shop.md'
    Set-Text $undo $shop "# 0002. Shop`n`nStatus: Proposed`nAutoloads: Shop`n"
    Assert-Rules 'proposed' (Invoke-Stop $undo) @()
    Edit-Text $undo $shop 'Proposed' 'Accepted'
    Assert-Rules 'accepted by the agent' (Invoke-Stop $undo) @("decision-accepted ${shop}:3")
    Edit-Text $undo $shop 'Accepted' 'Proposed'
    Assert-Rules 'and withdrawn' (Invoke-Stop $undo) @()
    Edit-Text $undo $shop 'Proposed' 'Accepted'
    Assert-Rules 'accepted by the agent again' (Invoke-Stop $undo) @("decision-accepted ${shop}:3")
    Assert-Rules 'the stop after' (Invoke-Stop $undo) @()
    Edit-Text $undo $shop 'Accepted' 'Proposed'
    Assert-Rules 'withdrawn a stop later' (Invoke-Stop $undo) @("decision-changed ${shop}:3")
    Edit-Text $undo $shop 'Proposed' 'Accepted'
    Assert-Rules 'accepted by the agent a third time' (Invoke-Stop $undo) @("decision-accepted ${shop}:3")
    Edit-Text $undo $shop 'Autoloads: Shop' 'Autoloads: Shop, Bank'
    Assert-Rules 'a decision it had accepted, edited' (Invoke-Stop $undo) @("decision-changed ${shop}:3")
    Edit-Text $undo $shop 'Autoloads: Shop, Bank' 'Autoloads: Shop'
    Assert-Rules 'and the edit taken back' (Invoke-Stop $undo) @()
    Edit-Text $undo $project '[autoload]' "[autoload]`n`nShop=`"*res://shop.gd`""
    Assert-Rules 'its autoload' (Invoke-Stop $undo) @()
    Edit-Text $undo $shop 'Accepted' 'Proposed'
    Assert-Rules 'withdrawn with its autoload left' (Invoke-Stop $undo) @("decision-changed ${shop}:3", "autoload-undecided ${project}:9")
    Edit-Text $undo $gdd '2. One number on screen: the score.' "2. One number on screen.`n3. It is the score."
    Assert-Rules 'a pillar split in two' (Invoke-Stop $undo) @("pillar-changed ${gdd}:11")
    Edit-Text $undo $gdd "2. One number on screen.`n3. It is the score." '2. One number on screen: the score.'
    Assert-Rules 'and put together again' (Invoke-Stop $undo) @()
    # To an older branch, with work of its own on it: what only the other branch had is not lost.
    $switch = New-Game 'switch'
    Invoke-Git $switch @('checkout', '-q', '-b', 'feature')
    Edit-Text $switch $gdd 'nothing is bought' 'little is bought'
    Set-Text $switch $shop "# 0002. Shop`n`nStatus: Accepted`n"
    Invoke-Git $switch @('add', '-A')
    Invoke-Git $switch @('commit', '-qm', 'feature')
    foreach ($n in 1, 2) { $null = Invoke-Stop $switch }
    Invoke-Git $switch @('checkout', '-q', '-b', 'fix', 'main')
    Set-Text $switch 'game.gd' "extends Node`nvar a := 1`n"
    Invoke-Git $switch @('commit', '-qam', 'fix')
    Assert-Rules 'a new branch from an older one' (Get-Rules $switch) @()
    Edit-Text $switch $gdd 'One number' 'Two numbers'
    Assert-Rules 'and a pillar reworded there' (Get-Rules $switch) @("pillar-changed ${gdd}:11")
    # A merge excuses only what the merged branch changed, not the loss of what it never had.
    $merge = New-Game 'merge'
    Invoke-Git $merge @('checkout', '-q', '-b', 'feature')
    Edit-Text $merge $gdd 'the score.' "the score.`n3. Runs are short."
    Edit-Text $merge $gdd '## Changes' "### F3 Ghosts`nPriority: must`nFun: challenge`n`n## Changes"
    Set-Text $merge 'test/test_ghosts.gd' "extends GutTest # GDD:F3`n"
    Set-Text $merge 'docs/decisions/0002-net.md' "# 0002. Net`n`nStatus: Accepted`n"
    Invoke-Git $merge @('add', '-A')
    Invoke-Git $merge @('commit', '-qm', 'feature')
    foreach ($n in 1, 2) { $null = Invoke-Stop $merge }
    Invoke-Git $merge @('checkout', '-q', 'main')
    Set-Text $merge 'readme.txt' 'x'
    Invoke-Git $merge @('add', '-A')
    Invoke-Git $merge @('commit', '-qm', 'unrelated')
    Invoke-Git $merge @('checkout', '-q', 'feature')
    $null = Invoke-Stop $merge
    Invoke-Git $merge @('merge', '-q', '--no-edit', 'main')
    Edit-Text $merge $gdd "`n3. Runs are short." ''
    Remove-Item -LiteralPath (Join-Path $merge 'test/test_ghosts.gd'), (Join-Path $merge 'docs/decisions/0002-net.md')
    Assert-Rules "losses beside a merge that did not make them" (Invoke-Stop $merge) @("pillar-changed ${gdd}:12", 'must-untested test/test_ghosts.gd:1', 'decision-removed docs/decisions/0002-net.md:3')
    # Pushed to its own branch from here, without a record: still not the owner's.
    $pushed = Join-Path $temp 'pushed.git'
    & git clone -q --bare $merge $pushed 2>$null
    Invoke-Git $merge @('checkout', '-q', '--', '.')
    Invoke-Git $merge @('remote', 'add', 'origin', $pushed)
    Invoke-Git $merge @('fetch', '-q', 'origin', 'main:refs/remotes/origin/main')
    Edit-Text $merge $gdd 'nothing is bought' 'little is bought'
    Invoke-Git $merge @('commit', '-qam', 'reworded')
    Invoke-Git $merge @('push', '-q', 'origin', 'feature')
    Remove-Item -LiteralPath (Get-DesignStateFile $merge)
    Assert-Rules 'pushed to its own branch from here, no record' (Get-Rules $merge) @("pillar-changed ${gdd}:9", 'decision-accepted docs/decisions/0002-net.md:3')
    # A renamed decision vouches for one new file only, the one with its text.
    $pairs = New-Game 'pairs'
    $null = Invoke-Stop $pairs
    Invoke-Git $pairs @('mv', $adr, 'docs/decisions/0001-z-state.md')
    Set-Text $pairs 'docs/decisions/0001-shop.md' "# 0001. Shop`n`nStatus: Proposed`nAutoloads: Shop`n"
    Assert-Rules 'a decision renamed beside a proposed one of its number' (Get-Rules $pairs) @()
    Edit-Text $pairs 'docs/decisions/0001-shop.md' 'Proposed' 'Accepted'
    Edit-Text $pairs $project '[autoload]' "[autoload]`n`nShop=`"*res://shop.gd`""
    Assert-Rules 'a decision renamed beside an accepted one of its number' (Get-Rules $pairs) @('decision-accepted docs/decisions/0001-shop.md:3')
    # Two decisions with one number, as two branches make: the accepted one is untouched, and a second accepted one is new.
    Set-Text $stands 'docs/decisions/0001-another.md' "# 0001. Another`n`nStatus: Proposed`n"
    Assert-Rules 'a second decision 0001' (Invoke-Stop $stands) @()
    Edit-Text $stands 'docs/decisions/0001-another.md' 'Proposed' 'Accepted'
    Assert-Rules 'the second decision 0001 accepted' (Invoke-Stop $stands) @('decision-accepted docs/decisions/0001-another.md:3')
    # A record that is valid JSON with something else in it counts as none.
    $file = Get-DesignStateFile $stands
    $broken = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json -AsHashtable -DateKind String
    $broken['record']['decisions'] = @{ '0001-state' = 'x' }; $broken['record']['gdd'] = 'x'
    [System.IO.File]::WriteAllText($file, ($broken | ConvertTo-Json -Depth 10 -Compress))
    $null = Invoke-Stop $stands
    Assert-Rules 'a partly damaged record, replaced' (Invoke-Stop $stands) @()

    # ---- Where the design is ----
    $below = New-Game 'below' -Project 'game' -Docs ''
    if (-not (Test-Path -LiteralPath (Join-Path $below 'docs/GDD.md'))) { throw 'the test wanted docs/ at the root' }
    Edit-Text $below $gdd 'nothing is bought' 'little is bought'
    Remove-Item -LiteralPath (Join-Path $below $adr)
    Edit-Text $below 'game/project.godot' '[autoload]' "[autoload]`n`nShop=`"*res://shop.gd`""
    Assert-Rules 'a GDD at the repository root' (Get-Rules (Join-Path $below 'game')) @("pillar-changed ${gdd}:9", "decision-removed ${adr}:3", 'autoload-undecided game/project.godot:9')
    Set-Text $below '.gdignore' ''
    Assert-Rules 'a root that is no game' (Get-Rules (Join-Path $below 'game')) @()

    # Without git there is only the record of the last stop.
    $plain = New-Game 'plain' -NoGit
    Assert-Rules 'no git, the first stop' (Invoke-Stop $plain) @()
    Edit-Text $plain $gdd 'nothing is bought' 'little is bought'
    Remove-Item -LiteralPath (Join-Path $plain 'test/test_score.gd')
    Assert-Rules 'no git' (Invoke-Stop $plain) @("pillar-changed ${gdd}:9", 'must-untested test/test_score.gd:3')
    Assert-Rules 'no git, the next stop' (Invoke-Stop $plain) @()
    Set-Text $plain '.godot/hyperdot-design.json' '{ damaged'
    Assert-Rules 'a damaged record' (Invoke-Stop $plain) @()

    # A jam's GDD has no pillars; its cut list holds the rejected ideas.
    $jam = New-Game 'jam' -Gdd ((Get-Content -LiteralPath (Join-Path $root 'ci/godot/templates/GDD-jam.md') -Raw) -replace '(?m)^1\.\s*$', "1. Ghosts`n`n- 2026-12-01, rejected: online scores: no server")
    Edit-Text $jam $gdd '1. Ghosts' '1. More ghosts'
    Assert-Rules 'a jam GDD, its cut list reordered' (Get-Rules $jam) @()
    Edit-Text $jam $gdd '- 2026-12-01, rejected: online scores: no server' ''
    $rules = @(Get-Rules $jam)
    if ($rules.Count -ne 1 -or $rules[0] -notlike "rejected-changed ${gdd}:*") { $failures += "a jam's rejected idea removed: [$($rules -join ', ')]" }

    # No GDD and no decisions: no report at all, whatever the autoloads do, and nothing is written.
    $bare = New-Game 'bare'
    Invoke-Git $bare @('rm', '-rq', 'docs')
    Invoke-Git $bare @('commit', '-qm', 'no design')
    Edit-Text $bare $project '[autoload]' "[autoload]`n`nShop=`"*res://shop.gd`""
    if ($null -ne (Get-DesignReport $bare)) { $failures += 'a game without a design record should have no report' }

    # ---- The Stop hook ----
    # Its answer for a folder: the block's reason or the message to the user, '' when it says nothing.
    $stop = { param([string]$Cwd, [switch]$Again)
        $out = [ordered]@{ cwd = $Cwd; session_id = 's'; stop_hook_active = [bool]$Again } | ConvertTo-Json -Depth 5 -Compress | pwsh -NoProfile -NonInteractive -File $hook
        $text = (@($out) -join "`n").Trim()
        if (-not $text) { return '' }
        $doc = $text | ConvertFrom-Json -AsHashtable
        if ($doc['decision']) { return "block: $($doc['reason'])" }
        return "message: $($doc['systemMessage'])"
    }
    # A passing full test run of the game as it is now.
    $test = { param([string]$Game)
        $now = (Get-Date).ToUniversalTime().ToString('o')
        $line = [ordered]@{ time = $now; started = $now; command = 'test'; ok = $true; code = ''; scope = [ordered]@{ runners = @('gut'); filter = ''; full = $true }; tree = (Get-WorkingTreeId $Game) }
        Add-Content -LiteralPath (Join-Path $Game '.godot/hyperdot-history.jsonl') -Value ($line | ConvertTo-Json -Compress -Depth 4)
    }
    $game = New-Game 'hook'
    & $test $game
    $answer = & $stop $game
    if ($answer) { $failures += "hook, nothing changed: $answer" }
    Edit-Text $game $gdd 'nothing is bought' 'little is bought'
    Edit-Text $game $project '[autoload]' "[autoload]`n`nShop=`"*res://shop.gd`""
    # The full test run that the turn needs passes first, and its tree holds the change.
    & $test $game
    $answer = & $stop $game
    foreach ($part in '^block: The game''s design record changed', 'docs/GDD\.md:9 \(before the change\): pillar changed or removed: "Skill decides everything', 'project\.godot:9: new autoload Shop') {
        if ($answer -notmatch $part) { $failures += "hook after a green test: should match '$part': $answer" }
    }
    if ($answer -match 'Game files changed') { $failures += "hook after a green test: the tests are not due: $answer" }
    foreach ($again in $true, $false) { $answer = & $stop $game -Again:$again; if ($answer) { $failures += "hook, said once: $answer" } }
    # Both gates due: one message. Then neither is.
    Set-Text $game 'game.gd' "extends Node`nvar b := 1`n"
    Remove-Item -LiteralPath (Join-Path $game $adr)
    $answer = & $stop $game
    if ($answer -notmatch '(?s)^block: Game files changed.*design record changed.*accepted decision 0001') { $failures += "hook, both gates in one message: $answer" }
    $answer = & $stop $game -Again
    if ($answer) { $failures += "hook, both said once: $answer" }
    # Switched off alone; a record that cannot be kept is told without blocking, or it would block every stop.
    & $test $game
    Edit-Text $game $gdd 'One number' 'Two numbers'
    $env:HYPERDOT_DESIGN_GATE = 'off'
    $answer = & $stop $game
    $env:HYPERDOT_DESIGN_GATE = $null
    if ($answer) { $failures += "hook, the design gate off: $answer" }
    $state = Get-DesignStateFile $game
    Remove-Item -LiteralPath $state
    New-Item -ItemType Directory -Force (Join-Path $state 'in-the-way') | Out-Null
    foreach ($n in 1, 2) { $answer = & $stop $game; if ($answer -notmatch '(?s)^message: .*design record changed.*Not kept') { $failures += "hook, a record that cannot be kept ($n): $answer" } }
    # Two games that share the GDD at the root: each change is said once.
    $both = New-Game 'both' -Project 'one' -Docs ''
    Copy-Item -LiteralPath (Join-Path $both 'one') -Destination (Join-Path $both 'two') -Recurse
    Invoke-Git $both @('add', '-A')
    Invoke-Git $both @('commit', '-qm', 'two games')
    foreach ($name in 'one', 'two') { & $test (Join-Path $both $name) }
    Edit-Text $both $gdd 'nothing is bought' 'little is bought'
    $answer = & $stop $both
    if ([regex]::Matches($answer, 'pillar changed').Count -ne 1) { $failures += "hook, two games with one GDD: $answer" }
    & $test $bare
    $answer = & $stop $bare
    if ($answer -or (Test-Path -LiteralPath (Get-DesignStateFile $bare))) { $failures += "hook, a game without a design: $answer" }

    # ---- status ----
    $game = New-Game 'status'
    Set-Text $game 'architecture.json' '{ "rules": { "parent-path": "error" } }'
    Set-Text $game 'test/flows/shop.flow.json' '{ "name": "shop", "scene": "res://main.tscn", "steps": [] }'
    $n = 1
    foreach ($check in 'review', 'architecture parent-path', 'test/flows/shop.flow.json', 'GDD:F9', 'architecture too-many-autoloads', 'architecture no-such-rule', 'test/flows/gone.flow.json', 'some day', '') {
        $n++
        $number = $n.ToString('0000', [cultureinfo]::InvariantCulture)
        Set-Text $game "docs/decisions/$number-c.md" "# $number. Case $n`n`nStatus: Accepted`n`n## Checks`n`n<!-- Check: not this -->`nCheck: $check`n"
    }
    Set-Text $game 'docs/decisions/0099-later.md' "# 0099. Later`n`nStatus: Proposed`n"
    Invoke-Git $game @('add', '-A')
    Invoke-Git $game @('commit', '-qm', 'decisions')
    Edit-Text $game $gdd 'One number' 'Two numbers'
    $doc = (& pwsh -NoProfile -NonInteractive -File $kit status -Json -Quiet -Project $game) -join "`n" | ConvertFrom-Json -AsHashtable
    $warned = @($doc['warnings'] | Where-Object { $_ -match 'keeps nothing|name no check|Design record' })
    $patterns = 'Decision 0005 .*GDD:F9" keeps nothing: no test is tagged', "0006 .*sets 'too-many-autoloads' to 'warning'", "0007 .*no rule 'no-such-rule'", '0008 .*no such file', '0009 .*none of',
        '^1 accepted decision\(s\) name no check \(0010\)', 'Design record changed, not shown to the owner yet: docs/GDD\.md:11 \(before the change\): pillar'
    foreach ($pattern in $patterns) { if (@($warned -match $pattern).Count -ne 1) { $failures += "status should warn once '$pattern': $($warned -join ' | ')" } }
    if ($warned.Count -ne $patterns.Count) { $failures += "status gave $($warned.Count) design warnings, expected $($patterns.Count): $($warned -join ' | ')" }
    if ($doc['design']['changes'].Count -ne 1 -or $doc['design']['changes'][0]['rule'] -ne 'pillar-changed') { $failures += "status design: $($doc['design'] | ConvertTo-Json -Depth 5 -Compress)" }
    $first = @($doc['decisions'])[0]
    if ((@($first['autoloads']) -join ',') -ne 'Music' -or (@($first['checks']) -join ',') -ne 'GDD:F1') { $failures += "status decisions: $($first | ConvertTo-Json -Depth 5 -Compress)" }
    if (@($doc['gdd']['pillars']).Count -ne 2) { $failures += "status gdd.pillars: $($doc['gdd']['pillars'] -join ' | ')" }
    if (Test-Path -LiteralPath (Get-DesignStateFile $game)) { $failures += 'status must only read: it kept a record' }
    $doc = (& pwsh -NoProfile -NonInteractive -File $kit status -Json -Quiet -Project $bare) -join "`n" | ConvertFrom-Json -AsHashtable
    if ($null -ne $doc['design']) { $failures += 'status design should be null without a design record' }
} finally {
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Host "FAIL: $_" }
    exit 1
}
Write-Host "Design gate self-test passed ($planted planted changes, $legitimate legitimate edits)"
exit 0
