#Requires -Version 7.6
<#
.SYNOPSIS
    Compares the versions the kit pins (Godot, the test-framework packages, GUT, the aseprite-mcp commit and MCP SDK
    that init -McpAseprite writes, the Claude Code CLI and uv the workflows install, and the npx MCP servers init -Mcp writes) with the newest stable releases, and with -Apply rewrites every pin so the kit, its
    examples, skills and docs move together.

.DESCRIPTION
    The examples' csproj files are the source of truth for what is pinned now. Newest versions come from NuGet (Godot.NET.Sdk
    gives the Godot version) and GitHub releases (godotengine/godot-builds must have the build; bitwes/Gut gives the GUT
    release for that Godot minor). aseprite-mcp has no releases: its pin is the newest commit on its default branch (git
    ls-remote, no API), and the MCP SDK (the mcp package on PyPI) moves within its pinned major only, because SDK 2.x
    renamed the FastMCP class the server imports (docs/mcp.md); a newer major is reported in notes. The weekly canary
    workflow tries each update (aseprite-mcp's by starting the server through uvx) and proposes the ones that pass.
    The .NET follows Godot: a new Godot whose GodotSharp .nuspec targets a newer netN.0 is a dotnet update, applied only with it
    (the Godot-to-.NET table in lib/Common.ps1, every example and fixture on the old target framework, the pins naming it).
    -LatestFile replaces the lookups with a JSON file (name -> version), for tests and offline runs.
    A package whose newest stable release depends on a newer version of another pinned package than that package's newest
    stable (gdUnit4.test.adapter 3.2.0 wants a pre-release gdUnit4.api) is not proposed: it cannot restore with the pins as
    they are, and a note says what it waits for. -DependencyFile gives those dependencies as JSON (package -> version ->
    dependency -> lowest version) in place of NuGet's .nuspec files.

.EXAMPLE
    pwsh ci/godot/tools/Update-Versions.ps1 -Json                    # what is out of date
.EXAMPLE
    pwsh ci/godot/tools/Update-Versions.ps1 -Apply -Only godot,gut   # rewrite the Godot and GUT pins
#>
[CmdletBinding()]
param(
    [string]$Root = (Join-Path $PSScriptRoot '../../..'),
    [switch]$Apply,
    # Update names to apply (godot, dotnet, gut, or a NuGet package id). Default: every update found.
    [string[]]$Only,
    [string]$LatestFile,
    [string]$DependencyFile,
    [switch]$Json
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 3.0
$Root = (Resolve-Path -LiteralPath $Root).Path
$Only = @($Only | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })

function Read-Text([string]$Relative) { Get-Content -LiteralPath (Join-Path $Root $Relative) -Raw }
function Write-Text([string]$Relative, [string]$Text) { Set-Content -LiteralPath (Join-Path $Root $Relative) -Value $Text -NoNewline -Encoding utf8 }

# --- What is pinned now ------------------------------------------------------------------------------------------
$csprojs = @(Get-ChildItem -LiteralPath (Join-Path $Root 'examples') -Recurse -File -Filter '*.csproj' |
    ForEach-Object { [System.IO.Path]::GetRelativePath($Root, $_.FullName) -replace '\\', '/' })
$current = [ordered]@{}
$current['godot'] = [regex]::Match((Read-Text 'examples/csharp/game/Example.csproj'), 'Godot\.NET\.Sdk/(?<v>[\d.]+)').Groups['v'].Value
foreach ($file in $csprojs) {
    foreach ($m in [regex]::Matches((Read-Text $file), '<PackageReference Include="(?<n>[^"]+)" Version="(?<v>[^"]+)"')) {
        $current[$m.Groups['n'].Value] = $m.Groups['v'].Value
    }
}
$minor = { param($v) ($v -split '\.')[0..1] -join '.' }
# The .NET the kit's Godot needs: the examples' target framework (net10.0 is 10.0). A new Godot can need a newer one.
$current['dotnet'] = [regex]::Match((Read-Text 'examples/csharp/game/Example.csproj'), '<TargetFramework>net(?<v>\d+\.\d+)</TargetFramework>').Groups['v'].Value
if (-not $current['dotnet']) { throw 'Update-Versions: no unconditioned <TargetFramework>netN.0</TargetFramework> found in examples/csharp/game/Example.csproj' }
$gutLine = [regex]::Match((Read-Text 'ci/godot/lib/Setup.ps1'), "'\^4\\\.(?<m>\d+)' \{ '(?<t>v[\d.]+)' \}")
$current['gut'] = $gutLine.Groups['t'].Value
# init -McpAseprite's pins (lib/Init.ps1): a git commit of aseprite-mcp and the MCP SDK it runs with.
$initText = Read-Text 'ci/godot/lib/Init.ps1'
$current['aseprite-mcp'] = [regex]::Match($initText, 'github\.com/diivi/aseprite-mcp@(?<c>[0-9a-f]{40})').Groups['c'].Value
$current['mcp'] = [regex]::Match($initText, "'mcp\[cli\]==(?<v>[\d.]+)'").Groups['v'].Value
foreach ($pin in 'aseprite-mcp', 'mcp') { if (-not $current[$pin]) { throw "Update-Versions: no $pin pin found in ci/godot/lib/Init.ps1; update the pattern in Update-Versions.ps1" } }
# Tools installed or started by version: the workflows' CLI and uv (jobs that hold a token) and the two npx MCP servers init writes. Pinned, so a new release of one cannot reach those jobs unread.
# Each is read from one file, rewritten in all its files, and looked up with its own scriptblock.
$toolPins = @(
    @{ Name = 'claude-code'; Read = '.github/workflows/evals.yml'; Pattern = 'npm install -g @anthropic-ai/claude-code@(?<v>[\d.]+)'
       Files = @('.github/workflows/evals.yml', '.github/workflows/token-benchmark.yml'); Edit = '@anthropic-ai/claude-code@{v}'
       Latest = { (Get-Json 'https://registry.npmjs.org/@anthropic-ai/claude-code/latest').version } }
    @{ Name = 'godot-mcp'; Read = 'ci/godot/lib/Init.ps1'; Pattern = '@satelliteoflove/godot-mcp@(?<v>[\d.]+)'
       Files = @('ci/godot/lib/Init.ps1', 'docs/mcp.md'); Edit = '@satelliteoflove/godot-mcp@{v}'
       Latest = { (Get-Json 'https://registry.npmjs.org/@satelliteoflove/godot-mcp/latest').version } }
    @{ Name = 'minimal-godot-mcp'; Read = 'ci/godot/lib/Init.ps1'; Pattern = '@ryanmazzolini/minimal-godot-mcp@(?<v>[\d.]+)'
       Files = @('ci/godot/lib/Init.ps1', 'docs/mcp.md'); Edit = '@ryanmazzolini/minimal-godot-mcp@{v}'
       Latest = { (Get-Json 'https://registry.npmjs.org/@ryanmazzolini/minimal-godot-mcp/latest').version } }
    @{ Name = 'uv'; Read = '.github/workflows/canary.yml'; Pattern = 'pipx install uv==(?<v>[\d.]+)'
       Files = @('.github/workflows/canary.yml'); Edit = 'uv=={v}'
       Latest = { (Get-Json 'https://pypi.org/pypi/uv/json').info.version } }
)
foreach ($pin in $toolPins) {
    $current[$pin.Name] = [regex]::Match((Read-Text $pin.Read), $pin.Pattern).Groups['v'].Value
    if (-not $current[$pin.Name]) { throw "Update-Versions: no pinned $($pin.Name) found in $($pin.Read); update the pattern in Update-Versions.ps1" }
}
# Pins that are not NuGet packages.
$nonNuGet = @('godot', 'gut', 'aseprite-mcp', 'mcp', 'dotnet') + @($toolPins | ForEach-Object { $_.Name })

# --- What is newest ----------------------------------------------------------------------------------------------
function Get-Json([string]$Url) {
    $headers = @{ 'User-Agent' = 'hyperdot' }
    if ($env:GITHUB_TOKEN -and $Url -like 'https://api.github.com/*') { $headers['Authorization'] = "Bearer $env:GITHUB_TOKEN" }
    Invoke-RestMethod -Uri $Url -Headers $headers
}
function Get-NuGetLatest([string]$Id) {
    $versions = @((Get-Json "https://api.nuget.org/v3-flatcontainer/$($Id.ToLowerInvariant())/index.json").versions | Where-Object { $_ -notmatch '-' })
    return @($versions | Sort-Object { [version]($_ -replace '^(\d+(\.\d+){0,3}).*$', '$1') })[-1]
}
# What a NuGet package's version needs of other packages: dependency id -> the lowest version it names. From the .nuspec
# on NuGet, or from -DependencyFile (package -> version -> dependency -> lowest version) for tests and offline runs.
function Get-NuGetNeeds([string]$Id, [string]$Version) {
    $needs = @{}
    if ($DependencyFile) {
        $table = Get-Content -LiteralPath $DependencyFile -Raw | ConvertFrom-Json -AsHashtable
        if ($table.Contains($Id) -and $table[$Id].Contains($Version)) { foreach ($dep in $table[$Id][$Version].Keys) { $needs[$dep] = [string]$table[$Id][$Version][$dep] } }
        return $needs
    }
    $lower = $Id.ToLowerInvariant()
    $spec = (Invoke-WebRequest -Uri "https://api.nuget.org/v3-flatcontainer/$lower/$Version/$lower.nuspec" -Headers @{ 'User-Agent' = 'hyperdot-update-versions' }).Content
    foreach ($m in [regex]::Matches($spec, '<dependency\s+id="(?<id>[^"]+)"\s+version="(?<v>[^"]+)"')) {
        $first = [regex]::Match($m.Groups['v'].Value, '\d+(\.\d+){1,3}(-[0-9A-Za-z.]+)?')
        if ($first.Success) { $needs[$m.Groups['id'].Value] = $first.Value }
    }
    return $needs
}
# The .NET a Godot's C# needs: the lowest target framework in GodotSharp's .nuspec (net10.0 for 4.8.0, net8.0 for 4.7.x;
# each names one), as 10.0. A game must target at least that.
function Get-GodotDotnet([string]$GodotVersion) {
    $spec = (Invoke-WebRequest -Uri "https://api.nuget.org/v3-flatcontainer/godotsharp/$GodotVersion/godotsharp.nuspec" -Headers @{ 'User-Agent' = 'hyperdot-update-versions' }).Content
    $found = @([regex]::Matches($spec, 'targetFramework="net(?<v>\d+\.\d+)"') | ForEach-Object { [version]$_.Groups['v'].Value } | Sort-Object)
    if ($found.Count -eq 0) { throw "GodotSharp $GodotVersion's .nuspec names no netN.0 target framework" }
    return $found[0].ToString()
}

# Whether version $Want (a lower bound, maybe a pre-release) is above $Have: the numbers decide; 5.1.0-rc6 is above 5.0.0 and
# is met by 5.1.0, and a pre-release of the number we have does not count as above it.
function Test-VersionAbove([string]$Want, [string]$Have) {
    $number = { param($v) [version]([regex]::Match($v, '^\d+(\.\d+){0,3}').Value -replace '^(\d+)$', '$1.0') }
    return (& $number $Want) -gt (& $number $Have)
}
function Test-GodotBuild([string]$Version) {
    $tag = ($Version -replace '^(\d+\.\d+)\.0$', '$1') + '-stable'
    try { [void](Get-Json "https://api.github.com/repos/godotengine/godot-builds/releases/tags/$tag"); return $true }
    catch { $notes.Add("No Godot build found for $tag (or GitHub could not be read): $($_.Exception.Message)"); return $false }
}
function Get-GutFor([string]$GodotMinor) {
    $gutMinor = ($GodotMinor -split '\.')[1]
    $tags = @((Get-Json 'https://api.github.com/repos/bitwes/Gut/releases?per_page=50') | Where-Object { -not $_.prerelease } |
        ForEach-Object tag_name | Where-Object { $_ -match "^v9\.$gutMinor\.\d+$" })
    if ($tags.Count -eq 0) { return $null }
    return @($tags | Sort-Object { [version]$_.TrimStart('v') })[-1]
}
# aseprite-mcp has no releases or tags: the newest commit on its default branch, read with git (no API, no token).
function Get-AsepriteMcpHead {
    $line = @(& git ls-remote https://github.com/diivi/aseprite-mcp HEAD 2>$null) | Select-Object -First 1
    if ($LASTEXITCODE -or -not $line -or $line -notmatch '^(?<c>[0-9a-f]{40})\s') { throw "git ls-remote of diivi/aseprite-mcp failed ($LASTEXITCODE)" }
    return $Matches.c
}
# The newest stable mcp release on PyPI within the pinned major; a newer major is a note, not an update.
function Get-McpSdkLatest([string]$Current) {
    $releases = (Get-Json 'https://pypi.org/pypi/mcp/json').releases
    $stable = @($releases.PSObject.Properties | Where-Object { $_.Name -match '\A[0-9]+\.[0-9]+\.[0-9]+\z' -and @($_.Value | Where-Object { -not $_.yanked }).Count -gt 0 } |
        ForEach-Object Name | Sort-Object { [version]$_ })
    $major = [int]($Current -split '\.')[0]
    $newer = @($stable | Where-Object { [int]($_ -split '\.')[0] -gt $major })
    if ($newer) { $notes.Add("MCP SDK $($newer[-1]) is out; aseprite-mcp stays on $major.x until it imports SDK 2's renamed FastMCP (docs/mcp.md)") }
    $same = @($stable | Where-Object { [int]($_ -split '\.')[0] -eq $major })
    return $(if ($same) { $same[-1] } else { $Current })
}

$latest = [ordered]@{}
# Lookups that failed; reported in the result rather than as warnings, which would land on stdout in a child process.
$notes = [System.Collections.Generic.List[string]]::new()
if ($LatestFile) {
    $fromFile = Get-Content -LiteralPath $LatestFile -Raw | ConvertFrom-Json -AsHashtable
    foreach ($name in $current.Keys) { $latest[$name] = $fromFile.Contains($name) ? $fromFile[$name] : $current[$name] }
} else {
    $sdk = Get-NuGetLatest 'Godot.NET.Sdk'
    $latest['godot'] = if ($sdk -ne $current['godot'] -and (Test-GodotBuild $sdk)) { $sdk } else { $current['godot'] }
    foreach ($name in @($current.Keys | Where-Object { $_ -notin $nonNuGet })) { $latest[$name] = Get-NuGetLatest $name }
    $latest['aseprite-mcp'] = try { Get-AsepriteMcpHead } catch { $notes.Add("Could not read aseprite-mcp's newest commit: $($_.Exception.Message)"); $current['aseprite-mcp'] }
    $latest['mcp'] = try { Get-McpSdkLatest $current['mcp'] } catch { $notes.Add("Could not read the MCP SDK's releases on PyPI: $($_.Exception.Message)"); $current['mcp'] }
    foreach ($pin in $toolPins) {
        $latest[$pin.Name] = try {
            $version = [string](& $pin.Latest)
            if ($version -notmatch '\A[0-9]+\.[0-9]+\.[0-9]+\z') { throw "'$version' is not a stable release number" }
            $version
        } catch { $notes.Add("Could not read the newest $($pin.Name): $($_.Exception.Message)"); $current[$pin.Name] }
    }
    $latest['dotnet'] = if ($latest['godot'] -eq $current['godot']) { $current['dotnet'] } else {
        try { Get-GodotDotnet $latest['godot'] } catch { $notes.Add("Could not read the .NET Godot $($latest['godot']) needs: $($_.Exception.Message)"); $current['dotnet'] }
    }
    $gut = try { Get-GutFor (& $minor $latest['godot']) } catch { $notes.Add("Could not read GUT releases: $($_.Exception.Message)"); $null }
    $latest['gut'] = if ($gut) { $gut } else { $current['gut'] }
}

# A package whose newest stable release needs a newer version of a pinned package than that one's newest stable cannot be
# restored with the pins as they are (NU1605): it waits, and a note says for what.
foreach ($name in @($current.Keys | Where-Object { $_ -notin $nonNuGet -and (-not $LatestFile -or $DependencyFile) })) {
    if (-not $latest[$name] -or $latest[$name] -eq $current[$name]) { continue }
    $needs = try { Get-NuGetNeeds $name $latest[$name] } catch { $notes.Add("Could not read what $name $($latest[$name]) depends on: $($_.Exception.Message)"); @{} }
    foreach ($dep in @($needs.Keys | Sort-Object)) {
        $pinned = @($current.Keys | Where-Object { $_ -ieq $dep })
        if (-not $pinned -or -not $latest[$pinned[0]]) { continue }
        if (Test-VersionAbove $needs[$dep] $latest[$pinned[0]]) {
            $notes.Add("$name $($latest[$name]) needs $dep $($needs[$dep]) or newer, and the newest stable $dep is $($latest[$pinned[0]]): not proposed until a stable $dep has it")
            $latest[$name] = $current[$name]
            break
        }
    }
}

$updates = @(foreach ($name in $current.Keys) {
    if ($latest[$name] -and $latest[$name] -ne $current[$name]) { [ordered]@{ name = $name; current = $current[$name]; latest = $latest[$name] } }
})
# A new Godot minor needs a GUT release for it; without one the GDScript example cannot run.
$godotUpdate = @($updates | Where-Object { $_.name -eq 'godot' })
$blocked = @()
if ($godotUpdate -and (& $minor $godotUpdate[0].latest) -ne (& $minor $godotUpdate[0].current) -and -not ($updates | Where-Object { $_.name -eq 'gut' })) {
    $blocked += "Godot $($godotUpdate[0].latest) has no GUT v9.$((($godotUpdate[0].latest) -split '\.')[1]).x release yet"
}

# --- Rewrite the pins --------------------------------------------------------------------------------------------
# Every place a version is a promise, not history: each pattern names the context, so notes such as "seen on 4.7.2" stay.
# {v} is the full version (4.8.0 to 4.9.0); {minor} is the minor (4.8 to 4.9) and moves only when the minor does. A
# pattern uses one or the other, never both.
$godotPins = @(
    @{ File = '.agents/skills/godot-test-loop/SKILL.md'; Pattern = 'Godot\.NET\.Sdk/{v}|verified on Godot {v}' }
    @{ File = 'ci/godot/lib/Detect.ps1'; Pattern = "KitGodotVersion = '{v}'" }
    @{ File = 'ci/godot/hyperdot.ps1'; Pattern = 'else {v}\.' }
    @{ File = '.github/actions/godot/action.yml'; Pattern = 'else {v}\)' }
    @{ File = '.github/workflows/godot.yml'; Pattern = 'else {v}\)' }
    @{ File = 'docs/reference.md'; Pattern = 'else `{v}`' }
    # The range of Godot versions the kit picks by itself: the table in lib/Detect.ps1 and the kit's own minor.
    @{ File = 'docs/reference.md'; Pattern = 'Godot 4\.\d+ to {minor}\b' }
    @{ File = 'README.md'; Pattern = 'Godot 4\.\d+ to {minor}\b' }
    @{ File = '.agents/skills/godot-shaders-vfx/SKILL.md'; Pattern = 'compiles and renders in Godot\s+{v}' }
    @{ File = '.agents/skills/xr/SKILL.md'; Pattern = 'quotes exists in Godot {v}' }
    @{ File = '.agents/skills/typography/godot.md'; Pattern = 'checked against Godot {v}' }
    @{ File = 'docs/godot-pipelines.md'; Pattern = 'work with Godot\s+{v}|verified on Godot {v}' }
    @{ File = 'AGENTS.md'; Pattern = 'Godot {v} mono' }
    @{ File = 'docs/ci-cache.md'; Pattern = 'pins Godot {v} mono' }
    @{ File = 'ci/godot/templates/AGENTS.md'; Pattern = 'Godot {v} game' }
    @{ File = 'README.md'; Pattern = 'Verified on Godot {v}|pass on Godot {v}|badge/Godot-{v}-|alt="Godot {v}"' }
    @{ File = 'evals/fix-score-bug/prompt.md'; Pattern = 'Godot {v} is installed' }
    @{ File = 'evals/explain-failure/prompt.md'; Pattern = 'Godot {v} is installed' }
    @{ File = 'evals/startup-total/prompt.md'; Pattern = 'Godot {v} is installed' }
    @{ File = 'evals/ship-check/prompt.md'; Pattern = 'Godot {v} is installed' }
    @{ File = 'evals/batch-requests/prompt.md'; Pattern = 'Godot {v} is installed' }
    # A test that writes a project for the kit's own minor, so it runs on the kit's Godot.
    @{ File = 'tests/Test-Typography.ps1'; Pattern = 'config/features=PackedStringArray\(`"{minor}`"\)' }
)
# Every C# project the kit builds (the examples and the self-test fixtures) moves with Godot: an older Godot.NET.Sdk would
# have the kit fetch and test it on the old Godot. Found by search, so a new fixture needs no entry here (#447).
foreach ($dir in 'examples', 'tests') {
    foreach ($file in @(Get-ChildItem -LiteralPath (Join-Path $Root $dir) -Recurse -File -Filter '*.csproj')) {
        if ($file.FullName -match '[\\/](bin|obj)[\\/]') { continue }
        $text = [System.IO.File]::ReadAllText($file.FullName)
        if ($text -notmatch 'Godot\.NET\.Sdk/') { continue }
        $relative = [System.IO.Path]::GetRelativePath($Root, $file.FullName) -replace '\\', '/'
        # One on another version would not move with the rest: say so, as it is not left behind on purpose.
        if ($text -notmatch "Godot\.NET\.Sdk/$([regex]::Escape($current['godot']))\b") {
            $notes.Add("$relative pins $([regex]::Match($text, 'Godot\.NET\.Sdk/[^"]+').Value), not Godot.NET.Sdk/$($current['godot']) like examples/csharp: it does not move with Godot")
        }
        $godotPins += @{ File = $relative; Pattern = 'Godot\.NET\.Sdk/{v}' }
    }
}
$packageFiles = @($csprojs) + @('ci/godot/lib/Init.ps1', 'ci/godot/lib/SimRules.ps1', '.agents/skills/godot-test-loop/SKILL.md', 'docs/godot-pipelines.md')

$changed = [System.Collections.Generic.HashSet[string]]::new()
function Update-Pin([string]$File, [string]$Pattern, [string]$Old, [string]$New) {
    $path = Join-Path $Root $File
    # A pinned file that moved or was deleted would otherwise stop getting updates without a word.
    if (-not (Test-Path -LiteralPath $path)) { throw "Update-Pin: $File is pinned (pattern $Pattern) but does not exist; update the pin list in Update-Versions.ps1" }
    $text = Get-Content -LiteralPath $path -Raw
    $regex = $Pattern.Replace('{v}', [regex]::Escape($Old))
    $updated = [regex]::Replace($text, $regex, { param($m) $m.Value.Replace($Old, $New) })
    if ($updated -ne $text) { Write-Text $File $updated; [void]$changed.Add($File) }
}

if ($Apply) {
    $selected = @($updates | Where-Object { $Only.Count -eq 0 -or $_.name -in $Only })
    foreach ($u in $selected) {
        switch ($u.name) {
            'godot' {
                $oldMinor = & $minor $u.current
                if (@($updates | Where-Object { $_.name -eq 'dotnet' }) -and -not @($selected | Where-Object { $_.name -eq 'dotnet' })) {
                    $notes.Add("Godot $($u.latest) needs .NET $($latest['dotnet']): apply the dotnet update with it, or the C# examples will not restore")
                }
                foreach ($pin in $godotPins) {
                    if ($pin.Pattern.Contains('{minor}')) {
                        if ($oldMinor -ne (& $minor $u.latest)) { Update-Pin $pin.File $pin.Pattern.Replace('{minor}', '{v}') $oldMinor (& $minor $u.latest) }
                    } else { Update-Pin $pin.File $pin.Pattern $u.current $u.latest }
                }
                # A new minor: a GDScript game still saved by the old one keeps the old version (Get-GodotVersionFromFeatures).
                if ($oldMinor -ne (& $minor $u.latest)) {
                    $detect = Read-Text 'ci/godot/lib/Detect.ps1'
                    $table = [regex]::Match($detect, 'GodotPatchByMinor = @\{(?<e>[^}]*)\}')
                    if (-not $table.Success) { throw 'Update-Versions: GodotPatchByMinor not found in ci/godot/lib/Detect.ps1' }
                    $entry = "'$oldMinor' = '$($u.current)'"
                    if ($table.Groups['e'].Value -notmatch [regex]::Escape("'$oldMinor' =")) {
                        Write-Text 'ci/godot/lib/Detect.ps1' ($detect.Remove($table.Groups['e'].Index, $table.Groups['e'].Length).Insert($table.Groups['e'].Index, " $entry;$($table.Groups['e'].Value.TrimEnd()) "))
                        [void]$changed.Add('ci/godot/lib/Detect.ps1')
                    }
                    # The kit's own projects (examples, self-test fixtures) move to the new minor, as the editor would when it
                    # saves them: otherwise the kit would test them on the old version (Get-GodotVersionFromFeatures).
                    $newMinor = & $minor $u.latest
                    foreach ($dir in 'examples', 'tests') {
                        foreach ($file in @(Get-ChildItem -LiteralPath (Join-Path $Root $dir) -Recurse -File -Filter 'project.godot' -ErrorAction SilentlyContinue)) {
                            $relative = [System.IO.Path]::GetRelativePath($Root, $file.FullName) -replace '\\', '/'
                            $text = Read-Text $relative
                            $updated = [regex]::Replace($text, '(?m)^(config/features=PackedStringArray\(")' + [regex]::Escape($oldMinor) + '"', { param($m) $m.Groups[1].Value + "$newMinor`"" })
                            if ($updated -ne $text) { Write-Text $relative $updated; [void]$changed.Add($relative) }
                        }
                    }
                }
            }
            'gut' {
                # The GUT update found for a new Godot minor is that minor's release: alone, it would map the current
                # minor to it (Godot 4.7 to GUT v9.8.0). It goes with the Godot update or not at all.
                if ((& $minor $latest['godot']) -ne (& $minor $current['godot']) -and -not ($selected | Where-Object { $_.name -eq 'godot' })) {
                    $notes.Add("GUT $($u.latest) is for Godot $(& $minor $latest['godot']): not applied without the Godot update")
                    continue
                }
                $godot = ($selected | Where-Object { $_.name -eq 'godot' } | Select-Object -First 1)
                $newMinor = & $minor ($godot ? $godot.latest : $current['godot'])
                $oldMinor = & $minor $current['godot']
                $setup = Read-Text 'ci/godot/lib/Setup.ps1'
                $m = ($newMinor -split '\.')[1]
                if ($newMinor -eq $oldMinor) {
                    Update-Pin 'ci/godot/lib/Setup.ps1' "'\^4\\\.$m' \{ '{v}' \}" $u.current $u.latest
                    # The minor's own GUT release replaces the stand-in the kit used before it: drop the notes saying so.
                    $standIn = [regex]::Escape("No GUT release for Godot $newMinor yet")
                    foreach ($file in 'ci/godot/lib/Setup.ps1', '.agents/skills/godot-test-loop/SKILL.md') {
                        $text = Read-Text $file
                        $updated = [regex]::Replace($text, "(?m)^[ \t]*# $standIn.*\(stand-in[^\n]*\n", '')
                        $updated = [regex]::Replace($updated, " $standIn(?s:.*?)\(stand-in\)\.", '')
                        if ($updated -ne $text) { Write-Text $file $updated; [void]$changed.Add($file) }
                    }
                } else {
                    # A new Godot minor: map it to its GUT release, keeping the older mappings for older projects.
                    Write-Text 'ci/godot/lib/Setup.ps1' $setup.Replace("        '^4\.", "        '^4\.$m' { '$($u.latest)' } '^4\.")
                    [void]$changed.Add('ci/godot/lib/Setup.ps1')
                    $skill = Read-Text '.agents/skills/godot-test-loop/SKILL.md'
                    $skillNew = $skill.Replace("GUT: $($u.current) for Godot $oldMinor (", "GUT: $($u.latest) for Godot $newMinor ($($u.current) for $oldMinor, ")
                    if ($skillNew -ne $skill) { Write-Text '.agents/skills/godot-test-loop/SKILL.md' $skillNew; [void]$changed.Add('.agents/skills/godot-test-loop/SKILL.md') }
                }
                Update-Pin '.agents/skills/godot-test-loop/SKILL.md' 'GUT: {v} for' $u.current $u.latest
                Update-Pin 'AGENTS.md' 'GUT {v}' $u.current $u.latest
                Update-Pin 'docs/godot-pipelines.md' 'v9\.4\.0\u2013{v}' $u.current $u.latest
            }
            'dotnet' {
                # The .NET follows the Godot that needs it: alone it would build the examples for a runtime their Godot lacks.
                $godot = @($selected | Where-Object { $_.name -eq 'godot' })
                if (-not $godot) { $notes.Add(".NET $($u.latest) is for Godot $($latest['godot']): not applied without the Godot update"); continue }
                $newMinor = & $minor $godot[0].latest
                # The mapping gains the new minor, in lib/Common.ps1 and its copy in Initialize-HyperdotGame.ps1.
                # A minor already in it (a patch release that needs a newer .NET) has its row replaced: a second key would
                # not parse.
                foreach ($file in @(@{ F = 'ci/godot/lib/Common.ps1'; P = '(?<head>\$script:GodotDotnetFrom = \[ordered\]@\{ )' }, @{ F = 'ci/godot/tools/Initialize-HyperdotGame.ps1'; P = '(?<head>\$dotnetFrom = \[ordered\]@\{ )' })) {
                    $text = Read-Text $file.F
                    if (-not [regex]::IsMatch($text, $file.P)) { throw "Update-Versions: the Godot-to-.NET table is not in $($file.F)" }
                    $row = "'$([regex]::Escape($newMinor))' = '[\d.]+'"
                    $updated = if ([regex]::IsMatch($text, "$($file.P)(?:'[\d.]+' = '[\d.]+'; )*$row")) {
                        [regex]::Replace($text, $row, "'$newMinor' = '$($u.latest)'", 'None', [timespan]::FromSeconds(5))
                    } else {
                        [regex]::Replace($text, $file.P, { param($m) "$($m.Groups['head'].Value)'$newMinor' = '$($u.latest)'; " }, 'None', [timespan]::FromSeconds(5))
                    }
                    Write-Text $file.F $updated; [void]$changed.Add($file.F)
                }
                # Every C# project of the examples and fixtures on the old target framework moves; one on another stays.
                foreach ($dir in 'examples', 'tests') {
                    foreach ($file in @(Get-ChildItem -LiteralPath (Join-Path $Root $dir) -Recurse -File -Filter '*.csproj')) {
                        if ($file.FullName -match '[\\/](bin|obj)[\\/]') { continue }
                        Update-Pin ([System.IO.Path]::GetRelativePath($Root, $file.FullName) -replace '\\', '/') '<TargetFramework>net{v}</TargetFramework>' $u.current $u.latest
                    }
                }
                # The places that name the kit's .NET major (10, not 10.0).
                $old = $u.current.Split('.')[0]; $new = $u.latest.Split('.')[0]
                Update-Pin 'README.md' 'badge/\.NET-{v}-|alt="\.NET {v}"|the \.NET {v} SDK|\[\.NET {v} SDK\]|and \.NET {v}\.' $old $new
                Update-Pin 'AGENTS.md' 'mono, \.NET {v},' $old $new
                Update-Pin 'docs/ci-cache.md' 'mono, \.NET {v},' $old $new
                Update-Pin '.agents/skills/godot-test-loop/SKILL.md' ' / \.NET {v}' $old $new
                Update-Pin 'docs/godot-pipelines.md' 'and \.NET {v}:' $old $new
            }
            # init -McpAseprite's .mcp.json entry and the copy of it in docs/mcp.md.
            'aseprite-mcp' {
                foreach ($file in 'ci/godot/lib/Init.ps1', 'docs/mcp.md') { Update-Pin $file 'diivi/aseprite-mcp@{v}' $u.current $u.latest }
            }
            'mcp' {
                foreach ($file in 'ci/godot/lib/Init.ps1', 'docs/mcp.md') { Update-Pin $file 'mcp\[cli\]=={v}' $u.current $u.latest }
            }
            { $_ -in @($toolPins | ForEach-Object { $_.Name }) } {
                $pin = $toolPins | Where-Object { $_.Name -eq $u.name }
                foreach ($file in $pin.Files) { Update-Pin $file $pin.Edit $u.current $u.latest }
            }
            default {
                $id = [regex]::Escape($u.name)
                foreach ($file in $packageFiles) { Update-Pin $file "Include=""$id"" Version=""{v}""" $u.current $u.latest }
                Update-Pin 'AGENTS.md' "$id {v}" $u.current $u.latest
                Update-Pin 'docs/godot-pipelines.md' "``$id``\. {v}" $u.current $u.latest
            }
        }
    }
}

$result = [ordered]@{
    schema = 'godot-versions/1'
    current = $current; latest = $latest
    updates = $updates; blocked = $blocked; notes = @($notes)
    changed = @($changed | Sort-Object)
}
if ($Json) {
    [Console]::Out.WriteLine(($result | ConvertTo-Json -Depth 5))
} else {
    if ($updates.Count -eq 0) { Write-Host 'Everything is on the newest stable release.' }
    foreach ($u in $updates) { Write-Host ('{0,-28} {1,-10} -> {2}' -f $u.name, $u.current, $u.latest) }
    foreach ($b in $blocked) { Write-Host "Blocked: $b" -ForegroundColor Yellow }
    foreach ($n in $notes) { Write-Host "Note: $n" -ForegroundColor Yellow }
    foreach ($f in $result.changed) { Write-Host "  updated $f" }
}
