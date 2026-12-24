#!/usr/bin/env pwsh
# What a change needs of the Self-test workflow. Run by its `changes` job and by tests/Test-SelectJobs.ps1, which holds it
# to the rules below. Outputs, for every job that can be skipped, `<job>=true|false`, plus `pairs` (the staged programme's
# genre and language pairs to check, as JSON), `full` and `all`.
#
# Everything runs (every job, every written pair, the steps kept for the nightly run) when the event is workflow_dispatch
# or the nightly schedule, and when the base commit cannot be fetched or compared: rather skip nothing than
# a check. A push to main runs every job but the Mac's, but of the pairs only the sample and the changed ones (below). On a pull request, from the files it changes against its base:
#   lint        always: it holds every test that needs no Godot, and the tests that read the docs.
#   plan        always: the plan's self-test (tests/Test-Plan.ps1), out of lint for its length.
#   local-macos never, whatever changed, nor on a push to main: GitHub often has no free Mac. The workflow runs it nightly and by hand.
#   docs only   (docs/ except docs/json.md, Markdown outside the skills, subagents and templates, site/, the licence files)
#               runs nothing else.
#   the workflow
#               is compared with the base job by job: a changed or new job runs, and a change outside the jobs, to the
#               changes job or to a job this script does not know runs every job. So does a base that cannot be read.
#   job-patterns.json
#               (the files each job exercises, beside this script) is compared the same way: a changed entry runs its job.
#   shared core (the workflow's actions and scripts, hyperdot.ps1, Common, Runners, Setup, Detect and Report, validate
#               and flows, the examples) runs every job but the field test, which follows the benchmark's code, its own
#               tests and the workflow's scripts (the nightly run checks it against the rest).
#   otherwise   each job runs for the files it exercises (job-patterns.json), for the tests it runs (read from the
#               workflow: tests/Test-X.ps1 for a job that names it, and a fixture folder or helper for the jobs of the
#               tests that name it; a file no test names runs every job), and for nothing else.
# The staged programme's pairs: a pair whose game folder changed runs (benchmark/games/<genre>/<language>/, or a file of the
# genre outside both language folders that is not prose); a change to the check's own code (benchmark/templates/,
# GameProgramme.ps1, game-programme.json, tests/Test-GameProgramme.ps1, its job in the workflow, this script) runs a sample of three pairs:
# platformer in C# (it caught a git race on release-stage games), arena in GDScript (it caught an ENet race) and cards in
# GDScript, a third genre. A push to main runs the sample and the pairs whose game changed since the last commit of main with
# a green run (Get-PushBase.ps1). The nightly run checks every pair, and so does a push while a release is pending: that
# script then gives no base, so nothing is released without them.
#
# -Files stands in for the changed files (the tests give them; the workflow lets git list them against -Base). The workflow
# and the table are still compared through git, HEAD against -Base.
# -Json prints the result; otherwise it is appended to $GITHUB_OUTPUT, with a ::notice::.
param(
    [string]$EventName = $env:GITHUB_EVENT_NAME,
    [string]$Base = $env:BASE,
    [string[]]$Files,
    [string]$Root = (Split-Path (Split-Path $PSScriptRoot)),
    [switch]$Json
)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

# The jobs a change can skip; lint, plan and coverage always run, and local-macos only in the nightly run and by hand.
$gated = 'zero-config', 'csharp', 'explicit-runners', 'action', 'local-windows', 'init', 'measure', 'game-benchmark', 'field-test', 'web'

# Scripts of .github/scripts/ that belong to no job: the release workflows', the token benchmark workflow's and the nightly
# run's guard (run by the changes job, it decides nothing about jobs) and the table of job times, held by lint.
$ownScripts = 'Stop-CoveredNightly\.ps1|Show-JobTimes\.ps1|Get-ChangelogSection\.ps1|Test-MajorTagMove\.ps1|Update-ReleasePr\.ps1|Get-PendingRelease\.ps1|Get-BenchmarkMinutes\.ps1'

$sample = @(@{ genre = 'platformer'; language = 'csharp' }, @{ genre = 'arena'; language = 'gdscript' }, @{ genre = 'cards'; language = 'gdscript' })
$pairsCode = '^benchmark/templates/|^benchmark/(GameProgramme\.ps1|game-programme\.json)$|^tests/Test-GameProgramme\.ps1$|^\.github/scripts/(?!job-patterns\.json|' + $ownScripts + ')'

# Compared with the base by content, so they are in neither list of patterns here (Get-WorkflowJobs, Get-TableJobs).
$workflowFile = '.github/workflows/self-test.yml'
$tableFile = '.github/scripts/job-patterns.json'

# Used by every job, so a change to them runs every job. (The release workflow and its changelog script belong to no job:
# a change to them runs lint, which holds their test.)
$core = ('^\.github/(actions/|scripts/(?!' + $ownScripts + '))'), '^ci/godot/hyperdot\.ps1$',
    '^ci/godot/lib/(Common|Runners|Setup|Detect|Report)\.ps1$', '^ci/godot/tools/(validate|validate_logger|flows|flow_player)\.gd$',
    '^examples/', '^\.gdignore$', '^ci/godot/\.gdignore$'
# The files each job exercises, as regular expressions. A lib or tool a job starts belongs in its entry.
$patterns = Get-Content -Raw -LiteralPath (Join-Path $Root $tableFile) | ConvertFrom-Json -AsHashtable
foreach ($job in $gated) { if (-not $patterns.ContainsKey($job)) { throw "$tableFile has no entry for the job $job" } }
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


