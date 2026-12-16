#!/usr/bin/env pwsh
# Self-test of shot's look values (#342, docs/art-checks.md section 7) on tests/look-fixture: two levels of one palette group
# with a WorldEnvironment, a sun and a full-screen grade shader, where a script sets the exposure after the scene does (2.0
# in level_a, 1.0 in level_b). shot must record the value that won (<name>.look.json, shots[].look) and compare it with the
# Grading table: the exposure outside its range, the vignette outside its range in both, the exposure differing inside the
# group, the sun's colour from the group's palette, a CanvasModulate that is not there, a class shot does not record.
# The comparison is also checked without Godot on a written look (-NoGodot stops there). Needs Godot and a display.
param([switch]$NoGodot)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = @()
function Assert-True([bool]$Condition, [string]$Name) {
    if ($Condition) { Write-Host "ok     $Name" } else { Write-Host "FAIL   $Name"; $script:failures += $Name }
}
foreach ($lib in 'Common', 'Assets', 'Palette', 'Art') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
$fixture = Join-Path $PSScriptRoot 'look-fixture'
$style = Join-Path $fixture 'docs/STYLE.md'
$grading = Read-StyleGrading $style
$rows = Read-StylePaletteRows $style

# --- the comparison, on written looks --------------------------------------------------------------------------------------
$lookA = '{ "environment": { "source": "WorldEnvironment", "values": { "tonemap_mode": "filmic", "tonemap_exposure": 2.0, "glow_enabled": true } },
  "cameraAttributes": null, "lights": [ { "class": "DirectionalLight3D", "path": "Level/Sun", "values": { "light_color": "#FFF4E0", "light_energy": 1.0 } } ],
  "canvasModulate": [], "shaders": [ { "shader": "grade", "file": "res://grade.gdshader", "path": "Level/Grade", "uniforms": { "vignette": 0.6 } } ] }' | ConvertFrom-Json
$lookB = '{ "environment": { "source": "WorldEnvironment", "values": { "tonemap_mode": "linear", "tonemap_exposure": 1.0, "glow_enabled": false } },
  "cameraAttributes": null, "lights": [ { "class": "DirectionalLight3D", "path": "Level/Sun", "values": { "light_color": "#0000FF" } } ],
  "canvasModulate": [ { "path": "Level/Tint", "values": { "color": "#FFFFFF" } } ], "shaders": [] }' | ConvertFrom-Json
$shots = @([pscustomobject]@{ file = '/x/a.png'; scene = 'res://a.tscn'; locale = $null; look = $lookA; group = 'World a' },
    [pscustomobject]@{ file = '/x/b.png'; scene = 'res://b.tscn'; locale = $null; look = $lookB; group = 'World a' })
$result = Compare-ShotLook $shots $grading $rows 3
$okA = @($result.Shots[0].Checks | ForEach-Object { "$($_.setting)=$($_.ok)" }) -join ' '
Assert-True ($okA -eq 'DirectionalLight3D.light_color=True Environment.tonemap_mode=True Environment.tonemap_exposure=False Environment.glow_enabled=True Shader:grade.vignette=True CanvasModulate.color=False') "a: the group's row first, then the default rows; the exposure fails, the missing CanvasModulate is not ok (got $okA)"
$problems = @($result.Problems)
Assert-True (@($problems | Where-Object { $_ -match '^a\.png: Environment\.tonemap_exposure is 2 \(WorldEnvironment\); the Grading table allows 0\.9 to 1\.1 \(line \d+\)$' }).Count -eq 1) "a value outside its row names the value, where it came from and the row ($($problems -join ' | '))"
Assert-True (@($problems | Where-Object { $_ -match '^b\.png: (Environment\.tonemap_mode is linear|Environment\.glow_enabled is False|DirectionalLight3D\.light_color is #0000FF)' }).Count -eq 3) 'b: the tonemapper not in the list, glow off, and a sun colour from no colour of its group'
Assert-True (@($problems | Where-Object { $_ -match '^Environment\.tonemap_exposure differs between scenes of World a: res://a\.tscn 2; res://b\.tscn 1$' }).Count -eq 1) 'the exposure differs between two scenes of one group'
Assert-True (@($problems | Where-Object { $_ -match 'vignette' }).Count -eq 0 -and (($result.Unrecorded) -join ',') -eq 'Sprite2D.self_modulate') "a shader only one scene has is not a difference; a class shot does not record is listed apart ($($result.Unrecorded -join ','))"
$alone = Compare-ShotLook @([pscustomobject]@{ file = '/x/m.png'; scene = 'res://menu.tscn'; locale = $null; look = $lookB; group = $null }) $grading $rows 3
Assert-True (@($alone.Shots[0].Checks | Where-Object { $_.setting -eq 'DirectionalLight3D.light_color' }).Count -eq 0) "a scene in no group gets only the default rows"
Assert-True ((Get-LookSettingValues $lookA 'Light3D.light_energy').Values.Count -eq 1 -and $null -eq (Get-LookSettingValues $lookA 'MeshInstance3D.visible')) 'Light3D takes every 3D light; an unknown class is not recorded'

