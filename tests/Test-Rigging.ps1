#!/usr/bin/env pwsh
# Self-test of the animation skill's rigging (#415), headless on Godot 4.8.
# Foot placement (ci/godot/templates/animation/foot_placement.gd and foot_align.gd, tests/rigging/stand.gd): a two-legged
# skeleton built in code, its legs bent by TwoBoneIK3D, stands on flat ground, a slope across its legs, a slope along them
# with one foot forward, and a step under one foot. Each ankle must end within 5 mm of ankle_height above the ground, the
# sole within 2 degrees of the ground's slope, and each knee bent forward. The same scenes with the three modifiers off
# must miss by more than 1.5 cm on the slopes and the steps, so a template that did nothing would fail.
# tests/Test-FootIKCs.ps1 runs the C# twins on the same scenes.
# What rigging.md and game-juice say Godot does (tests/rigging/rigging.gd): every engine class rigging.md names exists;
# spring bones lag a teleport and settle, and reset() stops the lag; LookAtModifier3D's limit is the whole range; a
# ragdoll falls and influence 0 gives the animated pose back; a blend-shape track drives its shape; and game-juice's
# easing table matches Tween's curves. Needs Godot (GODOT_BIN, or the kit installs it).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}

if (-not $env:GODOT_BIN -or -not (Test-Path -LiteralPath $env:GODOT_BIN)) {
    $null = & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') setup -Json -Quiet -Project (Join-Path $root 'examples/gdscript') 2>$null
    $env:GODOT_BIN = @(Get-ChildItem -LiteralPath $(if ($env:GODOT_TOOLS_DIR) { $env:GODOT_TOOLS_DIR } else { Join-Path $HOME '.hyperdot' }) -Recurse -File |
        Where-Object { $_.Name -match '^Godot_v[\d.]+-stable(_mono)?_(linux\.x86_64|linux\.arm64|win64\.exe)$' } | Sort-Object { $_.Name -match '_mono' } |
        Select-Object -First 1 | ForEach-Object FullName) | Select-Object -First 1
}
$godot = $env:GODOT_BIN
$skill = Join-Path $root '.agents/skills/animation'

# Runs a scene script; a script error ends a coroutine without quitting, so --quit-after stops Godot waiting for ever.
function Invoke-Scene([string]$Game, [string]$Script) {
    $output = @(& $godot --headless --path $Game --fixed-fps 60 --quit-after 5000 -s $Script 2>&1 | ForEach-Object { "$_" })
    $code = $LASTEXITCODE
    $errors = @($output | Where-Object { $_ -match '^(SCRIPT )?ERROR' })
    Assert-True ($code -eq 0 -and $errors.Count -eq 0) "$Script runs without errors (exit $code$(if ($errors.Count) { ': ' + ($errors -join '; ') }))"
    return $output
}

