#!/usr/bin/env pwsh
# Self-test of test's -Results guard (unsafe-results-dir): the folder is wiped before each run, so the kit refuses the
# project, the current folder and their parents, and a non-empty folder that is not from a test run, inside the project (-Results test would
# delete the game's tests) or anywhere else (#525), also when build made the folder or left its log in it; it accepts a new or empty folder, one with only a .gdignore (which it keeps, #553) or a system's own files, and one holding its own earlier results. The refusals
# come before any setup; the accepted runs use the architecture runner on a copy of examples/gdscript and need Godot
# (GODOT_BIN, or the kit installs it); -NoGodot runs only the refusals.
param([switch]$NoGodot)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$work = Join-Path ([System.IO.Path]::GetTempPath()) "results-dir-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
$project = Join-Path $work 'game'
New-Item -ItemType Directory -Force $work | Out-Null
Copy-Item -Recurse -LiteralPath (Join-Path $root 'examples/gdscript') -Destination $project
$failures = @()

function Invoke-KitTest([string]$Results) {
    $out = & pwsh -NoProfile -NonInteractive -File $kit test -Project $project -Runners architecture -Results $Results -Json 2>$null
    return ($out -join "`n") | ConvertFrom-Json
}

Push-Location $work
try {
    # Somebody's own folders, outside the project and in it: a summary.json of another tool does not make one the kit's.
    $keep = Join-Path $work 'keep'; $report = Join-Path $work 'report'; $notes = Join-Path $project 'notes'
    New-Item -ItemType Directory -Force $keep, $report, $notes | Out-Null
    foreach ($dir in $keep, $report, $notes) { Set-Content -LiteralPath (Join-Path $dir 'thesis.txt') -Value 'thesis' }
    Set-Content -LiteralPath (Join-Path $report 'summary.json') -Value '{ "title": "mine" }'
    Set-Content -LiteralPath (Join-Path $notes 'summary.json') -Value 'not JSON'
    # The kit's own detect -Json has runners and godotVersion as a summary has; an array is no summary, whatever is in it.
    $detected = Join-Path $work 'detected'; $list = Join-Path $work 'list'
    New-Item -ItemType Directory -Force $detected, $list | Out-Null
    foreach ($dir in $detected, $list) { Set-Content -LiteralPath (Join-Path $dir 'thesis.txt') -Value 'thesis' }
    & pwsh -NoProfile -NonInteractive -File $kit detect -Project $project -Json 2>$null | Set-Content -LiteralPath (Join-Path $detected 'summary.json')
    if (-not (Get-Content -LiteralPath (Join-Path $detected 'summary.json') -Raw | ConvertFrom-Json).runners) { $failures += 'detect -Json gave no runners, so the case of a saved one checks nothing' }
    Set-Content -LiteralPath (Join-Path $list 'summary.json') -Value '[{ "runners": [], "godotVersion": "4.8.0", "minCoverage": 0 }]'
    $hidden = Join-Path $work 'hidden'; New-Item -ItemType Directory -Force $hidden | Out-Null
    $secret = New-Item -ItemType File (Join-Path $hidden '.env')
    if ($IsWindows) { $secret.Attributes = 'Hidden' }
    # A .gdignore is nobody's work, but does not cover for a file beside it; a folder of that name is somebody's.
    $marked = Join-Path $work 'marked'; $odd = Join-Path $work 'odd'
    New-Item -ItemType Directory -Force $marked, (Join-Path $odd '.DS_Store') | Out-Null
    New-Item -ItemType File (Join-Path $marked '.gdignore') | Out-Null
    foreach ($file in (Join-Path $marked 'thesis.txt'), (Join-Path $odd '.DS_Store/thesis.txt')) { Set-Content -LiteralPath $file -Value 'thesis' }
    $refused = @(
        @{ Name = 'a folder with a .gdignore beside somebody''s file'; Results = $marked }
        @{ Name = 'a folder with a folder named .DS_Store'; Results = $odd }
        @{ Name = 'a project folder with files the kit did not make'; Results = (Join-Path $project 'test') }
        @{ Name = 'a folder outside the project with files the kit did not make'; Results = $keep }
        @{ Name = 'a folder with another tool''s summary.json'; Results = $report }
        @{ Name = 'a folder in the project with a summary.json that is not JSON'; Results = $notes }
        @{ Name = 'a folder with a saved detect -Json as summary.json'; Results = $detected }
        @{ Name = 'a folder with an array as summary.json'; Results = $list }
        @{ Name = 'a folder with only a hidden file'; Results = $hidden }
        @{ Name = 'the project'; Results = $project }
        @{ Name = 'the current folder'; Results = '.' }
    )
    foreach ($case in $refused) {
        $d = Invoke-KitTest $case.Results
        if ($d.ok -or $d.error.code -ne 'unsafe-results-dir') { $failures += "$($case.Name): should be refused with unsafe-results-dir, got $($d | ConvertTo-Json -Depth 3 -Compress)" }
    }
    if (-not (Test-Path -LiteralPath $secret.FullName)) { $failures += 'a refused -Results deleted a hidden file' }
    foreach ($dir in $keep, $report, $notes, $detected, $list) { if (-not (Test-Path -LiteralPath (Join-Path $dir 'thesis.txt'))) { $failures += "a refused -Results deleted the files in $dir" } }
    foreach ($file in 'marked/.gdignore', 'marked/thesis.txt', 'odd/.DS_Store/thesis.txt') { if (-not (Test-Path -LiteralPath (Join-Path $work $file))) { $failures += "a refused -Results deleted $file" } }
    if (-not (Test-Path -LiteralPath (Join-Path $project 'test/test_score.gd'))) { $failures += 'a refused -Results deleted the project''s tests' }

    if (-not $NoGodot) {
        $results = Join-Path $project 'test-results'
        $d = Invoke-KitTest $results
        if (-not $d.ok) { $failures += "a new folder inside the project should be accepted: $($d.error | ConvertTo-Json -Depth 10 -Compress)" }
        if (-not (Test-Path -LiteralPath (Join-Path $results '.gdignore'))) { $failures += 'results inside the project should get a .gdignore, or the next export packs them (#613)' }
        Set-Content -LiteralPath (Join-Path $results 'old.txt') -Value 'from an earlier run'
        $d = Invoke-KitTest $results
        if (-not $d.ok) { $failures += "the kit's own results folder should be accepted again: $($d.error | ConvertTo-Json -Depth 10 -Compress)" }
        if (Test-Path -LiteralPath (Join-Path $results 'old.txt')) { $failures += 'the results folder was not cleared' }
        $empty = Join-Path $project 'empty'
        New-Item -ItemType Directory -Force $empty | Out-Null
        $d = Invoke-KitTest $empty
        if (-not $d.ok) { $failures += "an empty folder inside the project should be accepted: $($d.error | ConvertTo-Json -Depth 10 -Compress)" }
        # Prepared so that Godot leaves the results alone: accepted, and the .gdignore is still there after each run.
        $prepared = Join-Path $project 'prepared'
        New-Item -ItemType Directory -Force $prepared | Out-Null
        foreach ($name in '.gdignore', '.DS_Store', 'Thumbs.db', 'desktop.ini') { New-Item -ItemType File (Join-Path $prepared $name) | Out-Null }
        foreach ($run in 'first', 'second') {
            $d = Invoke-KitTest $prepared
            if (-not $d.ok) { $failures += "a folder with only a .gdignore and system files should be accepted ($run run): $($d.error | ConvertTo-Json -Depth 10 -Compress)" }
            if (-not (Test-Path -LiteralPath (Join-Path $prepared '.gdignore'))) { $failures += "the $run run deleted the .gdignore" }
        }
        # Outside the project: a new folder, then the same one with its earlier results; and one that only holds build's log.
        $outside = Join-Path $work 'outside'
        foreach ($what in 'a new folder outside the project', 'the kit''s own results folder outside the project') {
            $d = Invoke-KitTest $outside
            if (-not $d.ok) { $failures += "$what should be accepted: $($d.error | ConvertTo-Json -Depth 10 -Compress)" }
        }
        if (Test-Path -LiteralPath (Join-Path $outside '.gdignore')) { $failures += 'results outside the project need no .gdignore' }
        $built = Join-Path $work 'built'
        foreach ($dir in $built, $keep) {
            foreach ($run in 1, 2) { & pwsh -NoProfile -NonInteractive -File $kit build -Project $project -Results $dir -Json *> $null }   # twice: the second log replaces the first
            if (-not (Test-Path -LiteralPath (Join-Path $dir 'hyperdot.log'))) { $failures += "build should write its log to $dir" }
        }
        $d = Invoke-KitTest $built
        if (-not $d.ok) { $failures += "a folder that holds only what build wrote should be accepted: $($d.error | ConvertTo-Json -Depth 10 -Compress)" }
        $d = Invoke-KitTest $keep
        if ($d.ok -or $d.error.code -ne 'unsafe-results-dir' -or -not (Test-Path -LiteralPath (Join-Path $keep 'thesis.txt'))) { $failures += "build's log in somebody's folder should not make it the kit's: $($d | ConvertTo-Json -Depth 3 -Compress)" }
        # A folder build made, a file added later, build again: the first log says nothing about the file.
        $later = Join-Path $work 'later'
        & pwsh -NoProfile -NonInteractive -File $kit build -Project $project -Results $later -Json *> $null
        Set-Content -LiteralPath (Join-Path $later 'thesis.txt') -Value 'thesis'
        & pwsh -NoProfile -NonInteractive -File $kit build -Project $project -Results $later -Json *> $null
        $d = Invoke-KitTest $later
        if ($d.ok -or $d.error.code -ne 'unsafe-results-dir' -or -not (Test-Path -LiteralPath (Join-Path $later 'thesis.txt'))) { $failures += "a file added to a folder build made should be safe: $($d | ConvertTo-Json -Depth 3 -Compress)" }
        # A test run that was stopped (a log, no summary), also with a build after it; and a summary without a log.
        Remove-Item -LiteralPath (Join-Path $outside 'summary.json')
        & pwsh -NoProfile -NonInteractive -File $kit build -Project $project -Results $outside -Json *> $null
        $d = Invoke-KitTest $outside
        if (-not $d.ok) { $failures += "a stopped test run's folder should be accepted: $($d.error | ConvertTo-Json -Depth 10 -Compress)" }
        Remove-Item -LiteralPath (Join-Path $outside 'hyperdot.log')
        $d = Invoke-KitTest $outside
        if (-not $d.ok) { $failures += "earlier results without their log should be accepted: $($d.error | ConvertTo-Json -Depth 10 -Compress)" }
    }
} finally {
    Pop-Location
    Remove-Item -Recurse -Force -LiteralPath $work
}

if ($failures) { $failures | ForEach-Object { Write-Host "FAIL $_" -ForegroundColor Red }; exit 1 }
Write-Host "test refuses a -Results folder whose wiping would delete files that are not from a test run, inside the project or not, and accepts new, empty and its own folders$(if ($NoGodot) { ' (-NoGodot: refusals only)' })"
# The refused kit runs above failed on purpose; GitHub's pwsh wrapper would exit with their code.
exit 0
