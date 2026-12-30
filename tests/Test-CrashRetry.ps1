#!/usr/bin/env pwsh
# Self-test of Invoke-GodotRetried and of the repeat of a dotnet test whose Godot crashed before the tests: a crash (exit 134, or a negative Windows code) is repeated up to twice and the file
# the crashed run left is deleted first; an ordinary failure, a hang's 124 and a crash on every run are not hidden.
# pwsh stands in for Godot, counting its runs in a file, so this runs on every OS without Godot.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../ci/godot/lib/Common.ps1')

$pwshPath = (Get-Process -Id $PID).Path
$dir = Join-Path ([IO.Path]::GetTempPath()) "crash-retry-$PID"
New-Item -ItemType Directory -Force $dir | Out-Null
$log = Join-Path $dir 'run.log'
$output = Join-Path $dir 'game.pck'
$failures = @()

# Runs the stand-in once per exit code in $Codes, in order (the last repeats), and returns the result and run count.
function Invoke-StandIn([int[]]$Codes) {
    $counter = Join-Path $dir 'runs.txt'
    Set-Content -LiteralPath $counter -Value 0
    if (Test-Path -LiteralPath $output) { Remove-Item -LiteralPath $output }
    $script = @"
`$n = [int](Get-Content -LiteralPath '$counter') + 1
Set-Content -LiteralPath '$counter' -Value `$n
`$codes = @($($Codes -join ', '))
if (Test-Path -LiteralPath '$output') { Write-Output 'stale output present' }
Set-Content -LiteralPath '$output' -Value "run `$n"
exit `$codes[[Math]::Min(`$n, `$codes.Count) - 1]
"@
    $result = Invoke-GodotRetried @('-NoProfile', '-Command', $script) $log 'export' $output $pwshPath
    return [pscustomobject]@{ Code = $result.Code; Retries = $result.Retries; Runs = [int](Get-Content -LiteralPath $counter) }
}

# Linux and macOS exit codes are 0 to 255, so a crash there is a signal (139, a segmentation fault); on Windows it is a
# negative NTSTATUS code.
$segfault = if ($IsWindows) { -1073741819 } else { 139 }
$cases = @(
    @{ Name = 'a clean run'; Codes = @(0); Code = 0; Retries = 0 }
    @{ Name = 'an abort, then a clean run'; Codes = @(134, 0); Code = 0; Retries = 1 }
    @{ Name = 'a segmentation fault twice, then a clean run'; Codes = @($segfault, $segfault, 0); Code = 0; Retries = 2 }
    @{ Name = 'an abort on every run'; Codes = @(134); Code = 134; Retries = 2 }
    @{ Name = 'an ordinary failure'; Codes = @(1); Code = 1; Retries = 0 }
    @{ Name = 'a hang stopped by the time limit'; Codes = @(124); Code = 124; Retries = 0 }
)
foreach ($case in $cases) {
    $r = Invoke-StandIn $case.Codes
    if ($r.Code -ne $case.Code -or $r.Retries -ne $case.Retries -or $r.Runs -ne $case.Retries + 1) {
        $failures += "$($case.Name): exit $($r.Code), $($r.Retries) retries, $($r.Runs) runs; expected exit $($case.Code), $($case.Retries) retries"
    }
    # Every repeat starts without the crashed run's file, and the log holds only the last run.
    if ((Get-Content -LiteralPath $log -Raw) -match 'stale output present') { $failures += "$($case.Name): a repeat found the crashed run's file" }
}

# A folder under the job's file name is somebody's own, unless it is a macOS .app, which is a folder (#551).
foreach ($case in @(@{ Name = 'game'; Kept = $true }, @{ Name = 'Game.app'; Kept = $false })) {
    $folder = Join-Path $dir $case.Name
    New-Item -ItemType Directory -Force $folder | Out-Null
    Set-Content -LiteralPath (Join-Path $folder 'plan.txt') -Value 'plan'
    $null = Invoke-GodotRetried @('-NoProfile', '-Command', 'exit 134') $log 'export' $folder $pwshPath
    if ((Test-Path -LiteralPath (Join-Path $folder 'plan.txt')) -ne $case.Kept) { $failures += "a retry should $(if ($case.Kept) { 'keep' } else { 'delete' }) the folder $($case.Name)" }
    Remove-Item -LiteralPath $folder -Recurse -Force -ErrorAction SilentlyContinue
}

# gdUnit4Net opens Godot's editor before the tests; when that crashes nothing runs, and dotnet test is repeated (#663). In a
# child pwsh a function stands in for Invoke-Logged: per run it writes the .trx and the log that gdUnit4Net leaves.
$rebuild = Join-Path $dir 'rebuild'
$child = Join-Path $dir 'rebuild.ps1'
Set-Content -LiteralPath $child -Value @'
param([string]$Kit, [string]$Results, [string]$Exits)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
foreach ($lib in 'Common', 'Detect', 'Report', 'Runners') { . (Join-Path $Kit "ci/godot/lib/$lib.ps1") }
$script:runs = 0
function Invoke-Logged([string]$FilePath, [string[]]$ArgumentList, [string]$LogFile) {
    # '134' is a rebuild that crashed before any test, '134+' one with results all the same, '1' an ordinary failure of it, '0' a good run;
    # 'P' and 'F' in front add another project of the solution, whose test passed or failed.
    $all = @($Exits -split ',')
    $exit = $all[[Math]::Min($script:runs, $all.Count - 1)]
    $script:runs++
    if ($exit -match '^[PF]') {
        Set-Content -LiteralPath (Join-Path $Results 'core.trx') -Value "<TestRun><Results><UnitTestResult testName=""C"" outcome=""$($exit[0] -eq 'P' ? 'Passed' : 'Failed')"" /></Results></TestRun>"
        $exit = $exit.Substring(1)
    }
    $result = $exit -in '0', '134+' ? '<UnitTestResult testName="T" outcome="Passed" />' : ''
    Set-Content -LiteralPath (Join-Path $Results "run$($script:runs).trx") -Value "<TestRun><Results>$result</Results><StdOut>Rebuild Godot Project ends with exit code: $($exit.TrimEnd('+'))</StdOut></TestRun>"
    Set-Content -LiteralPath $LogFile -Value "run $($script:runs)"
    if (-not (Test-Path -LiteralPath $ArgumentList[3])) { throw 'the run settings are gone' }
    return $exit -eq '0' ? 0 : 1
}
New-Item -ItemType Directory -Force $Results | Out-Null
Set-Content -LiteralPath (Join-Path $Results '.gdignore') -Value ''
$code = Invoke-DotnetTest 'Game.csproj' $Results '' $false 'gdunit4' 0 '4.8.0'
$left = @(Get-ChildItem -LiteralPath $Results -File -Force | Where-Object { $_.Name -ne 'godot.runsettings' } | Sort-Object Name | ForEach-Object Name) -join ' '
"RESULT $code $($script:runs) $left"
'@
foreach ($case in @(
        @{ Name = 'a rebuild that crashed once'; Exits = '134,0'; Want = '0 2 .gdignore gdunit4.log run2.trx' }
        @{ Name = 'a rebuild that crashes every time'; Exits = '134'; Want = '1 3 .gdignore gdunit4.log run3.trx' }
        @{ Name = 'a crashed rebuild with results'; Exits = '134+'; Want = '1 1 .gdignore gdunit4.log run1.trx' }
        @{ Name = 'a crashed rebuild beside another project that passed'; Exits = 'P134,P0'; Want = '0 2 .gdignore core.trx gdunit4.log run2.trx' }
        @{ Name = 'a crashed rebuild beside another project that failed'; Exits = 'F134,P0'; Want = '1 1 .gdignore core.trx gdunit4.log run1.trx' }
        @{ Name = 'a rebuild that failed without a crash'; Exits = '1'; Want = '1 1 .gdignore gdunit4.log run1.trx' }
        @{ Name = 'a good run'; Exits = '0'; Want = '0 1 .gdignore gdunit4.log run1.trx' })) {
    if (Test-Path -LiteralPath $rebuild) { Remove-Item -LiteralPath $rebuild -Recurse -Force }
    $out = @(& $pwshPath -NoProfile -NonInteractive -File $child (Split-Path $PSScriptRoot) $rebuild $case.Exits 2>&1 | ForEach-Object { "$_" })
    $got = @($out | Where-Object { $_ -like 'RESULT *' }) -join ' '
    if ($got -ne "RESULT $($case.Want)") { $failures += "$($case.Name): '$got', expected 'RESULT $($case.Want)' (exit code, runs, files left): $($out -join ' | ')" }
}

# The build's import judges errors after one more import: a stand-in Godot (a shell script) that prints an error only on its
# first run passes with importRepeated; one that prints it every time still fails with engine-errors. Not on Windows.
if (-not $IsWindows) {
    $game = Join-Path $dir 'game'
    New-Item -ItemType Directory -Force $game | Out-Null
    Set-Content -LiteralPath (Join-Path $game 'project.godot') -Value "config_version=5`n[application]`nconfig/name=`"x`"`nconfig/features=PackedStringArray(`"4.7`")`n"
    $stand = Join-Path $dir 'fake-godot'
    $count = Join-Path $dir 'imports.txt'
    foreach ($case in @(@{ Name = 'an error only on the first import'; Every = 0; Ok = $true }, @{ Name = 'an error on every import'; Every = 1; Ok = $false })) {
        Set-Content -LiteralPath $count -Value 0
        Set-Content -LiteralPath $stand -NoNewline -Value "#!/bin/sh`ncase `"`$*`" in *--version*) echo '4.7.2.stable.official.abc'; exit 0;; esac`nn=`$((`$(cat '$count') + 1)); echo `$n > '$count'`nif [ `$n = 1 ] || [ $($case.Every) = 1 ]; then echo `"ERROR: Cannot open file 'res://.godot/imported/font.fontdata'.`"; fi`nexit 0`n"
        chmod +x $stand
        $saved = $env:GODOT_BIN; $env:GODOT_BIN = $stand
        try { $json = & $pwshPath -NoProfile -NonInteractive -File (Join-Path $PSScriptRoot '../ci/godot/hyperdot.ps1') build -Json -Project $game 2>$null } finally { $env:GODOT_BIN = $saved }
        $result = ($json -join "`n") | ConvertFrom-Json
        $code = if ($result.PSObject.Properties['error']) { $result.error.code } else { '' }
        $repeated = $result.PSObject.Properties['importRepeated'] -and $result.importRepeated
        if ($result.ok -ne $case.Ok -or -not $repeated -or (-not $case.Ok -and $code -ne 'engine-errors')) {
            $failures += "$($case.Name): ok $($result.ok), importRepeated $repeated, error '$code'; expected ok $($case.Ok), a second import"
        }
    }

    # What a run changes in the game's files is listed as changedProjectFiles: a Godot that edits project.godot and writes a
    # .cs.uid file (the mono editor does), in a git repository.
    $gitGame = Join-Path $dir 'git-game'
    New-Item -ItemType Directory -Force $gitGame | Out-Null
    Copy-Item -LiteralPath (Join-Path $game 'project.godot') -Destination $gitGame
    git -C $gitGame init -q 2>&1 | Out-Null
    git -C $gitGame -c user.name=t -c user.email=t@t add -A 2>&1 | Out-Null
    git -C $gitGame -c user.name=t -c user.email=t@t commit -q -m init 2>&1 | Out-Null
    Set-Content -LiteralPath $stand -NoNewline -Value "#!/bin/sh`ncase `"`$*`" in *--version*) echo '4.7.2.stable.official.abc'; exit 0;; esac`necho '[dotnet]' >> '$gitGame/project.godot'`necho x > '$gitGame/Thing.cs.uid'`nexit 0`n"
    chmod +x $stand
    $saved = $env:GODOT_BIN; $env:GODOT_BIN = $stand
    try { $json = & $pwshPath -NoProfile -NonInteractive -File (Join-Path $PSScriptRoot '../ci/godot/hyperdot.ps1') build -Json -Project $gitGame 2>$null } finally { $env:GODOT_BIN = $saved }
    $result = ($json -join "`n") | ConvertFrom-Json
    $changed = if ($result.PSObject.Properties['changedProjectFiles']) { @($result.changedProjectFiles | ForEach-Object { "$($_.status) $($_.path)" }) } else { @() }
    if (($changed -join '|') -notmatch 'M project\.godot' -or ($changed -join '|') -notmatch '\?\? Thing\.cs\.uid') { $failures += "changedProjectFiles should list the edited project.godot and the new .cs.uid, got '$($changed -join '|')'" }

    # The runtime Godot's C# runs on (#264): every Godot the kit starts gets DOTNET_ROLL_FORWARD=Major, so .NET 8 is used where it is
    # installed rather than the newest runtime (Godot asks for LatestMajor, and .NET 11 crashed godottest at shutdown); a value the user
    # set is kept. A stand-in Godot writes what it was given.
    $seen = Join-Path $dir 'rollforward.txt'
    Set-Content -LiteralPath $stand -NoNewline -Value "#!/bin/sh`ncase `"`$*`" in *--version*) echo '4.7.2.stable.official.abc'; exit 0;; esac`necho `"`$DOTNET_ROLL_FORWARD`" > '$seen'`nexit 0`n"
    chmod +x $stand
    foreach ($case in @(@{ Given = $null; Want = 'Major' }, @{ Given = 'LatestMajor'; Want = 'LatestMajor' })) {
        Remove-Item -LiteralPath $seen -ErrorAction SilentlyContinue
        $saved = $env:GODOT_BIN; $savedRoll = $env:DOTNET_ROLL_FORWARD
        $env:GODOT_BIN = $stand; $env:DOTNET_ROLL_FORWARD = $case.Given
        try { $null = & $pwshPath -NoProfile -NonInteractive -File (Join-Path $PSScriptRoot '../ci/godot/hyperdot.ps1') build -Json -Project $game 2>$null }
        finally { $env:GODOT_BIN = $saved; $env:DOTNET_ROLL_FORWARD = $savedRoll }
        $got = if (Test-Path -LiteralPath $seen) { (Get-Content -LiteralPath $seen -Raw).Trim() } else { '(Godot not started)' }
        if ($got -ne $case.Want) { $failures += "with DOTNET_ROLL_FORWARD '$($case.Given)' Godot should get '$($case.Want)', got '$got'" }
    }

    # A game that targets a newer .NET than its Godot's needs a runtime that loads it (#612). A stand-in dotnet lists the runtimes,
    # and another one is the .NET the kit installed (#614), in a tools folder of its own: the machine's is left out of it.
    $netGame = Join-Path $dir 'net-game'; $netBin = Join-Path $dir 'net-bin'; $netTools = Join-Path $dir 'net-tools'
    New-Item -ItemType Directory -Force $netGame, $netBin, (Join-Path $netTools 'dotnet') | Out-Null
    Copy-Item -LiteralPath (Join-Path $game 'project.godot') -Destination $netGame
    $net8 = '<TargetFramework>net8.0</TargetFramework>'; $net10 = '<TargetFramework>net10.0</TargetFramework>'
    $android = "$net8<TargetFramework Condition=`" '`$(GodotTargetPlatform)' == 'android' `">net9.0</TargetFramework>"
    function Set-DotnetStandIn([string]$File, [string[]]$Sdks, [string[]]$Runtimes) {
        $sdkLines = -join @($Sdks | ForEach-Object { "echo '$_ [/stand-in/sdk]'; " })
        $lines = -join @($Runtimes | ForEach-Object { "echo 'Microsoft.NETCore.App $_ [/stand-in/shared/Microsoft.NETCore.App]'; " })
        Set-Content -LiteralPath $File -NoNewline -Value "#!/bin/sh`ncase `"`$*`" in --list-runtimes) $lines exit 0;; --list-sdks) $sdkLines exit 0;; esac`nexit 0`n"
        chmod +x $File
    }
    $savedTools = $env:GODOT_TOOLS_DIR; $env:GODOT_TOOLS_DIR = $netTools
    try {
        foreach ($case in @(
                @{ Name = 'net10.0 on 4.7, .NET 8 and 10'; Sdk = '4.7.0'; Framework = $net10; Runtimes = '8.0.34', '10.0.16'; Want = 'LatestMajor' }
                @{ Name = 'net10.0 on 4.7, .NET 8, 10 and 11'; Sdk = '4.7.0'; Framework = $net10; Runtimes = '8.0.34', '10.0.16', '11.0.0'; Want = 'LatestMajor' }
                @{ Name = 'net10.0 on 4.7, .NET 10 and 11 (Major stops at 10)'; Sdk = '4.7.0'; Framework = $net10; Runtimes = '6.0.36', '10.0.16', '11.0.0'; Want = 'Major' }
                @{ Name = 'net10.0 on 4.7, .NET 10 and a prerelease of 11'; Sdk = '4.7.0'; Framework = $net10; Runtimes = '10.0.16', '11.0.0-rc.1.2'; Want = 'LatestMajor' }
                @{ Name = 'net8.0 on 4.7, .NET 8 and 10'; Sdk = '4.7.0'; Framework = $net8; Runtimes = '8.0.34', '10.0.16'; Want = 'Major' }
                @{ Name = 'net8.0 on 4.7 with net9.0 for Android'; Sdk = '4.7.0'; Framework = $android; Runtimes = '8.0.34', '9.0.10'; Want = 'Major' }
                @{ Name = 'net10.0 on 4.8, .NET 10 and 11'; Sdk = '4.8.0'; Framework = $net10; Runtimes = '10.0.16', '11.0.0'; Want = 'Major' }
                @{ Name = 'net10.0 on 4.7, .NET 10 and 11 on PATH and the kit''s .NET 8 and 10, which is used'; Sdk = '4.7.0'; Framework = $net10; Runtimes = '10.0.16', '11.0.0'; Kit = '8.0.34', '10.0.16'; Want = 'LatestMajor' }
                @{ Name = 'net10.0 on 4.7 with a value of the user''s'; Sdk = '4.7.0'; Framework = $net10; Runtimes = '8.0.34', '10.0.16'; Given = 'Major'; Want = 'Major' })) {
            Set-Content -LiteralPath (Join-Path $netGame 'Game.csproj') -Value "<Project Sdk=`"Godot.NET.Sdk/$($case.Sdk)`"><PropertyGroup>$($case.Framework)</PropertyGroup></Project>"
            Set-DotnetStandIn (Join-Path $netBin 'dotnet') @('10.0.100') $case.Runtimes
            $kitDotnet = Join-Path $netTools 'dotnet/dotnet'
            if ($case['Kit']) { Set-DotnetStandIn $kitDotnet @('8.0.400', '10.0.400') $case.Kit } else { Remove-Item -LiteralPath $kitDotnet -ErrorAction SilentlyContinue }
            Remove-Item -LiteralPath $seen -ErrorAction SilentlyContinue
            $saved = $env:GODOT_BIN; $savedRoll = $env:DOTNET_ROLL_FORWARD; $savedPath = $env:PATH
            $env:GODOT_BIN = $stand; $env:DOTNET_ROLL_FORWARD = $case['Given']; $env:PATH = "$netBin$([IO.Path]::PathSeparator)$env:PATH"
            try { $null = & $pwshPath -NoProfile -NonInteractive -File (Join-Path $PSScriptRoot '../ci/godot/hyperdot.ps1') build -Json -Project $netGame 2>$null }
            finally { $env:GODOT_BIN = $saved; $env:DOTNET_ROLL_FORWARD = $savedRoll; $env:PATH = $savedPath }
            $got = if (Test-Path -LiteralPath $seen) { (Get-Content -LiteralPath $seen -Raw).Trim() } else { '(Godot not started)' }
            if ($got -ne $case.Want) { $failures += "$($case.Name): Godot should get DOTNET_ROLL_FORWARD $($case.Want), got '$got'" }
        }

        # A dotnet that does not start ends no command that builds nothing.
        Set-Content -LiteralPath (Join-Path $netBin 'dotnet') -NoNewline -Value ''
        $saved = $env:GODOT_BIN; $savedPath = $env:PATH
        $env:GODOT_BIN = $stand; $env:PATH = "$netBin$([IO.Path]::PathSeparator)$env:PATH"
        try { $broken = & $pwshPath -NoProfile -NonInteractive -File (Join-Path $PSScriptRoot '../ci/godot/hyperdot.ps1') credits -Json -Project $netGame 2>$null }
        finally { $env:GODOT_BIN = $saved; $env:PATH = $savedPath }
        if (($broken -join "`n") -notmatch '"schema"' -or ($broken -join "`n") -match 'unexpected-error') { $failures += "with a dotnet that does not start credits should not end on it, got '$($broken -join ' ')'" }
    } finally { $env:GODOT_TOOLS_DIR = $savedTools }

    # export: an empty export_path stops before anything runs, with no Godot involved. (A missing export template cannot be
    # played with a stand-in: once templates are needed the kit installs its own Godot, so that is tested on the log reader.)
    $export = Join-Path $dir 'export-game'
    New-Item -ItemType Directory -Force $export | Out-Null
    Copy-Item -LiteralPath (Join-Path $game 'project.godot') -Destination $export
    $presetText = @'
[preset.0]

name="Linux"
platform="Linux"
runnable=true
export_path=""

[preset.0.options]

'@
    Set-Content -LiteralPath (Join-Path $export 'export_presets.cfg') -Value $presetText -NoNewline
    $json = & $pwshPath -NoProfile -NonInteractive -File (Join-Path $PSScriptRoot '../ci/godot/hyperdot.ps1') export -Json -Project $export 2>$null
    $result = ($json -join "`n") | ConvertFrom-Json
    $code = if ($result.PSObject.Properties['error']) { $result.error.code } else { '' }
    if ($code -ne 'export-no-path') { $failures += "export with an empty path: error '$code', expected export-no-path" }
}

Remove-Item -LiteralPath $dir -Recurse -Force
if ($failures) {
    foreach ($failure in $failures) { Write-Host "FAIL $failure" }
    exit 1
}
Write-Host 'Invoke-GodotRetried repeats a crashed import or export up to twice, deletes what the crash left, repeats a dotnet test whose rebuild crashed, and never repeats a failure or a hang'
exit 0
