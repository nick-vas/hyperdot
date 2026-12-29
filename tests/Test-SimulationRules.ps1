#!/usr/bin/env pwsh
# Self-test of init -Simulation: calls that differ between runs or machines do not build in the named folders of a C# library, and
# nowhere else (tests/simulation-fixture: 71 lines, 3 of them harmless); a second run changes nothing, line endings and settings the user has
# stay, architecture.json gets the folder, doctor points at it, and a folder that is not there changes nothing. The list the kit ships is
# the one New-BannedSymbols.ps1 writes for the kit's Godot. Needs the .NET SDK; the first build downloads the analyzer from NuGet.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$godot = [regex]::Match((Get-Content -LiteralPath (Join-Path $root 'examples/csharp/game/Example.csproj') -Raw), 'Godot\.NET\.Sdk/([\d.]+)').Groups[1].Value
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
function Write-Text([string]$Path, [string]$Text) { New-Item -ItemType Directory -Force (Split-Path $Path) | Out-Null; [System.IO.File]::WriteAllText($Path, $Text) }
$work = Join-Path ([System.IO.Path]::GetTempPath()) "simulation-rules-$PID"
try {
    $game = Join-Path $work 'game'; $core = Join-Path $work 'src/Core'
    Write-Text "$game/project.godot" "config_version=5`n`n[application]`n`nconfig/name=`"Sim`"`n"
    Write-Text "$game/architecture.json" '{ "maxAutoloads": 6 }'
    Write-Text "$game/sim/rules.gd" "extends RefCounted`n"
    Copy-Item -Recurse (Join-Path $PSScriptRoot 'simulation-fixture/helper') (Join-Path $work 'src/helper')
    Write-Text "$work/src/helper/helper.csproj" "<Project Sdk=`"Microsoft.NET.Sdk`"><PropertyGroup><TargetFramework>net10.0</TargetFramework><ImplicitUsings>enable</ImplicitUsings></PropertyGroup></Project>`n"
    New-Item -ItemType Directory -Force $core | Out-Null
    Copy-Item -Recurse (Join-Path $PSScriptRoot 'simulation-fixture/lines') (Join-Path $core 'Sim')
    Write-Text "$core/Ui/Clock.cs" "namespace Core; public static class Clock { public static long Now => System.DateTime.UtcNow.Ticks + new System.Random().Next(); }`n"
    Write-Text "$core/State.cs" "namespace Core; public interface IDeterministic<T> { } public sealed class World : IDeterministic<int> { }`n"
    Write-Text "$core/Sim/.editorconfig" "[*.cs]`r`nindent_size = 4`r`n"
    $csproj = "$core/Core.csproj"
    Write-Text $csproj ("<Project Sdk=`"Microsoft.NET.Sdk`">`r`n  <PropertyGroup>`r`n    <TargetFramework>net10.0</TargetFramework>`r`n    <ImplicitUsings>enable</ImplicitUsings>`r`n    <AllowUnsafeBlocks>true</AllowUnsafeBlocks>`r`n" +
        "    <NoWarn>CS8632;CS0219;CS0168;CS0169</NoWarn>`r`n  </PropertyGroup>`r`n  <ItemGroup><ProjectReference Include=`"../helper/helper.csproj`" /></ItemGroup>`r`n</Project>`r`n")
    git init -q $work
    function Invoke-Kit([string[]]$More) {
        $out = & pwsh -NoProfile -NonInteractive -File $kit @More -Project $game -Json 2>(Join-Path $work 'stderr.log')
        return ($out -join "`n") | ConvertFrom-Json -AsHashtable
    }
    $state = { @(Get-ChildItem -LiteralPath $work -Recurse -File -Force | Where-Object { $_.FullName -notmatch '[\\/](obj|bin|\.git)[\\/]|stderr\.log$' } | Sort-Object FullName | ForEach-Object { "$($_.FullName) $((Get-FileHash -LiteralPath $_.FullName).Hash)" }) -join "`n" }

    $before = & $state
    $doc = Invoke-Kit @('init', '-Simulation', '../src/Core/Sim,simm')
    Assert-True ($doc.error.code -eq 'invalid-arguments' -and $doc.error.message -match 'simm') "a folder that is not there is refused: $($doc.error.message)"
    Assert-True ((& $state) -eq $before) 'and init changed nothing'

    $doc = Invoke-Kit @('init', '-Simulation', '../src/Core/Sim,sim')
    Assert-True ($doc.ok -and @($doc.steps | Where-Object { $_.message -match 'BannedApiAnalyzers|BannedSymbols|RS0030|is simulation' }).Count -eq 4) "init says what it did: $(@($doc.steps | ForEach-Object { "$($_.status) $($_.message)" }) -join ' | ')"
    $text = [System.IO.File]::ReadAllText($csproj)
    Assert-True ($text -match 'BannedApiAnalyzers' -and $text -notmatch '(?<!\r)\n') 'the csproj keeps its CRLF'
    $rules = [System.IO.File]::ReadAllText("$core/Sim/.editorconfig")
    Assert-True ($rules.StartsWith("[*.cs]`r`nindent_size = 4") -and $rules -match 'RS0030\.severity = error' -and $rules -notmatch '(?<!\r)\n') 'the folder''s .editorconfig keeps what it had'
    Assert-True (-not ([System.IO.File]::ReadAllText("$core/BannedSymbols.txt") -match '(?m)^\w:Godot\.')) 'a library without Godot gets no Godot rows'
    $config = Get-Content -LiteralPath "$game/architecture.json" -Raw | ConvertFrom-Json -AsHashtable
    Assert-True ($config.maxAutoloads -eq 6 -and ($config.simulation -join ',') -eq 'sim') "architecture.json lists the folder inside the game only: $($config | ConvertTo-Json -Compress -Depth 5)"
    $first = & $state
    [void](Invoke-Kit @('init', '-Simulation', '../src/Core/Sim,sim'))
    Assert-True ((& $state) -eq $first) 'a second run changes nothing'

    # Every line that breaks determinism and that the list covers is an error, and nothing outside the folder is reported.
    $log = @(& dotnet build $csproj --nologo -v q -clp:NoSummary 2>&1 | ForEach-Object { "$_" })
    $hits = @($log | ForEach-Object { if ($_ -match '([\w.]+\.cs)\((\d+),\d+\): (error|warning) RS0030') { "$($Matches[3]) $($Matches[1]):$($Matches[2])" } } | Select-Object -Unique)
    $marks = @{}
    foreach ($file in Get-ChildItem -LiteralPath "$core/Sim" -Filter '*.cs') { $n = 0; foreach ($line in [System.IO.File]::ReadAllLines($file.FullName)) { $n++; if ($line -match '//#(?<h>-?)') { $marks["error $($file.Name):$n"] = $Matches.h -eq '-' } } }
    $caught = @($marks.Keys | Where-Object { -not $marks[$_] -and $_ -in $hits }).Count; $harmless = @($marks.Keys | Where-Object { $marks[$_] -and $_ -in $hits }).Count
    Assert-True ($caught -eq 52 -and @($marks.Values | Where-Object { -not $_ }).Count -eq 68 -and $harmless -eq 1) "52 of 68 forbidden lines do not build, and 1 of 3 harmless ones, a nameof ($caught, $harmless): $($log | Where-Object { $_ -notmatch 'RS0030' } | Select-Object -First 3)"
    Assert-True (-not @($log | Where-Object { $_ -match 'Clock\.cs' }).Count) 'nothing outside the folder is reported'
    Assert-True (@($log | Where-Object { $_ -match 'use a seeded one' }).Count -gt 0) 'the error says what to do instead'

    # doctor points at simulation code no build checks, and is quiet once it is set up.
    $say = { @((Invoke-Kit @('doctor')).checks | Where-Object { $_.message -match 'without a build error' }) }
    Assert-True (@(& $say).Count -eq 0) 'doctor is quiet about a library that is set up'
    [System.IO.File]::WriteAllText($csproj, ($text -replace '(?s)  <!-- Hyperdot.*?</ItemGroup>\s*(?=</Project>)'))
    # The game's own project and one beside it, below one repository.
    Write-Text "$work/All.slnx" "<Solution><Project Path=`"game/Game.csproj`" /><Project Path=`"src/Core/Core.csproj`" /></Solution>"
    Write-Text "$game/Game.csproj" "<Project Sdk=`"Godot.NET.Sdk/$godot`"><PropertyGroup><TargetFramework>net10.0</TargetFramework></PropertyGroup><ItemGroup><ProjectReference Include=`"../src/Core/Core.csproj`" /></ItemGroup></Project>"
    $said = @(& $say)
    Assert-True ($said.Count -eq 1 -and "$($said[0].status)" -match 'INFO' -and $said[0].message -match '\.\./src/Core\b' -and $said[0].fix -match 'init -Simulation') "doctor names a library with IDeterministic: $($said | ConvertTo-Json -Compress -Depth 5)"

    # A constraint, a comment or a long text table is no simulation; a settings file doctor cannot read is a warning, not its end.
    Write-Text "$core/State.cs" ("namespace Core; public interface IDeterministic<T> { } // class World : IDeterministic<int>`n" +
        "public static class Runner<T> where T : IDeterministic<int> { }`npublic static class Lines { public static readonly string[] All = [`n" + ("`"the class of record: a`",`n" * 3000) + "]; }`n")
    Write-Text "$game/architecture.json" '{ "simulatoin": ["sim"] }'
    $timer = [System.Diagnostics.Stopwatch]::StartNew(); $doc = Invoke-Kit @('doctor'); $timer.Stop()
    Assert-True (-not @($doc.checks | Where-Object { $_.message -match 'without a build error' }).Count -and $timer.Elapsed.TotalSeconds -lt 60) "doctor takes no constraint, comment or table for a simulation ($([int]$timer.Elapsed.TotalSeconds) s)"
    Assert-True (@($doc.checks | Where-Object { $_.status -eq 'WARN' -and $_.message -match 'simulatoin' }).Count -eq 1) 'doctor warns about architecture.json and goes on'
    $doc = Invoke-Kit @('init', '-Simulation', 'sim')
    Assert-True ($doc.error.code -eq 'invalid-arguments' -and [System.IO.File]::ReadAllText($csproj) -notmatch 'Hyperdot') 'init stops on it before it writes'

    # An empty entry is not the whole game, comments in architecture.json stay, and a folder may be given in full.
    Write-Text "$game/architecture.json" "{ `"maxAutoloads`": 6 /* six */ }"
    [void](Invoke-Kit @('init', '-Simulation', 'sim, ,'))
    Assert-True ([System.IO.File]::ReadAllText("$game/architecture.json").Contains('/* six */') -and -not (Test-Path -LiteralPath "$game/.editorconfig")) 'a comment in architecture.json stays, and an empty entry names no folder'

    # Versions kept centrally, and an analyzer the repository already has for every project: its rule and its list stay as they are.
    $version = [regex]::Match((Get-Content -LiteralPath (Join-Path $root 'ci/godot/lib/SimRules.ps1') -Raw), 'BannedApiAnalyzers" Version="([\d.]+)').Groups[1].Value
    $rulesOn = { param($Csproj, $Folder) . (Join-Path $root 'ci/godot/lib/SimRules.ps1'); Test-SimulationRules $Csproj $Folder }
    # The project has it on the build server only: init must not add a second one there.
    Write-Text "$work/server/Sim/S.cs" "namespace L; public static class S { }`n"
    foreach ($condition in "'`$(CI)' == 'true'", "'`$(Configuration)' == 'ExportRelease'") {
        $reference = "<ItemGroup Condition=`"$condition`"><PackageReference Include=`"Microsoft.CodeAnalysis.BannedApiAnalyzers`" Version=`"$version`" PrivateAssets=`"all`" /></ItemGroup>"
        foreach ($where in 'own', 'shared') {
            Write-Text "$work/server/Server.csproj" "<Project Sdk=`"Microsoft.NET.Sdk`"><PropertyGroup><TargetFramework>net10.0</TargetFramework></PropertyGroup>$(if ($where -eq 'own') { $reference })</Project>`n"
            Write-Text "$work/server/Directory.Build.props" "<Project>$(if ($where -eq 'shared') { $reference })</Project>"
            [void](Invoke-Kit @('init', '-Simulation', "$work/server/Sim"))
            Assert-True ([System.IO.File]::ReadAllText("$work/server/Server.csproj") -notmatch 'hyperdot\.globalconfig') "a reference under $condition ($where) gets no second one"
        }
    }
    foreach ($case in 'central', 'locked', 'nested', 'shared', 'others') {
        $lib = "$work/$case/Lib"
        Write-Text "$lib/Sim/S.cs" "namespace L; public static class S { public static double F(double x) => System.Math.Sin(x); }`n"
        Write-Text "$lib/Ui/U.cs" "namespace L; public static class U { public static double F(double x) => System.Math.Sin(x) + System.DateTime.Now.Second; }`n"
        Write-Text "$lib/Lib.csproj" "<Project Sdk=`"Microsoft.NET.Sdk`"><PropertyGroup><TargetFramework>net10.0</TargetFramework></PropertyGroup></Project>`n"
        if ($case -eq 'locked') { Write-Text "$work/$case/Directory.Packages.props" '<Project><PropertyGroup><ManagePackageVersionsCentrally Condition="true">true</ManagePackageVersionsCentrally><CentralPackageVersionOverrideEnabled>false</CentralPackageVersionOverrideEnabled></PropertyGroup></Project>' }
        elseif ($case -eq 'nested') {
            Write-Text "$work/$case/Directory.Packages.props" '<Project><PropertyGroup><ManagePackageVersionsCentrally>true</ManagePackageVersionsCentrally></PropertyGroup></Project>'
            Write-Text "$lib/Directory.Packages.props" '<Project><Import Project="$([MSBuild]::GetPathOfFileAbove(Directory.Packages.props, $(MSBuildThisFileDirectory)../))" /></Project>'
        } elseif ($case -eq 'others') {
            # Only the test projects get the team's analyzer, so this library has none.
            Write-Text "$work/$case/Directory.Build.props" "<Project><ItemGroup Condition=`"`$(MSBuildProjectName.EndsWith('Tests'))`"><PackageReference Include=`"Microsoft.CodeAnalysis.BannedApiAnalyzers`" Version=`"$version`" PrivateAssets=`"all`" /></ItemGroup></Project>"
            Assert-True (-not (& $rulesOn "$lib/Lib.csproj" "$lib/Sim")) 'an analyzer that only other projects get does not count as a check of this one'
        } elseif ($case -eq 'central') { Write-Text "$work/$case/Directory.Packages.props" '<Project><PropertyGroup><ManagePackageVersionsCentrally>true</ManagePackageVersionsCentrally></PropertyGroup></Project>' }
        else {
            Write-Text "$work/$case/BannedSymbols.txt" "P:System.DateTime.Now;team rule`n"
            Write-Text "$work/$case/Directory.Build.props" "<Project><ItemGroup Condition=`"'`$(Configuration)' == 'Release'`"><PackageReference Include=`"Microsoft.CodeAnalysis.BannedApiAnalyzers`" Version=`"$version`" PrivateAssets=`"all`" /><AdditionalFiles Include=`"`$(MSBuildThisFileDirectory)BannedSymbols.txt`" /></ItemGroup></Project>"
        }
        $doc = Invoke-Kit @('init', '-Simulation', "$lib/Sim")   # in full, not relative to the game
        # The team has its analyzer in Release only, which MSBuild does not answer for unless it is asked.
        $log = @(& dotnet build "$lib/Lib.csproj" -c $(if ($case -eq 'shared') { 'Release' } else { 'Debug' }) --nologo -v q -clp:NoSummary 2>&1 | ForEach-Object { "$_" }) -join "`n"
        if ($case -eq 'locked') {
            Assert-True ($log -match 'Build succeeded' -and @($doc.steps | Where-Object { $_.message -match 'which allows no other' }).Count -eq 1) "central versions that allow no other: the project still builds, and init says what to do: $log"
        } elseif ($case -in 'central', 'nested', 'others') { Assert-True ($log -match 'S\.cs.*error RS0030' -and $log -notmatch 'NU1008|U\.cs') "$case (package versions, or an analyzer for other projects): the folder is checked: $log" }
        else {
            Assert-True ($log -match 'U\.cs.*RS0030' -and $log -notmatch 'NU1504' -and [System.IO.File]::ReadAllText("$lib/Lib.csproj") -notmatch 'BannedApi') "an analyzer from Directory.Build.props keeps its rule for the rest: $log"
            Assert-True (@($doc.steps | Where-Object { $_.message -match 'only that list applies' }).Count -eq 1) 'and init says the folder has only that list'
        }
    }

    # A rule the user turned off in the folder is said, not taken for protection.
    Write-Text "$work/central/Lib/Sim/.editorconfig" "[*.cs]`ndotnet_diagnostic.RS0030.severity = none`n"
    $doc = Invoke-Kit @('init', '-Simulation', "$work/central/Lib/Sim")
    Assert-True (@($doc.steps | Where-Object { $_.message -match 'sets RS0030 to none' }).Count -eq 1) 'a folder that turns the rule off is not called checked'

    $dll = @(Get-ChildItem -Path (Join-Path $(if ($env:NUGET_PACKAGES) { $env:NUGET_PACKAGES } else { Join-Path $HOME '.nuget/packages' }) 'godotsharp/*/lib/*/GodotSharp.dll') -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -match "[\\/]$([regex]::Escape($godot))[\\/]" })
    if ($dll.Count) {
        & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/tools/New-BannedSymbols.ps1') -GodotSharp $dll[0].FullName -Out "$work/list.txt" | Out-Null
        $diff = @(Compare-Object (Get-Content -LiteralPath (Join-Path $root 'ci/godot/templates/determinism/BannedSymbols.txt')) (Get-Content -LiteralPath "$work/list.txt") -CaseSensitive)
        Assert-True ($diff.Count -eq 0) "the shipped list is the one New-BannedSymbols.ps1 writes: $(@($diff | Select-Object -First 5 | ForEach-Object { "$($_.SideIndicator) $($_.InputObject)" }) -join ' | ')"
    } else { Write-Host 'note   GodotSharp.dll is not in the NuGet cache: the list was not compared' }
} finally { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed" -ForegroundColor Red; exit 1 }
Write-Host 'Simulation rules: all checks passed'
# Builds above fail on purpose: GitHub's pwsh wrapper exits with the last program's code, so do not leave it to that.
exit 0
