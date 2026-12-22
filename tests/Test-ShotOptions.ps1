#!/usr/bin/env pwsh
# Self-test of shot -Options (#459) on tests/options-fixture: one floor, a ColorRect in the hyperdot_subject group, whose
# colour the --floor= argument picks, and a second scene of the same floor in its light shade. docs/STYLE.md gives the floor
# a ramp (Dark, Mid, Light) and two UI colours, one of them a near-black outside the ramp. Checks that three shades of the
# ramp pass and make one side-by-side sheet; that two shades a glance cannot tell apart, a near-black outside the ramp, a
# subject too small to judge, no subject at all and a colour off the palette each fail with their own code and no sheet;
# that two scenes compare the same way; that -Expect tells a flag the game never read (shot-expect-unmet, #482), with and
# without -Options; and that the flags that do not go with -Options are refused.
# Needs Godot (GODOT_BIN, or the kit installs it) and a display (Xvfb :99, DISPLAY=:99).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$fixture = Join-Path $PSScriptRoot 'options-fixture'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
$output = Join-Path ([System.IO.Path]::GetTempPath()) "hyperdot-options-$PID"

# One run of shot -Options; returns the parsed -Json result.
function Invoke-Options([string]$Name, [string[]]$Arguments) {
    $all = @('shot', '-Json', '-Project', $fixture, '-Resolution', '480x270', '-Frames', '5', '-Output', (Join-Path $output $Name)) + $Arguments
    $text = pwsh -NoProfile -NonInteractive -File $kit @all 2>$null
    return ($text | ConvertFrom-Json)
}
function Get-Row($Json, [string]$Value) { @($Json.options.rows | Where-Object { $_.value -eq $Value })[0] }
function Get-Codes($Row) { @($Row.problems | ForEach-Object { $_.code }) }

# The plan, without Godot: folders that would collide get the option's number, scenes sharing a file name their path.
foreach ($lib in Get-ChildItem -LiteralPath (Join-Path $root 'ci/godot/lib') -Filter '*.ps1') { . $lib.FullName }
$script:CatchStops = $true
$plan = Resolve-ShotOptions -Options 'tilt=-15,0,15' -Scene @() -GameArgs @()
$folders = @($plan.Options | ForEach-Object { $_.Folder })
Assert-True (@($folders | Sort-Object -Unique).Count -eq 3) "-15, 0 and 15 get three folders ($($folders -join ', '))"
$plan = Resolve-ShotOptions -Options 'x=+,..,a' -Scene @() -GameArgs @()
Assert-True (@($plan.Options | Where-Object { $_.Folder -match '^\.*$' }).Count -eq 0) "no option writes into -Output itself or its parent ($(@($plan.Options | ForEach-Object { $_.Folder }) -join ', '))"
$plan = Resolve-ShotOptions -Options 'scenes' -Scene 'res://a/floor.tscn,res://b/floor.tscn' -GameArgs @()
Assert-True ((@($plan.Options | ForEach-Object { $_.Label }) -join ' ') -eq 'a/floor b/floor') 'two scenes named floor are labelled by their path'
$plan = Resolve-ShotOptions -Options 'scenes' -Scene 'res://floor.tscn,res://floor.scn' -GameArgs @()
Assert-True ((@($plan.Options | ForEach-Object { $_.Label }) -join ' ') -eq 'res://floor.tscn res://floor.scn') 'two scenes differing only in extension are labelled by the whole path'
$code = $null
try { [void](Resolve-ShotOptions -Options 'floor=a,b' -Scene @() -GameArgs '--view=close,--floor=z') } catch { $code = $_.Exception.Data['HyperdotCode'] }
Assert-True ($code -eq 'invalid-arguments') "a -GameArgs that already sets --floor is refused ($code)"
$script:CatchStops = $false

