#!/usr/bin/env pwsh
# Self-test of the lock on a results folder (#581): while one run has it, a second in the same folder stops at once with
# `results-busy` and leaves the first one's files and log alone; `setup` goes on without a log; another folder is free, and so is
# this one once the run ended or was killed. A stand-in holds the lock, and the runs that get past it stop at a Godot that is not
# there, so this needs neither Godot nor the network.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$pwshPath = (Get-Process -Id $PID).Path
$temp = Join-Path ([System.IO.Path]::GetTempPath()) "results-lock-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAIL   $What" -ForegroundColor Red; $failures.Add($What) }
}
# A stand-in run: takes the lock of $Dir as the kit does, writes the log and a report, and waits to be killed.
function Start-Holder([string]$Dir) {
    $ready = Join-Path $temp "ready-$([guid]::NewGuid().ToString('n'))"
    $file = Join-Path $temp 'holder.ps1'
    Set-Content -LiteralPath $file -Value @'
param($Lib, $Dir, $Ready)
$ErrorActionPreference = 'Stop'
. $Lib
if (-not (Enter-ResultsLock $Dir)) { exit 3 }
Start-RunLog (Join-Path $Dir 'hyperdot.log') -TestResults
Write-RunLog 'the first run'
New-Item -ItemType Directory -Force (Join-Path $Dir 'gut') | Out-Null
Set-Content -LiteralPath (Join-Path $Dir 'gut/gut.log') -Value 'first'
Set-Content -LiteralPath $Ready -Value 'ready'
Start-Sleep -Seconds 300
'@
    $process = Start-Process -FilePath $pwshPath -PassThru -RedirectStandardOutput "$ready.out" -RedirectStandardError "$ready.err" `
        -ArgumentList "-NoProfile -NonInteractive -File `"$file`" `"$(Join-Path $root 'ci/godot/lib/Common.ps1')`" `"$Dir`" `"$ready`""
    $until = [datetime]::UtcNow.AddSeconds(60)
    while (-not (Test-Path -LiteralPath $ready)) {
        if ($process.HasExited -or [datetime]::UtcNow -gt $until) { throw "the stand-in never took the lock: $(Get-Content -LiteralPath "$ready.err" -Raw)" }
        Start-Sleep -Milliseconds 50
    }
    return $process
}
# The kit on the game; Godot is a file that is not there, so a run that got past the lock ends with another code.
function Invoke-Kit([string[]]$Arguments) {
    $out = & $pwshPath -NoProfile -NonInteractive -File $kit @Arguments -Json -Quiet -Project $game 2>$null | Out-String
    return $out | ConvertFrom-Json -AsHashtable
}
function Get-Code($Doc) { if ($Doc.Contains('error') -and $Doc['error']) { $Doc['error']['code'] } else { '' } }

