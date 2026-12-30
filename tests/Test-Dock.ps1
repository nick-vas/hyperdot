#!/usr/bin/env pwsh
# Self-test of the editor dock (addons/hyperdot_dock): a real Godot editor with the real Claude Code, whose server is a
# stand-in with scripted replies (tests/dock/MockApi.ps1), so it needs no account and costs nothing. Each group of parts gets
# an editor, a copy of examples/gdscript and a home folder of its own: a chat with pictures, questions, plans and forms; tests
# run from the dock; an update of the kit; scenes and scripts that Claude and the user change at the same time; and rough
# treatment: long output, a killed Claude, the plugin turned off and on, messages that make no sense.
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

$groups = @(if ($Parts.Count) { $Parts -join ',' } else {
    'menus,attach,picture', 'model,queue', 'permission', 'sync', 'question,markdown', 'plan,form', 'complete', 'chats', 'undo', 'work', 'clear', 'stop',
    'teststop', 'update', 'bare', 'tests', 'screenshot', 'conflict', 'saving', 'details', 'flood', 'rapid', 'killed', 'toggle', 'garbage', 'soak'
})
$out = Join-Path ([System.IO.Path]::GetTempPath()) "hyperdot-dock-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
New-Item -ItemType Directory -Path $out | Out-Null
$script = Join-Path $PSScriptRoot 'dock/Invoke-DockPart.ps1'
$failed = 0
try {
    $runs = for ($i = 0; $i -lt $groups.Count; $i++) { [pscustomobject]@{ Parts = $groups[$i]; Port = $Port + $i } }
    $runs | ForEach-Object -ThrottleLimit $Jobs -Parallel {
        $folder = Join-Path $using:out ($_.Parts -replace ',', '-')
        $lines = @(& pwsh -NoProfile -NonInteractive -File $using:script -Parts $_.Parts -Out $folder -Port $_.Port -Godot $using:godot -Game $using:Game 2>&1 | ForEach-Object { "$_" })
        [pscustomobject]@{ Parts = $_.Parts; Lines = $lines; Failed = @($lines | Where-Object { $_ -cmatch '^FAIL' }).Count + [int]($lines -cnotcontains 'done') }
    } | ForEach-Object {
        Write-Host "== $($_.Parts)"
        foreach ($line in $_.Lines) { if ($line -cne 'done') { Write-Host $line -ForegroundColor ($line -cmatch '^FAIL' ? 'Red' : 'Gray') } }
        $failed += $_.Failed
    }
} finally {
    if ($KeepOutput) { Write-Host "Kept in $out" } else { Remove-Item -LiteralPath $out -Recurse -Force -ErrorAction SilentlyContinue }
}
if ($failed) { throw "$failed dock check(s) failed" }
Write-Host "Dock self-test passed ($($groups.Count) group(s))"
exit 0
