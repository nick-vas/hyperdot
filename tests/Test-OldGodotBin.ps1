#!/usr/bin/env pwsh
# Self-test: `test` with a GODOT_BIN older than the oldest Godot the kit supports stops at once instead of hanging (#731).
# The GUT the kit installs must run on the Godot that will run the tests, not on the version the project was saved by: a
# 4.2 project with a 4.2 GODOT_BIN got the GUT of the kit's 4.8, which does not compile on 4.2, and the run hung until the
# time limit. A stand-in Godot reports 4.2.2 and is never asked anything else, so this needs no Godot and no network.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$pwshPath = (Get-Command pwsh -CommandType Application)[0].Source
$temp = Join-Path ([IO.Path]::GetTempPath()) "oldgodotbin-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}

New-Item -ItemType Directory -Force $temp | Out-Null
try {
    # The issue's project: a copy of the GDScript example saved by Godot 4.2, a minor the kit has no version for.
    $project = Join-Path $temp 'game'
    Copy-Item -LiteralPath (Join-Path $root 'examples/gdscript') -Destination $project -Recurse
    foreach ($generated in '.godot', 'test-results') { Remove-Item -LiteralPath (Join-Path $project $generated) -Recurse -Force -ErrorAction SilentlyContinue }
    $godotFile = Join-Path $project 'project.godot'
    Set-Content -LiteralPath $godotFile -Value ((Get-Content -LiteralPath $godotFile -Raw) -replace '(?m)^config/features=PackedStringArray\("\d+\.\d+"', 'config/features=PackedStringArray("4.2"') -NoNewline

    # A stand-in Godot that reports 4.2.2; only its --version is ever asked.
    $stub = Join-Path $temp 'godot-4.2.2'
    if ($IsWindows) {
        $stub += '.cmd'
        Set-Content -LiteralPath $stub -Value "@echo off`r`necho 4.2.2.stable.official.abcdef123`r`n"
    } else {
        Set-Content -LiteralPath $stub -Value "#!/bin/sh`necho '4.2.2.stable.official.abcdef123'`n" -NoNewline
        chmod +x $stub
    }

    # CI's setup step leaves HYPERDOT_INSTALLED=1, which marks GODOT_BIN as the kit's own install and skips this check.
    $savedBin = $env:GODOT_BIN; $savedInstalled = $env:HYPERDOT_INSTALLED
    $env:GODOT_BIN = $stub; $env:HYPERDOT_INSTALLED = $null
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $out = & $pwshPath -NoProfile -NonInteractive -File $kit test -Project $project -Json 2>$null
        $code = $LASTEXITCODE
    } finally {
        $sw.Stop()
        $env:GODOT_BIN = $savedBin; $env:HYPERDOT_INSTALLED = $savedInstalled
    }
    $doc = try { ($out -join "`n") | ConvertFrom-Json } catch { $null }
    $gotCode = if ($doc -and $doc.PSObject.Properties['error']) { $doc.error.code } else { '(none)' }
    $message = if ($doc -and $doc.PSObject.Properties['error']) { $doc.error.message } else { '' }
    Assert-True ($code -eq 1 -and $gotCode -eq 'failed') "test stops with the failed code (exit $code, code $gotCode)"
    Assert-True ($message.Contains('No known GUT release for Godot 4.2')) "the stop names the GUT release missing for the user's Godot: $message"
    Assert-True ($message.Contains('commit addons/gut yourself')) "the stop says what the user can do: $message"
    Assert-True ($sw.Elapsed.TotalSeconds -lt 60) "test stopped after $([math]::Round($sw.Elapsed.TotalSeconds)) s, not at the time limit"
} finally {
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures.Count) { throw "$($failures.Count) old-GODOT_BIN check(s) failed" }
Write-Host 'old-GODOT_BIN self-test passed'
# The kit run above fails on purpose; GitHub's pwsh wrapper would exit with its code.
exit 0