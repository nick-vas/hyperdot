#!/usr/bin/env pwsh
# Self-test of test's -Results guard (unsafe-results-dir): the folder is wiped before each run, so the kit refuses the
# project, the current folder and their parents, and a non-empty folder it did not make, inside the project (-Results test
# would delete the game's tests) or outside it (#525); it accepts, in both places, a new or empty folder and one holding its
# own earlier results, known by its run log or its summary.json (another tool's summary.json does not count, nor does the log
# another command wrote among files that were there first). The refusals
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

# Folders outside the project with files the kit did not make: name -> file -> content.
$outside = [ordered]@{
    'documents'       = @{ 'thesis.txt' = 'thesis' }
    'hidden'          = @{ '.keep' = 'notes' }
    'other-summary'   = @{ 'summary.json' = '{ "total": 3 }'; 'thesis.txt' = 'thesis' }
    'broken-summary'  = @{ 'summary.json' = '{ not json'; 'thesis.txt' = 'thesis' }
    'list-summary'    = @{ 'summary.json' = '[1, 2]'; 'thesis.txt' = 'thesis' }
    'empty-summary'   = @{ 'summary.json' = ''; 'thesis.txt' = 'thesis' }
    'brackets [1]'    = @{ 'thesis.txt' = 'thesis' }
}
foreach ($name in $outside.Keys) {
    $dir = [System.IO.Directory]::CreateDirectory((Join-Path $work $name)).FullName
    foreach ($file in $outside[$name].Keys) { [System.IO.File]::WriteAllText((Join-Path $dir $file), $outside[$name][$file]) }
}

Push-Location $work
try {
    $refused = @(
        @{ Name = 'a project folder with files the kit did not make'; Results = (Join-Path $project 'test') }
        @{ Name = 'the project'; Results = $project }
        @{ Name = 'the current folder'; Results = '.' }
        foreach ($name in $outside.Keys) { @{ Name = "a folder outside the project with files the kit did not make ($name)"; Results = (Join-Path $work $name) } }
    )
    foreach ($case in $refused) {
        $d = Invoke-KitTest $case.Results
        if ($d.ok -or $d.error.code -ne 'unsafe-results-dir') { $failures += "$($case.Name): should be refused with unsafe-results-dir, got $($d | ConvertTo-Json -Depth 3 -Compress)" }
    }
    if (-not (Test-Path -LiteralPath (Join-Path $project 'test/test_score.gd'))) { $failures += 'a refused -Results deleted the project''s tests' }
    foreach ($name in $outside.Keys) {
        $left = @(Get-ChildItem -LiteralPath (Join-Path $work $name) -Force | ForEach-Object Name | Sort-Object) -join ', '
        $expected = @($outside[$name].Keys | Sort-Object) -join ', '
        if ($left -ne $expected) { $failures += "a refused -Results changed the folder '$name': it held $expected, now $left" }
    }

    # Another command's run log does not make a folder the kit's. shot fails here (no such scene, or no display) after opening its log;
    # twice, because the second log replaces the first. In a new folder the same log leaves it free for test.
    $logged = Join-Path $work 'documents'
    $shared = Join-Path $work 'shared'
    foreach ($dir in $logged, $logged, $shared) {
        $null = & pwsh -NoProfile -NonInteractive -File $kit shot -Project $project -Scene res://missing.tscn -Output $dir -Json 2>$null
        if (-not (Test-Path -LiteralPath (Join-Path $dir 'hyperdot.log'))) { $failures += "shot wrote no run log into $dir, so the log cases check nothing" }
    }
    $d = Invoke-KitTest $logged
    if ($d.ok -or $d.error.code -ne 'unsafe-results-dir') { $failures += "a folder of documents that shot wrote its log into should be refused, got $($d | ConvertTo-Json -Depth 3 -Compress)" }
    if (-not (Test-Path -LiteralPath (Join-Path $logged 'thesis.txt'))) { $failures += 'test deleted a document beside another command''s run log' }

    if (-not $NoGodot) {
        Set-Content -LiteralPath (Join-Path $shared 'export.txt') -Value 'from another command'
        $d = Invoke-KitTest $shared
        if (-not $d.ok) { $failures += "a folder another command of the kit made should be accepted: $($d.error | ConvertTo-Json -Depth 10 -Compress)" }
        foreach ($place in @{ Name = 'inside'; Dir = $project }, @{ Name = 'outside'; Dir = $work }) {
            $results = Join-Path $place.Dir 'test-results'
            $d = Invoke-KitTest $results
            if (-not $d.ok) { $failures += "a new folder $($place.Name) the project should be accepted: $($d.error | ConvertTo-Json -Depth 10 -Compress)" }
            # Known by its run log alone (a run stopped before its summary), then by its summary.json alone.
            foreach ($gone in 'summary.json', 'hyperdot.log') {
                Remove-Item -LiteralPath (Join-Path $results $gone)
                Set-Content -LiteralPath (Join-Path $results 'old.txt') -Value 'from an earlier run'
                $d = Invoke-KitTest $results
                if (-not $d.ok) { $failures += "the kit's own results folder $($place.Name) the project, without $gone, should be accepted again: $($d.error | ConvertTo-Json -Depth 10 -Compress)" }
                if (Test-Path -LiteralPath (Join-Path $results 'old.txt')) { $failures += "the results folder $($place.Name) the project, without $gone, was not cleared" }
            }
            $empty = Join-Path $place.Dir 'empty'
            New-Item -ItemType Directory -Force $empty | Out-Null
            foreach ($clutter in '.gdignore', '.DS_Store', 'Thumbs.db', 'desktop.ini') { [System.IO.File]::WriteAllText((Join-Path $empty $clutter), '') }
            $d = Invoke-KitTest $empty
            if (-not $d.ok) { $failures += "a folder with nothing but .gdignore and system files $($place.Name) the project should be accepted: $($d.error | ConvertTo-Json -Depth 10 -Compress)" }
            if (-not (Test-Path -LiteralPath (Join-Path $empty '.gdignore'))) { $failures += "test deleted the .gdignore of a results folder $($place.Name) the project" }
        }
    }
} finally {
    Pop-Location
    Remove-Item -Recurse -Force -LiteralPath $work
}

if ($failures) { $failures | ForEach-Object { Write-Host "FAIL $_" -ForegroundColor Red }; exit 1 }
Write-Host "test refuses a -Results folder whose wiping would delete files the kit did not make, inside and outside the project, and accepts new, empty and its own folders$(if ($NoGodot) { ' (-NoGodot: refusals only)' })"
# The refused kit runs above failed on purpose; GitHub's pwsh wrapper would exit with their code.
exit 0
