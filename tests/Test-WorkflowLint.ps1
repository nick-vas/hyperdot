#!/usr/bin/env pwsh
# Static checks of the workflows (they cannot run here): the YAML is read as text and each property below must hold.
#   self-test.yml   a pull request's concurrency group is its number, not its branch name (two forks can share a branch name);
#                   merges to main share one group, a release merge, a nightly and a manual run have their own;
#                   a nightly run that another run of its commit covers cancels itself (Stop-CoveredNightly.ps1, on made-up
#                   runs), and coverage skips a cancelled run
#   godot.yml       `release` with no export preset fails loudly, and the release job needs a successful export
#   canary.yml      the job that runs upstream code has no write permission, no token and no stored credentials; the job that
#                   has them runs none of that code
#   release.yml     the version and the major tag are matched whole (\A..\z: `$` accepts a trailing newline, \d Unicode digits)
#                   and the major tag is moved by Test-MajorTagMove.ps1
#   token-benchmark.yml  -MaxMinutes is always set, by Get-BenchmarkMinutes.ps1
# It also lists, without failing, what is not pinned in a job that holds a Claude token (docs/roadmap.md, "To do").
# Needs no Godot.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$Message) {
    if ($Condition) { Write-Host "ok   $Message" } else { $failures.Add($Message); Write-Host "FAIL $Message" -ForegroundColor Red }
}
function Get-Workflow([string]$Name) {
    # Comments dropped, so a note about a thing is not the thing.
    $lines = [System.IO.File]::ReadAllLines((Join-Path $root ".github/workflows/$Name"))
    return ($lines | Where-Object { $_ -notmatch '^\s*#' }) -join "`n"
}
# job id -> the text of the job (two-space indent under `jobs:`).
function Get-JobBlocks([string]$Text) {
    $jobs = [ordered]@{}
    $body = $Text.Substring($Text.IndexOf("`njobs:") + 6)
    foreach ($block in [regex]::Split($body, '(?m)^  (?=[A-Za-z_][A-Za-z0-9_-]*:\s*$)')) {
        if (-not $block.Trim()) { continue }
        $jobs[($block -split ':', 2)[0]] = $block
    }
    return $jobs
}

