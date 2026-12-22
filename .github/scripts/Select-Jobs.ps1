#!/usr/bin/env pwsh
# What a change needs of the Self-test workflow. Run by its `changes` job and by tests/Test-SelectJobs.ps1, which holds it
# to the rules below. Outputs, for every job that can be skipped, `<job>=true|false`, plus `pairs` (the staged programme's
# genre and language pairs to check, as JSON), `full` and `all`.
#
# Everything runs (every job, every written pair, the steps kept for the nightly run) when the event is workflow_dispatch
# or the nightly schedule, and when the base commit cannot be fetched or compared: rather skip nothing than
# a check. A push to main runs every job, but of the pairs only the sample and the changed ones (below). On a pull request, from the files it changes against its base:
#   lint        always: it holds every test that needs no Godot, and the tests that read the docs.
#   plan        always: the plan's self-test (tests/Test-Plan.ps1), out of lint for its length.
#   docs only   (docs/ except docs/json.md, Markdown outside the skills, subagents and templates, site/, the licence files)
#               runs nothing else.
#   shared core (the workflow, its actions and scripts, hyperdot.ps1, Common, Runners, Setup, Detect and Report, validate
#               and flows, the examples) runs every job but the field test, which follows the benchmark's code, its own
#               tests and the workflow (the nightly run checks it against the rest).
#   otherwise   each job runs for the files it exercises (the patterns below), for the tests it runs (read from the
#               workflow: tests/Test-X.ps1 for a job that names it, and a fixture folder or helper for the jobs of the
#               tests that name it; a file no test names runs every job), and for nothing else.
# The staged programme's pairs: a pair whose game folder changed runs (benchmark/games/<genre>/<language>/, or a file of the
# genre outside both language folders that is not prose); a change to the check's own code (benchmark/templates/,
# GameProgramme.ps1, game-programme.json, tests/Test-GameProgramme.ps1, this script) runs a sample of three pairs:
# platformer in C# (it caught a git race on release-stage games), arena in GDScript (it caught an ENet race) and cards in
# GDScript, a third genre. A push to main runs the sample and the pairs whose game changed since the last commit of main with
# a green run (Get-PushBase.ps1). The nightly run checks every pair, and so does a push while a release is pending: that
# script then gives no base, so nothing is released without them.
#
# -Files stands in for the changed files (the tests give them; the workflow lets git list them against -Base).
# -Json prints the result; otherwise it is appended to $GITHUB_OUTPUT, with a ::notice::.
param(
    [string]$EventName = $env:GITHUB_EVENT_NAME,
    [string]$Base = $env:BASE,
    [string[]]$Files,
    [string]$Root = (Split-Path (Split-Path $PSScriptRoot)),
    [switch]$Json,
    # Instead of a selection: every tracked file that is not documentation, under each job that a change to it alone would run
    # (JSON: job -> files). The input hash of .github/scripts/Get-InputHash.ps1 is a hash of these files.
    [switch]$Inputs
)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

# The jobs a change can skip; lint, plan and coverage always run.
$gated = 'zero-config', 'csharp', 'explicit-runners', 'action', 'local-windows', 'local-macos', 'init', 'measure', 'game-benchmark', 'field-test', 'web'

# Scripts of .github/scripts/ that belong to no job: the release workflows', the token benchmark workflow's and the nightly
# run's guard (run by the changes job, it decides nothing about jobs), held by lint.
$ownScripts = 'Stop-CoveredNightly\.ps1|Get-ChangelogSection\.ps1|Test-MajorTagMove\.ps1|Update-ReleasePr\.ps1|Get-PendingRelease\.ps1|Get-BenchmarkMinutes\.ps1'

$sample = @(@{ genre = 'platformer'; language = 'csharp' }, @{ genre = 'arena'; language = 'gdscript' }, @{ genre = 'cards'; language = 'gdscript' })
$pairsCode = '^benchmark/templates/|^benchmark/(GameProgramme\.ps1|game-programme\.json)$|^tests/Test-GameProgramme\.ps1$|^\.github/(workflows/self-test\.yml|scripts/(?!' + $ownScripts + '))'

