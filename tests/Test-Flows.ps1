#!/usr/bin/env pwsh
# Self-test of the flows runner's rotation steps on tests/flows-fixture. The good flows hold "jump", resize the window to
# portrait and back (the scene sees one size_changed per resize, the action still held, its layout in the new shape, and
# the release afterwards), rotate during a loading screen, and check that the next flow starts at the project's window
# size with nothing held. The press flows click buttons as a player would, and the vacuous ones fail where they once passed without doing
# what they say. The keys flows write several steps and operators together, and the ignored ones fail where part of a step was once dropped.
# The broken flows fail with the reason each one gives: a bad size, an unknown or numeric hold,
# a release of an action not held, an action step on a held action, a flow that ends with an action held, and a loading
# screen that picks its layout before the rotation. A flow fails on its own end line or on an error of its own between its markers; the errors
# Godot's C# bindings log ("Handle is not initialized.") are warnings that name the flow that was running (fake logs, no Godot), and the flows
# run with a throwaway user:// folder. Needs Godot (GODOT_BIN, or the kit installs it); -NoGodot runs the log checks only.
param([switch]$NoGodot)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$fixture = Join-Path $PSScriptRoot 'flows-fixture'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
# Runs the flows whose path contains $Filter; returns ok and every case from the JUnit file (the JSON keeps the first 10).
function Invoke-Flows([string]$Filter) {
    $results = Join-Path ([IO.Path]::GetTempPath()) "flows-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
    $json = pwsh -NoProfile -NonInteractive -File $kit test -Json -Project $fixture -Runners flows -Filter $Filter -Results $results 2>$null | Out-String | ConvertFrom-Json
    $junit = Join-Path $results 'flows/flows.junit.xml'
    $cases = @(if (Test-Path -LiteralPath $junit) {
        foreach ($case in ([xml](Get-Content -LiteralPath $junit -Raw)).SelectNodes('//testcase')) {
            $failure = $case.SelectSingleNode('failure')
            [pscustomobject]@{ Name = $case.GetAttribute('name'); Message = $(if ($failure) { $failure.InnerText } else { '' }) }
        } })
    $log = Join-Path $results 'flows/flows.log'
    $logText = if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log -Raw } else { '' }
    Remove-Item -Recurse -Force $results -ErrorAction SilentlyContinue
    $flows = @($json.runnerResults | Where-Object { $_.runner -eq 'flows' })
    $warnings = @(if ($flows.Count -gt 0 -and $flows[0].PSObject.Properties['warnings']) { $flows[0].warnings })
    return [pscustomobject]@{ Ok = [bool]$json.ok; Cases = $cases; LogText = $logText; Warnings = $warnings }
}
function Get-Message($Result, [string]$File) {
    $found = @($Result.Cases | Where-Object { $_.Name -like "*/$File" })
    if ($found.Count -eq 0) { return '<no case>' }
    return $found[0].Message
}

