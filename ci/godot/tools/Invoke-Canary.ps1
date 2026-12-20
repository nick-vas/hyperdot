#Requires -Version 7.6
<#
.SYNOPSIS
    The weekly canary: finds newer Godot, test-framework and GUT releases, tries them against both example projects, and
    leaves the ones that pass applied to the working tree. Prints one JSON document (schema godot-canary/1) with what
    passed, what failed and why, and what is blocked; after a Godot update, what it leaves for a person to re-check (reports).

.DESCRIPTION
    All updates are tried together first. If that fails, each is tried alone and the passing ones are tried together
    again, so one broken release does not hold back the others. Needs a clean git working tree; it resets the tree
    between attempts. -LatestFile is passed to Update-Versions.ps1 (for tests). The aseprite-mcp commit and MCP SDK pins
    touch no game: they are tried by starting the server through uvx with the new pins and listing its tools (-Uvx names
    the uvx to run, for tests), not on the example projects. The Claude Code CLI and uv pins of the workflows and the pins of the two npx MCP servers are not tried at all
    (the job has no token to run the CLI, and the servers need an editor): the pull request that proposes them is where a bump is read.
    After a Godot update passes, ci/godot/godot-names.txt is refreshed from the new Godot the example tests installed
    (Update-GodotNames.ps1; -GodotDir is where to look, default GODOT_TOOLS_DIR or ~/.hyperdot).
