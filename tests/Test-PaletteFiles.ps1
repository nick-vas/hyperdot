#!/usr/bin/env pwsh
# Self-test of the palette command (#332, docs/art-checks.md section 8): STYLE.md's Palette table written as .gpl and .hex
# files per group and as a Palette class (GDScript always, C# in a C# project), named steps as constants (Palette.Area1.Dark);
# a second run changes nothing, a file edited by hand is left alone and reported, no palette is no-palette. With Godot (the
# kit installs it), the validate runner then loads palette.gd and a script that uses it; -NoGodot stops before that.
param([switch]$NoGodot)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = @()
function Assert-True([bool]$Condition, [string]$Name) {
    if ($Condition) { Write-Host "ok     $Name" } else { Write-Host "FAIL   $Name"; $script:failures += $Name }
}
function Invoke-Kit([string[]]$Arguments) {
    $out = & pwsh -NoProfile -NonInteractive -File $kit @Arguments -Json 2>$null | Out-String
    try { return $out | ConvertFrom-Json } catch { throw "no JSON from $($Arguments -join ' '): $out" }
}

$temp = Join-Path ([System.IO.Path]::GetTempPath()) "palette-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
$project = Join-Path $temp 'game'
try {
    New-Item -ItemType Directory -Force (Join-Path $project 'docs') | Out-Null
    Set-Content -LiteralPath (Join-Path $project 'project.godot') -Value @('config_version=5', '', '[application]', '', 'config/name="Palette files"')
    Set-Content -LiteralPath (Join-Path $project 'docs/STYLE.md') -Value @('# Style', '', '## Palette', '', '| Group | Role | Colour |', '|---|---|---|',
        '| UI | Background | #1E1E24 |', '| UI | Text | #F2F2F2 |', '| World area 1 | ramp | Dark #1A1410 Shadow #3B2E26 Mid #6E5A4A |', '| World area 1 | Danger | #E0533A |', '| World area 2 | ramp | #112233 #445566 |')
    $first = Invoke-Kit @('palette', '-Project', $project)
    $out = Join-Path $project 'style/palette'
    $names = @($first.palette.files | ForEach-Object { Split-Path $_.file -Leaf }) -join ','
    Assert-True ($first.ok -and $names -eq 'ui.gpl,ui.hex,world-area-1.gpl,world-area-1.hex,world-area-2.gpl,world-area-2.hex,palette.gd' -and @($first.palette.files | Where-Object status -ne 'written').Count -eq 0) "a .gpl and .hex per group and palette.gd, in style/palette (got $names)"
    $gpl = Get-Content -LiteralPath (Join-Path $out 'world-area-1.gpl')
    Assert-True ($gpl[0] -eq 'GIMP Palette' -and $gpl[1] -eq 'Name: World area 1' -and $gpl -contains " 26  20  16`tDark" -and $gpl -contains "224  83  58`tDanger") "the .gpl has GIMP's header and each colour with its name ($($gpl -join ' / '))"
    Assert-True (((Get-Content -LiteralPath (Join-Path $out 'world-area-2.hex')) -join ',') -eq '112233,445566') 'the .hex is one lower-case colour per line'
    $gd = Get-Content -LiteralPath (Join-Path $out 'palette.gd') -Raw
    Assert-True ($gd -match '(?m)^class_name Palette$' -and $gd -match '(?m)^class WorldArea1:$' -and $gd -match '(?m)^\tconst DARK := Color\(0\.102, 0\.0784, 0\.0627\)  # #1A1410$' -and $gd -match '(?m)^\tconst RAMP_1 := ' -and $gd -match '(?m)^\tconst BACKGROUND := ') "palette.gd: one inner class per group, constants named in CONSTANT_CASE: named steps, numbered steps by their role"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $out 'Palette.cs'))) 'no Palette.cs in a GDScript project'

    $second = Invoke-Kit @('palette', '-Project', $project)
    Assert-True ($second.ok -and @($second.palette.files | Where-Object status -ne 'unchanged').Count -eq 0) 'a second run changes nothing'
    Add-Content -LiteralPath (Join-Path $out 'ui.hex') -Value 'ffffff'
    Set-Content -LiteralPath (Join-Path $project 'docs/STYLE.md') -Value ((Get-Content -LiteralPath (Join-Path $project 'docs/STYLE.md') -Raw) -replace '#F2F2F2', '#FAFAFA')
    $third = Invoke-Kit @('palette', '-Project', $project)
    $status = @{}; foreach ($f in $third.palette.files) { $status[(Split-Path $f.file -Leaf)] = $f.status }
    Assert-True ($third.ok -and $status['ui.hex'] -eq 'edited' -and $status['ui.gpl'] -eq 'written' -and $status['palette.gd'] -eq 'written' -and $status['world-area-2.hex'] -eq 'unchanged') "a changed table rewrites its files; one edited by hand is left alone ($(@($status.Keys | Sort-Object | ForEach-Object { "$_=$($status[$_])" }) -join ' '))"
    Assert-True ((Get-Content -LiteralPath (Join-Path $out 'ui.hex')) -contains 'ffffff') 'the edited file keeps the edit'

    Set-Content -LiteralPath (Join-Path $project 'Game.csproj') -Value '<Project Sdk="Godot.NET.Sdk/4.7.2"><PropertyGroup><TargetFramework>net8.0</TargetFramework></PropertyGroup></Project>'
    $csharp = Invoke-Kit @('palette', '-Project', $project, '-Output', (Join-Path $temp 'cs'))
    $cs = Get-Content -LiteralPath (Join-Path $temp 'cs/Palette.cs') -Raw
    Assert-True ($csharp.ok -and $cs -match 'public static class Palette' -and $cs -match '(?m)^    public static class WorldArea1$' -and $cs -match 'public static readonly Color Dark = new Color\(0\.102f, 0\.0784f, 0\.0627f\); // #1A1410') "a C# project also gets Palette.cs, in -Output"
    # Names Godot or the game already uses, a colour named like its group, two groups that normalise alike, a removed group.
    Set-Content -LiteralPath (Join-Path $project 'enemy.gd') -Value @('class_name Enemy', 'extends Node')
    Set-Content -LiteralPath (Join-Path $project 'docs/STYLE.md') -Value @('## Palette', '', '| Group | Role | Colour |', '|---|---|---|',
        '| UI | Panel | #202020 |', '| UI | Button | #303030 |', '| Sky | Sky | #87CEEB |', '| Environment | Fog | #AABBCC |', '| Enemy | Color | #FF0000 |',
        '| Background | Background | #111111 |', '| Höhle | ramp | Dunkel #101010 Hell #EEEEEE |', '| World area 1 | Mist | #CCCCCC |', '| World-area 1 | Fog | #DDDDDD |')
    $named = Invoke-Kit @('palette', '-Project', $project, '-Output', (Join-Path $temp 'named'))
    $namedGd = Get-Content -LiteralPath (Join-Path $temp 'named/palette.gd') -Raw
    $namedCs = Get-Content -LiteralPath (Join-Path $temp 'named/Palette.cs') -Raw
    Assert-True ($named.ok -and $namedGd -match '(?m)^class SkyColours:$' -and $namedGd -match '(?m)^class EnvironmentColours:$' -and $namedGd -match '(?m)^class EnemyColours:$' -and $namedGd -match '(?m)^\tconst PANEL := ' -and $namedGd -match '(?m)^\tconst COLOR := ') "Godot's class names and the game's class_name get Colours; constants are CONSTANT_CASE, clear of classes and types"
    Assert-True ($namedCs -match 'public static class Background\s+\{\s+public static readonly Color BackgroundColour ' -and $namedGd -match '(?m)^class Höhle:$' -and $namedGd -match '(?m)^\tconst DUNKEL := ') 'a C# member named like its class gets Colour; letters outside ASCII are kept'
    Assert-True ($namedGd -match '(?m)^class WorldArea1:$' -and $namedGd -match '(?m)^class WorldArea1_2:$' -and (Test-Path -LiteralPath (Join-Path $temp 'named/world-area-1.gpl')) -and (Test-Path -LiteralPath (Join-Path $temp 'named/world-area-1-2.gpl'))) 'two groups that normalise alike get their own class and files'
    # Palette.cs compiles (against a stand-in Godot.Color).
    $stub = 'namespace Godot { public struct Color { public float R, G, B; public Color(float r, float g, float b) { R = r; G = g; B = b; } } }'
    $compiled = $true
    try { Add-Type -TypeDefinition ($namedCs + "`n" + $stub) -Language CSharp } catch { $compiled = $false; Write-Host $_.Exception.Message }
    Assert-True ($compiled) 'Palette.cs compiles'
    Set-Content -LiteralPath (Join-Path $project 'docs/STYLE.md') -Value @('## Palette', '', '| Group | Role | Colour |', '|---|---|---|', '| UI | Panel | #202020 |')
    $removed = Invoke-Kit @('palette', '-Project', $project, '-Output', (Join-Path $temp 'named'))
    $gone = @($removed.palette.files | Where-Object status -eq 'removed' | ForEach-Object { Split-Path $_.file -Leaf })
    Assert-True ($gone -contains 'sky.gpl' -and $gone -contains 'sky.hex' -and -not (Test-Path -LiteralPath (Join-Path $temp 'named/sky.gpl'))) "a group that left the table has its files removed ($($gone -join ', '))"
    Remove-Item -LiteralPath (Join-Path $project 'enemy.gd')
    Remove-Item -LiteralPath (Join-Path $project 'Game.csproj')

    $bare = Join-Path $temp 'bare'
    New-Item -ItemType Directory -Force $bare | Out-Null
    Set-Content -LiteralPath (Join-Path $bare 'project.godot') -Value 'config_version=5'
    $none = Invoke-Kit @('palette', '-Project', $bare)
    Assert-True (-not $none.ok -and $none.error.code -eq 'no-palette') "no STYLE.md palette fails with no-palette ($($none.error.code))"

    if (-not $NoGodot) {
        # Godot loads the generated script and a script that reads a constant from it.
        Set-Content -LiteralPath (Join-Path $project 'docs/STYLE.md') -Value @('## Palette', '', '| Group | Role | Colour |', '|---|---|---|', '| UI | Panel | #202020 |', '| Sky | Sky | #87CEEB |', '| World area 1 | Danger | #E0533A |', '| World-area 1 | Fog | #DDDDDD |')
        $null = Invoke-Kit @('palette', '-Project', $project)
        Set-Content -LiteralPath (Join-Path $project 'uses_palette.gd') -Value @('extends Node', '', 'func danger() -> Color:', "`treturn Palette.WorldArea1.DANGER", '', 'func sky() -> Color:', "`treturn Palette.SkyColours.SKY")
        $run = Invoke-Kit @('test', '-Project', $project, '-Runners', 'validate')
        Assert-True ($run.ok) "the validate runner loads palette.gd and a script using Palette.WorldArea1.DANGER and Palette.SkyColours.SKY ($(if (-not $run.ok) { $run.error.message }))"
    }
} finally {
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures.Count) { Write-Host "$($failures.Count) palette file check(s) failed"; exit 1 }
Write-Host 'palette files self-test passed'
