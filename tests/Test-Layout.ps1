#!/usr/bin/env pwsh
# Self-test of the layout runner on tests/layout-fixture: a menu designed at 1280x720 with its top bar in the notch,
# 32 px buttons and a label placed off screen fails on phones and the tablet; the same menu inside the game's SafeArea
# with touch-sized buttons passes everywhere (the runner hands the profile's insets to the SafeArea autoload). A mouse
# profile (ultrawide) judges targets in CSS pixels, not dp. A game HUD of TouchScreenButtons (Node2D, not Control) and a
# stick Control in the group "touch_control" is measured too: at 40 and 60 dp it fails minControlDp 75 on a portrait
# phone, resized past 80 dp it passes. Settings that would switch the check off unseen are refused. Needs Godot (GODOT_BIN, or the kit installs it).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
function Invoke-Layout([string]$Project) {
    $results = Join-Path ([IO.Path]::GetTempPath()) "layout-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
    $json = pwsh -NoProfile -NonInteractive -File $kit test -Json -Project $Project -Runners layout -Results $results 2>$null | ConvertFrom-Json
    $runner = @(if ($json.PSObject.Properties['runnerResults']) { $json.runnerResults | Where-Object runner -eq 'layout' })
    # The JSON keeps the first 10 failures; the runner's JUnit file has them all.
    $junit = Join-Path $results 'layout/layout.junit.xml'
    $cases = @(if (Test-Path -LiteralPath $junit) {
        foreach ($case in ([xml](Get-Content -LiteralPath $junit -Raw)).SelectNodes('//testcase')) {
            $failure = $case.SelectSingleNode('failure')
            if ($failure) { [pscustomobject]@{ name = "layout.$($case.GetAttribute('name'))"; message = $failure.InnerText } }
        } })
    Remove-Item -Recurse -Force $results -ErrorAction SilentlyContinue
    return [pscustomobject]@{ Ok = $json.ok; Code = $(if ($json.PSObject.Properties['error']) { $json.error.code } else { '' }); Failures = $cases; Reported = @(if ($runner.Count) { $runner[0].failures }) }
}
function Get-Messages($Result, [string]$ProfileName) {
    return (@($Result.Failures | Where-Object { $_.name -like "layout.$ProfileName *" }) | ForEach-Object { "$($_.name): $($_.message)" }) -join "`n"
}

$fixture = Join-Path $PSScriptRoot 'layout-fixture'
$r = Invoke-Layout $fixture
Assert-True (-not $r.Ok) 'a menu that does not fit a phone fails the run'
Assert-True ($r.Reported.Count -gt 0 -and $r.Reported[0].message -match '^(off-screen|unsafe-area|small-target|small-control): ') 'the JSON names each problem in its message'
$portrait = Get-Messages $r 'phone_portrait'
Assert-True ($portrait -match 'menu\.tscn TopBar/Pause: unsafe-area') "a top bar under the notch is reported: $portrait"
Assert-True ($portrait -match 'menu\.tscn Safe/Bottom/Play: small-target: 21 dp') 'a 64 px button of a landscape design is 21 dp on a portrait phone'
Assert-True ($portrait -match 'menu\.tscn Hint: off-screen') 'a label placed left of the screen is off screen'
Assert-True ((Get-Messages $r 'tablet') -match 'TopBar/Pause: .*small-target: 31 dp') 'a 32 px button is 31 dp on a tablet'
Assert-True (@($r.Failures | Where-Object { $_.name -like 'layout.foldable *' }).Count -gt 0) 'a custom profile with its own insets is laid out'
$ultrawide = Get-Messages $r 'ultrawide'
Assert-True ($ultrawide -notmatch 'small-target' -and $ultrawide -match 'Hint: off-screen') 'on a mouse profile 32 px buttons are big enough; off-screen still counts'
Assert-True (@($r.Failures | Where-Object { $_.name -match ' res://ui/good\.tscn ' }).Count -eq 0) 'the menu inside the SafeArea with touch-sized buttons passes on every profile (scrolled content is not off screen)'

