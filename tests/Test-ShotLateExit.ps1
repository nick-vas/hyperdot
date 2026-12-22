#!/usr/bin/env pwsh
# Self-test of shot on a game whose shutdown never ends (tests/shot-hang-fixture: an autoload joins a thread that never stops in
# _exit_tree, #461). shot must return soon after its last picture, not at HYPERDOT_TIMEOUT; keep the picture; report lateExit
# with the scene and the grace; and leave no Godot of that run alive. And a kit killed in the middle of shot takes its Godot with it (#462). Needs Godot (GODOT_BIN, or the kit installs it) and a
# display (Xvfb :99, DISPLAY=:99).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = @()
$temp = Join-Path ([System.IO.Path]::GetTempPath()) "shotlate-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
$project = Join-Path $temp 'game'
New-Item -ItemType Directory -Force $project | Out-Null
Copy-Item -Path (Join-Path $PSScriptRoot 'shot-hang-fixture/*') -Destination $project -Recurse
$out = Join-Path $temp 'out'
$err = Join-Path $temp 'stderr.txt'
# Starts a program with each argument passed as it is (no quoting by hand), its output read and dropped.
function Start-Quiet([string]$File, [string[]]$Arguments) {
    $info = [System.Diagnostics.ProcessStartInfo]::new($File)
    foreach ($argument in $Arguments) { $info.ArgumentList.Add($argument) }
    $info.UseShellExecute = $false
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $process = [System.Diagnostics.Process]::Start($info)
    $process.BeginOutputReadLine()
    $process.BeginErrorReadLine()
    return $process
}
# Godot's own processes of this run, found by the project path on their command line.
# The command line is read once: a process may end between two reads.
function Get-RunGodot { @(Get-Process | Where-Object { $line = "$($_.CommandLine)"; $_.Id -ne $PID -and $line.Contains($project) -and $line -notmatch 'hyperdot\.ps1' }) }

# A time limit far above the grace, so returning in time can only be the grace's doing.
$env:HYPERDOT_TIMEOUT = '300'
$clock = [System.Diagnostics.Stopwatch]::StartNew()
$json = & pwsh -NoProfile -NonInteractive -File $kit shot -Project $project -Scene res://main.tscn -Resolution 320x180 -Frames 5 -Output $out -Json 2>$err
$seconds = $clock.Elapsed.TotalSeconds
Remove-Item Env:HYPERDOT_TIMEOUT
try { $result = $json | Out-String | ConvertFrom-Json }
catch { throw "shot printed no JSON: $((Get-Content -LiteralPath $err -Raw) -replace '\s+$', '')" }

if (-not $result.ok) { $failures += "a game that only hangs on quitting should keep its pictures: $($result.error.code) $($result.error.message)" }
elseif (@($result.shots).Count -ne 1 -or -not (Test-Path -LiteralPath @($result.shots)[0].file)) { $failures += "the picture should be kept: $($result.shots | ConvertTo-Json -Depth 4 -Compress)" }
# Import, the picture and the grace (10 s) fit well within 120 s; the time limit is 300.
if ($seconds -gt 120) { $failures += "shot returned after $([int]$seconds) s, expected the grace after the last picture, not the time limit" }
if (-not $result.PSObject.Properties['lateExit'] -or -not $result.lateExit) { $failures += "lateExit should report the late exit: $($json -join ' ')" }
else {
    if ($result.lateExit.afterScene -ne 'res://main.tscn' -or $result.lateExit.graceSec -ne 10) { $failures += "lateExit should name the scene and the grace: $($result.lateExit | ConvertTo-Json -Depth 3 -Compress)" }
    if ($result.lateExit.stopped -ne $true -or $null -ne $result.lateExit.exitCode) { $failures += "lateExit should say the kit stopped Godot: $($result.lateExit | ConvertTo-Json -Depth 3 -Compress)" }
    if ($result.lateExit.message -notmatch 'did not exit within 10 s') { $failures += "lateExit.message: $($result.lateExit.message)" }
}
if ((Get-Content -LiteralPath $err -Raw) -notmatch 'WARN: Godot did not exit') { $failures += 'the late exit should be a warning in the log' }
Start-Sleep -Seconds 2
$left = Get-RunGodot
if ($left) { $failures += "Godot of this run is still alive: $(@($left | ForEach-Object { $_.Id }) -join ', ')"; $left | ForEach-Object { $_.Kill($true) } }

# A game that exits normally reports no late exit.
$fine = Join-Path $temp 'fine'
Copy-Item -LiteralPath $project -Destination $fine -Recurse
(Get-Content -LiteralPath (Join-Path $fine 'project.godot') -Raw) -replace '(?ms)\[autoload\].*?(?=\[rendering\])', '' | Set-Content -LiteralPath (Join-Path $fine 'project.godot') -NoNewline
$plain = & pwsh -NoProfile -NonInteractive -File $kit shot -Project $fine -Scene res://main.tscn -Resolution 320x180 -Frames 5 -Output (Join-Path $temp 'fine-out') -Json 2>$null | Out-String | ConvertFrom-Json
if (-not $plain.ok -or $null -ne $plain.lateExit) { $failures += "a game that exits should report lateExit null: $($plain | ConvertTo-Json -Depth 4 -Compress)" }

# A kit stopped from outside in the middle of shot (an agent's TaskStop kills its pwsh alone): its Godot ends with it (#462).
$long = Start-Quiet (Get-Process -Id $PID).Path @('-NoProfile', '-NonInteractive', '-File', $kit, 'shot', '-Project', $fine, '-Scene', 'res://main.tscn', '-Resolution', '320x180', '-Frames', '1000000', '-Output', (Join-Path $temp 'long-out'), '-Json')
$project = $fine
$running = @()
foreach ($i in 1..120) { $running = Get-RunGodot; if ($running) { break }; Start-Sleep -Milliseconds 500 }
if (-not $running) { $failures += 'shot with a million frames never started Godot' }
else {
    Start-Sleep -Seconds 2
    $long.Kill()
    $left = @()
    foreach ($i in 1..40) { $left = Get-RunGodot; if (-not $left) { break }; Start-Sleep -Milliseconds 250 }
    if ($left) { $failures += "Godot outlived the killed kit by 10 s: $(@($left | ForEach-Object { $_.Id }) -join ', ')"; $left | ForEach-Object { $_.Kill($true) } }
}
Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
if ($failures) {
    foreach ($failure in $failures) { Write-Host "FAIL $failure" }
    exit 1
}
Write-Host "shot of a game that never finishes quitting returned in $([int]$seconds) s with its picture and lateExit, and left no Godot running; a killed kit took its Godot with it"