#>
[CmdletBinding()]
param(
    [string]$Root = (Join-Path $PSScriptRoot '../../..'),
    [string]$LatestFile,
    # Example projects every update must pass.
    [string[]]$Projects = @('examples/gdscript', 'examples/csharp/game'),
    # The uv tool runner that starts aseprite-mcp (init -McpAseprite writes uvx into .mcp.json).
    [string]$Uvx = 'uvx',
    [string]$AddonSource,
    [string]$GodotDir = $(if ($env:GODOT_TOOLS_DIR) { $env:GODOT_TOOLS_DIR } else { Join-Path $HOME '.hyperdot' })
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 3.0
$Root = (Resolve-Path -LiteralPath $Root).Path
$tools = $PSScriptRoot
if (@(& git -C $Root status --porcelain).Count -gt 0) { throw 'Invoke-Canary.ps1 needs a clean working tree: it resets it between attempts' }

$versionArgs = @('-NoProfile', '-File', (Join-Path $tools 'Update-Versions.ps1'), '-Root', $Root, '-Json')
if ($LatestFile) { $versionArgs += '-LatestFile', $LatestFile }
$report = & pwsh @versionArgs | ConvertFrom-Json
if ($LASTEXITCODE) { throw "Update-Versions.ps1 failed ($LASTEXITCODE)" }
$names = @($report.updates | ForEach-Object name)
# A Godot minor without a GUT release cannot pass the GDScript example; report it instead of trying.
if ($report.blocked.Count -gt 0) { $names = @($names | Where-Object { $_ -ne 'godot' }) }
# The .NET a new Godot needs is part of that Godot's update: alone it changes nothing (Update-Versions.ps1 applies it only
# with Godot), and Godot without it cannot restore its C# example.
if ('godot' -notin $names) { $names = @($names | Where-Object { $_ -ne 'dotnet' }) }
# Updates tried as one: a new Godot minor and its GUT release only work together (Update-Versions.ps1 will not apply
# that GUT release alone), so they pass or fail as a pair.
$minor = { param($v) ($v -split '\.')[0..1] -join '.' }
$newMinor = @($report.updates | Where-Object { $_.name -eq 'godot' -and (& $minor $_.latest) -ne (& $minor $_.current) }).Count -gt 0
$withGodot = @(if ('godot' -in $names) { @(@('gut') | Where-Object { $newMinor -and $_ -in $names }) + @(@('dotnet') | Where-Object { $_ -in $names }) })
$units = @(foreach ($name in $names) {
    if ($name -eq 'godot') { , @(@('godot') + $withGodot) }
    elseif ($name -notin $withGodot) { , @($name) }
})

# Starts aseprite-mcp from the pins now in lib/Init.ps1, through uvx as init -McpAseprite's .mcp.json entry does, and lists
# its tools without Aseprite (listing runs no Lua). An SDK that renamed what the server imports fails here.
function Test-AsepriteMcp {
    $init = Get-Content -LiteralPath (Join-Path $Root 'ci/godot/lib/Init.ps1') -Raw
    $source = [regex]::Match($init, "AsepriteMcpSource = '(?<v>[^']+)'").Groups['v'].Value
    $sdk = [regex]::Match($init, "AsepriteMcpSdk = '(?<v>[^']+)'").Groups['v'].Value
    if (-not (Get-Command $Uvx -ErrorAction SilentlyContinue)) { return @("aseprite-mcp: $Uvx was not found, so the pins $source and $sdk could not be tried (install uv)") }
    $list = 'import asyncio, aseprite_mcp.tools; from aseprite_mcp import mcp; print("@@tools", len(asyncio.run(mcp.list_tools())))'
    $env:ASEPRITE_PATH = 'aseprite'
    $out = @(& $Uvx --from $source --with $sdk python -c $list 2>&1 | ForEach-Object { "$_" })
    $code = $LASTEXITCODE
    $count = @($out | Where-Object { $_ -match '^@@tools (\d+)$' } | ForEach-Object { [int]($_ -replace '^@@tools ', '') }) | Select-Object -Last 1
    if ($code -or -not $count) { return @("aseprite-mcp ($source with $sdk) did not start (exit $code): $(@($out | Select-Object -Last 5) -join ' ')") }
    return @()
}

function Test-Updates([string[]]$Selected) {
    & git -C $Root checkout -q -- .
    # A failed rewrite (a pinned file gone) leaves the tree as it was, which would then pass every test.
    $applyErrors = @(& pwsh @versionArgs -Apply -Only ($Selected -join ',') 2>&1 | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] })
    if ($LASTEXITCODE) { return @("Update-Versions.ps1 -Apply failed: $(@($applyErrors | ForEach-Object { "$_" }) -join ' ')") }
    $problems = @()
    # aseprite-mcp's pins: the server, installed by uvx exactly as .mcp.json runs it, must import and list its tools.
    if (@($Selected | Where-Object { $_ -in 'aseprite-mcp', 'mcp' }).Count -gt 0) { $problems += @(Test-AsepriteMcp) }
    $skills = & pwsh -NoProfile -NonInteractive -File (Join-Path $tools 'Test-Skills.ps1') -Root $Root -Json | ConvertFrom-Json
    if (-not $skills.ok) { $problems += "skill validator: $(@($skills.findings | Where-Object level -eq 'error' | ForEach-Object message) -join '; ')" }
    # Pins that touch no game do not need the example projects.
    $gamePins = @($Selected | Where-Object { $_ -notin 'aseprite-mcp', 'mcp', 'claude-code', 'uv', 'godot-mcp', 'minimal-godot-mcp' })
    foreach ($project in @(if ($gamePins.Count -gt 0) { $Projects })) {
        $results = Join-Path ([System.IO.Path]::GetTempPath()) "canary-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
        $out = & pwsh -NoProfile -NonInteractive -File (Join-Path $Root 'ci/godot/hyperdot.ps1') test -Json -Quiet -Project (Join-Path $Root $project) -Results $results 2>$null
        $d = try { $out | ConvertFrom-Json } catch { $null }
        if (-not $d) { $problems += "${project}: no JSON result"; continue }
        if (-not $d.ok) {
            $runs = if ($d.PSObject.Properties['runnerResults']) { @($d.runnerResults) } else { @() }
            $first = @($runs | ForEach-Object { $_.failures } | Select-Object -First 3 |
                ForEach-Object { "$($_.name): $($_.message)$(if ($_.file) { " ($($_.file):$($_.line))" })" })
            # Build and engine errors say why far better than the exit code.
            foreach ($field in 'diagnostics', 'engineErrors') {
                if ($d.PSObject.Properties[$field]) {
                    $first += @($d.$field | Select-Object -First 3 | ForEach-Object { "$(if ($_.PSObject.Properties['code']) { "$($_.code) " })$($_.message)$(if ($_.file) { " ($($_.file):$($_.line))" })" })
                }
            }
            $problems += "${project}: $($d.error.code) - $($d.error.message)$(if ($first) { "; " + ($first -join '; ') })"
        }
    }
    return $problems
}

