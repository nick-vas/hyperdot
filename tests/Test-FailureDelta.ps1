#!/usr/bin/env pwsh
# Self-test of the failure delta (test -Json's failureDelta and failures[].new): failures are classed as new, still
# failing or fixed against the newest earlier run with the same runners and -Filter, a run of another scope is never the
# baseline, and a history line keeps at most 200 failure ids. Synthetic runs and history; runs without Godot.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
foreach ($lib in 'Common', 'Report', 'WorkingTree') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
$failures = @()

# A runner result as Write-TestSummary returns it.
function New-Run([string]$Runner, [string[]]$Names, [bool]$Ok = ($Names.Count -eq 0)) {
    [pscustomobject]@{ Runner = $Runner; Ok = $Ok; Failures = @($Names | Select-Object -First 10 | ForEach-Object { [pscustomobject]@{ Name = $_ } }); FailedNames = @($Names) }
}
# A history line as Add-RunHistory writes it, read back the way Read-RunHistory reads it.
function New-Entry([string]$Time, [string[]]$Runners, [string]$Filter, [string[]]$Ids, [bool]$Truncated = $false) {
    [ordered]@{ time = $Time; command = 'test'; ok = ($Ids.Count -eq 0); code = ''; seconds = 1; failedRunners = @()
        scope = (Get-TestScope $Runners $Filter); failures = @($Ids); failuresTruncated = $Truncated } | ConvertTo-Json -Compress -Depth 4 | ConvertFrom-Json
}
function Format-Names($List) { (@($List | Where-Object { $_ } | ForEach-Object { "$($_.runner)|$($_.name)" }) -join ',') }

$all = Get-TestScope @('gut', 'validate') ''

# Previous {A, B}, now {B, C}: C is new, B still failing, A fixed.
$now = Get-FailureIds @((New-Run 'gut' @('test_b', 'test_c')), (New-Run 'validate' @()))
$history = @(New-Entry '2026-10-21T09:00:00.0000000Z' @('validate', 'gut') '' @('gut|test_a', 'gut|test_b'))
$delta = Get-FailureDelta $now.Ids $now.Truncated $all $history
if ((Format-Names $delta.new) -ne 'gut|test_c') { $failures += "new should be test_c: $(Format-Names $delta.new)" }
if ((Format-Names $delta.stillFailing) -ne 'gut|test_b') { $failures += "stillFailing should be test_b: $(Format-Names $delta.stillFailing)" }
if ((Format-Names $delta.fixed) -ne 'gut|test_a') { $failures += "fixed should be test_a: $(Format-Names $delta.fixed)" }
if ($delta.comparedWith -notlike '2026-10-21T09:00:00*') { $failures += "comparedWith should be the previous run's time: $($delta.comparedWith)" }
if ((Get-FailureNewFlag $delta 'gut' 'test_c') -ne $true) { $failures += 'test_c should be marked new' }
if ((Get-FailureNewFlag $delta 'gut' 'test_b') -ne $false) { $failures += 'test_b should be marked not new' }
$line = Format-FailureDelta $delta
if ($line -notmatch '1 new \(gut: test_c\), 1 still failing, 1 fixed$') { $failures += "console line: $line" }

# The newest run of the same scope is the baseline; newer runs of another scope (a -Filter run, other runners), other
# commands, runs that stopped before the tests (no failures recorded) and old lines without a scope are passed over.
$history = @(
    (New-Entry '2026-10-21T08:00:00Z' @('gut', 'validate') '' @('gut|test_old')),
    (New-Entry '2026-10-21T09:00:00Z' @('gut', 'validate') '' @('gut|test_b')),
    (New-Entry '2026-10-21T10:00:00Z' @('gut', 'validate') 'test_b' @()),
    (New-Entry '2026-10-21T10:30:00Z' @('gut') '' @()),
    ('{"time":"2026-10-21T11:00:00Z","command":"build","ok":true,"code":"","seconds":1}' | ConvertFrom-Json),
    ('{"time":"2026-10-21T11:30:00Z","command":"test","ok":false,"code":"build-failed","seconds":1}' | ConvertFrom-Json),
    ('{"time":"2026-10-21T12:00:00Z","command":"test","ok":false,"code":"tests-failed","seconds":1,"failedRunners":["gut"]}' | ConvertFrom-Json))
$delta = Get-FailureDelta $now.Ids $now.Truncated $all $history
if ($delta.comparedWith -notlike '2026-10-21T09:00:00*') { $failures += "the baseline should be the 09:00 run of the same scope: $($delta.comparedWith)" }
if ((Format-Names $delta.fixed) -ne '') { $failures += "a filtered run that passed must not make test_b look fixed: $(Format-Names $delta.fixed)" }