# Two lights of one colour and one light of it are the same look; a number in "one of" is a number; a property the object
# does not have is listed as unrecorded, not passed over.
$temp = Join-Path ([System.IO.Path]::GetTempPath()) "look-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
New-Item -ItemType Directory -Force $temp | Out-Null
$extraStyle = Join-Path $temp 'STYLE.md'
Set-Content -LiteralPath $extraStyle -Value @('## Palette', '', '| Group | Role | Colour |', '|---|---|---|', '| World a | Sun | #FFF4E0 |', '', '## Grading', '',
    '| Group | Setting | Allowed | Why |', '|---|---|---|---|', '| World a | DirectionalLight3D.light_color | group World a | |',
    '| default | Environment.tonemap_exposure | one of 1.0, 2.0 | |', '| default | Environment.tonemapper | one of filmic | |')
$lookC = $lookA | ConvertTo-Json -Depth 8 | ConvertFrom-Json
$lookC.lights = @($lookA.lights[0], ([pscustomobject]@{ class = 'DirectionalLight3D'; path = 'Level/Moon'; values = [pscustomobject]@{ light_color = '#FFF4E0' } }))
$extra = Compare-ShotLook @(
    [pscustomobject]@{ file = '/x/a.png'; scene = 'res://a.tscn'; locale = $null; look = $lookA; group = 'World a' },
    [pscustomobject]@{ file = '/x/c.png'; scene = 'res://c.tscn'; locale = $null; look = $lookC; group = 'World a' }) (Read-StyleGrading $extraStyle) (Read-StylePaletteRows $extraStyle) 3
Assert-True (@($extra.Problems | Where-Object { $_ -match 'light_color' }).Count -eq 0) "one sun and two lights of the same colour do not differ ($($extra.Problems -join ' | '))"
Assert-True (@($extra.Problems | Where-Object { $_ -match 'tonemap_exposure' }).Count -eq 0) 'an exposure of 2.0 is one of 1.0, 2.0'
Assert-True (($extra.Unrecorded -join ',') -eq 'Environment.tonemapper') "a property the Environment does not have is unrecorded ($($extra.Unrecorded -join ','))"
Remove-Item -LiteralPath $temp -Recurse -Force

# Values (#338): screens are compared within their palette group; the furthest of three or more is named, fewer give none.
function New-Values([double]$L, [double]$C) {
    return [ordered]@{ lightness = [ordered]@{ bins = @(); median = $L; p25 = $L - 10; p75 = $L + 10 }; chroma = [ordered]@{ bins = @(); median = $C; p25 = $C - 5; p75 = $C + 5 }; hue = @(); chromaticPercent = 50 }
}
$valueShots = @(
    [pscustomobject]@{ scene = 'res://a1.tscn'; file = 'a1.png'; values = (New-Values 50 20); group = 'World a' },
    [pscustomobject]@{ scene = 'res://a2.tscn'; file = 'a2.png'; values = (New-Values 52 21); group = 'World a' },
    [pscustomobject]@{ scene = 'res://a3.tscn'; file = 'a3.png'; values = (New-Values 80 40); group = 'World a' },
    [pscustomobject]@{ scene = 'res://b1.tscn'; file = 'b1.png'; values = (New-Values 10 5); group = 'World b' },
    [pscustomobject]@{ scene = 'res://b2.tscn'; file = 'b2.png'; values = (New-Values 12 5); group = 'World b' })
