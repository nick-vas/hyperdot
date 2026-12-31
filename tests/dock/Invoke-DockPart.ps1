#!/usr/bin/env pwsh
# Runs parts of the dock's test in a Godot editor of their own, in a new folder, and prints each check. Test-Dock.ps1 starts it.
param(
    [Parameter(Mandatory)][string]$Parts, [Parameter(Mandatory)][string]$Out, [Parameter(Mandatory)][int]$Port,
    [Parameter(Mandatory)][string]$Godot, [string]$Game, [int]$Seconds = 120
)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path (Split-Path $PSScriptRoot)
if (-not $Game) { $Game = Join-Path $root 'examples/gdscript' }
$utf8 = [System.Text.UTF8Encoding]::new($false)
$project = Join-Path $Out 'game'
New-Item -ItemType Directory -Force -Path $project | Out-Null
foreach ($item in Get-ChildItem -LiteralPath $Game -Force) {
    if ($item.Name -notin '.godot', 'test-results', 'screenshots') { Copy-Item -LiteralPath $item.FullName -Destination $project -Recurse -Force }
}
New-Item -ItemType Directory -Force -Path (Join-Path $project 'addons') | Out-Null
Copy-Item -LiteralPath (Join-Path $root 'addons/hyperdot_dock') -Destination (Join-Path $project 'addons') -Recurse
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'dock_test') -Destination (Join-Path $project 'addons') -Recurse
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'picture.png') -Destination $project
$settings = Join-Path $project 'project.godot'
$text = [System.IO.File]::ReadAllText($settings)
$plugins = '"res://addons/hyperdot_dock/plugin.cfg", "res://addons/dock_test/plugin.cfg"'
$text = if ($text.Contains('[editor_plugins]')) { $text.Replace('enabled=PackedStringArray(', "enabled=PackedStringArray($plugins, ") } else { "$text`n[editor_plugins]`n`nenabled=PackedStringArray($plugins)`n" }
[System.IO.File]::WriteAllText($settings, $text, $utf8)
# The game itself, which may ask for a graphics card that the computer lacks.
[System.IO.File]::WriteAllText((Join-Path $project 'override.cfg'), "[rendering]`n`nrenderer/rendering_method=`"gl_compatibility`"`n", $utf8)
[System.IO.File]::WriteAllText((Join-Path $Out 'notes.txt'), "Notes for the level.`n", $utf8)

function Invoke-Git { & git @args; if ($LASTEXITCODE) { throw "git $args failed" } }
# A kit of its own: the test changes it, and Claude Code must take it for one that it installed.
$kit = Join-Path $Out 'kit'
if ($Parts -eq 'update') {
    # Its source has moved on: a new skill, and a newer dock.
    $source = Join-Path $Out 'kit_source'
    Invoke-Git clone -q $root $source
    Invoke-Git clone -q $source $kit
    $help = Join-Path $source 'docs/help.md'
    $page = [System.IO.File]::ReadAllText($help)
    [System.IO.File]::WriteAllText($help, [regex]::new('(?m)^## Skills\r?\n').Replace($page, "## Skills`n`n### brand-new`n`nA skill that came with the update.`n", 1), $utf8)
    New-Item -ItemType Directory -Path (Join-Path $source '.agents/skills/brand-new') | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $source '.agents/skills/brand-new/SKILL.md'), "---`nname: brand-new`ndescription: A skill that came with the update.`n---`nSay hello.`n", $utf8)
    $dock = Join-Path $source 'addons/hyperdot_dock'
    New-Item -ItemType Directory -Force -Path $dock | Out-Null
    Copy-Item -Path (Join-Path $root 'addons/hyperdot_dock/*') -Destination $dock -Recurse -Force
    $config = Join-Path $dock 'plugin.cfg'
    [System.IO.File]::WriteAllText($config, [System.IO.File]::ReadAllText($config).Replace('version="', 'version="9.'), $utf8)
    [System.IO.File]::WriteAllText((Join-Path $dock 'new_file.txt'), 'new', $utf8)
    Invoke-Git -C $source add -A
    Invoke-Git @('-C', $source, '-c', 'user.name=test', '-c', 'user.email=test@example.com', 'commit', '-qm', 'new')
} else {
    $kit = $root
}

$userHome = Join-Path $Out 'home'
New-Item -ItemType Directory -Path (Join-Path $userHome '.claude/plugins'), (Join-Path $userHome '.config/godot') | Out-Null
$forms = @{ command = 'pwsh'; args = @('-NoProfile', '-NonInteractive', '-File', (Join-Path $PSScriptRoot 'FormServer.ps1')) }
[System.IO.File]::WriteAllText((Join-Path $userHome '.claude.json'), (ConvertTo-Json @{ hasCompletedOnboarding = $true; mcpServers = @{ forms = $forms } } -Depth 5), $utf8)
$isBare = $Parts -eq 'bare'
if (-not $isBare) { [System.IO.File]::WriteAllText((Join-Path $userHome '.claude/plugins/known_marketplaces.json'), (ConvertTo-Json @{ hyperdot = @{ installLocation = $kit } } -Depth 5), $utf8) }
$version = (& $Godot --version).Split('.')
$lines = @('[gd_resource type="EditorSettings" format=3]', '', '[resource]', 'interface/editor/display/single_window_mode = true', 'run/window_placement/game_embed_mode = -1',
    'text_editor/behavior/files/auto_reload_scripts_on_external_change = true')
