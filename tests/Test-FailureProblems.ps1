#!/usr/bin/env pwsh
# Self-test of a failure's problems, truncated and report (#540): one case can stand for many problems, and an agent that reads the JSON must
# see how many and whether it was shown them all. JUnit files as the kit's own runners write them (one problem a line, several on one line,
# a list cut at 50), the data and l10n runners' own cases, a GUT report, which has only a test's first failed assertion, with its log,
# and validate's log.
# Runs without Godot.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
foreach ($lib in 'Common', 'Report', 'Runners', 'Status', 'Localization', 'Data') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
$dir = Join-Path ([System.IO.Path]::GetTempPath()) "problems-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
function Get-Failures([string]$Runner, [object[]]$Cases, [string[]]$Log = @()) {
    $results = Join-Path $dir ([guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Force $results | Out-Null
    Write-JUnitCases (Join-Path $results "$Runner.junit.xml") $Runner $Cases
    if ($Log.Count) { Set-Content -LiteralPath (Join-Path $results "$Runner.log") -Value $Log }
    return @((Write-TestSummary $Runner $results 0).Failures)
}
function Assert-Failure($Failure, [int]$Problems, [bool]$Truncated, [string]$What) {
    $right = $Failure.Problems -eq $Problems -and $Failure.Truncated -eq $Truncated -and [bool]$Failure.Report -eq $Truncated
    Assert-True ($right -and (-not $Truncated -or (Test-Path -LiteralPath $Failure.Report))) "$What ($($Failure.Problems) problems, truncated $($Failure.Truncated), report $($Failure.Report))"
}

try {
    $f = Get-Failures 'placement' @(
        @{ Name = 'one'; Failure = 'a lamp floats' }
        @{ Name = 'six'; Failure = (1..6 | ForEach-Object { "lamp $_ floats" }) -join "`n" }
        @{ Name = 'twelve'; Failure = (1..12 | ForEach-Object { "lamp $_ floats" }) -join "`n" }
        @{ Name = 'long'; Failure = (1..3 | ForEach-Object { "lamp $_ $('x' * 300)" }) -join "`n" }
        @{ Name = 'one line'; Failure = "off screen; $('too small ' * 80)"; Problems = 2 }
        @{ Name = 'none'; Failure = '' })
    Assert-True ($f.Count -eq 5) "a case with no failure is none ($($f.Count))"
    Assert-Failure $f[0] 1 $false 'one problem is shown whole'
    Assert-Failure $f[1] 6 $false 'six problems are shown whole'
    Assert-Failure $f[2] 12 $true 'twelve problems are cut, and the count says so'
    Assert-Failure $f[3] 3 $true 'three long problems are cut at 600 characters'
    Assert-Failure $f[4] 2 $false 'two findings on one line are whole in the message'

    # What the log says around a failure is no part of it: a whole failure stays whole, however long the log.
    $log = @('res://a/one.tscn') + @(1..30 | ForEach-Object { "expected line $_ of the log, res://x$_.gd:$_" })
    Assert-Failure @(Get-Failures 'placement' @(@{ Name = 'a/one.tscn'; Failure = 'a lamp floats' }) $log)[0] 1 $false 'the log around a failure does not make it truncated'
    Assert-Failure @(Get-Failures 'smoke' @(@{ Name = 'smoke'; Failure = @('Invalid access to a null') * 120 -join "`n" }))[0] 1 $false 'an error that repeats every frame counts once'

    # The lists cut at 50, from the runners themselves.
    $list = New-ListCase 'untranslated' @(1..60 | ForEach-Object { "'K$_' has no fr" })
    Assert-Failure @(Get-Failures 'l10n' @($list))[0] 60 $true 'sixty entries count, though the report lists 50'
    Assert-Failure @(Get-Failures 'data' @(New-ListCase 'table x' @("'a' appears twice", "'a' appears twice", "'a' has no price")))[0] 3 $true 'two rows with one text count as two, and one line of them is shown'
    Assert-True (@((New-ListCase 'x' @()).Failure)[0] -eq '' -and (New-ListCase 'x' $null).Problems -eq 0) 'a list with nothing in it is no failure'
    $game = Join-Path $dir 'game'
    New-Item -ItemType Directory -Force (Join-Path $game 'data') | Out-Null
    ConvertTo-Json -Depth 6 @{ tables = @{ items = @{ file = 'data/items.json'; id = 'id'; fields = @{ price = @{ type = 'int' } } } } } | Set-Content -LiteralPath (Join-Path $game 'data.json')
    ConvertTo-Json -Depth 4 -InputObject @(1..12 | ForEach-Object { @{ id = "i$_"; price = 'free' } }) | Set-Content -LiteralPath (Join-Path $game 'data/items.json')
    $data = @(Get-Failures 'data' @(Get-DataCases $game))
    Assert-True ($data.Count -eq 1) "one table fails ($($data.Count))"
    Assert-Failure $data[0] 12 $true 'a table with twelve bad rows'
    New-Item -ItemType Directory -Force (Join-Path $game 'translations') | Out-Null
    Set-Content -LiteralPath (Join-Path $game 'translations/t.csv') -Value (@('keys,en,fr') + @(1..8 | ForEach-Object { "K$_,Text $_," }))
    $l10n = @(Get-Failures 'l10n' @(Get-TranslationCases $game) | Where-Object { $_.Name -eq 'l10n.untranslated' })
    Assert-Failure $l10n[0] 8 $true 'eight untranslated keys'

    # GUT 9.7.1's report and log: tests that fail more than one assertion, one name in two scripts and in an inner class, a test with
    # parameters, prints that look like GUT's own lines, assertions that fail with the same text, and a test the log does not have.
    $gut = Join-Path $dir 'gut'
    New-Item -ItemType Directory -Force $gut | Out-Null
    $case = { param($Class, $Name) "<testcase name=`"$Name`" status=`"fail`" classname=`"$Class`"><failure message=`"failed`"><![CDATA[[1] expected to equal [2]:  first`n            at line 3]]></failure></testcase>" }
    Set-Content -LiteralPath (Join-Path $gut 'gut.junit.xml') -Value ('<testsuites>' + (@(
        (& $case 'test/a.gd' 'test_two'), (& $case 'test/a.gd.TestInner' 'test_two'), (& $case 'test/a.gd' 'test_params'), (& $case 'test/b.gd' 'test_two'),
        (& $case 'test/b.gd' 'test_long'), (& $case 'test/b.gd' 'test_many'), (& $case 'test/b.gd' 'test_same'), (& $case 'test/gone.gd' 'test_x')) -join '') + '</testsuites>')
    $assert = { param([string]$Text) "    [Failed]:  [1] expected to equal [2]:  $Text", '      at line 3' }
    Set-Content -LiteralPath (Join-Path $gut 'gut.log') -Value (@(
        'res://test/a.gd', '* test_two') + (& $assert 'first') + @('res://levels/a.tscn loaded', 'res://test/a.gd', 'res://test/b.gd', '* star') + (& $assert 'second') +
        @('* test_params<parameterized>') + @(1..3 | ForEach-Object { & $assert "row $_" }) + @('0/2 passed.', '',
        'res://test/a.gd.TestInner', '* test_two') + (& $assert 'first') + (& $assert 'inner') + @('0/1 passed.', '',
        'res://test/b.gd', '* test_two') + (& $assert 'first') + @('* test_long') + (& $assert 'first') + (& $assert ((1..12 | ForEach-Object { "finding $_" }) -join "`n")) + @('* test_many') + @(1..9 | ForEach-Object { & $assert "many $_" }) +
        @('* test_same') + (& $assert 'first') + (& $assert 'first') + @('0/3 passed.', '= Run Summary', 'res://test/a.gd', '- test_two') + (& $assert 'first'))
    # A script that does not load has a report of its own, with its own count.
    Write-JUnitCases (Join-Path $gut 'gut-load.junit.xml') 'gut' @(@{ Name = 'res://test/bad.gd'; Failure = (1..11 | ForEach-Object { "Parse Error: $_" }) -join "`n" })
    $f = @{}; foreach ($one in (Write-TestSummary 'gut' $gut 1).Failures) { $f[$one.Name] = $one }
    Assert-Failure $f['test/a.gd.test_two'] 2 $false 'a GUT test with two failed assertions, whatever it prints'
    Assert-True ($f['test/a.gd.test_two'].Details -match 'second') 'its details have the second one'
    Assert-Failure $f['test/a.gd.TestInner.test_two'] 2 $false 'a test of the same name in an inner class'
    Assert-True ($f['test/a.gd.TestInner.test_two'].Details -match 'inner' -and $f['test/a.gd.TestInner.test_two'].Details -notmatch 'second') "its details are its own: $($f['test/a.gd.TestInner.test_two'].Details -replace "`n", ' | ')"
    Assert-Failure $f['test/a.gd.test_params'] 3 $false 'a test with parameters'
    Assert-Failure $f['test/b.gd.test_two'] 1 $false 'a test of the same name in another script'
    Assert-Failure $f['test/b.gd.test_long'] 2 $true 'a second assertion whose text has twelve lines'
    Assert-Failure $f['test/b.gd.test_many'] 9 $true 'nine failed assertions'
    Assert-Failure $f['test/b.gd.test_same'] 2 $true 'two assertions that failed with the same text'
    Assert-Failure $f['test/gone.gd.test_x'] 1 $false 'a test the log does not have'
    Assert-Failure $f['gut.res://test/bad.gd'] 11 $true 'a script with eleven parse errors'

    # A GUT script that does not load: the line that says so is not one more problem.
    $log = Join-Path $dir 'load.log'
    Set-Content -LiteralPath $log -Value 'SCRIPT ERROR: Parse Error: Function "f()" not found in base self.', '   at: GDScript::reload (res://test/bad.gd:3)', 'Ignoring script res://test/bad.gd because it does not extend GutTest'
    $unloaded = @(Get-GutLoadFailures $log $dir)
    Assert-True ($unloaded.Count -eq 1 -and $unloaded[0].Problems -eq 1) 'a GUT script with one parse error has one problem'

    # validate: one mistake is three lines of its report.
    $log = Join-Path $dir 'validate.log'
    Set-Content -LiteralPath $log -Value '@@validate begin res://bad.gd', 'SCRIPT ERROR: Parse Error: Function "f()" not found in base self.', '   at: GDScript::reload (res://bad.gd:3)',
        'ERROR: Failed to load script "res://bad.gd" with error "Parse error".', '@@validate end res://bad.gd script does not compile', '@@validate done 1'
    $bad = @(ConvertFrom-ValidateLog $log)
    Assert-True ($bad[0].Problems -eq 1) "one undefined function is one problem ($($bad[0].Problems) in: $($bad[0].Failure -replace "`n", ' | '))"
} finally {
    if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
}
if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed" -ForegroundColor Red; exit 1 }
Write-Host 'a failure says how many problems it has, whether the JSON shows them all, and where the rest is'
