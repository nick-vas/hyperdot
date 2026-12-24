#!/usr/bin/env pwsh
# Self-test of `deck`, the Steam Deck check, on tests/deck-fixture (a 1080p UI scaled to 1280x800): good.tscn passes all
# four parts; bad.tscn has a 12 px hint (8 px at 1280x800, under Valve's 9) and a button past the right edge, so textsize
# and layout fail while shot still runs; a tight -BudgetMs fails bench; bench measures every scene given;
# a window that is not 1280x800 fails; without a display, textsize and layout still run
# and shot and bench fail with no-display. Somebody's own files in layout/ or textsize/ are kept (unsafe-results-dir), an earlier run's replaced. Every part runs, and one verdict (deck-failed) names the parts that failed.
# Needs Godot and a display: on Linux start `Xvfb :99 &` and set DISPLAY=:99 (not xvfb-run, which breaks -Json).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$fixture = Join-Path $PSScriptRoot 'deck-fixture'
# The kit's own functions first: this script's Invoke-Deck below replaces the kit's of the same name.
foreach ($lib in 'Common', 'Deck') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
if ($IsLinux -and -not $env:DISPLAY) { throw 'deck needs a display: start Xvfb :99 & and set DISPLAY=:99' }
$temp = Join-Path ([IO.Path]::GetTempPath()) "deck-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
function Invoke-Deck([string[]]$Arguments, [string]$Results = (Join-Path $temp "r$([guid]::NewGuid().ToString('N').Substring(0, 6))")) {
    $out = pwsh -NoProfile -NonInteractive -File $kit deck -Json -Quiet -Project $fixture -Results $Results -Seconds 1 -Warmup 0 -Frames 5 @Arguments 2>$null
    return $(if ($out) { ($out -join "`n") | ConvertFrom-Json } else { $null })
}
function Get-Part($Doc, [string]$Name) { @($Doc.deck.parts | Where-Object { $_.part -eq $Name })[0] }
function Format-Parts($Doc) { if ($Doc -and $Doc.PSObject.Properties['deck']) { @($Doc.deck.parts | ForEach-Object { "$($_.part)=$(if ($_.ok) { 'ok' } else { $_.code })" }) -join ' ' } else { '(no deck)' } }

