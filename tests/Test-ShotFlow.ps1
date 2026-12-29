#!/usr/bin/env pwsh
# Self-test of shot -Flow (#464) on tests/shot-flow-fixture: a flow opens a panel with a click and pictures it (the paused game
# behind it, the panel measured as foreground, a hud node not hidden), one pictures a level its gym launched, one after a
# resize; what a game does meanwhile (a countdown, a scene swap, a quit, an error) does not lose a picture unsaid. A flow that stops fails with shot-flow-failed and keeps only the pictures before it; bad flows and flags are refused
# before Godot starts. The flows runner, headless, passes the same flows with a note, and frees the level a flow changed to.
# Needs Godot (GODOT_BIN, or the kit installs it) and a display (Xvfb :99, DISPLAY=:99).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
. (Join-Path $root 'ci/godot/lib/Common.ps1')
. (Join-Path $root 'ci/godot/lib/Palette.ps1')
Import-PaletteCheck
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
$temp = Join-Path ([System.IO.Path]::GetTempPath()) "shotflow-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
$project = Join-Path $temp 'game'
$run = 0
function Invoke-Kit([string]$Command, [string[]]$More) {
    $script:run++
    $err = Join-Path $temp "stderr-$script:run.txt"
    $json = & pwsh -NoProfile -NonInteractive -File $kit $Command -Json -Project $project @More 2>$err
    try { $result = $json | Out-String | ConvertFrom-Json }
    catch { throw "$Command $($More -join ' ') printed no JSON: $((Get-Content -LiteralPath $err -Raw) -replace '\s+$', '')" }
    if (-not $result.PSObject.Properties['error']) { $result | Add-Member -NotePropertyName error -NotePropertyValue ([pscustomobject]@{ code = ''; message = '' }) }
    return $result
}
function Get-Centre($Shot) {
    $image = [GodotCi.PngImage]::Read($Shot.file)
    $rgb = $image.GetPixel([int]($image.Width / 2), [int]($image.Height / 2))
    return '{0:x6}' -f ($rgb -band 0xffffff)
}
function Get-Shot($Result, [string]$Name, $Locale = $null) { return @($Result.shots | Where-Object { $_.name -eq $Name -and $_.locale -eq $Locale })[0] }