# The runner reads Godot's log (fake ones here, no Godot): a flow fails on its own end line, or on an error of its own printed between its markers.
# Godot's C# bindings log "Handle is not initialized." (godotengine/godot#124587) around whatever flow is running: those are warnings that name
# the flow, not failures. The issue it answers: 56 flows ended ok and the summary still said 53 passed, 3 failed.
foreach ($lib in 'Common', 'Report', 'Runners', 'Setup') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
$fakeLog = Join-Path ([IO.Path]::GetTempPath()) "flows-fake-$([guid]::NewGuid().ToString('N').Substring(0, 8)).log"
function Read-FakeLog([string[]]$Lines, [bool]$Separate = $true) {
    Set-Content -LiteralPath $fakeLog -Value $Lines
    $engine = [System.Collections.Generic.List[object]]::new()
    $cases = @(if ($Separate) { ConvertFrom-ValidateLog $fakeLog 'flow' $engine } else { ConvertFrom-ValidateLog $fakeLog 'flow' })
    return [pscustomobject]@{ Cases = $cases; Engine = $engine; Failed = @($cases | Where-Object { $_.Failure }) }
}
try {
    $handle = 'ERROR: System.InvalidOperationException: Handle is not initialized.'
    $lines = @(foreach ($n in 1..56) {
        "@@flow begin res://test/flows/f$n.flow.json"
        if ($n -in 10, 40) { $handle; '   at Godot.NativeInterop.NativeFuncs.SwapGCHandleForType()' }
        "@@flow end res://test/flows/f$n.flow.json ok"
        if ($n -eq 56) { $handle }
    }) + '@@flow done 56'
    $r = Read-FakeLog $lines
    Assert-True ($r.Cases.Count -eq 56 -and $r.Failed.Count -eq 0) "56 flows that ended ok and 3 engine errors: 0 failed flows ($($r.Failed.Count) failed of $($r.Cases.Count))"
    Assert-True ($r.Engine.Count -eq 3 -and $r.Engine[0].where -eq 'res://test/flows/f10.flow.json' -and $r.Engine[1].where -eq 'res://test/flows/f40.flow.json' -and $null -eq $r.Engine[2].where -and $r.Engine[0].text -like '*Handle is not initialized*') 'the 3 engine errors are listed with the flow that was running (the last after every flow)'
    $r = Read-FakeLog $lines $false
    Assert-True ($r.Failed.Count -ge 2) "without the list (the other callers) an error between a flow's markers still fails it"

    # Godot crashing in its shutdown (exit 134, the mono teardown's FATAL and its "Leaked unsafe reference" lines, which come after the "done" line)
    # after every flow ended ok is a warning; a crash before the "done" line, a failed flow, or any other nonzero exit still fails.
    $fatal = 'FATAL: Condition "csharp_lang && !csharp_lang->script_bindings.is_empty()" is true.'
    $leak = 'ERROR: Leaked unsafe reference to object 1234'
    $teardown = $lines + @($fatal) + @(1..40 | ForEach-Object { $leak })
    $r = Read-FakeLog $teardown
    $verdict = Get-RunnerExitVerdict 134 $fakeLog 'flow' $r.Cases $r.Engine 'flow'
    Assert-True ($r.Cases.Count -eq 56 -and $r.Failed.Count -eq 0 -and -not $verdict.Failure) "exit 134 after the done line: no failed flow, no failure ($($r.Failed.Count) failed, '$($verdict.Failure)')"
    Assert-True ($verdict.Warning -like '*crashed at shutdown (exit 134) after every flow was judged: FATAL: Condition*' -and @($r.Engine | Where-Object { $_.text -like '*crashed at shutdown*' }).Count -eq 1) 'the crash is one warning with the FATAL line, listed with the engine errors'
    Assert-True (@($r.Engine | Where-Object { $_.text -like '*Leaked unsafe reference*' }).Count -eq 0) 'the errors after the done line are not read as errors of the project'
    $r = Read-FakeLog $lines
    Assert-True ((Get-RunnerExitVerdict 1 $fakeLog 'flow' $r.Cases $r.Engine 'flow').Failure -eq 'Godot exited with 1') 'an ordinary nonzero exit still fails'
    $r = Read-FakeLog ($lines[0..20] + @($fatal))
    Assert-True ((Get-RunnerExitVerdict 134 $fakeLog 'flow' $r.Cases $r.Engine 'flow').Failure -eq 'Godot exited with 134') 'a crash before the done line still fails'
    $r = Read-FakeLog (@('@@flow begin res://z.flow.json', '@@flow end res://z.flow.json step 1: no node', '@@flow done 1', $fatal))
    Assert-True ((Get-RunnerExitVerdict 134 $fakeLog 'flow' $r.Cases $r.Engine 'flow').Failure -eq 'Godot exited with 134' -and $r.Failed.Count -eq 1) 'a crash after a failed flow still fails'
    Assert-True (@($r.Engine | Where-Object { $_.Contains('rule') }).Count -eq 0) "a failed flow's log with no leak lines adds no exit-leak warning"
    # A leak Godot reports at exit (4.7.2's words, after the done line) is a warning naming the last flow, whatever the exit code; when the
    # exit code fails the runner, the failure carries the leak too, so "1 failed" never comes without a reason. Mono's teardown lines are not one.
    $leakLines = @('WARNING: 1 RID of type "CanvasItem" was leaked.', '   at: _free_rids (servers/rendering/renderer_canvas_cull.cpp:2733)',
        "`e[1;33mWARNING:`e[0;93m 5 ObjectDB instances were leaked at exit (run with ``--verbose`` for details).`e[0m")
    $r = Read-FakeLog ($lines + $leakLines)
    $verdict = Get-RunnerExitVerdict 0 $fakeLog 'flow' $r.Cases $r.Engine 'flow'
    $leakWarnings = @($r.Engine | Where-Object { $_.Contains('rule') -and $_['rule'] -eq 'exit-leak' })
    Assert-True (-not $verdict.Failure -and $leakWarnings.Count -eq 1) "exit 0 with a leak at exit: no failure, one exit-leak warning ($($leakWarnings.Count), '$($verdict.Failure)')"
    Assert-True ($leakWarnings.Count -eq 1 -and $leakWarnings[0].where -eq 'res://test/flows/f56.flow.json' -and $leakWarnings[0].text -match 'RID of type "CanvasItem" was leaked\.; WARNING: 5 ObjectDB instances were leaked at exit') "the warning names the last flow and both leak lines, without colour codes: $(@($leakWarnings | ForEach-Object { "$($_.where) | $($_.text)" }))"
    $r = Read-FakeLog ($lines + $leakLines)
    $verdict = Get-RunnerExitVerdict 1 $fakeLog 'flow' $r.Cases $r.Engine 'flow'
    Assert-True ($verdict.Failure -like 'Godot exited with 1; at exit: *ObjectDB instances were leaked at exit*') "a failing exit code with a leak names the leak in its failure: $($verdict.Failure)"
    $r = Read-FakeLog $teardown
    $null = Get-RunnerExitVerdict 134 $fakeLog 'flow' $r.Cases $r.Engine 'flow'
    Assert-True (@($r.Engine | Where-Object { $_.Contains('rule') }).Count -eq 0) "mono's teardown ('Leaked unsafe reference') is not a leak at exit"
    Assert-True ((Test-GodotCrashCode 134) -and (Test-GodotCrashCode -1073741819) -and -not (Test-GodotCrashCode 1) -and -not (Test-GodotCrashCode 0)) 'a crash code is 128 and up, or a negative Windows code'

    # An error of its own, between one flow's markers, fails that flow by name, and only that one.
    $own = "SCRIPT ERROR: Invalid call. Nonexistent function 'jump' in base 'Nil'."
    $r = Read-FakeLog @('@@flow begin res://a.flow.json', '@@flow end res://a.flow.json ok', '@@flow begin res://b.flow.json', $own, '@@flow end res://b.flow.json ok', '@@flow begin res://c.flow.json', $handle, '@@flow end res://c.flow.json ok')
    Assert-True ($r.Failed.Count -eq 1 -and $r.Failed[0].Name -eq 'res://b.flow.json' -and $r.Failed[0].Failure -like '*Nonexistent function*' -and $r.Engine.Count -eq 1) "an error of its own fails its flow by name, the engine's does not: $(@($r.Failed | ForEach-Object { $_.Name }) -join ', ')"
    # A flow's own end line decides too: anything but ok fails it, and says the step.
    $r = Read-FakeLog @('@@flow begin res://d.flow.json', '@@flow end res://d.flow.json step 2 ({"press":"Play"}): no node Play')
    Assert-True ($r.Failed.Count -eq 1 -and $r.Failed[0].Failure -like 'step 2 *no node Play*') "a flow that did not end ok fails with its step: $(@($r.Failed | ForEach-Object { $_.Failure }) -join ' | ')"
    # The first line may name nothing and the managed trace under it the bindings: that is the engine's. A trace that names only the game's code is the game's.
    $r = Read-FakeLog @('@@flow begin res://e.flow.json', 'ERROR: System.Exception: collected', '   at Godot.Bridge.ScriptManagerBridge.CreateManagedForGodotObjectBinding()', '@@flow end res://e.flow.json ok')
    Assert-True ($r.Failed.Count -eq 0 -and $r.Engine.Count -eq 1) "an error whose stack trace names ScriptManagerBridge is the engine's"
    $r = Read-FakeLog @('@@flow begin res://f.flow.json', 'ERROR: System.NullReferenceException: Object reference not set to an instance of an object.', '   at Game.Player._Ready() in /game/Player.cs:line 3', '@@flow end res://f.flow.json ok')
    Assert-True ($r.Failed.Count -eq 1 -and $r.Engine.Count -eq 0) "an error whose stack trace names only the game's code stays the flow's"
    # The warnings reach findings.json (runnerResults[].warnings).
    $results = Join-Path ([IO.Path]::GetTempPath()) "flows-find-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
    New-Item -ItemType Directory -Force $results | Out-Null
    Write-EngineErrorFindings ([System.Collections.Generic.List[object]]@([ordered]@{ where = 'res://c.flow.json'; text = $handle })) 'flows' $results
    $found = @(Get-Content -LiteralPath (Join-Path $results 'findings.json') -Raw | ConvertFrom-Json)
    Assert-True ($found.Count -eq 1 -and $found[0].rule -eq 'engine-internal-error' -and $found[0].severity -eq 'warning' -and $found[0].file -eq 'res://c.flow.json') 'the engine error is a warning in findings.json, with its flow'
    Remove-Item -LiteralPath $results -Recurse -Force
} finally {
    Remove-Item -LiteralPath $fakeLog -Force -ErrorAction SilentlyContinue
}
if ($NoGodot) {
    if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed" -ForegroundColor Red; exit 1 }
    Write-Host 'flows: engine errors are warnings; a flow fails on its own end line or error (fake logs)'
    exit 0
}

