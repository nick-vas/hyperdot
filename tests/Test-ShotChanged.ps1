#!/usr/bin/env pwsh
# Self-test of shot -MaxChangedPercent and shot-tolerances.json on copies of tests/colorvision-fixture: the same scene again passes, the scene with one
# swatch repainted fails with shot-changed, -MaxChangedPercent without -Baseline is refused, and scenes that share a name in
# different folders get a picture each. With shot-tolerances.json beside the baselines, a noisy scene passes under its own
# rule while one bright pixel in a strict one fails (shot-changed); a rule for another device is ignored, a rule for a removed
# scene is stale, and a malformed file is refused (invalid-arguments). A limit that compared no picture fails (shot-no-baseline),
# and one that compared only some names the others in warnings. Needs Godot (GODOT_BIN, or the kit installs it) and a display (Xvfb :99, DISPLAY=:99).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = @()
$temp = Join-Path ([System.IO.Path]::GetTempPath()) "shotchanged-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
$project = Join-Path $temp 'game'
New-Item -ItemType Directory -Force $project | Out-Null
Copy-Item -Path (Join-Path $PSScriptRoot 'colorvision-fixture/*') -Destination $project -Recurse
function Invoke-KitShot([string[]]$More) {
    $err = Join-Path $temp 'stderr.txt'
    $json = & pwsh -NoProfile -NonInteractive -File $kit shot -Project $project -Scene res://swatches.tscn -Resolution 640x360 -Frames 5 -Json @More 2>$err
    try { return ($json | Out-String | ConvertFrom-Json) }
    catch { throw "shot $($More -join ' ') printed no JSON: $((Get-Content -LiteralPath $err -Raw) -replace '\s+$', '')" }
}
$before = Join-Path $temp 'before'; $after = Join-Path $temp 'after'
$first = Invoke-KitShot @('-Output', $before)
if (-not $first.ok) { $failures += "baseline screenshots failed: $($first.error.code) $($first.error.message)" }
$same = Invoke-KitShot @('-Output', $after, '-Baseline', $before, '-MaxChangedPercent', '0.5')
if (-not $same.ok) { $failures += "an unchanged scene should pass: $($same.error.code) $($same.error.message)" }
# shot -NameBySize puts the picture's own size in its name, and a baseline taken before that (no size in its names) is still found under the old name.
$sizedDir = Join-Path $temp 'sized'
$sized = Invoke-KitShot @('-Output', $sizedDir, '-Baseline', $before, '-NameBySize', '-MaxChangedPercent', '0.5')
$sizedName = if ($sized.ok) { Split-Path -Leaf @($sized.shots)[0].file } else { '' }
if (-not $sized.ok -or $sizedName -ne 'swatches.640x360.png' -or -not (Test-Path -LiteralPath (Join-Path $sizedDir $sizedName))) { $failures += "-NameBySize should save swatches.640x360.png: $sizedName $($sized.error.message)" }
elseif (@($sized.shots)[0].compare.changedPercent -ne 0 -or (Split-Path -Leaf @($sized.shots)[0].compare.baseline) -ne 'swatches.png') { $failures += "a baseline without the size in its names should be found under the old name: $(@($sized.shots)[0].compare | ConvertTo-Json -Depth 5 -Compress)" }
$plainAgain = Invoke-KitShot @('-Output', (Join-Path $temp 'plain-again'))
if ((Split-Path -Leaf @($plainAgain.shots)[0].file) -ne 'swatches.png') { $failures += "without -NameBySize the names are as before: $(Split-Path -Leaf @($plainAgain.shots)[0].file)" }
$notShot = & pwsh -NoProfile -NonInteractive -File $kit doctor -Project $project -NameBySize -Json 2>$null | Out-String | ConvertFrom-Json
if ($notShot.ok -or $notShot.error.code -ne 'invalid-arguments') { $failures += "-NameBySize on another command should be refused: $($notShot.error.code)" }
# A limit that had nothing to compare fails (issue 533): an empty folder, one whose pictures have other names (-NameBySize on one side
# only) and one with only rules in it. Without a limit -Baseline reports and passes; one new picture beside a compared one is a warning.
function Get-KitOutcome($Result) { if ($Result.ok) { 'passed' } else { "$($Result.error.code) $($Result.error.message)" } }
function Get-KitWarnings($Result) { if ($Result.PSObject.Properties['warnings']) { $Result.warnings } }
function Assert-NoBaseline($Result, [string]$Picture, [string]$What) {
    if ($Result.ok -or $Result.error.code -ne 'shot-no-baseline' -or $Result.error.message -notmatch [regex]::Escape($Picture) -or $null -ne @($Result.shots)[0].compare.baseline) {
        $script:failures += "$What should fail with shot-no-baseline and name ${Picture}: $(Get-KitOutcome $Result)"
    }
}
$empty = Join-Path $temp 'empty'
New-Item -ItemType Directory -Force $empty | Out-Null
Assert-NoBaseline (Invoke-KitShot @('-Output', (Join-Path $temp 'none'), '-Baseline', $empty, '-MaxChangedPercent', '0')) 'swatches.png' 'a limit with an empty -Baseline folder'
$report = Invoke-KitShot @('-Output', (Join-Path $temp 'report'), '-Baseline', $empty)
if (-not $report.ok -or @(Get-KitWarnings $report).Count) { $failures += "without a limit an empty -Baseline folder is only reported: $(Get-KitOutcome $report)" }
Assert-NoBaseline (Invoke-KitShot @('-Output', (Join-Path $temp 'unsized'), '-Baseline', $sizedDir, '-MaxChangedPercent', '0')) 'swatches.640x360.png' 'baselines taken with -NameBySize and compared without it'
'{ "rules": [] }' | Set-Content -LiteralPath (Join-Path $empty 'shot-tolerances.json')
Assert-NoBaseline (Invoke-KitShot @('-Output', (Join-Path $temp 'rules-only'), '-Baseline', $empty)) 'swatches.png' 'a -Baseline folder with only shot-tolerances.json'
# The first run, as the docs give it: -Output to that folder without -Baseline keeps the rules, and the next run compares.
$made = Invoke-KitShot @('-Output', $empty)
$then = Invoke-KitShot @('-Output', (Join-Path $temp 'then'), '-Baseline', $empty)
if (-not $made.ok -or -not $then.ok -or -not $then.shotTolerances.file -or -not @($then.shots)[0].compare.tolerance.ok -or @(Get-KitWarnings $then).Count) { $failures += "baselines made with -Output beside the rules should be compared by them: $(Get-KitOutcome $made), then $(Get-KitOutcome $then)" }
# A locale pass with no baseline of its own beside the project's own language, which has one.
$pseudo = Invoke-KitShot @('-Output', (Join-Path $temp 'pseudo'), '-Baseline', $before, '-MaxChangedPercent', '0.5', '-Pseudo')
$pseudoWarned = @(Get-KitWarnings $pseudo)
if (-not $pseudo.ok -or $pseudoWarned.Count -ne 1 -or $pseudoWarned[0] -notmatch 'swatches\.pseudo\.png' -or $pseudoWarned[0] -match 'swatches\.png') { $failures += "a new locale should pass with a warning naming its picture alone: $(Get-KitOutcome $pseudo) $($pseudoWarned -join '|')" }
$scene = Join-Path $project 'swatches.tscn'
(Get-Content -LiteralPath $scene -Raw) -replace 'color = Color\(0\.784314, 0\.27451, 0\.0627451, 1\)', 'color = Color(0.1, 0.2, 0.9, 1)' | Set-Content -LiteralPath $scene -NoNewline
$changed = Invoke-KitShot @('-Output', (Join-Path $temp 'changed'), '-Baseline', $before, '-MaxChangedPercent', '0.5')
if ($changed.ok -or $changed.error.code -ne 'shot-changed') { $failures += "a repainted swatch should fail with shot-changed: $($changed | ConvertTo-Json -Depth 5 -Compress)" }
elseif (@($changed.shots)[0].compare.changedPercent -le 0.5) { $failures += "the repainted swatch should change more than 0.5%: $(@($changed.shots)[0].compare.changedPercent)" }
$loose = Invoke-KitShot @('-Output', (Join-Path $temp 'loose'), '-Baseline', $before, '-MaxChangedPercent', '100')
if (-not $loose.ok) { $failures += "100% allowed should pass: $($loose.error.code)" }
$alone = Invoke-KitShot @('-Output', (Join-Path $temp 'alone'), '-MaxChangedPercent', '1')
if ($alone.ok -or $alone.error.code -ne 'invalid-arguments') { $failures += "-MaxChangedPercent without -Baseline should be refused: $($alone.error.code)" }
# A project that renders at its base size (stretch aspect keep): a wider window gives the base size, and shot says so; -RequireResolution fails.
$keep = Join-Path $temp 'keep'
Copy-Item -LiteralPath $project -Destination $keep -Recurse
$display = @('', '[display]', '', 'window/size/viewport_width=640', 'window/size/viewport_height=360', 'window/stretch/mode="canvas_items"', 'window/stretch/aspect="keep"') -join "`n"
Add-Content -LiteralPath (Join-Path $keep 'project.godot') -Value $display
$keepErr = Join-Path $temp 'keep.stderr.txt'
$keepJson = & pwsh -NoProfile -NonInteractive -File $kit shot -Project $keep -Scene res://swatches.tscn -Resolution 960x360 -Frames 5 -Output (Join-Path $temp 'keep-out') -Json 2>$keepErr | Out-String | ConvertFrom-Json
$keepShot = @($keepJson.shots)[0]
if (-not $keepJson.ok -or $keepShot.requested -ne '960x360' -or $keepShot.sizeMatches -or $keepShot.width -ne 640) { $failures += "a window wider than the base aspect with stretch keep should report a 640 picture that does not match 960x360: $($keepJson | ConvertTo-Json -Depth 5 -Compress)" }
if ((Get-Content -LiteralPath $keepErr -Raw) -notmatch 'stretch is mode canvas_items, aspect keep') { $failures += 'the size warning should name the stretch setting' }
$strict = & pwsh -NoProfile -NonInteractive -File $kit shot -Project $keep -Scene res://swatches.tscn -Resolution 960x360 -Frames 5 -Output (Join-Path $temp 'keep-strict') -RequireResolution -Json 2>$null | Out-String | ConvertFrom-Json
if ($strict.ok -or $strict.error.code -ne 'shot-size') { $failures += "-RequireResolution should fail with shot-size: $($strict | ConvertTo-Json -Depth 5 -Compress)" }
elseif ($strict.error.message -notmatch 'stretch is mode \w+, aspect keep' -or $strict.error.message -notmatch 'not shown at 960x360') { $failures += "the shot-size error should name the stretch setting and say the layout is not shown: $($strict.error.message)" }
$match = & pwsh -NoProfile -NonInteractive -File $kit shot -Project $keep -Scene res://swatches.tscn -Resolution 640x360 -Frames 5 -Output (Join-Path $temp 'keep-match') -RequireResolution -Json 2>$null | Out-String | ConvertFrom-Json
if (-not $match.ok -or -not @($match.shots)[0].sizeMatches) { $failures += "a picture of the size asked for passes -RequireResolution: $($match | ConvertTo-Json -Depth 5 -Compress)" }
# Two scenes with the same name in different folders get a picture each, not one written over the other.
foreach ($folder in 'a', 'b') {
    New-Item -ItemType Directory -Force (Join-Path $project $folder) | Out-Null
    Copy-Item -LiteralPath $scene -Destination (Join-Path $project "$folder/swatches.tscn")
}
$twinErr = Join-Path $temp 'twins.stderr.txt'
$twinJson = & pwsh -NoProfile -NonInteractive -File $kit shot -Project $project -Scene 'res://swatches.tscn,res://a/swatches.tscn,res://b/swatches.tscn' -Resolution 640x360 -Frames 5 -Output (Join-Path $temp 'twins') -Json 2>$twinErr
$twins = $twinJson | Out-String | ConvertFrom-Json
$twinFiles = @(@($twins.shots) | ForEach-Object { Split-Path -Leaf $_.file })
if (-not $twins.ok -or ($twinFiles -join ',') -ne 'swatches.png,a_swatches.png,b_swatches.png') { $failures += "scenes with the same name should get their own pictures: $($twinFiles -join ', ')" }