# self-test.yml
$selfTest = Get-Workflow 'self-test.yml'
$group = [regex]::Match($selfTest, '(?m)^  group: (.+)$').Groups[1].Value
Assert-True ($group -match 'pull_request\.number' -and $group -notmatch 'head_ref') "a pull request's concurrency group is its number, not its branch name ($group)"
# The group of each kind of run, read from the expression: `a && b || c` on GitHub gives b when a holds and else c, so the
# links between the || are tried in turn, and an unknown term fails the test instead of being guessed.
function Get-Group([string]$EventName, [string]$Message) {
    $expression = [regex]::Match($group, '^self-test-\$\{\{ (.+) \}\}$').Groups[1].Value
    foreach ($link in $expression -split ' \|\| ') {
        $value = $null
        foreach ($term in $link -split ' && ') {
            $value = switch -Regex ($term) {
                "^github\.event_name == '(\w+)'$" { $EventName -eq $Matches[1]; break }
                "^(!?)startsWith\(github\.event\.head_commit\.message, '([^']+)'\)$" { $Message.StartsWith($Matches[2], 'OrdinalIgnoreCase') -ne ($Matches[1] -eq '!'); break }
                "^(!?)contains\(github\.event\.head_commit\.message, '([^']+)'\)$" { $Message.Contains($Matches[2], 'OrdinalIgnoreCase') -ne ($Matches[1] -eq '!'); break }
                "^format\('pr-\{0\}', github\.event\.pull_request\.number\)$" { 'pr-7'; break }
                "^'([^']+)'$" { $Matches[1]; break }
                '^github\.run_id$' { 'run-id'; break }
                default { throw "self-test.yml's concurrency group has a term this test cannot read: $term" }
            }
            if (-not $value) { break }
        }
        if ($value) { return "$value" }
    }
}
Assert-True ((Get-Group 'pull_request' '') -eq 'pr-7') 'a pull request has a group of its own number'
Assert-True ((Get-Group 'push' 'Drop the CI result cache (#522) (#552)') -eq 'main') 'merges to main share one group'
$releaseTitle = [regex]::Match([System.IO.File]::ReadAllText((Join-Path $root '.github/scripts/Update-ReleasePr.ps1')), 'gh pr create .*--title "([^"]+)"').Groups[1].Value.Replace('$Version', '1.2.3')
$releaseBranch = [regex]::Match([System.IO.File]::ReadAllText((Join-Path $root '.github/scripts/Update-ReleasePr.ps1')), "\`$Branch = '([^']+)'").Groups[1].Value
Assert-True ($releaseTitle -and (Get-Group 'push' "$releaseTitle (#388)") -eq 'run-id') "a squashed release merge has a group of its own ('$releaseTitle')"
Assert-True ($releaseBranch -and (Get-Group 'push' "Merge pull request #388 from o/$releaseBranch`n`n$releaseTitle") -eq 'run-id') "a release merged with a merge commit has a group of its own ('$releaseBranch')"
Assert-True ((Get-Group 'schedule' '') -eq 'run-id' -and (Get-Group 'workflow_dispatch' '') -eq 'run-id') 'a nightly run and a run started by hand have groups of their own'
Assert-True ($selfTest -match "(?m)^  cancel-in-progress: \$\{\{ github\.event_name == 'pull_request' \}\}$") 'only a newer push to a pull request cancels a run in progress'
$selfTestJobs = Get-JobBlocks $selfTest
Assert-True ($selfTestJobs['changes'] -match "(?s)if: github\.event_name == 'schedule'\s+shell: pwsh\s+env:\s+GH_TOKEN: \$\{\{ github\.token \}\}\s+run: \./\.github/scripts/Stop-CoveredNightly\.ps1 -Cancel" -and $selfTestJobs['changes'] -match '(?m)^      actions: write$') 'on the schedule only, the changes job cancels a nightly run another run already covers, with actions: write'
Assert-True ($selfTestJobs['coverage'] -match '(?m)^    if: \$\{\{ !cancelled\(\) \}\}$') 'coverage skips a cancelled run instead of failing its floors'
# (Xvfb is on the runner image; the step that starts it installs it only where it is missing.)
$xvfb = 'if ! command -v Xvfb >/dev/null; then sudo apt-get update -q && sudo apt-get install -y -q xvfb; fi'
$plainInstalls = @(foreach ($line in ($selfTest -replace '\\\r?\n\s*', ' ') -split '\r?\n') { if ($line -notmatch '^\s*#' -and $line.Trim() -cne $xvfb -and $line -match '\bapt(-get|itude)?\s[^;&|]*\binstall\b') { $line.Trim() } })
Assert-True ($plainInstalls.Count -eq 0) "self-test.yml installs Ubuntu packages through the apt action, which caches and retries (found: $($plainInstalls -join '; '))"
# Stop-CoveredNightly.ps1 on made-up runs of commit abc (this run is 9, now is 12:00).
$covered = Join-Path $root '.github/scripts/Stop-CoveredNightly.ps1'
$now = [datetime]::new(2026, 12, 7, 12, 0, 0, [DateTimeKind]::Utc)
function Get-Covering([object[]]$Runs) {
    $json = [ordered]@{ workflow_runs = @($Runs | ForEach-Object { [ordered]@{ id = $_[0]; head_sha = $_[1]; event = $_[2]; status = $_[3]; conclusion = $_[4]; created_at = $_[5] } }) } | ConvertTo-Json -Depth 5
    return "$(& $covered -Repository 'o/r' -Sha 'abc' -RunId 9 -RunsJson $json -Now $now)"
}
$self = , @(9, 'abc', 'schedule', 'in_progress', $null, '2026-12-07T11:48:00Z')
Assert-True ((Get-Covering ($self + , @(5, 'abc', 'workflow_dispatch', 'in_progress', $null, '2026-12-07T11:46:00Z'))) -eq '5') 'a run of the same commit started by hand, still running, covers the nightly run'
Assert-True ((Get-Covering ($self + , @(5, 'abc', 'schedule', 'completed', 'success', '2026-12-07T01:00:00Z'))) -eq '5') 'a green run of the same commit 11 hours ago covers it'
Assert-True ((Get-Covering ($self + , @(5, 'abc', 'schedule', 'completed', 'success', '2026-12-06T23:00:00Z'))) -eq '') 'a green run 13 hours ago does not: what ages with the date gets its nightly check'
Assert-True ((Get-Covering ($self + , @(5, 'abc', 'schedule', 'completed', 'failure', '2026-12-07T11:00:00Z'))) -eq '') 'a failed run does not cover it'
Assert-True ((Get-Covering ($self + @(@(5, 'abc', 'pull_request', 'completed', 'success', '2026-12-07T11:00:00Z'), @(6, 'def', 'schedule', 'completed', 'success', '2026-12-07T11:00:00Z')))) -eq '') "a pull request's run and another commit's run do not cover it"
foreach ($state in @('in_progress', $null), @('completed', 'success')) {
    Assert-True ((Get-Covering ($self + , @(5, 'abc', 'push', $state[0], $state[1], '2026-12-07T11:46:00Z'))) -eq '') "a push run ($($state[0])) does not cover it: it checks a sample of the staged programme"
}
Assert-True ((Get-Covering $self) -eq '') 'the run itself does not cover it'

