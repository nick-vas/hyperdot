#!/usr/bin/env pwsh
# The commit a push to main is compared with to find the games that changed: the newest earlier commit of main whose
# Self-test run was green. Not the previous push (github.event.before): its run may have been cancelled or have failed, and
# the games it changed would then be checked by nobody until the nightly run. Run by the `changes` job on a push.
#
# Prints the commit, or nothing, and Select-Jobs.ps1 then takes every pair:
#   - while a release is pending: the highest section of CHANGELOG.md has no tag yet, so release.yml may tag this commit
#     when its run passes (Get-PendingRelease.ps1). That is the merge of the release pull request, a later merge that
#     releases in its place, and a second run of either.
#   - when there is no such green run, or git or GitHub does not answer.
# -RunsJson stands in for the API's answer (tests/Test-SelectJobs.ps1).
param(
    [string]$Repository = $env:GITHUB_REPOSITORY,
    [long]$RunId = $(if ($env:GITHUB_RUN_ID) { [long]$env:GITHUB_RUN_ID } else { [long]::MaxValue }),
    [string]$RunsJson,
    [string]$Root = (Split-Path (Split-Path $PSScriptRoot))
)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

function Write-Reason([string]$Text) {
    [Console]::Error.WriteLine("Every pair of the staged programme runs: $Text")
    $global:LASTEXITCODE = 0   # a failed git or gh is an answer here, not the step's result
}

$versions = @([regex]::Matches((Get-Content -Raw -LiteralPath (Join-Path $Root 'CHANGELOG.md')), '(?m)^## ([0-9]+\.[0-9]+\.[0-9]+) - ') |
        ForEach-Object { [version]$_.Groups[1].Value } | Sort-Object -Descending)
if ($versions.Count) {
    $tagged = @(git -C $Root ls-remote --tags origin "refs/tags/v$($versions[0])")
    if ($LASTEXITCODE -ne 0) { Write-Reason 'could not list the tags of origin'; return }
    if (-not $tagged.Count) { Write-Reason "$($versions[0]) is not released yet"; return }
}

if (-not $RunsJson) {
    $RunsJson = gh api "repos/$Repository/actions/workflows/self-test.yml/runs?branch=main&status=success&per_page=50" | Out-String
    if ($LASTEXITCODE -ne 0) { Write-Reason 'could not list the green Self-test runs of main'; return }
}
try {
    # An earlier run only (a run keeps its id when it is run again): a later commit may have undone or fixed what this one changed.
    # A pull request's run can carry the branch name main too, from a fork.
    $green = @(($RunsJson | ConvertFrom-Json).workflow_runs | Where-Object {
            $_.event -in 'push', 'schedule', 'workflow_dispatch' -and $_.head_branch -ceq 'main' -and $_.conclusion -eq 'success' -and $_.id -lt $RunId
        } | Sort-Object id -Descending | Select-Object -First 1)
} catch { Write-Reason "GitHub's list of runs could not be read: $($_.Exception.Message)"; return }
if (-not $green.Count) { Write-Reason 'main has no earlier green Self-test run'; return }
$green[0].head_sha