$waiting = $null
$saved = $env:GODOT_TOOLS_DIR, $env:GODOT_BIN
New-Item -ItemType Directory -Force $temp | Out-Null
try {
    $env:GODOT_TOOLS_DIR = Join-Path $temp 'tools'
    $env:GODOT_BIN = Join-Path $temp 'no-godot'
    $game = Join-Path $temp 'game'
    New-Item -ItemType Directory -Force $game | Out-Null
    Set-Content -LiteralPath (Join-Path $game 'project.godot') -Value "config_version=5`n`n[application]`n`nconfig/name=`"T`"`nconfig/features=PackedStringArray(`"4.8`")`n"
    $busy = Join-Path $temp 'results [1]'
    $holder = Start-Holder $busy

    foreach ($case in @(@('test', '-Results'), @('build', '-Results'), @('credits', '-Results'), @('shot', '-Output'))) {
        $doc = Invoke-Kit @($case[0], $case[1], $busy)
        $message = "$($doc['error']?['message'])"
        Assert-True ((Get-Code $doc) -eq 'results-busy' -and $message.Contains($busy) -and $message.Contains("$($case[1]) <folder>")) "$($case[0]) in a folder in use stops, naming it and $($case[1]): $(Get-Code $doc) $message"
    }
    Assert-True ((Get-Code (Invoke-Kit @('test', '-Results', (Join-Path $busy '../results [1]/')))) -eq 'results-busy') 'the same folder written another way is the same folder'
    $log = @([System.IO.File]::Open((Join-Path $busy 'hyperdot.log'), 'Open', 'Read', 'ReadWrite') | ForEach-Object { $reader = [System.IO.StreamReader]::new($_); $reader.ReadToEnd(); $reader.Dispose() })
    Assert-True ("$log" -match 'the first run' -and (Get-Content -LiteralPath (Join-Path $busy 'gut/gut.log')) -eq 'first') "the first run's log and report are as it left them: $log"

    $doc = Invoke-Kit @('setup', '-Results', $busy)
    Assert-True ((Get-Code $doc) -ne 'results-busy' -and -not $doc.Contains('log')) "setup goes on without a log: '$(Get-Code $doc)'"
    $other = Join-Path $temp 'other'
    Assert-True ((Get-Code (Invoke-Kit @('test', '-Results', $other))) -ne 'results-busy' -and (Test-Path -LiteralPath (Join-Path $other 'hyperdot.log'))) 'a folder of its own is free meanwhile'

    # Killed, as an agent's time-out does.
    $holder.Kill(); $holder.WaitForExit()
    Assert-True ((Get-Code (Invoke-Kit @('test', '-Results', $busy))) -ne 'results-busy') 'a killed run leaves the folder free'
    Assert-True ((Get-Code (Invoke-Kit @('test', '-Results', $busy))) -ne 'results-busy') 'and so does a run that ended with an error'

    . (Join-Path $root 'ci/godot/lib/Common.ps1')
    Assert-True ((Enter-ResultsLock $busy) -and (Enter-ResultsLock $busy)) 'the next run in the same PowerShell is not blocked by the last'
    Exit-ResultsLock
    # Stopped with Ctrl+C in a PowerShell that stays open. A stand-in for Godot that never answers keeps the run going.
    $sleeper = Join-Path $temp $(if ($IsWindows) { 'godot.cmd' } else { 'godot.sh' })
    Set-Content -LiteralPath $sleeper -Value $(if ($IsWindows) { "@ping -n 60 127.0.0.1 >nul" } else { "#!/bin/sh`nexec sleep 60" })
    if (-not $IsWindows) { & chmod +x $sleeper }
    $env:GODOT_BIN = $sleeper
    $shell = [PowerShell]::Create().AddScript("& '$kit' test -Quiet -Project '$game' -Results '$busy'")
    $running = $shell.BeginInvoke()
    $until = [datetime]::UtcNow.AddSeconds(60)
    $held = $false
    while (-not $held -and -not $running.IsCompleted -and [datetime]::UtcNow -lt $until) { Start-Sleep -Milliseconds 200; $held = -not (Enter-ResultsLock $busy); Exit-ResultsLock }
    Assert-True $held 'a run in this PowerShell holds its folder'
    $shell.Stop(); $shell.Dispose()
    Assert-True (Enter-ResultsLock $busy) 'and lets go of it when it is stopped, though the PowerShell goes on'
    Exit-ResultsLock

    # setup may download for minutes: a command started meanwhile is not refused.
    $setup = Start-Process -FilePath $pwshPath -PassThru -RedirectStandardOutput (Join-Path $temp 'setup.out') -RedirectStandardError (Join-Path $temp 'setup.err') `
        -ArgumentList "-NoProfile -NonInteractive -Command `". '$root/ci/godot/lib/Common.ps1'; . '$root/ci/godot/lib/Setup.ps1'; Use-InstallLock '4.8-stable-standard' { 'held'; Start-Sleep 60 }`""
    try {
        $until = [datetime]::UtcNow.AddSeconds(60)
        while (-not (Get-Content -LiteralPath (Join-Path $temp 'setup.out') -Raw) -and [datetime]::UtcNow -lt $until) { Start-Sleep -Milliseconds 100 }
        $env:GODOT_BIN = $null
        $waiting = Start-Process -FilePath $pwshPath -PassThru -RedirectStandardOutput (Join-Path $temp 'wait.out') -RedirectStandardError (Join-Path $temp 'wait.err') `
            -ArgumentList "-NoProfile -NonInteractive -File `"$kit`" setup -Project `"$game`" -Results `"$busy`""
        while (-not (Select-String -LiteralPath (Join-Path $temp 'wait.out') -Pattern 'Waiting for another run' -Quiet) -and -not $waiting.HasExited -and [datetime]::UtcNow -lt $until) { Start-Sleep -Milliseconds 100 }
        Assert-True (-not $waiting.HasExited -and (Enter-ResultsLock $busy)) 'a setup that waits or downloads does not hold the folder'
        Exit-ResultsLock
    } finally {
        foreach ($p in $setup, $waiting) { if ($p -and -not $p.HasExited) { $p.Kill($true); $p.WaitForExit() } }
    }

    # No place for lock files: the run goes on.
    Set-Content -LiteralPath (Join-Path $temp 'file') -Value 'x'
    $env:GODOT_TOOLS_DIR = Join-Path $temp 'file/tools'
    Assert-True ([bool](Enter-ResultsLock $busy)) 'where no lock file can be made a run goes on without one'
} finally {
    if (Test-Path variable:holder) { if (-not $holder.HasExited) { $holder.Kill(); $holder.WaitForExit() } }
    $env:GODOT_TOOLS_DIR, $env:GODOT_BIN = $saved
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}
if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed" -ForegroundColor Red; exit 1 }
Write-Host 'Two runs never share a results folder: the second stops with results-busy, and a run that ended or was killed blocks nothing'
exit 0
