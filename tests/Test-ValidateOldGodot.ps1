#!/usr/bin/env pwsh
# Self-test of validate on Godot 4.4.1, where no script can collect errors through a logger: a broken shader beside good scripts fails every
# time, and is the file named. The errors reach the log on stderr there; with the markers on stdout, most runs were green. The kit
# installs that Godot in a folder of the test's own: other self-tests take whichever Godot they find in the kit's.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$failures = @()
$game = Join-Path ([IO.Path]::GetTempPath()) "validate-old-$PID"
$saved = @{}
foreach ($name in 'GODOT_BIN', 'HYPERDOT_INSTALLED', 'EVAL_GODOT_BIN', 'GODOT_TOOLS_DIR', 'GITHUB_ENV', 'GITHUB_PATH') { $saved[$name] = [Environment]::GetEnvironmentVariable($name); [Environment]::SetEnvironmentVariable($name, $null) }
$env:GODOT_TOOLS_DIR = "$game-tools"
try {
    New-Item -ItemType Directory -Force $game | Out-Null
    Set-Content -LiteralPath (Join-Path $game 'project.godot') -Value "config_version=5`n`n[application]`n`nconfig/name=`"Validate on 4.4`""
    Set-Content -LiteralPath (Join-Path $game 'a_bad.gdshader') -Value "shader_type spatial;`nuniform vec4 tint : hint_color;`nvoid fragment() { ALBEDO = tint.rgb; }"
    foreach ($i in 1..6) { Set-Content -LiteralPath (Join-Path $game "good_$i.gd") -Value "extends Node`n`n`nfunc value() -> int:`n`treturn $i" }
    foreach ($run in 1..5) {
        $raw = & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') test -Project $game -GodotVersion 4.4.1 -Runners validate -Results (Join-Path $game 'r') -Json 2>$null
        $result = $raw | Out-String | ConvertFrom-Json
        $names = @(if ($result.PSObject.Properties['runnerResults']) { $result.runnerResults[0].failures | ForEach-Object name })
        if ($result.ok -or $names.Count -ne 1 -or $names[0] -notlike '*a_bad.gdshader') { $failures += "run ${run}: the broken shader alone should fail, got ok=$($result.ok), $($names -join ', ') $(if ($result.PSObject.Properties['error'] -and $result.error) { $result.error.message })" }
    }
} finally {
    foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
    Remove-Item -LiteralPath $game, "$game-tools" -Recurse -Force -ErrorAction SilentlyContinue
}
if ($failures) { foreach ($failure in $failures) { Write-Host "FAIL $failure" }; exit 1 }
Write-Host 'validate on Godot 4.4.1 fails a broken shader in 5 of 5 runs and names it'
exit 0
