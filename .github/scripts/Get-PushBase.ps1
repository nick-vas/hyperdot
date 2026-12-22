#!/usr/bin/env pwsh
# The commit a push to main is compared with to find the games that changed: the newest commit of main whose Self-test run
# was green. Not the previous push (github.event.before): its run may have been cancelled or have failed, and the games it
# changed would then be checked by nobody until the nightly run. Run by the `changes` job on a push.
#
# Prints the commit, or nothing when there is none or GitHub does not answer: Select-Jobs.ps1 then takes every pair.
# -RunsJson stands in for the API's answer (tests/Test-SelectJobs.ps1).
param(
    [string]$Repository = $env:GITHUB_REPOSITORY,
    [string]$Sha = $env:GITHUB_SHA,
    [string]$RunsJson
)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

if (-not $RunsJson) {
    $RunsJson = gh api "repos/$Repository/actions/workflows/self-test.yml/runs?branch=main&status=success&per_page=50" | Out-String
    if ($LASTEXITCODE -ne 0) {
        [Console]::Error.WriteLine('Could not list the green Self-test runs of main: every pair of the staged programme runs')
        $global:LASTEXITCODE = 0
        return
    }
}
# (A pull request's run can carry the branch name main too, from a fork.)
$green = @(($RunsJson | ConvertFrom-Json -DateKind Utc).workflow_runs | Where-Object {
        $_.event -in 'push', 'schedule', 'workflow_dispatch' -and $_.head_branch -ceq 'main' -and $_.conclusion -eq 'success' -and $_.head_sha -ne $Sha
    } | Sort-Object { [datetime]$_.created_at } -Descending | Select-Object -First 1)
if ($green.Count) { $green[0].head_sha }