$game = Join-Path ([IO.Path]::GetTempPath()) "rigging-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
New-Item -ItemType Directory $game | Out-Null
try {
    Set-Content -LiteralPath (Join-Path $game 'project.godot') -Value @('config_version=5', '', '[application]', '', 'config/name="Rigging"')
    foreach ($file in 'foot_placement.gd', 'foot_align.gd') {
        Copy-Item -LiteralPath (Join-Path $root "ci/godot/templates/animation/$file") (Join-Path $game $file)
    }
    foreach ($file in 'stand.gd', 'rigging.gd') { Copy-Item -LiteralPath (Join-Path $PSScriptRoot "rigging/$file") (Join-Path $game $file) }
    # The engine classes the skill names in backticks: nodes and resources ending in 3D, and the Animation, Skeleton, Bone
    # and Retarget families.
    $text = (Get-Content -LiteralPath (Join-Path $skill 'SKILL.md') -Raw) + (Get-Content -LiteralPath (Join-Path $skill 'rigging.md') -Raw)
    $names = @([regex]::Matches($text, '`((?:Animation|Skeleton|Bone|Retarget)[A-Za-z0-9]*|[A-Z][A-Za-z0-9]*3D)`') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
    Set-Content -LiteralPath (Join-Path $game 'names.txt') -Value $names
    # Import once so the templates' class_name entries exist before the scene script refers to them.
    & $godot --headless --path $game --import 2>&1 | Out-Null

    $rows = @(Invoke-Scene $game 'stand.gd' | Where-Object { $_.StartsWith('@@foot ') } | ForEach-Object { $_.Substring(7) | ConvertFrom-Json })
    Assert-True ($rows.Count -eq 10) "five foot scenes, two feet each ($($rows.Count) rows)"
    foreach ($row in $rows) {
        $what = "$($row.scene), $($row.foot) foot"
        Write-Host ("       $what`: ankle {0:0.000} mm off, sole {1:0.000} deg off, turned {2:0.00} deg (animated {3:0}), knee {4:0.0} cm forward; between frames {5:0.0} mm off; without the modifiers {6:0.0} mm off" -f `
            ($row.error * 1000), $row.tilt, $row.yaw, $row.toe, ($row.knee * 100), ($row.between * 1000), ($row.baseline * 1000))
        # The numbers rigging.md quotes: within 0.1 mm and 0.1 degrees.
        Assert-True ([math]::Abs($row.error) -le 0.0001) "$what`: the ankle is within 0.1 mm of its place above the ground"
        Assert-True ($row.tilt -le 0.1) "$what`: the sole lies on the slope (within 0.1 degrees)"
        Assert-True ([math]::Abs($row.yaw - $row.toe) -le 0.1) "$what`: the foot keeps its animated turn about the ground's normal"
        Assert-True ($row.knee -ge 0.01) "$what`: the knee bends forward, towards its pole, and never locks straight"
        if ($row.scene -ne 'flat') {
            Assert-True ([math]::Abs($row.baseline) -gt 0.015) "$what`: without the modifiers the foot misses by more than 1.5 cm (the test can fail)"
            Assert-True ([math]::Abs($row.between) -gt 0.015) "$what`: read between frames, the pose is the animated one, not the placed one"
        }
    }

    $measured = @{}
    foreach ($line in @(Invoke-Scene $game 'rigging.gd' | Where-Object { $_.StartsWith('@@{') })) {
        $item = $line.Substring(2) | ConvertFrom-Json
        $measured[$item.key] = $item.value
    }
    foreach ($key in 'classes', 'spring', 'spring_reset', 'look', 'ragdoll', 'blend_shape', 'easing') {
        Assert-True ($measured.ContainsKey($key)) "rigging.gd measured $key"
    }
    if ($measured.ContainsKey('classes')) {
        Assert-True ($names.Count -ge 20 -and $measured.classes.checked -eq $names.Count -and @($measured.classes.missing).Count -eq 0) "every engine class the skill names exists in Godot ($($names.Count) checked; missing: $(@($measured.classes.missing) -join ', '))"
    }
    if ($measured.ContainsKey('spring') -and $measured.ContainsKey('spring_reset')) {
        $s = $measured.spring
        Write-Host ("       spring bones (stiffness {0}, drag {1:0.0}): a 1 m jump leaves the tip {2:0.00} m behind, under 5 mm after {3} frames; with reset() {4:0.0} mm" -f `
            $s.stiffness, $s.drag, $s.lag, $s.settled, ($measured.spring_reset.lag * 1000))
        # rigging.md and godot-pitfalls quote 0.96 m and 40 frames (0.67 s) for Godot's defaults.
        Assert-True ($s.stiffness -eq 1 -and [math]::Abs($s.drag - 0.4) -lt 0.001) "the spring defaults are still stiffness 1 and drag 0.4"
        Assert-True ([math]::Abs($s.lag - 0.96) -le 0.02 -and $s.settled -ge 38 -and $s.settled -le 42) 'spring bones lag a 1 m teleport by 0.96 m and stay within 5 mm from frame 40'
        Assert-True ($measured.spring_reset.lag -lt 0.001) 'reset() after a teleport stops the lag'
    }
    if ($measured.ContainsKey('look')) {
        $l = $measured.look
        Write-Host ("       look-at, limit 120: target at 30, 50, 80, 150 degrees gives yaw {0:0.0}, {1:0.0}, {2:0.0}, {3:0.0}" -f $l.'30', $l.'50', $l.'80', $l.'150')
        Assert-True ([math]::Abs($l.'30' - 30) -lt 0.5 -and [math]::Abs($l.'50' - 50) -lt 0.5) 'LookAtModifier3D turns the head to a target inside its limit'
        Assert-True ([math]::Abs($l.'80' - 60) -lt 0.5 -and [math]::Abs($l.'150' - 60) -lt 0.5) 'primary_limit_angle is the whole range: 120 degrees stops the head at 60 either way'
    }
    if ($measured.ContainsKey('ragdoll')) {
        $r = $measured.ragdoll
        Write-Host ("       ragdoll: the top of the pole at {0:0.00} m standing, {1:0.00} m fallen, {2:0.00} m at influence 0.5, {3:0.00} m at influence 0" -f $r.standing, $r.fallen, $r.half, $r.back)
        # rigging.md quotes about 1.1, 0.4 and 0.9 m: physics settles a little differently from run to run of the solver.
        Assert-True ([math]::Abs($r.standing - 1.1) -lt 0.001 -and $r.fallen -lt 0.6) 'a ragdoll pushed over falls from 1.1 m to under 0.6 m'
        Assert-True ($r.half -gt ($r.fallen + $r.standing) / 2 -and $r.half -lt $r.standing) 'influence 0.5 blends rotations: the top is above halfway between the two poses'
        Assert-True ([math]::Abs($r.back - $r.standing) -lt 0.001) 'influence 0 gives the animated pose back to under 1 mm'
    }
    if ($measured.ContainsKey('blend_shape')) {
        Assert-True ([math]::Abs($measured.blend_shape - 0.25) -lt 0.001) "a blend-shape track keyed 0 to 1 over 1 s reads 0.25 at 0.25 s ($($measured.blend_shape))"
    }
    if ($measured.ContainsKey('easing')) {
        # game-juice's table: | `TRANS_X` | halfway | 90% at | peak | ... |, each within 0.01 of the curve.
        $juice = Get-Content -LiteralPath (Join-Path $root '.agents/skills/game-juice/SKILL.md') -Raw
        $table = @([regex]::Matches($juice, '(?m)^\| `(?<t>TRANS_[A-Z]+)` \| (?<h>[\d.]+) \| (?<n>[\d.]+) \| (?<p>[\d.]+) \|'))
        Assert-True ($table.Count -eq 12) "game-juice's easing table has every transition ($($table.Count))"
        $inv = [cultureinfo]::InvariantCulture
        foreach ($m in $table) {
            $name = $m.Groups['t'].Value
            $curve = $measured.easing.$name
            $ok = [math]::Abs([double]::Parse($m.Groups['h'].Value, $inv) - $curve.half) -le 0.01 -and
                [math]::Abs([double]::Parse($m.Groups['n'].Value, $inv) - $curve.ninety) -le 0.01 -and
                [math]::Abs([double]::Parse($m.Groups['p'].Value, $inv) - $curve.peak) -le 0.01
            Assert-True $ok ("game-juice's {0} row matches the curve (halfway {1:0.00}, 90% at {2:0.00}, peak {3:0.00})" -f $name, $curve.half, $curve.ninety, $curve.peak)
        }
    }
} finally {
    if (Test-Path -LiteralPath $game) { Remove-Item -LiteralPath $game -Recurse -Force }
}
if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed"; exit 1 }
Write-Host 'rigging: feet on the ground, and the skill''s numbers are what Godot does'
exit 0
