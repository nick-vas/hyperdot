#!/usr/bin/env pwsh
# Self-test of test -Coverage for GDScript run by GUT: which lines count as statements (forms/edge.gd has those easy to get wrong), marks
# that move no line, and a small game (tests/gd-coverage-fixture) whose covered lines were counted by hand. The game stays as it was, the
# marked copy is deleted, and a copy that does not run as the game did fails the coverage, not the tests. -NoGodot runs only the first part.
# The second needs Godot and the .NET SDK (reportgenerator is a .NET tool).
param([switch]$NoGodot)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
foreach ($lib in 'Common', 'Report', 'Runners', 'WorkingTree', 'GdStatements', 'GdCoverage', 'PlantedBugs') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
Start-KitCoverage 'test'
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$fixture = Join-Path $PSScriptRoot 'gd-coverage-fixture'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}

$edge = [System.IO.File]::ReadAllText((Join-Path $fixture 'forms/edge.gd')) -replace "`r"
$want = '5,7,9,11,13,15,17,18,19,20,21,23,26,29,30,31,32,33,34,35,37,38,39,41,43,44,49,50,52'
foreach ($end in "`n", "`r`n") {
    $text = $edge.Replace("`n", $end); $name = if ($end.Length -eq 2) { 'CRLF' } else { 'LF' }
    $statements = @(Get-GdStatements $text)
    $got = @($statements | ForEach-Object Line) -join ','
    Assert-True ($got -eq $want) "the statements of edge.gd ($name): $got"
    $marked = Add-GdMarks $text $statements 7
    # Without the marks and the blanks around them it is the same text, line by line.
    $plain = $marked -replace ([regex]::Escape($script:GdCoverMark) + '\[\d+\] = 1; ')
    $same = @(Compare-Object ($text -split "`n") ($plain -split "`n") -CaseSensitive | ForEach-Object InputObject)
    Assert-True (($marked -split "`n").Count -eq ($text -split "`n").Count -and $same.Count -eq 0) "marks keep every line where it was ($name): $($same -join ' | ')"
    Assert-True ([regex]::Matches($marked, '\.n\[(\d+)\] = 1').Count -eq $statements.Count -and $marked.Contains('.n[35] = 1; pass')) "each statement has a mark of its own ($name)"
}