# On-screen game controls: TouchScreenButton is a Node2D, measured from its shape or texture through its transform.
Assert-True ($portrait -match 'hud\.tscn Jump: small-target: 40 dp .*; small-control: 40 dp .*under 75 dp') "a 40 dp TouchScreenButton is under both minimums"
Assert-True ($portrait -match 'hud\.tscn Stick: small-control: 60 dp') 'a 60 dp Control in the group touch_control is under minControlDp'
Assert-True ($portrait -match 'hud\.tscn Pause: unsafe-area: \(\d+,84 ') 'a TouchScreenButton in the notch is placed through its transform (y 100 in a 1280x720 design is 84 px)'
$landscape = Get-Messages $r 'phone_landscape'
Assert-True ($landscape -match 'hud\.tscn Jump: small-control: 71 dp' -and $landscape -notmatch 'hud\.tscn Jump: small-target') "the same button is 71 dp on a landscape phone: big enough to look at, too small for a thumb"
Assert-True ($ultrawide -notmatch 'hud\.tscn') 'with a mouse: no small-control, and a touch-only TouchScreenButton is not shown'
Assert-True (@($r.Failures | Where-Object { $_.name -match 'hud_good\.tscn' }).Count -eq 0) 'the HUD with 80 dp thumb controls passes on every profile'
Assert-True (@($r.Failures | Where-Object name -eq 'layout.run').Count -eq 0 -and @($r.Failures | Where-Object name -eq 'layout.ultrawide').Count -eq 0) 'the run itself is clean'

# Only the checks a project asks for.
$copy = Join-Path ([IO.Path]::GetTempPath()) "layout-fixture-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
Copy-Item -Recurse $fixture $copy
Set-Content -LiteralPath (Join-Path $copy 'layout.json') -Value '{ "scenes": ["res://ui/good.tscn", "res://ui/menu.tscn"], "checks": ["off-screen"], "profiles": ["phone_portrait"] }'
$offOnly = Invoke-Layout $copy
$messages = Get-Messages $offOnly 'phone_portrait'
Assert-True ($messages -match 'Hint: off-screen' -and $messages -notmatch 'unsafe-area|small-target') "checks limits what is reported: $messages"

Set-Content -LiteralPath (Join-Path $copy 'layout.json') -Value '{ "scenes": ["res://ui/hud.tscn"], "profiles": ["phone_portrait"] }'
$messages = Get-Messages (Invoke-Layout $copy) 'phone_portrait'
Assert-True ($messages -match 'Jump: small-target' -and $messages -notmatch 'small-control') "small-control is off without minControlDp: $messages"

Set-Content -LiteralPath (Join-Path $copy 'layout.json') -Value '{ "profile": ["phone_portrait"] }'
$bad = Invoke-Layout $copy
Assert-True ($bad.Code -eq 'invalid-arguments') "an unknown setting in layout.json is refused: $($bad.Code)"

