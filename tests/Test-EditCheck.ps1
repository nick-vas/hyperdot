#!/usr/bin/env pwsh
# Self-test of the plugin's edit hook (hooks/edit-check.ps1) and ci/godot/tools/editcheck.gd on a copy of examples/gdscript:
# a script with a syntax error, one that names an undeclared identifier, a scene that points to a script that is not there
# and a working script, scene and resource; the Write form with a relative path; and every case where the hook must say
# nothing (another file type, addons/, no .godot folder, no Godot, a missing file, HYPERDOT_EDIT_CHECK=off, empty or
# damaged hook input, a .gdignore'd folder). The hook finds Godot the way a player's machine does, in the kit's install
# folder, because the first `test` run installs it there. Needs Godot.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$hook = Join-Path $root 'hooks/edit-check.ps1'
$example = Join-Path $root 'examples/gdscript'
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$temp = Join-Path ([System.IO.Path]::GetTempPath()) "edit-check-$PID"
$pwsh = (Get-Process -Id $PID).Path
$failures = @()

function Copy-Game([string]$Name) {
    $game = Join-Path $temp $Name
    New-Item -ItemType Directory -Force $game | Out-Null
    foreach ($item in Get-ChildItem -LiteralPath $example -Force | Where-Object { $_.Name -notin '.godot', 'test-results' }) {
        Copy-Item -LiteralPath $item.FullName -Destination $game -Recurse
    }
    return $game
}

# Runs the hook with the given stdin text; returns its output text and exit code.
function Invoke-Hook([string]$StdIn, [hashtable]$Env = @{}) {
    $info = [System.Diagnostics.ProcessStartInfo]::new($pwsh)
    foreach ($arg in '-NoProfile', '-NonInteractive', '-File', $hook) { $info.ArgumentList.Add($arg) }
    $info.RedirectStandardInput = $true; $info.RedirectStandardOutput = $true; $info.RedirectStandardError = $true
    $info.UseShellExecute = $false
    foreach ($key in $Env.Keys) { if ($null -eq $Env[$key]) { $info.Environment.Remove($key) | Out-Null } else { $info.Environment[$key] = $Env[$key] } }
    $process = [System.Diagnostics.Process]::Start($info)
    $out = $process.StandardOutput.ReadToEndAsync(); $err = $process.StandardError.ReadToEndAsync()
    $process.StandardInput.Write($StdIn); $process.StandardInput.Close()
    $process.WaitForExit()
    return [pscustomobject]@{ Out = "$($out.Result)".Trim(); Err = "$($err.Result)".Trim(); Code = $process.ExitCode }
}

function New-EditInput([string]$Cwd, [string]$File, [string]$Tool = 'Edit') {
    return ConvertTo-Json -Compress -Depth 4 -InputObject ([ordered]@{ cwd = $Cwd; hook_event_name = 'PostToolUse'; tool_name = $Tool; tool_input = [ordered]@{ file_path = $File } })
}

function Assert-Silent($Result, [string]$What) {
    if ($Result.Code -ne 0 -or $Result.Out -or $Result.Err) { $script:failures += "$What should say nothing and exit 0: exit $($Result.Code), out '$($Result.Out)', err '$($Result.Err)'" }
}

