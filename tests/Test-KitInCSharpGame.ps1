#!/usr/bin/env pwsh
# Self-test of the kit inside a C# game's folder, the submodule layout docs/usage.md gives (tools/hyperdot). Godot skips the
# kit for its .gdignore files, but MSBuild reads none: Godot.NET.Sdk compiles every **/*.cs under the csproj's folder, the
# kit's examples, fixtures and tools too. A tiny Godot.NET.Sdk game (the SDK and framework of examples/csharp) with the kit as
# committed (git archive HEAD) inside: doctor fails it and names the csproj line, `dotnet build` fails; init adds the line,
# the build passes with only the game's own files in Compile, doctor is quiet, and a second init changes nothing. doctor also
# reads Compile Remove as MSBuild does (a conditional one and one in Directory.Build.props do not count; a parent folder and Directory.Build.targets do; MSBuild's %XX escapes are read back), says
# nothing of a kit in a hidden folder, which MSBuild skips, and ignores the .gdextension files of the kit's fixtures, which
# Godot never loads. Needs git, the .NET SDK and NuGet; -NoDotnet runs the doctor and init checks without building.
param([switch]$NoDotnet)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kitScript = Join-Path $root 'ci/godot/hyperdot.ps1'
$work = Join-Path ([System.IO.Path]::GetTempPath()) "kit-in-csharp-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
function Get-DoctorChecks([string]$Project) {
    $out = & pwsh -NoProfile -NonInteractive -File $kitScript doctor -Json -Project $Project 2>$null
    return @((($out -join "`n") | ConvertFrom-Json).checks)
}
# dotnet build of the game: the exit code and the errors, each "file(line,col): error CSxxxx".
function Invoke-GameBuild([string]$Game) {
    $lines = @(& dotnet build (Join-Path $Game 'Game.csproj') -nologo -clp:NoSummary 2>&1 | ForEach-Object { "$_" })
    $code = $LASTEXITCODE
    return [pscustomobject]@{ Code = $code; Errors = @($lines | Where-Object { $_ -match ': error ' } | Sort-Object -Unique) }
}
# The Compile items MSBuild evaluates for the game, relative to its folder.
function Get-CompileItems([string]$Game) {
    $json = @(& dotnet msbuild (Join-Path $Game 'Game.csproj') -nologo -getItem:Compile 2>&1 | ForEach-Object { "$_" }) -join "`n"
    if ($LASTEXITCODE) { throw "dotnet msbuild -getItem:Compile failed: $json" }
    return @(($json | ConvertFrom-Json).Items.Compile | ForEach-Object { $_.Identity -replace '\\', '/' })
}

$example = Get-Content -LiteralPath (Join-Path $root 'examples/csharp/game/Example.csproj') -Raw
$sdk = [regex]::Match($example, 'Sdk="(?<s>Godot\.NET\.Sdk/[^"]+)"').Groups['s'].Value
$framework = [regex]::Match($example, '<TargetFramework>(?<f>[^<]+)</TargetFramework>').Groups['f'].Value
$features = [regex]::Match((Get-Content -LiteralPath (Join-Path $root 'examples/csharp/game/project.godot') -Raw), '(?m)^config/features=.*$').Value
$csproj = @"
<Project Sdk="$sdk">
  <PropertyGroup>
    <TargetFramework>$framework</TargetFramework>
    <EnableDynamicLoading>true</EnableDynamicLoading>
    <RootNamespace>Game</RootNamespace>
  </PropertyGroup>
</Project>
"@

# A game with $csproj and the kit, as committed, in $KitFolder (relative to the game).
function New-Game([string]$Name, [string]$KitFolder, [string]$Csproj = $csproj) {
    $game = Join-Path $work $Name
    New-Item -ItemType Directory -Force (Join-Path $game $KitFolder) | Out-Null
    Set-Content -LiteralPath (Join-Path $game 'Game.csproj') -Value $Csproj -NoNewline
    Set-Content -LiteralPath (Join-Path $game 'project.godot') -Value "config_version=5`n`n[application]`n`nconfig/name=`"$Name`"`n$features`n`n[dotnet]`n`nproject/assembly_name=`"Game`"`n"
    Set-Content -LiteralPath (Join-Path $game 'Main.cs') -Value "using Godot;`n`nnamespace Game;`n`npublic partial class Main : Node2D`n{`n}`n"
    & tar -xf $archive -C (Join-Path $game $KitFolder)
    if ($LASTEXITCODE) { throw "tar could not unpack the kit into $game" }
    return $game
}