if (-not $NoGodot) {
    $temp = Join-Path ([System.IO.Path]::GetTempPath()) "gd-coverage-$PID"
    try {
        $game = Join-Path $temp 'my game'      # a space in the path
        New-Item -ItemType Directory -Force $temp | Out-Null
        Copy-Item -Recurse $fixture $game
        function Invoke-Kit([string[]]$More, [hashtable]$Environment = @{}) {
            foreach ($key in $Environment.Keys) { [Environment]::SetEnvironmentVariable($key, $Environment[$key]) }
            $out = & pwsh -NoProfile -NonInteractive -File $kit test -Project $game -Runners gut -Results (Join-Path $temp 'results') -Json @More 2>(Join-Path $temp 'stderr.log')
            foreach ($key in $Environment.Keys) { [Environment]::SetEnvironmentVariable($key, $null) }
            return ($out -join "`n") | ConvertFrom-Json -AsHashtable
        }
        $hashes = { @(foreach ($file in Find-ProjectFiles -Root $game -Filter '*.gd') { "$($file.Name) $((Get-FileHash -LiteralPath $file.FullName).Hash)" }) + (Get-FileHash -LiteralPath (Join-Path $game 'project.godot')).Hash -join '|' }
        [void](Invoke-Kit @())
        $before = & $hashes
        # hub.gd 1 of 1, rules.gd 3 of 4, never_loaded.gd 0 of 2, edge.gd 1 of 29 (marked, it must still compile).
        $doc = Invoke-Kit @('-Coverage')
        Assert-True ($doc.ok -and $doc.coverage.linePercent -eq 13.8) "5 of 36 lines are covered: $($doc.coverage | ConvertTo-Json -Compress -Depth 5) $("$($doc['error'] | ConvertTo-Json -Compress -Depth 5)")"
        Assert-True ((& $hashes) -eq $before -and -not (Test-Path -LiteralPath (Join-Path $game 'hyperdot_cover.gd'))) 'the game is as it was'
        Assert-True (@(Get-ChildItem -LiteralPath ([System.IO.Path]::GetTempPath()) -Directory -Filter 'hyperdot-cover-*').Count -eq 0) 'the marked copy is gone'
        [xml]$xml = Get-Content -LiteralPath (Join-Path $temp 'results/gut/coverage/gut.cobertura.xml') -Raw
        $rows = @($xml.coverage.packages.package.classes.class | ForEach-Object { "$($_.name) $(@($_.lines.line | Where-Object hits -eq '1').Count)/$(@($_.lines.line).Count)" } | Sort-Object)
        Assert-True (($rows -join ', ') -eq 'forms.edge.gd 1/29, hub.gd 1/1, parts.never_loaded.gd 0/2, parts.rules.gd 3/4') "one row for each script: $($rows -join ', ')"

        # Tests outside test/ whose class comes from GutTest through one of the game's own, a folder named obj, and a strict game with an
        # annotation on a line of its own above a statement of several lines.
        New-Item -ItemType Directory -Force (Join-Path $game 'spec'), (Join-Path $game 'obj') | Out-Null
        $written = [ordered]@{
            'parts/tables.gd' = "class_name Tables`n`n`nstatic func one() -> int:`n`treturn 1`n"      # no extends: valid, a RefCounted
            'spec/game_test.gd' = "class_name GameTest`nextends GutTest`n`n`nfunc one() -> int:`n`treturn 1`n"
            'spec/test_crate.gd' = "extends GameTest`n`n`nfunc test_crate() -> void:`n`tassert_eq(Crate.half(7), More.two() + one())`n"
            'obj/more.gd' = "class_name More`nextends RefCounted`n`n`nstatic func two() -> int:`n`treturn 2`n"
            'parts/crate.gd' = "class_name Crate`nextends RefCounted`n`n`nstatic func half(a: int) -> int:`n`t@warning_ignore(`"integer_division`")  # whole cells`n`t# rounds down`n`n`tvar z: int = maxi(`n`t`ta / 2,`n`t`t0)`n`treturn z`n"
            '.gutconfig.json' = '{ "dirs": ["res://test", "res://spec"], "include_subdirs": true, "should_exit": true }' }
        foreach ($name in $written.Keys) { Set-Content -LiteralPath (Join-Path $game $name) -Value $written[$name] }
        $settings = Join-Path $game 'project.godot'; $text = Get-Content -LiteralPath $settings -Raw
        Set-Content -LiteralPath $settings -Value $text.Replace('[debug]', "[debug]`n`ngdscript/warnings/integer_division=2`ngdscript/warnings/inferred_declaration=2`ngdscript/warnings/return_value_discarded=2")
        Remove-Item -LiteralPath (Join-Path $game 'forms') -Recurse      # not written for such a game
        Set-Content -LiteralPath (Join-Path $game 'test/test_rules.gd') -Value ((Get-Content -LiteralPath (Join-Path $game 'test/test_rules.gd') -Raw) -replace '(?s)func test_edge.*')
        $doc = Invoke-Kit @('-Coverage')
        [xml]$xml = Get-Content -LiteralPath (Join-Path $temp 'results/gut/coverage/gut.cobertura.xml') -Raw
        $rows = @($xml.coverage.packages.package.classes.class | ForEach-Object { "$($_.name) $(@($_.lines.line | Where-Object hits -eq '1').Count)/$(@($_.lines.line).Count)" } | Sort-Object)
        Assert-True ($doc.ok -and ($rows -join ', ') -eq 'hub.gd 1/1, parts.crate.gd 2/2, parts.never_loaded.gd 0/2, parts.rules.gd 3/4, parts.tables.gd 0/1') "a strict game with tests in spec/: $($rows -join ', ') $("$($doc['error'] | ConvertTo-Json -Compress -Depth 5)")"

        # A copy that does not run as the game did: this test crashes there only.
        Set-Content -LiteralPath (Join-Path $game 'test/test_place.gd') -Value "extends GutTest`n`n`nfunc test_place() -> void:`n`tif FileAccess.file_exists(`"res://hyperdot_cover.gd`"):`n`t`tOS.crash(`"only on the copy`")`n`tpass_test(`"`")"
        $doc = Invoke-Kit @('-MinCoverage', '5')
        Assert-True ($doc.error.code -eq 'coverage-tool-failed' -and $doc.error.message -match 'marked copy' -and @($doc.runnerResults).Count -eq 1 -and $doc.runnerResults[0].failed -eq 0) "a marked copy that crashes fails the coverage and keeps the results: $($doc.error.code) $($doc.error.message)"
        Remove-Item -LiteralPath (Join-Path $game 'test/test_place.gd')
        $doc = Invoke-Kit @('-MinCoverage', '99')
        Assert-True ($doc.error.code -eq 'coverage-below-minimum') "a floor above it fails: $($doc.error.code) $($doc.error.message)"
    } finally { if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue } }
}

if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed" -ForegroundColor Red; exit 1 }
Write-Host 'GDScript coverage: all checks passed'
# The checks above end with a run that fails on purpose; GitHub's pwsh wrapper would exit with its code.
exit 0