# Used by every job, so a change to them runs every job. (The release workflow and its changelog script belong to no job:
# a change to them runs lint, which holds their test.)
$core = ('^\.github/(workflows/self-test\.yml|actions/|scripts/(?!' + $ownScripts + '))'), '^ci/godot/hyperdot\.ps1$',
    '^ci/godot/lib/(Common|Runners|Setup|Detect|Report)\.ps1$', '^ci/godot/tools/(validate|validate_logger|flows|flow_player)\.gd$',
    '^examples/', '^\.gdignore$', '^ci/godot/\.gdignore$'
function Get-LibPattern([string[]]$Names) { return '^ci/godot/lib/(' + ($Names -join '|') + ')\.ps1$' }
$measureLibs = Get-LibPattern 'Measure', 'Audio', 'SoundUsage', 'SoundStyle', 'TextSize', 'Layout', 'Deck', 'Palette', 'ShotCompare', 'Playthrough', 'Soak', 'Credits', 'Localization', 'Clip', 'Art', 'Juice', 'Placement', 'Runners'
# What a game's own checks and doctor reach: every lib except the ones for sounds, trailers, plans, the web and help.
$gameLibs = Get-LibPattern 'Doctor', 'Context', 'Addons', 'Architecture', 'Assets', 'Juice', 'Playthrough', 'Placement', 'Soak', 'Platforms', 'Steam', 'Store', 'Audio', 'SoundUsage', 'SoundStyle', 'Localization', 'Data', 'Measure', 'Version', 'Art'
$patterns = @{
    'zero-config' = '^ci/godot/', '^\.github/workflows/godot\.yml$'
    'init'        = '^ci/godot/', '^hooks/', '^agents/', '^\.agents/', '^\.claude-plugin/'
    'measure'     = $measureLibs, '^ci/godot/tools/(bench|shot|textsize|text_fonts|layout|notices|glyphs|Palette|editcheck|meshes|mix|run|run_marker|stage|placement|styles|validate|flows|flow_player)\.(gd|cs)$', '^hooks/edit-check\.ps1$', '^docs/json\.md$', '^\.agents/skills/(materials|lighting|godot-shaders-vfx|performance|game-audio|look|world|asset-pipeline|procgen|physics)/', '^docs/addons\.md$', '^ci/godot/templates/(reflection|post|water|audio|world|geometry|atmosphere|foliage|physics)/'
    'web'         = (Get-LibPattern 'Web', 'BuildSize', 'Measure', 'Platforms'), '^ci/godot/tools/(web-smoke\.mjs|bench\.gd|shot\.gd|stage\.gd)$'
    'field-test'  = '^benchmark/(?!games/)'
    'game-benchmark' = '^benchmark/(?!games/)', $gameLibs
}
$patterns['csharp'] = $patterns['zero-config']; $patterns['explicit-runners'] = $patterns['zero-config']
$patterns['action'] = $patterns['zero-config']; $patterns['local-windows'] = $patterns['zero-config']
# On a Mac only what differs there: installing Godot and the flows' user folder (Setup and Runners are in the shared core).
$patterns['local-macos'] = @('^ci/godot/tools/(flows|flow_player|run|run_marker|stage)\.gd$')
# The jobs that run the kit on the examples take any kit change; the others the libs and tools they exercise.

function Test-Documentation([string]$File) {
    if ($File -match '^docs/json\.md$') { return $false }       # Test-ErrorCodes reads the table of codes
    if ($File -match '^(\.agents/|agents/|ci/godot/templates/)') { return $false }   # skills, subagents and templates are shipped
    return $File -match '^docs/' -or $File -match '\.md$' -or $File -match '^site/' -or $File -match '^(LICENSE|NOTICE|CODEOWNERS)$'
}