try {
    New-Item -ItemType Directory -Force $project | Out-Null
    Copy-Item -Path (Join-Path $PSScriptRoot 'shot-flow-fixture/*') -Destination $project -Recurse
    $all = 'res://flows/options.flow.json,flows/gym.flow.json,res://flows/resized.flow.json'
    $out = Join-Path $temp 'out'
    $r = Invoke-Kit shot @('-Flow', $all, '-Output', $out, '-Resolution', '640x360')
    Assert-True ($r.ok -and @($r.shots).Count -eq 4) "three flows, four pictures: $($r.error | ConvertTo-Json -Depth 5 -Compress) $(@($r.shots | ForEach-Object { Split-Path $_.file -Leaf }) -join ', ')"
    if ($r.ok) {
        $panel = Get-Shot $r 'panel'
        Assert-True ((Split-Path $panel.file -Leaf) -eq 'panel.png' -and $panel.flow -eq 'res://flows/options.flow.json' -and $panel.scene -eq 'res://menu.tscn') "the picture has its step's name, and says its flow and scene: $($panel.file) $($panel.flow) $($panel.scene)"
        Assert-True ((Get-Centre (Get-Shot $r 'menu')) -eq '0000ff' -and (Get-Centre $panel) -eq 'ff0000') 'the panel the click opened is in the second picture and not in the first, though it is in group hud'
        Assert-True ($panel.PSObject.Properties['foreground'] -and $panel.foreground.foregroundPixels -gt 30000) 'the panel is measured as foreground, like any shot'
        Assert-True ((Get-Centre (Get-Shot $r 'level')) -eq '00ff00' -and (Get-Shot $r 'level').scene -eq 'res://level.tscn') 'a level the gym launched is pictured under its own scene'
        $portrait = Get-Shot $r 'portrait'
        Assert-True ($portrait.window.atPicture -eq '360x640' -and $portrait.sizeCause.scene -like 'res://flows/resized.flow.json*' -and (Get-Shot $r 'level').sizeMatches) "a resize step changes that flow's picture only, and is named as the cause: $($portrait.window | ConvertTo-Json -Depth 5 -Compress)"
    }
    # The same pictures again, with a baseline: the flow starts as it did, without what the first run saved in user:// (a black menu).
    $r = Invoke-Kit shot @('-Flow', 'res://flows/options.flow.json', '-Output', (Join-Path $temp 'again'), '-Resolution', '640x360', '-Baseline', $out, '-MaxChangedPercent', '0', '-HideGroup', 'hud')
    Assert-True ($r.error.code -eq 'shot-changed' -and (Get-Shot $r 'menu').compare.changedPercent -eq 0 -and (Get-Shot $r 'panel').compare.changedPercent -gt 0) "-Baseline compares by name, and -HideGroup hud, when given, hides the panel: $($r.error.message)"
    # A flow's pictures are named after its steps, so baselines of its scenes (or of another flow) compare nothing: a limit fails (#533).
    $renamed = Join-Path $temp 'renamed'
    New-Item -ItemType Directory -Force $renamed | Out-Null
    Copy-Item -LiteralPath (Join-Path $out 'menu.png') -Destination (Join-Path $renamed 'title.png')
    $r = Invoke-Kit shot @('-Flow', 'res://flows/options.flow.json', '-Output', (Join-Path $temp 'renamed-after'), '-Resolution', '640x360', '-Baseline', $renamed, '-MaxChangedPercent', '0')
    Assert-True ($r.error.code -eq 'shot-no-baseline' -and $r.error.message -match 'menu\.png' -and $r.error.message -match 'title\.png') "a flow whose steps have no baseline picture fails a limit: $($r.error.code) $($r.error.message)"
    $r = Invoke-Kit shot @('-Flow', 'res://flows/options.flow.json', '-Output', (Join-Path $temp 'pseudo'), '-Resolution', '640x360', '-Pseudo')
    $pseudo = Get-Shot $r 'panel' 'pseudo'
    Assert-True (@($r.shots).Count -eq 4 -and $pseudo -and (Split-Path $pseudo.file -Leaf) -eq 'panel.pseudo.png' -and (Get-Centre $pseudo) -eq 'ff0000') "each locale plays the flow again: $(@($r.shots | ForEach-Object { Split-Path $_.file -Leaf }) -join ', ') $($r.error.message)"

    Assert-True ((Get-Centre (Get-Shot $r 'menu' 'pseudo')) -eq '0000ff') 'and starts without what the first locale saved in user:// (a black menu)'

    # What a game does around a picture: a countdown that unpauses it, a scene freed while -Wait runs, scenes swapped by hand under a
    # name with a bar in it, an exit in the middle of a flow, an error before the step that fails for it.
    $odd = { param([string]$Name, [string]$Steps) Set-Content -LiteralPath (Join-Path $project "$Name.flow.json") -Value "{ ""scene"": ""res://odd.tscn"", ""steps"": [ $Steps ] }" }
    & $odd 'countdown' '{ "call": ".", "method": "countdown" }, { "shot": "counting" }, { "assert": { "node": ".", "prop": "done", "equals": false } }, { "wait_until": { "node": ".", "prop": "done", "equals": true } }, { "wait": 5 }, { "assert": { "node": ".", "prop": "ticks", "gt": 2 } }'
    & $odd 'swapped' '{ "call": ".", "method": "swap" }, { "wait": 2 }, { "shot": "swapped" }, { "assert": { "node": "Floor", "exists": true } }'
    & $odd 'later' '{ "call": ".", "method": "later" }, { "shot": "later" }, { "assert": { "node": "Floor", "exists": true } }'
    $r = Invoke-Kit shot @('-Flow', 'res://countdown.flow.json,res://swapped.flow.json,res://later.flow.json', '-Output', (Join-Path $temp 'odd'), '-Resolution', '640x360', '-Wait', '0.3')
    Assert-True ($r.ok -and @($r.shots).Count -eq 3 -and (Get-Centre (Get-Shot $r 'swapped')) -eq '00ff00' -and (Get-Shot $r 'swapped').scene -eq 'Swapped_In' -and (Get-Shot $r 'later').scene -eq 'res://level.tscn') "a countdown goes on after its picture, a scene swapped by hand or while -Wait runs is the one pictured: $($r.error.message)"
    & $odd 'seeded' '{ "shot": "seeded" }'
    & $odd 'again' '{ "shot": "again" }'
    $r = Invoke-Kit shot @('-Flow', 'res://seeded.flow.json,res://again.flow.json', '-Output', (Join-Path $temp 'seeded'), '-GameArgs', '--seed=7', '-Expect', 'monitor:fixture/seed=7')
    Assert-True ($r.ok -and @($r.shots | Where-Object { @($_.expect).Count -eq 1 -and $_.expect[0].read -eq 7 }).Count -eq 2) "-Expect reads the game's monitor at each picture of each flow: $($r.error.message)"
    & $odd 'quits' '{ "shot": "first" }, { "call": ".", "method": "leave" }, { "wait": 5 }, { "shot": "second" }'
    $r = Invoke-Kit shot @('-Flow', 'res://quits.flow.json,res://flows/gym.flow.json', '-Output', (Join-Path $temp 'quits'))
    Assert-True ($r.error.code -eq 'shot-flow-failed' -and $r.error.message -match 'quits\.flow\.json: the game quit before the end' -and $r.error.message -match 'no picture level' -and @($r.shots).Count -eq 1) "a game that quits in a flow fails, with the pictures it cost: $($r.error.message)"
    & $odd 'errors' '{ "call": ".", "method": "wrong" }, { "assert": { "node": ".", "prop": "ticks", "lt": 0 } }, { "shot": "never" }'
    $r = Invoke-Kit shot @('-Flow', 'res://errors.flow.json', '-Output', (Join-Path $temp 'errors'))
    Assert-True ($r.error.code -eq 'shot-flow-failed' -and $r.error.message -match 'went wrong' -and @($r.engineErrors).Count -ge 1) "an error the game printed is reported with the step that failed: $($r.error.message)"
    if (-not $IsWindows) {
        $link = Join-Path $temp 'link'
        New-Item -ItemType SymbolicLink -Path $link -Target $project | Out-Null
        . (Join-Path $root 'ci/godot/lib/Measure.ps1')
        Assert-True (@(Resolve-ShotFlows @{ ProjectDir = $link } @((Join-Path $project 'flows/gym.flow.json')))[0].Path -eq 'res://flows/gym.flow.json') 'a linked project folder takes the path of the real one'
    }

    $broken = Join-Path $temp 'broken'
    $r = Invoke-Kit shot @('-Flow', 'res://broken/stops.flow.json', '-Output', $broken)
    Assert-True ($r.error.code -eq 'shot-flow-failed' -and $r.error.message -match 'step 2 .*no node Missing' -and @($r.shots).Count -eq 2 -and $r.shots[-1].failed -and (Test-Path -LiteralPath (Join-Path $broken 'broken-stops.failed.png')) -and -not (Test-Path -LiteralPath (Join-Path $broken 'after.png'))) "a step that fails stops the flow, and there is no picture of what was not reached: $($r.error.code) $($r.error.message)"

    # Two paths that come out as one name keep a picture each.
    New-Item -ItemType Directory -Force (Join-Path $project 'a') | Out-Null
    foreach ($same in 'a/b.flow.json', 'a-b.flow.json') { Set-Content -LiteralPath (Join-Path $project $same) -Value '{ "scene": "res://menu.tscn", "steps": [{ "press": "Missing" }] }' }
    $r = Invoke-Kit shot @('-Flow', 'res://a/b.flow.json,res://a-b.flow.json', '-Pseudo', '-Output', (Join-Path $temp 'same'))
    Assert-True ((@(Get-ChildItem -LiteralPath (Join-Path $temp 'same') -Filter 'a-b*.png' | ForEach-Object Name | Sort-Object) -join ',') -eq (('a-b.failed.png', 'a-b-2.failed.png', 'a-b.failed.pseudo.png', 'a-b-2.failed.pseudo.png' | Sort-Object) -join ',')) "two flows whose names come out the same keep a picture each: $($r.error.message)"
    Remove-Item -LiteralPath (Join-Path $project 'a/b.flow.json'), (Join-Path $project 'a-b.flow.json')

    Set-Content -LiteralPath (Join-Path $project 'none.flow.json') -Value '{ "scene": "res://menu.tscn", "steps": [{ "wait": 1 }] }'
    Set-Content -LiteralPath (Join-Path $project 'named.flow.json') -Value '{ "scene": "res://menu.tscn", "steps": [{ "shot": "a/b" }] }'
    Set-Content -LiteralPath (Join-Path $project 'mixed.flow.json') -Value '{ "scene": "res://menu.tscn", "steps": [{ "wait": 3, "shot": "panel" }] }'
    Set-Content -LiteralPath (Join-Path $project 'twice.flow.json') -Value '{ "scene": "res://menu.tscn", "steps": [{ "shot": "Panel" }] }'
    Set-Content -LiteralPath (Join-Path $project 'bad.flow.json') -Value '{ "scene": '
    $ended = Join-Path $temp 'ended'
    $r = Invoke-Kit shot @('-Flow', 'res://none.flow.json', '-Output', $ended)
    Assert-True ($r.ok -and @($r.shots).Count -eq 1 -and (Test-Path -LiteralPath (Join-Path $ended 'none.end.png'))) "a flow without a shot step is pictured at its end: $($r.error.message)"
    foreach ($case in @(
            @{ More = @('-Flow', 'res://named.flow.json'); Match = 'needs a name' }
            @{ More = @('-Flow', 'res://flows/options.flow.json,res://twice.flow.json'); Match = 'used twice' }
            @{ More = @('-Flow', 'res://mixed.flow.json'); Match = 'something else in it \(wait\)' }
            @{ More = @('-Flow', 'res://flows/resized.flow.json', '-RequireResolution', '-Resolution', '640x360'); Match = '-RequireResolution would fail' }
            @{ More = @('-Flow', 'res://bad.flow.json'); Match = 'not valid JSON' }
            @{ More = @('-Flow', 'res://missing.flow.json'); Match = 'no such file' }
            @{ More = @('-Flow', 'res://menu.tscn'); Match = 'not a \*\.flow\.json' }
            @{ More = @('-Flow', (Join-Path $PSScriptRoot 'flows-fixture/test/flows/autoload/a_adds_a_relic.flow.json')); Match = 'not in the project' }
            @{ More = @('-Flow', 'res://flows/options.flow.json', '-Scene', 'res://menu.tscn', '-Frames', '5'); Match = '-Scene, -Frames cannot be used' }
            @{ More = @('-Flow', 'res://flows/resized.flow.json', '-ForceResolution', '-Resolution', '640x360'); Match = 'resize step' })) {
        $r = Invoke-Kit shot ($case.More + @('-Output', (Join-Path $temp 'refused')))
        Assert-True ($r.error.code -eq 'invalid-arguments' -and $r.error.message -match $case.Match) "refused ($($case.Match)): $($r.error.message)"
    }

    # The same flows, headless.
    Remove-Item -LiteralPath (Join-Path $project 'broken') -Recurse
    Remove-Item -Path (Join-Path $project '*.flow.json')
    $results = Join-Path $temp 'results'
    $r = Invoke-Kit test @('-Runners', 'flows', '-Results', $results)
    $log = Get-Content -LiteralPath (Join-Path $results 'flows/flows.log') -Raw
    Assert-True ($r.ok -and $log -match 'options\.flow\.json took no picture for its shot steps \(menu, panel\)') "the flows runner passes a flow with shot steps, and says they took no picture: $($r.error | ConvertTo-Json -Depth 5 -Compress)"
    Assert-True ($log -match 'gym\.flow\.json left Level in the root window \(freed\)' -and $log -notmatch 'options\.flow\.json [^\r\n]*left Level') 'the level a flow changed to is freed after that flow, not left to the next'
}
finally { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue }
if ($failures.Count) { throw "$($failures.Count) shot -Flow check(s) failed" }
Write-Host 'shot -Flow pictures what a flow reaches, and fails when it is not reached.'