$good = Invoke-Flows 'flows/good/'
Assert-True ($good.Ok) "the rotation flows pass: $(@($good.Cases | Where-Object Message | ForEach-Object { "$($_.Name): $($_.Message)" }) -join ' | ')"
Assert-True ($good.Cases.Count -eq 3) "three good flows ran: $($good.Cases.Count)"

# Flows share one process: what one leaves (a paused tree, a time scale, a node in the root window) is cleaned before the next.
$leak = Invoke-Flows 'flows/leak/'
Assert-True ($leak.Ok -and $leak.Cases.Count -eq 2) "a flow that leaves the tree paused, the time scale at 3 and a node in the root does not reach the next flow: $(@($leak.Cases | Where-Object Message | ForEach-Object { "$($_.Name): $($_.Message)" }) -join ' | ')"

# A screen that makes a control it never adds or frees (orphan.tscn): Godot reports the leak only at exit, after every flow ended ok. The
# run passes, with an exit-leak warning that names the flow, instead of the leak staying in the raw log.
$exitLeak = Invoke-Flows 'flows/exitleak/'
$exitWarnings = @($exitLeak.Warnings | Where-Object { $_.rule -eq 'exit-leak' })
Assert-True ($exitLeak.Ok -and $exitWarnings.Count -eq 1 -and $exitWarnings[0].file -eq 'res://test/flows/exitleak/orphan_label.flow.json' -and $exitWarnings[0].message -match 'leaked') "a leak at exit is a warning naming the flow: $(@($exitLeak.Warnings | ForEach-Object { "$($_.rule) $($_.file) $($_.message)" }) -join ' | ')"

