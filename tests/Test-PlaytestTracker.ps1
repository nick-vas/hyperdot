#!/usr/bin/env pwsh
# Self-test of the GUT tests games copy with the GDScript playtest tracker (examples/gdscript/test/test_playtest_tracker.gd):
# their clean-up deletes only their own user:// folder. With a tracker that does not compile, before_each stops half-way
# and after_each still runs; it once took the empty path for the project folder and deleted the game's files (#580).
# Runs on throwaway copies of the example, never on the example itself. Needs Godot (GODOT_BIN, or the kit installs it)
# and git.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}

$work = Join-Path ([IO.Path]::GetTempPath()) "playtest-tracker-$PID"
New-Item -ItemType Directory -Force $work | Out-Null

# A copy of the example's tracked files, so nothing a local run left behind comes along.
function New-GameCopy([string]$Name) {
    $game = Join-Path $work $Name
    foreach ($file in @(& git -C $root ls-files -- examples/gdscript)) {
        $target = Join-Path $game ([IO.Path]::GetRelativePath('examples/gdscript', $file))
        New-Item -ItemType Directory -Force (Split-Path $target) | Out-Null
        Copy-Item -LiteralPath (Join-Path $root $file) -Destination $target
    }
    return $game
}
# Replaces text that must be there once: a fixture that no longer breaks anything would pass for the wrong reason.
function Edit-File([string]$Path, [string]$Find, [string]$Replace) {
    $text = [IO.File]::ReadAllText($Path)
    if ($text.Split($Find).Count -ne 2) { throw "$Path must hold '$Find' exactly once" }
    [IO.File]::WriteAllText($Path, $text.Replace($Find, $Replace))
}
function Get-RootFiles([string]$Game) { @(Get-ChildItem -LiteralPath $Game -File | ForEach-Object Name | Sort-Object) -join ' ' }
function Invoke-GameTest([string]$Game, [string]$Runners) {
    $out = & pwsh -NoProfile -NonInteractive -File $kit test -Json -Quiet -Project $Game -Runners $Runners -Results (Join-Path $work "results-$(Split-Path $Game -Leaf)") 2>$null
    if (-not $out) { throw "the kit printed no JSON for $Game (exit code $LASTEXITCODE)" }
    $result = ($out -join "`n") | ConvertFrom-Json
    # Says why in the log when no runner had a result, for example when Godot was not found.
    if (-not $result.PSObject.Properties['runnerResults']) { Write-Host "       the kit stopped before the runners: $($result | ConvertTo-Json -Compress -Depth 6)" }
    return $result
}
# 'passed', 'failed', or 'missing' when the run stopped before that runner had a result (as when the game's files are gone).
function Get-Verdict($Result, [string]$Name) {
    $runs = @(if ($Result.PSObject.Properties['runnerResults']) { $Result.runnerResults | Where-Object runner -EQ $Name })
    if ($runs.Count -eq 0) { return 'missing' }
    return $(if ($runs[0].ok) { 'passed' } else { 'failed' })
}

$tracker = 'playtest/playtest_tracker.gd'
$test = 'test/test_playtest_tracker.gd'
$oldData = $env:XDG_DATA_HOME
try {
    # Where user:// is on Linux, so what the tests leave there can be seen.
    if ($IsLinux) { $env:XDG_DATA_HOME = Join-Path $work 'data' }

    $good = New-GameCopy 'good'
    $before = Get-RootFiles $good
    $result = Invoke-GameTest $good 'gut'
    Assert-True ((Get-Verdict $result 'gut') -eq 'passed') 'with the tracker as shipped, gut passes'
    Assert-True ((Get-RootFiles $good) -eq $before) "and the game's root files stay ($before)"
    if ($IsLinux) {
        $left = @(Get-ChildItem -LiteralPath $work -Recurse -Directory -Filter 'playtests-test-*' | ForEach-Object Name)
        Assert-True ($left.Count -eq 0) "and the tests remove their own folders (left: $($left -join ', '))"
    }

    $broken = New-GameCopy 'broken'
    Edit-File (Join-Path $broken $tracker) 'get_datetime_string_from_system(true) + "Z"' 'get_datetime_string_from_system(true) - "Z"'
    $before = Get-RootFiles $broken
    $result = Invoke-GameTest $broken 'gut,flows,smoke'
    Assert-True ((Get-Verdict $result 'gut') -eq 'failed') 'with a tracker that does not compile, gut fails'
    Assert-True ((Get-RootFiles $broken) -eq $before) "and every root file is still there (now: $(Get-RootFiles $broken))"
    Assert-True ((Get-Verdict $result 'flows') -eq 'passed' -and (Get-Verdict $result 'smoke') -eq 'passed') 'and flows and smoke, which do not use the tracker, still pass'

    # The order on its own: the folder is set before anything can fail, so the clean-up has the right one without the guard.
    $order = New-GameCopy 'order'
    Edit-File (Join-Path $order $test) 'if not _folder.begins_with(FOLDER_PREFIX):' 'if false:'
    Edit-File (Join-Path $order $tracker) 'get_datetime_string_from_system(true) + "Z"' 'get_datetime_string_from_system(true) - "Z"'
    $before = Get-RootFiles $order
    $result = Invoke-GameTest $order 'gut'
    Assert-True ((Get-Verdict $result 'gut') -eq 'failed') 'without the guard, gut fails'
    Assert-True ((Get-RootFiles $order) -eq $before) "and every root file is still there (now: $(Get-RootFiles $order))"

    # The guard on its own: a before_each that stops before it has set the folder.
    $unset = New-GameCopy 'unset'
    Edit-File (Join-Path $unset $test) '_folder = FOLDER_PREFIX + str(randi())' '_folder = ""'
    Edit-File (Join-Path $unset $tracker) 'get_datetime_string_from_system(true) + "Z"' 'get_datetime_string_from_system(true) - "Z"'
    $before = Get-RootFiles $unset
    $result = Invoke-GameTest $unset 'gut'
    Assert-True ((Get-Verdict $result 'gut') -eq 'failed') 'with no test folder set, gut fails'
    Assert-True ((Get-RootFiles $unset) -eq $before) "and every root file is still there (now: $(Get-RootFiles $unset))"
} finally {
    $env:XDG_DATA_HOME = $oldData
    Remove-Item -LiteralPath $work -Recurse -Force
}

if ($failures.Count) { Write-Host "`n$($failures.Count) check(s) failed" -ForegroundColor Red; exit 1 }
Write-Host "`nAll playtest tracker checks passed"
exit 0 # the last kit call failed, as it should; a workflow step would end with its exit code