# Settings that would switch the check off unseen are refused, with the file and the setting in the message (#530).
. (Join-Path $root 'ci/godot/lib/Common.ps1')
. (Join-Path $root 'ci/godot/lib/TextSize.ps1')
. (Join-Path $root 'ci/godot/lib/Layout.ps1')
function Get-ConfigRefusal([string]$Json) {
    Set-Content -LiteralPath (Join-Path $copy 'layout.json') -Value $Json
    $script:CatchStops = $true
    try { [void](Get-LayoutConfig $copy); return 'accepted' }
    catch { return "$($_.Exception.Data['HyperdotCode']): $($_.Exception.Message)" }
    finally { $script:CatchStops = $false }
}
foreach ($case in @(
        @('{ "checks": [] }', '^invalid-arguments: layout\.json: "checks" is empty'),
        @('{ "checks": null }', '^invalid-arguments: layout\.json: '),
        @('{ "checks": ["Off-Screen"] }', '^invalid-arguments: layout\.json: unknown check ''Off-Screen'''),
        @('{ "checks": ["small-control"] }', '^invalid-arguments: layout\.json: "checks" \(small-control\) leaves nothing to check.*minControlDp'),
        @('{ "checks": ["small-target"], "minTouchDp": 0, "minPointerPx": 0 }', '"checks" \(small-target\) leaves nothing to check'),
        @('{ "minTouchDp": "large" }', '^invalid-arguments: layout\.json: "minTouchDp" must be a number, 0 or more, not "large"'),
        @('{ "minPointerPx": null }', '"minPointerPx" must be a number, 0 or more, not null'),
        @('{ "minControlDp": true }', '"minControlDp" must be a number, 0 or more, not true'),
        @('{ "minControlDp": -75 }', '"minControlDp" must be a number, 0 or more, not -75'),
        @('{ "profiles": ["fold:1812x2176@374:toch"] }', '^invalid-arguments: layout\.json: profile ''fold:1812x2176@374:toch'' has the part ''toch'''),
        @('{ "profiles": ["fold:1812x2176@374:touch:insets=0,top,0,48"] }', 'has the part ''insets=0,top,0,48'''),
        @('{ "profiles": ["phone_portrait", "fold:1812x2176@374:touch:insets=0,96,0,48", "desktop:1920x1080@96"], "minTouchDp": 48, "minPointerPx": 24.5, "minControlDp": "75", "checks": ["small-control"], "autoloads": true }', '^accepted$'),
        @('{ "checks": ["small-target"], "minTouchDp": 0, "profiles": ["phone_portrait", "fold:1812x2176@374:touch"] }', '\(small-target\) leaves nothing to check on phone_portrait, fold'),
        @('{ "checks": ["small-control"], "minControlDp": 75, "profiles": ["ultrawide"] }', '\(small-control\) leaves nothing to check on ultrawide'),
        @('{ "checks": ["unsafe-area"], "profiles": ["ultrawide", "fold:1812x2176@374:touch:insets=0,0,0,0"] }', '\(unsafe-area\) leaves nothing to check'),
        @('{ "checks": ["small-target"], "minTouchDp": 0, "profiles": ["phone_portrait", "ultrawide"] }', '^accepted$'),
        @('{ "checks": ["small-target"], "minPointerPx": 0, "profiles": ["fold:1812x2176@374:touch"] }', '^accepted$'),
        @('{ "checks": ["unsafe-area"], "profiles": ["fold:1812x2176@374:insets=0,96,0,0"] }', '^accepted$'),
        @('{ "_note": "x" }', "unknown setting '_note'"),
        @('["profiles"]', '^invalid-arguments: layout\.json must be an object'),
        @('{ "$comment": "x", "profiles": [" phone_portrait", "fold:1812x2176@374:touch "] }', '^accepted$'),
        @('{ "profiles": "phone_portrait;fold:1812x2176@374:touch;tablet" }', '^accepted$'), @('{ "profiles": ["fold:1812x2176@374:"] }', '^accepted$'),
        @('{ "minControlDp": 0, "minTouchDp": 0 }', '^accepted$'))) {
    $got = Get-ConfigRefusal $case[0]
    Assert-True ($got -match $case[1]) "layout.json $($case[0]) -> $got"
}
# Which built-in profiles are touch screens and have insets is written in layout.gd; Layout.ps1 must say the same.
$tool = [regex]::Matches((Get-Content -LiteralPath (Join-Path $root 'ci/godot/tools/layout.gd') -Raw), '(?m)^\t"(?<name>\w+)": \{"size".*"touch": (?<touch>true|false), "insets": \[(?<insets>[\d, ]+)\]')
$touch = @($tool | Where-Object { $_.Groups['touch'].Value -eq 'true' } | ForEach-Object { $_.Groups['name'].Value })
$inset = @($tool | Where-Object { $_.Groups['insets'].Value -match '[1-9]' } | ForEach-Object { $_.Groups['name'].Value })
$plain = @($tool | Where-Object { $_.Groups['touch'].Value -eq 'false' } | ForEach-Object { $_.Groups['name'].Value })
Assert-True (($touch -join ',') -eq ($script:LayoutTouchProfiles -join ',') -and ($inset -join ',') -eq ($touch -join ',') -and ($plain -join ',') -eq ($script:LayoutPointerProfiles -join ',')) "the built-in profiles are layout.gd's: touch and insets $($touch -join ', '); neither $($plain -join ', ')"
Set-Content -LiteralPath (Join-Path $copy 'layout.json') -Value '{ "scenes": ["res://ui/menu.tscn"], "checks": [] }'
$bad = Invoke-Layout $copy
Assert-True (-not $bad.Ok -and $bad.Code -eq 'invalid-arguments') "a run with no checks fails instead of passing: $($bad.Code)"
Remove-Item -Recurse -Force $copy

if ($failures.Count) { throw "$($failures.Count) layout check(s) failed" }
Write-Host 'layout self-test passed'
# The last kit run failed on purpose; GitHub's pwsh wrapper would exit with its code.
exit 0