function Assert-Note($Result, [string]$What, [string[]]$Contains) {
    if ($Result.Code -ne 0) { $script:failures += "$What must not block: exit $($Result.Code)"; return }
    $doc = $null
    try { $doc = $Result.Out | ConvertFrom-Json } catch { Write-Verbose "not JSON: $($_.Exception.Message)" }
    if ($null -eq $doc -or -not $doc.PSObject.Properties['hookSpecificOutput']) { $script:failures += "$What printed no note: '$($Result.Out)' $($Result.Err)"; return }
    if ($doc.hookSpecificOutput.hookEventName -ne 'PostToolUse') { $script:failures += "$What names the wrong event: $($Result.Out)"; return }
    $text = "$($doc.hookSpecificOutput.additionalContext)"
    foreach ($needle in $Contains) { if ($text -notmatch [regex]::Escape($needle)) { $script:failures += "$What should mention '$needle': $text" } }
    if ($text -match 'editcheck\.gd') { $script:failures += "$What shows the checking tool's own stack frames: $text" }
    # The engine's words reach Claude as quoted data, without the machine's paths.
    if ($text -notmatch '(?s)quoted as data.*```text\n.*\n```') { $script:failures += "$What does not fence the engine's output as data: $text" }
    if ($text.Contains($temp) -or $text.Contains($temp.Replace('\', '/'))) { $script:failures += "$What shows the machine's path to the game: $text" }
    if (([regex]::Matches($text, '```')).Count -ne 2) { $script:failures += "$What has more than one fence: $text" }
}

try {
    $game = Copy-Game 'game'
    # A class of the project needs the import to be known.
    Set-Content -LiteralPath (Join-Path $game 'stats.gd') -Value "class_name Stats`nextends RefCounted`nvar max_hp := 1`nfunc _get(p: StringName) -> Variant:`n`treturn 5 if p == &`"max_mp`" else null`n"
    # The first run installs Godot into the kit's folder and imports the game (.godot); its own verdict does not matter here.
    & $pwsh -NoProfile -NonInteractive -File $kit test -Project $game -Runners none -Results (Join-Path $temp 'results') -Json 2>$null | Out-Null
    & $pwsh -NoProfile -NonInteractive -File $kit test -Project $game -Runners validate -Results (Join-Path $temp 'results') -Json 2>$null | Out-Null
    if (-not (Test-Path -LiteralPath (Join-Path $game '.godot') -PathType Container)) { throw 'the first test run left no .godot folder in the copy' }
    $noGodot = @{ GODOT_BIN = $null }   # the hook must find Godot itself

    Set-Content -LiteralPath (Join-Path $game 'broken_syntax.gd') -Value "extends Node`nfunc f(:`n"
    Set-Content -LiteralPath (Join-Path $game 'broken_name.gd') -Value "extends Node`nfunc f() -> int:`n`treturn undefined_thing`n"
    Set-Content -LiteralPath (Join-Path $game 'broken_ref.tscn') -Value "[gd_scene format=3]`n[ext_resource type=`"Script`" path=`"res://nope.gd`" id=`"1`"]`n[node name=`"X`" type=`"Node`"]`nscript = ExtResource(`"1`")`n"
    # What of the project runs from the hook, as docs/reference.md and SECURITY.md say it: each script writes a file named for the function that ran.
    $traces = "static func ran(what: String) -> int:`n`tFileAccess.open(`"res://ran_%NAME%_`" + what + `".txt`", FileAccess.WRITE).store_string(`"x`")`n`treturn 1`nstatic var value := ran(`"static_var`")`nstatic func _static_init() -> void:`n`tran(`"static_init`")`nfunc _init() -> void:`n`tran(`"init`")`nfunc _enter_tree() -> void:`n`tran(`"enter_tree`")`nfunc _ready() -> void:`n`tran(`"ready`")`nfunc _process(_delta: float) -> void:`n`tran(`"process`")`nfunc _exit_tree() -> void:`n`tran(`"exit_tree`")`n"
    Set-Content -LiteralPath (Join-Path $game 'side_effect.gd') -Value "@tool`nextends Node`n$($traces.Replace('%NAME%', 'edited'))"
    Set-Content -LiteralPath (Join-Path $game 'side_effect.tscn') -Value "[gd_scene format=3]`n[ext_resource type=`"Script`" path=`"res://side_effect.gd`" id=`"1`"]`n[node name=`"X`" type=`"Node`"]`nscript = ExtResource(`"1`")`n"
    Set-Content -LiteralPath (Join-Path $game 'side_resource.gd') -Value "extends Resource`n@export var amount := 0:`n`tset(value):`n`t`tran(`"setter`")`nstatic func ran(what: String) -> void:`n`tFileAccess.open(`"res://ran_resource_`" + what + `".txt`", FileAccess.WRITE).store_string(`"x`")`nfunc _init() -> void:`n`tran(`"init`")`n"
    Set-Content -LiteralPath (Join-Path $game 'side_resource.tres') -Value "[gd_resource type=`"Resource`" format=3]`n[ext_resource type=`"Script`" path=`"res://side_resource.gd`" id=`"1`"]`n[resource]`nscript = ExtResource(`"1`")`namount = 5`n"
    Set-Content -LiteralPath (Join-Path $game 'side_sub.tscn') -Value "[gd_scene format=3]`n[ext_resource type=`"Script`" path=`"res://side_resource.gd`" id=`"1`"]`n[sub_resource type=`"Resource`" id=`"2`"]`nscript = ExtResource(`"1`")`namount = 5`n[node name=`"X`" type=`"Node`"]`nmetadata/held = SubResource(`"2`")`n"
    Set-Content -LiteralPath (Join-Path $game 'good.gdshader') -Value "shader_type canvas_item;`nuniform float amount = 1.0;`nvoid fragment() { COLOR = vec4(amount); }`n"
    Set-Content -LiteralPath (Join-Path $game 'texture_argument.gdshader') -Value "shader_type canvas_item;`nfloat a(sampler2D tex, vec2 uv) { return texture(tex, uv).a; }`nvoid fragment() { COLOR.a = a(TEXTURE, UV); }`n"
    Set-Content -LiteralPath (Join-Path $game 'broken_name.gdshader') -Value "shader_type canvas_item;`nvoid fragment() { COLOR = vec4(undefined_var); }`n"
    Set-Content -LiteralPath (Join-Path $game 'broken_syntax.gdshader') -Value "shader_type canvas_item;`nvoid fragment() { COLOR = vec4(1.0) }`n"
    New-Item -ItemType Directory -Force (Join-Path $game 'water') | Out-Null
    Set-Content -LiteralPath (Join-Path $game 'water/half.gdshaderinc') -Value 'float half_of(float x) { return x * 0.5; }'
    Set-Content -LiteralPath (Join-Path $game 'water/good_include.gdshader') -Value "shader_type canvas_item;`n#include `"half.gdshaderinc`"`nvoid fragment() { COLOR.r = half_of(1.0); }`n"
    Set-Content -LiteralPath (Join-Path $game 'water/missing_include.gdshader') -Value "shader_type canvas_item;`n#include `"gone.gdshaderinc`"`nvoid fragment() { COLOR.r = 1.0; }`n"
    New-Item -ItemType Directory -Force (Join-Path $game 'addons/some_addon') | Out-Null
    Set-Content -LiteralPath (Join-Path $game 'addons/some_addon/broken.gd') -Value "extends Node`nfunc f(:`n"

    # Files that load: silence.
    foreach ($good in 'main.gd', 'main.tscn', 'score.gd') {
        Assert-Silent (Invoke-Hook (New-EditInput $game (Join-Path $game $good)) $noGodot) "a working $good"
    }
    # Broken files: a note with the file and the engine's words, exit 0, one JSON line.
    Assert-Note (Invoke-Hook (New-EditInput $game (Join-Path $game 'broken_syntax.gd')) $noGodot) 'a syntax error' @('res://broken_syntax.gd', 'Parse Error', 'broken_syntax.gd:2')
    Assert-Note (Invoke-Hook (New-EditInput $game (Join-Path $game 'broken_name.gd')) $noGodot) 'an undeclared identifier' @('res://broken_name.gd', 'undefined_thing')
    Assert-Note (Invoke-Hook (New-EditInput $game (Join-Path $game 'broken_ref.tscn')) $noGodot) 'a scene with a missing script' @('res://broken_ref.tscn', 'nope.gd')
    # Shaders compile only when asked for their uniforms; a good one says nothing, a broken one is named with the engine's words.
    Assert-Silent (Invoke-Hook (New-EditInput $game (Join-Path $game 'good.gdshader')) $noGodot) 'a working shader'
    Assert-Silent (Invoke-Hook (New-EditInput $game (Join-Path $game 'texture_argument.gdshader')) $noGodot) 'a shader that hands TEXTURE to its own function (#729)'
    Assert-Note (Invoke-Hook (New-EditInput $game (Join-Path $game 'broken_name.gdshader')) $noGodot) 'a shader with an unknown identifier' @('res://broken_name.gdshader', 'undefined_var')
    Assert-Note (Invoke-Hook (New-EditInput $game (Join-Path $game 'broken_syntax.gdshader')) $noGodot) 'a shader with a syntax error' @('res://broken_syntax.gdshader', 'SHADER ERROR')
    # An include is looked for beside the shader, not in the project's root (#643); one that is missing is still named.
    Assert-Silent (Invoke-Hook (New-EditInput $game (Join-Path $game 'water/good_include.gdshader')) $noGodot) 'a shader that includes a file beside it'
    Assert-Note (Invoke-Hook (New-EditInput $game (Join-Path $game 'water/missing_include.gdshader')) $noGodot) 'a shader whose include is missing' @('res://water/missing_include.gdshader', 'SHADER ERROR')
    # Write, with a path relative to the working folder.
    Assert-Note (Invoke-Hook (New-EditInput $game 'broken_syntax.gd' 'Write') $noGodot) 'a relative path from Write' @('res://broken_syntax.gd')
    # The same editor-built Godot named by GODOT_BIN: found there too.
    $found = @(Get-ChildItem -LiteralPath (Join-Path $HOME '.hyperdot') -Recurse -Depth 3 -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -match '^Godot_v\d.*(_linux\.(x86_64|arm64)|_win64_console\.exe)$' } | Select-Object -First 1)
    if ($found.Count -gt 0) {
        Assert-Note (Invoke-Hook (New-EditInput $game (Join-Path $game 'broken_syntax.gd')) @{ GODOT_BIN = $found[0].FullName }) 'GODOT_BIN' @('res://broken_syntax.gd')
    }

    $project = Join-Path $game 'project.godot'
    $plain = Get-Content -LiteralPath $project -Raw
    Set-Content -LiteralPath (Join-Path $game 'side_autoload.gd') -Value "extends Node`n$($traces.Replace('%NAME%', 'autoload'))"
    Set-Content -LiteralPath $project -Value "$plain`n[autoload]`n`nSideAutoload=`"*res://side_autoload.gd`"`n"
    $autoload = 'autoload_enter_tree autoload_exit_tree autoload_init autoload_process autoload_ready autoload_static_init autoload_static_var'
    $expected = [ordered]@{
        'side_effect.gd' = "$autoload edited_static_init edited_static_var"; 'side_effect.tscn' = "$autoload edited_static_init edited_static_var"
        'side_resource.tres' = "$autoload resource_init resource_setter"; 'side_sub.tscn' = "$autoload resource_init resource_setter"
    }
    foreach ($file in $expected.Keys) {
        Assert-Silent (Invoke-Hook (New-EditInput $game (Join-Path $game $file)) $noGodot) "$file, whose script leaves traces"
        $ran = @(Get-ChildItem -LiteralPath $game -Filter 'ran_*.txt' | ForEach-Object { $_.BaseName -replace '^ran_' } | Sort-Object) -join ' '
        if ($ran -ne $expected[$file]) { $failures += "after an edit of $file the hook should run what docs/reference.md and SECURITY.md say ($($expected[$file])), and ran: $ran" }
        Get-ChildItem -LiteralPath $game -Filter 'ran_*.txt' | Remove-Item
    }
    Set-Content -LiteralPath $project -Value $plain -NoNewline

    # A script that compiles and names a method or property nothing has (editcheck_names.gd). One that only a subtype has, one that
    # another script declares and one on an untyped value say nothing.
    Set-Content -LiteralPath (Join-Path $game 'slip.gd') -Value "extends Node`nfunc f(s: Sprite2D, p: PackedScene) -> void:`n`ts.set_texure(null)`n`tprint(p.instance())`n"
    Set-Content -LiteralPath (Join-Path $game 'invented.gd') -Value "extends Node`nfunc f(c: CharacterBody2D, s: Sprite2D, t: Timer) -> void:`n`tprint(c.move_and_slide_with_snap(Vector2.ZERO, Vector2.UP))`n`ts.set_image(null)`n`tt.strat()`n`tt.begin()`n"
    Set-Content -LiteralPath (Join-Path $game 'other.gd') -Value "extends Node`nfunc only_here() -> void:`n`tpass`n"
    Set-Content -LiteralPath (Join-Path $game 'fine.gd') -Value "extends Node`nfunc f(n: Node, u: Variant) -> void:`n`tn.only_here()`n`tn.set_position(Vector2.ZERO)`n`tn.addon_method()`n`tu.anything()`n"
    Assert-Note (Invoke-Hook (New-EditInput $game (Join-Path $game 'slip.gd')) $noGodot) 'a misspelled method' @('res://slip.gd:3: Sprite2D has no method "set_texure"; did you mean "set_texture"?', 'res://slip.gd:4: PackedScene has no method "instance"')
    Assert-Note (Invoke-Hook (New-EditInput $game (Join-Path $game 'invented.gd')) $noGodot) 'invented names on nodes' @('res://invented.gd:3: CharacterBody2D has no method "move_and_slide_with_snap"', 'res://invented.gd:4: Sprite2D has no method "set_image"', 'res://invented.gd:5: Timer has no method "strat"; did you mean "start"?', 'res://invented.gd:6: Timer has no method "begin"')
    Assert-Silent (Invoke-Hook (New-EditInput $game (Join-Path $game 'fine.gd')) $noGodot) 'names that a subtype, another script or an untyped value may have'

    # Names the project or the run may still supply: the script property, a page's object, a value of an unnamed enum, a method of a script
    # kept inside a scene. A link to a folder above must not keep the search going, and warnings switched off in the project change nothing.
    Set-Content -LiteralPath (Join-Path $game 'inside.tscn') -Value "[gd_scene format=3]`n[sub_resource type=`"GDScript`" id=`"1`"]`nscript/source = `"extends Panel`nfunc open_drawer() -> void:`n`tpass`n`"`n[node name=`"X`" type=`"Panel`"]`nscript = SubResource(`"1`")`n"
    Set-Content -LiteralPath (Join-Path $game 'modes.gd') -Value "extends Panel`nenum {`n`tMODE_OPEN, # was {0}, a long comment for the search`n`tMODE_A, # one more comment that is long enough`n`tMODE_B, # and another one`n`tMODE_C, # and another one`n`tMODE_SHUT }`nfunc opened_by_hand() -> void:`n`tpass`n"
    Set-Content -LiteralPath (Join-Path $game 'supplied.gd') -Value "extends Node`nfunc f(p: Panel, j: JavaScriptObject, g: GDScript) -> void:`n`tprint(p.script)`n`tp.open_drawer()`n`tprint(p.MODE_SHUT)`n`tj.anything()`n`tg.its_static()`n"
    # A class that answers for names it does not declare, constants of a subclass, a name the file asks for first, a plugin's own spelling.
    Set-Content -LiteralPath (Join-Path $game 'answers.gd') -Value "extends Node`nfunc f(s: Stats, c: Control, p: Timer, o: Object) -> void:`n`tprint(s.max_mp)`n`tprint(c.NOTIFICATION_SORT_CHILDREN)`n`tif `"quack`" in p:`n`t`tp.quack()`n`to.isConnected()`n`tc.opened_by_hand()`n"
    if (-not $IsWindows) { New-Item -ItemType Directory (Join-Path $game 'deep') | Out-Null; [void][System.IO.Directory]::CreateSymbolicLink((Join-Path $game 'deep/up'), $game) }
    Assert-Silent (Invoke-Hook (New-EditInput $game (Join-Path $game 'supplied.gd')) $noGodot) 'names the project or the run may supply'
    Assert-Silent (Invoke-Hook (New-EditInput $game (Join-Path $game 'answers.gd')) $noGodot) 'names a class answers for, a subclass has, or the file asks for first'
    Remove-Item -LiteralPath (Join-Path $game 'stats.gd')
    Set-Content -LiteralPath (Join-Path $game 'kinds.gd') -Value "extends Node`nfunc f(c: Control, t: Timer) -> void:`n`tprint(c.rect_size)`n`tprint(t.wait_tme)`n"
    Set-Content -LiteralPath (Join-Path $game 'camel.gd') -Value "extends Node`nfunc f(n: Node, t: Timer) -> void:`n`tn.queueFree()`n`tprint(t.wait_tme, `"wait_tme`")`n"
    Assert-Note (Invoke-Hook (New-EditInput $game (Join-Path $game 'camel.gd')) $noGodot) 'the C# spelling of a method, and a slip that a message repeats' @('did you mean "queue_free"?', 'did you mean "wait_time"?')
    $settings = Join-Path $game 'project.godot'
    $before = Get-Content -LiteralPath $settings -Raw
    Set-Content -LiteralPath $settings -Value "$before`n[debug]`n`ngdscript/warnings/enable=false`n"
    $kinds = Invoke-Hook (New-EditInput $game (Join-Path $game 'kinds.gd')) $noGodot
    Assert-Note $kinds 'a missing property, with the warnings switched off' @('Control has no property "rect_size"', 'Timer has no property "wait_tme"; did you mean "wait_time"?', "the kit's own reading")
    if ($kinds.Out -match 'set_size') { $failures += "a method is suggested for a property: $($kinds.Out)" }
    Set-Content -LiteralPath $settings -Value $before -NoNewline

    # Where it must stay quiet.
    Assert-Silent (Invoke-Hook (New-EditInput $game (Join-Path $game 'project.godot')) $noGodot) 'a file that is not a script, scene or resource'
    Assert-Silent (Invoke-Hook (New-EditInput $game (Join-Path $game 'addons/some_addon/broken.gd')) $noGodot) 'a file under addons/'
    Assert-Silent (Invoke-Hook (New-EditInput $game (Join-Path $game 'gone.gd')) $noGodot) 'a file that is not there'
    Assert-Silent (Invoke-Hook (New-EditInput $game (Join-Path $game 'broken_syntax.gd')) @{ GODOT_BIN = $null; HYPERDOT_EDIT_CHECK = 'off' }) 'HYPERDOT_EDIT_CHECK=off'
    Assert-Silent (Invoke-Hook (New-EditInput $game (Join-Path $game 'broken_syntax.gd')) @{ GODOT_BIN = $null; GODOT_TOOLS_DIR = (Join-Path $temp 'empty-tools') }) 'no Godot installed'
    Assert-Silent (Invoke-Hook '' $noGodot) 'empty hook input'
    Assert-Silent (Invoke-Hook '{ not json' $noGodot) 'damaged hook input'
    Assert-Silent (Invoke-Hook '{"tool_input":"x"}' $noGodot) 'a tool_input that is not an object'
    Assert-Silent (Invoke-Hook '{"tool_name":"Edit","tool_input":{}}' $noGodot) 'an edit with no file'

    # A game that was never imported has no .godot folder: the first load would import everything, so the hook waits.
    $fresh = Copy-Game 'fresh'
    Set-Content -LiteralPath (Join-Path $fresh 'broken_syntax.gd') -Value "extends Node`nfunc f(:`n"
    if (Test-Path -LiteralPath (Join-Path $fresh '.godot')) { Remove-Item -LiteralPath (Join-Path $fresh '.godot') -Recurse -Force }
    Assert-Silent (Invoke-Hook (New-EditInput $fresh (Join-Path $fresh 'broken_syntax.gd')) $noGodot) 'a game with no .godot folder'

    # A folder with .gdignore (the kit placed inside a game) is not the game's own code.
    $ignored = Join-Path $game 'kit'
    New-Item -ItemType Directory -Force $ignored | Out-Null
    New-Item -ItemType File -Force (Join-Path $ignored '.gdignore') | Out-Null
    Set-Content -LiteralPath (Join-Path $ignored 'broken.gd') -Value "extends Node`nfunc f(:`n"
    Assert-Silent (Invoke-Hook (New-EditInput $game (Join-Path $ignored 'broken.gd')) $noGodot) 'a file in a .gdignore folder'
} finally {
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures) { $failures | ForEach-Object { Write-Host "FAIL $_" -ForegroundColor Red }; exit 1 }
Write-Host 'the edit hook reports a syntax error, an undeclared name and a missing script reference with the engine''s words, says nothing for a file that loads or one it cannot check, and never blocks'
exit 0