$passing = @(); $failing = [ordered]@{}
if ($names.Count -gt 0) {
    $together = @(Test-Updates $names)
    if ($together.Count -eq 0) { $passing = $names }
    elseif ($units.Count -eq 1) { foreach ($name in $names) { $failing[$name] = $together -join "`n" } }
    else {
        $passingUnits = @()
        foreach ($unit in $units) {
            $alone = @(Test-Updates $unit)
            if ($alone.Count -eq 0) { $passingUnits += , $unit } else { foreach ($name in $unit) { $failing[$name] = $alone -join "`n" } }
        }
        # Updates that pass alone can still clash; keep the set only if it passes as a whole, else the first one.
        $passing = @($passingUnits | ForEach-Object { $_ })
        if ($passingUnits.Count -gt 1 -and @(Test-Updates $passing).Count -gt 0) {
            foreach ($unit in $passingUnits[1..($passingUnits.Count - 1)]) {
                foreach ($name in $unit) { $failing[$name] = "passes alone, but not together with $($passingUnits[0] -join ' and ')" }
            }
            $passing = @($passingUnits[0])
        }
    }
}

& git -C $Root checkout -q -- .
$changed = @()
if ($passing.Count -gt 0) {
    $applied = & pwsh @versionArgs -Apply -Only ($passing -join ',')
    if ($LASTEXITCODE) { throw "Update-Versions.ps1 -Apply -Only $($passing -join ',') failed ($LASTEXITCODE)" }
    $changed = @(($applied | ConvertFrom-Json).changed)
}

# The kit's Godot as installed (the example tests set it up): the .NET build when there is one, as it has the C# API.
# Godot's release tags drop a .0 patch (4.9.0 is Godot_v4.9-stable). On Windows the _console build, which writes to stdout.
function Find-KitGodot {
    $kit = [regex]::Match((Get-Content -LiteralPath (Join-Path $Root 'ci/godot/lib/Detect.ps1') -Raw), "KitGodotVersion = '(?<v>[\d.]+)'").Groups['v'].Value
    $tag = [regex]::Escape(($kit -replace '\.0$', ''))
    if (-not (Test-Path -LiteralPath $GodotDir)) { return $null }
    return @(Get-ChildItem -LiteralPath $GodotDir -Recurse -File | Where-Object { $_.Name -match "^Godot_v$tag-stable(_mono)?_(linux\.x86_64|linux\.arm64|win64_console\.exe)$" } |
            Sort-Object { $_.Name -notmatch '_mono' } | ForEach-Object FullName) | Select-Object -First 1
}

$notes = @($report.notes)
if ('godot' -in $passing) {
    $godotBin = Find-KitGodot
    if (-not $godotBin) { $notes += "The new Godot was not found under $GodotDir, so ci/godot/godot-names.txt was not refreshed: run ci/godot/tools/Update-GodotNames.ps1 with it" }
    else {
        $namesOut = & pwsh -NoProfile -NonInteractive -File (Join-Path $tools 'Update-GodotNames.ps1') -Root $Root -Godot $godotBin -Json 2>&1
        $refresh = if (-not $LASTEXITCODE) { try { ($namesOut -join "`n") | ConvertFrom-Json } catch { $null } }
        if (-not $refresh) { $notes += "Update-GodotNames.ps1 failed ($LASTEXITCODE): $(@($namesOut | Select-Object -Last 3) -join ' ')" }
        else {
            if ($refresh.changed) { $changed = @($changed) + 'ci/godot/godot-names.txt' }
            if (-not $refresh.csharp) { $notes += "Godot $($refresh.godot): $($refresh.csharpNote); godot-names.txt has no new C# names" }
        }
    }
}

