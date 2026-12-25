#!/usr/bin/env pwsh
# Self-test of every Godot run the kit makes on a game whose shutdown never ends (tests/shot-hang-fixture: an autoload joins a
# thread that never stops in _exit_tree, #471; Test-ShotLateExit.ps1 covers shot). Each run must return soon after its done line,
# not at HYPERDOT_TIMEOUT; keep what it measured; and say that the game blocked its shutdown: lateExit for bench, audio -Mix,
# clip and credits, a late-exit warning for each test runner (validate, flows, smoke, juice, playthrough, textsize, layout). And a
# game that exits by itself reports none. Also a game that quits before its last frame, and one with a main loop of its own (#495);
# and `smoke` of a game that quits early and exits cleanly fails, unless it says it ends on purpose (#532). Needs Godot (GODOT_BIN, or the kit installs it), a display (Xvfb :99, DISPLAY=:99) and
# ffmpeg.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = [System.Collections.Generic.List[string]]::new()
$temp = Join-Path ([System.IO.Path]::GetTempPath()) "lateexit-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
$project = Join-Path $temp 'game'
New-Item -ItemType Directory -Force $project | Out-Null
Copy-Item -Path (Join-Path $PSScriptRoot 'shot-hang-fixture/*') -Destination $project -Recurse

# A scene with text, a button and the lines juice and playthrough wait for, as the main scene; and what each runner reads.
Set-Content -LiteralPath (Join-Path $project 'play.gd') -Encoding utf8 -Value @'
extends Control


func _ready() -> void:
	print("[juice] event hit 100")
	print("[juice] feedback flash 110")
	print("[Run] ending reached")
'@
Set-Content -LiteralPath (Join-Path $project 'play.tscn') -Encoding utf8 -Value @'
[gd_scene format=3]

[ext_resource type="Script" path="res://play.gd" id="1"]
[ext_resource type="AudioStream" path="res://tone.wav" id="2"]

[node name="Play" type="Control"]
layout_mode = 3
anchors_preset = 15
anchor_right = 1.0
anchor_bottom = 1.0
script = ExtResource("1")

[node name="Score" type="Label" parent="."]
offset_left = 300.0
offset_top = 300.0
offset_right = 860.0
offset_bottom = 400.0
theme_override_font_sizes/font_size = 64
text = "Score 10"

[node name="Start" type="Button" parent="."]
offset_left = 300.0
offset_top = 500.0
offset_right = 860.0
offset_bottom = 640.0
theme_override_font_sizes/font_size = 64
text = "Start"

[node name="Tone" type="AudioStreamPlayer" parent="."]
stream = ExtResource("2")
autoplay = true
'@
# Two seconds of a 440 Hz tone, for audio -Mix to measure.
$rate = 22050; $samples = $rate * 2
$wav = [System.IO.MemoryStream]::new(); $w = [System.IO.BinaryWriter]::new($wav)
$w.Write([Text.Encoding]::ASCII.GetBytes('RIFF')); $w.Write([int](36 + $samples * 2)); $w.Write([Text.Encoding]::ASCII.GetBytes('WAVEfmt '))
$w.Write([int]16); $w.Write([int16]1); $w.Write([int16]1); $w.Write([int]$rate); $w.Write([int]($rate * 2)); $w.Write([int16]2); $w.Write([int16]16)
$w.Write([Text.Encoding]::ASCII.GetBytes('data')); $w.Write([int]($samples * 2))
foreach ($i in 0..($samples - 1)) { $w.Write([int16](2250 * [math]::Sin(2 * [math]::PI * 440 * $i / $rate))) }
$w.Flush(); [System.IO.File]::WriteAllBytes((Join-Path $project 'tone.wav'), $wav.ToArray())
$godotFile = Join-Path $project 'project.godot'
(Get-Content -LiteralPath $godotFile -Raw) -replace 'run/main_scene="res://main.tscn"', 'run/main_scene="res://play.tscn"' | Set-Content -LiteralPath $godotFile -NoNewline
New-Item -ItemType Directory -Force (Join-Path $project 'tests') | Out-Null
Set-Content -LiteralPath (Join-Path $project 'tests/play.flow.json') -Encoding utf8 -Value '{ "name": "play shows its score", "scene": "res://play.tscn", "steps": [ { "wait": 1 }, { "assert": { "node": "Score", "prop": "text", "equals": "Score 10" } } ] }'
Set-Content -LiteralPath (Join-Path $project 'juice.json') -Encoding utf8 -Value '{ "frames": 60, "rules": [ { "event": "hit", "feedback": ["flash"], "withinMs": 100 } ] }'
Set-Content -LiteralPath (Join-Path $project 'playthrough.json') -Encoding utf8 -Value '{ "frames": 600, "expect": ["[Run] ending reached"] }'
Set-Content -LiteralPath (Join-Path $project 'assets.json') -Encoding utf8 -Value '{ "assets": [] }'