try {
    # Three shades of the ramp: every option passes, one sheet with all three.
    $good = Invoke-Options 'good' @('-Options', 'floor=dark,mid,light')
    Assert-True ($good.ok -eq $true) 'three ramp shades pass'
    Assert-True ($good.options.name -eq 'floor' -and @($good.options.values).Count -eq 3) 'options names the argument and its values'
    Assert-True (@($good.options.rows).Count -eq 3 -and @($good.options.rows | Where-Object { -not $_.ok }).Count -eq 0) 'three rows, all ok'
    Assert-True (@($good.options.ramps).Count -eq 1 -and $good.options.ramps[0].group -eq 'World floor' -and @($good.options.ramps[0].shades).Count -eq 3) 'the ramp of the World floor group is read from STYLE.md'
    $dark = Get-Row $good 'dark'; $light = Get-Row $good 'light'
    Assert-True ($dark.subject.percent -gt 50 -and $dark.subject.percent -lt 65) "the floor covers about 59% of the picture ($($dark.subject.percent))"
    Assert-True ([math]::Abs($dark.subject.lightness - 23) -le 2 -and [math]::Abs($light.subject.lightness - 62) -le 2) "the subject's L* follows the shade (dark $($dark.subject.lightness), light $($light.subject.lightness))"
    Assert-True ($dark.closest -eq 'floor=mid' -and $dark.changedPercent -ge 90) "dark's closest option is mid, and it differs ($($dark.changedPercent)%)"
    Assert-True ($good.options.sheet -and (Test-Path -LiteralPath $good.options.sheet)) 'the options sheet is written'
    if ($good.options.sheet -and (Test-Path -LiteralPath $good.options.sheet)) {
        $bytes = [System.IO.File]::ReadAllBytes($good.options.sheet)
        $width = ([int]$bytes[16] -shl 24) -bor ([int]$bytes[17] -shl 16) -bor ([int]$bytes[18] -shl 8) -bor [int]$bytes[19]
        Assert-True ($width -ge 3 * 400) "the sheet holds the three pictures side by side ($width px wide)"
    }
    $shots = @($good.shots)
    Assert-True ($shots.Count -eq 3 -and @($shots | Where-Object { $_.option -and $_.subject -and $_.options }).Count -eq 3) 'shots[] carries option, subject and options for each picture'

    # Two shades a glance cannot tell apart.
    $alike = Invoke-Options 'alike' @('-Options', 'floor=mid,near')
    Assert-True ($alike.ok -eq $false -and $alike.error.code -eq 'shot-options-alike') "mid and near are refused as alike ($($alike.error.code))"
    Assert-True ((Get-Codes (Get-Row $alike 'near')) -contains 'shot-options-alike') 'the near row names the alike problem'
    Assert-True (-not $alike.options.sheet) 'no sheet when an option fails'
    Assert-True (@($alike.options.rows | Where-Object { $_.ok }).Count -eq 0) 'rows that fail a check say ok: false'

    # A near-black on the palette, but outside the floor's ramp.
    $range = Invoke-Options 'range' @('-Options', 'floor=mid,shadow')
    Assert-True ($range.ok -eq $false -and $range.error.code -eq 'shot-options-out-of-range') "shadow is outside the ramp ($($range.error.code))"
    Assert-True ((Get-Codes (Get-Row $range 'shadow')) -contains 'shot-options-out-of-range' -and @(Get-Codes (Get-Row $range 'mid')).Count -eq 0) 'only the shadow row is out of range'

    # A subject too small to judge.
    $small = Invoke-Options 'small' @('-Options', 'floor=mid,small')
    Assert-True ($small.ok -eq $false -and $small.error.code -eq 'shot-subject-small') "a 16x12 floor is too small ($($small.error.code))"

    # No subject at all.
    $none = Invoke-Options 'none' @('-Options', 'floor=mid,none')
    Assert-True ($none.ok -eq $false -and $none.error.code -eq 'shot-subject-missing') "no hyperdot_subject node ($($none.error.code))"
    Assert-True ((Get-Row $none 'none').subject.missing -eq $true) 'the row says the subject is missing'

    # A colour off the palette: the default limit of 5% applies with a STYLE.md palette.
    $pink = Invoke-Options 'pink' @('-Options', 'floor=mid,pink')
    Assert-True ($pink.ok -eq $false -and $pink.error.code -eq 'shot-off-palette') "magenta is off the palette ($($pink.error.code))"
    Assert-True (-not $pink.options.sheet) 'no sheet for an off-palette option'

    # A failing run into the folder of a passing one removes the old sheet.
    $oldSheet = $good.options.sheet
    $again = Invoke-Options 'good' @('-Options', 'floor=mid,near')
    Assert-True ($again.ok -eq $false -and -not (Test-Path -LiteralPath $oldSheet)) 'a failing run deletes the sheet an earlier run left'

    # Two scenes compared as options.
    $scenes = Invoke-Options 'scenes' @('-Options', 'scenes', '-Scene', 'res://floor.tscn,res://floor_light.tscn')
    Assert-True ($scenes.ok -eq $true -and $null -eq $scenes.options.name -and @($scenes.options.rows).Count -eq 2) 'two scenes pass as options'
    Assert-True ($scenes.options.sheet -and (Test-Path -LiteralPath $scenes.options.sheet)) 'the scenes sheet is written'

    # -Expect (#482): the monitor floor/option reads the option's place in the list, 1 (mid) when the game was given none.
    $read = Invoke-Options 'read' @('-Options', 'floor=dark,mid,light', '-Expect', 'monitor:floor/option=option')
    Assert-True ($read.ok -eq $true -and @($read.shots | Where-Object { @($_.expect).Count -eq 1 -and $_.expect[0].ok }).Count -eq 3) "options the game read pass ($(if (-not $read.ok) { $read.error.message }))"
    $unread = Invoke-Options 'unread' @('-Options', 'wall=a,b', '-Expect', 'monitor:floor/option=option')
    Assert-True ($unread.ok -eq $false -and $unread.error.code -eq 'shot-expect-unmet') "a flag the game does not read fails ($($unread.error.code))"
    Assert-True ($unread.error.message -match 'did not act on --wall') "and is named as the likely cause of options that look alike ($($unread.error.message))"
    Assert-True ((Get-Codes (Get-Row $unread 'a')) -contains 'shot-expect-unmet' -and (Get-Codes (Get-Row $unread 'b')) -contains 'shot-options-alike') 'the rows say which picture was not what it says, and that the two are alike'
    Assert-True ($alike.error.message -match '=option would tell') 'options that look alike with no -Expect say how to check the flag'
    $one = Invoke-Options 'expect' @('-Scene', 'res://floor.tscn,res://floor_light.tscn', '-GameArgs', '--floor=light', '-Expect', 'monitor:floor/option=2')
    Assert-True ($one.ok -eq $true -and @($one.shots | Where-Object { $_.expect[0].read -eq 2 }).Count -eq 2) "without -Options every picture is checked ($(if (-not $one.ok) { $one.error.message }))"
    $wrong = Invoke-Options 'wrong' @('-GameArgs', '--flor=light', '-Expect', 'monitor:floor/option=2,monitor:floor/none=1')
    Assert-True ($wrong.ok -eq $false -and $wrong.error.code -eq 'shot-expect-unmet' -and $wrong.error.message -match 'read 1, not 2' -and $wrong.error.message -match 'floor/none is not registered') "a misspelt flag and a missing monitor are named ($($wrong.error.message))"
    Assert-True (@($wrong.shots).Count -eq 1 -and $wrong.shots[0].expect[1].registered -eq $false -and $null -eq $wrong.shots[0].expect[1].read) 'the picture is still reported, with what each monitor read'
    # A monitor outlives its scene (floor.gd leaves it): it must not answer for a later scene that registers none.
    $stale = Invoke-Options 'stale' @('-Scene', 'res://floor.tscn,res://plain.tscn', '-Expect', 'monitor:floor/option=1')
    Assert-True ($stale.error.code -eq 'shot-expect-unmet' -and $stale.shots[0].expect[0].ok -and $stale.shots[1].expect[0].registered -eq $false) "an earlier scene's monitor does not stand for a later one ($($stale.error.message))"
    # Alike, but the expectation that failed is another flag's: --floor is not blamed.
    $other = Invoke-Options 'other' @('-Options', 'floor=mid,near', '-Expect', 'monitor:day/hour=12')
    Assert-True ($other.error.code -eq 'shot-expect-unmet' -and $other.error.message -notmatch 'did not act on --floor' -and $other.error.message -match '=option would tell') "only an unmet =option blames the option's flag ($($other.error.message))"
    $same = Invoke-Options 'same' @('-Options', 'floor=1,1.0', '-Expect', 'monitor:floor/option=option')
    Assert-True ($same.error.code -eq 'invalid-arguments') "options that are one number are refused ($($same.error.message))"
    foreach ($bad in ',', 'floor=2', 'monitor:floor/option', 'monitor:floor/option=light', 'monitor:floor/option=sweep', 'monitor:floor/option=option', 'monitor:a=1,monitor:a=2') {
        $d = Invoke-Options 'bad' @('-Expect', $bad)
        Assert-True ($d.ok -eq $false -and $d.error.code -eq 'invalid-arguments') "-Expect $bad is refused ($($d.error.message))"
    }

    # Refusals.
    $one = Invoke-Options 'one' @('-Options', 'floor=mid')
    Assert-True ($one.ok -eq $false -and $one.error.code -eq 'invalid-arguments') "one value is refused ($($one.error.code))"
    $base = Invoke-Options 'base' @('-Options', 'floor=dark,mid', '-Baseline', (Join-Path $output 'none'))
    Assert-True ($base.ok -eq $false -and $base.error.code -eq 'invalid-arguments') "-Baseline with -Options is refused ($($base.error.code))"
    $oneScene = Invoke-Options 'onescene' @('-Options', 'scenes', '-Scene', 'res://floor.tscn')
    Assert-True ($oneScene.ok -eq $false -and $oneScene.error.code -eq 'invalid-arguments') "-Options scenes with one scene is refused ($($oneScene.error.code))"
} finally {
    Remove-Item -LiteralPath $output -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed"; exit 1 }
Write-Host 'All shot -Options checks passed'
# The last kit runs are refused on purpose; GitHub's pwsh wrapper would exit with their code.
exit 0