# The add-on status list: what moved (newest commit, archived) is applied beside the version updates; what needs a person
# (a new commit on an add-on doctor warns about, a file that moved) is reported for an issue.
$statusArgs = @('-NoProfile', '-File', (Join-Path $tools 'Update-AddonStatus.ps1'), '-Root', $Root, '-Apply', '-Json')
if ($AddonSource) { $statusArgs += '-Source', $AddonSource }
$addonOut = & pwsh @statusArgs
$addons = if (-not $LASTEXITCODE) { try { ($addonOut -join "`n") | ConvertFrom-Json } catch { $null } }
if ($addons) { $changed = @($changed) + @($addons.changed) }
else { $notes += "Update-AddonStatus.ps1 failed ($LASTEXITCODE): $($addonOut -join ' ')" }

# What the Godot update leaves for a person, reported and never gating (#447): the lint's findings (text that names the
# old minor as current) and the engine claims that no longer hold on the new Godot, each with the files to update.
$reports = [ordered]@{ versionMentions = $null; engineClaims = $null }
if ('godot' -in $passing) {
    $reportErr = [System.IO.Path]::GetTempFileName()
    # stdout is the document; stderr is kept apart, for the reason when there is none.
    $lintOut = & pwsh -NoProfile -NonInteractive -File (Join-Path $Root 'tests/Test-VersionMentions.ps1') -Root $Root -Json 2>$reportErr
    $lint = try { ($lintOut -join "`n") | ConvertFrom-Json } catch { $null }
    $reports.versionMentions = if ($lint) {
        [ordered]@{ findings = @($lint.findings | ForEach-Object { [ordered]@{ path = $_.path; line = $_.line; text = $_.text } }); staleAllowances = @($lint.staleAllowances) }
    } else { [ordered]@{ error = "Test-VersionMentions.ps1 printed no result: $(@(Get-Content -LiteralPath $reportErr -Tail 3) -join ' ')" } }
    $godotBin = Find-KitGodot
    $reports.engineClaims = if (-not $godotBin) { [ordered]@{ error = "the new Godot was not found under $GodotDir, so the engine claims were not checked" } } else {
        $previous = $env:GODOT_BIN
        $env:GODOT_BIN = $godotBin
        try { $claimsOut = & pwsh -NoProfile -NonInteractive -File (Join-Path $Root 'tests/Test-EngineClaims.ps1') -Json 2>$reportErr } finally { $env:GODOT_BIN = $previous }
        $claims = try { ($claimsOut -join "`n") | ConvertFrom-Json } catch { $null }
        if ($claims -and $claims.PSObject.Properties['error']) { [ordered]@{ error = "Test-EngineClaims.ps1 could not check the claims: $($claims.error)" } }
        elseif ($claims) {
            [ordered]@{ godot = $claims.godot; changed = @($claims.claims | Where-Object { -not $_.holds } | ForEach-Object { [ordered]@{ says = $_.says; files = @($_.files) } }); unquoted = @($claims.unquoted) }
        } else { [ordered]@{ error = "Test-EngineClaims.ps1 printed no result: $(@(Get-Content -LiteralPath $reportErr -Tail 3) -join ' ')" } }
    }
    Remove-Item -LiteralPath $reportErr -ErrorAction SilentlyContinue
}

$byName = @{}; foreach ($u in $report.updates) { $byName[$u.name] = $u }
[ordered]@{
    schema = 'godot-canary/1'
    passing = @($passing | ForEach-Object { $byName[$_] })
    failing = @($failing.Keys | ForEach-Object { [ordered]@{ name = $_; current = $byName[$_].current; latest = $byName[$_].latest; problem = $failing[$_] } })
    blocked = @($report.blocked)
    notes = $notes
    addons = [ordered]@{ updates = @(if ($addons) { $addons.updates }); review = @(if ($addons) { $addons.review }); notes = @(if ($addons) { $addons.notes }) }
    changed = $changed
    reports = $reports
} | ConvertTo-Json -Depth 8
