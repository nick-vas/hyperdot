#!/usr/bin/env pwsh
# Self-test of an export that prints engine errors (#544), on fresh copies of examples/gdscript. Godot prints what is wrong
# with a scene only when it converts it, and takes it from .godot/exported after that: the same export failed once and then
# passed. A preset that packs GUT 9.7.1 (which has such a scene) and a game's own broken scene must both fail each time, the
# first with the exclude_filter line that leaves GUT out; with that line the export passes.
# Needs Godot (GODOT_BIN, or the kit installs it) and its export templates, on Linux or Windows.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$failed = 0
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $script:failed++ }
}
$work = Join-Path ([System.IO.Path]::GetTempPath()) "export-gut-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
$name = if ($IsWindows) { 'Windows' } else { 'Linux' }
function New-Game([string]$Folder, [string]$Filter) {
    $game = Join-Path $work $Folder
    Copy-Item -Recurse (Join-Path $root 'examples/gdscript') $game
    foreach ($made in '.godot', 'addons') { if (Test-Path -LiteralPath (Join-Path $game $made)) { Remove-Item -LiteralPath (Join-Path $game $made) -Recurse -Force } }
    Set-Filter $game $Filter
    return $game
}
function Set-Filter([string]$Game, [string]$Line, [string]$ExportFilter = 'all_resources') {
    $platform, $file = if ($IsWindows) { 'Windows Desktop', 'game.exe' } else { 'Linux', 'game.x86_64' }
    Set-Content -LiteralPath (Join-Path $Game 'export_presets.cfg') "[preset.0]`n`nname=`"$name`"`nplatform=`"$platform`"`nrunnable=true`ncustom_features=`"`"`nexport_filter=`"$ExportFilter`"`ninclude_filter=`"`"`n$Line`nexport_path=`"../build/$file`"`n`n[preset.0.options]`n`nbinary_format/embed_pck=false`nbinary_format/architecture=`"x86_64`"`n"
}
function Invoke-Export([string]$Game) {
    $out = & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') export -Json -Quiet -Project $Game -Preset $name -Output "$Game-out" -Results "$Game-results" 2>$null
    return ($out | Out-String | ConvertFrom-Json)
}
function Get-Code($Result) { return $(if ($Result.ok) { 'ok' } else { $Result.error.code }) }
function Get-Warnings($Result) { return @(if ($Result.PSObject.Properties['warnings']) { $Result.warnings }) }
$message = 'Cannot set object script'
$fix = 'exclude_filter="notes/*, addons/gut/*, test/*"'
try {
    New-Item -ItemType Directory $work | Out-Null
    $game = New-Game 'gut' 'exclude_filter="notes/*"'
    foreach ($time in 'first', 'second') {
        $r = Invoke-Export $game
        Assert-True ((Get-Code $r) -eq 'engine-errors' -and "$($r.engineErrors.message)" -match $message) "GUT packed, $time export: $(Get-Code $r)"
        Assert-True ((Get-Code $r) -ne 'ok' -and $r.error.message.Contains($fix)) "the error gives the filter: $(if (-not $r.ok) { $r.error.message })"
        Assert-True (@(Get-Warnings $r).Count -eq 1 -and "$(Get-Warnings $r)".Contains($fix)) "so does the warning: $(Get-Warnings $r)"
    }
    Set-Filter $game $fix
    $r = Invoke-Export $game
    Assert-True ($r.ok -and @(Get-Warnings $r).Count -eq 0) "with that line: $(Get-Code $r), no warning"

    # The other ways to leave GUT out give no warning, and tests beside game code are named one by one, never with their folder.
    New-Item -ItemType Directory (Join-Path $game 'src') | Out-Null
    Set-Content -LiteralPath (Join-Path $game 'src/player.gd') "extends Node`n"
    Set-Content -LiteralPath (Join-Path $game 'src/test_player.gd') "extends GutTest`n`nfunc test_one() -> void:`n`tassert_true(true)`n"
    Set-Filter $game 'exclude_filter="res://addons/gut/*, res://test/*"'
    $r = Invoke-Export $game
    Assert-True ($r.ok -and @(Get-Warnings $r).Count -eq 0) "GUT excluded as res://addons/gut/*: $(Get-Code $r) $(Get-Warnings $r)"
    Set-Filter $game "exclude_filter=`"test/*`"`ncustomized_files={`n`"res://addons/gut/`": `"remove`"`n}" 'customized'
    $r = Invoke-Export $game
    Assert-True ($r.ok -and @(Get-Warnings $r).Count -eq 0) "GUT removed in a customized preset: $(Get-Code $r) $(Get-Warnings $r)"
    Set-Filter $game 'exclude_filter=""'
    # Ignoring the error passes; the next export without it must still see it.
    $env:HYPERDOT_IGNORE_ERRORS = $message
    try { $r = Invoke-Export $game } finally { $env:HYPERDOT_IGNORE_ERRORS = $null }
    Assert-True $r.ok "the error ignored: $(Get-Code $r)"
    $r = Invoke-Export $game
    Assert-True ((Get-Code $r) -eq 'engine-errors' -and $r.error.message.Contains('exclude_filter="addons/gut/*, src/test_player.gd, test/*"')) "no longer ignored, with a test beside game code: $(if (-not $r.ok) { $r.error.message })"

    # The same Godot error from the game's own scene, without GUT in the preset.
    $game = New-Game 'own' $fix
    Set-Content -LiteralPath (Join-Path $game 'broken.tscn') "[gd_scene load_steps=2 format=3]`n`n[sub_resource type=`"Resource`" id=`"Resource_a`"]`n`n[node name=`"Node`" type=`"Node2D`"]`nscript = SubResource(`"Resource_a`")`n"
    foreach ($time in 'first', 'second') {
        $r = Invoke-Export $game
        Assert-True ((Get-Code $r) -eq 'engine-errors' -and "$($r.engineErrors.message)" -match $message -and $r.error.message -notmatch 'gut') "a broken scene of the game, $time export: $(Get-Code $r)"
    }
    # A Godot that finishes the export and crashes as it quits, once: the second try must see the error too.
    if (-not $IsWindows) {
        $real = $env:GODOT_BIN
        if (-not $real) {
            foreach ($lib in 'Common', 'Setup') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
            $version, $release = (& pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') detect -Json -Project $game 2>$null | Out-String | ConvertFrom-Json).godotVersion -split '-', 2
            $real = (Get-GodotPaths $version ($release ? $release : 'stable') $false).Bin
        }
        $stub = Join-Path $work 'godot-crash'
        Set-Content -LiteralPath $stub "#!/bin/sh`n`"$real`" `"`$@`"`ncode=`$?`ncase `"`$*`" in *--export-release*) if [ ! -e `"$work/crashed`" ]; then touch `"$work/crashed`"; exit 134; fi;; esac`nexit `$code"
        chmod +x $stub
        # A run that installed Godot leaves HYPERDOT_INSTALLED, with which the kit does not use GODOT_BIN.
        $before = $env:GODOT_BIN; $installed = $env:HYPERDOT_INSTALLED
        $env:GODOT_BIN = $stub; $env:HYPERDOT_INSTALLED = $null
        try { $r = Invoke-Export $game } finally { $env:GODOT_BIN = $before; $env:HYPERDOT_INSTALLED = $installed }
        Assert-True ((Test-Path -LiteralPath (Join-Path $work 'crashed')) -and (Get-Code $r) -eq 'engine-errors') "a broken scene and a crash of the first try: $(Get-Code $r)"
    }
    Remove-Item -LiteralPath (Join-Path $game 'broken.tscn')
    $r = Invoke-Export $game
    Assert-True $r.ok "without the scene: $(Get-Code $r)"
} finally {
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
}
if ($failed) { throw "$failed export check(s) failed" }
Write-Host 'export engine errors self-test passed'
# Some kit runs failed on purpose; GitHub's pwsh wrapper would exit with the last one's code.
exit 0
