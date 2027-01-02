#!/usr/bin/env pwsh
# Self-test of project detection: which solution a C# game builds and tests with (Find-Solution), and the GoDotTest
# scene, and the project file walk (Find-ProjectFiles: order, pruned folders, case). Copies of the C# example's solution in temporary folders, with and without git; runs without Godot or .NET.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
foreach ($lib in 'Common', 'Detect', 'Setup', 'Localization', 'Architecture', 'Report', 'Runners') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
$failures = @()
$dir = Join-Path ([System.IO.Path]::GetTempPath()) "detect-$PID"
$hasGit = [bool](Get-Command git -ErrorAction SilentlyContinue)

# A folder with the C# example's solution and the game's .csproj at their real places.
function New-ExampleCopy([string]$Name, [switch]$Git) {
    $copy = Join-Path $dir $Name
    New-Item -ItemType Directory -Force -Path (Join-Path $copy 'game') | Out-Null
    Copy-Item -LiteralPath (Join-Path $root 'examples/csharp/Example.sln') -Destination $copy
    Copy-Item -LiteralPath (Join-Path $root 'examples/csharp/game/Example.csproj') -Destination (Join-Path $copy 'game')
    if ($Git) { git init -q $copy 2>&1 | Out-Null }
    return $copy
}
function Get-Leaf([string]$Path) { if ($Path) { return Split-Path -Leaf $Path } return '' }

