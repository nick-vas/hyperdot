#!/usr/bin/env pwsh
# Self-test of .github/scripts/Show-JobTimes.ps1, which warns when a job of the Self-test nears its time limit, on made-up
# job lists and a made-up workflow, and on the real workflow's limits. No Godot.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$script = Join-Path $root '.github/scripts/Show-JobTimes.ps1'
$pwshPath = (Get-Process -Id $PID).Path
$dir = Join-Path ([IO.Path]::GetTempPath()) "job-times-$PID"
New-Item -ItemType Directory -Force -Path $dir | Out-Null
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { $failures.Add($Message); Write-Host "FAIL $Message" -ForegroundColor Red } else { Write-Host "ok   $Message" }
}
function New-Timed([string]$Name, [double]$Minutes, [string]$Conclusion = 'success', [object[]]$Steps = @(), [string]$Status = 'completed') {
    $start = [datetime]::new(2026, 12, 23, 9, 0, 0, [DateTimeKind]::Utc)
    $end = if ($Status -eq 'completed') { $start.AddMinutes($Minutes).ToString('yyyy-MM-ddTHH:mm:ssZ', [cultureinfo]::InvariantCulture) }
    return [ordered]@{ name = $Name; status = $Status; conclusion = $(if ($Status -eq 'completed') { $Conclusion }); started_at = $start.ToString('yyyy-MM-ddTHH:mm:ssZ', [cultureinfo]::InvariantCulture); completed_at = $end; steps = $Steps }
}
# The script's output, exit code and step summary for a list of jobs.
function Get-Times([object[]]$Jobs, [string]$Json, [string]$Workflow = (Join-Path $dir 'workflow.yml'), [string]$Path = $env:PATH) {
    $summary = Join-Path $dir "$([guid]::NewGuid().ToString('N')).md"
    $arguments = @('-NoProfile', '-NonInteractive', '-File', $script, '-Repository', 'o/r', '-RunId', '1', '-Workflow', $Workflow)
    if ($Jobs) { $Json = ConvertTo-Json -Depth 8 @{ jobs = $Jobs } }
    if ($Json) { $arguments += '-JobsJson', $Json }
    $before = $env:GITHUB_STEP_SUMMARY, $env:PATH
    try {
        $env:GITHUB_STEP_SUMMARY = $summary; $env:PATH = $Path
        $out = (& $pwshPath @arguments 2>&1) -join "`n"
        $code = $LASTEXITCODE
    } finally { $env:GITHUB_STEP_SUMMARY = $before[0]; $env:PATH = $before[1] }
    return @{ out = $out; code = $code; summary = $(if (Test-Path -LiteralPath $summary) { Get-Content -Raw -LiteralPath $summary } else { '' }) }
}
function Test-Warned($Result, [string]$Job) { return $Result.out -match "(?m)^::warning title=$([regex]::Escape($Job.Replace(',', '%2C'))) is getting long::" }