# The jobs of the workflow and the text of each, to find the jobs that run a test.
$workflow = Get-Content -LiteralPath (Join-Path $Root '.github/workflows/self-test.yml')
$blocks = [ordered]@{}
$name = $null
foreach ($line in $workflow) {
    if ($line -match '^jobs:\s*$') { $blocks = [ordered]@{}; $name = ''; continue }
    if ($null -eq $name -or $line -match '^\s*#') { continue }   # a comment above the next job belongs to it
    if ($line -match '^  ([a-z][a-z0-9-]*):\s*$') { $name = $Matches[1]; $blocks[$name] = [System.Text.StringBuilder]::new(); continue }
    if ($name) { [void]$blocks[$name].AppendLine($line) }
}
$blockText = [ordered]@{}
foreach ($key in $blocks.Keys) { $blockText[$key] = $blocks[$key].ToString() }

# The test scripts and their text, read once.
$testScripts = @(Get-ChildItem -LiteralPath (Join-Path $Root 'tests') -Filter 'Test-*.ps1' -File -ErrorAction SilentlyContinue | ForEach-Object { [pscustomobject]@{ Name = $_.Name; Text = [System.IO.File]::ReadAllText($_.FullName) } })

# The jobs a changed file under tests/ runs, or $null when nothing names it.
function Get-TestJobs([string]$File) {
    $parts = $File -split '/'
    $key = if ($parts.Count -gt 2) { $parts[1] } else { $parts[-1] }
    $mention = [regex]::Escape($key)
    $found = [System.Collections.Generic.HashSet[string]]::new()
    $named = $false
    foreach ($job in $blockText.Keys) { if ($blockText[$job] -match "tests/$mention") { $named = $true; [void]$found.Add($job) } }
    # A fixture or a helper is named by test scripts, whose jobs run it (a test script is named by its jobs above).
    if ($parts.Count -gt 2 -or $key -notmatch '^Test-.*\.ps1$') {
        foreach ($test in $testScripts) {
            if ($test.Text.Contains($key)) {
                $named = $true
                foreach ($job in $blockText.Keys) { if ($blockText[$job] -match "tests/$([regex]::Escape($test.Name))") { [void]$found.Add($job) } }
            }
        }
    }
    if (-not $named) { return $null }
    return @($found)
}


# The gated jobs one changed file (not documentation) runs. The field test follows the workflow and its scripts, not the rest
# of the shared core: the nightly run checks it against the rest.
function Get-FileJobs([string]$File) {
    $shared = @($core | Where-Object { $File -match $_ }).Count -gt 0
    $forFieldTest = $File -match ('^\.github/(workflows/self-test\.yml|scripts/(?!' + $ownScripts + '))')
    $testJobs = if ($File -match '^tests/') { Get-TestJobs $File } else { @() }
    foreach ($job in $gated) {
        if ($shared -and ($job -ne 'field-test' -or $forFieldTest)) { $job; continue }
        if (@($patterns[$job] | Where-Object { $File -match $_ }).Count -gt 0) { $job; continue }
        if ($File -match '^tests/' -and ($null -eq $testJobs -or $job -in $testJobs)) { $job }
    }
}

if ($Inputs) {
    $sets = [ordered]@{}
    foreach ($job in $gated) { $sets[$job] = [System.Collections.Generic.List[string]]::new() }
    # (-z: git prints a non-ASCII name in quotes and octal otherwise, and no regex below would match it.)
    $tracked = (& git -C $Root ls-files -z) -join ''
    if ($LASTEXITCODE -ne 0) { throw 'git ls-files failed' }
    foreach ($file in $tracked.Split([char]0, [System.StringSplitOptions]::RemoveEmptyEntries)) {
        if (Test-Documentation $file) { continue }
        foreach ($job in @(Get-FileJobs $file)) { $sets[$job].Add($file) }
    }
    $out = [ordered]@{}; foreach ($job in $gated) { $out[$job] = @($sets[$job]) }
    ConvertTo-Json -InputObject $out -Depth 4
    return
}