# shot-tolerances.json (issue 393): a full-resolution compare judged per picture. A scene of unseeded particles changes from
# run to run; a rule for it alone lets it pass while the stable scene stays strict (no pixel 3 or more off), so one bright
# pixel added to the stable scene fails, which the quarter-size -MaxChangedPercent misses at any limit the noisy scene passes.
$tol = Join-Path $temp 'tolerances'
$tolGame = Join-Path $tol 'game'
New-Item -ItemType Directory -Force $tolGame | Out-Null
Copy-Item -Path (Join-Path $PSScriptRoot 'colorvision-fixture/*') -Destination $tolGame -Recurse
@'
[gd_scene format=3]

[node name="Noisy" type="Control"]
layout_mode = 3
anchors_preset = 15
anchor_right = 1.0
anchor_bottom = 1.0

[node name="Background" type="ColorRect" parent="."]
layout_mode = 1
anchors_preset = 15
anchor_right = 1.0
anchor_bottom = 1.0
color = Color(0.2, 0.2, 0.25, 1)

[node name="Sparks" type="CPUParticles2D" parent="."]
position = Vector2(320, 180)
amount = 200
lifetime = 2.0
preprocess = 1.0
emission_shape = 3
emission_rect_extents = Vector2(200, 100)
gravity = Vector2(0, 0)
initial_velocity_min = 10.0
initial_velocity_max = 40.0
spread = 180.0
scale_amount_min = 2.0
scale_amount_max = 2.0
color = Color(1, 0.9, 0.3, 1)
'@ | Set-Content -LiteralPath (Join-Path $tolGame 'noisy.tscn')
function Invoke-TolShot([string[]]$More) {
    $json = & pwsh -NoProfile -NonInteractive -File $kit shot -Project $tolGame -Scene 'res://swatches.tscn,res://noisy.tscn' -Resolution 640x360 -Frames 5 -Json @More 2>(Join-Path $tol 'stderr.txt')
    return ($json | Out-String | ConvertFrom-Json)
}
$base = Join-Path $tol 'base'
$b = Invoke-TolShot @('-Output', $base)
if (-not $b.ok) { $failures += "tolerance baselines failed: $($b.error.code) $($b.error.message)" }
elseif (-not $b.renderer.method -or -not $b.renderer.device) { $failures += "renderer.method and renderer.device should come from Godot's renderer line: $($b.renderer | ConvertTo-Json -Depth 3 -Compress)" }
$plainBase = Join-Path $tol 'plain-base'
Copy-Item -LiteralPath $base -Destination $plainBase -Recurse
$rules = [ordered]@{ rules = @(
        [ordered]@{ shot = 'noisy'; allow = [ordered]@{ '1-2' = 100000; '3+' = 20000 }; reason = 'the sparks are unseeded particles' }
        # Keyed to a device this machine does not have: ignored, so the stable scene stays strict.
        [ordered]@{ shot = 'swatches'; device = '*No Such GPU*'; allow = [ordered]@{ '3+' = 100000 }; reason = 'another machine' }
        [ordered]@{ shot = 'gone'; allow = [ordered]@{ '3+' = 0 }; reason = 'a scene removed since' }) }