$valueGroups = @((Compare-ShotValues $valueShots).groups)
$worldA = @($valueGroups | Where-Object { $_.group -eq 'World a' })[0]
$worldB = @($valueGroups | Where-Object { $_.group -eq 'World b' })[0]
Assert-True ($worldA.furthest.scene -eq 'res://a3.tscn' -and $worldA.furthest.differences.lightness.screen -eq 80 -and $worldA.furthest.differences.lightness.group -eq 52) "the brightest screen of World a is the furthest from its group ($($worldA.furthest.scene))"
Assert-True ($worldB.screens -eq 2 -and $null -eq $worldB.furthest) 'a group of two screens gives its histograms only, no furthest one; World b is never compared with World a'
$same = @(1..3 | ForEach-Object { [pscustomobject]@{ scene = "res://c$_.tscn"; file = "c$_.png"; values = (New-Values 40 10); group = $null } })
Assert-True ($null -eq @((Compare-ShotValues $same).groups)[0].furthest) 'three screens that agree name none as the furthest'

if (-not $NoGodot) {
    # --- shot end to end ------------------------------------------------------------------------------------------------------
    $temp = Join-Path ([System.IO.Path]::GetTempPath()) "look-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
    try {
        $project = Join-Path $temp 'game'
        Copy-Item -Recurse -LiteralPath $fixture $project
        $doc = pwsh -NoProfile -NonInteractive -File $kit shot -Json -Project $project -Scene res://level_a.tscn,res://level_b.tscn -Resolution 480x270 -Frames 5 -Output (Join-Path $temp 'shots') 2>$null | ConvertFrom-Json
        Assert-True ($doc -and $doc.ok) "shot passes: look findings are warnings ($(if ($doc -and -not $doc.ok) { $doc.error.message }))"
        $a = @($doc.shots | Where-Object { $_.scene -eq 'res://level_a.tscn' })[0]
        $exposure = @($a.look.checks | Where-Object setting -eq 'Environment.tonemap_exposure')[0]
        Assert-True ((Test-Path -LiteralPath $a.look.file) -and $a.look.environment -eq 'WorldEnvironment' -and $exposure.values[0].value -eq 2 -and -not $exposure.ok) "level_a records the exposure the script set (2), not the scene's 1, and it fails its row"
        $vignette = @($a.look.checks | Where-Object setting -eq 'Shader:grade.vignette')[0]
        Assert-True ($vignette.values[0].value -eq 0.9 -and $vignette.values[0].where -match 'Level/Grade') 'the full-screen shader uniform is read from the material'
        $sun = @($a.look.checks | Where-Object setting -eq 'DirectionalLight3D.light_color')[0]
        Assert-True ($sun.ok -and $sun.values[0].value -eq '#FFF4E0') "the sun's colour is in its group's palette"
        # #407: the sun's angles, the GI nodes, the sky and the light-unit setting are in the look file, and shot's angles
        # agree with the ones art reads from the scene file.
        $recorded = Get-Content -LiteralPath $a.look.file -Raw | ConvertFrom-Json
        $sunValues = @($recorded.lights | Where-Object class -eq 'DirectionalLight3D')[0].values
        $static = Get-ArtSunAngles 'Transform3D(0.8660254, -0.3213938, 0.38302222, 0, 0.76604444, 0.6427876, -0.5, -0.55667037, 0.66341394, 0, 0, 0)'
        Assert-True ([math]::Abs($sunValues.elevation - 40) -lt 0.05 -and [math]::Abs($sunValues.azimuth - 150) -lt 0.05 -and $static.elevation -eq $sunValues.elevation -and $static.azimuth -eq $sunValues.azimuth) "shot records the sun at 40/150, as art reads it ($($sunValues.elevation)/$($sunValues.azimuth), art $($static.elevation)/$($static.azimuth))"
        Assert-True (@($recorded.PSObject.Properties.Name) -contains 'gi' -and @($recorded.gi).Count -eq 0 -and @($recorded.PSObject.Properties.Name) -contains 'sky' -and $null -eq $recorded.sky -and $recorded.project.values.use_physical_light_units -eq $false) 'the look file lists no GI, no sky material, and physical light units off'
        # #408: shot records every project setting art reads, with the same default where project.godot leaves it out.
        $differ = @(foreach ($name in $script:ArtProjectSettings.Keys) {
            $want = $script:ArtProjectSettings[$name].Default
            $got = if ($recorded.project.values.PSObject.Properties[$name]) { $recorded.project.values.$name } else { '(missing)' }
            $same = if ($want -is [bool] -or $want -is [string]) { "$got" -eq "$want" } else { $got -isnot [string] -and [math]::Abs([double]$got - [double]$want) -lt 1e-6 }
            if (-not $same) { "$name shot $got, art $want" }
        })
        Assert-True ($differ.Count -eq 0) "shot and art agree on the project's light, shadow and reflection defaults ($($differ -join '; '))"
        Assert-True (@($a.values.lightness.bins).Count -eq 10 -and @($a.values.chroma.bins).Count -eq 10 -and @($a.values.hue).Count -eq 10 -and $a.values.lightness.median -ge 0 -and $a.values.lightness.median -le 100) 'every shot has ten-bin value, chroma and hue histograms'
        Assert-True (@($doc.values.groups).Count -eq 1 -and $doc.values.groups[0].group -eq 'World a' -and $doc.values.groups[0].screens -eq 2 -and $null -eq $doc.values.groups[0].furthest) 'two screens of one group: histograms only'
        $lookProblems = @($doc.look.problems)
        Assert-True ($lookProblems.Count -eq 4 -and @($lookProblems | Where-Object { $_ -match 'differs between scenes of World a' }).Count -eq 1) "top-level look: exposure out of range, the vignette twice, exposure differing in the group ($($lookProblems -join ' | '))"
        Assert-True ((@($doc.look.unrecorded) -join ',') -eq 'Sprite2D.self_modulate' -and $doc.look.rows -eq 7) 'the class shot does not record is listed, and the rows are counted'
        # Without -Json the run still ends well (the values comparison once read the JSON result, which only -Json fills).
        $null = pwsh -NoProfile -NonInteractive -File $kit shot -Project $project -Scene res://level_a.tscn,res://level_b.tscn -Resolution 480x270 -Frames 5 -Output (Join-Path $temp 'text') 2>&1
        Assert-True ($LASTEXITCODE -eq 0) "shot without -Json passes ($LASTEXITCODE)"
        $noStyle = Join-Path $temp 'plain'
        Copy-Item -Recurse -LiteralPath $fixture $noStyle
        Remove-Item -LiteralPath (Join-Path $noStyle 'docs') -Recurse
        $plain = pwsh -NoProfile -NonInteractive -File $kit shot -Json -Project $noStyle -Scene res://level_b.tscn -Resolution 480x270 -Frames 5 -Output (Join-Path $temp 'plain-shots') 2>$null | ConvertFrom-Json
        # Under a stretch mode the window is not the base size: the grade shader still covers the screen. In another locale
        # the look is the same, so it is compared once.
        $stretched = Join-Path $temp 'stretched'
        Copy-Item -Recurse -LiteralPath $fixture $stretched
        Add-Content -LiteralPath (Join-Path $stretched 'project.godot') -Value @('', '[display]', '', 'window/size/viewport_width=480', 'window/size/viewport_height=270', 'window/stretch/mode="canvas_items"')
        $big = pwsh -NoProfile -NonInteractive -File $kit shot -Json -Project $stretched -Scene res://level_a.tscn -Resolution 960x540 -Frames 5 -Pseudo -Output (Join-Path $temp 'big') 2>$null | ConvertFrom-Json
        $bigShot = @($big.shots | Where-Object { -not $_.locale })[0]
        $bigVignette = if ($bigShot) { @($bigShot.look.checks | Where-Object setting -eq 'Shader:grade.vignette')[0] } else { $null }
        Assert-True ($big.ok -and $bigVignette -and @($bigVignette.values).Count -eq 1) "at 960x540 over a 480x270 base the grade shader is still found ($(if ($big -and -not $big.ok) { $big.error.message }))"
        Assert-True (@($big.look.problems | Where-Object { $_ -match 'vignette' }).Count -eq 1 -and @(@($big.shots | Where-Object locale)[0].look.checks).Count -eq 0) 'the pseudo-locale picture is not compared again'
        Assert-True ($plain.ok -and $null -eq $plain.look.source -and @(@($plain.shots)[0].look.checks).Count -eq 0 -and (Test-Path -LiteralPath @($plain.shots)[0].look.file)) 'without a Grading table the look is still saved, and nothing is compared'
    } finally {
        Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

if ($failures.Count) { Write-Host "$($failures.Count) look check(s) failed"; exit 1 }
Write-Host 'look self-test passed'
