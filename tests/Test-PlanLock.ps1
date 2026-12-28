#!/usr/bin/env pwsh
# Self-test of the lock on plan/plan.json (#627): a plan command that changes the plan holds it from its read to its write, so
# two at once (the plugin's two Stop hooks run in parallel) each keep their change; one that waits for 60 s stops with
# `plan-busy` and changes nothing; reading the plan never waits. Needs neither Godot nor the network.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$pwshPath = (Get-Process -Id $PID).Path
$temp = Join-Path ([System.IO.Path]::GetTempPath()) "plan-lock-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAIL   $What" -ForegroundColor Red; $failures.Add($What) }
}
$saved = $env:GODOT_TOOLS_DIR
try {
    $env:GODOT_TOOLS_DIR = Join-Path $temp 'tools'
    $game = Join-Path $temp 'game'
    New-Item -ItemType Directory -Force $game | Out-Null
    Set-Content -LiteralPath (Join-Path $game 'project.godot') -Value "config_version=5`n`n[application]`n`nconfig/name=`"T`"`nconfig/features=PackedStringArray(`"4.8`")`n"
    $invoke = { param($Pwsh, $Kit, $Game, $Arguments) & $Pwsh -NoProfile -NonInteractive -File $Kit plan -Json -Project $Game @Arguments 2>$null | Out-String | ConvertFrom-Json }
    $made = & $invoke $pwshPath $kit $game @('-Do', 'init')
    Assert-True $made.ok 'a plan is made'
    $jobs = @(foreach ($i in 1..4) { Start-ThreadJob $invoke -ArgumentList $pwshPath, $kit, $game, @('-Do', 'add', '-Title', "task $i") })
    $results = @($jobs | Wait-Job | Receive-Job)
    $jobs | Remove-Job
    $tasks = @((Get-Content -LiteralPath (Join-Path $game 'plan/plan.json') -Raw | ConvertFrom-Json).tasks)
    Assert-True (@($results | Where-Object ok).Count -eq 4 -and @($tasks | ForEach-Object title | Sort-Object -Unique).Count -eq 4 -and @($tasks | ForEach-Object id | Sort-Object -Unique).Count -eq 4) "four tasks added at once are all kept, each with its own id ($(@($tasks | ForEach-Object { "$($_.id) $($_.title)" }) -join ', '))"

    . (Join-Path $root 'ci/godot/lib/Common.ps1')
    $lock = Enter-PlanLock (Join-Path $game 'plan/plan.json') 0
    try {
        $before = Get-Content -LiteralPath (Join-Path $game 'plan/plan.json') -Raw
        $busy = Start-ThreadJob $invoke -ArgumentList $pwshPath, $kit, $game, @('-Do', 'add', '-Title', 'late')
        $watch = [System.Diagnostics.Stopwatch]::StartNew()
        $read = & $invoke $pwshPath $kit $game @()
        Assert-True ($read.ok -and $watch.Elapsed.TotalSeconds -lt 40) "reading a plan in use does not wait ($([int]$watch.Elapsed.TotalSeconds) s)"
        $late = $busy | Wait-Job | Receive-Job
        $busy | Remove-Job
        Assert-True (-not $late.ok -and $late.error.code -eq 'plan-busy' -and $late.error.message -match 'plan\.json') "a change that waits too long stops with plan-busy: $($late.error.code)"
        Assert-True ((Get-Content -LiteralPath (Join-Path $game 'plan/plan.json') -Raw) -eq $before) 'and leaves the plan as it is'
    } finally { $lock.Dispose() }
} finally {
    $env:GODOT_TOOLS_DIR = $saved
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}
if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed" -ForegroundColor Red; exit 1 }
Write-Host 'Plan lock self-test passed'
exit 0