# A filtered run after a full run: no baseline, so nothing is claimed new and nothing fixed.
$filtered = Get-TestScope @('gut', 'validate') 'test_c'
$delta = Get-FailureDelta $now.Ids $now.Truncated $filtered @(New-Entry '2026-10-21T09:00:00Z' @('gut', 'validate') '' @('gut|test_a', 'gut|test_b'))
if ($null -ne $delta.comparedWith -or $null -ne $delta.new -or $null -ne $delta.fixed -or $null -ne $delta.stillFailing) {
    $failures += "a run of another scope must not be compared: $($delta | ConvertTo-Json -Compress -Depth 4)"
}
if ($null -ne (Get-FailureNewFlag $delta 'gut' 'test_c')) { $failures += 'without a baseline, new should be null' }
if ($null -ne (Format-FailureDelta $delta)) { $failures += 'without a baseline, there should be no console line' }

# First run, empty history, and a damaged history file: no baseline, no error.
$project = Join-Path ([IO.Path]::GetTempPath()) "failure-delta-$PID"
New-Item -ItemType Directory -Force (Join-Path $project '.godot') | Out-Null
try {
    if (@(Read-RunHistory $project).Count -ne 0) { $failures += 'a project without history should have no entries' }
    $file = Join-Path $project '.godot/hyperdot-history.jsonl'
    Set-Content -LiteralPath $file -Value @('{"time":"2026-10-21T09:00:00Z","command":"test"', '', 'not json',
        ((New-Entry '2026-10-21T09:00:00Z' @('gut', 'validate') '' @('gut|test_b')) | ConvertTo-Json -Compress -Depth 4))
    $read = @(Read-RunHistory $project)
    if ($read.Count -ne 1) { $failures += "damaged lines should be skipped: read $($read.Count) entries" }
    $delta = Get-FailureDelta $now.Ids $now.Truncated $all $read
    if ((Format-Names $delta.stillFailing) -ne 'gut|test_b') { $failures += "the readable line should still be the baseline: $(Format-Names $delta.stillFailing)" }

    # A runner that failed without naming a test (a crash, no tests found) is one id, so it can be new or fixed too.
    $crash = Get-FailureIds @((New-Run 'gut' @() $false))
    if (($crash.Ids -join ',') -ne 'gut|(runner)') { $failures += "a runner that failed without failing tests: $($crash.Ids -join ',')" }

    # 1,000 failures: 200 ids are kept, in ordinal order, and the history line says it was cut.
    $many = Get-FailureIds @((New-Run 'gut' @(1..1000 | ForEach-Object { 'test_{0:D4}' -f $_ })))
    if ($many.Ids.Count -ne 200 -or -not $many.Truncated -or $many.Ids[0] -ne 'gut|test_0001' -or $many.Ids[199] -ne 'gut|test_0200') {
        $failures += "the cap should keep the first 200 ids: $($many.Ids.Count), truncated $($many.Truncated), $($many.Ids[0])..$($many.Ids[-1])"
    }
    Remove-Item -LiteralPath $file
    Start-RunHistory 'test' $project
    Set-TestRunHistory $all $many @('gut')
    Add-RunHistory $false 'tests-failed'
    $written = @(Get-Content -LiteralPath $file)
    $entry = $written[0] | ConvertFrom-Json
    if ($written.Count -ne 1 -or @($entry.failures).Count -ne 200 -or -not $entry.failuresTruncated -or (@($entry.failedRunners) -join ',') -ne 'gut' -or
        (@($entry.scope.runners) -join ',') -ne 'gut,validate' -or $entry.scope.filter -ne '') {
        $failures += "history line: $($written[0].Substring(0, [math]::Min(300, $written[0].Length)))"
    }
    if ($written[0].Length -gt 8000) { $failures += "a history line with 1,000 failures should stay small: $($written[0].Length) characters" }

    # Against that cut baseline, an id past its cut may have failed then too: it is neither new nor fixed.
    $later = Get-FailureIds @((New-Run 'gut' @('test_0001', 'test_0500')))
    $delta = Get-FailureDelta $later.Ids $later.Truncated $all @(Read-RunHistory $project)
    if ((Format-Names $delta.new) -ne '' -or (Format-Names $delta.stillFailing) -ne 'gut|test_0001' -or @($delta.fixed).Count -ne 199 -or -not $delta.truncated) {
        $failures += "past the cut: new $(Format-Names $delta.new), still $(Format-Names $delta.stillFailing), fixed $(@($delta.fixed).Count), truncated $($delta.truncated)"
    }
    if ($null -ne (Get-FailureNewFlag $delta 'gut' 'test_0500')) { $failures += 'a failure past the baseline cut should have new = null' }
} finally {
    Remove-Item -LiteralPath $project -Recurse -Force
}


