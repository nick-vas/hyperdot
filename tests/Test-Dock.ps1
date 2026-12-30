#!/usr/bin/env pwsh
# Self-test of the editor dock (addons/hyperdot_dock): a real Godot editor with the real Claude Code, whose server is a
# stand-in with scripted replies (tests/dock/MockApi.ps1), so it needs no account and costs nothing. Each group of parts gets
# an editor, a copy of examples/gdscript and a home folder of its own: a chat with pictures, questions, plans and forms; tests
# run from the dock; an update of the kit; scenes and scripts that Claude and the user change at the same time; and rough
# treatment: long output, a killed Claude, the plugin turned off and on, messages that make no sense.
# The part `hidden` keeps the dock closed at first, on Godot 4.4 as well (the kit installs it), and counts the starts of Claude Code.
# On Linux, by hand: Godot (GODOT_BIN, or the kit installs it), a display (Xvfb, xvfb-run) and `claude` on PATH.
# -Parts menus,model runs those parts, as one group; -KeepOutput leaves the folder, with pictures of the dock, and names it.
param([string[]]$Parts = @(), [int]$Port = 9600, [ValidateRange(1, 8)][int]$Jobs = 3, [string]$Game, [switch]$KeepOutput)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
foreach ($lib in 'Common', 'Setup', 'Detect') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
if (-not $IsLinux) { throw 'This test runs on Linux only: it gives each editor a home folder and a display of its own.' }
foreach ($program in 'claude', 'xvfb-run', 'git') { if (-not (Get-Command $program -CommandType Application -ErrorAction Ignore)) { throw "$program is not on PATH; this test needs it." } }
$godot = if ($env:GODOT_BIN) { $env:GODOT_BIN } else { Install-GodotTools -Version (ConvertTo-GodotVersion $script:KitGodotVersion) -Mono $false 6>$null 4>$null; $env:GODOT_BIN }

# Godot 4.4, the oldest the dock runs on, shows every dock for a moment as it lays out the editor (#670): 'hidden' runs on it too.
$oldGodot = if (-not $Parts.Count -or $Parts -contains 'hidden') {
    $chosen = $env:GODOT_BIN
    try { Install-GodotTools -Version '4.4' -Mono $false 6>$null 4>$null; $env:GODOT_BIN } finally { $env:GODOT_BIN = $chosen }
}

$groups = @(if ($Parts.Count) { $Parts -join ',' } else {
    'hidden', 'early', 'menus,attach,picture', 'model,queue', 'permission', 'sync', 'question,markdown', 'plan,form', 'complete', 'chats', 'undo', 'work', 'clear', 'stop',
    'teststop', 'update', 'bare', 'tests', 'screenshot', 'conflict', 'saving', 'details', 'flood', 'rapid', 'killed', 'toggle', 'garbage', 'soak'
})
$out = Join-Path ([System.IO.Path]::GetTempPath()) "hyperdot-dock-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
New-Item -ItemType Directory -Path $out | Out-Null
$script = Join-Path $PSScriptRoot 'dock/Invoke-DockPart.ps1'
$failed = 0
try {
    $runs = @(for ($i = 0; $i -lt $groups.Count; $i++) { [pscustomobject]@{ Name = $groups[$i]; Parts = $groups[$i]; Port = $Port + $i; Godot = $godot } })
    if ($oldGodot) { $runs += [pscustomobject]@{ Name = 'hidden on Godot 4.4'; Parts = 'hidden'; Port = $Port + $groups.Count; Godot = $oldGodot } }
    $runs | ForEach-Object -ThrottleLimit $Jobs -Parallel {
        $folder = Join-Path $using:out ($_.Name -replace '[, ]', '-')
        $lines = @(& pwsh -NoProfile -NonInteractive -File $using:script -Parts $_.Parts -Out $folder -Port $_.Port -Godot $_.Godot -Game $using:Game 2>&1 | ForEach-Object { "$_" })
        [pscustomobject]@{ Name = $_.Name; Lines = $lines; Failed = @($lines | Where-Object { $_ -cmatch '^FAIL' }).Count + [int]($lines -cnotcontains 'done') }
    } | ForEach-Object {
        Write-Host "== $($_.Name)"
        foreach ($line in $_.Lines) { if ($line -cne 'done') { Write-Host $line -ForegroundColor ($line -cmatch '^FAIL' ? 'Red' : 'Gray') } }
        $failed += $_.Failed
    }
} finally {
    if ($KeepOutput) { Write-Host "Kept in $out" } else { Remove-Item -LiteralPath $out -Recurse -Force -ErrorAction SilentlyContinue }
}
if ($failed) { throw "$failed dock check(s) failed" }
Write-Host "Dock self-test passed ($($runs.Count) group(s))"
exit 0
