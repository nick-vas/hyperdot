#!/usr/bin/env pwsh
# Self-test that bench measures the scene and size it was asked for (#472), on tests/bench-fixture/moves_on.tscn, a level that can
# send the game to a menu at once or in the measured run, load itself again, remove itself or resize the window: leaving or
# removing itself fails with bench-scene-replaced and adds no bench.csv row, a reload passes, another window size fails with
# bench-size, and without -Scene, or with -Expect met, a change of scene is only a warning. The window runs need a display.
# Needs Godot (GODOT_BIN, or the kit installs it).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
$temp = Join-Path ([IO.Path]::GetTempPath()) "bench-scene-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
$game = Join-Path $temp 'game'
New-Item -ItemType Directory -Force $temp | Out-Null
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'bench-fixture') -Destination $game -Recurse
$project = Join-Path $game 'project.godot'
(Get-Content -LiteralPath $project -Raw) -replace 'res://fly\.tscn', 'res://moves_on.tscn' | Set-Content -LiteralPath $project -NoNewline
function Invoke-SceneBench([string]$Name, [string[]]$Arguments) {
    $out = pwsh -NoProfile -NonInteractive -File $kit bench -Json -Quiet -Project $game -Results (Join-Path $temp $Name) -Warmup 0.3 -Seconds 1 @Arguments 2>$null
    return $(if ($out) { $out | ConvertFrom-Json } else { $null })
}
function Get-Code($Doc) { if ($Doc -and $Doc.PSObject.Properties['error']) { $Doc.error.code } }
function Show-Doc($Doc) { if ($Doc) { "$(if ($Doc.PSObject.Properties['error']) { "$($Doc.error.code): $($Doc.error.message) " })$(if ($Doc.PSObject.Properties['bench']) { $Doc.bench | Select-Object scenes, sceneAtEnd, sceneReplacedAt, sceneWarning, resolution, sizeMatches | ConvertTo-Json -Depth 4 -Compress })" } }
$level = @('-Headless', '-Scene', 'res://moves_on.tscn')
try {
    $d = Invoke-SceneBench 'stays' $level
    Assert-True ($d -and $d.ok -and @($d.bench.scenes).Count -eq 1 -and $d.bench.scenes[0].scene -eq 'res://moves_on.tscn' -and $d.bench.scenes[0].frames -eq $d.bench.frames -and $null -eq $d.bench.sceneReplacedAt -and $null -eq $d.bench.sceneWarning) "a level that stays passes, every frame in it: $(Show-Doc $d)"

    $d = Invoke-SceneBench 'menu' ($level + @('-GameArgs', '--to-menu', '-BudgetMs', '0.001'))
    Assert-True ((Get-Code $d) -eq 'bench-scene-replaced' -and $d.error.message -match '^100% of the measured frames were not in res://moves_on\.tscn but in res://menu\.tscn' -and @($d.bench.scenes).Count -eq 1 -and $d.bench.scenes[0].scene -eq 'res://menu.tscn') "a level sent to the menu at once fails before the budget: $(Show-Doc $d)"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $temp 'menu/bench.csv')) -and (Test-Path -LiteralPath (Join-Path $temp 'menu/bench.json'))) 'it keeps its bench.json and adds no row to the trend'

    $d = Invoke-SceneBench 'later' ($level + @('-GameArgs', '--later'))
    Assert-True ((Get-Code $d) -eq 'bench-scene-replaced' -and @($d.bench.scenes).Count -eq 2 -and $d.bench.sceneReplacedAt -gt 0.6 -and $d.bench.sceneReplacedAt -lt 1.2) "one that leaves during the run fails too, with the moment: $(Show-Doc $d)"

    $d = Invoke-SceneBench 'gone' ($level + @('-GameArgs', '--gone'))
    Assert-True ((Get-Code $d) -eq 'bench-scene-replaced' -and $d.error.message -match 'but in no scene' -and $null -eq $d.bench.sceneAtEnd -and @($d.bench.scenes | Where-Object { $null -eq $_.scene }).Count -eq 1 -and $d.bench.sceneReplacedAt -lt 0.3) "a scene that removes itself fails: $(Show-Doc $d)"

    $d = Invoke-SceneBench 'reload' ($level + @('-GameArgs', '--reload'))
    Assert-True ($d -and $d.ok -and @($d.bench.scenes).Count -eq 1) "a level that loads itself again is still that level: $(Show-Doc $d)"

    $d = Invoke-SceneBench 'viewport' ($level + @('-GameArgs', '--in-viewport'))
    Assert-True ($d -and $d.ok -and @($d.bench.scenes).Count -eq 1 -and $null -eq $d.bench.sceneReplacedAt) "a level a shell moves into a SubViewport is still that level: $(Show-Doc $d)"
    $d = Invoke-SceneBench 'own-switch' ($level + @('-GameArgs', '--own-switch'))
    Assert-True ($d -and $d.ok -and @($d.bench.scenes).Count -eq 1) "so is a copy a hand-written switcher adds without current_scene: $(Show-Doc $d)"
    $d = Invoke-SceneBench 'own-menu' ($level + @('-GameArgs', '--own-switch-menu'))
    Assert-True ((Get-Code $d) -eq 'bench-scene-replaced' -and $d.error.message -match '^100% ') "a menu it adds that way is not: $(Show-Doc $d)"

    $d = Invoke-SceneBench 'main' @('-Headless', '-GameArgs', '--to-menu')
    Assert-True ($d -and $d.ok -and $d.bench.sceneWarning -match 'res://menu\.tscn') "without -Scene a boot scene that moves on is a warning: $(Show-Doc $d)"

    $d = Invoke-SceneBench 'expect' ($level + @('-GameArgs', '--to-menu', '-Expect', 'title=1'))
    Assert-True ($d -and $d.ok -and $d.bench.sceneWarning) "with -Expect met it is a warning: $(Show-Doc $d)"
    $d = Invoke-SceneBench 'expect-not' ($level + @('-GameArgs', '--to-menu', '-Expect', 'boss=1'))
    Assert-True ((Get-Code $d) -eq 'bench-scene-replaced') "with -Expect not met, the other scene is named as the cause: $(Show-Doc $d)"

    if ($IsLinux -and -not $env:DISPLAY -and -not $env:WAYLAND_DISPLAY) { Write-Host 'no display: the window runs are skipped' }
    else {
        $window = @('-Scene', 'res://moves_on.tscn', '-Resolution', '640x360')
        $d = Invoke-SceneBench 'size' $window
        Assert-True ($d -and $d.ok -and $d.bench.sizeMatches -eq $true -and $d.bench.resolution -eq '640x360') "the size asked for passes: $(Show-Doc $d)"
        $d = Invoke-SceneBench 'size-off' ($window + @('-GameArgs', '--size=400x300'))
        Assert-True ((Get-Code $d) -eq 'bench-size' -and $d.bench.sizeMatches -eq $false -and $d.bench.resolution -eq '400x300' -and $d.error.message -match '400x300, not the 640x360 asked for, in \d+ of \d+ frames') "a game that sets its own size fails: $(Show-Doc $d)"
        # A project that starts fullscreen or maximized ignores --resolution: the kit gives its window the size.
        $text = Get-Content -LiteralPath $project -Raw
        foreach ($mode in 2, 3) {
            Set-Content -LiteralPath $project -Value "$text`n[display]`n`nwindow/size/mode=$mode"
            $d = Invoke-SceneBench "mode-$mode" $window
            Assert-True ($d -and $d.ok -and $d.bench.sizeMatches -eq $true) "a project of window mode $mode is measured at the size asked for: $(Show-Doc $d)"
        }
        Set-Content -LiteralPath $project -Value $text -NoNewline
        $d = Invoke-SceneBench 'size-free' @('-Scene', 'res://moves_on.tscn', '-GameArgs', '--size=400x300')
        Assert-True ($d -and $d.ok -and $null -eq $d.bench.sizeMatches) "without -Resolution no size is asked for: $(Show-Doc $d)"
    }
} finally {
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}
if ($failures.Count) { throw "$($failures.Count) bench scene check(s) failed" }
Write-Host 'bench scene self-test passed'
exit 0