$spec = Get-Content -Raw -LiteralPath (Join-Path $Root 'benchmark/game-programme.json') | ConvertFrom-Json
$written = @(foreach ($g in $spec.programme.genres) { foreach ($l in $g.languages) {
    if (Test-Path -LiteralPath (Join-Path $Root "benchmark/games/$($g.id)/$l")) { [ordered]@{ genre = $g.id; language = $l } } } })

# Every pair, unless this is a pull request or a push whose changed files could be listed; every job, unless it is such a
# pull request.
$push = $EventName -eq 'push'
$allPairs = $EventName -notin 'pull_request', 'push' -or -not $Base -or $Base -match '^0+$'
$changed = @()
if (-not $allPairs) {
    if ($PSBoundParameters.ContainsKey('Files')) {
        # (-File hands a comma list over as one string.)
        $changed = @($Files | ForEach-Object { $_ -split ',' } | Where-Object { $_ })
    } else {
        git -C $Root fetch -q --depth=1 origin $Base 2>$null
        # -z: a non-ASCII name is listed as it is, not quoted. --no-renames: a file moved out of a gated path lists its old path.
        $listed = (& git -C $Root diff --name-only --no-renames -z $Base HEAD 2>$null) -join ''
        # Not fetched (a force push, a deleted base): check everything rather than skip. (The step ends with git's exit code
        # otherwise, and a failed `changes` job skips the jobs that need it.)
        if ($LASTEXITCODE -ne 0) { $allPairs = $true; $global:LASTEXITCODE = 0 } else { $changed = @($listed.Split([char]0, [System.StringSplitOptions]::RemoveEmptyEntries)) }
    }
}

$full = $push -or $allPairs

$run = [ordered]@{}
foreach ($job in $gated) { $run[$job] = $full }
if (-not $full) {
    $code = @($changed | Where-Object { -not (Test-Documentation $_) })
    foreach ($file in $code) { foreach ($job in @(Get-FileJobs $file)) { $run[$job] = $true } }
}
$sampled = -not $allPairs -and ($push -or @($changed | Where-Object { $_ -match $pairsCode }).Count -gt 0)
$pairs = @(foreach ($p in $written) {
    # A pair changed when its language's folder did, or a file of the genre outside both languages that is not prose (its
    # DESIGN.md is read by people, not by the check).
    $mine = "^benchmark/games/$($p.genre)/($($p.language)/|(?!gdscript/|csharp/).*(?<!\.md)$)"
    $inSample = $sampled -and @($sample | Where-Object { $_.genre -eq $p.genre -and $_.language -eq $p.language }).Count -gt 0
    if ($allPairs -or $inSample -or @($changed | Where-Object { $_ -match $mine }).Count -gt 0) { $p } })

$result = [ordered]@{ full = $full }
foreach ($job in $gated) { $result[$job] = $run[$job] }
$result['all'] = @($gated | Where-Object { -not $run[$_] }).Count -eq 0
$result['pairs'] = $pairs
if ($Json) { $result | ConvertTo-Json -Depth 4; return }

if ($env:GITHUB_OUTPUT) {
    foreach ($key in $result.Keys) {
        $value = if ($key -eq 'pairs') { ConvertTo-Json -Depth 10 -InputObject $pairs -Compress } else { "$($result[$key])".ToLowerInvariant() }
        "$key=$value" >> $env:GITHUB_OUTPUT
    }
}
$skipped = @($gated | Where-Object { -not $run[$_] })
$why = if ($full -and $allPairs) { 'everything: a nightly run, a release, a run started by hand, or a base that could not be compared' }
    elseif ($full) { 'a push to main: every job, and of the staged programme a sample and the games that changed' }
    elseif ($sampled) { 'a sample of the staged programme, as only its own code changed' } else { 'what the changed files exercise' }
Write-Host "::notice::Self-test runs $($gated.Count - $skipped.Count) of $($gated.Count) skippable jobs ($why)$(if ($skipped) { "; skipped: $($skipped -join ', ')" }) and $($pairs.Count) of $($written.Count) staged-programme pairs"