# godot.yml
$godot = Get-Workflow 'godot.yml'
$godotJobs = Get-JobBlocks $godot
Assert-True ($godotJobs['release'] -match "(?m)^    if: .*needs\.export\.result == 'success'") 'the release job needs a successful export'
Assert-True ($godotJobs['test'] -match '(?s)RELEASE: \$\{\{ inputs\.release \}\}.*\$env:RELEASE -eq .true. -and \$presets\.Count -eq 0.*exit 1') 'release with no export preset fails the test job with a message'

# canary.yml
$canary = Get-Workflow 'canary.yml'
$canaryJobs = Get-JobBlocks $canary
$running = @($canaryJobs.Keys | Where-Object { $canaryJobs[$_] -match 'Invoke-Canary\.ps1' })
Assert-True ($running.Count -eq 1) "exactly one canary job runs the upstream code ($($running -join ', '))"
foreach ($job in $running) {
    $block = $canaryJobs[$job]
    Assert-True ($block -match '(?m)^    permissions:\s*\n      contents: read\s*$' -and $block -notmatch ': write') "the job $job that runs upstream code has read permission only"
    Assert-True ($block -notmatch 'GH_TOKEN|GITHUB_TOKEN|secrets\.|github\.token') "the job $job has no token in its environment or steps"
    Assert-True ($block -match 'persist-credentials: false') "the job $job leaves no credentials in its checkout"
}
Assert-True ($canary -notmatch '(?m)^  (contents|pull-requests|issues): write') 'the workflow grants no write permission to every job'
foreach ($job in @($canaryJobs.Keys | Where-Object { $_ -notin $running })) {
    $block = $canaryJobs[$job]
    Assert-True ($block -notmatch '(?i)\b(dotnet|uvx|pipx|npm|pip|Invoke-Canary|Update-Versions|Update-AddonStatus)\b') "the job $job that has the write token runs no upstream code"
    Assert-True ($block -match 'needs: ' -and $block -match '(?m)^      contents: write') "the job $job needs the one that tried and holds the write permissions"
}

# release.yml and the scripts it runs
$release = Get-Workflow 'release.yml'
Assert-True ($release -match [regex]::Escape('\A[0-9]+\.[0-9]+\.[0-9]+\z') -and $release -match [regex]::Escape('\Av[0-9]+\z')) 'release.yml matches the version and the major tag whole, ASCII digits only'
Assert-True ($release -notmatch [regex]::Escape('^\d+\.\d+\.\d+$') -and $release -notmatch [regex]::Escape('^v\d+$')) 'release.yml has no ^..$ / \d match of a version'
Assert-True ($release -match 'Test-MajorTagMove\.ps1') 'release.yml asks Test-MajorTagMove.ps1 before moving the major tag'
# The automatic release and the release pull request start only from a push to main that passed Self-test, and release.yml's
# steps take the version from its first step (a step's own `VERSION: ${{ inputs.version }}` would hide it, empty, after Self-test).
$releasePr = Get-Workflow 'release-pr.yml'
$gate = "github.event.workflow_run.event == 'push' && github.event.workflow_run.conclusion == 'success'"
foreach ($pair in @(@('release.yml', $release), @('release-pr.yml', $releasePr))) {
    Assert-True ($pair[1] -match '(?s)workflow_run:\s*\n\s*workflows: \[Self-test\]\s*\n\s*types: \[completed\]\s*\n\s*branches: \[main\]' -and $pair[1].Contains($gate)) "$($pair[0]) starts after Self-test only for a push to main that passed"
}
Assert-True ($release -notmatch '(?m)^\s+(VERSION|SHA_INPUT|MAJOR_INPUT): \$\{\{' -and [regex]::Matches($release, "if: env\.RELEASE_SKIP != '1'").Count -eq 4) 'release.yml: the version comes from the first step, and every later step is skipped when there is nothing to release'
Assert-True ($release -match 'Get-PendingRelease\.ps1 -Sha' -and $release -match 'Test-MajorTagMove\.ps1 [^\n]*-MajorTag \$major') 'release.yml asks Get-PendingRelease.ps1 what to release after Self-test, and checks the major tag it moves'
Assert-True ($releasePr -match '(?m)^  cancel-in-progress: false') 'release-pr.yml cancels no run (a late run of an older commit would cancel the newer one)'
Assert-True ($releasePr -match 'Update-ReleasePr\.ps1' -and $releasePr -match '(?m)^  pull-requests: write' -and $releasePr -match '(?m)^  contents: write') 'release-pr.yml runs Update-ReleasePr.ps1 with the permissions to push its branch and open the pull request'
# The plugin manifest declares no version: Claude Code then takes every commit on main as a new version of the plugin, so a game that
# enables it from GitHub gets each merged change. A `version` there would hold every game at the last one until it changed.
$manifest = Get-Content -LiteralPath (Join-Path $root '.claude-plugin/plugin.json') -Raw | ConvertFrom-Json -AsHashtable
Assert-True (-not $manifest.ContainsKey('version')) '.claude-plugin/plugin.json declares no version (a pinned one holds GitHub-sourced games at it)'
Assert-True ($release -notmatch 'plugin\.json') 'release.yml does not read a version from plugin.json'
$leftovers = [System.Collections.Generic.List[string]]::new()
foreach ($file in @(& git -C $root ls-files -z '*.ps1' '*.yml') -join '' -split [char]0) {
    if (-not $file -or $file -eq 'tests/Test-WorkflowLint.ps1' -or $file -eq 'tests/Test-ReleaseNotes.ps1') { continue }
    if ((Get-Content -LiteralPath (Join-Path $root $file) -Raw) -match [regex]::Escape("'^\d+\.\d+\.\d+") + '(\(|\$)') { $leftovers.Add($file) }
}
Assert-True ($leftovers.Count -eq 0) "no version is matched with ^\d+\.\d+\.\d+ (accepts a trailing newline and Unicode digits): $($leftovers -join ', ')"