# A machine that falls behind runs several physics ticks per drawn frame (laggy.tscn: 10 frames and 240 ticks a second). An
# action sent after a wait is still handled before the next step reads the game: before the runner held one physics tick per
# drawn frame this flow failed on every run (presses 0 at step 3, or 1 at step 7).
$lag = Invoke-Flows 'flows/lag/'
Assert-True ($lag.Ok -and $lag.Cases.Count -eq 1) "an action is handled before the next step on a machine that falls behind: $(@($lag.Cases | Where-Object Message | ForEach-Object { "$($_.Name): $($_.Message)" }) -join ' | ')"

# An autoload that has hyperdot_reset_flow_state() is reset between flows, so the run does not depend on their order (a relic one flow added
# is gone when the next starts, and the note says what was found).
$autoload = Invoke-Flows 'flows/autoload/'
Assert-True ($autoload.Ok -and $autoload.Cases.Count -eq 2) "a relic an autoload holds after one flow is gone for the next: $(@($autoload.Cases | Where-Object Message | ForEach-Object { "$($_.Name): $($_.Message)" }) -join ' | ')"
Assert-True ($autoload.LogText -match 'StateBoxCs: 1 coin\(s\) left by the last flow') 'an autoload that names its method HyperdotResetFlowState (as a C# one must) is reset too'
Assert-True ($autoload.LogText -match '@@flow note res://test/flows/autoload/a_adds_a_relic\.flow\.json StateBox: 1 relic\(s\) left by the last flow') 'the note names the autoload and what it found'