$rules | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $base 'shot-tolerances.json')
$again = Invoke-TolShot @('-Output', (Join-Path $tol 'again'), '-Baseline', $base)
$noisy = @($again.shots | Where-Object { $_.file -like '*noisy.png' })[0]
$stable = @($again.shots | Where-Object { $_.file -like '*swatches.png' })[0]
if (-not $again.ok) { $failures += "the noisy scene under its rule and the unchanged stable one should pass: $($again.error.code) $($again.error.message)" }
elseif ($noisy.compare.tolerance.by -ne 'rule' -or $noisy.compare.tolerance.rule.index -ne 1 -or $noisy.compare.tolerance.reason -notmatch 'unseeded') { $failures += "the noisy scene should be judged by rule 1: $($noisy.compare.tolerance | ConvertTo-Json -Depth 5 -Compress)" }
elseif ($stable.compare.tolerance.by -ne 'strict') { $failures += "a rule for another device should not apply; the stable scene stays strict: $($stable.compare.tolerance | ConvertTo-Json -Depth 5 -Compress)" }
elseif (@($noisy.compare.bands.PSObject.Properties).Count -eq 0) { $failures += 'the unseeded particles should move some pixels (compare.bands)' }
if ($again.ok -and (@($again.shotTolerances.stale) -join '|') -notmatch "rule 3 \(shot 'gone'\)" -or $again.ok -and @($again.shotTolerances.stale).Count -ne 1) { $failures += "only the rule for the removed scene is stale: $(@($again.shotTolerances.stale) -join '|')" }
# One new scene beside compared ones passes, with a warning that names it (issue 533), under a limit and under the rules.
$oneNew = Join-Path $tol 'one-new'
Copy-Item -LiteralPath $base -Destination $oneNew -Recurse
Remove-Item -LiteralPath (Join-Path $oneNew 'noisy.png')
$byRules = Invoke-TolShot @('-Output', (Join-Path $tol 'new-rules'), '-Baseline', $oneNew)
Remove-Item -LiteralPath (Join-Path $oneNew 'shot-tolerances.json')
$byLimit = Invoke-TolShot @('-Output', (Join-Path $tol 'new-limit'), '-Baseline', $oneNew, '-MaxChangedPercent', '0')
foreach ($case in @(@('shot-tolerances.json', $byRules), @('-MaxChangedPercent', $byLimit))) {
    $warned = @(Get-KitWarnings $case[1])
    if (-not $case[1].ok -or $warned.Count -ne 1 -or $warned[0] -notmatch 'noisy\.png' -or $warned[0] -match 'swatches\.png') { $failures += "$($case[0]): a new scene beside a compared one should pass with a warning naming it: $(Get-KitOutcome $case[1]) $($warned -join '|')" }
}
if (@(Get-KitWarnings $again).Count) { $failures += "no warning when every picture has a baseline: $(@(Get-KitWarnings $again) -join '|')" }
# One bright pixel in the stable scene.
Add-Content -LiteralPath (Join-Path $tolGame 'swatches.tscn') -Value "`n[node name=""Speck"" type=""ColorRect"" parent="".""]`noffset_left = 300.0`noffset_top = 20.0`noffset_right = 301.0`noffset_bottom = 21.0`ncolor = Color(1, 0, 0, 1)"
$quarter = Invoke-TolShot @('-Output', (Join-Path $tol 'quarter'), '-Baseline', $plainBase, '-MaxChangedPercent', '5')
if (-not $quarter.ok) { $failures += "without the file the quarter-size compare misses the pixel at a limit the noisy scene passes (today's behaviour): $($quarter.error.code) $($quarter.error.message)" }
elseif (@($quarter.shots | Where-Object { $_.file -like '*swatches.png' })[0].compare.bands.'128+' -ne 1) { $failures += "compare.bands should still count the one pixel: $(@($quarter.shots)[0].compare.bands | ConvertTo-Json -Depth 3 -Compress)" }
$speck = Invoke-TolShot @('-Output', (Join-Path $tol 'speck'), '-Baseline', $base)
if ($speck.ok -or $speck.error.code -ne 'shot-changed' -or $speck.error.message -notmatch 'swatches\.png: 1 pixel\(s\) 3\+ off, 0 allowed' -or $speck.error.message -match 'noisy\.png') { $failures += "one bright pixel in the strict scene should fail with shot-changed naming it alone: $($speck.error.code) $($speck.error.message)" }
# A malformed file stops before Godot starts.
'{ "rules": [ { "shot": "noisy", "allow": { "3-2": 1 } } ] }' | Set-Content -LiteralPath (Join-Path $base 'shot-tolerances.json')
$bad = Invoke-TolShot @('-Output', (Join-Path $tol 'bad'), '-Baseline', $base)
if ($bad.ok -or $bad.error.code -ne 'invalid-arguments' -or $bad.error.message -notmatch "band '3-2'" -or $bad.error.message -notmatch 'needs "reason"') { $failures += "a malformed shot-tolerances.json should be refused with what is wrong: $($bad.error.code) $($bad.error.message)" }
# Rule choice and bands without Godot.
. (Join-Path $root 'ci/godot/lib/ShotCompare.ps1')
$r = { param($i, $shot, $method, $device) [ordered]@{ index = $i; shot = $shot; method = $method; device = $device; allow = [ordered]@{ '3+' = 0 }; reason = 'x' } }
$set = @((& $r 1 'default' $null $null), (& $r 2 'main*' $null $null), (& $r 3 'main' 'Compat*' $null), (& $r 4 'main' $null '*llvmpipe*'), (& $r 5 'main' 'Forward+' $null))
$llvm = [ordered]@{ method = 'Compatibility'; device = 'Mesa - llvmpipe (LLVM 20.1.2, 256 bits)' }
$picks = @(
    @((Select-ShotTolerance $set 'main' $llvm).index, 4, 'device beats method'),
    @((Select-ShotTolerance $set 'main' ([ordered]@{ method = 'Compatibility'; device = 'NVIDIA' })).index, 3, 'method beats shot'),
    @((Select-ShotTolerance $set 'main.fr' ([ordered]@{ method = 'Mobile'; device = 'x' })).index, 2, 'a named shot beats default'),
    @((Select-ShotTolerance $set 'menu' $llvm).index, 1, 'default when nothing else matches'))
