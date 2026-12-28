#!/usr/bin/env pwsh
# Self-test of Update-Versions.ps1 -Apply against a pinned file that is missing: it must fail and name the file, not skip
# it and leave the file's pin behind on every later update. Also: the C# fixtures' SDK pins move with Godot, a new Godot
# minor's GUT release is never applied without that Godot, and Invoke-Canary.ps1 counts a failed rewrite as a failure
# and tries the new minor with its GUT release as a pair. aseprite-mcp's commit and MCP SDK pins (lib/Init.ps1, docs/mcp.md)
# move like the others, and the canary proposes them only after starting the server through uvx (a stand-in here); the
# canary refreshes the add-on status list (made-up repositories, -AddonSource). On copies of the repository's tracked files, with made-up
# releases (-LatestFile) and no example projects for the canary, so no network and no Godot.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$tool = Join-Path $root 'ci/godot/tools/Update-Versions.ps1'
$canary = Join-Path $root 'ci/godot/tools/Invoke-Canary.ps1'
$temp = Join-Path ([System.IO.Path]::GetTempPath()) "update-pins-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
$failures = @()

# The tracked files as they are in the working tree (uncommitted edits included), gathered once into a git repository
# of their own; each case is a clone of it (copying file by file is slow, and the canary needs a git tree to reset).
function New-RepoCopy([string]$Name) {
    $base = Join-Path $temp '.base'
    if (-not (Test-Path -LiteralPath $base)) {
        foreach ($file in @(git -C $root ls-files)) {
            $source = Join-Path $root $file
            if (-not (Test-Path -LiteralPath $source -PathType Leaf)) { continue }
            $target = Join-Path $base $file
            New-Item -ItemType Directory -Force (Split-Path $target) | Out-Null
            Copy-Item -LiteralPath $source -Destination $target
        }
        & git -C $base init -q
        # Since git 2.54 a commit starts maintenance in the background, which packs the loose objects and deletes them
        # while the clone below reads them ("could not clone"): none here.
        & git -C $base config gc.auto 0
        & git -C $base config gc.autoDetach false
        & git -C $base config maintenance.auto false
        & git -C $base add -A
        & git -C $base -c user.name=test -c user.email=test@example.com commit -qm base
        if ($LASTEXITCODE) { throw "could not commit the copy in $base" }
    }
    $copy = Join-Path $temp $Name
    & git clone -q $base $copy
    if ($LASTEXITCODE) { throw "could not clone $base" }
    return $copy
}

# No example projects (-Projects @()), so each attempt is the rewrite and the skill validator. Its report is stdout.
function Invoke-CanaryCopy([string]$Copy, [string]$Latest) {
    $errFile = Join-Path $temp "canary-$([guid]::NewGuid().ToString('n').Substring(0, 8)).err"
    $out = & pwsh -NoProfile -NonInteractive -Command "& '$canary' -Root '$Copy' -LatestFile '$Latest' -Projects @() -AddonSource '$script:AddonSource'" 2>$errFile
    $code = $LASTEXITCODE
    $report = if (-not $code) { try { ($out -join "`n") | ConvertFrom-Json } catch { $null } }
    return [pscustomobject]@{ report = $report; text = "exit ${code}: $($out -join ' ') $(Get-Content -LiteralPath $errFile -Raw)" }
}