# A failure text with characters XML 1.0 cannot hold (BEL, ESC, NUL) must not make the JUnit unreadable or lose the text.
$junitDir = Join-Path ([IO.Path]::GetTempPath()) "hd-junit-$([guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Path $junitDir | Out-Null
try {
    $bad = "bell$([char]7) esc$([char]27)[31m nul$([char]0) real error text`nline two"
    foreach ($kind in 'cases', 'single') {
        $file = Join-Path $junitDir "$kind.xml"
        if ($kind -eq 'cases') { Write-JUnitCases $file 'suite' @(@{ Name = "case$([char]7)"; Failure = $bad }) } else { Write-SingleCaseJUnit $file 'smoke' $false $bad }
        $totals = New-TestTotals
        try { Read-JUnit $file $totals } catch { $failures += "$kind JUnit with control characters is unreadable: $($_.Exception.Message)"; continue }
        if ($totals.Failed -ne 1 -or $totals.Failures[0].Message -notlike '*real error text*' -and $totals.Failures[0].Message -notlike 'bell*') {
            $failures += "$kind JUnit lost the failure text: $($totals.Failures[0].Message)"
        }
        if ($totals.Failures[0].Details -notlike '*real error text*') { $failures += "$kind JUnit details lost the text: $($totals.Failures[0].Details)" }
    }
    $pair = "ok $([char]::ConvertFromUtf32(0x1F600)) lone$([char]0xD800)end"
    $clean = Remove-XmlInvalidChar $pair
    if ($clean -ne "ok $([char]::ConvertFromUtf32(0x1F600)) loneend") { $failures += "surrogate handling: $clean" }
} finally { Remove-Item -LiteralPath $junitDir -Recurse -Force }

# The run history is cut to the newest 2,000 lines once it passes 2,500.
$trimProject = Join-Path ([IO.Path]::GetTempPath()) "hd-trim-$([guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Path (Join-Path $trimProject '.godot') -Force | Out-Null
try {
    $trimFile = Join-Path $trimProject '.godot/hyperdot-history.jsonl'
    [System.IO.File]::WriteAllLines($trimFile, [string[]]@(1..3000 | ForEach-Object { '{"time":"2026-01-01T00:00:00Z","command":"test","ok":true,"code":"","seconds":' + $_ + '}' }))
    Start-RunHistory 'build' $trimProject
    Add-RunHistory $true ''
    $trimmed = @(Get-Content -LiteralPath $trimFile)
    if ($trimmed.Count -gt 2000) { $failures += "history should be cut to 2000 lines: $($trimmed.Count)" }
    if ($trimmed.Count -ge 1 -and ($trimmed[-1] | ConvertFrom-Json).command -ne 'build') { $failures += 'the newest line should be the run just recorded' }
    if ($trimmed.Count -ge 2 -and ($trimmed[0] | ConvertFrom-Json).seconds -ne 1002) { $failures += "the oldest kept line should be #1002: $($trimmed[0])" }
    Start-RunHistory 'build' $trimProject
    Add-RunHistory $true ''
    if (@(Get-Content -LiteralPath $trimFile).Count -ne 2001) { $failures += 'under 2500 lines nothing is cut' }
} finally { Remove-Item -LiteralPath $trimProject -Recurse -Force }
# Streaks: how many runs of the same scope in a row a failure was in, this one included (the godot-test-loop skill stops
# at 3 attempts at the same failure). B failed in three earlier runs: its streak is 4; C is new and carries none.
$now = Get-FailureIds @((New-Run 'gut' @('test_b', 'test_c')))
$history = @(
    (New-Entry '2026-10-21T07:00:00Z' @('gut') '' @('gut|test_b')),
    (New-Entry '2026-10-21T08:00:00Z' @('gut') '' @('gut|test_a', 'gut|test_b')),
    (New-Entry '2026-10-21T09:00:00Z' @('gut') '' @('gut|test_b')))
$delta = Get-FailureDelta $now.Ids $now.Truncated (Get-TestScope @('gut') '') $history
$byName = @{}; foreach ($f in $delta.stillFailing) { $byName[$f.name] = $f.streak }
if ($byName['test_b'] -ne 4 -or $delta.stillFailing.Count -ne 1) { $failures += "test_b should be on its 4th run in a row: $($delta.stillFailing | ConvertTo-Json -Compress -Depth 4)" }
if ($delta.longestStreak -ne 4) { $failures += "longestStreak should be 4: $($delta.longestStreak)" }
if ($delta.new[0].PSObject.Properties['streak'] -or $delta.new[0].Contains('streak')) { $failures += 'a new failure has no streak' }
# A run without it ends the streak, however old the earlier ones are.
$history = @(
    (New-Entry '2026-10-21T07:00:00Z' @('gut') '' @('gut|test_b')),
    (New-Entry '2026-10-21T08:00:00Z' @('gut') '' @('gut|test_a')),
    (New-Entry '2026-10-21T09:00:00Z' @('gut') '' @('gut|test_b')))
