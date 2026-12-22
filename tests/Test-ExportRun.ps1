#!/usr/bin/env pwsh
# Self-test of `export -Run`'s answer about builds it did not launch (#473), on a copy of examples/gdscript with a Windows
# and a Linux preset: a build only another system can run is export-run-skipped, with the export itself done; both together
# pass, with a warning that names the one not launched; a build that fails when launched says launched false; without -Run
# nothing is said. Needs Godot (GODOT_BIN, or the kit installs it) and its export templates, on Linux or Windows.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$failed = 0
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $script:failed++ }
}
$work = Join-Path ([System.IO.Path]::GetTempPath()) "export-run-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
$game = Join-Path $work 'game'
function Invoke-Export([string[]]$Arguments) {
    $out = & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') export -Json -Quiet -Project $game -Output (Join-Path $work 'out') -Results (Join-Path $work 'results') @Arguments 2>$null
    return ($out | Out-String | ConvertFrom-Json)
}
function Get-Code($Result) { return $(if ($Result.ok) { 'ok' } else { $Result.error.code }) }
try {
    New-Item -ItemType Directory $work | Out-Null
    Copy-Item -Recurse (Join-Path $root 'examples/gdscript') $game
    foreach ($folder in '.godot', 'addons') { if (Test-Path -LiteralPath (Join-Path $game $folder)) { Remove-Item -LiteralPath (Join-Path $game $folder) -Recurse -Force } }
    $preset = { param([int]$Index, [string]$Name, [string]$Platform, [string]$File)
        "[preset.$Index]`n`nname=`"$Name`"`nplatform=`"$Platform`"`nrunnable=true`ncustom_features=`"`"`nexport_filter=`"all_resources`"`ninclude_filter=`"`"`nexclude_filter=`"test/*, addons/gut/*`"`nexport_path=`"../build/$File`"`n`n[preset.$Index.options]`n`nbinary_format/embed_pck=false`nbinary_format/architecture=`"x86_64`"`n`n" }
    Set-Content -LiteralPath (Join-Path $game 'export_presets.cfg') ((& $preset 0 'Windows' 'Windows Desktop' 'game.exe') + (& $preset 1 'Linux' 'Linux' 'game.x86_64'))
    $own = if ($IsWindows) { 'Windows' } else { 'Linux' }
    $other = if ($IsWindows) { 'Linux' } else { 'Windows' }

    $r = Invoke-Export @('-Preset', $other, '-Run')
    $entry = @($r.exports)[0]
    Assert-True ((Get-Code $r) -eq 'export-run-skipped' -and $r.error.message -match "'$other'") "-Run of a $other build here: $(Get-Code $r)"
    Assert-True ($entry.run.launched -eq $false -and $entry.run.reason -match 'cannot be launched on' -and (Test-Path -LiteralPath $entry.file)) "the build is there, and says why it was not launched: $($entry.run | ConvertTo-Json -Compress -Depth 4)"
    $r = Invoke-Export @('-Preset', "$other,$own", '-Run')
    $runs = @{}; foreach ($e in @($r.exports)) { $runs[$e.preset] = $e.run }
    Assert-True ($r.ok -and $runs[$own].launched -and $null -eq $runs[$own].reason -and -not $runs[$other].launched) "both: passes, $own launched and $other not ($(Get-Code $r))"
    Assert-True (@($r.warnings).Count -eq 1 -and $r.warnings[0] -match "'$other'" -and $r.warnings[0] -notmatch "'$own'") "the warning names the one not launched: $($r.warnings)"
    $line = Get-Content -LiteralPath (Join-Path $game '.godot/hyperdot-history.jsonl') | Select-Object -Last 1 | ConvertFrom-Json
    Assert-True ($line.run -and (@($line.launched) -join ',') -eq $own) 'the history names the one launched'
    $r = Invoke-Export @('-Preset', $other)
    Assert-True ($r.ok -and -not @($r.exports)[0].PSObject.Properties['run'] -and -not $r.PSObject.Properties['warnings']) 'without -Run: no run field, no warning'
    # A build that prints an engine error when it is launched.
    Add-Content -LiteralPath (Join-Path $game 'main.gd') -Value "`nfunc _notification(what: int) -> void:`n`tif what == NOTIFICATION_READY and OS.has_feature(`"template`"): push_error(`"broken in the build`")"
    $r = Invoke-Export @('-Preset', $own, '-Run')
    Assert-True ((Get-Code $r) -eq 'engine-errors' -and @($r.exports)[0].run.launched -eq $false) "a build that fails when launched: $(Get-Code $r), launched $(@($r.exports)[0].run.launched)"
} finally {
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
}
if ($failed) { throw "$failed export -Run check(s) failed" }
Write-Host 'export -Run self-test passed'
# Some kit runs failed on purpose; GitHub's pwsh wrapper would exit with the last one's code.
exit 0