# evals.yml: the case glob reaches the CLI quoted (PowerShell on Linux expands an unquoted or splatted s* against the
# checkout; run 12's became `site`), and a run in which no case ran fails instead of ending green.
$evals = Get-Workflow 'evals.yml'
Assert-True ($evals -match [regex]::Escape('--case "$env:CASE"') -and $evals -notmatch '@caseArgs') 'evals.yml passes the case glob quoted, never splatted'
Assert-True ($evals -match 'No eval case ran') 'evals.yml fails a run in which no case ran'

# token-benchmark.yml
$benchmark = Get-Workflow 'token-benchmark.yml'
Assert-True ($benchmark -match 'Get-BenchmarkMinutes\.ps1' -and $benchmark -notmatch 'if \(\$minutes -gt 0\)') '-MaxMinutes is always set, by Get-BenchmarkMinutes.ps1'

# The Claude Code CLI and uv are installed at a version, in every job that holds a Claude token (Update-Versions.ps1 keeps them current).
foreach ($name in 'evals.yml', 'token-benchmark.yml', 'canary.yml') {
    $text = Get-Workflow $name
    $unpinned = @([regex]::Matches($text, '(?m)npm install -g @anthropic-ai/claude-code(?!@[0-9]+\.[0-9]+\.[0-9]+\b)|pipx install uv(?!==[0-9]+\.[0-9]+\.[0-9]+\b)') | ForEach-Object { $_.Value })
    Assert-True ($unpinned.Count -eq 0) "$name installs the Claude Code CLI and uv at a version (found unpinned: $($unpinned -join '; '))"
}
$pinned = (Get-Workflow 'evals.yml') + (Get-Workflow 'token-benchmark.yml') + (Get-Workflow 'canary.yml')
Assert-True ([regex]::Matches($pinned, 'npm install -g @anthropic-ai/claude-code@').Count -eq 3 -and [regex]::Matches($pinned, 'pipx install uv==').Count -eq 1) 'the three CLI installs and the uv install are all there to be checked'

# Every action from another repository is pinned to a commit (a tag can be moved), with its version in a comment so a person
# and Dependabot (.github/dependabot.yml) can read it. Local actions and reusable workflows (./...) are this repository's own.
$unpinnedActions = @(foreach ($file in @(Get-ChildItem -LiteralPath (Join-Path $root '.github/workflows') -Filter '*.yml') + @(Get-ChildItem -LiteralPath (Join-Path $root '.github/actions') -Recurse -Filter 'action.yml')) {
    foreach ($line in Get-Content -LiteralPath $file.FullName) {
        if ($line -match '^\s*(?:-\s*)?uses:\s*(?<ref>\S+)' -and $Matches['ref'] -notlike './*' -and $Matches['ref'] -notmatch '@[0-9a-f]{40}\z') { "$($file.Name): $($Matches['ref'])" }
    }
})
Assert-True ($unpinnedActions.Count -eq 0) "every action from another repository is pinned to a commit SHA (found: $($unpinnedActions -join '; '))"
$pinnedActions = @(foreach ($file in Get-ChildItem -LiteralPath (Join-Path $root '.github/workflows') -Filter '*.yml') { Select-String -LiteralPath $file.FullName -Pattern '^\s*(?:-\s*)?uses:\s*\S+@[0-9a-f]{40} # v\d+' })
Assert-True ($pinnedActions.Count -gt 20) "the pinned actions each carry their version in a comment ($($pinnedActions.Count) found in the workflows)"

if ($failures.Count) { Write-Host "`n$($failures.Count) failed" -ForegroundColor Red; exit 1 }
Write-Host "`nAll passed"
