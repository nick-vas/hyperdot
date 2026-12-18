#!/usr/bin/env pwsh
# Self-test of `export` with the shader baker (#419): a Forward+ project whose Linux (or Windows) preset turns
# shader_baker/enabled on. Godot bakes only in a process that draws with a RenderingDevice renderer, so `export` runs it
# with a display and the game's renderer: exports[].shaderBaker says baked, and the pack holds the shaders (megabytes,
# where the headless export's is a few kilobytes). Without a display the export still succeeds, says it did not bake and
# why. A preset with the baker off gets no shaderBaker entry.
# Needs Godot with its export templates (GODOT_BIN, or the kit installs them), a display (on Linux `Xvfb :99 &` and
# DISPLAY=:99) and Vulkan (Mesa's lavapipe on a machine without a GPU: apt-get install mesa-vulkan-drivers).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
if ($IsLinux -and -not $env:DISPLAY) { throw 'the baker needs a display: start Xvfb :99 & and set DISPLAY=:99' }
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
$temp = Join-Path ([IO.Path]::GetTempPath()) "shader-baker-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
$project = Join-Path $temp 'game'
$platform = if ($IsWindows) { 'Windows Desktop' } else { 'Linux' }
$binary = if ($IsWindows) { 'game.exe' } else { 'game.x86_64' }
function Set-Presets([string]$Baker) {
    Set-Content -LiteralPath (Join-Path $project 'export_presets.cfg') -Value @('[preset.0]', '', 'name="Desktop"', "platform=`"$platform`"", 'runnable=true',
        'export_filter="all_resources"', 'include_filter=""', 'exclude_filter=""', "export_path=`"build/$binary`"", '', '[preset.0.options]', '',
        'binary_format/embed_pck=false', "shader_baker/enabled=$Baker")
}
# $Display: 'keep' this machine's, 'none', or a DISPLAY to set (one no X server answers on, for the fallback).
function Invoke-Export([string]$Label, [string]$Display) {
    $saved = $env:DISPLAY
    $savedWayland = $env:WAYLAND_DISPLAY
    try {
        if ($Display -ne 'keep') { Remove-Item Env:DISPLAY, Env:WAYLAND_DISPLAY -ErrorAction SilentlyContinue }
        if ($Display -notin 'keep', 'none') { $env:DISPLAY = $Display }
        $out = pwsh -NoProfile -NonInteractive -File $kit export -Json -Quiet -Project $project -Output (Join-Path $temp "out-$Label") 2>$null
    } finally {
        if ($null -ne $saved) { $env:DISPLAY = $saved }
        if ($null -ne $savedWayland) { $env:WAYLAND_DISPLAY = $savedWayland }
    }
    $json = if ($out) { $out | ConvertFrom-Json } else { $null }
    if (-not $json -or -not $json.ok) {
        $engine = if ($json -and $json.PSObject.Properties['engineErrors']) { @($json.engineErrors | Select-Object -First 10 | ForEach-Object { $_ | ConvertTo-Json -Depth 5 -Compress }) -join ' | ' } else { '' }
        throw "export ($Label) failed: $(if ($json) { $json.error | ConvertTo-Json -Depth 10 -Compress } else { 'no JSON result' })$(if ($engine) { "; Godot's errors: $engine" })"
    }
    return [pscustomobject]@{ Export = @($json.exports)[0]; Doc = $json }
}

try {
    $null = New-Item -ItemType Directory -Path $project
    Set-Content -LiteralPath (Join-Path $project 'project.godot') -Value @('config_version=5', '', '[application]', '', 'config/name="Baker"',
        'run/main_scene="res://main.tscn"', 'config/features=PackedStringArray("4.8", "Forward Plus")', '', '[rendering]', '',
        'renderer/rendering_method="forward_plus"', 'rendering_device/driver.linuxbsd="vulkan"', 'rendering_device/driver.windows="vulkan"')
    Set-Content -LiteralPath (Join-Path $project 'main.tscn') -Value @('[gd_scene load_steps=3 format=3]', '',
        '[sub_resource type="StandardMaterial3D" id="m"]', 'albedo_color = Color(1, 0, 0, 1)', '',
        '[sub_resource type="BoxMesh" id="b"]', 'material = SubResource("m")', '', '[node name="Main" type="Node3D"]', '',
        '[node name="Box" type="MeshInstance3D" parent="."]', 'mesh = SubResource("b")')

    Set-Presets 'true'
    $baked = (Invoke-Export 'display' 'keep').Export
    $b = $baked.shaderBaker
    Assert-True ($b.enabled -and $b.baked -and $b.renderer -eq 'forward_plus' -and $null -eq $b.reason) "with a display, export bakes for Forward+ ($($b | ConvertTo-Json -Depth 5 -Compress))"
    $headless = (Invoke-Export 'headless' 'none').Export
    $h = $headless.shaderBaker
    Assert-True ($h.enabled -and -not $h.baked -and $h.reason -match '^no display:') "without one, the export succeeds and says it did not bake ($($h | ConvertTo-Json -Depth 5 -Compress))"
    if ($IsLinux) {
        $unopened = (Invoke-Export 'unopened' ':57').Export
        $h = $unopened.shaderBaker
        Assert-True ($h.enabled -and -not $h.baked -and $h.reason -match '^no display \(Godot could not open the display\)' -and -not $unopened.PSObject.Properties['retried']) "a DISPLAY no X server answers on falls back to a headless export at once, without crash retries ($($h | ConvertTo-Json -Depth 5 -Compress))"
    }
    $bakedPack = [long]$baked.size.pack.bytes
    $plainPack = [long]$headless.size.pack.bytes
    Assert-True ($bakedPack -gt 1MB -and $plainPack -lt 200KB) ("the baked pack holds the shaders: {0:N0} KB against {1:N0} KB" -f ($bakedPack / 1KB), ($plainPack / 1KB))

    Set-Presets 'false'
    $off = (Invoke-Export 'off' 'keep').Export
    Assert-True (-not $off.PSObject.Properties['shaderBaker']) 'a preset with the baker off gets no shaderBaker entry'
} finally {
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures.Count) { throw "$($failures.Count) shader baker check(s) failed" }
Write-Host 'export shader baker self-test passed'
exit 0