try {
    New-Item -ItemType Directory $work | Out-Null
    $archive = Join-Path $work 'kit.tar'
    & git -C $root archive --format=tar -o $archive HEAD
    if ($LASTEXITCODE) { throw 'git archive HEAD failed' }

    # --- Before init: doctor fails it, the build fails --------------------------------------------------------------
    $game = New-Game 'game' 'tools/hyperdot'
    $kitCs = @(Get-ChildItem -LiteralPath (Join-Path $game 'tools/hyperdot') -Recurse -File -Filter '*.cs').Count
    Assert-True ($kitCs -gt 0) "the kit, as committed, holds C# files ($kitCs)"
    $checks = Get-DoctorChecks $game
    $fail = @($checks | Where-Object { $_.status -eq 'FAIL' -and $_.message -match "^Game\.csproj compiles the kit's C# in tools/hyperdot/" })
    Assert-True ($fail.Count -eq 1 -and $fail[0].fix -match [regex]::Escape('<Compile Remove="tools/hyperdot/**" />')) "doctor fails a csproj that compiles the kit, and gives the line: $($fail | ConvertTo-Json -Depth 3 -Compress)"
    $intoKit = @($checks | Where-Object { $_.status -in 'FAIL', 'WARN' -and $_.message -match 'res://tools/hyperdot' })
    Assert-True ($intoKit.Count -eq 0) "doctor reads nothing inside the kit's folder (its fixtures' .gdextension files): $(@($intoKit | ForEach-Object message) -join ' | ')"
    if (-not $NoDotnet) {
        $build = Invoke-GameBuild $game
        $kitErrors = @($build.Errors | Where-Object { $_ -match '[\\/]tools[\\/]hyperdot[\\/]' })
        Assert-True ($build.Code -ne 0 -and $kitErrors.Count -gt 0) "dotnet build fails on the kit's C# ($($build.Errors.Count) errors, $($kitErrors.Count) in tools/hyperdot)"
    }

    # --- init adds the line; the build passes; doctor is quiet; init again changes nothing ----------------------------
    $out = & pwsh -NoProfile -NonInteractive -File $kitScript init -Json -Project $game 2>$null
    $steps = @((($out -join "`n") | ConvertFrom-Json).steps)
    Assert-True ([bool]($steps | Where-Object { $_.status -eq 'updated' -and $_.message -match '^Game\.csproj: the kit in tools/hyperdot/ left out of the build' })) "init reports the exclusion: $(@($steps | ForEach-Object message) -join ' | ')"
    $text = Get-Content -LiteralPath (Join-Path $game 'Game.csproj') -Raw
    $xml = [xml]$text
    $removes = @($xml.Project.ItemGroup | Where-Object { -not $_.GetAttribute('Condition') } | ForEach-Object { $_.ChildNodes } |
        Where-Object { $_ -is [System.Xml.XmlElement] -and $_.LocalName -eq 'Compile' } | ForEach-Object { $_.GetAttribute('Remove') })
    Assert-True ($removes -contains 'tools/hyperdot/**') "the csproj has an unconditional Compile Remove for the kit: $($removes -join ', ')"
    Assert-True ($text.Contains("<TargetFramework>$framework</TargetFramework>") -and $text.Contains('<RootNamespace>Game</RootNamespace>')) 'the csproj keeps what it had'
    Assert-True ($text -notmatch '</ItemGroup>[ \t]*<' -and $text -match '(?m)^</Project>\r?\n?\z') "each element init adds starts on its own line"
    $checks = Get-DoctorChecks $game
    Assert-True (@($checks | Where-Object { $_.status -eq 'FAIL' -and $_.message -match 'kit' }).Count -eq 0 -and
        [bool]($checks | Where-Object { $_.status -eq 'OK' -and $_.message -eq 'Game.csproj leaves the kit in tools/hyperdot/ out of the build' })) 'doctor passes the csproj after init'
    & pwsh -NoProfile -NonInteractive -File $kitScript init -Project $game *> $null
    Assert-True ((Get-Content -LiteralPath (Join-Path $game 'Game.csproj') -Raw) -eq $text) 'a second init leaves the csproj as it was'
    if (-not $NoDotnet) {
        $build = Invoke-GameBuild $game
        Assert-True ($build.Code -eq 0) "dotnet build passes after init: $(@($build.Errors | Select-Object -First 5) -join ' | ')"
        $compiled = @(Get-CompileItems $game)
        $foreign = @($compiled | Where-Object { $_ -like 'tools/*' })
        Assert-True ($compiled -contains 'Main.cs' -and $foreign.Count -eq 0) "only the game's own C# compiles: $($compiled.Count) files, $($foreign.Count) from the kit"
    }

    # --- How doctor reads Compile Remove (no build) ---------------------------------------------------------------------
    # Only in release exports: every other build still compiles the kit.
    $conditional = $csproj.Replace('</Project>', "  <ItemGroup Condition=`"'`$(Configuration)' == 'ExportRelease'`">`n    <Compile Remove=`"tools/hyperdot/**`" />`n  </ItemGroup>`n</Project>")
    $g = New-Game 'conditional' 'tools/hyperdot' $conditional
    Assert-True ([bool]((Get-DoctorChecks $g) | Where-Object { $_.status -eq 'FAIL' -and $_.message -match "compiles the kit's C#" })) 'a Compile Remove under a Condition does not count'
    # A parent folder, with backslashes and the project directory property, as Visual Studio writes it.
    $parent = $csproj.Replace('</Project>', "  <ItemGroup>`n    <Compile Remove=`"`$(MSBuildProjectDirectory)\tools\**\*.cs`" />`n  </ItemGroup>`n</Project>")
    $g = New-Game 'parent' 'tools/hyperdot' $parent
    Assert-True ([bool]((Get-DoctorChecks $g) | Where-Object { $_.status -eq 'OK' -and $_.message -match 'leaves the kit in tools/hyperdot/' })) 'a Compile Remove of a parent folder counts'
    # Directory.Build.props is imported before the SDK adds **/*.cs, so its Remove removes nothing; Directory.Build.targets works.
    $props = "<Project>`n  <ItemGroup>`n    <Compile Remove=`"`$(MSBuildThisFileDirectory)vendor/hyperdot/**`" />`n  </ItemGroup>`n</Project>`n"
    $g = New-Game 'props' 'vendor/hyperdot'
    Set-Content -LiteralPath (Join-Path $g 'Directory.Build.props') -Value $props
    Assert-True ([bool]((Get-DoctorChecks $g) | Where-Object { $_.status -eq 'FAIL' -and $_.message -match "compiles the kit's C# in vendor/hyperdot/" })) 'a Compile Remove in Directory.Build.props does not count'
    $t = New-Game 'targets' 'vendor/hyperdot'
    Set-Content -LiteralPath (Join-Path $t 'Directory.Build.targets') -Value $props
    Assert-True ([bool]((Get-DoctorChecks $t) | Where-Object { $_.status -eq 'OK' -and $_.message -match 'leaves the kit in vendor/hyperdot/' })) 'a Compile Remove in Directory.Build.targets counts'
    if (-not $NoDotnet) {
        Assert-True (@(Get-CompileItems $g | Where-Object { $_ -like 'vendor/*' }).Count -gt 0) 'MSBuild still compiles the kit with the Remove in Directory.Build.props, as doctor assumes'
        Assert-True (@(Get-CompileItems $t | Where-Object { $_ -like 'vendor/*' }).Count -eq 0) 'MSBuild leaves the kit out with the Remove in Directory.Build.targets, as doctor assumes'
    }
    # A folder name init must escape for MSBuild (' is %27): doctor reads the line back, a second init adds nothing.
    $q = New-Game 'quote' "tools/nick's kit"
    & pwsh -NoProfile -NonInteractive -File $kitScript init -Project $q *> $null
    $quoted = Get-Content -LiteralPath (Join-Path $q 'Game.csproj') -Raw
    Assert-True ($quoted.Contains('<Compile Remove="tools/nick%27s kit/**" />')) 'init escapes the kit folder for MSBuild'
    Assert-True ([bool]((Get-DoctorChecks $q) | Where-Object { $_.status -eq 'OK' -and $_.message -match "leaves the kit in tools/nick's kit/" })) 'doctor reads an escaped Compile Remove back'
    & pwsh -NoProfile -NonInteractive -File $kitScript init -Project $q *> $null
    Assert-True ((Get-Content -LiteralPath (Join-Path $q 'Game.csproj') -Raw) -eq $quoted) 'a second init adds no second line for an escaped folder'
    if (-not $NoDotnet) { Assert-True (@(Get-CompileItems $q | Where-Object { $_ -like 'tools/*' }).Count -eq 0) 'MSBuild applies the escaped Compile Remove' }
    # A name with a run of dashes: the comment init writes may hold no '--', or the csproj no longer loads.
    $d = New-Game 'dashes' 'tools/hyper---dot'
    & pwsh -NoProfile -NonInteractive -File $kitScript init -Project $d *> $null
    $dashed = Get-Content -LiteralPath (Join-Path $d 'Game.csproj') -Raw
    $loads = $true; try { [void][xml]$dashed } catch { $loads = $false }
    Assert-True ($loads -and $dashed.Contains('<Compile Remove="tools/hyper---dot/**" />')) 'init keeps a csproj valid XML for a kit folder with a run of dashes'
    if (-not $NoDotnet) { Assert-True (@(Get-CompileItems $d | Where-Object { $_ -like 'tools/*' }).Count -eq 0) 'MSBuild loads that csproj and leaves the kit out' }
    # doctor's fix line is escaped the way init writes it (a ; would split the item in two).
    $semi = New-Game 'semicolon' 'tools/a;b'
    $fix = @((Get-DoctorChecks $semi) | Where-Object { $_.status -eq 'FAIL' -and $_.message -match "compiles the kit's C#" } | ForEach-Object fix)
    Assert-True ($fix.Count -eq 1 -and $fix[0].Contains('<Compile Remove="tools/a%3Bb/**" />')) "doctor's fix line escapes the kit folder for MSBuild: $fix"
    # **/name/** removes a folder of that name at any depth.
    $anyDepth = New-Game 'anydepth' 'tools/hyperdot' ($csproj.Replace('</Project>', "  <ItemGroup>`n    <Compile Remove=`"**/hyperdot/**`" />`n  </ItemGroup>`n</Project>"))
    Assert-True ([bool]((Get-DoctorChecks $anyDepth) | Where-Object { $_.status -eq 'OK' -and $_.message -match 'leaves the kit in tools/hyperdot/' })) 'a Compile Remove of **/hyperdot/** counts'
    if (-not $NoDotnet) { Assert-True (@(Get-CompileItems $anyDepth | Where-Object { $_ -like 'tools/*' }).Count -eq 0) 'MSBuild applies **/hyperdot/**, as doctor assumes' }
    # EnableDefaultCompileItems=false: nothing is globbed, but only where it is not under a Condition.
    $noGlob = $csproj.Replace('</PropertyGroup>', "  <EnableDefaultCompileItems>false</EnableDefaultCompileItems>`n  </PropertyGroup>").Replace('</Project>', "  <ItemGroup>`n    <Compile Include=`"Main.cs`" />`n  </ItemGroup>`n</Project>")
    $off = New-Game 'noglob' 'tools/hyperdot' $noGlob
    Assert-True (-not ((Get-DoctorChecks $off) | Where-Object { $_.status -eq 'FAIL' -and $_.message -match "the kit's C#" })) 'EnableDefaultCompileItems=false needs no Compile Remove'
    $onlyRelease = $csproj.Replace('</Project>', "  <PropertyGroup Condition=`"'`$(Configuration)' == 'ExportRelease'`">`n    <EnableDefaultCompileItems>false</EnableDefaultCompileItems>`n  </PropertyGroup>`n</Project>")
    $some = New-Game 'noglob-release' 'tools/hyperdot' $onlyRelease
    Assert-True ([bool]((Get-DoctorChecks $some) | Where-Object { $_.status -eq 'FAIL' -and $_.message -match "the kit's C#" })) 'EnableDefaultCompileItems=false under a Condition does not count'
    # The glob off through EnableDefaultItems, or EnableDefaultCompileItems in Directory.Build.props: nothing to remove.
    $items = New-Game 'noitems' 'tools/hyperdot' ($noGlob.Replace('EnableDefaultCompileItems', 'EnableDefaultItems'))
    Assert-True (-not ((Get-DoctorChecks $items) | Where-Object { $_.status -eq 'FAIL' -and $_.message -match "the kit's C#" })) 'EnableDefaultItems=false needs no Compile Remove'
    $propsOff = New-Game 'noglob-props' 'tools/hyperdot' ($csproj.Replace('</Project>', "  <ItemGroup>`n    <Compile Include=`"Main.cs`" />`n  </ItemGroup>`n</Project>"))
    Set-Content -LiteralPath (Join-Path $propsOff 'Directory.Build.props') -Value "<Project>`n  <PropertyGroup>`n    <EnableDefaultCompileItems>false</EnableDefaultCompileItems>`n  </PropertyGroup>`n</Project>`n"
    Assert-True (-not ((Get-DoctorChecks $propsOff) | Where-Object { $_.status -eq 'FAIL' -and $_.message -match "the kit's C#" })) 'EnableDefaultCompileItems=false in Directory.Build.props needs no Compile Remove'
    # EnableDefaultItems=false switches the glob off even beside EnableDefaultCompileItems=true; a property in Directory.Build.targets counts.
    $both = New-Game 'noitems-both' 'tools/hyperdot' ($noGlob.Replace('<EnableDefaultCompileItems>false</EnableDefaultCompileItems>', '<EnableDefaultCompileItems>true</EnableDefaultCompileItems><EnableDefaultItems>false</EnableDefaultItems>'))
    Assert-True (-not ((Get-DoctorChecks $both) | Where-Object { $_.status -eq 'FAIL' -and $_.message -match "the kit's C#" })) 'EnableDefaultItems=false beside EnableDefaultCompileItems=true needs no Compile Remove'
    $targetsOff = New-Game 'noglob-targets' 'tools/hyperdot' ($csproj.Replace('</Project>', "  <ItemGroup>`n    <Compile Include=`"Main.cs`" />`n  </ItemGroup>`n</Project>"))
    Set-Content -LiteralPath (Join-Path $targetsOff 'Directory.Build.targets') -Value "<Project>`n  <PropertyGroup>`n    <EnableDefaultCompileItems>false</EnableDefaultCompileItems>`n  </PropertyGroup>`n</Project>`n"
    Assert-True (-not ((Get-DoctorChecks $targetsOff) | Where-Object { $_.status -eq 'FAIL' -and $_.message -match "the kit's C#" })) 'EnableDefaultCompileItems=false in Directory.Build.targets needs no Compile Remove'
    if (-not $NoDotnet) {
        foreach ($off in $items, $propsOff, $both, $targetsOff) { Assert-True (@(Get-CompileItems $off | Where-Object { $_ -like 'tools/*' }).Count -eq 0) "MSBuild compiles nothing of the kit in $(Split-Path $off -Leaf), as doctor assumes" }
    }
    # [base/]**/name/** with a $(...) prefix, in Directory.Build.targets.
    $rootedAny = New-Game 'rooted-anydepth' 'tools/hyperdot'
    Set-Content -LiteralPath (Join-Path $rootedAny 'Directory.Build.targets') -Value "<Project>`n  <ItemGroup>`n    <Compile Remove=`"`$(MSBuildThisFileDirectory)**/hyperdot/**`" />`n  </ItemGroup>`n</Project>`n"
    Assert-True ([bool]((Get-DoctorChecks $rootedAny) | Where-Object { $_.status -eq 'OK' -and $_.message -match 'leaves the kit in tools/hyperdot/' })) 'a Compile Remove of $(MSBuildThisFileDirectory)**/hyperdot/** counts'
    if (-not $NoDotnet) { Assert-True (@(Get-CompileItems $rootedAny | Where-Object { $_ -like 'tools/*' }).Count -eq 0) 'MSBuild applies $(MSBuildThisFileDirectory)**/hyperdot/**, as doctor assumes' }
    # A copy of ci/godot alone (docs/usage.md): its tools' .cs files would compile too.
    $c = Join-Path $work 'cionly'
    New-Item -ItemType Directory -Force $c | Out-Null
    Set-Content -LiteralPath (Join-Path $c 'Game.csproj') -Value $csproj -NoNewline
    Copy-Item -LiteralPath (Join-Path $g 'project.godot'), (Join-Path $g 'Main.cs') -Destination $c
    Copy-Item -LiteralPath (Join-Path $g 'vendor/hyperdot/ci') -Destination (Join-Path $c 'ci') -Recurse
    Assert-True ([bool]((Get-DoctorChecks $c) | Where-Object { $_.status -eq 'FAIL' -and $_.message -match "compiles the kit's C# in ci/godot/" })) 'doctor finds a copy of ci/godot alone'
    # A hidden folder: MSBuild leaves it out (**/.*/**), so doctor and init say nothing, and the build passes untouched.
    $hidden = New-Game 'hidden' '.hyperdot'
    Assert-True (-not ((Get-DoctorChecks $hidden) | Where-Object { $_.message -match "the kit in|the kit's C#" })) 'doctor says nothing of a kit in a hidden folder'
    if (-not $NoDotnet) {
        $build = Invoke-GameBuild $hidden
        Assert-True ($build.Code -eq 0) "MSBuild skips a hidden folder, as doctor assumes: $(@($build.Errors | Select-Object -First 3) -join ' | ')"
    }
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures.Count -gt 0) { Write-Host "$($failures.Count) check(s) failed"; exit 1 }
Write-Host "Kit-in-C#-game self-test passed$(if ($NoDotnet) { ' (-NoDotnet: nothing was built)' })"