# The frame cap against the Deck's displays (no Godot): Steam's store page shows the average frame rate and a histogram from Decks at their
# default limit (90 Hz OLED, 60 Hz LCD), and a cap that does not divide the display's rate alternates between two rates there.
$w60 = @(Get-DeckPacingWarnings 60)
Assert-True ($w60.Count -eq 1 -and $w60[0] -match 'OLED' -and $w60[0] -match 'alternate between 90 and 45 fps') "a cap of 60 is uneven on the OLED's 90 Hz only (90 and 45): $($w60 -join ' | ')"
$w45 = @(Get-DeckPacingWarnings 45)
Assert-True ($w45.Count -eq 1 -and $w45[0] -match 'LCD' -and $w45[0] -match 'alternate between 60 and 30 fps') "a cap of 45 is uneven on the LCD's 60 Hz only (60 and 30): $($w45 -join ' | ')"
$w50 = @(Get-DeckPacingWarnings 50)
Assert-True ($w50.Count -eq 2) "a cap of 50 is uneven on both: $($w50.Count)"
Assert-True (@(Get-DeckPacingWarnings 0).Count -eq 0 -and @(Get-DeckPacingWarnings 30).Count -eq 0 -and @(Get-DeckPacingWarnings 90).Count -eq 0 -and @(Get-DeckPacingWarnings 144).Count -eq 0) 'no cap, 30 (divides both), 90 and 144 (at or above both) pace evenly'
$capDir = Join-Path ([IO.Path]::GetTempPath()) "deck-cap-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
New-Item -ItemType Directory -Force $capDir | Out-Null
Set-Content -LiteralPath (Join-Path $capDir 'project.godot') -Value "config_version=5`n`n[application]`n`nconfig/name=`"Cap`"`nrun/max_fps=60`n"
Assert-True ((Get-ProjectMaxFps $capDir) -eq 60 -and (Get-ProjectMaxFps $fixture) -eq 0) 'the cap is read from project.godot (60), and a project without one has none (0)'
Remove-Item -LiteralPath $capDir -Recurse -Force

try {
    # Somebody's own files under the names of deck's folders (#551): refused before anything runs, and all kept. A findings.json
    # without the runner's log proves nothing, nor does a log Godot did not write; a file named layout is not a folder of the kit's either.
    $foreign = [ordered]@{ 'layout/plan.txt' = 'a file in layout'; 'textsize/notes/plan.txt' = 'a folder in textsize'; 'layout/findings.json' = 'a findings.json of another tool'; 'layout/layout.log' = 'a layout.log of another tool'; 'layout' = 'a file named layout' }
    foreach ($path in $foreign.Keys) {
        $keep = Join-Path $temp "keep-$($path -replace '\W', '-')"
        $file = Join-Path $keep $path
        New-Item -ItemType Directory -Force (Split-Path $file) | Out-Null
        Set-Content -LiteralPath $file -Value 'plan'
        $d = Invoke-Deck @('-Scene', 'res://good.tscn', '-BudgetMs', '1000') -Results $keep
        Assert-True ($d -and -not $d.ok -and $d.error.code -eq 'unsafe-results-dir' -and (Test-Path -LiteralPath $file -PathType Leaf) -and @(Get-ChildItem -LiteralPath $keep -Recurse -File -Force).Count -eq 1) "deck keeps $($foreign[$path]) and stops: $(if ($d -and $d.PSObject.Properties['error']) { "$($d.error.code) $($d.error.message)" })"
    }

    # A budget far above any machine's p99 for this scene: the bench part is about running, not this machine's speed.
    $d = Invoke-Deck @('-Scene', 'res://good.tscn', '-BudgetMs', '1000') -Results (Join-Path $temp 'twice')
    Assert-True ($d -and $d.ok -and $d.deck.ok -and @($d.deck.parts).Count -eq 4 -and @($d.deck.parts | Where-Object { -not $_.ok }).Count -eq 0) "good.tscn passes every part: $(Format-Parts $d)"
    Assert-True ($d.deck.resolution -eq '1280x800' -and $d.deck.budgetMs -eq 1000 -and $d.bench.resolution -eq '1280x800' -and $d.bench.label -eq 'steam deck') "bench ran at 1280x800 with the given budget: $($d.bench.resolution), $($d.deck.budgetMs)"
    Assert-True ($d.deck.framePacing.maxFps -eq 0 -and @($d.deck.framePacing.warnings).Count -eq 0 -and $d.deck.framePacing.displays.'Steam Deck OLED' -eq 90) 'deck reports the frame pacing (no cap in the fixture: no warning)'
    $shot = @($d.shots)[0]
    Assert-True ($shot -and (Test-Path -LiteralPath $shot.file) -and $shot.width -eq 1280 -and $shot.height -eq 800) "the screenshot is 1280x800: $(if ($shot) { "$($shot.width)x$($shot.height)" })"

    # The same folder again: the first run's files are replaced, and nothing but them was there.
    $stale = @(foreach ($part in 'textsize', 'layout') { foreach ($name in "$part.log", "$part.junit.xml", 'findings.json') { Join-Path $temp "twice/$part/$name" } })
    foreach ($file in $stale) { Set-Content -LiteralPath $file -Value $(if ($file -like '*textsize.log') { "stale`nGodot Engine v4.7" } elseif ($file -like '*.log') { "stale`n@@layout done" } else { 'stale' }) }
    foreach ($name in '.gdignore', '.DS_Store') { Set-Content -LiteralPath (Join-Path $temp "twice/layout/$name") -Value '' }
    # A run killed before its log's first lines were written.
    Clear-Content -LiteralPath (Join-Path $temp 'twice/textsize/textsize.log')
    $d = Invoke-Deck @('-Scene', 'res://bad.tscn') -Results (Join-Path $temp 'twice')
    Assert-True (Test-Path -LiteralPath (Join-Path $temp 'twice/layout/.gdignore')) 'a .gdignore in layout does not stop deck, and is kept'
    Assert-True (@($stale | Where-Object { -not (Test-Path -LiteralPath $_) -or (Get-Content -LiteralPath $_ -Raw) -match '(?m)^stale' }).Count -eq 0) 'a second run in the same folder replaces the first one''s files'
    $text = Get-Part $d 'textsize'; $layout = Get-Part $d 'layout'
    Assert-True ($d -and $d.error.code -eq 'deck-failed' -and $d.error.message -match 'textsize' -and $d.error.message -match 'layout') "bad.tscn fails as deck-failed, naming textsize and layout: $(if ($d) { $d.error.message })"
    Assert-True ($text -and $text.code -eq 'tests-failed' -and "$($text.failures.message)" -match 'Hint font size 12' -and $text.failures[0].name -match '1280x800') "textsize names the 12 px hint at 1280x800: $(if ($text) { $text.message })"
    Assert-True ($layout -and $layout.code -eq 'tests-failed' -and "$($layout.failures.name)" -match 'steam_deck' -and "$($layout.failures.message)" -match 'off-screen') "layout names the button off the Deck's screen: $(if ($layout) { $layout.message })"
    Assert-True ((Get-Part $d 'shot').ok) 'shot still ran after the failures before it'
    Assert-True ($d.deck.budgetMs -eq 33.3) "the Deck budget is 33.3 ms (30 fps) by default: $($d.deck.budgetMs)"

    $d = Invoke-Deck @('-Scene', 'res://good.tscn', '-BudgetMs', '0.001')
    $bench = Get-Part $d 'bench'
    Assert-True ($d -and $d.error.code -eq 'deck-failed' -and $bench.code -eq 'bench-over-budget' -and (Get-Part $d 'textsize').ok) "a budget nobody meets fails only the bench part: $(Format-Parts $d)"

    # Every scene is benchmarked, not only the first (often the menu), and a scene that fails does not hide the next (#472).
    $d = Invoke-Deck @('-Scene', 'res://good.tscn,res://bad.tscn', '-BudgetMs', '1000')
    $bench = Get-Part $d 'bench'
    Assert-True ($bench -and $bench.ok -and @($bench.scenes).Count -eq 2 -and (@($bench.scenes.scene) -join ',') -eq 'res://good.tscn,res://bad.tscn' -and @($bench.scenes | Where-Object { $_.p99Ms -gt 0 -and (Test-Path -LiteralPath $_.result) }).Count -eq 2 -and $bench.p99Ms -eq ($bench.scenes.p99Ms | Measure-Object -Maximum).Maximum -and $d.bench.frameMs.p99 -eq $bench.p99Ms) "bench measures every scene, its numbers the slowest's: $($bench | ConvertTo-Json -Depth 4 -Compress)"

    # A settings autoload that restores its own window size: neither the picture nor the benchmark is at the Deck's.
    $kept = $fixture; $fixture = Join-Path $temp 'restores'
    New-Item -ItemType Directory -Force $temp | Out-Null
    Copy-Item -LiteralPath $kept -Destination $fixture -Recurse
    Set-Content -LiteralPath (Join-Path $fixture 'settings.gd') -Value "extends Node`n`n`nfunc _ready() -> void:`n`tget_window().size = Vector2i(1000, 700)"
    Add-Content -LiteralPath (Join-Path $fixture 'project.godot') -Value "`n[autoload]`n`nSettings=`"*res://settings.gd`""
    $d = Invoke-Deck @('-Scene', 'res://good.tscn', '-BudgetMs', '1000')
    $shot = Get-Part $d 'shot'; $bench = Get-Part $d 'bench'
    Assert-True ($d.error.code -eq 'deck-failed' -and $shot.code -eq 'shot-size' -and $bench.code -eq 'bench-size' -and $bench.resolution -eq '1000x700') "a window that is not 1280x800 fails shot and bench: $(Format-Parts $d), $($bench.resolution)"
    # A game that keeps its 16:9 picture with bars is fine on a Deck: the window has the size, the picture's is a warning.
    Remove-Item -LiteralPath (Join-Path $fixture 'settings.gd')
    (Get-Content -LiteralPath (Join-Path $kept 'project.godot') -Raw) -replace 'aspect="expand"', 'aspect="keep"' | Set-Content -LiteralPath (Join-Path $fixture 'project.godot') -NoNewline
    $d = Invoke-Deck @('-Scene', 'res://good.tscn', '-BudgetMs', '1000')
    Assert-True ((Get-Part $d 'shot').ok -and (Get-Part $d 'bench').ok) "bars from the stretch aspect do not fail it: $(Format-Parts $d)"
    # So are bars from a content scale a scene sets, and a project that starts fullscreen gets a window of the Deck's size.
    (Get-Content -LiteralPath (Join-Path $fixture 'project.godot') -Raw) -replace 'window/stretch/mode', "window/size/mode=3`nwindow/stretch/mode" | Set-Content -LiteralPath (Join-Path $fixture 'project.godot') -NoNewline
    Set-Content -LiteralPath (Join-Path $fixture 'scaled.gd') -Value "extends Control`n`n`nfunc _ready() -> void:`n`tget_window().content_scale_size = Vector2i(1280, 720)"
    Set-Content -LiteralPath (Join-Path $fixture 'scaled.tscn') -Value "[gd_scene format=3]`n`n[ext_resource type=`"Script`" path=`"res://scaled.gd`" id=`"1`"]`n`n[node name=`"Scaled`" type=`"Control`"]`nscript = ExtResource(`"1`")"
    $d = Invoke-Deck @('-Scene', 'res://good.tscn,res://scaled.tscn', '-BudgetMs', '1000')
    $bench = Get-Part $d 'bench'
    Assert-True ((Get-Part $d 'shot').ok -and $bench.ok -and @($bench.scenes | Where-Object { $_.resolution -eq '1280x800' }).Count -eq 2) "a fullscreen project and a content scale do not either: $(Format-Parts $d)"
    # A scene's engine errors stay its own when a later scene is clean.
    Set-Content -LiteralPath (Join-Path $fixture 'scaled.gd') -Value "extends Control`n`n`nfunc _ready() -> void:`n`tpush_error(`"first scene broke`")"
    $d = Invoke-Deck @('-Scene', 'res://scaled.tscn,res://good.tscn', '-BudgetMs', '1000')
    $bench = Get-Part $d 'bench'
    Assert-True ($bench.code -eq 'engine-errors' -and @($bench.scenes[0].engineErrors).Count -ge 1 -and @($bench.scenes[1].engineErrors).Count -eq 0 -and $bench.scenes[1].ok) "each scene keeps its own engine errors: $(Format-Parts $d)"
    $fixture = $kept

    $d = Invoke-Deck @('-Resolution', '1920x1080')
    Assert-True ($d -and $d.error.code -eq 'invalid-arguments') "deck refuses another -Resolution: $(if ($d) { $d.error.code })"

    if ($IsLinux) {
        $saved = $env:DISPLAY
        Remove-Item Env:DISPLAY
        try { $d = Invoke-Deck @('-Scene', 'res://good.tscn') } finally { $env:DISPLAY = $saved }
        Assert-True ($d -and $d.error.code -eq 'deck-failed' -and (Get-Part $d 'textsize').ok -and (Get-Part $d 'layout').ok -and
            (Get-Part $d 'shot').code -eq 'no-display' -and (Get-Part $d 'bench').code -eq 'no-display') "without a display the headless parts pass and the others say no-display: $(Format-Parts $d)"
    }
} finally {
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures.Count) { throw "$($failures.Count) deck check(s) failed" }
Write-Host 'Deck self-test passed'
exit 0
