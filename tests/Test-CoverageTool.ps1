#!/usr/bin/env pwsh
# Self-test of the .NET tools behind test -Coverage (reportgenerator, coverlet) with shell scripts standing in for them, for
# dotnet and for Godot, so it needs neither .NET nor Godot. A tool finds .NET through DOTNET_ROOT or in the standard
# folders only, never through the PATH, so the kit gives it the root of the dotnet in use (#541): behind a symlink or a
# wrapper script, in a folder with a space and brackets; never over a value the user set, never in the kit's own
# environment or the game's. A tool that fails is an error the run reports, not one that ends it.
# Test-ErrorCodes.ps1 has the whole command (coverage-tool-failed). On Windows a script cannot stand in for an .exe: there it
# passes with a note.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
if ($IsWindows) {
    Write-Host 'A shell script cannot stand in for reportgenerator.exe on Windows; nothing to check here'
    exit 0
}
foreach ($lib in 'Common', 'Report', 'Runners') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
Start-KitCoverage 'test'

$dir = Join-Path ([IO.Path]::GetTempPath()) "coverage-tool-$PID"
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
function New-Folder([string]$Name) { return (New-Item -ItemType Directory -Force (Join-Path $dir $Name)).FullName }
function Set-Script([string]$Path, [string[]]$Lines) {
    Set-Content -LiteralPath $Path -Value (@('#!/bin/sh') + $Lines)
    & chmod +x $Path
}