# The add-on repositories as addons-status.json last saw them (no network), for the canary's add-on refresh.
function New-AddonSource([string]$Path, [hashtable]$Changes = @{}) {
    $source = @{}
    foreach ($a in (Get-Content -LiteralPath (Join-Path $root 'ci/godot/addons-status.json') -Raw | ConvertFrom-Json).addons) {
        $source[$a.repo] = @{ head = $a.head; archived = $a.archived; files = @{ $a.entrySymbolSource = "entry_symbol = `"$($a.entrySymbol)`"" } }
        foreach ($item in @(if ($a.PSObject.Properties['noLibraryNeeded']) { $a.noLibraryNeeded })) { $source[$a.repo].files[$item.source] = 'x' }
        if ($a.PSObject.Properties['releaseZip']) {
            # The newest release as the list recorded it: its zip holds the add-on's folder and .gdextension file.
            $zipPath = Join-Path (Split-Path -Parent $Path) "$($a.id)-release.zip"
            $inside = "$($a.releaseZip.prefix)$($a.folders[0])/$($a.gdextension)"
            $stream = [System.IO.File]::Create($zipPath)
            $zip = [System.IO.Compression.ZipArchive]::new($stream, [System.IO.Compression.ZipArchiveMode]::Create)
            $writer = [System.IO.StreamWriter]::new($zip.CreateEntry($inside).Open()); $writer.Write('x'); $writer.Dispose()
            $zip.Dispose(); $stream.Dispose()
            $source[$a.repo].release = @{ tag = $a.releaseZip.tag; assets = @{ ($a.releaseZip.asset.Replace('{tag}', $a.releaseZip.tag)) = $zipPath } }
        }
        if ($Changes.ContainsKey($a.repo)) { foreach ($k in $Changes[$a.repo].Keys) { $source[$a.repo][$k] = $Changes[$a.repo][$k] } }
    }
    $source | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $Path
    return $Path
}

try {
    New-Item -ItemType Directory -Force $temp | Out-Null
    $script:AddonSource = New-AddonSource (Join-Path $temp 'addons-same.json')
    $current = [regex]::Match((Get-Content -LiteralPath (Join-Path $root 'examples/csharp/game/Example.csproj') -Raw), 'Godot\.NET\.Sdk/(?<v>[\d.]+)').Groups['v'].Value
    $parts = $current -split '\.'
    $next = "$($parts[0]).$($parts[1]).$([int]$parts[2] + 1)"
    $latest = Join-Path $temp 'latest.json'
    @{ godot = $next } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $latest

    # Every pinned file present: the update applies and rewrites the one this test removes below.
    $whole = New-RepoCopy 'whole'
    $out = & pwsh -NoProfile -NonInteractive -File $tool -Root $whole -LatestFile $latest -Apply -Json 2>&1
    if ($LASTEXITCODE) { $failures += "with every pinned file present the update should apply: $($out -join ' ')" }
    else {
        $r = ($out -join "`n") | ConvertFrom-Json
        if ('evals/fix-score-bug/prompt.md' -notin @($r.changed)) { $failures += "evals/fix-score-bug/prompt.md should be updated: $(@($r.changed) -join ', ')" }
        # Every C# project under examples/ and tests/, found by search, not listed (#447).
        $projects = @(git -C $root ls-files 'examples/*.csproj' 'tests/*.csproj' | Where-Object { (Get-Content -LiteralPath (Join-Path $root $_) -Raw) -match 'Godot\.NET\.Sdk/' })
        if ($projects.Count -lt 10) { $failures += "expected the examples' and fixtures' C# projects, found $($projects.Count)" }
        foreach ($fixture in $projects) {
            if ($fixture -notin @($r.changed)) { $failures += "$fixture should be updated with Godot: $(@($r.changed) -join ', ')" }
        }
        # A {minor} pin stays on a patch update, and so does the .NET.
        if ('tests/Test-Typography.ps1' -in @($r.changed)) { $failures += 'a {minor} pin moved on a patch update' }
        if ((Get-Content -LiteralPath (Join-Path $whole 'examples/csharp/game/Example.csproj') -Raw) -notmatch '<TargetFramework>net10\.0</TargetFramework>') { $failures += 'a patch update moved the target framework' }
    }

    # A package whose newest stable release needs a newer version of another pinned package than that one's newest stable
    # (gdUnit4.test.adapter 3.2.0 wants gdUnit4.api 5.1.0-rc6, a pre-release) is not proposed, and a note says what it waits for;
    # one whose dependency is met is proposed as before.
    $deps = New-RepoCopy 'deps'
    $latestDeps = Join-Path $temp 'latest-deps.json'
    '{"gdUnit4.test.adapter":"3.2.0"}' | Set-Content -LiteralPath $latestDeps
    foreach ($case in @(@{ Needs = '5.1.0-rc6'; Proposed = $false }, @{ Needs = '5.0.0'; Proposed = $true }, @{ Needs = '5.0.0-rc9'; Proposed = $true })) {
        $depFile = Join-Path $temp "deps-$($case.Needs).json"
        @{ 'gdUnit4.test.adapter' = @{ '3.2.0' = @{ 'gdUnit4.api' = $case.Needs } } } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $depFile
        $out = & pwsh -NoProfile -NonInteractive -File $tool -Root $deps -LatestFile $latestDeps -DependencyFile $depFile -Json 2>&1
        try { $r = ($out -join "`n") | ConvertFrom-Json } catch { $failures += "dependency case $($case.Needs) printed no JSON: $($out -join ' ')"; continue }
        $proposed = @($r.updates | Where-Object { $_.name -eq 'gdUnit4.test.adapter' }).Count -eq 1
        $noted = @($r.notes | Where-Object { $_ -match 'gdUnit4\.test\.adapter 3\.2\.0 needs gdUnit4\.api 5\.1\.0-rc6 or newer' }).Count -eq 1
        if ($proposed -ne $case.Proposed) { $failures += "an adapter needing gdUnit4.api $($case.Needs): proposed should be $($case.Proposed): $($r.updates | ConvertTo-Json -Compress -Depth 5)" }
        if ($case.Proposed -and $noted) { $failures += "an adapter whose dependency is met (api $($case.Needs)) should carry no waiting note" }
        if (-not $case.Proposed -and -not $noted) { $failures += "an adapter that waits should say for what: $(@($r.notes) -join ' | ')" }
    }

    # A new Godot minor with its GUT release, and a test-package update, together: every pin moves, the GUT mapping in
    # Setup.ps1 gains the new minor, and the skills still validate afterwards.
    $minor = New-RepoCopy 'minor'
    $latestAll = Join-Path $temp 'latest-all.json'
    '{"godot":"4.99.0","gut":"v9.99.0","gdUnit4.api":"9.9.9","dotnet":"11.0"}' | Set-Content -LiteralPath $latestAll
    $out = & pwsh -NoProfile -NonInteractive -File $tool -Root $minor -LatestFile $latestAll -Apply -Json 2>&1
    $r = if (-not $LASTEXITCODE) { try { ($out -join "`n") | ConvertFrom-Json } catch { $null } }
    if (-not $r -or @($r.updates).Count -ne 4 -or @($r.changed).Count -lt 10) { $failures += "a minor, .NET, GUT and package update together should apply: $($out -join ' ')" }
    else {
        $csproj = Get-Content -LiteralPath (Join-Path $minor 'examples/csharp/game/Example.csproj') -Raw
        if ($csproj -notmatch 'Godot\.NET\.Sdk/4\.99\.0' -or $csproj -notmatch '"gdUnit4.api" Version="9\.9\.9"') { $failures += 'the csproj pins were not updated' }
        if ((Get-Content -LiteralPath (Join-Path $minor 'ci/godot/lib/Setup.ps1') -Raw) -notmatch "'\^4\\\.99' \{ 'v9\.99\.0' \} '\^4\\\.\d+'") { $failures += 'the GUT mapping for the new minor is missing' }
        # The kit's default moves, and a GDScript game still saved by the old minor keeps the old version.
        $detect = Get-Content -LiteralPath (Join-Path $minor 'ci/godot/lib/Detect.ps1') -Raw
        $was = [regex]::Match((Get-Content -LiteralPath (Join-Path $root 'ci/godot/lib/Detect.ps1') -Raw), "KitGodotVersion = '(?<v>[\d.]+)'").Groups['v'].Value
        $wasMinor = ($was -split '\.')[0..1] -join '.'
        if ($detect -notmatch "KitGodotVersion = '4\.99\.0'" -or $detect -notmatch "GodotPatchByMinor = @\{ '$([regex]::Escape($wasMinor))' = '$([regex]::Escape($was))';") {
            $failures += "the kit's default Godot should move to 4.99.0 and keep $wasMinor at ${was}: $([regex]::Match($detect, 'GodotPatchByMinor = [^\r\n]*').Value)"
        }
        # The documented range of Godot versions ends at the new minor.
        foreach ($doc in 'README.md', 'docs/reference.md') {
            if ((Get-Content -LiteralPath (Join-Path $minor $doc) -Raw) -notmatch 'Godot 4\.\d+ to 4\.99\b') { $failures += "$doc's range of Godot versions should end at 4.99" }
        }
        foreach ($fixture in @(git -C $root ls-files 'tests/*.csproj')) {
            $text = Get-Content -LiteralPath (Join-Path $minor $fixture) -Raw
            if ($text -match 'Godot\.NET\.Sdk/' -and $text -notmatch 'Godot\.NET\.Sdk/4\.99\.0') { $failures += "$fixture should move to Godot.NET.Sdk/4.99.0" }
        }
        # The .NET moves with the Godot that needs it (#447): the mapping gains the minor (and its copy in
        # Initialize-HyperdotGame.ps1), every project on the old target framework moves, and so do the pins that name it.
        $channels = & pwsh -NoProfile -NonInteractive -Command ". '$(Join-Path $minor 'ci/godot/lib/Common.ps1')'; (Get-GodotDotnetChannel '4.99.0'), (Get-GodotDotnetChannel '4.8.0'), (Get-GodotDotnetChannel '4.7.2') -join ','" 2>&1
        if ("$channels" -ne '11.0,10.0,8.0') { $failures += "Godot 4.99, 4.8 and 4.7 should need .NET 11.0, 10.0 and 8.0: $channels" }
        if ((Get-Content -LiteralPath (Join-Path $minor 'ci/godot/tools/Initialize-HyperdotGame.ps1') -Raw) -notmatch [regex]::Escape("`$dotnetFrom = [ordered]@{ '4.99' = '11.0'; '4.8' = '10.0' }")) { $failures += "Initialize-HyperdotGame.ps1's copy of the .NET table should gain 4.99" }
        foreach ($project in @(git -C $root ls-files 'examples/*.csproj' 'tests/*.csproj')) {
            if ((Get-Content -LiteralPath (Join-Path $root $project) -Raw) -notmatch '<TargetFramework>net10\.0</TargetFramework>') { continue }
            if ((Get-Content -LiteralPath (Join-Path $minor $project) -Raw) -notmatch '<TargetFramework>net11\.0</TargetFramework>') { $failures += "$project should move to net11.0" }
        }
        $readme = Get-Content -LiteralPath (Join-Path $minor 'README.md') -Raw
        if ($readme -notmatch 'badge/\.NET-11-' -or $readme -notmatch 'the \.NET 11 SDK' -or $readme -match '\.NET 10\b') { $failures += "README's .NET pins should all move to 11: $([regex]::Matches($readme, '\.NET[ -]1\d\b[^\r\n]{0,20}').Value -join ' | ')" }
        if ((Get-Content -LiteralPath (Join-Path $minor 'AGENTS.md') -Raw) -notmatch 'mono, \.NET 11,') { $failures += "AGENTS.md's Targets should name .NET 11" }
        if ((Get-Content -LiteralPath (Join-Path $minor 'docs/ci-cache.md') -Raw) -notmatch 'pins Godot 4\.99\.0 mono, \.NET 11,') { $failures += "docs/ci-cache.md should name Godot 4.99.0 and .NET 11" }
        # A {minor} pin moves with the minor.
        if ((Get-Content -LiteralPath (Join-Path $minor 'tests/Test-Typography.ps1') -Raw) -notmatch 'PackedStringArray\(`"4\.99`"\)') { $failures += 'the {minor} pin in tests/Test-Typography.ps1 should move to 4.99' }
        $features = Get-Content -LiteralPath (Join-Path $minor 'examples/gdscript/project.godot') -Raw
        if ($features -notmatch '(?m)^config/features=PackedStringArray\("4\.99"') { $failures += "the examples' config/features should move to 4.99: $([regex]::Match($features, '(?m)^config/features=.*$').Value)" }
        & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/tools/Test-Skills.ps1') -Root $minor *> $null
        if ($LASTEXITCODE) { $failures += 'the skills no longer validate after the update' }
    }

    # A patch release that needs a newer .NET replaces its minor's row instead of adding a second one, which would not parse.
    $samePatch = New-RepoCopy 'dotnet-patch'
    $latestPatchDotnet = Join-Path $temp 'latest-patch-dotnet.json'
    @{ godot = $next; dotnet = '11.0' } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $latestPatchDotnet
    $out = & pwsh -NoProfile -NonInteractive -File $tool -Root $samePatch -LatestFile $latestPatchDotnet -Apply -Json 2>&1
    $patchMinor = ($next -split '\.')[0..1] -join '.'
    $channel = & pwsh -NoProfile -NonInteractive -Command ". '$(Join-Path $samePatch 'ci/godot/lib/Common.ps1')'; Get-GodotDotnetChannel '$next'" 2>&1
    $table = [regex]::Match((Get-Content -LiteralPath (Join-Path $samePatch 'ci/godot/lib/Common.ps1') -Raw), 'GodotDotnetFrom = [^\r\n]*').Value
    if ($LASTEXITCODE -or "$channel" -ne '11.0' -or [regex]::Matches($table, "'$([regex]::Escape($patchMinor))' =").Count -ne 1) { $failures += "a patch needing .NET 11.0 should replace the $patchMinor row: $table -> $channel $($out -join ' ')" }

    # The canary tries the .NET with its Godot. Godot blocked (a new minor with no GUT release): the .NET is not tried
    # alone, where it would change nothing and pass. A patch with a newer .NET: both pass together and are applied.
    $latestBlocked = Join-Path $temp 'latest-blocked-dotnet.json'
    '{"godot":"4.99.0","dotnet":"11.0"}' | Set-Content -LiteralPath $latestBlocked
    $c = Invoke-CanaryCopy (New-RepoCopy 'canary-dotnet-blocked') $latestBlocked
    if (-not $c.report -or @($c.report.passing | Where-Object name -eq 'dotnet').Count -or @($c.report.failing | Where-Object name -eq 'dotnet').Count) { $failures += "with Godot blocked, the canary should not try the .NET alone: $($c.text)" }
    $canaryDotnet = New-RepoCopy 'canary-dotnet'
    $c = Invoke-CanaryCopy $canaryDotnet $latestPatchDotnet
    if (-not $c.report -or (@($c.report.passing | ForEach-Object name | Sort-Object) -join ',') -ne 'dotnet,godot' -or
        (Get-Content -LiteralPath (Join-Path $canaryDotnet 'examples/csharp/game/Example.csproj') -Raw) -notmatch '<TargetFramework>net11\.0</TargetFramework>') {
        $failures += "the canary should pass and apply Godot and its .NET together: $($c.text)"
    }

    # The .NET alone does not move: it follows the Godot that needs it, and says so.
    $dotnetOnly = New-RepoCopy 'dotnet-only'
    $out = & pwsh -NoProfile -NonInteractive -File $tool -Root $dotnetOnly -LatestFile $latestAll -Apply -Only dotnet -Json 2>&1
    $r = if (-not $LASTEXITCODE) { try { ($out -join "`n") | ConvertFrom-Json } catch { $null } }
    if (-not $r -or @($r.changed).Count -ne 0 -or -not @($r.notes | Where-Object { $_ -match '\.NET 11\.0 is for Godot 4\.99\.0: not applied without the Godot update' })) { $failures += "a .NET update without its Godot should change nothing and say why: $($out -join ' ')" }
    $godotOnly = New-RepoCopy 'godot-only'
    $out = & pwsh -NoProfile -NonInteractive -File $tool -Root $godotOnly -LatestFile $latestAll -Apply -Only godot -Json 2>&1
    $r = if (-not $LASTEXITCODE) { try { ($out -join "`n") | ConvertFrom-Json } catch { $null } }
    if (-not $r -or -not @($r.notes | Where-Object { $_ -match 'Godot 4\.99\.0 needs \.NET 11\.0: apply the dotnet update with it' })) { $failures += "a Godot update without the .NET it needs should say so: $($out -join ' ')" }

    # A C# fixture on another Godot.NET.Sdk than the examples' does not move: a note says so, not silence.
    $odd = New-RepoCopy 'odd'
    $oddFile = Join-Path $odd 'tests/water-fixture-cs/WaterCs.csproj'
    [System.IO.File]::WriteAllText($oddFile, ([System.IO.File]::ReadAllText($oddFile) -replace 'Godot\.NET\.Sdk/[\d.]+', 'Godot.NET.Sdk/4.1.0'))
    $out = & pwsh -NoProfile -NonInteractive -File $tool -Root $odd -LatestFile $latest -Json 2>&1
    $r = try { ($out -join "`n") | ConvertFrom-Json } catch { $null }
    if (-not $r -or @($r.notes | Where-Object { $_ -match '^tests/water-fixture-cs/WaterCs\.csproj pins Godot\.NET\.Sdk/4\.1\.0' }).Count -ne 1) { $failures += "a fixture on another SDK should be noted: $($out -join ' ')" }

    # One pinned file moved away: a loud failure that names it.
    $broken = New-RepoCopy 'broken'
    Remove-Item -LiteralPath (Join-Path $broken 'evals/fix-score-bug/prompt.md')
    $out = & pwsh -NoProfile -NonInteractive -File $tool -Root $broken -LatestFile $latest -Apply -Json 2>&1
    $text = $out -join ' '
    if (-not $LASTEXITCODE) { $failures += "a missing pinned file should fail the update, but it exited 0: $text" }
    elseif ($text -notmatch 'evals/fix-score-bug/prompt\.md') { $failures += "the failure should name the missing file: $text" }

    # The current minor's own GUT release, after the kit used the previous minor's as a stand-in (Godot 4.8 on 4.7's
    # v9.7.1): only that minor's mapping moves, and the notes saying "no release yet" go.
    $standIn = New-RepoCopy 'stand-in'
    $setupPath = Join-Path $standIn 'ci/godot/lib/Setup.ps1'
    $skillPath = Join-Path $standIn '.agents/skills/godot-test-loop/SKILL.md'
    $kitMinor = ($current -split '\.')[0..1] -join '.'
    $m = ($kitMinor -split '\.')[1]
    $setupText = Get-Content -LiteralPath $setupPath -Raw
    $gutNow = [regex]::Match($setupText, "'\^4\\\.$m' \{ '(?<t>v[\d.]+)' \}").Groups['t'].Value
    if ($setupText -notmatch "No GUT release for Godot $([regex]::Escape($kitMinor)) yet") {
        # The kit has its minor's GUT already: plant the stand-in notes so the removal is tested all the same.
        $note = "# No GUT release for Godot $kitMinor yet: a stand-in (stand-in, verified)."
        $setupText = [regex]::Replace($setupText, "(?m)^(\s*)('\^4\\\.$m')", { param($g) "$($g.Groups[1].Value)$note`n$($g.Groups[1].Value)$($g.Groups[2].Value)" })
        Set-Content -LiteralPath $setupPath -Value $setupText -NoNewline
        $skillText = (Get-Content -LiteralPath $skillPath -Raw).Replace('keeps it in step when you upgrade Godot.', "keeps it in step when you upgrade Godot. No GUT release for Godot $kitMinor yet:`nthe previous one passes (stand-in).")
        Set-Content -LiteralPath $skillPath -Value $skillText -NoNewline
    }
    $latestOwn = Join-Path $temp 'latest-own.json'
    @{ godot = $current; gut = "v9.$m.98" } | ConvertTo-Json -Depth 2 | Set-Content -LiteralPath $latestOwn
    $out = & pwsh -NoProfile -NonInteractive -File $tool -Root $standIn -LatestFile $latestOwn -Apply -Only gut -Json 2>&1
    if ($LASTEXITCODE) { $failures += "the minor's own GUT release should apply: $($out -join ' ')" }
    else {
        $setupAfter = Get-Content -LiteralPath $setupPath -Raw
        $skillAfter = Get-Content -LiteralPath $skillPath -Raw
        if ($setupAfter -notmatch "'\^4\\\.$m' \{ 'v9\.$m\.98' \}") { $failures += "Setup.ps1 should map $kitMinor to v9.$m.98" }
        $older = [regex]::Matches($setupText, "'\^4\\\.(?<n>\d+)' \{ '(?<t>v[\d.]+)' \}") | Where-Object { $_.Groups['n'].Value -ne $m }
        foreach ($o in $older) { if (-not $setupAfter.Contains($o.Value)) { $failures += "the older mapping $($o.Value) should stay" } }
        if ($setupAfter -match 'No GUT release for Godot' -or $skillAfter -match 'No GUT release for Godot|stand-in') { $failures += 'the stand-in notes should be gone from Setup.ps1 and the godot-test-loop skill' }
        if ($skillAfter -notmatch "GUT: v9\.$m\.98 for Godot $([regex]::Escape($kitMinor)) \(") { $failures += "the skill should name v9.$m.98 for $kitMinor (was $gutNow): $([regex]::Match($skillAfter, 'GUT: [^\r\n]*').Value)" }
        if ($skillAfter -notmatch 'upgrade Godot\. An `addons/gut`') { $failures += "the skill's sentence after the note should follow on: $([regex]::Match($skillAfter, 'upgrade Godot[^\r\n]*').Value)" }
    }

    # A new Godot minor with its GUT release: GUT alone must not map the current minor to the new minor's release.
    $minorParts = $current -split '\.'
    $newMinor = "$($minorParts[0]).$([int]$minorParts[1] + 1)"
    $gutNew = "v9.$([int]$minorParts[1] + 1).0"
    $latestMinor = Join-Path $temp 'latest-minor.json'
    @{ godot = "$newMinor.0"; gut = $gutNew; 'gdUnit4.api' = '99.0.0' } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $latestMinor
    $gutOnly = New-RepoCopy 'gut-only'
    $setupBefore = Get-Content -LiteralPath (Join-Path $gutOnly 'ci/godot/lib/Setup.ps1') -Raw
    $out = & pwsh -NoProfile -NonInteractive -File $tool -Root $gutOnly -LatestFile $latestMinor -Apply -Only gut -Json 2>&1
    if ($LASTEXITCODE) { $failures += "GUT alone should exit 0: $($out -join ' ')" }
    else {
        $r = ($out -join "`n") | ConvertFrom-Json
        if ((Get-Content -LiteralPath (Join-Path $gutOnly 'ci/godot/lib/Setup.ps1') -Raw) -ne $setupBefore) { $failures += "GUT $gutNew alone should leave Setup.ps1's mapping alone: $(@($r.changed) -join ', ')" }
        if (-not (@($r.notes) -match "GUT $gutNew is for Godot $newMinor")) { $failures += "GUT alone should say why it was not applied: $(@($r.notes) -join ' | ')" }
    }

    # The canary with a pinned file missing: the rewrite fails, so the update fails instead of passing untouched.
    $canaryBroken = New-RepoCopy 'canary-broken'
    Remove-Item -LiteralPath (Join-Path $canaryBroken 'evals/fix-score-bug/prompt.md')
    & git -C $canaryBroken -c user.name=test -c user.email=test@example.com commit -qam 'pin gone'
    $c = Invoke-CanaryCopy $canaryBroken $latest
    $report = $c.report
    if (-not $report) { $failures += "the canary should report, not stop: $($c.text)" }
    else {
        $godotFailing = @($report.failing | Where-Object name -eq 'godot')
        if (@($report.passing).Count -or -not $godotFailing -or $godotFailing[0].problem -notmatch 'evals/fix-score-bug/prompt\.md') {
            $failures += "the canary should fail the Godot update over the missing pin: $($c.text)"
        }
    }

    # The canary with a Godot update that passes: godot-names.txt comes from the new Godot, and without one installed a
    # note says the file was not refreshed (no Godot here: -GodotDir is empty).
    $canaryNames = New-RepoCopy 'canary-names'
    $emptyGodots = Join-Path $temp 'no-godots'
    New-Item -ItemType Directory -Force $emptyGodots | Out-Null
    $errFile = Join-Path $temp 'canary-names.err'
    $out = & pwsh -NoProfile -NonInteractive -Command "& '$canary' -Root '$canaryNames' -LatestFile '$latest' -Projects @() -AddonSource '$script:AddonSource' -GodotDir '$emptyGodots'" 2>$errFile
    $report = try { ($out -join "`n") | ConvertFrom-Json } catch { $null }
    if (-not $report -or 'godot' -notin @($report.passing | ForEach-Object name) -or -not (@($report.notes) -match 'godot-names\.txt was not refreshed')) {
        $failures += "a passing Godot update with no Godot installed should say godot-names.txt was not refreshed: $($out -join ' ') $(Get-Content -LiteralPath $errFile -Raw)"
    } elseif (-not $report.reports.versionMentions -or $report.reports.versionMentions.PSObject.Properties['error'] -or @($report.reports.versionMentions.findings).Count -ne 0 -or
        $report.reports.engineClaims.error -notmatch 'engine claims were not checked') {
        $failures += "a passing Godot patch should report no version mentions, and engine claims not checked without the Godot: $($report.reports | ConvertTo-Json -Depth 6 -Compress)"
    }

    # A new minor that passes (with its GUT release) reports what it leaves for a person, without failing for it: the
    # lint finds the text that names the old minor as current. On Linux a stand-in "Godot 4.99" that prints nothing makes
    # the claims step itself fail: the update still passes, and the report says why.
    $canaryReports = New-RepoCopy 'canary-reports'
    $latestMinorGut = Join-Path $temp 'latest-minor-gut.json'
    '{"godot":"4.99.0","gut":"v9.99.0"}' | Set-Content -LiteralPath $latestMinorGut
    $stubGodots = $emptyGodots
    if ($IsLinux) {
        $stubGodots = Join-Path $temp 'stub-godots'
        New-Item -ItemType Directory -Force $stubGodots | Out-Null
        $stub = Join-Path $stubGodots 'Godot_v4.99-stable_linux.x86_64'
        [System.IO.File]::WriteAllText($stub, "#!/bin/sh`necho not a Godot`n")
        & chmod +x $stub
    }
    $out = & pwsh -NoProfile -NonInteractive -Command "& '$canary' -Root '$canaryReports' -LatestFile '$latestMinorGut' -Projects @() -AddonSource '$script:AddonSource' -GodotDir '$stubGodots'" 2>$errFile
    $report = try { ($out -join "`n") | ConvertFrom-Json } catch { $null }
    $mentions = if ($report -and $report.reports.versionMentions -and $report.reports.versionMentions.PSObject.Properties['findings']) { @($report.reports.versionMentions.findings) } else { @() }
    if (-not $report -or 'godot' -notin @($report.passing | ForEach-Object name) -or $mentions.Count -lt 10 -or -not $mentions[0].path -or -not $mentions[0].line) {
        $failures += "a new minor should pass and report the text naming the old minor ($($mentions.Count) findings): $(($out -join ' ').Substring(0, [Math]::Min(600, ($out -join ' ').Length)))"
    } elseif ($IsLinux -and "$($report.reports.engineClaims.error)" -notmatch 'could not check the claims: claims\.gd printed no facts') {
        $failures += "with a Godot that prints nothing, the update should still pass and the report say why: $($report.reports.engineClaims | ConvertTo-Json -Compress -Depth 4)"
    }

    # The canary with a new minor, its GUT release and a package update. The Godot rewrite fails (a Godot-only pin is
    # gone): GUT fails with it, as a pair, instead of passing alone, and only the package is applied.
    $canaryNoGodot = New-RepoCopy 'canary-no-godot'
    Remove-Item -LiteralPath (Join-Path $canaryNoGodot 'evals/fix-score-bug/prompt.md')
    & git -C $canaryNoGodot -c user.name=test -c user.email=test@example.com commit -qam 'pin gone'
    $c = Invoke-CanaryCopy $canaryNoGodot $latestMinor
    $report = $c.report
    if (-not $report) { $failures += "the canary should report, not stop: $($c.text)" }
    else {
        $passingNames = @($report.passing | ForEach-Object name)
        $failingNames = @($report.failing | ForEach-Object name | Sort-Object)
        if (($passingNames -join ',') -ne 'gdUnit4.api' -or ($failingNames -join ',') -ne 'godot,gut') { $failures += "GUT should fail with Godot, the package pass: $($c.text)" }
        if ((Get-Content -LiteralPath (Join-Path $canaryNoGodot 'ci/godot/lib/Setup.ps1') -Raw) -ne $setupBefore) { $failures += "Setup.ps1's GUT mapping should be left alone: $($c.text)" }
    }

    # aseprite-mcp's pins: a new commit and a new MCP SDK rewrite init's .mcp.json entry and its copy in docs/mcp.md.
    $initBefore = Get-Content -LiteralPath (Join-Path $root 'ci/godot/lib/Init.ps1') -Raw
    $oldCommit = [regex]::Match($initBefore, 'diivi/aseprite-mcp@(?<c>[0-9a-f]{40})').Groups['c'].Value
    $oldSdk = [regex]::Match($initBefore, "'mcp\[cli\]==(?<v>[\d.]+)'").Groups['v'].Value
    $newCommit = 'b' * 40
    $latestAse = Join-Path $temp 'latest-aseprite.json'
    @{ 'aseprite-mcp' = $newCommit; mcp = '1.31.0' } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $latestAse
    $ase = New-RepoCopy 'aseprite'
    $out = & pwsh -NoProfile -NonInteractive -File $tool -Root $ase -LatestFile $latestAse -Apply -Json 2>&1
    $r = if (-not $LASTEXITCODE) { try { ($out -join "`n") | ConvertFrom-Json } catch { $null } }
    if (-not $r -or $r.current.'aseprite-mcp' -ne $oldCommit -or $r.current.mcp -ne $oldSdk) { $failures += "the aseprite-mcp pins should be read from Init.ps1 ($oldCommit, $oldSdk): $($out -join ' ')" }
    else {
        foreach ($file in 'ci/godot/lib/Init.ps1', 'docs/mcp.md') {
            $text = Get-Content -LiteralPath (Join-Path $ase $file) -Raw
            if ($text -notmatch "diivi/aseprite-mcp@$newCommit" -or $text -notmatch 'mcp\[cli\]==1\.31\.0' -or $text -match $oldCommit) { $failures += "$file should carry the new aseprite-mcp commit and MCP SDK: $(@($r.changed) -join ', ')" }
        }
    }

    # The canary starts the server through a stand-in uvx: the new commit with the pinned SDK starts, an SDK that renamed
    # FastMCP does not, so the commit is proposed and the SDK fails with the server's own error.
    $fakeUvx = Join-Path $temp 'fake-uvx.ps1'
    Set-Content -LiteralPath $fakeUvx -Value @'
$joined = $args -join ' '
if ($joined -notmatch '^--from git\+https://github\.com/diivi/aseprite-mcp@[0-9a-f]{40} --with mcp\[cli\]==[\d.]+ python -c ') { 'unexpected arguments: ' + $joined; exit 2 }
if ($joined -match 'mcp\[cli\]==1\.99\.0') { "ImportError: cannot import name 'FastMCP' from 'mcp.server.fastmcp'"; exit 1 }
Write-Output '@@tools 123'
'@
    $latestBreak = Join-Path $temp 'latest-aseprite-break.json'
    @{ 'aseprite-mcp' = $newCommit; mcp = '1.99.0' } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $latestBreak
    $canaryAse = New-RepoCopy 'canary-aseprite'
    $errFile = Join-Path $temp 'canary-aseprite.err'
    $out = & pwsh -NoProfile -NonInteractive -Command "& '$canary' -Root '$canaryAse' -LatestFile '$latestBreak' -Projects @() -Uvx '$fakeUvx' -AddonSource '$script:AddonSource'" 2>$errFile
    $report = if (-not $LASTEXITCODE) { try { ($out -join "`n") | ConvertFrom-Json } catch { $null } }
    $text = "exit ${LASTEXITCODE}: $($out -join ' ') $(Get-Content -LiteralPath $errFile -Raw)"
    if (-not $report) { $failures += "the canary should report on the aseprite-mcp pins: $text" }
    else {
        $sdkFailing = @($report.failing | Where-Object name -eq 'mcp')
        if ((@($report.passing | ForEach-Object name) -join ',') -ne 'aseprite-mcp' -or -not $sdkFailing -or $sdkFailing[0].problem -notmatch 'FastMCP') {
            $failures += "the new commit should pass and the breaking SDK fail with the server's error: $text"
        }
        $init = Get-Content -LiteralPath (Join-Path $canaryAse 'ci/godot/lib/Init.ps1') -Raw
        if ($init -notmatch "aseprite-mcp@$newCommit" -or $init -notmatch "mcp\[cli\]==$([regex]::Escape($oldSdk))'") { $failures += "only the commit should be left applied: $text" }
    }
    # No uvx at all: the pins are not proposed untried.
    $canaryNoUvx = New-RepoCopy 'canary-no-uvx'
    $out = & pwsh -NoProfile -NonInteractive -Command "& '$canary' -Root '$canaryNoUvx' -LatestFile '$latestAse' -Projects @() -Uvx '$(Join-Path $temp 'no-such-uvx')' -AddonSource '$script:AddonSource'" 2>$null
    $report = if (-not $LASTEXITCODE) { try { ($out -join "`n") | ConvertFrom-Json } catch { $null } }
    if (-not $report -or @($report.passing).Count -or @($report.failing | Where-Object { $_.problem -match 'was not found' }).Count -ne 2) { $failures += "without uvx both aseprite-mcp pins should fail, saying uvx is missing: $($out -join ' ')" }

    # The add-on status list: with no version update, a moved add-on is still applied and reported, and one that needs a
    # person is listed under addons.review.
    $canaryAddons = New-RepoCopy 'canary-addons'
    $moved = New-AddonSource (Join-Path $temp 'addons-moved.json') @{ 'Moonzel/Godot-PerfBullets' = @{ head = 'd' * 40 } }
    $latestNone = Join-Path $temp 'latest-none.json'
    '{}' | Set-Content -LiteralPath $latestNone
    $out = & pwsh -NoProfile -NonInteractive -Command "& '$canary' -Root '$canaryAddons' -LatestFile '$latestNone' -Projects @() -AddonSource '$moved'" 2>$null
    $report = if (-not $LASTEXITCODE) { try { ($out -join "`n") | ConvertFrom-Json } catch { $null } }
    if (-not $report -or (@($report.addons.updates | ForEach-Object { "$($_.id).$($_.field)" }) -join ',') -ne 'godot-perfbullets.head' -or
        (@($report.addons.review | ForEach-Object id) -join ',') -ne 'godot-perfbullets' -or 'ci/godot/addons-status.json' -notin @($report.changed) -or
        @($report.passing).Count -or (Get-Content -LiteralPath (Join-Path $canaryAddons 'ci/godot/addons-status.json') -Raw) -notmatch ('d' * 40)) {
        $failures += "the canary should apply and report the add-on that moved: $($out -join ' ')"
    }

    # The Claude Code CLI and uv the workflows install: read from the workflows, rewritten in every file that installs them,
    # proposed by the canary without a trial (nothing runs the CLI there).
    # What init writes: the npx servers at the versions pinned in Init.ps1, and the addon step naming the same version.
    $mcpGame = Join-Path $temp 'mcp-game'
    Copy-Item -LiteralPath (Join-Path $root 'examples/gdscript') -Destination $mcpGame -Recurse
    $initOut = & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') init -Mcp godot-mcp -McpDiagnostics -Project $mcpGame 2>&1
    $mcpFile = Join-Path $mcpGame '.mcp.json'
    $servers = if (Test-Path -LiteralPath $mcpFile) { (Get-Content -LiteralPath $mcpFile -Raw | ConvertFrom-Json).mcpServers } else { $null }
    $initPins = Get-Content -LiteralPath (Join-Path $root 'ci/godot/lib/Init.ps1') -Raw
    $godotMcpPin = [regex]::Match($initPins, '@satelliteoflove/godot-mcp@(?<v>[\d.]+)').Groups['v'].Value
    $miniPin = [regex]::Match($initPins, '@ryanmazzolini/minimal-godot-mcp@(?<v>[\d.]+)').Groups['v'].Value
    if (-not $servers -or -not $godotMcpPin -or -not $miniPin -or @($servers.'godot-mcp'.args)[-1] -ne "@satelliteoflove/godot-mcp@$godotMcpPin" -or @($servers.'minimal-godot-mcp'.args)[-1] -ne "@ryanmazzolini/minimal-godot-mcp@$miniPin") {
        $failures += "init should write both npx servers at their pinned versions ($godotMcpPin, $miniPin): $($initOut -join ' ')"
    }
    if (($initOut -join "`n") -notmatch [regex]::Escape("npx @satelliteoflove/godot-mcp@$godotMcpPin --install-addon")) { $failures += "init's addon step should name the pinned version: $($initOut -join ' ')" }
    $toolOld = (Get-Content -LiteralPath (Join-Path $root '.github/workflows/evals.yml') -Raw)
    $cliOld = [regex]::Match($toolOld, 'npm install -g @anthropic-ai/claude-code@(?<v>[\d.]+)').Groups['v'].Value
    $uvOld = [regex]::Match((Get-Content -LiteralPath (Join-Path $root '.github/workflows/canary.yml') -Raw), 'pipx install uv==(?<v>[\d.]+)').Groups['v'].Value
    $latestTools = Join-Path $temp 'latest-tools.json'
    @{ 'claude-code' = '9.8.7'; uv = '9.8.6'; 'godot-mcp' = '9.1.0'; 'minimal-godot-mcp' = '9.2.0' } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $latestTools
    $toolCopy = New-RepoCopy 'tools'
    $c = Invoke-CanaryCopy $toolCopy $latestTools
    if (-not $cliOld -or -not $uvOld -or -not $c.report) { $failures += "the CLI and uv pins should be read from the workflows ($cliOld, $uvOld): $($c.text)" }
    elseif ((@($c.report.passing | ForEach-Object name | Sort-Object) -join ',') -ne 'claude-code,godot-mcp,minimal-godot-mcp,uv') { $failures += "the canary should propose the four tool pins: $($c.text)" }
    else {
        $allText = foreach ($f in '.github/workflows/evals.yml', '.github/workflows/token-benchmark.yml', '.github/workflows/canary.yml') { Get-Content -LiteralPath (Join-Path $toolCopy $f) -Raw }
        $joined = $allText -join "`n"
        if ([regex]::Matches($joined, 'claude-code@9\.8\.7').Count -ne 3 -or $joined -notmatch 'uv==9\.8\.6' -or $joined -match [regex]::Escape("claude-code@$cliOld") -or $joined -match [regex]::Escape("uv==$uvOld")) {
            $failures += 'the three CLI installs and the uv install should all carry the new versions and none the old'
        }
        foreach ($file in 'ci/godot/lib/Init.ps1', 'docs/mcp.md') {
            $text = Get-Content -LiteralPath (Join-Path $toolCopy $file) -Raw
            if ($text -notmatch '@satelliteoflove/godot-mcp@9\.1\.0' -or $text -notmatch '@ryanmazzolini/minimal-godot-mcp@9\.2\.0') { $failures += "$file should carry the new npx server versions" }
        }
    }
} finally {
    Remove-Item -Recurse -Force $temp -ErrorAction SilentlyContinue
}

if ($failures) { $failures | ForEach-Object { Write-Host "FAIL $_" -ForegroundColor Red }; exit 1 }
Write-Host 'Update-Versions -Apply rewrites every pinned file (the C# fixtures too), fails naming a pinned file that is missing, and keeps a new minor''s GUT release for that Godot; the canary fails a rewrite that fails, and pairs Godot with its GUT; aseprite-mcp''s commit and MCP SDK move together with docs/mcp.md, and the canary starts the server before proposing them; it applies and reports add-ons that moved'
# Some updates failed on purpose; GitHub's pwsh wrapper would exit with their code.
exit 0
