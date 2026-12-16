#!/usr/bin/env pwsh
# Self-test of test -FixedFps beyond smoke: the run settings gdUnit4Net reads give its Godot --fixed-fps only when asked (and,
# on Linux, an editor config of its own for gdUnit4Net's compile step),
# the game's physics tick rate is read from project.godot (60 when unset), a rate that differs from it (or runs more ticks a frame than the game allows) is a warning, and
# -FixedFps is refused on other commands and below 0. No Godot is needed. The speed-up itself was measured on the C#
# example (docs/research.md): gdUnit4 from 36 s to 13 s with the same 33 tests passing and planted bugs still caught.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$ci = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = @()
function Assert-True([bool]$Condition, [string]$Name) {
    if ($Condition) { Write-Host "ok     $Name" } else { Write-Host "FAIL   $Name"; $script:failures += $Name }
}
foreach ($lib in 'Common', 'Runners') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
$work = Join-Path ([System.IO.Path]::GetTempPath()) "fixedfps-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
New-Item -ItemType Directory -Force $work | Out-Null
try {
    # --- The run settings ---
    $plain = [xml](Get-Content -LiteralPath (New-RunSettings $work '' 0) -Raw)
    Assert-True ($plain.RunSettings.GdUnit4.Parameters -eq '--headless') "without -FixedFps gdUnit4's Godot runs in real time: '$($plain.RunSettings.GdUnit4.Parameters)'"
    $fixed = [xml](Get-Content -LiteralPath (New-RunSettings $work '' 60) -Raw)
    Assert-True ($fixed.RunSettings.GdUnit4.Parameters -eq '--headless --fixed-fps 60') "with -FixedFps 60 it gets --fixed-fps 60: '$($fixed.RunSettings.GdUnit4.Parameters)'"

    # --- The editor config of gdUnit4's compile step (New-TestEditorConfig) ---
    Assert-True ($null -eq $plain.RunSettings.RunConfiguration.EnvironmentVariables.SelectSingleNode('XDG_CONFIG_HOME')) 'without a config folder the test host keeps the inherited XDG_CONFIG_HOME'
    $config = New-TestEditorConfig $work '4.7.2'
    if ($IsLinux) {
        $file = Join-Path $config 'godot/editor_settings-4.7.tres'
        Assert-True ((Test-Path -LiteralPath $file) -and (Get-Content -LiteralPath $file -Raw) -match 'low_processor_mode_sleep_usec = 100\b') "on Linux Godot 4.7.2 gets editor_settings-4.7.tres with a 0.1 ms idle sleep: $file"
        $withConfig = [xml](Get-Content -LiteralPath (New-RunSettings $work '' 0 $config) -Raw)
        Assert-True ($withConfig.RunSettings.RunConfiguration.EnvironmentVariables.XDG_CONFIG_HOME -eq $config) "the run settings make it the test host's XDG_CONFIG_HOME: $($withConfig.RunSettings.RunConfiguration.EnvironmentVariables.XDG_CONFIG_HOME)"
    } else {
        Assert-True ($null -eq $config) 'off Linux, where Godot does not read XDG_CONFIG_HOME, no config folder is made'
    }
    Assert-True ($null -eq (New-TestEditorConfig $work '')) 'without a Godot version no config folder is made'
    Assert-True ($null -eq (New-TestEditorConfig '' '4.8')) 'without a temp folder (Windows) no config folder is made'

    # --- The tick rate ---
    $game = Join-Path $work 'game'
    New-Item -ItemType Directory -Force $game | Out-Null
    Assert-True ((Get-PhysicsTickRate $game) -eq 60) 'no project.godot: Godot''s default, 60'
    Set-Content -LiteralPath (Join-Path $game 'project.godot') -Value "config_version=5`n`n[application]`n`nconfig/name=`"T`"`n"
    Assert-True ((Get-PhysicsTickRate $game) -eq 60) 'a project that does not set it: 60'
    Set-Content -LiteralPath (Join-Path $game 'project.godot') -Value "config_version=5`n`n[rendering]`n`ncommon/physics_ticks_per_second=30`n`n[physics]`n`ncommon/physics_ticks_per_second=120`n"
    Assert-True ((Get-PhysicsTickRate $game) -eq 120) 'the [physics] value is read, not a key of the same name in another section'
    Set-Content -LiteralPath (Join-Path $game 'project.godot') -Value "config_version=5`nphysics/common/physics_ticks_per_second=90`n`n[application]`n`nconfig/name=`"T`"`n"
    Assert-True ((Get-PhysicsTickRate $game) -eq 90) 'a top-level physics/common/... key is read too'
    Set-Content -LiteralPath (Join-Path $game 'project.godot') -Value "config_version=5`n`n[physics]`n`ncommon/physics_ticks_per_second=99999999999`n"
    Assert-True ((Get-PhysicsTickRate $game) -eq 60) 'a value that does not fit an int falls back to 60 instead of throwing'
    Set-Content -LiteralPath (Join-Path $game 'project.godot') -Value "config_version=5`n`n[physics]`n`ncommon/physics_ticks_per_second=600`ncommon/max_physics_steps_per_frame=4`n"
    $steps = Get-FixedFpsWarning $game 60
    Assert-True ($steps -match 'each frame runs 10 physics ticks' -and $steps -match 'at most 4 a frame') "past max_physics_steps_per_frame the warning says game physics slows down too: $steps"
    Set-Content -LiteralPath (Join-Path $game 'project.godot') -Value "config_version=5`n`n[physics]`n`ncommon/physics_ticks_per_second=120`n"

    # --- The warning ---
    Assert-True ($null -eq (Get-FixedFpsWarning $game 0)) '-FixedFps 0 (real time): no warning'
    Assert-True ($null -eq (Get-FixedFpsWarning $game 120)) 'the game''s own rate: no warning'
    $warning = Get-FixedFpsWarning $game 60
    Assert-True ($warning -match '^-FixedFps 60 differs from the game''s physics tick rate \(120 per second' -and $warning -match 'each frame runs 2 physics ticks' -and $warning -match 'Use -FixedFps 120$') "another rate is a warning naming the right one: $warning"

    # --- Refusals, before any setup ---
    $gdscript = Join-Path $root 'examples/gdscript'
    $out = & pwsh -NoProfile -NonInteractive -File $ci doctor -FixedFps 60 -Json -Project $gdscript 2>$null | Out-String
    $doc = $out | ConvertFrom-Json
    Assert-True ($doc.error.code -eq 'invalid-arguments' -and $doc.error.message -match 'for test') "-FixedFps on another command is invalid-arguments: $($doc.error.message)"
    $out = & pwsh -NoProfile -NonInteractive -File $ci test -FixedFps -5 -Json -Project $gdscript -Results (Join-Path $work 'r') 2>$null | Out-String
    $doc = $out | ConvertFrom-Json
    Assert-True ($doc.error.code -eq 'invalid-arguments' -and $doc.error.message -match 'not -5') "a negative -FixedFps is invalid-arguments: $($doc.error.message)"
    foreach ($command in 'help', 'detect') {
        $out = & pwsh -NoProfile -NonInteractive -File $ci $command -FixedFps 60 -Json -Project $gdscript 2>$null | Out-String
        $doc = $out | ConvertFrom-Json
        Assert-True ($doc.error.code -eq 'invalid-arguments') "-FixedFps on $command is refused too, not ignored"
    }
} finally { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }

if ($failures.Count) { Write-Host "`n$($failures.Count) failed"; exit 1 }
Write-Host "`nFixedFps self-test passed"
exit 0
