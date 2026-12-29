#!/usr/bin/env pwsh
# Self-test of the kit's in-Godot scripts in a game that treats every GDScript warning as an error (#599). Godot holds the
# kit's scripts to the project's settings, although they are not in the project. The list of warnings is read from the
# engine, so one that a new Godot adds is covered. Every script must compile: the ones the kit starts through Get-GodotTool,
# and as they are the ones it starts directly. Then validate, flows, textsize, layout and smoke, shot and bench run on a
# small strictly typed game. Needs Godot and a display.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
. (Join-Path $root 'ci/godot/lib/Common.ps1')
$temp = Join-Path ([System.IO.Path]::GetTempPath()) "strict-warnings-$PID"
$game = Join-Path $temp 'game'
[void](New-Item -ItemType Directory -Path (Join-Path $game 'test/flows'))
$failures = [System.Collections.Generic.List[string]]::new()
$oldTools = $env:GODOT_TOOLS_DIR
function Invoke-Kit([string[]]$KitArgs) {
    $text = & pwsh -NoProfile -NonInteractive -File $kit @KitArgs -Json -Project $game 2>$null | Out-String
    try { return $text | ConvertFrom-Json -AsHashtable } catch { return @{ ok = $false; error = "no JSON: $text" } }
}
try {
    if (-not $env:GODOT_BIN -or -not (Test-Path -LiteralPath $env:GODOT_BIN)) {
        $null = & pwsh -NoProfile -NonInteractive -File $kit setup -Json -Quiet -Project (Join-Path $root 'examples/gdscript') 2>$null
        $env:GODOT_BIN = @(Get-ChildItem -LiteralPath $(if ($env:GODOT_TOOLS_DIR) { $env:GODOT_TOOLS_DIR } else { Join-Path $HOME '.hyperdot' }) -Recurse -File |
            Where-Object { $_.Name -match '^Godot_v[\d.]+-stable(_mono)?_(linux\.x86_64|linux\.arm64|win64\.exe)$' } | Sort-Object { $_.Name -match '_mono' } |
            Select-Object -First 1 | ForEach-Object FullName) | Select-Object -First 1
    }
    $project = "config_version=5`n`n[application]`n`nconfig/name=`"Strict`"`nrun/main_scene=`"res://main.tscn`"`n"
    Set-Content -LiteralPath (Join-Path $game 'project.godot') -Value $project
    Set-Content -LiteralPath (Join-Path $game 'main.tscn') -Value "[gd_scene load_steps=2 format=3]`n`n[ext_resource type=`"Script`" path=`"res://main.gd`" id=`"1`"]`n`n[node name=`"Main`" type=`"Control`"]`nscript = ExtResource(`"1`")`n`n[node name=`"Go`" type=`"Button`" parent=`".`"]`noffset_left = 200.0`noffset_top = 200.0`noffset_right = 600.0`noffset_bottom = 400.0`ntext = `"Go`""
    Set-Content -LiteralPath (Join-Path $game 'main.gd') -Value "extends Control`n`nvar score: int = 3`n`n`nfunc _ready() -> void:`n`tprint(`"[Strict] ready`")"
    Set-Content -LiteralPath (Join-Path $game 'test/flows/go.flow.json') -Value '{ "scene": "res://main.tscn", "steps": [{ "press": "Go" }, { "resize": [800, 600] }, { "assert": { "prop": "score", "equals": 3 } }] }'
    Set-Content -LiteralPath (Join-Path $game 'textsize.json') -Value '{ "scenes": ["res://main.tscn"] }'
    Set-Content -LiteralPath (Join-Path $game 'layout.json') -Value '{ "scenes": ["res://main.tscn"] }'

    # Every warning this Godot has, as an error.
    $list = Join-Path $temp 'list.gd'
    Set-Content -LiteralPath $list -Value "extends SceneTree`n`n`nfunc _init() -> void:`n`tfor p: Dictionary in ProjectSettings.get_property_list():`n`t`tvar value: Variant = ProjectSettings.get_setting(p.name)`n`t`tif (p.name as String).begins_with(`"debug/gdscript/warnings/`") and typeof(value) == TYPE_INT:`n`t`t`tprint(`"@@warning `", (p.name as String).get_file())`n`tquit()"
    $names = @(& $env:GODOT_BIN --headless --path $game -s $list 2>$null | Where-Object { $_ -match '^@@warning (\w+)$' } | ForEach-Object { $_.Substring(10) })
    if ($names.Count -lt 40 -or 'integer_division' -notin $names) { $failures.Add("the engine should list its GDScript warnings: $($names -join ', ')") }
    Add-Content -LiteralPath (Join-Path $game 'project.godot') -Value "`n[debug]`n`n$(@($names | ForEach-Object { "gdscript/warnings/$_=2" }) -join "`n")"

    # A game without such a setting gets the kit's own file; one with it a copy outside the game, the same one each time.
    $env:GODOT_TOOLS_DIR = Join-Path $temp 'kit-home'
    $own = (Join-Path $root 'ci/godot/tools/shot.gd') -replace '\\', '/'
    $plain = Get-GodotTool 'shot.gd' (Join-Path $root 'examples/gdscript')
    if ($plain -cne $own) { $failures.Add("a game without raised warnings should get $own, not $plain") }
    $copy = Get-GodotTool 'shot.gd' $game
    if (-not $copy.StartsWith(($env:GODOT_TOOLS_DIR -replace '\\', '/')) -or $copy -cne (Get-GodotTool 'shot.gd' $game)) { $failures.Add("a strict game should get one copy in the kit's folder: $copy") }
    if (@(Get-Content -LiteralPath $copy).Count -ne @(Get-Content -LiteralPath $own).Count) { $failures.Add('the copy should keep its line numbers') }
    if (@(Get-ChildItem -LiteralPath (Join-Path $env:GODOT_TOOLS_DIR 'scripts')).Count -ne 1) { $failures.Add('one folder of copies was expected') }

    $paths = @(foreach ($file in @(Get-ChildItem -LiteralPath (Split-Path $copy) -Filter '*.gd')) { $file.FullName }) +
        # Started as they are: by the edit hook and by the runs of the game itself.
        @(foreach ($name in 'editcheck.gd', 'editcheck_names.gd', 'run.gd', 'run_marker.gd') { Join-Path $root "ci/godot/tools/$name" })
    foreach ($path in $paths) {
        $output = & $env:GODOT_BIN --headless --path $game --check-only -s $path 2>&1 | Out-String
        $errors = @([regex]::Matches($output, 'Parse Error: [^\r\n]*[\r\n]+[^\r\n]*') | ForEach-Object { $_.Value -replace '\s+', ' ' })
        if ($errors.Count) { $failures.Add("$path does not compile with every warning as an error: $(@($errors | Select-Object -First 5) -join ' | ')") }
    }
    if ($paths.Count -lt 20) { $failures.Add("only $($paths.Count) scripts were checked") }
    # A kit folder that cannot be made: a copy in the temporary folder.
    Set-Content -LiteralPath (Join-Path $temp 'file') -Value ''
    $env:GODOT_TOOLS_DIR = Join-Path $temp 'file'
    $fallback = Get-GodotTool 'shot.gd' $game
    if ((Get-Content -LiteralPath $fallback -Raw) -cne (Get-Content -LiteralPath $copy -Raw) -or $fallback -cne (Get-GodotTool 'shot.gd' $game)) { $failures.Add("without a kit folder the copy should be in the temporary folder: $fallback") }
    Remove-TempScripts
    if (Test-Path -LiteralPath $fallback) { $failures.Add('the temporary copy should be removed at the end of a run') }
    $env:GODOT_TOOLS_DIR = $oldTools

    $doc = Invoke-Kit @('test', '-Runners', 'validate,flows,textsize,layout,smoke', '-Results', (Join-Path $temp 'test'))
    if (-not $doc['ok'] -or @($doc['runnerResults']).Count -ne 5) { $failures.Add("the runners should pass: $($doc | ConvertTo-Json -Depth 8 -Compress)") }
    $doc = Invoke-Kit @('shot', '-Scene', 'res://main.tscn', '-Output', (Join-Path $temp 'shot'), '-Resolution', '640x360', '-Results', (Join-Path $temp 'shot-results'))
    if (-not $doc['ok'] -or -not @(Get-ChildItem -LiteralPath (Join-Path $temp 'shot') -Filter '*.png' -ErrorAction Ignore).Count) { $failures.Add("shot should take its picture: $($doc | ConvertTo-Json -Depth 8 -Compress)") }
    $doc = Invoke-Kit @('bench', '-Scene', 'res://main.tscn', '-Seconds', '2', '-Results', (Join-Path $temp 'bench'))
    if (-not $doc['ok']) { $failures.Add("bench should measure: $($doc | ConvertTo-Json -Depth 8 -Compress)") }
    # A game with a main loop of its own, which the kit extends.
    Set-Content -LiteralPath (Join-Path $game 'my_loop.gd') -Value "class_name MyLoop`nextends SceneTree"
    (Get-Content -LiteralPath (Join-Path $game 'project.godot') -Raw) -replace '(?m)^\[application\]$', "[application]`n`nrun/main_loop_type=`"MyLoop`"" | Set-Content -LiteralPath (Join-Path $game 'project.godot')
    $doc = Invoke-Kit @('test', '-Runners', 'smoke', '-Results', (Join-Path $temp 'loop'))
    if (-not $doc['ok'] -or -not (Test-Path -LiteralPath (Join-Path $game '.godot/hyperdot-run-loop.gd'))) { $failures.Add("smoke should pass with the game's own main loop: $($doc | ConvertTo-Json -Depth 8 -Compress)") }
}
finally {
    $env:GODOT_TOOLS_DIR = $oldTools
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}
if ($failures.Count) { foreach ($f in $failures) { Write-Host "::error::$f" }; exit 1 }
Write-Host "the kit's $($paths.Count) scripts compile, and its runners, shot and bench work, in a game that treats every GDScript warning as an error"