# The flows run with a throwaway user:// folder, not the one where whoever ran them last keeps saved settings; it is gone afterwards.
$userdir = Invoke-Flows 'flows/userdir/'
$printed = [regex]::Match($userdir.LogText, '\[userdir\] (?<dir>.+)').Groups['dir'].Value.Trim()
Assert-True ($userdir.Ok -and $printed) "the user-dir flow ran and the scene printed where user:// is: $printed"
$throwaway = [regex]::Match($printed, '^.*hyperdot-user-[0-9a-f]{8}').Value
Assert-True ($throwaway -ne '') "user:// is inside a throwaway folder during a flows run: $printed"
Assert-True ($throwaway -ne '' -and -not (Test-Path -LiteralPath $throwaway)) "the throwaway folder is removed afterwards: $throwaway"

$broken = Invoke-Flows 'flows/broken/'
Assert-True (-not $broken.Ok) 'the broken flows fail the run'
$size = 'resize needs \[width, height\] in pixels, whole numbers from 1 to 16384, got '
$want = [ordered]@{
    'resize_zero.flow.json'              = "step 1 .*: $size\[0"
    'resize_fraction.flow.json'          = "step 1 .*: $size\[720\.5"
    'resize_huge.flow.json'              = "step 1 .*: $size\[720(\.0)?,20000"
    'resize_three.flow.json'             = "step 1 .*: $size\[720(\.0)?,1280(\.0)?,1"
    'resize_word.flow.json'              = "step 1 .*: $size`"portrait`""
    'hold_unknown.flow.json'             = 'step 1 .*: no input action fly \(see Project Settings > Input Map\)'
    'hold_frames.flow.json'              = 'step 1 .*: hold needs an input action name \(to hold for N frames, use \{ "action": "name", "hold": N \}\)'
    'hold_twice.flow.json'               = 'step 2 .*: jump is already held'
    'release_not_held.flow.json'         = 'step 1 .*: jump is not held \(hold it first with \{ "hold": "jump" \}\)'
    'release_unknown.flow.json'          = 'step 1 .*: no input action fly'
    'action_while_held.flow.json'        = 'step 2 .*: jump is held by a hold step; release it first'
    'held_at_end.flow.json'              = '^the flow ended with jump still held \(add \{ "release": "jump" \}\)'
    'layout_picked_too_early.flow.json'  = 'step 4 .*loaded_layout is landscape, expected equals portrait'
}
foreach ($file in $want.Keys) {
    $message = Get-Message $broken $file
    Assert-True ($message -match $want[$file]) "$file fails with its reason: $message"
}
Assert-True ($broken.Cases.Count -eq $want.Count) "every broken flow ran: $($broken.Cases.Count) of $($want.Count)"

# A press is the click a player makes (#478): it runs button_down, button_up and the toggle, and finds the button under an icon, turned, in a
# list, a SubViewport, a layer and a dialog, also after the window changed shape. "force" only emits pressed.
$press = Invoke-Flows 'flows/press/'
Assert-True ($press.Ok -and $press.Cases.Count -eq 8) "a press clicks the button as a player would: $(@($press.Cases | Where-Object Message | ForEach-Object { "$($_.Name): $($_.Message)" }) -join ' | ')"
Assert-True (@($press.Warnings | Where-Object { $_.rule -eq 'flow-without-check' }).Count -eq 0) 'a flow that asserts has no flow-without-check warning'

# Flows that passed without doing what they say until #478: each fails at the step, with why.
$vacuous = Invoke-Flows 'flows/vacuous/'
Assert-True (-not $vacuous.Ok) 'the vacuous flows fail the run'
$force = ' \("force": true emits pressed anyway\)'
$want = [ordered]@{
    'hidden.flow.json'          = "step 1 .*: Pause/Resume is hidden \(Pause is not visible\), so a player cannot press it$force"
    'hidden_layer.flow.json'    = "step 1 .*: Layer/OnLayer is hidden \(Layer is not visible\)"
    'disabled.flow.json'        = "step 1 .*: Buy is disabled, so a player cannot press it$force"
    'covered.flow.json'         = "step 1 .*: the click at \(120, 420\) did not press Covered: Fade is in front of it and takes the click"
    'under_dialog.flow.json'    = 'step 2 .*: the click at .* did not press Play: no control is under the mouse there \(a dialog window in front'
    'scrolled.flow.json'        = 'step 1 .*: List/Rows/Row9 is scrolled or clipped out of List, so a player cannot press it: scroll there first'
    'outside.flow.json'         = 'step 1 .*: Outside is outside the window \(its centre is at \(4080, 60\), the window is \(1280, 720\)\)'
    'no_mouse.flow.json'        = 'step 1 .*: Nothing takes no mouse button \(its button_mask is 0\)'
    'paused.flow.json'          = 'step 2 .*: Play does not process while the tree is paused'
    'force_word.flow.json'      = 'step 1 .*: force is true or false, not "yes"'
    'eaten.flow.json'           = 'step 2 .*: the click at .* did not press Play: a node handled the click before the button'
    'in_world.flow.json'        = 'step 1 .*: Screen/InWorld is in Screen, which no SubViewportContainer shows'
    'ignores_mouse.flow.json'   = 'step 1 .*: the click at .* did not press Ghost: its mouse_filter is Ignore'
    'set_without_prop.flow.json' = 'step 1 .*: set takes no "porp"; did you mean "prop"\?'
    'set_without_value.flow.json' = 'step 1 .*: set needs a value'
    'misspelled_uniform.flow.json' = 'step 1 .*: \. has no property material:shader_parameter/glowe'
    'misspelled.flow.json'      = 'step 1 .*: \. has no property pressses'
    'misspelled_sub.flow.json'  = 'step 1 .*: \. has no property size:w \(size is \(1280\.0, 720\.0\)\)'
    'misspelled_set.flow.json'  = 'step 1 .*: \. has no property eat_click'
    'missing_parent.flow.json'  = 'step 1 .*: node Pausee/Resume is missing, and so is its parent Pausee'
}
foreach ($file in $want.Keys) {
    $message = Get-Message $vacuous $file
    Assert-True ($message -match $want[$file]) "$file fails with its reason: $message"
}
Assert-True ($vacuous.Cases.Count -eq $want.Count) "every vacuous flow ran: $($vacuous.Cases.Count) of $($want.Count)"

# Everything a step says is done or checked (#527): steps written together run in their order, every part of a condition counts, a list is
# compared with a vector or a colour member by member, and notes are let through.
$keys = Invoke-Flows 'flows/keys/'
Assert-True ($keys.Ok -and $keys.Cases.Count -eq 9) "steps, conditions and notes written together pass: $(@($keys.Cases | Where-Object Message | ForEach-Object { "$($_.Name): $($_.Message)" }) -join ' | ')"

# What was ignored without a word until #527: each fails, naming the step and the key.
$ignored = Invoke-Flows 'flows/ignored/'
Assert-True (-not $ignored.Ok) 'the flows with something that was ignored fail the run'
$want = [ordered]@{
    'press_assert.flow.json'          = 'step 1 .*: \.\.score is 3, expected equals 999'
    'wait_assert.flow.json'           = 'step 1 .*: \.\.score is 3, expected equals 999'
    'assert_wait_until.flow.json'     = 'step 1 .*: condition not met after 5 frames: \.\.score is 3, expected equals 999'
    'two_operators.flow.json'         = 'step 1 .*: \.\.score is 3, expected gt 100'
    'exists_and_prop.flow.json'       = 'step 1 .*: \.\.score is 3, expected equals 999'
    'exists_false_and_prop.flow.json' = 'step 1 .*: with "exists": false there is no node whose prop could be checked'
    'misspelt_option.flow.json'       = 'step 1 .*: action takes no "holdd"; did you mean "hold"\?'
    'option_elsewhere.flow.json'      = 'step 1 .*: "timeout" goes with wait_until, which this step does not have'
    'misspelt_step.flow.json'         = 'step 2 .*: unknown step "asert"; did you mean "assert"\?'
    'misspelt_beside.flow.json'       = 'step 1 .*: wait takes no "asert"; did you mean "assert"\?'
    'misspelt_operator.flow.json'     = 'step 1 .*: a condition has no "equal"; did you mean "equals"\?'
    'wait_word.flow.json'             = 'step 1 .*: wait is a whole number of frames, not "sixty"'
    'wait_seconds.flow.json'          = 'step 1 .*: wait is a whole number of frames, not 0\.5'
    'hold_name.flow.json'             = 'step 1 .*: hold beside action is a whole number of frames, not "jump"'
    'misspelt_steps.flow.json'        = '^unknown key "step"; did you mean "steps"\?'
    'not_equals_vector.flow.json'     = 'step 1 .*: \.\.pos is \(3\.0, 4\.0\), expected not_equals'
    'repeated_assert.flow.json'       = '^line 4 has "assert" a second time in one object'
    'repeated_operator.flow.json'     = '^line 4 has "not_equals" a second time in one object'
    'top_timeout.flow.json'           = '^"timeout" goes with a wait_until step'
    'set_vector_size.flow.json'       = 'step 1 .*: \.\.pos is the Vector2 \(3\.0, 4\.0\): set it to 2 numbers, not \[9'
    'not_equals_text.flow.json'       = 'step 1 .*: \.\.pos is \(3\.0, 4\.0\), expected not_equals'
    'not_equals_list.flow.json'       = 'step 1 .*: \.\.score is the int 3, which \[3.* cannot equal'
    'not_equals_object.flow.json'     = 'step 1 .*: \.\.pos is the Vector2 .* cannot equal'
    'not_equals_plane.flow.json'      = 'step 1 .*: \.\.ground is .*, expected not_equals'
    'set_vector_text.flow.json'       = 'step 1 .*: \.\.pos is the Vector2 .*, which cannot be set to "\(9, 9\)" \(give it a list of 2 numbers\)'
    'set_object.flow.json'            = 'step 1 .*: \.\.none is the Vector2 .*, which cannot be set to \{'
    'set_number_word.flow.json'       = 'step 1 .*: \.\.score is the int 3, which cannot be set to "abc"'
    'set_whole.flow.json'             = 'step 1 .*: \.\.cell is the Vector2i .*: set it to 2 whole numbers'
    'int_nearly.flow.json'            = 'step 1 .*: \.\.big is 1000000, expected equals 1000005'
    # A list contains whole members and a dictionary keys, not parts of what they print as (#578).
    'contains_part.flow.json'         = 'step 1 .*: \.\.fruit is \["banana", "kiwi"\], which has no member equal to "nan"'
    'contains_two.flow.json'          = 'step 1 .*: \.\.counts is \[12, 30\], which has no member equal to "2, 3"'
    'contains_value.flow.json'        = 'step 1 .*: \.\.bag is \{ "gems": 3 \}, which has no key equal to 3'
    'contains_label.flow.json'        = 'step 1 .*: \.\.label is one, expected contains two'
    'contains_number.flow.json'       = 'step 1 .*: \.\.coins is 12 coins, -3 lives, 1\.5x, expected contains 13$'
    'seed_word.flow.json'             = '^"seed" is a whole number, not "abc"'
    'seed_fraction.flow.json'         = '^"seed" is a whole number, not 1\.5'
    'vector_size.flow.json'           = 'step 1 .*: \.\.pos is the Vector2 \(3\.0, 4\.0\): compare it with 2 numbers, not \[3'
}
foreach ($file in $want.Keys) {
    $message = Get-Message $ignored $file
    Assert-True ($message -match $want[$file]) "$file fails with its reason: $message"
}
Assert-True ($ignored.Cases.Count -eq $want.Count) "every flow with something ignored ran: $($ignored.Cases.Count) of $($want.Count)"

# Controls found by the text they show, and signals waited for from the start of the step.
$text = Invoke-Flows 'flows/text/'
$want = [ordered]@{
    'bad_text.flow.json'        = 'step 1 .*: no button on screen shows "Strat" \(there: "Start", "Quit", "Buy"\)'
    'bad_hidden.flow.json'      = 'step 1 .*: no button on screen shows "Secret"'
    'bad_label.flow.json'       = 'step 1 .*: no button on screen shows "Gold: 100"'
    'bad_two.flow.json'         = 'step 1 .*: 2 buttons on screen show "Quit": .*; give the path of the one you mean'
    'bad_which.flow.json'       = 'step 1 .*: 2 controls on screen show "Quit": .*; give the path of the one you mean'
    'bad_still_there.flow.json' = 'step 1 .*: 2 controls on screen show "Quit": '
    'bad_exists.flow.json'      = 'step 1 .*: no control on screen shows "Game over"'
    'bad_name.flow.json'        = 'step 1 .*: \. has no signal "openned"; did you mean "opened"\?'
    'bad_key.flow.json'         = 'step 1 .*: wait_signal needs \{ "node": "<path>", "signal": "<name>" \}'
    'bad_late.flow.json'        = 'step 2 .*: \. did not emit opened within 20 frames'
    'bad_timeout.flow.json'     = 'step 1 .*: \. did not emit bought within 10 frames'
    'bad_order.flow.json'       = 'step 1 .*: "press" comes after wait_signal.*write it before wait_signal'
}
foreach ($file in $want.Keys) {
    $message = Get-Message $text $file
    Assert-True ($message -match $want[$file]) "$file fails with its reason: $message"
}
foreach ($file in 'good_signal.flow.json', 'good_gone.flow.json', 'good_freed.flow.json', 'good_shown.flow.json') { $message = Get-Message $text $file; Assert-True ($message -eq '') "$file passes: $message" }
Assert-True ($text.Cases.Count -eq $want.Count + 4) "every text and signal flow ran: $($text.Cases.Count) of $($want.Count + 4)"

$nocheck = Invoke-Flows 'flows/nocheck/'
$unchecked = @($nocheck.Warnings | Where-Object { $_.rule -eq 'flow-without-check' })
Assert-True ($nocheck.Ok -and $unchecked.Count -eq 1 -and $unchecked[0].file -eq 'res://test/flows/nocheck/only_waits.flow.json') "a flow with no assert or wait_until is a warning naming it: $(@($nocheck.Warnings | ForEach-Object { "$($_.rule) $($_.file)" }) -join ' | ')"

if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed" -ForegroundColor Red; exit 1 }
Write-Host 'flows click as a player, rotate the window with an action held, start each flow at the project size, and name every bad step'
exit 0