try {
    # Outside any git repository the search still climbs from game/ to the solution beside it: stopping at the
    # project folder built game/Example.csproj alone and ran a fraction of the tests, green.
    $copy = New-ExampleCopy 'nogit'
    $found = Get-Leaf (Find-Solution (Join-Path $copy 'game'))
    if ($found -ne 'Example.sln') { $failures += "outside git: expected Example.sln, got '$found'" }

    if ($hasGit) {
        $copy = New-ExampleCopy 'git' -Git
        $found = Get-Leaf (Find-Solution (Join-Path $copy 'game'))
        if ($found -ne 'Example.sln') { $failures += "in a git repository: expected Example.sln, got '$found'" }
    }

    # A solution that lists another project whose name ends the same (tools\OtherGame\OtherGame.csproj ends in
    # Game.csproj) is not the game's, with or without git.
    foreach ($git in @($false, $true)) {
        if ($git -and -not $hasGit) { continue }
        $copy = Join-Path $dir "tools-$git"
        New-Item -ItemType Directory -Force -Path (Join-Path $copy 'game') | Out-Null
        Set-Content -LiteralPath (Join-Path $copy 'game/Game.csproj') -Value '<Project Sdk="Godot.NET.Sdk/4.7.2"></Project>'
        Set-Content -LiteralPath (Join-Path $copy 'Tools.sln') -Value @'
Project("{FAE04EC0-301F-11D3-BF4B-00C04F79EFBC}") = "OtherGame", "tools\OtherGame\OtherGame.csproj", "{6D3E5A40-6C1B-4A56-9C2B-0F3A1B2C4D5E}"
EndProject
'@
        if ($git) { git init -q $copy 2>&1 | Out-Null }
        $found = Get-Leaf (Find-Solution (Join-Path $copy 'game'))
        if ($found -ne 'Game.csproj') { $failures += "an unrelated Tools.sln (git: $git) should be skipped, got '$found'" }

        # An empty solution is skipped rather than failing detection for every command.
        New-Item -ItemType File -Path (Join-Path $copy 'Empty.sln') | Out-Null
        try {
            $found = Get-Leaf (Find-Solution (Join-Path $copy 'game'))
            if ($found -ne 'Game.csproj') { $failures += "an empty .sln (git: $git) should be skipped, got '$found'" }
        } catch { $failures += "an empty .sln (git: $git) broke detection: $_" }

        # A .slnx that lists the project (forward slashes) is the solution.
        Set-Content -LiteralPath (Join-Path $copy 'Game.slnx') -Value '<Solution><Project Path="game/Game.csproj" /></Solution>'
        $found = Get-Leaf (Find-Solution (Join-Path $copy 'game'))
        if ($found -ne 'Game.slnx') { $failures += "a .slnx listing the project (git: $git) should be chosen, got '$found'" }
    }

    # GoDotTest's scene is found past an empty .tscn, which used to throw.
    $game = Join-Path $dir 'godottest'
    New-Item -ItemType Directory -Force -Path (Join-Path $game 'test') | Out-Null
    Set-Content -LiteralPath (Join-Path $game 'project.godot') -Value 'config_version=5'
    Set-Content -LiteralPath (Join-Path $game 'test/Tests.cs') -Value 'public partial class Tests : Node { public override void _Ready() => GoTest.RunTests(null, this, null); }'
    New-Item -ItemType File -Path (Join-Path $game 'a_empty.tscn') | Out-Null
    Set-Content -LiteralPath (Join-Path $game 'test/Tests.tscn') -Value '[ext_resource type="Script" path="res://test/Tests.cs" id="1"]'
    try {
        $scene = Find-GoDotTestScene $game
        if ($scene -ne 'res://test/Tests.tscn') { $failures += "GoDotTest scene: expected res://test/Tests.tscn, got '$scene'" }
    } catch { $failures += "an empty .tscn broke the GoDotTest scene search: $_" }

    # A solution above the repository's root is not the game's: the search stops at the git root.
    if ($hasGit) {
        $repo = Join-Path $dir 'above-root/repo'
        New-Item -ItemType Directory -Force -Path (Join-Path $repo 'game') | Out-Null
        Set-Content -LiteralPath (Join-Path $repo 'game/Game.csproj') -Value '<Project Sdk="Godot.NET.Sdk/4.7.2"></Project>'
        Set-Content -LiteralPath (Join-Path $dir 'above-root/Outer.sln') -Value '"Game", "repo\game\Game.csproj", "{6D3E5A40-6C1B-4A56-9C2B-0F3A1B2C4D5E}"'
        git init -q $repo 2>&1 | Out-Null
        $found = Get-Leaf (Find-Solution (Join-Path $repo 'game'))
        if ($found -ne 'Game.csproj') { $failures += "a solution above the git root should not be picked, got '$found'" }
    }
    # Two solutions that list the project: the first by name wins.
    $two = Join-Path $dir 'two-solutions'
    New-Item -ItemType Directory -Force -Path (Join-Path $two 'game') | Out-Null
    Set-Content -LiteralPath (Join-Path $two 'game/Game.csproj') -Value '<Project Sdk="Godot.NET.Sdk/4.7.2"></Project>'
    foreach ($name in 'B.sln', 'A.sln') { Set-Content -LiteralPath (Join-Path $two $name) -Value '"Game", "game\Game.csproj", "{6D3E5A40-6C1B-4A56-9C2B-0F3A1B2C4D5E}"' }
    $found = Get-Leaf (Find-Solution (Join-Path $two 'game'))
    if ($found -ne 'A.sln') { $failures += "of two solutions the first by name should win, got '$found'" }

    # -Project naming a repository whose project.godot is in a subfolder finds the shallowest one, like running from that folder.
    $repo = Join-Path $dir 'repo'
    New-Item -ItemType Directory -Force -Path (Join-Path $repo 'Template/addons') | Out-Null
    Set-Content -LiteralPath (Join-Path $repo 'Template/project.godot') "config_version=5`n"
    Set-Content -LiteralPath (Join-Path $repo 'Template/addons/project.godot') "config_version=5`n"
    $info = Get-ProjectInfo -Project $repo -Solution '' -GodotVersion '' -Runners @()
    if ((Split-Path -Leaf $info.ProjectDir) -ne 'Template') { $failures += "-Project at a repository root should find Template/, got '$($info.ProjectDir)'" }
    # -Runners content: what detection selects, without the game's own tests, and only on its own.
    $gutDir = Join-Path $repo 'Template/test'
    New-Item -ItemType Directory -Force -Path $gutDir | Out-Null
    Set-Content -LiteralPath (Join-Path $gutDir 'test_a.gd') "extends GutTest`nfunc test_a():`n`tpass`n"
    $all = Get-ProjectInfo -Project $repo -Solution '' -GodotVersion '' -Runners @()
    $content = Get-ProjectInfo -Project $repo -Solution '' -GodotVersion '' -Runners @('content')
    if ($all.Runners -notcontains 'gut') { $failures += "a GUT test file should select gut, got '$($all.Runners -join ',')'" }
    $expected = @($all.Runners | Where-Object { $_ -notin 'dotnet', 'gdunit4', 'godottest', 'gut' }) -join ','
    if (($content.Runners -join ',') -ne $expected -or -not $content.ContentRun -or $all.ContentRun) {
        $failures += "-Runners content should select '$expected' and mark ContentRun, got '$($content.Runners -join ',')' ($($content.ContentRun))"
    }
    $script:CatchStops = $true
    try { $null = Get-ProjectInfo -Project $repo -Solution '' -GodotVersion '' -Runners @('content,gut'); $failures += '-Runners content,gut should be refused' }
    catch { if ($_.Exception.Data['HyperdotCode'] -ne 'invalid-arguments') { $failures += "-Runners content,gut: wrong error: $_" } }
    finally { $script:CatchStops = $false }
    Remove-Item -LiteralPath $gutDir -Recurse -Force
    # Without tests of its own nothing is left out: a content run is a full run, and is not marked as content.
    $plain = Get-ProjectInfo -Project $repo -Solution '' -GodotVersion '' -Runners @('content')
    if ($plain.ContentRun) { $failures += "-Runners content on a game without tests should not be marked as a content run ($($plain.Runners -join ','))" }
    $light = Get-ProjectInfo -Project $repo -Solution '' -GodotVersion '' -Runners @() -SkipRunners
    if (@($light.Runners).Count -ne 0 -or $light.GoDotTestScene) { $failures += "-SkipRunners should leave runners and the GoDotTest scene out, got '$($light.Runners -join ',')'" }
    $none = Join-Path $dir 'empty-repo'
    New-Item -ItemType Directory -Force -Path $none | Out-Null
    $out = & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') detect -Json -Project $none 2>$null
    $detected = ($out -join "`n") | ConvertFrom-Json
    if ($detected.ok) { $failures += '-Project at a folder with no project.godot below it should still fail' }

    # Without -Project the shallowest project.godot is used: several at one depth stop with a message naming them all
    # and -Project, never the first by name (#721); one below the current folder is used and the notice says so.
    $amb = Join-Path $dir 'ambiguous'
    foreach ($g in 'alpha', 'beta') {
        New-Item -ItemType Directory -Force -Path (Join-Path $amb $g) | Out-Null
        Set-Content -LiteralPath (Join-Path $amb "$g/project.godot") "config_version=5`n"
    }
    $script:CatchStops = $true
    try {
        $null = Find-GodotProject $amb
        $failures += 'two games at one depth should stop, not pick the first by name'
    } catch {
        $message = $_.Exception.Message
        if ($message -notmatch 'alpha' -or $message -notmatch 'beta' -or $message -notmatch '-Project') {
            $failures += "the ambiguous message should name both games and -Project: $message"
        }
    } finally { $script:CatchStops = $false }
    # One game below the folder is used, and the notice names it (the run used to be silent about the wrong folder).
    $one = Join-Path $dir 'one-game'
    New-Item -ItemType Directory -Force -Path (Join-Path $one 'game') | Out-Null
    Set-Content -LiteralPath (Join-Path $one 'game/project.godot') "config_version=5`n"
    $cwd = $PWD.Path
    Set-Location $one
    try {
        $logged = @()
        $foundDir = ''
        foreach ($item in @(& { Find-GodotProject } 6>&1)) {
            if ($item -is [string]) { $foundDir = $item } else { $logged += "$item" }
        }
        if ((Split-Path -Leaf "$foundDir") -ne 'game') { $failures += "without -Project the shallowest project.godot should be found, got '$foundDir'" }
        if (@($logged | Where-Object { $_ -match 'using the one in' }).Count -lt 1) {
            $failures += "the notice should say which project.godot is used: $($logged -join ' / ')"
        }
    } finally { Set-Location $cwd }

    # The project file walk (Find-ProjectFiles): each folder's files by name (not by case), then its subfolders, breadth first. Folders that are never the
    # game's own are skipped: addons, bin, obj, test-results, node_modules, gdunit4_testadapter*, one with a .gdignore, and every dot folder (.git, .godot,
    # .claude, whose worktrees are whole copies of the game: they once showed up as the game's own architecture warnings). The filter ignores case and a
    # name with brackets is a name, not a wildcard.
    $walk = Join-Path $dir 'walk'
    foreach ($rel in 'a.cs', 'B.cs', 'c.cs', 'sub/y.cs', 'sub/X.cs', 'sub/deep/d.cs', 'Zed/z.cs', '[odd]/e.cs', 'Notes.TXT', 'addons/x/skip.cs', 'bin/skip.cs', 'obj/skip.cs', 'test-results/skip.cs',
        'node_modules/skip.cs', 'gdunit4_testadapter_x/skip.cs', 'ignored/skip.cs', '.claude/worktrees/w/Scripts/Bad.cs', '.godot/skip.cs', '.git/skip.cs') {
        $file = Join-Path $walk $rel
        [System.IO.Directory]::CreateDirectory((Split-Path $file)) | Out-Null
        [System.IO.File]::WriteAllText($file, '')
    }
    [System.IO.File]::WriteAllText((Join-Path $walk 'ignored/.gdignore'), '')
    $seen = @(Find-ProjectFiles -Root $walk -Filter '*.cs' | ForEach-Object { [System.IO.Path]::GetRelativePath($walk, $_.FullName) -replace '\\', '/' })
    $kept = @($seen | Where-Object { $_ -notlike '`[odd`]/*' })
    $expected = 'a.cs', 'B.cs', 'c.cs', 'sub/X.cs', 'sub/y.cs', 'Zed/z.cs', 'sub/deep/d.cs'
    # root files, then each subfolder in turn (sub, Zed: by name, not by case), then the next level; [odd] sorts among them by the culture's rules
    if (($kept -join ',') -ne ($expected -join ',')) { $failures += "the file walk should give '$($expected -join ', ')', got '$($kept -join ', ')'" }
    if ('[odd]/e.cs' -notin $seen) { $failures += "a folder named [odd] is a folder, not a wildcard: $($seen -join ', ')" }
    if (@($seen | Where-Object { $_ -match 'skip|Bad' }).Count -ne 0) { $failures += "the file walk should skip pruned, .gdignore and dot folders, got '$($seen -join ', ')'" }
    $txt = @(Find-ProjectFiles -Root $walk -Filter '*.txt' | ForEach-Object Name)
    if (($txt -join ',') -ne 'Notes.TXT') { $failures += "the filter ignores case: *.txt should find Notes.TXT, got '$($txt -join ', ')'" }
    $all = @(Find-ProjectFiles -Root $walk -Filter '*' | ForEach-Object Name)
    if ('Notes.TXT' -notin $all -or 'Bad.cs' -in $all) { $failures += "* should list every kept file and none of the skipped: $($all -join ', ')" }

    # The Godot a project without a Godot.NET.Sdk pin was saved with: the kit's own for its minor, the table's patch for an
    # older one, a newer minor's first release, and nothing for a minor older than the table (no GUT for it: the default).
    $kitMinor = ($script:KitGodotVersion -split '\.')[0..1] -join '.'
    $features = { param($v) "config_version=5`n[application]`nconfig/features=PackedStringArray(`"$v`", `"Forward Plus`")`n" }
    $oldest = @($script:GodotPatchByMinor.Keys | Sort-Object { [version]$_ })[0]
    $cases = [ordered]@{ $kitMinor = $script:KitGodotVersion; '4.7' = '4.7.2'; '4.6' = '4.6.3'; '4.4' = '4.4.1'; '4.10' = ''; '4.3' = '' }
    foreach ($case in $cases.GetEnumerator()) {
        $got = Get-GodotVersionFromFeatures (& $features $case.Key) $script:KitGodotVersion
        if ($got -ne $case.Value) { $failures += "config/features `"$($case.Key)`" should give '$($case.Value)', got '$got'" }
    }
    if ($oldest -ne '4.4') { $failures += "the table's oldest minor should be 4.4, the oldest the kit has a GUT for: $oldest" }
    if ((Get-GodotVersionFromFeatures "config_version=5`n" '4.8.0') -ne '') { $failures += 'a project.godot without config/features should give nothing' }

    # A minor the table does not hold (older, or newer than the kit's) still falls back to the kit's Godot, and says so (#537):
    # Get-ProjectInfo's GodotFallback, detect's godotFallback and one from every command that sets Godot up.
    $saved = @{}
    foreach ($name in 'GODOT_BIN', 'GODOT_VERSION', 'HYPERDOT_INSTALLED', 'EVAL_GODOT_BIN', 'GODOT_TOOLS_DIR', 'GITHUB_ENV', 'GITHUB_OUTPUT') {
        $saved[$name] = [Environment]::GetEnvironmentVariable($name)
        [Environment]::SetEnvironmentVariable($name, $null)
    }
    try {
        $kit = ConvertTo-GodotVersion $script:KitGodotVersion
        $game = Join-Path $dir 'fallback'
        New-Item -ItemType Directory -Force -Path $game | Out-Null
        $gameGodot = Join-Path $game 'project.godot'
        $read = { param([string]$Asked = '') Get-ProjectInfo -Project $game -Solution '' -GodotVersion $Asked -Runners @() -SkipRunners }
        $range = "$oldest to $kitMinor"
        foreach ($minor in '4.3', '4.2', '4.99') {
            Set-Content -LiteralPath $gameGodot (& $features $minor)
            $info = & $read
            if ($info.GodotVersion -ne $kit) { $failures += "a game saved by $minor should fall back to ${kit}: $($info.GodotVersion)" }
            $fallback = $info.GodotFallback
            if (-not $fallback -or $fallback.project -ne $minor -or $fallback.used -ne $kit) { $failures += "a game saved by $minor should report the fallback: $($fallback | ConvertTo-Json -Compress -Depth 5)"; continue }
            foreach ($part in "Godot $minor", "Godot $kit", $range, '-GodotVersion') {
                if (-not $fallback.warning.Contains($part)) { $failures += "the warning for $minor should have '$part': $($fallback.warning)" }
            }
        }
        # Nothing to say: a version the user chose, a minor the kit covers, and a project that names none.
        if ((& $read '4.3').GodotFallback) { $failures += '-GodotVersion is a choice: no fallback to report' }
        $env:GODOT_VERSION = '4.6.3'
        if ((& $read).GodotFallback) { $failures += 'GODOT_VERSION is a choice: no fallback to report' }
        $env:GODOT_VERSION = $null
        foreach ($minor in $kitMinor, $oldest) {
            Set-Content -LiteralPath $gameGodot (& $features $minor)
            if ((& $read).GodotFallback) { $failures += "a game saved by $minor is covered: no fallback to report" }
        }
        Set-Content -LiteralPath $gameGodot "config_version=5`n"
        if ((& $read).GodotFallback) { $failures += 'a project.godot that names no version has no fallback to report' }
        # A C# game's Godot.NET.Sdk decides, whatever minor config/features names.
        Set-Content -LiteralPath $gameGodot (& $features '4.99')
        Set-Content -LiteralPath (Join-Path $game 'Game.csproj') '<Project Sdk="Godot.NET.Sdk/4.3.0" />'
        $info = & $read
        if ($info.GodotVersion -ne '4.3' -or $info.GodotFallback) { $failures += "Godot.NET.Sdk/4.3.0 should win over config/features, with no fallback: $($info.GodotVersion)" }
        Remove-Item -LiteralPath (Join-Path $game 'Game.csproj')

        $run = {
            param([string[]]$Arguments)
            $out = & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') @Arguments -Project $game 2>&1
            [pscustomobject]@{ Text = @($out | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] }) -join "`n"
                Out = @($out | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }) -join "`n" }
        }
        Set-Content -LiteralPath $gameGodot (& $features '4.3')
        $r = & $run 'detect', '-Json'
        $json = $r.Out | ConvertFrom-Json -AsHashtable
        if (-not $json['ok'] -or -not $json['godotFallback'] -or $json['godotFallback'].project -ne '4.3' -or $json['godotFallback'].used -ne $kit) { $failures += "detect -Json should report the fallback: $($r.Out)" }
        if ($r.Text -notmatch 'WARNING: .*Godot 4\.3') { $failures += "detect should log the fallback: $($r.Text)" }
        # On GitHub the action passes detect's version on to the other commands, so detect makes the annotation.
        $r = & $run 'detect', '-GitHubOutput'
        if ($r.Out -notmatch '(?m)^::warning title=Godot version::.*Godot 4\.3') { $failures += "detect -GitHubOutput should annotate the run: $($r.Out)" }
        # A Godot of the user's own is a choice; one the kit installed (HYPERDOT_INSTALLED) is not.
        $env:GODOT_BIN = Join-Path $dir 'my-godot'
        $json = (& $run 'detect', '-Json').Out | ConvertFrom-Json -AsHashtable
        if ($json.Contains('godotFallback')) { $failures += "GODOT_BIN is a choice: detect should not warn: $($json['godotFallback'].warning)" }
        $env:HYPERDOT_INSTALLED = '1'
        $json = (& $run 'detect', '-Json').Out | ConvertFrom-Json -AsHashtable
        if (-not $json['godotFallback']) { $failures += "a GODOT_BIN the kit installed is no choice: detect should warn" }
        # setup stands for every command that runs Godot: they share the step. A stand-in that prints its version is "installed".
        if (-not $IsWindows) {
            $env:GODOT_BIN = $null; $env:HYPERDOT_INSTALLED = $null
            $env:GODOT_TOOLS_DIR = Join-Path $dir 'tools'
            $bin = (Get-GodotPaths $kit 'stable' $false).Bin
            New-Item -ItemType Directory -Force -Path (Split-Path $bin) | Out-Null
            Set-Content -LiteralPath $bin "#!/bin/sh`necho '$kit.stable.official.abcdef123'"
            chmod +x $bin
            $results = Join-Path $dir 'fallback-results'
            $r = & $run 'setup', '-Json', '-Results', $results
            $json = $r.Out | ConvertFrom-Json -AsHashtable
            if (-not $json['ok'] -or -not $json['godotFallback'] -or $json['godotFallback'].project -ne '4.3') { $failures += "setup -Json should report the fallback: $($r.Out)" }
            if ($r.Text -notmatch 'WARNING: .*Godot 4\.3') { $failures += "setup should log the fallback: $($r.Text)" }
            $env:GODOT_BIN = $bin
            $json = (& $run 'setup', '-Json', '-Results', $results).Out | ConvertFrom-Json -AsHashtable
            if (-not $json['ok'] -or $json.Contains('godotFallback')) { $failures += 'setup with a GODOT_BIN of your own should not warn' }
        }
    } finally {
        foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
    }
    # The documented range is the table's, with no minor missing inside it.
    $first, $last = @($oldest, $kitMinor | ForEach-Object { [int]($_ -split '\.')[1] })
    foreach ($n in $first..$last) { if ("4.$n" -ne $kitMinor -and -not $script:GodotPatchByMinor.ContainsKey("4.$n")) { $failures += "4.$n is inside the documented range but not in the table" } }
    foreach ($doc in 'README.md', 'docs/reference.md') {
        if (-not (Get-Content -LiteralPath (Join-Path $root $doc) -Raw).Contains("Godot $oldest to $kitMinor")) { $failures += "$doc should give the supported range, 'Godot $oldest to $kitMinor'" }
    }

    # The .NET SDKs a C# project needs: its Godot's, then the newest of its csprojs' when newer (the game folder's and those
    # the solution lists, Android conditions included, comments not).
    $net = New-ExampleCopy 'dotnet'
    $gameCsproj = Join-Path $net 'game/Example.csproj'
    $sln = Join-Path $net 'Example.sln'
    $channels = @(Get-DotnetChannels (Join-Path $net 'game') $sln '4.8')
    if (($channels -join ',') -ne '10.0') { $failures += "a 4.8 game on net10.0 needs .NET 10 only: $($channels -join ',')" }
    New-Item -ItemType Directory -Force -Path (Join-Path $net 'src/Example.Core') | Out-Null
    Set-Content -LiteralPath (Join-Path $net 'src/Example.Core/Example.Core.csproj') '<Project Sdk="Microsoft.NET.Sdk"><PropertyGroup><TargetFramework>net11.0</TargetFramework></PropertyGroup></Project>'
    $listed = (Get-Content -LiteralPath $sln -Raw) -match 'src[\\/]Example\.Core[\\/]Example\.Core\.csproj'
    $channels = @(Get-DotnetChannels (Join-Path $net 'game') $sln '4.8')
    if ($listed -and ($channels -join ',') -ne '10.0,11.0') { $failures += "a project the solution lists on net11.0 adds .NET 11 to Godot's .NET 10: $($channels -join ',')" }
    if (-not $listed) { $failures += 'the example solution no longer lists src/Example.Core/Example.Core.csproj; update this test' }
    Set-Content -LiteralPath (Join-Path $net 'unlisted.csproj') '<Project><PropertyGroup><TargetFramework>net12.0</TargetFramework></PropertyGroup></Project>'
    Set-Content -LiteralPath $gameCsproj "<Project Sdk=`"Godot.NET.Sdk/4.7.2`"><PropertyGroup><TargetFramework>net8.0</TargetFramework><TargetFramework Condition=`" '`$(GodotTargetPlatform)' == 'android' `">net9.0</TargetFramework><!-- <TargetFramework>net13.0</TargetFramework> --></PropertyGroup></Project>"
    Remove-Item -LiteralPath (Join-Path $net 'src') -Recurse
    $channels = @(Get-DotnetChannels (Join-Path $net 'game') $sln '4.7.2')
    if (($channels -join ',') -ne '8.0,9.0') { $failures += "a 4.7 game with a net9.0 Android condition needs .NET 8 for Godot and 9 to build, and neither a csproj the solution does not list nor a comment counts: $($channels -join ',')" }
} finally {
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures) {
    foreach ($failure in $failures) { Write-Host "FAIL: $failure" -ForegroundColor Red }
    exit 1
}
Write-Host 'Detection self-test passed.' -ForegroundColor Green
exit 0