$now = Get-FailureIds @((New-Run 'gut' @('test_b')))
$delta = Get-FailureDelta $now.Ids $now.Truncated (Get-TestScope @('gut') '') $history
if ($delta.stillFailing[0].streak -ne 2) { $failures += "a run without test_b should end its streak (2 expected): $($delta.stillFailing[0].streak)" }
# Runs of another scope are not part of it.
$history = @(
    (New-Entry '2026-10-21T08:00:00Z' @('gut') '' @('gut|test_b')),
    (New-Entry '2026-10-21T08:30:00Z' @('gut') 'test_other' @('gut|test_b')),
    (New-Entry '2026-10-21T09:00:00Z' @('gut') '' @('gut|test_b')))
$delta = Get-FailureDelta $now.Ids $now.Truncated (Get-TestScope @('gut') '') $history
if ($delta.stillFailing[0].streak -ne 3) { $failures += "a -Filter run is not part of the streak (3 expected): $($delta.stillFailing[0].streak)" }
# Nothing failing now: 0. Only new failures: 1. No earlier run of the scope: null.
$none = Get-FailureIds @((New-Run 'gut' @()))
$delta = Get-FailureDelta $none.Ids $none.Truncated (Get-TestScope @('gut') '') $history
if ($delta.longestStreak -ne 0) { $failures += "no failures should give longestStreak 0: $($delta.longestStreak)" }
$onlyNew = Get-FailureIds @((New-Run 'gut' @('test_z')))
$delta = Get-FailureDelta $onlyNew.Ids $onlyNew.Truncated (Get-TestScope @('gut') '') $history
if ($delta.longestStreak -ne 1) { $failures += "only new failures should give longestStreak 1: $($delta.longestStreak)" }
$delta = Get-FailureDelta $now.Ids $now.Truncated (Get-TestScope @('validate') '') $history
if ($null -ne $delta.longestStreak) { $failures += 'without an earlier run of the scope longestStreak is null' }
# Skipping a failing test does not fix it: it is newlySkipped. A baseline that did not record its skips gives null.
$entry = New-Entry '2026-10-21T09:00:00Z' @('gut') '' @('gut|test_b')
$delta = Get-FailureDelta @() $false (Get-TestScope @('gut') '') @($entry) @() @('gut|test_b')
if (@($delta.fixed).Count -ne 0 -or $null -ne $delta.newlySkipped) { $failures += "a failing test now skipped is not fixed: $($delta | ConvertTo-Json -Compress -Depth 4)" }
$entry | Add-Member -NotePropertyName skipped -NotePropertyValue @('gut|test_old')
$delta = Get-FailureDelta @() $false (Get-TestScope @('gut') '') @($entry) @() @('gut|test_b', 'gut|test_old')
if ((Format-Names $delta.newlySkipped) -ne 'gut|test_b' -or @($delta.fixed).Count -ne 0) { $failures += "newly skipped: $($delta | ConvertTo-Json -Compress -Depth 4)" }
if ((Format-FailureDelta $delta) -notmatch '0 fixed, 1 newly skipped \(gut: test_b\)$') { $failures += "console line: $(Format-FailureDelta $delta)" }
# What makes a scope full: every detected runner, no -Filter; else what an explicit list left out.
$scope = Get-TestScope @('gut', 'validate') '' -Detected @('validate', 'gut')
if (-not $scope.Contains('full') -or -not (Test-FullRun ([pscustomobject]@{ scope = [pscustomobject]$scope }))) { $failures += 'every detected runner is a full scope' }
$scope = Get-TestScope @('gut') '' -Detected @('validate', 'gut')
if ($scope.Contains('full') -or ($scope.missing -join ',') -ne 'validate') { $failures += "a partial scope names what is missing: $($scope | ConvertTo-Json -Compress -Depth 4)" }
if ($failures) { $failures | ForEach-Object { Write-Host "FAIL $_" -ForegroundColor Red }; exit 1 }
Write-Host 'failureDelta classes failures as new, still failing and fixed against the last run of the same scope, ignores other scopes and damaged lines, keeps 200 ids and counts how many runs in a row a failure was in'
exit 0
