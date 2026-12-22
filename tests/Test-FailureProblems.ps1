#!/usr/bin/env pwsh
# Self-test of a failure's problems, truncated and report (#540): one case can stand for many problems, and an agent that reads the JSON must
# see how many and whether it was shown them all. JUnit files as the kit's own runners write them (one problem a line, several on one line,
# a list cut at 50), the data and l10n runners' own cases, and a GUT report, which has only a test's first failed assertion, with its log.
# Runs without Godot.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
foreach ($lib in 'Common', 'Report', 'Status', 'Localization', 'Data') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
$dir = Join-Path ([System.IO.Path]::GetTempPath()) "problems-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
function Get-Failures([string]$Runner, [object[]]$Cases) {
    $results = Join-Path $dir ([guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Force $results | Out-Null
    Write-JUnitCases (Join-Path $results "$Runner.junit.xml") $Runner $Cases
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

    # The lists cut at 50, from the runners themselves.
    $list = New-ListCase 'untranslated' @(1..60 | ForEach-Object { "'K$_' has no fr" })
    Assert-Failure @(Get-Failures 'l10n' @($list))[0] 60 $true 'sixty entries count, though the report lists 50'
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

    # GUT 9.7.1's report and log for tests that fail more than one assertion, two of them with one name.
    $gut = Join-Path $dir 'gut'
    New-Item -ItemType Directory -Force $gut | Out-Null
    $case = { param($Class, $Name) "<testcase name=`"$Name`" status=`"fail`" classname=`"$Class`"><failure message=`"failed`"><![CDATA[[1] expected to equal [2]:  a`n            at line 3]]></failure></testcase>" }
    Set-Content -LiteralPath (Join-Path $gut 'gut.junit.xml') -Value "<testsuites>$(& $case 'test/a.gd' 'test_two')$(& $case 'test/b.gd' 'test_two')$(& $case 'test/b.gd.TestInner' 'test_deep')$(& $case 'test/gone.gd' 'test_x')</testsuites>"
    $assert = '    [Failed]:  [1] expected to equal [2]:  a', '      at line 3'
    Set-Content -LiteralPath (Join-Path $gut 'gut.log') -Value (@('res://test/a.gd', '* test_two') + $assert + $assert + @('* test_next') + $assert +
        @('0/2 passed.', '', 'res://test/b.gd', '* test_two') + $assert + @('0/1 passed.', 'res://test/b.gd.TestInner', '* test_deep') + $assert + $assert + $assert +
        @('0/1 passed.', '= Run Summary', 'res://test/a.gd', '- test_two') + $assert)
    $count = @(foreach ($one in (Write-TestSummary 'gut' $gut 1).Failures) { $one.Problems }) -join ','
    Assert-True ($count -eq '2,1,3,1') "a GUT test counts its own failed assertions, 1 when the log does not have it ($count)"
} finally {
    if (Test-Path -LiteralPath $dir) { Remove-Item -LiteralPath $dir -Recurse -Force }
}
if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed" -ForegroundColor Red; exit 1 }
Write-Host 'a failure says how many problems it has, whether the JSON shows them all, and where the rest is'