foreach ($p in $picks) { if ($p[0] -ne $p[1]) { $failures += "rule choice, $($p[2]): got rule $($p[0]), expected $($p[1])" } }
if ((Get-ShotName 'C:/x/main.fr.1920x1080.png') -ne 'main.fr') { $failures += "Get-ShotName should drop the size: $(Get-ShotName 'main.fr.1920x1080.png')" }
$h = [long[]]::new(256); $h[1] = 50; $h[2] = 5; $h[9] = 3; $h[200] = 2
$res = @(Test-ShotAllowance $h ([ordered]@{ '1-2' = 60; '16+' = 1 }))
if ((@($res | ForEach-Object { "$($_.band)=$($_.pixels)/$($_.allowed)/$($_.over)" }) -join ' ') -ne '1-2=55/60/False 16+=2/1/True other 3+=3/0/True') { $failures += "allowances, with differences no band names held to 0: $(@($res | ForEach-Object { "$($_.band)=$($_.pixels)/$($_.allowed)/$($_.over)" }) -join ' ')" }
if ((@((Get-ShotBands $h).Keys) -join ',') -ne '1,2,9,128+') { $failures += "bands: $(@((Get-ShotBands $h).Keys) -join ',')" }

Remove-Item -Recurse -Force $temp
if ($failures) { $failures | ForEach-Object { Write-Host "FAIL $_" -ForegroundColor Red }; exit 1 }
Write-Host "shot -MaxChangedPercent passes an unchanged scene, fails a repainted one with shot-changed ($(@($changed.shots)[0].compare.changedPercent)% changed), and needs -Baseline; shot-tolerances.json lets a noisy scene pass while one bright pixel fails a strict one; a limit with no baseline picture fails with shot-no-baseline"
exit 0