$saved = @{}
foreach ($name in 'PATH', 'DOTNET_ROOT', 'DOTNET_ROOT_X64', 'DOTNET_ROOT_ARM64', 'GODOT_TOOLS_DIR', 'GODOT_BIN', 'GITHUB_STEP_SUMMARY', 'STANDIN_EXIT', 'STANDIN_SEEN') {
    $saved[$name] = [Environment]::GetEnvironmentVariable($name)
}
try {
    foreach ($name in $saved.Keys | Where-Object { $_ -ne 'PATH' }) { Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue }
    # A .NET in a folder of its own, and one before it in the list whose folder is not on this machine (a container's).
    $sdk = New-Folder 'my dotnet [10]'
    New-Item -ItemType Directory -Force (Join-Path $sdk 'host/fxr/10.0.0'), (Join-Path $sdk 'shared/Microsoft.NETCore.App/10.0.0') | Out-Null
    $list = @("echo 'Microsoft.AspNetCore.App 10.0.0 [$sdk/shared/Microsoft.AspNetCore.App]'",
        "echo 'Microsoft.NETCore.App 9.0.0 [/no/such/dotnet/shared/Microsoft.NETCore.App]'",
        "echo 'Microsoft.NETCore.App 10.0.0 [$sdk/shared/Microsoft.NETCore.App]'")
    Set-Script (Join-Path $sdk 'dotnet') $list
    $linked = New-Folder 'linked'
    New-Item -ItemType SymbolicLink -Path (Join-Path $linked 'dotnet') -Target (Join-Path $sdk 'dotnet') | Out-Null
    $wrapped = New-Folder 'wrapped'
    Set-Script (Join-Path $wrapped 'dotnet') @("exec '$sdk/dotnet' `"`$@`"")
    $silent = New-Folder 'silent'
    Set-Script (Join-Path $silent 'dotnet') @('echo "no runtimes here"', 'exit 1')

    # reportgenerator: notes the DOTNET_ROOT it got, and writes the two files the kit reads.
    $env:GODOT_TOOLS_DIR = New-Folder 'tools'
    $tools = New-Folder 'tools/tools'
    $env:STANDIN_SEEN = Join-Path $dir 'seen.txt'
    Set-Script (Join-Path $tools 'reportgenerator') @(
        'echo "root=${DOTNET_ROOT-unset}" > "$STANDIN_SEEN"'
        '[ "${STANDIN_EXIT:-0}" = 0 ] || { echo "You must install .NET to run this application."; exit "$STANDIN_EXIT"; }'
        'for a in "$@"; do case "$a" in -targetdir:*) t="${a#-targetdir:}";; esac; done'
        'mkdir -p "$t"; echo "  Line coverage: 61.5%" > "$t/Summary.txt"; echo "# Summary" > "$t/SummaryGithub.md"')
    $results = New-Folder 'results'
    New-Folder 'results/dotnet/coverage' | Out-Null
    Set-Content -LiteralPath (Join-Path $results 'dotnet/coverage/dotnet-1.cobertura.xml') -Value '<coverage/>'
    $getSeen = { (Get-Content -LiteralPath $env:STANDIN_SEEN -Raw).Trim() }

    foreach ($case in @(@{ Name = 'a symlink'; Bin = $linked }, @{ Name = 'a wrapper script'; Bin = $wrapped }, @{ Name = 'its own folder'; Bin = $sdk })) {
        $env:PATH = "$($case.Bin)$([IO.Path]::PathSeparator)$($saved.PATH)"
        $percent = Merge-Coverage $results
        $seen = & $getSeen
        Assert-True ($percent -eq 61.5 -and $seen -eq "root=$sdk") "dotnet on the PATH through $($case.Name): the report tool gets its root ($percent%, $seen)"
    }
    Assert-True (-not $env:DOTNET_ROOT) "the kit's own environment stays as it was"
    $env:DOTNET_ROOT = '/the/users/own'
    Merge-Coverage $results | Out-Null
    Assert-True ((& $getSeen) -eq 'root=/the/users/own') "a DOTNET_ROOT the user set is kept ($(& $getSeen))"
    $env:DOTNET_ROOT = $null
    $env:PATH = "$silent$([IO.Path]::PathSeparator)$($saved.PATH)"
    Merge-Coverage $results | Out-Null
    Assert-True ((& $getSeen) -eq 'root=unset') "a dotnet that names no folder of this machine sets nothing ($(& $getSeen))"

    # A tool that cannot start: the step gives its error back, with the tool and its exit code, and the script goes on.
    $env:STANDIN_EXIT = '131'
    $step = Invoke-CoverageStep { Merge-Coverage $results }
    Assert-True ($null -eq $step.Value -and "$($step.Error)" -match 'reportgenerator exited with 131') "a report tool that fails is an error of the step: $($step.Error)"
    $env:STANDIN_EXIT = $null
    $step = Invoke-CoverageStep { Merge-Coverage $results }
    Assert-True ($step.Value -eq 61.5 -and $null -eq $step.Error) 'and one that works gives the percentage and no error'
    # One that cannot be installed (offline), and one that says it worked and wrote nothing.
    Remove-Item -LiteralPath (Join-Path $tools 'reportgenerator')
    $step = Invoke-CoverageStep { Merge-Coverage $results }
    Assert-True ("$($step.Error)" -match 'tool install') "a report tool that cannot be installed too: $($step.Error)"
    Set-Script (Join-Path $tools 'reportgenerator') @('exit 0')
    Remove-Item -LiteralPath (Join-Path $results 'coverage') -Recurse
    $step = Invoke-CoverageStep { Merge-Coverage $results }
    Assert-True ("$($step.Error)" -match 'Summary\.txt') "and one that writes no summary: $($step.Error)"

    # GoDotTest under coverlet, which starts Godot: coverlet gets the root, the game does not.
    $env:PATH = "$linked$([IO.Path]::PathSeparator)$($saved.PATH)"
    $game = New-Folder 'my game'
    New-Item -ItemType Directory -Force (Join-Path $game '.godot/mono/temp/bin/Debug') | Out-Null
    $env:GODOT_BIN = Join-Path $game 'god ot'
    Set-Script $env:GODOT_BIN @('echo "root=${DOTNET_ROOT-unset} args=$*" > "$STANDIN_SEEN"', 'echo "Test results: Passed: 1 | Failed: 0"')
    Set-Script (Join-Path $tools 'coverlet') @(
        'echo "root=$DOTNET_ROOT" > "$STANDIN_SEEN.coverlet"'
        'while [ $# -gt 0 ]; do case "$1" in --target) t="$2"; shift;; --targetargs) a="$2"; shift;; esac; shift; done'
        'eval "exec \"\$t\" $a"')
    $info = [pscustomobject]@{ ProjectDir = $game; GoDotTestScene = ''; Solution = ''; GodotVersion = '4.8.0' }
    $run = @{ Runner = 'godottest'; Info = $info; ResultsDir = (Join-Path $dir 'godottest'); Coverage = $true; Frames = 1 }
    Invoke-TestRunner @run | Out-Null
    $coverletSaw = "$(Get-Content -LiteralPath "$env:STANDIN_SEEN.coverlet" -ErrorAction SilentlyContinue)"
    Assert-True ($coverletSaw -eq "root=$sdk") "coverlet gets the root ($coverletSaw)"
    Assert-True ((& $getSeen) -match '^root=unset args=--headless --path .*my game --run-tests --quit-on-finish --coverage$') "the game it starts does not ($(& $getSeen))"
    $env:DOTNET_ROOT = '/the/users/own'
    Invoke-TestRunner @run | Out-Null
    Assert-True ((& $getSeen) -match '^root=/the/users/own ') "a value the user set reaches the game as before ($(& $getSeen))"
    $env:DOTNET_ROOT = $null
    # A coverlet that cannot be installed fails that runner, and the run goes on to report the others.
    Remove-Item -LiteralPath (Join-Path $tools 'coverlet')
    $env:PATH = "$silent$([IO.Path]::PathSeparator)$($saved.PATH)"
    $result = Invoke-TestRunner @run
    Assert-True (-not $result.Ok -and (Get-Content -LiteralPath (Join-Path $run.ResultsDir 'godottest.log') -Raw) -match 'coverlet') "no coverlet: the godottest runner fails ($($result.Reason))"

    # The summary of a run whose tests passed and whose report failed is not a pass.
    $runs = @([pscustomobject]@{ Runner = 'dotnet'; Ok = $true; Total = 1; Passed = 1; Failed = 0; Skipped = 0; Failures = @() })
    Write-RunSummary $results ([pscustomobject]@{ Name = 'x'; GodotVersion = '4.8.0' }) $runs $null 0 'reportgenerator exited with 131'
    $summary = Get-Content -LiteralPath (Join-Path $results 'summary.json') -Raw | ConvertFrom-Json
    Assert-True (-not $summary.ok -and $summary.runners[0].ok -and $summary.coverageError -match '131') 'summary.json: the runner passed, the run did not, and why'
    Assert-True ((Get-Content -LiteralPath (Join-Path $results 'summary.md') -Raw) -match 'Coverage: FAIL.*131') 'summary.md says so too'
} finally {
    foreach ($name in $saved.Keys) { if ($null -eq $saved[$name]) { Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue } else { [Environment]::SetEnvironmentVariable($name, $saved[$name]) } }
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed" -ForegroundColor Red; exit 1 }
Write-Host 'The coverage tools get the .NET in use, the game does not, and a tool that fails is reported'
exit 0