try {
    Set-Content -LiteralPath (Join-Path $dir 'workflow.yml') -Value "jobs:", "  short:", "    timeout-minutes: 12", "  long:", "    timeout-minutes: 60", "    steps:", "      - run: 'true'", "        timeout-minutes: 3", "  parts:", "    timeout-minutes: 30", "  called:", "    uses: ./x.yml"
    $r = Get-Times @((New-Timed 'long' 21), (New-Timed 'parts (a)' 19), (New-Timed 'parts (b, c)' 20.5), (New-Timed 'short' 8.5), (New-Timed 'called / Test' 21), (New-Timed 'called / Export' 5))
    Assert-True ($r.code -eq 0) "warnings do not fail the step (exit $($r.code))"
    Assert-True (Test-Warned $r 'long') 'a job of 21 minutes warns, whatever its limit'
    Assert-True (-not (Test-Warned $r 'parts (a)')) 'a job of 19 minutes with a limit of 30 does not warn'
    Assert-True ((Test-Warned $r 'parts (b, c)') -and $r.out -match 'parts \(b, c\) took 20\.5 minutes, more than two thirds of its limit of 30 minutes') "a part of a matrix has its job's limit"
    Assert-True ((Test-Warned $r 'short') -and $r.out -match 'short took 8\.5 minutes, more than two thirds of its limit of 12 minutes') 'a job past two thirds of its limit warns below 20 minutes'
    Assert-True ((Test-Warned $r 'called / Test') -and -not (Test-Warned $r 'called / Export')) "a called workflow's job has no limit here and warns over 20 minutes only"
    Assert-True (([regex]::Matches($r.out, '(?m)^::warning')).Count -eq 4) 'no other warning'

    $steps = @((New-Timed 'one' 1), (New-Timed 'four | pipes' 4), (New-Timed 'two' 2), (New-Timed 'three' 3), (New-Timed 'never ran' 0 'skipped'))
    $r = Get-Times @((New-Timed 'long' 10 'success' $steps), (New-Timed 'short' 11.9 'cancelled' @(New-Timed 'cut off' 11.8 'cancelled')), (New-Timed 'queued only' 70 'cancelled'), (New-Timed 'left out' 0 'skipped'), (New-Timed 'coverage' 0 '' @() 'in_progress'))
    Assert-True ($r.summary -match '(?m)^\| long \| 10\.0 \| 60 \| four \\\| pipes \(4\.0\)<br>three \(3\.0\)<br>two \(2\.0\) \|$') "the summary has the job, its time, its limit and its three longest steps ($($r.summary))"
    Assert-True ((Test-Warned $r 'short') -and $r.summary -match '(?m)^\| short ⚠️ \| 11\.9 \|') 'a job GitHub stopped at its limit is in the table and warns'
    Assert-True ("$($r.summary)$($r.out)" -notmatch 'left out|coverage' -and $r.out -match '21\.9 min  in all, 2 jobs') 'skipped jobs and jobs still running are left out'

    Assert-True (-not (Test-Warned $r 'queued only') -and $r.summary -notmatch 'queued only' -and $r.out -match 'queued only got no runner') 'a job that got no runner is named, not timed: its times are the wait in the queue'

    foreach ($bad in '<html></html>', '{"message":"no"}') {
        $r = Get-Times -Json $bad
        Assert-True ($r.code -eq 0 -and $r.out -match '(?m)^::notice::The job times of this run could not be read' -and $r.out -notmatch '::warning|::error') "an answer that is no list of jobs is a notice ($bad)"
    }
    if (-not $IsWindows) {
        $bin = Join-Path $dir 'bin'
        New-Item -ItemType Directory -Force -Path $bin | Out-Null
        Set-Content -LiteralPath (Join-Path $bin 'gh') -Value '#!/bin/sh', 'echo "HTTP 502" >&2', 'exit 1'
        chmod +x (Join-Path $bin 'gh')
        $path = "$bin$([IO.Path]::PathSeparator)$env:PATH"
        $r = Get-Times -Path "$bin$([IO.Path]::PathSeparator)$env:PATH"
        Assert-True ($r.code -eq 0 -and $r.out -match '(?m)^::notice::The job times of this run could not be read: gh api ended with exit code 1') "an API failure is a notice, not a red run ($($r.out))"
        # An answer for this run's jobs, a hundred at a time (the default is 30, fewer than a full run has).
        Set-Content -LiteralPath (Join-Path $dir 'jobs.json') -Value (ConvertTo-Json -Depth 8 @{ jobs = @(New-Timed 'long' 21) })
        Set-Content -LiteralPath (Join-Path $bin 'gh') -Value '#!/bin/sh', '[ "$*" = "api repos/o/r/actions/runs/1/jobs?per_page=100" ] || exit 1', "cat '$(Join-Path $dir 'jobs.json')'"
        $r = Get-Times -Path $path
        Assert-True (Test-Warned $r 'long') "the jobs come from GitHub's API ($($r.out))"
    }

    # Every job of the real workflow that runs steps of its own has a limit this script reads: a job at 95% of it warns.
    $real = Join-Path $root '.github/workflows/self-test.yml'
    $text = Get-Content -Raw -LiteralPath $real
    $jobs = @(foreach ($m in [regex]::Matches($text.Substring($text.IndexOf("`njobs:")), '(?ms)^  ([a-z][a-z0-9-]*):\s*?\n(.*?)(?=^  [a-z][a-z0-9-]*:\s*?$|\z)')) {
        if ($m.Groups[2].Value -match '(?m)^    runs-on:') {
            $limit = [regex]::Match($m.Groups[2].Value, '(?m)^    timeout-minutes: (\d+)')
            if (-not $limit.Success) { Assert-True $false "$($m.Groups[1].Value) has no timeout-minutes"; continue }
            New-Timed $m.Groups[1].Value (0.95 * [int]$limit.Groups[1].Value)
        }
    })
    $r = Get-Times $jobs -Workflow $real
    $quiet = @($jobs | Where-Object { -not (Test-Warned $r $_.name) -or $r.out -notmatch "(?m)$([regex]::Escape($_.name)) took .* of its limit of" } | ForEach-Object { $_.name })
    Assert-True ($jobs.Count -ge 10 -and $quiet.Count -eq 0) "each of the workflow's $($jobs.Count) jobs warns near its own limit (silent: $($quiet -join ', '))"
} finally { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }

if ($failures.Count) { Write-Host "`n$($failures.Count) failed" -ForegroundColor Red; exit 1 }
Write-Host "`nAll passed"
exit 0
