#!/usr/bin/env pwsh
# Stops a nightly Self-test run that another run of the same commit already covers. GitHub starts scheduled runs hours
# late (the 02:23 UTC run has started as late as 11:48), so one can land just after a run of the same commit started by hand,
# or after the nightly run before it. Run by the `changes` job on the schedule event only.
#
# Covered: another Self-test run of this commit that checks every pair of the staged programme, nightly or started by hand (a
# push checks a sample of them, a pull request what it changes: Select-Jobs.ps1), created in the last -Hours (12), that is queued, in
# progress or green. A nightly run with no such run goes ahead in full: a commit that nothing has run for a day still gets
# its nightly check (what ages with the date, as the calendar snapshots did), and so does one whose last run failed.
#
# Prints the covering run's id, or nothing. -Cancel also cancels this run (the job needs `actions: write`), with a notice
# that names the covering run. -RunsJson stands in for the API's answer (tests/Test-WorkflowLint.ps1).
param(
    [string]$Repository = $env:GITHUB_REPOSITORY,
    [string]$Sha = $env:GITHUB_SHA,
    [long]$RunId = $(if ($env:GITHUB_RUN_ID) { [long]$env:GITHUB_RUN_ID } else { 0 }),
    [string]$RunsJson,
    [datetime]$Now = [datetime]::UtcNow,
    [double]$Hours = 12,
    [switch]$Cancel
)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

if (-not $RunsJson) {
    $RunsJson = gh api "repos/$Repository/actions/workflows/self-test.yml/runs?head_sha=$Sha&per_page=100" | Out-String
    if ($LASTEXITCODE -ne 0) { throw "Could not list the Self-test runs of $Sha" }
}
$since = $Now.ToUniversalTime().AddHours(-$Hours)
$runs = @(($RunsJson | ConvertFrom-Json -DateKind Utc).workflow_runs)
$covering = @($runs | Where-Object {
        $_.id -ne $RunId -and $_.head_sha -eq $Sha -and $_.event -in 'schedule', 'workflow_dispatch' -and
        ([datetime]$_.created_at).ToUniversalTime() -ge $since -and ($_.status -ne 'completed' -or $_.conclusion -eq 'success')
    } | Sort-Object { [datetime]$_.created_at } | Select-Object -First 1)
if (-not $covering.Count) { return }
$covering[0].id
if ($Cancel) {
    Write-Host "::notice::Run $($covering[0].id) ($($covering[0].event), $($covering[0].status) $($covering[0].conclusion)) already tests $($Sha.Substring(0, 7)); this nightly run cancels itself."
    gh api -X POST "repos/$Repository/actions/runs/$RunId/cancel" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Could not cancel run $RunId" }
}
