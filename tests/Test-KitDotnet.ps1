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
function Set-StandIn([string]$File, [string]$Name, [string[]]$Sdks, [int]$VersionCode = 0) {
    $list = -join @($Sdks | ForEach-Object { "echo '$_ [/stand-in/sdk]'; " })
    Set-Content -LiteralPath $File -NoNewline -Value "#!/bin/sh`necho `"$Name `$1 root=`$DOTNET_ROOT`" >> '$calls'`ncase `"`$*`" in --list-sdks) $list exit 0;; *--version*) echo '4.8.stable.mono.official.abc'; exit $VersionCode;; esac`nexit 0`n"
    chmod +x $File
}
function Set-Sdks([string[]]$OnPath, [string[]]$Kit, [int]$KitVersionCode = 0) {
    Set-StandIn (Join-Path $bin 'dotnet') 'path' $OnPath
    if ($Kit) { Set-StandIn (Join-Path $tools 'dotnet/dotnet') 'kit' $Kit $KitVersionCode } else { Remove-Item -LiteralPath (Join-Path $tools 'dotnet/dotnet') -Force -ErrorAction SilentlyContinue }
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

    # A game that needs two (Godot 4.7's .NET 8, and a newer one to build): the kit's .NET takes over only when it has both. One that
    # lacks one leaves the build and Godot on PATH's, which may do.
    $csproj = Join-Path $game 'Game.csproj'; $first = Get-Content -LiteralPath $csproj -Raw
    $net10 = '<TargetFramework>net10.0</TargetFramework>'
    $android = "<TargetFramework>net8.0</TargetFramework><TargetFramework Condition=`" '`$(GodotTargetPlatform)' == 'android' `">net9.0</TargetFramework>"
    foreach ($case in @{ Name = 'net10.0 on 4.7, the kit without 10'; Framework = $net10; OnPath = '10.0.100'; Kit = '8.0.428', '9.0.100'; Want = 'path' },
        @{ Name = 'net8.0 with net9.0 for Android, the kit without 8'; Framework = $android; OnPath = '8.0.428'; Kit = '10.0.405'; Want = 'path' },
        @{ Name = 'net8.0 on 4.7, PATH with a newer SDK than the kit (a global.json or .slnx may need it)'; Framework = '<TargetFramework>net8.0</TargetFramework>'; OnPath = '10.0.100'; Kit = '8.0.428'; Want = 'path' },
        @{ Name = 'net8.0 on 4.7, PATH with a newer patch of the same major'; Framework = '<TargetFramework>net8.0</TargetFramework>'; OnPath = '10.0.300'; Kit = '8.0.428', '10.0.100'; Want = 'path' },
        @{ Name = 'net8.0 on 4.7, a preview on PATH'; Framework = '<TargetFramework>net8.0</TargetFramework>'; OnPath = '11.0.100-preview.1.25'; Kit = '8.0.428', '10.0.100'; Want = 'path' },
        @{ Name = 'net8.0 on 4.7, a global.json that only PATH has the SDK for'; Framework = '<TargetFramework>net8.0</TargetFramework>'; OnPath = '10.0.100'; Kit = '8.0.428', '10.0.405'; KitVersionCode = 155; Want = 'path' },
        @{ Name = 'net10.0 on 4.7, the kit with both'; Framework = $net10; OnPath = '10.0.100'; Kit = '8.0.428', '10.0.405'; Want = 'kit' }) {
        Set-Content -LiteralPath $csproj -Value "<Project Sdk=`"Godot.NET.Sdk/4.7.0`"><PropertyGroup>$($case.Framework)</PropertyGroup></Project>"
        # dotnet --version fails when it has not the SDK a global.json asks for.
        Set-Sdks -OnPath @($case.OnPath) -Kit @($case.Kit) -KitVersionCode ([int]$case['KitVersionCode'])
        $null = Invoke-Kit 'build'
        $seen = @(Get-Calls)
        $wantRoot = if ($case.Want -eq 'kit') { $kitRoot } else { '' }
        Assert-True ($seen -contains "$($case.Want) build root=$wantRoot" -and $seen -contains "godot --headless root=$wantRoot") "$($case.Name): build and Godot use the .NET of $($case.Want): $($seen -join '; ')"
    }
    # A kit's dotnet that does not start (an interrupted install) is as good as none: no command ends on it.
    Set-Sdks -OnPath @('10.0.100') -Kit @('8.0.428')
    Set-Content -LiteralPath (Join-Path $tools 'dotnet/dotnet') -NoNewline -Value ''
    $built = Invoke-Kit 'build'
    $seen = @(Get-Calls)
    Assert-True ($built.ok -and $seen -contains 'path build root=') "a kit's dotnet that does not start leaves build on PATH's: $($built | ConvertTo-Json -Depth 5 -Compress)"
    $found = @(& $dotnetChecks (Invoke-Kit 'doctor'))
    Assert-True (@($found | Where-Object { $_.status -eq 'fail' -and $_.fix -match 'hyperdot\.ps1 setup' }).Count -eq 1) "and doctor still names the missing SDK: $($found | ConvertTo-Json -Depth 5 -Compress)"
    Set-Content -LiteralPath $csproj -Value $first -NoNewline

    # Install-DotnetSdks itself: nothing is downloaded when the SDK is there, and a missing one still is.
    foreach ($lib in 'Common', 'Setup') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
    function Save-Download([string]$Url, [string]$File) { $script:downloaded = $Url; if (-not $script:online) { throw 'no network in this test' } }
    function Invoke-Checked([string]$Program, [string[]]$Arguments) { throw "would run $Program" }
    # dotnet-install.sh, which adds the channel it is asked for to the kit's folder.
    function Invoke-Logged([string]$Program, [string[]]$Arguments) {
        $channel = $Arguments[$Arguments.IndexOf('--channel') + 1]
        if ($channel -in $script:broken) { return 1 }
        if ($script:unrepaired) { return 0 }
        $script:installed += @($channel)
        Set-StandIn (Join-Path $tools 'dotnet/dotnet') 'kit' @($script:installed | ForEach-Object { "$_.100" })
        return 0
    }
    function Write-CiLog([string]$Message) { $script:log += "$Message`n"; Write-Host "       $Message" }
    $script:online = $false; $script:unrepaired = $false; $script:log = ''; $script:installed = @(); $script:broken = @()
    $script:downloaded = ''
    Set-Sdks -OnPath @('9.0.100') -Kit @('8.0.428', '10.0.405')
    Install-DotnetSdks @('8.0', '10.0')
    Assert-True ($script:downloaded -eq '' -and $env:DOTNET_ROOT -eq $kitRoot -and (Get-Command dotnet -CommandType Application -TotalCount 1).Source -eq (Join-Path $kitRoot 'dotnet')) "setup downloads nothing for SDKs it installed before: '$script:downloaded', DOTNET_ROOT $env:DOTNET_ROOT"
    Assert-True (@($env:PATH -split [System.IO.Path]::PathSeparator | Where-Object { $_ -eq $kitRoot }).Count -eq 1) 'and puts its folder on PATH once'
    Reset-Environment
    Set-Sdks -OnPath @('9.0.100') -Kit @('8.0.428')
    try { Install-DotnetSdks @('10.0') } catch { Write-Host "       ($($_.Exception.Message))" }
    Assert-True ($script:downloaded -match 'dotnet-install') "an SDK that is nowhere is still downloaded: '$script:downloaded'"
    # PATH has 8, 10 is missing: the kit's folder gets both, or its .NET would lack Godot's 8, and the next run needs no download.
    Reset-Environment; $script:online = $true
    Set-Sdks -OnPath @('8.0.428') -Kit $null
    Install-DotnetSdks @('8.0', '10.0')
    Assert-True (($script:installed -join ',') -eq '8.0,10.0' -and $env:DOTNET_ROOT -eq $kitRoot) "a missing SDK brings the others along: $($script:installed -join ', ')"
    Reset-Environment; $script:downloaded = ''
    Install-DotnetSdks @('8.0', '10.0')
    Assert-True ($script:downloaded -eq '' -and $env:DOTNET_ROOT -eq $kitRoot) "and the next run downloads nothing: '$script:downloaded'"

    # What the kit has, what PATH has and which downloads fail, to what is installed, which .NET is used and whether apt runs.
    foreach ($case in @{ Name = 'a newer SDK on PATH comes along'; OnPath = '10.0.100'; Channels = @('8.0'); Installed = '8.0,10.0'; Root = $kitRoot; Apt = $false },
        @{ Name = 'the kit has an older 10 than PATH'; OnPath = '10.0.100'; Kit = '8.0'; KitSdks = @('8.0.100', '10.0.99'); Channels = @('8.0'); Installed = '8.0,10.0'; Root = $kitRoot; Apt = $false },
        @{ Name = 'a global.json that only PATH has the SDK for'; OnPath = '10.0.100'; Kit = '8.0'; KitSdks = @('8.0.428', '10.0.405'); KitVersionCode = 155; Channels = @('8.0'); Installed = '8.0'; Root = $null; Apt = $false; Log = 'lacks the SDK that global.json asks for' },
        @{ Name = 'a kit''s dotnet that does not start, which dotnet-install.sh leaves as it is'; OnPath = '9.0.100'; Broke = $true; Channels = @('10.0'); Installed = ''; Root = $null; Apt = $true; Log = 'delete the folder .* and run setup again' },
        @{ Name = 'the kit has 8, PATH 10, and 10 cannot be downloaded'; OnPath = '10.0.100'; Kit = '8.0'; Channels = @('8.0', '10.0'); Broken = @('10.0'); Installed = '8.0'; Root = $null; Apt = $true },
        @{ Name = 'nothing can be downloaded'; OnPath = '10.0.100'; Channels = @('8.0'); Broken = @('8.0', '10.0'); Installed = ''; Root = $null; Apt = $true },
        @{ Name = 'nothing can be downloaded, with the user''s own Godot'; OnPath = '10.0.100'; Channels = @('8.0'); Broken = @('8.0', '10.0'); DownloadOnly = $true; Installed = ''; Root = $null; Apt = $false }) {
        Reset-Environment
        $script:installed = @(if ($case['Kit']) { $case.Kit }); $script:broken = @($case['Broken'])
        Set-Sdks -OnPath @($case.OnPath) -Kit $(if ($case['KitSdks']) { $case.KitSdks } elseif ($case['Kit']) { "$($case.Kit).100" } else { $null }) -KitVersionCode ([int]$case['KitVersionCode'])
        if ($case['Broke']) { $file = Join-Path $tools 'dotnet/dotnet'; Set-Content -LiteralPath $file -NoNewline -Value ''; chmod +x $file }
        $script:unrepaired = [bool]$case['Broke']; $script:log = ''
        $apt = $false
        try { Install-DotnetSdks $case.Channels -DownloadOnly:([bool]$case['DownloadOnly']) } catch { $apt = $_.Exception.Message -match 'would run (sudo|apt-get)' }
        # A Mac has no apt: it stops there with an advice, which ends the script, so that case is Linux's.
        Assert-True (($script:installed -join ',') -eq $case.Installed -and "$env:DOTNET_ROOT" -eq "$($case.Root)" -and $apt -eq $case.Apt) "$($case.Name): installed '$($script:installed -join ',')', DOTNET_ROOT '$env:DOTNET_ROOT', apt $apt"
        if ($case['Log']) { Assert-True ($script:log -match $case.Log) "and it says so: $script:log" }
    }
} finally {
    foreach ($name in $names) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
if ($failures.Count) { throw "$($failures.Count) check(s) of the kit's own .NET failed" }
Write-Host "the kit's own .NET self-test passed"
exit 0
