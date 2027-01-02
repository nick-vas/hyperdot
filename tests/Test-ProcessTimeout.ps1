#!/usr/bin/env pwsh
# Self-test of Invoke-Logged's time limit: a program that hangs is stopped, with its child processes, and returns 124; one
# stopped at an abort line returns 125 at once (#731); one that finishes keeps its exit code and its output; a program started by a kit that is killed ends with it. And every program the kit starts sees HYPERDOT_RUN=1. pwsh itself is the test program, so this runs on every OS.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../ci/godot/lib/Common.ps1')

$pwshPath = (Get-Process -Id $PID).Path
$log = Join-Path ([IO.Path]::GetTempPath()) "process-timeout-$PID.log"
$failures = @()

$env:HYPERDOT_TIMEOUT = '3'
$clock = [Diagnostics.Stopwatch]::StartNew()
# The child starts a grandchild that would outlive it, as a game's helper process might.
$hang = "Write-Output started; Start-Process '$pwshPath' -ArgumentList '-NoProfile', '-Command', '`"Start-Sleep 120`"' -NoNewWindow; Start-Sleep 120"
$code = Invoke-Logged $pwshPath @('-NoProfile', '-Command', $hang) $log
$seconds = $clock.Elapsed.TotalSeconds
$text = Get-Content -LiteralPath $log -Raw
if ($code -ne 124) { $failures += "hung program returned $code, expected 124" }
if ($seconds -gt 15) { $failures += "hung program was stopped after $([int]$seconds) s, expected about 3" }
if ($text -notmatch 'started' -or $text -notmatch 'was still running after 3 s') { $failures += "hung program's log: $text" }

# A program that closes its output and then hangs: both pipes reach their end, and the wait for its exit has the limit too.
if (-not $IsWindows) {
    $clock.Restart()
    $code = Invoke-Logged sh @('-c', 'echo started; exec >/dev/null 2>&1; sleep 60') $log
    $seconds = $clock.Elapsed.TotalSeconds
    if ($code -ne 124 -or $seconds -gt 15) { $failures += "a program that closed its output and hung returned $code after $([int]$seconds) s, expected 124 after about 3" }
}

# -DoneLine: once the program prints it, it gets the grace to exit, then it is stopped with its children (#461); a program that exits
# within the grace keeps its exit code.
$env:HYPERDOT_TIMEOUT = "60"
$clock.Restart()
$code = Invoke-Logged $pwshPath @("-NoProfile", "-Command", "Write-Output work; Write-Output finished; Start-Sleep 120") $log -DoneLine "^finished$" -DoneGraceSec 2
$seconds = $clock.Elapsed.TotalSeconds
$run = $script:LastLoggedRun
if ($code -ne 124 -or -not $run.StoppedAfterDone -or $seconds -gt 20) { $failures += "a program that hung after its done line returned $code after $([int]$seconds) s (stopped after done: $($run.StoppedAfterDone)), expected 124 after about 2" }
if ((Get-Content -LiteralPath $log -Raw) -notmatch "printed that it was done but was still running 2 s later") { $failures += "the log should say why it was stopped: $(Get-Content -LiteralPath $log -Raw)" }
if (Get-Process -Id $run.Pid -ErrorAction SilentlyContinue) { $failures += "the program stopped after its done line is still alive ($($run.Pid))" }
$code = Invoke-Logged $pwshPath @("-NoProfile", "-Command", "Write-Output finished; exit 5") $log -DoneLine "^finished$" -DoneGraceSec 2
if ($code -ne 5 -or $script:LastLoggedRun.StoppedAfterDone -or -not $script:LastLoggedRun.DoneSeen) { $failures += "a program that exits after its done line should keep its code: $code" }
# -AbortLine: a line from which the run can never finish (#731: a GUT release that does not run on this Godot errors in its
# own scripts as it loads) stops the program at once with 125, however far from its time limit; a done line first wins, as
# the program was done.
$env:HYPERDOT_TIMEOUT = "60"
$clock.Restart()
$abortLine = '^\s*at:.*addons[/\\]gut[/\\]'
$code = Invoke-Logged $pwshPath @("-NoProfile", "-Command", "Write-Output work; Write-Output '   at: GDScript::reload (res://addons/gut/test_base.gd:5)'; Start-Sleep 120") $log -DoneLine '^Results saved to ' -AbortLine $abortLine
$seconds = $clock.Elapsed.TotalSeconds
$run = $script:LastLoggedRun
if ($code -ne 125 -or -not $run.Aborted -or $run.DoneSeen) { $failures += "a program that hit the abort line returned $code (aborted: $($run.Aborted), done seen: $($run.DoneSeen)), expected 125" }
if ($seconds -gt 20) { $failures += "the abort line was acted on after $([int]$seconds) s, expected at once" }
if ((Get-Content -LiteralPath $log -Raw) -notmatch 'was stopped at a line matching') { $failures += "the log should say why it was stopped: $(Get-Content -LiteralPath $log -Raw)" }
$clock.Restart()
$code = Invoke-Logged $pwshPath @("-NoProfile", "-Command", "Write-Output 'Results saved to x'; Write-Output '   at: GDScript::reload (res://addons/gut/test_base.gd:5)'; Start-Sleep 1; exit 7") $log -DoneLine '^Results saved to ' -AbortLine $abortLine -DoneGraceSec 2
$seconds = $clock.Elapsed.TotalSeconds
if ($code -ne 7 -or $script:LastLoggedRun.Aborted) { $failures += "a done line before the abort line should win: $code (aborted: $($script:LastLoggedRun.Aborted)), expected 7" }
# -TimeoutSec: a limit of its own for a program known to be short (export -Run, #495); HYPERDOT_TIMEOUT, when set, goes before it.
$code = Invoke-Logged $pwshPath @('-NoProfile', '-Command', 'Start-Sleep 4; exit 6') $log -TimeoutSec 1
if ($code -ne 6) { $failures += "HYPERDOT_TIMEOUT should go before -TimeoutSec: $code, expected 6" }
Remove-Item Env:HYPERDOT_TIMEOUT
$clock.Restart()
$code = Invoke-Logged $pwshPath @('-NoProfile', '-Command', 'Start-Sleep 60') $log -TimeoutSec 2
if ($code -ne 124 -or $clock.Elapsed.TotalSeconds -gt 15) { $failures += "-TimeoutSec 2 returned $code after $([int]$clock.Elapsed.TotalSeconds) s, expected 124 after about 2" }
$code = Invoke-Logged $pwshPath @('-NoProfile', '-Command', 'Write-Output out; [Console]::Error.WriteLine(''err''); exit 3') $log
$lines = @(Get-Content -LiteralPath $log)
if ($code -ne 3) { $failures += "finished program returned $code, expected 3" }
if ('out' -notin $lines -or 'err' -notin $lines) { $failures += "finished program's log: $($lines -join ' | ')" }

# Every program the kit starts sees HYPERDOT_RUN=1, so a game can tell a kit run from a player's (issue 309); the kit's own
# process does not get it, so a shell that ran the kit does not keep it.
[Environment]::SetEnvironmentVariable('HYPERDOT_RUN', $null)
$code = Invoke-Logged $pwshPath @('-NoProfile', '-Command', 'Write-Output "run=$env:HYPERDOT_RUN"') $log
if ('run=1' -notin @(Get-Content -LiteralPath $log)) { $failures += "a program Invoke-Logged starts should see HYPERDOT_RUN=1: $(Get-Content -LiteralPath $log -Raw)" }
$bounded = Invoke-ExternalBounded $pwshPath @('-NoProfile', '-Command', 'Write-Output "run=$env:HYPERDOT_RUN"')
if ('run=1' -notin @($bounded.Lines)) { $failures += "a program Invoke-ExternalBounded starts should see HYPERDOT_RUN=1: $($bounded.Lines -join ' | ')" }
if ($env:HYPERDOT_RUN) { $failures += "the kit's own process should not get HYPERDOT_RUN: $env:HYPERDOT_RUN" }
Remove-Item -LiteralPath $log

# A kit killed from outside (TaskStop) skips its finally blocks: what Invoke-Logged started must end with it anyway (#462).
# A child pwsh stands in for the kit; its program starts a sleeper and writes the sleeper's PID down; the "kit" is killed
# alone (not its tree), and the sleeper must be gone a few seconds later. A sleeper left behind by a program that finished
# normally (a build server) lives on.
$work = Join-Path ([IO.Path]::GetTempPath()) "process-orphan-$PID"
New-Item -ItemType Directory -Force $work | Out-Null
$pidFile = Join-Path $work 'sleeper.txt'
$program = Join-Path $work 'program.ps1'
$standIn = Join-Path $work 'kit.ps1'
Set-Content -LiteralPath $program -Value @'
param([string]$PidFile, [string]$Then)
$sleeper = Start-Process (Get-Process -Id $PID).Path -ArgumentList '-NoProfile', '-Command', 'Start-Sleep 300' -PassThru -RedirectStandardOutput "$PidFile.out"
Set-Content -LiteralPath $PidFile -Value $sleeper.Id
if ($Then -eq 'hang') { Start-Sleep 300 }
'@
Set-Content -LiteralPath $standIn -Value @'
param([string]$Common, [string]$Program, [string]$PidFile, [string]$Then)
. $Common
$null = Invoke-Logged (Get-Process -Id $PID).Path @('-NoProfile', '-File', $Program, '-PidFile', $PidFile, '-Then', $Then)
'@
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
function Start-StandIn([string]$Then) {
    Remove-Item -LiteralPath $pidFile -ErrorAction SilentlyContinue
    $standInArgs = @('-NoProfile', '-NonInteractive', '-File', $standIn, '-Common', (Join-Path $PSScriptRoot '../ci/godot/lib/Common.ps1'), '-Program', $program, '-PidFile', $pidFile, '-Then', $Then)
    return Start-Quiet $pwshPath $standInArgs
}
function Wait-SleeperPid {
    foreach ($i in 1..80) {
        if (Test-Path -LiteralPath $pidFile) { $text = (Get-Content -LiteralPath $pidFile -Raw); if ($text -and $text.Trim()) { return [int]$text.Trim() } }
        Start-Sleep -Milliseconds 250
    }
    return 0
}
$standInProcess = Start-StandIn 'hang'
$sleeper = Wait-SleeperPid
if ($sleeper -eq 0) { $failures += 'the stand-in kit never started its sleeper' }
else {
    $standInProcess.Kill()   # the kit alone, as TaskStop does: no finally, no tree kill
    $gone = $false
    foreach ($i in 1..40) { if (-not (Get-Process -Id $sleeper -ErrorAction SilentlyContinue)) { $gone = $true; break }; Start-Sleep -Milliseconds 250 }
    if (-not $gone) { $failures += "a process the kit started ($sleeper) outlived the killed kit by 10 s"; Stop-Process -Id $sleeper -Force -ErrorAction SilentlyContinue }
}
$standInProcess = Start-StandIn 'exit'
$sleeper = Wait-SleeperPid
if (-not $standInProcess.WaitForExit(60000)) { $failures += 'the stand-in kit did not finish'; $standInProcess.Kill($true) }
elseif ($sleeper -eq 0) { $failures += 'the stand-in kit never started its sleeper' }
else {
    Start-Sleep -Seconds 3
    if (-not (Get-Process -Id $sleeper -ErrorAction SilentlyContinue)) { $failures += 'a process left running by a program that finished normally should live on after the kit' }
    else { Stop-Process -Id $sleeper -Force }
}
Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue

if ($failures) {
    foreach ($failure in $failures) { Write-Host "FAIL $failure" }
    exit 1
}
Write-Host "Invoke-Logged stops a hung program after its time limit (code 124), stops one at an abort line at once (code 125) and keeps a finished one's exit code; the programs the kit starts see HYPERDOT_RUN=1"
