#!/usr/bin/env pwsh
# Self-test of the .NET SDK that `setup` installs into ~/.hyperdot/dotnet, which is on nobody's PATH (#614): later runs find it, use
# it for `dotnet build` and for Godot (PATH and DOTNET_ROOT) and download nothing; a dotnet on PATH that has the version goes
# first; and doctor's fix for a missing SDK names a command this system has. Stand-ins play dotnet and Godot, so it needs
# neither. Linux and macOS: on Windows the kit installs no SDK.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
if ($IsWindows) { Write-Host 'SKIP the kit installs no .NET SDK on Windows'; exit 0 }
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
$work = Join-Path ([System.IO.Path]::GetTempPath()) "kit-dotnet-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
$tools = Join-Path $work 'tools'; $bin = Join-Path $work 'bin'; $game = Join-Path $work 'game'; $calls = Join-Path $work 'calls.txt'
New-Item -ItemType Directory -Force (Join-Path $tools 'dotnet'), $bin, $game | Out-Null
# A stand-in that lists these SDKs and writes down who was called, with what and under which DOTNET_ROOT.
function Set-StandIn([string]$File, [string]$Name, [string[]]$Sdks) {
    $list = -join @($Sdks | ForEach-Object { "echo '$_ [/stand-in/sdk]'; " })
    Set-Content -LiteralPath $File -NoNewline -Value "#!/bin/sh`necho `"$Name `$1 root=`$DOTNET_ROOT`" >> '$calls'`ncase `"`$*`" in --list-sdks) $list exit 0;; *--version*) echo '4.8.stable.mono.official.abc'; exit 0;; esac`nexit 0`n"
    chmod +x $File
}
function Set-Sdks([string[]]$OnPath, [string[]]$Kit) {
    Set-StandIn (Join-Path $bin 'dotnet') 'path' $OnPath
    if ($Kit) { Set-StandIn (Join-Path $tools 'dotnet/dotnet') 'kit' $Kit } else { Remove-Item -LiteralPath (Join-Path $tools 'dotnet/dotnet') -Force -ErrorAction SilentlyContinue }
    Remove-Item -LiteralPath $calls -Force -ErrorAction SilentlyContinue
}
function Get-Calls { return @(if (Test-Path -LiteralPath $calls) { Get-Content -LiteralPath $calls }) }
function Invoke-Kit([string]$Command) {
    return (& pwsh -NoProfile -NonInteractive -File $kit $Command -Json -Project $game -Results (Join-Path $work 'results') 2>$null) -join "`n" | ConvertFrom-Json
}
Set-Content -LiteralPath (Join-Path $game 'project.godot') "config_version=5`n`n[application]`n`nconfig/name=`"Game`"`n`n[dotnet]`n`nproject/assembly_name=`"Game`""
Set-Content -LiteralPath (Join-Path $game 'Game.csproj') '<Project Sdk="Godot.NET.Sdk/4.8.0"><PropertyGroup><TargetFramework>net10.0</TargetFramework></PropertyGroup></Project>'
$godot = Join-Path $work 'godot'
Set-StandIn $godot 'godot' @()

$names = 'PATH', 'GODOT_TOOLS_DIR', 'GODOT_BIN', 'DOTNET_ROOT', 'HYPERDOT_INSTALLED', 'GITHUB_ENV', 'GITHUB_PATH'
$saved = @{}; foreach ($name in $names) { $saved[$name] = [Environment]::GetEnvironmentVariable($name) }
function Reset-Environment {
    $env:PATH = "$bin$([System.IO.Path]::PathSeparator)$($saved.PATH)"; $env:GODOT_TOOLS_DIR = $tools; $env:GODOT_BIN = $godot
    $env:DOTNET_ROOT = $null; $env:HYPERDOT_INSTALLED = $null; $env:GITHUB_ENV = $null; $env:GITHUB_PATH = $null
}
try {
    Reset-Environment
    $kitRoot = Join-Path $tools 'dotnet'
    $dotnetChecks = { param($Result) @($Result.checks | Where-Object { "$($_.message)" -match '^\.NET \d+ SDK' }) }

    Set-Sdks -OnPath @('9.0.100') -Kit @('8.0.428', '10.0.405')
    $found = @(& $dotnetChecks (Invoke-Kit 'doctor'))
    Assert-True ($found.Count -eq 1 -and $found[0].status -eq 'ok') "doctor finds the SDK that setup installed: $($found | ConvertTo-Json -Depth 5 -Compress)"

    Set-Sdks -OnPath @('9.0.100') -Kit @('10.0.405')
    $built = Invoke-Kit 'build'
    $seen = @(Get-Calls)
    Assert-True ($built.ok) "build passes: $($built | ConvertTo-Json -Depth 5 -Compress)"
    Assert-True ($seen -contains "kit build root=$kitRoot" -and -not ($seen -match '^path build')) "build runs the kit's dotnet: $($seen -join '; ')"
    Assert-True (@($seen | Where-Object { $_ -like 'godot --headless*' -and $_ -like "*root=$kitRoot" }).Count -gt 0) "and Godot gets it as DOTNET_ROOT: $($seen -join '; ')"

    Set-Sdks -OnPath @('10.0.100') -Kit @('10.0.405')
    $null = Invoke-Kit 'build'
    $seen = @(Get-Calls)
    Assert-True ($seen -contains 'path build root=' -and -not ($seen -match '^kit ')) "a dotnet on PATH that has the version goes first: $($seen -join '; ')"

    Set-Sdks -OnPath @('9.0.100') -Kit $null
    $found = @(& $dotnetChecks (Invoke-Kit 'doctor'))
    Assert-True ($found.Count -eq 1 -and $found[0].status -eq 'fail' -and $found[0].fix -match 'hyperdot\.ps1 setup' -and $found[0].fix -notmatch 'winget') "with no SDK doctor fails, and its fix is setup: $($found | ConvertTo-Json -Depth 5 -Compress)"

    # Install-DotnetSdk itself: nothing is downloaded when the SDK is there, and a missing one still is.
    foreach ($lib in 'Common', 'Setup') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
    function Save-Download([string]$Url, [string]$File) { $script:downloaded = $Url; throw 'no network in this test' }
    function Invoke-Checked([string]$Program, [string[]]$Arguments) { throw "would run $Program" }
    $script:downloaded = ''
    Set-Sdks -OnPath @('9.0.100') -Kit @('8.0.428', '10.0.405')
    foreach ($channel in '10.0', '8.0') { Install-DotnetSdk $channel }
    Assert-True ($script:downloaded -eq '' -and $env:DOTNET_ROOT -eq $kitRoot -and (Get-Command dotnet -CommandType Application -TotalCount 1).Source -eq (Join-Path $kitRoot 'dotnet')) "setup downloads nothing for SDKs it installed before: '$script:downloaded', DOTNET_ROOT $env:DOTNET_ROOT"
    Assert-True (@($env:PATH -split [System.IO.Path]::PathSeparator | Where-Object { $_ -eq $kitRoot }).Count -eq 1) 'and puts its folder on PATH once'
    Reset-Environment
    Set-Sdks -OnPath @('9.0.100') -Kit @('8.0.428')
    try { Install-DotnetSdk '10.0' } catch { Write-Host "       ($($_.Exception.Message))" }
    Assert-True ($script:downloaded -match 'dotnet-install') "an SDK that is nowhere is still downloaded: '$script:downloaded'"
} finally {
    foreach ($name in $names) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
if ($failures.Count) { throw "$($failures.Count) check(s) of the kit's own .NET failed" }
Write-Host "the kit's own .NET self-test passed"
exit 0