# One file of a commit, or $null when git does not have it. (The step ends with git's exit code otherwise.)
function Get-Committed([string]$Commit, [string]$File) {
    $lines = @(git -C $Root show "$($Commit):$File" 2>$null)
    $found = $LASTEXITCODE -eq 0
    $global:LASTEXITCODE = 0
    if ($found) { return ($lines -join "`n") }
}

# The workflow cut into its jobs, and '' for everything outside them. A comment at a job's own indent or less belongs to no
# job and is left out, as are the blank lines a block ends with; the rest is kept, since it can be a line of a script.
function Split-Workflow([string]$Text) {
    $parts = @{ '' = [System.Text.StringBuilder]::new() }
    $part = ''; $inJobs = $false
    foreach ($line in $Text -split '\r?\n') {
        if ($line -match '^ {0,2}#') { continue }
        if ($line -match '^\S') { $inJobs = $line -match '^jobs:'; $part = '' }
        elseif ($inJobs -and $line -match '^  (?<name>[^\s:]+)\s*:') { $part = $Matches.name; $parts[$part] = [System.Text.StringBuilder]::new() }
        [void]$parts[$part].Append($line).Append("`n")
    }
    $jobs = @{}
    foreach ($key in $parts.Keys) { $jobs[$key] = $parts[$key].ToString().TrimEnd() }
    return $jobs
}

# The skippable jobs a job's block names in `needs`, on one line or as a list.
function Get-NeededJobs([string]$Block) {
    $needs = [regex]::Match($Block, '(?m)^    needs\s*:.*(\n {4,}-.*|\n {5,}.*)*').Value
    return @($gated | Where-Object { $needs -match "(?<![\w-])$_(?![\w-])" })
}

# What a change to the workflow runs: @{ every = every job and the sample of pairs; jobs = the gated jobs; pairs = the sample }.
function Get-WorkflowJobs {
    $before = Get-Committed $Base $workflowFile
    $after = Get-Committed 'HEAD' $workflowFile
    if (-not $before -or -not $after) { return @{ every = $true; jobs = $gated; pairs = $true } }
    $old = Split-Workflow $before; $new = Split-Workflow $after
    $changedParts = @($new.Keys | Where-Object { -not $old.ContainsKey($_) -or -not [string]::Equals($old[$_], $new[$_], 'Ordinal') })
    # lint, plan and coverage run on every pull request, and local-macos on none. An anchor or alias (&name, *name) ties a job to others, and a job
    # that needs another skippable one is skipped with it.
    $known = $gated + 'lint', 'plan', 'coverage', 'local-macos', 'game-programme'
    $every = @($changedParts | Where-Object { $_ -notin $known -or "$($old[$_])`n$($new[$_])" -match '(?m)(^|[\s\[{,])[&*]\w' -or ($_ -ne 'coverage' -and (Get-NeededJobs $new[$_])) }).Count -gt 0
    if ($every) { return @{ every = $true; jobs = $gated; pairs = $true } }
    return @{ every = $false; jobs = @($gated | Where-Object { $_ -in $changedParts }); pairs = 'game-programme' -in $changedParts }
}

# The gated jobs whose entry in the table changed; every job when the base has no table to compare with.
function Get-TableJobs {
    $before = Get-Committed $Base $tableFile
    $old = try { if ($before) { $before | ConvertFrom-Json -AsHashtable } } catch { $null }
    if ($old -isnot [System.Collections.IDictionary]) { return $gated }
    return @($gated | Where-Object { -not $old.ContainsKey($_) -or -not [string]::Equals((@($old[$_]) -join "`n"), (@($patterns[$_]) -join "`n"), 'Ordinal') })
}

# The gated jobs one changed file (not documentation) runs. The field test follows the workflow and its scripts, not the rest
# of the shared core: the nightly run checks it against the rest.
function Get-FileJobs([string]$File) {
    if ($File -ceq $workflowFile) { return $workflowChange.jobs }
    if ($File -ceq $tableFile) { return Get-TableJobs }
    $shared = @($core | Where-Object { $File -match $_ }).Count -gt 0
    $forFieldTest = $File -match ('^\.github/scripts/(?!' + $ownScripts + ')')
    $testJobs = if ($File -match '^tests/') { Get-TestJobs $File } else { @() }
    foreach ($job in $gated) {
        if ($shared -and ($job -ne 'field-test' -or $forFieldTest)) { $job; continue }
        if (@($patterns[$job] | Where-Object { $File -match $_ }).Count -gt 0) { $job; continue }
        if ($File -match '^tests/' -and ($null -eq $testJobs -or $job -in $testJobs)) { $job }
    }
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

$workflowChange = if (-not $full -and $changed -ccontains $workflowFile) { Get-WorkflowJobs } else { @{ every = $false; jobs = @(); pairs = $false } }

$run = [ordered]@{}
foreach ($job in $gated) { $run[$job] = $full }
if (-not $full) {
    $code = @($changed | Where-Object { -not (Test-Documentation $_) })
    foreach ($file in $code) { foreach ($job in @(Get-FileJobs $file)) { $run[$job] = $true } }
}
$sampled = -not $allPairs -and ($push -or $workflowChange.pairs -or @($changed | Where-Object { $_ -match $pairsCode }).Count -gt 0)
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
    elseif ($full) { 'a push to main: every job but the Mac''s, and of the staged programme a sample and the games that changed' }
    elseif ($sampled) { 'a sample of the staged programme, as only its own code changed' } else { 'what the changed files exercise' }
Write-Host "::notice::Self-test runs $($gated.Count - $skipped.Count) of $($gated.Count) skippable jobs ($why)$(if ($skipped) { "; skipped: $($skipped -join ', ')" }) and $($pairs.Count) of $($written.Count) staged-programme pairs"
