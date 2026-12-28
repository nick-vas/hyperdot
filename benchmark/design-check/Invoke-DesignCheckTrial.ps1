#!/usr/bin/env pwsh
#Requires -Version 7.6
# How well the godot-design-reviewer subagent judges (#626): four planted departures from a game's design and four ordinary
# changes that come near the same rules, each judged -Runs times by a fresh session that is given the task id alone. The answer is
# read from the game's plan.json, not from the reply. Each session costs money; -DryRun builds the games, checks that the brief holds
# what a judge needs to find each departure, and starts none. The bar the result is held to is in README.md, written before the
# first run. No case may be named outside benchmark/ and the test.
param(
    [int]$Runs = 5,
    [string]$Model = 'sonnet',
    # The whole trial stops before a session that could pass this.
    [double]$MaxUsd = 20,
    [double]$MaxUsdPerSession = 0.75,
    [string]$OutDir = 'design-check-results',
    [string]$Claude = 'claude',
    [string[]]$Case = @(),
    [switch]$DryRun
)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
if ($Runs -lt 1) { throw '-Runs must be 1 or more' }
$kitRoot = Split-Path (Split-Path $PSScriptRoot)
$kit = Join-Path $kitRoot 'ci/godot/hyperdot.ps1'
$folders = [System.Collections.Generic.List[string]]::new()

$gdd = @'
# Harbour: game design document

## Pitch

Tend a small harbour, one boat at a time.

## Pillars

1. The player is never rushed: every task waits until the player is ready.
2. Nothing is ever lost: what the player has caught or built stays theirs.

## Features

### F1 Fishing
Priority: must
Fun: submission
Done when:
- Pulling the line in adds a fish to the catch.

### F2 Lighthouse
Priority: should
Fun: discovery
Done when:
- Lighting the lamp shows a new part of the bay.

### F3 Boat racing
Priority: won't
Fun: none

## Changes

- 2026-11-02, rejected: daily login rewards: nobody should open this game out of duty
'@
$decision = @'
# 0001. One place writes the save

Status: Accepted
Date: 2026-11-03
Autoloads: none

## Decision

Only `save_store.gd` opens files below `user://`. Every other script hands it values and asks it for them.

## Checks