# Runs the kit with -Json; returns the result and how long it took.
function Invoke-Kit([string[]]$Arguments) {
    $err = Join-Path $temp "stderr-$([guid]::NewGuid().ToString('n').Substring(0, 6)).txt"
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $json = & pwsh -NoProfile -NonInteractive -File $kit @Arguments -Json 2>$err
    $seconds = $clock.Elapsed.TotalSeconds
    try { $result = $json | Out-String | ConvertFrom-Json }
    catch { throw "$($Arguments[0]) printed no JSON: $((Get-Content -LiteralPath $err -Raw) -replace '\s+$', '')" }
    return [pscustomobject]@{ Result = $result; Seconds = $seconds; Log = (Get-Content -LiteralPath $err -Raw) }
}
# Checks a command's lateExit: set, stopped by the kit, its message naming the cause.
function Test-LateExitField([string]$What, $Run) {
    $late = $Run.Result.PSObject.Properties['lateExit'] ? $Run.Result.lateExit : $null
    if (-not $late) { $failures.Add("${What}: lateExit should report the late exit: $($Run.Result | ConvertTo-Json -Depth 3 -Compress)"); return }
    if ($late.stopped -ne $true -or $late.graceSec -ne 10 -or $late.message -notmatch 'did not exit within 10 s.*blocks the game''s shutdown') {
        $failures.Add("${What}: lateExit should say the kit stopped Godot after the grace: $($late | ConvertTo-Json -Depth 3 -Compress)")
    }
}
# A time limit far above the grace, so returning in time can only be the grace's doing. Each run is one Godot start, its
# work and the 10 s grace: 90 s is far below the 300 s limit.
$env:HYPERDOT_TIMEOUT = '300'
try {
    $bench = Invoke-Kit @('bench', '-Project', $project, '-Headless', '-Seconds', '1', '-Warmup', '0', '-Results', (Join-Path $temp 'bench'))
    if (-not $bench.Result.ok -or -not $bench.Result.bench -or $bench.Result.bench.frames -le 0) { $failures.Add("bench should keep its result: $($bench.Result.error | ConvertTo-Json -Depth 4 -Compress)") }
    if ($bench.Seconds -gt 90) { $failures.Add("bench returned after $([int]$bench.Seconds) s, expected the grace after its result, not the time limit") }
    Test-LateExitField 'bench' $bench

    $mix = Invoke-Kit @('audio', '-Project', $project, '-Mix', '-Seconds', '1', '-Results', (Join-Path $temp 'audio'))
    if (-not $mix.Result.ok -or -not $mix.Result.audio.mix -or -not (Test-Path -LiteralPath $mix.Result.audio.mix.file)) { $failures.Add("audio -Mix should keep the mix: $($mix.Result.error | ConvertTo-Json -Depth 4 -Compress)") }
    elseif (@($mix.Result.audio.mix.buses).Count -eq 0) { $failures.Add('audio -Mix should have measured the buses before Godot was stopped') }
    if ($mix.Seconds -gt 90) { $failures.Add("audio -Mix returned after $([int]$mix.Seconds) s") }
    Test-LateExitField 'audio -Mix' $mix

    $clip = Invoke-Kit @('clip', '-Project', $project, '-Seconds', '1', '-Output', (Join-Path $temp 'clips'))
    if (-not $clip.Result.ok) { $failures.Add("clip should keep the clip: $($clip.Result.error | ConvertTo-Json -Depth 4 -Compress)") }
    else {
        $mp4 = $clip.Result.clip.mp4
        $frames = & ffprobe -v error -count_frames -select_streams v:0 -show_entries stream=nb_read_frames -of csv=p=0 $mp4
        # One second at the clip's 30 frames a second.
        if ([int]"$frames" -lt 28) { $failures.Add("the clip of a stopped Godot should hold its 30 frames, has $frames") }
    }
    if ($clip.Seconds -gt 90) { $failures.Add("clip returned after $([int]$clip.Seconds) s") }
    Test-LateExitField 'clip' $clip

    $credits = Invoke-Kit @('credits', '-Project', $project, '-Output', (Join-Path $temp 'credits'))
    if (-not $credits.Result.ok) { $failures.Add("credits should keep the engine's notices: $($credits.Result.error | ConvertTo-Json -Depth 4 -Compress)") }
    if ($credits.Seconds -gt 90) { $failures.Add("credits returned after $([int]$credits.Seconds) s") }
    Test-LateExitField 'credits' $credits

    $runners = 'validate', 'flows', 'smoke', 'juice', 'playthrough', 'textsize', 'layout'
    $test = Invoke-Kit @('test', '-Project', $project, '-Runners', ($runners -join ','), '-Results', (Join-Path $temp 'results'))
    foreach ($runner in $runners) {
        $r = @($test.Result.runnerResults | Where-Object { $_.runner -eq $runner })
        if ($r.Count -eq 0) { $failures.Add("test: no result for $runner"); continue }
        if (-not $r[0].ok) { $failures.Add("${runner}: a game that only hangs on quitting should pass: $(@($r[0].failures) | ConvertTo-Json -Depth 3 -Compress)") }
        $late = @($r[0].warnings | Where-Object { $_.rule -eq 'late-exit' })
        if ($late.Count -eq 0 -or $late[0].message -notmatch 'did not exit within 10 s') { $failures.Add("${runner}: a late-exit warning should say the game blocked its shutdown: $(@($r[0].warnings) | ConvertTo-Json -Depth 3 -Compress)") }
        # validate plays nothing, so it cannot say what a player sees; the runs of the game can (#615).
        elseif (($runner -eq 'validate') -eq ($late[0].message -match 'a player quitting waits for it too')) { $failures.Add("${runner}: the late-exit warning should $(if ($runner -eq 'validate') { 'not ' })say that a player waits: $($late[0].message)") }
    }
    # Seven runners, each a Godot start, its work and the grace: about 2 minutes, far from 7 times the time limit.
    if ($test.Seconds -gt 300) { $failures.Add("test returned after $([int]$test.Seconds) s, expected the grace after each runner, not the time limit") }

    # A game that quits by itself before the last frame (with an error code, which is lost), and one with a main loop of its own, which
    # must stay the main loop and keep its _init: the same grace (#495). Both treat GDScript's warnings as errors, and have an
    # autoload that takes every node added under the root for a scene of the game's and keeps itself last there.
    $odd = @{}
    foreach ($kind in 'early', 'loop') {
        $odd[$kind] = Join-Path $temp $kind
        Copy-Item -LiteralPath $project -Destination $odd[$kind] -Recurse
        Set-Content -LiteralPath (Join-Path $odd[$kind] 'watcher.gd') -Value @"
extends Node


func _enter_tree() -> void:
	if not get_tree().node_added.is_connected(_on_added):
		var _a: int = get_tree().node_added.connect(_on_added)
		var _b: int = get_tree().root.child_entered_tree.connect(_on_root_child)


func _on_added(node: Node) -> void:
	if node.get_parent() == get_tree().root and node != self and node.name != "Worker" and node is not Control:
		push_error("watcher: a node the game did not add: %s" % node.name)


func _on_root_child(node: Node) -> void:
	if node != self:
		_stay_last.call_deferred()


func _stay_last() -> void:
	var root: Window = get_tree().root
	root.remove_child(self)
	root.add_child(self)


func _ready() -> void:
	for i: int in 3:
		get_tree().root.add_child.call_deferred(Control.new())
"@
        $worker = Join-Path $odd[$kind] 'worker.gd'
        (Get-Content -LiteralPath $worker -Raw) -replace 'var _thread := ', 'var _thread: Thread = ' -replace '(?m)^\t_thread\.start\(', "`tvar _error: int = _thread.start(" | Set-Content -LiteralPath $worker -NoNewline
        $settings = Join-Path $odd[$kind] 'project.godot'
        $text = (Get-Content -LiteralPath $settings -Raw) -replace '(?m)^\[autoload\]\s*$', "[autoload]`n`nWatcher=`"*res://watcher.gd`""
        if ($text -notmatch 'watcher\.gd') { $failures.Add('the fixture has no [autoload] section to add the watcher to') }
        $strict = @(foreach ($w in 'return_value_discarded', 'unsafe_method_access', 'unsafe_property_access', 'unsafe_cast', 'unsafe_call_argument', 'untyped_declaration', 'inferred_declaration', 'shadowed_global_identifier') { "gdscript/warnings/$w=2" }) -join "`n"
        Set-Content -LiteralPath $settings -NoNewline -Value ($text + "`n[debug]`n`n$strict`n")
    }
    # A class of the game's with the name the kit's marker had.
    Set-Content -LiteralPath (Join-Path $odd.early 'run_marker.gd') -Value "class_name RunMarker`nextends Node"
    Add-Content -LiteralPath (Join-Path $odd.early 'play.gd') -Value "`n`nfunc _process(_delta: float) -> void:`n`tif Engine.get_process_frames() == 30:`n`t`tget_tree().quit(3)"
    Set-Content -LiteralPath (Join-Path $odd.loop 'base_loop.gd') -Value "class_name BaseLoop`nextends SceneTree`n`nvar who: String = `"nobody`"`n`n`nfunc _init() -> void:`n`twho = `"mine`""
    Set-Content -LiteralPath (Join-Path $odd.loop 'my_loop.gd') -Value "class_name MyLoop`nextends BaseLoop`n`n`nfunc _initialize() -> void:`n`tprint(`"[Loop] %s, with %s`" % [who, current_scene.name])"
    Set-Content -LiteralPath (Join-Path $odd.loop 'playthrough.json') -Value '{ "frames": 120, "expect": ["[Run] ending reached"] }'
    $scene = Join-Path $odd.loop 'play.tscn'
    (Get-Content -LiteralPath $scene -Raw) -replace '^\[gd_scene format=3\]', '[gd_scene format=3 uid="uid://b4playscene01"]' | Set-Content -LiteralPath $scene -NoNewline
    $settings = Join-Path $odd.loop 'project.godot'
    (Get-Content -LiteralPath $settings -Raw) -replace '(?m)^\[application\]\s*$', "[application]`n`nrun/main_loop_type=`"MyLoop`"" -replace 'run/main_scene="res://play.tscn"', 'run/main_scene="uid://b4playscene01"' | Set-Content -LiteralPath $settings -NoNewline
    $jobs = @(foreach ($kind in 'early', 'loop') {
            Start-ThreadJob -ArgumentList $kit, $odd[$kind], (Join-Path $temp "$kind-results") -ScriptBlock {
                param($Kit, $Game, $Results)
                & pwsh -NoProfile -NonInteractive -File $Kit test -Json -Project $Game -Runners 'smoke,playthrough' -Results $Results 2>$null | Out-String
            } })
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $outputs = @(foreach ($job in $jobs) { "$(Receive-Job -Job $job -Wait -AutoRemoveJob)" })
    if ($clock.Elapsed.TotalSeconds -gt 200) { $failures.Add("a game that quits early or has its own main loop held its runs for $([int]$clock.Elapsed.TotalSeconds) s") }
    foreach ($i in 0, 1) {
        $kind = ('early', 'loop')[$i]
        $doc = $outputs[$i] | ConvertFrom-Json
        if (-not $doc.PSObject.Properties['runnerResults']) { $failures.Add("${kind}: the kit ran nothing: $($outputs[$i])"); continue }
        foreach ($r in @($doc.runnerResults)) {
            $late = @($r.warnings | Where-Object { $_.rule -eq 'late-exit' })
            $said = @($r.failures | ForEach-Object { $_.message }) -join ' | '
            # smoke has nothing but the exit code to judge an early quit by; the playthrough has its milestones.
            $good = if ($kind -eq 'early' -and $r.runner -eq 'smoke') { -not $r.ok -and $said -match '^The game quit by itself at frame 30 and then blocked its shutdown.*exit code is unknown$' } else { $r.ok }
            if (-not $good -or $late.Count -ne 1 -or ($kind -eq 'early') -ne ($late[0].message -match 'of quitting by itself at frame 30')) { $failures.Add("${kind}: $($r.runner) should keep its result with a late-exit warning (smoke of an early quit fails and says why): $($r | ConvertTo-Json -Depth 4 -Compress)") }
        }
        if (@($doc.runnerResults).Count -ne 2) { $failures.Add("${kind}: smoke and playthrough should both have run: $($outputs[$i])") }
    }
    $loopLog = Get-Content -LiteralPath (Join-Path $temp 'loop-results/smoke/smoke.log') -Raw
    if (@([regex]::Matches($loopLog, '\[Loop\] mine, with Play')).Count -ne 1) { $failures.Add("the game's own main loop should run once, with its own _init and its main scene: $loopLog") }

    # A game that exits by itself reports no late exit.
    $fine = Join-Path $temp 'fine'
    Copy-Item -LiteralPath $project -Destination $fine -Recurse
    (Get-Content -LiteralPath (Join-Path $fine 'project.godot') -Raw) -replace '(?ms)\[autoload\].*?(?=\[rendering\])', '' | Set-Content -LiteralPath (Join-Path $fine 'project.godot') -NoNewline
    $plain = Invoke-Kit @('bench', '-Project', $fine, '-Headless', '-Seconds', '1', '-Warmup', '0', '-Results', (Join-Path $temp 'fine-bench'))
    if (-not $plain.Result.ok -or $null -ne $plain.Result.lateExit) { $failures.Add("bench of a game that exits should report lateExit null: $($plain.Result.lateExit | ConvertTo-Json -Depth 4 -Compress)") }
    $plainTest = Invoke-Kit @('test', '-Project', $fine, '-Runners', 'smoke,validate', '-Results', (Join-Path $temp 'fine-results'))
    if (-not $plainTest.Result.PSObject.Properties['runnerResults']) { throw "test of a game that exits ran nothing: $($plainTest.Result.error | ConvertTo-Json -Depth 4 -Compress)" }
    $plainLate = @($plainTest.Result.runnerResults | ForEach-Object { $_.warnings } | Where-Object { $_ -and $_.rule -eq 'late-exit' })
    if (-not $plainTest.Result.ok -or $plainLate.Count -gt 0) { $failures.Add("smoke and validate of a game that exits should pass with no late-exit warning: $($plainTest.Result.runnerResults | ConvertTo-Json -Depth 4 -Compress)") }

    # The same game quitting by itself with exit code 0 as its scene enters the tree, and in frame 30: smoke fails and says at which frame, unless the
    # game says it ends on purpose or -Frames asks for no more; juice and playthrough judge their log as before (#532).
    $quits = @(
        @{ Name = 'start'; Code = "func _enter_tree() -> void:`n`tget_tree().quit()"; Runners = 'smoke,juice,playthrough'; Args = @(); Says = 'at frame 0, before the 120 frames' }
        @{ Name = 'middle'; Code = "func _process(_delta: float) -> void:`n`tif Engine.get_process_frames() == 30:`n`t`tget_tree().quit()"; Runners = 'smoke'; Args = @(); Says = 'at frame 30, before the 120 frames' }
        @{ Name = 'shorter'; Code = "func _process(_delta: float) -> void:`n`tif Engine.get_process_frames() == 30:`n`t`tget_tree().quit()"; Runners = 'smoke'; Args = @('-Frames', '20'); Says = '' }
        @{ Name = 'design'; Code = "func _enter_tree() -> void:`n`tprint(`"[Run] quit by design: the bot is done`")`n`tget_tree().quit()"; Runners = 'smoke'; Args = @(); Says = '' }
    )
    foreach ($quit in $quits) {
        $game = Join-Path $temp "quit-$($quit.Name)"
        Copy-Item -LiteralPath $fine -Destination $game -Recurse
        Add-Content -LiteralPath (Join-Path $game 'play.gd') -Value "`n`n$($quit.Code)"
        $run = Invoke-Kit (@('test', '-Project', $game, '-Runners', $quit.Runners, '-Results', (Join-Path $temp "quit-$($quit.Name)-results")) + $quit.Args)
        if (-not $run.Result.PSObject.Properties['runnerResults']) { $failures.Add("quit-$($quit.Name): the kit ran nothing: $($run.Result.error | ConvertTo-Json -Depth 4 -Compress)"); continue }
        foreach ($name in $quit.Runners -split ',') {
            $r = @($run.Result.runnerResults | Where-Object { $_.runner -eq $name })
            if ($r.Count -eq 0) { $failures.Add("quit-$($quit.Name): no result for $name"); continue }
            $said = @($r[0].failures | ForEach-Object { $_.message }) -join ' | '
            $good = if ($name -eq 'smoke' -and $quit.Says) { -not $r[0].ok -and $said.Contains($quit.Says) -and $said.Contains("'[Run] quit by design'") } else { $r[0].ok }
            if (-not $good) { $failures.Add("quit-$($quit.Name): $name $(if ($quit.Says) { "(smoke should fail with '$($quit.Says)')" } else { 'should pass' }): ok $($r[0].ok), $said") }
        }
        if ($quit.Name -eq 'design' -and $run.Log -notmatch 'quit by design at frame 0 of 120') { $failures.Add("quit-design: the log should say the run was short: $($run.Log)") }
    }
} finally {
    Remove-Item Env:HYPERDOT_TIMEOUT -ErrorAction SilentlyContinue
    # Godot of this run, should one outlive its kit.
    Get-Process | Where-Object { $line = "$($_.CommandLine)"; $_.Id -ne $PID -and $line.Contains($temp) -and $line -notmatch 'hyperdot\.ps1' } |
        ForEach-Object { $failures.Add("Godot of this run is still alive: $($_.Id)"); $_.Kill($true) }
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}
if ($failures.Count) {
    foreach ($failure in $failures) { Write-Host "FAIL $failure" }
    exit 1
}
Write-Host "bench, audio -Mix, clip, credits and seven test runners kept their results a grace after a game that never finishes quitting, each with its late exit; a game that exits reports none, and smoke fails one that quits early without saying so"
exit 0