if ($Parts -in 'hidden', 'early') {
    $standIn = Join-Path $Out 'claude'
    [System.IO.File]::WriteAllText($standIn, "#!/bin/sh`necho started >> '$(Join-Path $Out 'starts.txt')'`nexec sleep 100`n", $utf8)
    & chmod +x $standIn
    $lines += "hyperdot_dock/claude_path = `"$standIn`""
}
if ($isBare) { $lines += 'hyperdot_dock/claude_path = "/none/claude"', 'hyperdot_dock/pwsh_path = "/none/pwsh"' }
[System.IO.File]::WriteAllText((Join-Path $userHome ".config/godot/editor_settings-$($version[0]).$($version[1]).tres"), (($lines -join "`n") + "`n"), $utf8)
$offers = & pwsh -NoProfile -NonInteractive -File (Join-Path $kit 'ci/godot/hyperdot.ps1') help -Json 2>$null | ConvertFrom-Json

# Only what is named here: neither the login nor the settings of who runs the test.
$environment = @{
    HOME = $userHome; PATH = $env:PATH; LANG = 'C.UTF-8'; DOTNET_CLI_TELEMETRY_OPTOUT = '1'; LIBGL_ALWAYS_SOFTWARE = '1'
    ANTHROPIC_BASE_URL = "http://127.0.0.1:$Port"; ANTHROPIC_API_KEY = 'not-a-real-key'; CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC = '1'
    DOCK_TEST_OUT = $Out; DOCK_TEST_PARTS = $Parts; DOCK_TEST_NOTES = (Join-Path $Out 'notes.txt'); DOCK_TEST_SHOT = (Join-Path $project 'screenshots/main.png')
    DOCK_TEST_COMMANDS = "$(@($offers.entries | Where-Object { $_.kind -eq 'command' -and $_.name -ne 'help' }).Count)"; DOCK_TEST_SKILLS = "$(@($offers.entries | Where-Object kind -EQ 'skill').Count)"
}
function Start-Logged([string]$Log, [string[]]$Command) {
    $info = [System.Diagnostics.ProcessStartInfo]::new('/bin/sh')
    foreach ($argument in @('-c', 'log=$1; shift; exec "$@" >> "$log" 2>&1', 'sh', $Log) + $Command) { $info.ArgumentList.Add($argument) }
    $info.Environment.Clear()
    foreach ($key in $environment.Keys) { $info.Environment[$key] = $environment[$key] }
    [System.Diagnostics.Process]::Start($info)
}
$editorLog = Join-Path $Out 'editor.log'
$server = Start-Logged (Join-Path $Out 'server.log') @('pwsh', '-NoProfile', '-NonInteractive', '-File', (Join-Path $PSScriptRoot 'MockApi.ps1'), '-Port', "$Port", '-Log', (Join-Path $Out 'api.log'))
$editor = $null
try {
    $import = Start-Logged $editorLog @($Godot, '--headless', '--path', $project, '--import')
    if (-not $import.WaitForExit(100000)) { $import.Kill($true); 'FAIL  the import did not end' }
    $editor = Start-Logged $editorLog @('xvfb-run', '-a', '-s', '-screen 0 1600x1000x24', $Godot, '--editor', '--path', $project, '--rendering-method', 'gl_compatibility', '--resolution', '1600x1000')
    $end = [datetime]::UtcNow.AddSeconds($Seconds)
    while (-not $editor.WaitForExit(500)) {
        if ([datetime]::UtcNow -gt $end) { 'FAIL  did not end by itself'; break }
        if ([System.IO.File]::ReadAllText($editorLog).Contains('/plugin.gd" with error')) { 'FAIL  a script has an error'; break }
    }
} finally {
    foreach ($process in $editor, $server) { if ($process -and -not $process.HasExited) { $process.Kill($true) } }
}
# Godot renames the file when it closes it.
$checks = @(Get-ChildItem -LiteralPath $Out -Filter 'checks.txt*' -File)
if ($checks.Count) { [System.IO.File]::ReadAllText($checks[0].FullName).TrimEnd() } else { 'FAIL  the editor did not start the test' }
# Errors of the dock itself, but for the part that sends it nonsense.
if ($Parts -ne 'garbage') {
    $log = [System.IO.File]::ReadAllLines($editorLog)
    for ($i = 1; $i -lt $log.Count; $i++) { if ($log[$i] -match '^\s+at: .*res://addons/hyperdot_dock/') { "FAIL  $($log[$i - 1].Trim()) $($log[$i].Trim())" } }
}
