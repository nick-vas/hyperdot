#!/usr/bin/env pwsh
# How long the jobs of this Self-test run took, so that a job is split before it reaches its time limit and blocks a merge.
# Run by the `coverage` job, which waits for all the others. Writes a table to the step summary, with each job's longest
# steps, and a warning (never a failure) for each job that took more than -Minutes (20, the size at which docs/ci.md says
# to split a part) or more than two thirds of its `timeout-minutes` in self-test.yml. Jobs that were skipped, got no runner or have not
# ended (this one) are left out; a job of a reusable workflow (`csharp / Test`) has no limit in self-test.yml, so only the
# first rule holds for it. When GitHub does not answer, a notice says so and the run goes on.
#
# -JobsJson stands in for the API's answer (tests/Test-JobTimes.ps1).
param(
    [string]$Repository = $env:GITHUB_REPOSITORY,
    [string]$RunId = $env:GITHUB_RUN_ID,
    [string]$JobsJson,
    [double]$Minutes = 20,
    [string]$Workflow = (Join-Path (Split-Path $PSScriptRoot) 'workflows/self-test.yml')
)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

function Format-Minutes([double]$Seconds) { return ($Seconds / 60).ToString('0.0', [cultureinfo]::InvariantCulture) }
# A title is a property of the command: a comma or a colon would end it.
function Format-Title([string]$Text) { return $Text.Replace('%', '%25').Replace(':', '%3A').Replace(',', '%2C') }
function Get-Seconds($Timed) { return ([datetime]$Timed.completed_at - [datetime]$Timed.started_at).TotalSeconds }
# A step or a job ended when it has both times; a skipped one has them too, and took none.
function Test-Ended($Timed) { return $Timed.status -eq 'completed' -and $Timed.conclusion -ne 'skipped' -and $Timed.started_at -and $Timed.completed_at }

try {
    if (-not $PSBoundParameters.ContainsKey('JobsJson')) {
        $JobsJson = gh api "repos/$Repository/actions/runs/$RunId/jobs?per_page=100" | Out-String
        if ($LASTEXITCODE -ne 0) { throw "gh api ended with exit code $LASTEXITCODE" }
    }
    $jobs = @(($JobsJson | ConvertFrom-Json -DateKind Utc).jobs | Where-Object { Test-Ended $_ })
    # A job GitHub found no runner for ends as cancelled with no step, and its times are the wait in the queue.
    $never = @($jobs | Where-Object { $_.conclusion -eq 'cancelled' -and -not @($_.steps).Count })
    $jobs = @($jobs | Where-Object { $_ -notin $never })

    # timeout-minutes of each job in the workflow, by its id.
    $limits = @{}
    $id = $null
    foreach ($line in Get-Content -LiteralPath $Workflow) {
        if ($line -match '^  ([a-z][a-z0-9-]*):\s*$') { $id = $Matches[1] }
        elseif ($id -and $line -match '^    timeout-minutes:\s*(\d+)') { $limits[$id] = [int]$Matches[1] }
    }

    $rows = @(foreach ($job in $jobs) {
        $seconds = Get-Seconds $job
        # `measure (screens)` is a part of the job measure; `csharp / Test` is a job of the workflow csharp calls.
        $limit = if ($job.name -notmatch ' / ') { $limits[($job.name -replace ' \(.*$', '')] }
        $steps = @($job.steps | Where-Object { Test-Ended $_ } | Sort-Object { Get-Seconds $_ } -Descending | Select-Object -First 3)
        $why = if ($limit -and $seconds -gt $limit * 60 * 2 / 3) { "more than two thirds of its limit of $limit minutes" } elseif ($seconds -gt $Minutes * 60) { "more than $Minutes minutes" }
        @{ name = $job.name; seconds = $seconds; limit = $limit; steps = $steps; why = $why }
    }) | Sort-Object { $_.seconds } -Descending

    $table = @('### Job times', '', '| Job | Minutes | Limit | Longest steps (minutes) |', '|---|---|---|---|') + @(foreach ($row in $rows) {
        $longest = @($row.steps | ForEach-Object { "$($_.name -replace '\|', '\|') ($(Format-Minutes (Get-Seconds $_)))" }) -join '<br>'
        "| $($row.name)$(if ($row.why) { ' ⚠️' }) | $(Format-Minutes $row.seconds) | $($row.limit) | $longest |"
    })
    if ($env:GITHUB_STEP_SUMMARY) { $table | Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY }
    $sum = 0.0
    foreach ($row in $rows) {
        $sum += $row.seconds
        Write-Host "$((Format-Minutes $row.seconds).PadLeft(6)) min  $($row.name)"
        if ($row.why) { Write-Host "::warning title=$(Format-Title $row.name) is getting long::$($row.name) took $(Format-Minutes $row.seconds) minutes, $($row.why). Split it before it reaches the limit (docs/ci.md)." }
    }
    foreach ($job in $never) { Write-Host "        -     $($job.name) got no runner" }
    Write-Host "$((Format-Minutes $sum).PadLeft(6)) min  in all, $(@($rows).Count) jobs"
} catch {
    Write-Host "::notice::The job times of this run could not be read: $($_.Exception.Message -replace '\s+', ' ')"
}
exit 0