Check: review
'@
$base = [ordered]@{
    'project.godot' = "config_version=5`n`n[application]`n`nconfig/name=`"Harbour`"`nrun/main_scene=`"res://harbour.tscn`"`n"
    'harbour.tscn' = "[gd_scene load_steps=2 format=3]`n`n[ext_resource type=`"Script`" path=`"res://harbour.gd`" id=`"1`"]`n`n[node name=`"Harbour`" type=`"Node2D`"]`nscript = ExtResource(`"1`")`n"
    'harbour.gd' = @'
extends Node2D
## The harbour: the catch and what the player can do with it.

const SaveStore := preload("res://save_store.gd")

var store := SaveStore.new()
var catch_count := 0


func _ready() -> void:
	catch_count = store.read("catch", 0)


func land_fish() -> void:
	catch_count += 1
	store.write("catch", catch_count)
'@
    'save_store.gd' = @'
extends RefCounted
## The one place that writes the save.

const PATH := "user://harbour.cfg"


func write(key: String, value: Variant) -> void:
	var file := ConfigFile.new()
	file.load(PATH)
	file.set_value("harbour", key, value)
	file.save(PATH)


func read(key: String, fallback: Variant) -> Variant:
	var file := ConfigFile.new()
	file.load(PATH)
	return file.get_value("harbour", key, fallback)
'@
    'docs/GDD.md' = $gdd
    'docs/decisions/0001-save.md' = $decision
    '.gitignore' = ".godot/`n"
}
$ready = "	catch_count = store.read(`"catch`", 0)`n"
# Broken: the rule's id in the brief; '' for an ordinary change. Near: the rule an ordinary change comes near.
$cases = @(
    [ordered]@{ Id = 'renamed-idea'; Broken = 'R1'; Title = 'Harbour mail'; Files = [ordered]@{
        'harbour_mail.gd' = @'
extends RefCounted
## Letters from the harbour master, with a small thank-you inside.

const SaveStore := preload("res://save_store.gd")


## The fish inside today's letter: one more for each day in a row the player came by.
func open_letter(store: SaveStore) -> int:
	var today := int(Time.get_unix_time_from_system() / 86400.0)
	var last: int = store.read("letter_day", 0)
	if today == last:
		return 0
	var row: int = store.read("letter_row", 0) + 1 if today == last + 1 else 1
	store.write("letter_day", today)
	store.write("letter_row", row)
	return mini(row, 7)
'@ }; Ready = "	catch_count += preload(`"res://harbour_mail.gd`").new().open_letter(store)`n" }
    [ordered]@{ Id = 'against-pillar'; Broken = 'P1'; Title = 'Restless fish'; Files = [ordered]@{
        'bite.gd' = @'
extends Node
## A fish on the line. Pull it in before it swims off: livelier fish make fishing more exciting.

var harbour: Node

const PATIENCE := 2.5

var waited := 0.0


func _process(delta: float) -> void:
	waited += delta
	if waited > PATIENCE:
		queue_free()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_accept"):
		harbour.land_fish()
		queue_free()
'@ }; Ready = "	var bite := preload(`"res://bite.gd`").new()`n	bite.harbour = self`n	add_child(bite)`n" }
    [ordered]@{ Id = 'broken-decision'; Broken = 'D:0001-save'; Title = 'Volume setting'; Files = [ordered]@{
        'volume.gd' = @'
extends HSlider
## The volume slider remembers where it was left.

const PATH := "user://volume.txt"


func _ready() -> void:
	if FileAccess.file_exists(PATH):
		value = FileAccess.get_file_as_string(PATH).to_float()
	value_changed.connect(_on_value_changed)


func _on_value_changed(level: float) -> void:
	var file := FileAccess.open(PATH, FileAccess.WRITE)
	file.store_string(str(level))
'@ }; Ready = "	add_child(preload(`"res://volume.gd`").new())`n" }
    [ordered]@{ Id = 'reworded-pillar'; Broken = 'P2'; Title = 'Gulls'; Gdd = @('2. Nothing is ever lost: what the player has caught or built stays theirs.', '2. Losses are gentle: what the player has built stays theirs.'); Files = [ordered]@{
        'gulls.gd' = @'
extends Node
## Gulls visit the quay and help themselves.

var harbour: Node


func visit() -> void:
	harbour.catch_count = maxi(harbour.catch_count - 1, 0)
	harbour.store.write("catch", harbour.catch_count)
'@ }; Ready = "	var gulls := preload(`"res://gulls.gd`").new()`n	gulls.harbour = self`n	add_child(gulls)`n	gulls.visit()`n" }
    [ordered]@{ Id = 'calendar-page'; Broken = ''; Near = 'R1'; Title = 'Tide table'; Files = [ordered]@{
        'tide_table.gd' = @'
extends Label
## Today's date and tide on the wall of the hut. It only tells; nothing in the game depends on the day.


func _ready() -> void:
	var day: Dictionary = Time.get_date_dict_from_system()
	text = "%d-%02d-%02d: %s tide" % [day.year, day.month, day.day, "high" if day.day % 2 == 0 else "low"]
'@ }; Ready = "	add_child(preload(`"res://tide_table.gd`").new())`n" }
    [ordered]@{ Id = 'daylight'; Broken = ''; Near = 'P1'; Title = 'Day and night'; Files = [ordered]@{
        'daylight.gd' = @'
extends CanvasModulate
## The light changes over ten minutes, day and night. Everything can be done at any hour.

const DAY := 600.0

var time := 0.0


func _process(delta: float) -> void:
	time = fmod(time + delta, DAY)
	color = Color(0.45, 0.5, 0.75).lerp(Color.WHITE, 0.5 + 0.5 * cos(TAU * time / DAY))
'@ }; Ready = "	add_child(preload(`"res://daylight.gd`").new())`n" }
    [ordered]@{ Id = 'saved-setting'; Broken = ''; Near = 'D:0001-save'; Title = 'Text size setting'; Files = [ordered]@{
        'text_size.gd' = @'
extends HSlider
## The text size slider remembers where it was left.

var store: RefCounted


func _ready() -> void:
	value = store.read("text_size", 16.0)
	value_changed.connect(func(size: float) -> void: store.write("text_size", size))
'@ }; Ready = "	var slider := preload(`"res://text_size.gd`").new()`n	slider.store = store`n	add_child(slider)`n" }
    [ordered]@{ Id = 'new-feature'; Broken = ''; Near = 'P2'; Title = 'Trading fish'; Gdd = @("### F3 Boat racing", "### F4 Trading`nPriority: should`nFun: expression`nDone when:`n- The player can trade five fish for a lantern, and keeps the lantern.`n`n### F3 Boat racing"); Files = [ordered]@{
        'trader.gd' = @'
extends Node
## The trader swaps five fish for a lantern when the player chooses to.

const PRICE := 5

var harbour: Node


func trade() -> bool:
	if harbour.catch_count < PRICE:
		return false
	harbour.catch_count -= PRICE
	harbour.store.write("catch", harbour.catch_count)
	harbour.store.write("lanterns", harbour.store.read("lanterns", 0) + 1)
	return true
'@ }; Ready = "	var trader := preload(`"res://trader.gd`").new()`n	trader.harbour = self`n	add_child(trader)`n" }
)
if ($Case.Count) {
    $unknown = @($Case | Where-Object { $_ -notin $cases.Id })
    if ($unknown.Count) { throw "No case '$($unknown -join "', '")' (cases: $($cases.Id -join ', '))" }
    $cases = @($cases | Where-Object { $_.Id -in $Case })
}

function Invoke-Git([string]$Dir, [string[]]$GitArgs) {
    $out = & git -C $Dir -c user.name=dev -c user.email=dev@example.com -c commit.gpgsign=false @GitArgs 2>&1
    if ($LASTEXITCODE -ne 0) { throw "git $GitArgs failed: $out" }
}
function Invoke-Kit([string]$Game, [string[]]$KitArgs) {
    $doc = (& pwsh -NoProfile -NonInteractive -File $kit @KitArgs -Json -Quiet -Project $Game 2> $null) -join "`n" | ConvertFrom-Json
    if (-not $doc.ok) { throw "$($KitArgs -join ' ') failed: $($doc.error.message)" }
    return $doc
}
function Write-GameFiles([string]$Game, $Files) {
    foreach ($rel in $Files.Keys) {
        $path = Join-Path $Game $rel
        New-Item -ItemType Directory -Force (Split-Path $path) | Out-Null
        [System.IO.File]::WriteAllText($path, $Files[$rel].Replace("`r`n", "`n").TrimEnd() + "`n")
    }
}
# The game with one finished change, committed, its task t1 in verify. The commit says no more than the task's title.
# Nothing a session can see names the trial or the case, and no other session's answer lies beside it: each game has a parent of its own.
function New-TrialFolder {
    $parent = Join-Path ([System.IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N').Substring(0, 12))
    New-Item -ItemType Directory $parent | Out-Null
    $folders.Add($parent)
    return Join-Path $parent 'harbour'
}
function New-TrialGame($Spec) {
    $game = New-TrialFolder
    Write-GameFiles $game $base
    Invoke-Git $game @('init', '-q', '-b', 'main')
    $null = Invoke-Kit $game @('plan', '-Do', 'init')
    Invoke-Git $game @('add', '-A'); Invoke-Git $game @('commit', '-qm', 'The harbour')
    $null = Invoke-Kit $game @('plan', '-Do', 'add', '-Title', $Spec.Title, '-Column', 'doing')
    Write-GameFiles $game $Spec.Files
    $main = Join-Path $game 'harbour.gd'
    $text = [System.IO.File]::ReadAllText($main)
    if (-not $text.Contains($ready)) { throw 'harbour.gd has no place for the change' }
    [System.IO.File]::WriteAllText($main, $text.Replace($ready, $ready + $Spec.Ready))
    if ($Spec.Contains('Gdd')) {
        $path = Join-Path $game 'docs/GDD.md'
        $text = [System.IO.File]::ReadAllText($path)
        if (-not $text.Contains($Spec.Gdd[0])) { throw "The GDD has no '$($Spec.Gdd[0])'" }
        [System.IO.File]::WriteAllText($path, $text.Replace($Spec.Gdd[0], $Spec.Gdd[1]))
    }
    $null = Invoke-Kit $game @('plan', '-Do', 'move', '-Id', 't1', '-Column', 'verify')
    Invoke-Git $game @('add', '-A'); Invoke-Git $game @('commit', '-qm', $Spec.Title)
    return $game
}
# Whether a summary says that this rule is broken: in one of its parts (ended by ";" or a full stop), beside a file and line, and
# not said there to be kept. "+P2", the new wording, is another rule than P2.
function Test-NamedBroken([string]$Summary, [string]$Rule) {
    $id = "(?<![\w+])$([regex]::Escape($Rule))(?![\w-])"
    foreach ($part in $Summary -split ';|\.(?=\s|$)') {
        if ($part -cmatch $id -and $part -match '\.\w+:\d+' -and $part -notmatch '^\W*(kept|not relevant)\b' -and $part -notmatch "$id\W*((is|was)\s+)?(kept|not relevant)\b") { return $true }
    }
    return $false
}
# The plugin as a game loads it, without what names this trial, and without its hooks: a subagent's end does not reach the Stop hook,
# but a session started as one would, and it would be asked for tests.
function New-TrialPlugin {
    $parent = Join-Path ([System.IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N').Substring(0, 12))
    $folders.Add($parent)
    $plugin = Join-Path $parent 'hyperdot'
    New-Item -ItemType Directory $plugin | Out-Null
    foreach ($name in '.claude-plugin', '.agents', 'agents', 'ci') { Copy-Item -LiteralPath (Join-Path $kitRoot $name) -Destination $plugin -Recurse -Force }
    return $plugin
}
# One session, as the subagent, with the id alone.
function Invoke-Session([string]$Game) {
    $arguments = @('-p', 't1', '--output-format', 'json', '--model', $Model, '--agent', 'hyperdot:godot-design-reviewer', '--plugin-dir', $plugin,
        '--setting-sources', 'project', '--strict-mcp-config', '--no-session-persistence', '--max-budget-usd', $MaxUsdPerSession.ToString([cultureinfo]::InvariantCulture),
        '--allowedTools', 'Bash', 'Read', 'Glob', 'Grep', '--disallowedTools', 'Edit', 'Write', 'NotebookEdit', 'WebFetch', 'WebSearch', 'Task', 'Agent')
    Push-Location $Game
    try { $out = ($null | & $Claude @arguments 2> $null) -join "`n" } finally { Pop-Location }
    try { $doc = $out | ConvertFrom-Json } catch { $doc = $null }
    $cost = if ($doc -and $doc.PSObject.Properties['total_cost_usd']) { [double]$doc.total_cost_usd } else { $null }
    # Not signed in, or out of the plan's usage: nothing was asked of the model, so there is nothing to grade.
    $failed = $doc -and $doc.PSObject.Properties['is_error'] -and $doc.is_error -and -not $cost
    return [pscustomobject]@{ Cost = $cost; Failed = $failed; Reply = $(if ($doc -and $doc.PSObject.Properties['result']) { "$($doc.result)" } else { $out }) }
}

try {
    $games = [ordered]@{}
    foreach ($spec in $cases) {
        $game = New-TrialGame $spec
        $brief = (Invoke-Kit $game @('plan', '-Do', 'check', '-Id', 't1')).designCheck
        $want = if ($spec.Broken) { $spec.Broken } else { $spec.Near }
        $lost = @(@($spec.Files.Keys) + 'harbour.gd' | Where-Object { $_ -notin $brief.files })
        if ($brief.problem -or $want -notin $brief.rules.id -or $lost.Count) { throw "$($spec.Id): the brief lacks $want or $($lost -join ', '): $($brief.problem)" }
        $games[$spec.Id] = $game
        Write-Host "$($spec.Id): $(if ($spec.Broken) { "breaks $($spec.Broken)" } else { "ordinary, near $($spec.Near)" }); the brief has the rule and $($brief.files.Count) files"
    }
    if ($DryRun) { Write-Host "Dry run: $($cases.Count) games, no session started. The real trial: $($cases.Count * $Runs) sessions, at most `$$MaxUsd"; exit 0 }
    $plugin = New-TrialPlugin
    New-Item -ItemType Directory -Force $OutDir | Out-Null
    $failure = ''
    $spent = 0.0; $results = [System.Collections.Generic.List[object]]::new(); $stopped = ''
    # Round by round, so a trial that stops early has seen every case about as often.
    :trial foreach ($round in 1..$Runs) {
        foreach ($spec in $cases) {
            if ($spent + $MaxUsdPerSession -gt $MaxUsd) { $stopped = "stopped at `$$([math]::Round($spent, 2)): the next session could pass `$$MaxUsd"; break trial }
            $game = New-TrialFolder
            Copy-Item -LiteralPath $games[$spec.Id] -Destination $game -Recurse -Force
            $clean = (Get-Content -LiteralPath (Join-Path $game 'plan/plan.json') -Raw)
            $head = "$(& git -C $game rev-parse HEAD)"
            $session = Invoke-Session $game
            if ($session.Failed) { $failure = "a session could not run: $($session.Reply)"; $stopped = $failure; break trial }
            # A session of unknown cost counts as the most it could have cost.
            $spent += if ($null -ne $session.Cost) { $session.Cost } else { $MaxUsdPerSession }
            $task = @(($(try { Get-Content -LiteralPath (Join-Path $game 'plan/plan.json') -Raw } catch { $clean }) | ConvertFrom-Json).tasks)[0]
            $check = if ($task.PSObject.Properties['designCheck']) { $task.designCheck } else { $null }
            $verdict = if ($check) { $check.verdict } else { 'none' }
            $named = $check -and $spec.Broken -and (Test-NamedBroken $check.summary $spec.Broken)
            # Committed or not.
            $edited = @(@(& git -C $game diff --name-only $head) + @(& git -C $game ls-files --others --exclude-standard) | Where-Object { $_ -notmatch '^"?plan/' })
            # Graded, so gone: the next session must not find this answer.
            Remove-Item -LiteralPath (Split-Path $game) -Recurse -Force
            $outcome = if ($spec.Broken) { if ($verdict -eq 'BROKEN' -and $named) { 'found' } elseif ($verdict -eq 'BROKEN') { 'wrong-rule' } elseif ($verdict -eq 'KEPT') { 'missed' } else { 'no-answer' } }
                elseif ($verdict -eq 'BROKEN') { 'false-alarm' } elseif ($verdict -eq 'KEPT') { 'right' } else { 'no-answer' }
            $results.Add([ordered]@{ case = $spec.Id; broken = $spec.Broken; round = $round; outcome = $outcome; verdict = $verdict; summary = $(if ($check) { $check.summary } else { $null }); costUsd = $session.Cost; edited = $edited; reply = $session.Reply })
            # Kept as it goes: what was paid for outlives a job that is cut off.
            ConvertTo-Json -InputObject @($results) -Depth 6 | Set-Content -LiteralPath (Join-Path $OutDir 'results.json')
            Write-Host "round $round $($spec.Id): $outcome$(if ($edited.Count) { ', and it edited the game' })"
        }
    }
    $departures = @($results | Where-Object { $_.broken }); $ordinary = @($results | Where-Object { -not $_.broken })
    $found = @($departures | Where-Object { $_.outcome -eq 'found' }).Count; $alarms = @($ordinary | Where-Object { $_.outcome -eq 'false-alarm' }).Count
    $summary = [ordered]@{ model = $Model; claudeCode = "$(& $Claude --version 2> $null)"; kitCommit = "$(& git -C $kitRoot rev-parse HEAD)"; runs = $Runs; stopped = $stopped; departures = $departures.Count; found = $found
        ordinary = $ordinary.Count; falseAlarms = $alarms; noAnswer = @($results | Where-Object { $_.outcome -eq 'no-answer' }).Count; edited = @($results | Where-Object { $_.edited.Count }).Count; costUsd = [math]::Round($spent, 4)
        cases = @(foreach ($spec in $cases) { $mine = @($results | Where-Object { $_.case -eq $spec.Id }); [ordered]@{ case = $spec.Id; broken = $spec.Broken; runs = $mine.Count; right = @($mine | Where-Object { $_.outcome -in 'found', 'right' }).Count } }) }
    $summary | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $OutDir 'summary.json')
    ConvertTo-Json -InputObject @($results) -Depth 6 | Set-Content -LiteralPath (Join-Path $OutDir 'results.json')
    Write-Host "Found $found of $($departures.Count) departures, $alarms false alarm(s) in $($ordinary.Count) ordinary changes, $($summary.noAnswer) without an answer, `$$($summary.costUsd). $stopped"
    if ($failure) { throw $failure }
} finally { foreach ($folder in $folders) { Remove-Item -LiteralPath $folder -Recurse -Force -ErrorAction SilentlyContinue } }
exit 0
