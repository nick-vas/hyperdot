#!/usr/bin/env pwsh
# Self-test of ci/godot/templates/placement_check.gd on tests/placement-fixture, through the kit's gut runner. The
# fixture's level has one ai_point 2 m above the navmesh, one torch 3.5 m above the ground (the player reaches 2.5) and
# one zip line through a crate; rule_cases/ breaks the other rules once each. Exactly those findings, with their
# values, must come out; then the level is fixed (two nodes moved, the zip line exempted) and must pass, with the
# exemption and the change since the last run in the summary. The wayfinding level has a drifting balloon, a tower seen
# from one stretch of its trail and nothing ahead on the way back; fixed (the balloon is scenery, a canopy over the trail
# hides the tower for a while, a beacon stands behind the start), each landmark is seen twice and the trail has one in
# view both ways. Last, the kit's `placement` runner checks the same levels from a placement.json that names the
# constants to read, with no test written, and fails or waits where a level has nothing to check yet: another group name,
# streamed or built content, a navmesh baked at runtime. Needs Godot (GODOT_BIN, or the kit installs it).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}

# The fixture uses the template as a game would: a copy next to its test.
$game = Join-Path ([IO.Path]::GetTempPath()) "placement-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
Copy-Item -Recurse (Join-Path $PSScriptRoot 'placement-fixture') $game
Copy-Item (Join-Path $root 'ci/godot/templates/placement_check.gd') (Join-Path $game 'test/placement_check.gd')

function Invoke-Placement([string]$Test) {
    $results = Join-Path $game "r-$Test"
    $json = pwsh -NoProfile -NonInteractive -File $kit test -Json -Quiet -Project $game -Runners gut -Filter $Test -Results $results 2>$null | ConvertFrom-Json
    $runner = @($json.runnerResults | Where-Object runner -eq 'gut')[0]
    # The JSON keeps the first lines of a failure; the GUT log has the whole report and the summary of a passing run.
    $log = Get-Content -LiteralPath (Join-Path $results 'gut/gut.log') -Raw
    $lines = @($log -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ } | Select-Object -Unique)
    return [pscustomobject]@{
        Ok = $json.ok; Total = $runner.total; Failures = @($runner.failures)
        Findings = @($lines | Where-Object { $_ -match '^res://\S+\.tscn ' }); Lines = $lines
    }
}

$level = 'res://levels/broken.tscn'
$r = Invoke-Placement 'test_every_level'
Assert-True (-not $r.Ok -and $r.Total -eq 1 -and $r.Failures.Count -eq 1) 'the broken level fails its one test'
Assert-True ($r.Failures.Count -eq 1 -and $r.Failures[0].message -eq '3 placement finding(s) (ai_point 1, interactable 1, zipline 1)') "one failure counts the findings by type: $(@($r.Failures | ForEach-Object message))"
$expected = @(
    "$level AiPoints/Lookout (0.00, 2.00, 5.00) navmesh_below: navmesh 2.00 m below (limit 0.50 m)"
    "$level Torches/TorchHigh (8.00, 3.50, 0.00) ground_in_reach: ground 3.50 m below (limit 2.50 m)"
    "$level ZipLines/ZipLineBlocked (-15.00, 6.00, -12.00) zipline_clear: blocked by Crate at 36% of 10.2 m (limit: clear all the way)"
)
Assert-True (($r.Findings -join "`n") -ceq ($expected -join "`n")) "exactly the three findings, with values:`n  $($r.Findings -join "`n  ")"
Assert-True ($r.Lines -contains 'ai_point: 3 checked, 1 finding(s), 0 exempt') 'the summary counts every ai_point, not only the broken one'
Assert-True (@($r.Lines -match '^navigation answered after \d+ physics frames$').Count -ge 1) 'the wait for navigation is reported'

$c = Invoke-Placement 'test_rule_cases'
$cases = 'res://rule_cases/rules.tscn'
$expected = @(
    "$cases Near (-10.00, 0.20, 0.00) path_to_link: path to Far stops 12.00 m short (limit 0.50 m)"
    "$cases Torch (12.00, 1.00, 10.00) ground_in_reach: exempt without a reason; placement_skip needs one"
    "$cases Steep (-15.00, 12.00, 15.00) zipline_angle: 38.7 degrees (limit 25.0)"
    "res://rule_cases/wayfinding.tscn Golem (-5.00, 0.00, 10.00) landmark_still: a CharacterBody3D (limit: stationary)"
)
Assert-True (-not $c.Ok -and ($c.Findings -join "`n") -ceq ($expected -join "`n")) "a link to another navmesh island, a steep rope, a reasonless exemption and a moving landmark:`n  $($c.Findings -join "`n  ")"
Assert-True ($c.Lines -contains 'wayfinding: res://rule_cases/wayfinding.tscn Slide: a landmark ahead on 100% start to end (one way)') 'a one-way route is not walked back'
Assert-True ($c.Lines -contains 'exempt: res://rule_cases/wayfinding.tscn Peak landmark_seen: the slide ends the level at the peak') 'a landmark seen once can be exempted with a reason'

$forest = 'res://wayfinding/forest.tscn'
$w = Invoke-Placement 'test_wayfinding'
$expected = @(
    "$forest Tower (0.00, 0.00, -100.00) landmark_seen: seen 1 time(s): Trail start to end at 0-60 m (limit 2)"
    "$forest Balloon (*, 15.00, -30.00) landmark_still: moved 3.00 m in 30 physics frames (limit 0.01 m)"
    "$forest Trail (0.00, 0.00, 0.00) landmark_ahead: end to start, a landmark ahead on 0% of 60 m (limit 25%)"
)
# The balloon has drifted for as many frames as navigation took to answer, so its x is not fixed.
$matched = $w.Findings.Count -eq 3 -and $w.Findings[0] -ceq $expected[0] -and $w.Findings[1] -clike $expected[1] -and $w.Findings[2] -ceq $expected[2]
Assert-True (-not $w.Ok -and $matched) "a tower seen once, a balloon that drifts and a trail with nothing ahead on the way back:`n  $($w.Findings -join "`n  ")"
Assert-True ($w.Lines -contains "wayfinding: $forest Trail: a landmark ahead on 100% start to end, 0% end to start") 'the trail out sees the tower all the way, the way back sees nothing'

$scene = Join-Path $game 'wayfinding/forest.tscn'
$text = (Get-Content -LiteralPath $scene -Raw).Replace('[node name="Balloon" type="Node3D" parent="." groups=["landmark"]]', '[node name="Balloon" type="Node3D" parent="."]')
$text += @'

[node name="Canopy" type="CSGBox3D" parent="."]
position = Vector3(0, 4.5, -30)
size = Vector3(10, 3, 10)
use_collision = true

[node name="Beacon" type="Node3D" parent="." groups=["landmark"]]
position = Vector3(0, 0, 40)

[node name="Fire" type="Marker3D" parent="Beacon"]
position = Vector3(0, 30, 0)
'@
Set-Content -LiteralPath $scene -Value $text -NoNewline
$v = Invoke-Placement 'test_wayfinding'
Assert-True ($v.Ok -and $v.Findings.Count -eq 0) "the fixed forest passes: $($v.Findings -join ' | ')"
# By hand: from eye height 1.6 m, the ray to the tower's top (30 m up, 100 m on) clears the canopy (3 to 6 m up, 25 to
# 35 m along the trail) until 11.25 m and again from 31.6 m; the beacon is the same seen from the other end.
Assert-True ($v.Lines -contains "wayfinding: $forest Tower: seen 2 time(s): Trail start to end at 0-10 m and 32-60 m") "the canopy splits the view of the tower in two: $($v.Lines -match 'Tower:')"
Assert-True ($v.Lines -contains "wayfinding: $forest Beacon: seen 2 time(s): Trail end to start at 0-10 m and 32-60 m") 'the beacon guides the way back'
Assert-True ($v.Lines -contains "wayfinding: $forest Trail: a landmark ahead on 68% start to end, 68% end to start") "21 of the 31 points see one each way: $($v.Lines -match 'Trail:')"

# Fixed: the lookout and the torch moved into range, the zip line exempted (its crate breaks).
$scene = Join-Path $game 'levels/broken.tscn'
$text = (Get-Content -LiteralPath $scene -Raw).Replace('position = Vector3(0, 2, 5)', 'position = Vector3(0, 0.3, 5)').
    Replace('position = Vector3(8, 3.5, 0)', 'position = Vector3(8, 2.4, 0)').
    Replace('position = Vector3(-15, 6, -12)', "position = Vector3(-15, 6, -12)`nmetadata/placement_skip = {`n""zipline_clear"": ""the crate breaks when the player slides into it""`n}")
Set-Content -LiteralPath $scene -Value $text -NoNewline
$f = Invoke-Placement 'test_every_level'
Assert-True ($f.Ok -and $f.Findings.Count -eq 0) "the fixed level passes: $($f.Findings -join ' | ')"
Assert-True ($f.Lines -contains "exempt: $level ZipLines/ZipLineBlocked zipline_clear: the crate breaks when the player slides into it") 'the exemption is listed with its reason'
Assert-True ($f.Lines -contains 'zipline: 2 checked, 0 finding(s) (-1 since the last run), 1 exempt') "the summary gives the change per type since the last run: $($f.Lines -match '^zipline:')"
Assert-True ($f.Lines -contains 'ai_point: 3 checked, 0 finding(s) (-1 since the last run), 0 exempt') 'and for ai_point'

# The same check as the kit's `placement` runner: placement.json names the levels and the constants each limit is read
# from, and no test is written. The broken level is fixed by now (its zip line exempt); the rule cases are not.
function Invoke-PlacementKitRunner([string]$Config) {
    Set-Content -LiteralPath (Join-Path $game 'placement.json') -Value $Config
    $results = Join-Path $game "r-runner-$([guid]::NewGuid().ToString('N').Substring(0, 6))"
    $json = pwsh -NoProfile -NonInteractive -File $kit test -Json -Quiet -Project $game -Runners placement -Results $results 2>$null | ConvertFrom-Json
    $runner = @($json.runnerResults | Where-Object runner -eq 'placement')[0]
    $summary = @(Get-Content -LiteralPath (Join-Path $results 'placement/placement.txt') -ErrorAction SilentlyContinue)
    return [pscustomobject]@{ Ok = $json.ok; Total = $runner.total; Failures = @($runner.failures); Summary = $summary; Warnings = @($runner.warnings) }
}
$p = Invoke-PlacementKitRunner '{ "levels": ["res://levels", "res://rule_cases"], "limits": { "reach": "res://player.gd:REACH", "zipline_max_angle": "res://zipline.gd:MAX_ANGLE_DEGREES" } }'
$failed = @($p.Failures | ForEach-Object { "$($_.name -replace '^placement\.', '')|$($_.message)" })
Assert-True (-not $p.Ok -and $p.Total -eq 3 -and $p.Failures.Count -eq 2) "the runner has a case per scene, the fixed level passing: $($failed -join ' | ')"
Assert-True ($failed -contains "res://rule_cases/rules.tscn|$cases Near (-10.00, 0.20, 0.00) path_to_link: path to Far stops 12.00 m short (limit 0.50 m)") 'a scene fails with its findings, limits read from the constants'
Assert-True ($failed -contains "res://rule_cases/wayfinding.tscn|res://rule_cases/wayfinding.tscn Golem (-5.00, 0.00, 10.00) landmark_still: a CharacterBody3D (limit: stationary)") 'the moving landmark is reported by the runner too'
Assert-True ($p.Summary -contains "exempt: $level ZipLines/ZipLineBlocked zipline_clear: the crate breaks when the player slides into it") "the summary lists exemptions: $($p.Summary -join ' | ')"
Assert-True ($p.Summary -contains 'interactable: 3 checked, 1 finding(s), 0 exempt') 'and counts per group'
$m = Invoke-PlacementKitRunner '{ "levels": ["res://levels"], "limits": { "reach": "res://player.gd:REAC" } }'
$run = @($m.Failures | Where-Object { $_.name -eq 'placement.run' })
Assert-True ($run.Count -eq 1 -and "$($run[0].message)" -eq "placement.json: limit 'reach' names res://player.gd, which has no constant REAC (it has: REACH)") "a constant that does not exist fails the run: $($m.Failures | ForEach-Object message)"
$n = Invoke-PlacementKitRunner '{ "levels": ["res://levels"], "limits": { "reach": 4.0, "zipline_max_angle": "res://zipline.gd:MAX_ANGLE_DEGREES", "hang": "low" } }'
$run = @($n.Failures | Where-Object { $_.name -eq 'placement.run' })
Assert-True ($run.Count -eq 1 -and "$($run[0].message)" -eq "placement.json: limit 'hang' is String, not a float") "a limit of the wrong type fails the run: $($n.Failures | ForEach-Object message)"

# A C# game names its own source: Godot gives no constants for a C# script, so the runner reads the field there, past
# comments, a literal or arithmetic on the file's other fields (2.5 from a jump of 6 against a fall of 12, as C# divides
# by 2f, not as integers), and the same levels give the same findings. A field it cannot read is refused, by name.
Set-Content -LiteralPath (Join-Path $game 'Tuning.cs') -Value @"
namespace Fixture;
public static class Tuning
{
    public const float Jump = 6f;
    public const float Fall = 12f;
    public const float Body = 1f;
    // public const float Reach = 9f;
    public const float Reach = Jump * Jump / (2f * Fall) + Body;
    /* public static readonly double ZipMaxAngle = 80d; */
    public static readonly double ZipMaxAngle = 25d;
    public const int Hops = 1_000;
    public const float Low = 1 / 4f;
    public static readonly float Tau = Mathf.Pi * 2;
}
"@
$c = Invoke-PlacementKitRunner '{ "levels": ["res://levels", "res://rule_cases"], "limits": { "reach": "res://Tuning.cs:Reach", "zipline_max_angle": "res://Tuning.cs:ZipMaxAngle" } }'
$cFailed = @($c.Failures | ForEach-Object { "$($_.name -replace '^placement\.', '')|$($_.message)" })
Assert-True (-not $c.Ok -and $c.Total -eq 3 -and ($cFailed -join "`n") -eq ($failed -join "`n")) "limits read from a C# file give the GDScript constants' findings: $($cFailed -join ' | ')"
$l = Invoke-PlacementKitRunner '{ "levels": ["res://levels"], "limits": { "reach": "res://Tuning.cs:Low" } }'
Assert-True (@($l.Failures | ForEach-Object message) -contains "$level Torches/TorchLow (-8.00, 2.00, 0.00) ground_in_reach: ground 2.00 m below (limit 0.25 m)") "a computed C# limit is the value C# gives (1 / 4f is 0.25): $(@($l.Failures | ForEach-Object message) -join ' | ')"
$e = Invoke-PlacementKitRunner '{ "levels": ["res://levels"], "limits": { "reach": "res://Tuning.cs:Tau" } }'
$run = @($e.Failures | Where-Object { $_.name -eq 'placement.run' })
Assert-True ($run.Count -eq 1 -and "$($run[0].message)" -eq "placement.json: limit 'reach' names res://Tuning.cs, whose Tau is Mathf.Pi * 2: the runner reads numbers, true, false, plain strings and arithmetic on the file's other constants") "a C# field it cannot read fails the run: $($e.Failures | ForEach-Object message)"
$g = Invoke-PlacementKitRunner '{ "levels": ["res://levels"], "limits": { "reach": "res://Tuning.cs:Range" } }'
$run = @($g.Failures | Where-Object { $_.name -eq 'placement.run' })
Assert-True ($run.Count -eq 1 -and "$($run[0].message)" -eq "placement.json: limit 'reach' names res://Tuning.cs, which has no constant Range (it has: Jump, Fall, Body, Reach, ZipMaxAngle, Hops, Low, Tau)") "a C# constant that does not exist fails the run: $($g.Failures | ForEach-Object message)"

# Levels the check could not see used to pass (#479): a group under another name, content streamed or built after _ready,
# a navmesh baked at runtime. Each scene is written here, in a folder of its own.
function Set-Scene([string]$Path, [string]$Text) {
    $full = Join-Path $game $Path
    New-Item -ItemType Directory -Force (Split-Path $full) | Out-Null
    Set-Content -LiteralPath $full -Value $Text
}
$limits = '"limits": { "reach": "res://player.gd:REACH", "zipline_max_angle": 25.0, "max_setup_frames": 40 }'
$ground = @'
[sub_resource type="BoxShape3D" id="ground"]
size = Vector3(20, 1, 20)

[node name="Level" type="Node3D"]
SCRIPT
[node name="Ground" type="StaticBody3D" parent="."]
position = Vector3(0, -0.5, 0)

[node name="Shape" type="CollisionShape3D" parent="Ground"]
shape = SubResource("ground")

'@
Set-Scene 'named/shop.tscn' ("[gd_scene format=3]`n`n" + $ground.Replace('SCRIPT', '') + '[node name="Lever" type="Marker3D" parent="." groups=["interactables"]]')
$r = Invoke-PlacementKitRunner "{ ""levels"": [""res://named""], $limits }"
$run = @($r.Failures | Where-Object { $_.name -eq 'placement.run' })
Assert-True (-not $r.Ok -and $run.Count -eq 1 -and "$($run[0].message)" -match '^nothing checked: no Node3D of the 1 level\(s\) is in a group ai_point, interactable, .*their groups: interactables \(1\)') "a run that found nothing to check fails, naming the groups the levels have: $(@($r.Failures | ForEach-Object message) -join ' | ')"
Assert-True (@($r.Summary -match '^interactable: 0 checked, 0 finding\(s\)').Count -eq 1) 'the summary counts the empty groups too'

$r = Invoke-PlacementKitRunner '{ "levels": ["res://levels", "res://named"], "limits": { "reach": "res://player.gd:REACH", "zipline_max_angle": 25.0 } }'
Assert-True ($r.Ok -and @($r.Warnings).Count -eq 1 -and $r.Warnings[0].rule -eq 'placement-nothing-checked' -and $r.Warnings[0].file -eq 'res://named/shop.tscn') "one level without a placed object, among others, is a warning: $(@($r.Warnings | ForEach-Object message) -join ' | ')"

# Streamed: the level's only chunk holds a lever 9 m up, loaded on a thread after the level is in the tree.
Copy-Item (Join-Path $root 'ci/godot/templates/world/chunk_streamer.gd') (Join-Path $game 'chunk_streamer.gd')
Set-Scene 'chunks/chunk_0_0.tscn' ("[gd_scene format=3]`n`n" + $ground.Replace('SCRIPT', '') + "[node name=""Lever"" type=""Marker3D"" parent=""."" groups=[""interactable""]]`nposition = Vector3(0, 9, 0)")
$streamed = @'
[gd_scene format=3]

[ext_resource type="Script" path="res://chunk_streamer.gd" id="1"]

[node name="Level" type="Node3D"]

[node name="Player" type="Marker3D" parent="."]
position = Vector3(1, 0, 1)

[node name="World" type="Node3D" parent="." node_paths=PackedStringArray("target")]
script = ExtResource("1")
target = NodePath("../Player")
chunk_path = "res://chunks/chunk_%d_%d.tscn"
'@
Set-Scene 'streamed/world.tscn' $streamed
$r = Invoke-PlacementKitRunner "{ ""levels"": [""res://streamed""], $limits }"
Assert-True ((@($r.Failures | ForEach-Object message) -join '|') -match '^res://streamed/world\.tscn World/\S+ \(0\.00, 9\.00, 0\.00\) ground_in_reach: ground 9\.00 m below \(limit 2\.50 m\)$') "a lever in a streamed chunk is checked: $(@($r.Failures | ForEach-Object message) -join ' | ')"
Assert-True (@($r.Warnings | Where-Object { $_.message -match '^zipline_max_angle is set, but no level has a node in group zipline' }).Count -eq 1) "a limit whose group is empty is a warning: $(@($r.Warnings | ForEach-Object message) -join ' | ')"
Set-Scene 'streamed/world.tscn' $streamed.Replace("target = NodePath(""../Player"")`n", '')
$r = Invoke-PlacementKitRunner "{ ""levels"": [""res://streamed""], $limits }"
Assert-True ((@($r.Failures | ForEach-Object message) -join '|') -eq 'res://streamed/world.tscn World: setup_done did not come within 40 physics frames (it has no target)') "a streamer that never fills fails the level: $(@($r.Failures | ForEach-Object message) -join ' | ')"

# Built in code, with the signal: emitted in _ready with an argument, or some frames later.
$built = @'
extends Node3D
signal setup_done(count: int)
@export var frames := 0
func _ready() -> void:
	for i in frames:
		await get_tree().physics_frame
	var lever := Marker3D.new()
	lever.name = "Lever"
	lever.position.y = 7.0
	lever.add_to_group("interactable")
	add_child(lever)
	setup_done.emit(1)
'@
Set-Scene 'built.gd' $built
# The same node added at runtime by another, under a level that also has a lever within reach.
Set-Scene 'adds.gd' "extends Node3D`nfunc _ready() -> void:`n`tvar builder: Node3D = load(""res://built.gd"").new()`n`tbuilder.name = ""Builder""`n`tbuilder.frames = 15`n`tadd_child(builder)"
Set-Scene 'built/runtime level.tscn' ("[gd_scene format=3]`n`n[ext_resource type=""Script"" path=""res://adds.gd"" id=""1""]`n" + $ground.Replace('SCRIPT', 'script = ExtResource("1")') + "[node name=""Near"" type=""Marker3D"" parent=""."" groups=[""interactable""]]`nposition = Vector3(2, 1, 2)")
foreach ($frames in 0, 20) {
    Set-Scene "built/after$frames.tscn" ("[gd_scene format=3]`n`n[ext_resource type=""Script"" path=""res://built.gd"" id=""1""]`n" + $ground.Replace('SCRIPT', "script = ExtResource(""1"")`nframes = $frames`n"))
}
$r = Invoke-PlacementKitRunner "{ ""levels"": [""res://built""], $limits }"
$got = @($r.Failures | ForEach-Object message)
Assert-True ($got -contains 'res://built/runtime level.tscn Builder/Lever (0.00, 7.00, 0.00) ground_in_reach: ground 7.00 m below (limit 2.50 m)') "and so is a builder added at runtime, in a scene with a space in its path: $($got -join ' | ')"
Assert-True ($r.Total -eq 3 -and $got.Count -eq 3 -and @($got | Where-Object { $_ -match ' Lever \(0\.00, 7\.00, 0\.00\) ground_in_reach: ground 7\.00 m below' }).Count -eq 2) "a level built in code is checked after its setup_done signal: $($got -join ' | ')"

# Baked at runtime, in _ready and a few frames later: the navmesh is empty when the level enters the tree.
Set-Scene 'bakes.gd' "extends NavigationRegion3D`n@export var frames := 0`nfunc _ready() -> void:`n`tfor i in frames:`n`t`tawait get_tree().physics_frame`n`tbake_navigation_mesh()"
$bakes = @'
[gd_scene format=3]

[ext_resource type="Script" path="res://bakes.gd" id="1"]

[sub_resource type="NavigationMesh" id="mesh"]
geometry_parsed_geometry_type = 1

[sub_resource type="BoxShape3D" id="ground"]
size = Vector3(20, 1, 20)

[node name="Level" type="Node3D"]

[node name="Region" type="NavigationRegion3D" parent="."]
navigation_mesh = SubResource("mesh")
script = ExtResource("1")
frames = FRAMES

[node name="Ground" type="StaticBody3D" parent="Region"]
position = Vector3(0, -0.5, 0)

[node name="Shape" type="CollisionShape3D" parent="Region/Ground"]
shape = SubResource("ground")

[node name="Guard" type="Marker3D" parent="." groups=["ai_point"]]
position = Vector3(3, 0.6, 3)
'@
Set-Scene 'baked/ready.tscn' $bakes.Replace('FRAMES', '0')
Set-Scene 'baked/later.tscn' $bakes.Replace('FRAMES', '10')
# A bake that ends before setup_done, a region freed while the check waits, and a navmesh set a little later from code.
# The region goes by a timer: an await in _ready resumes in a freed script when the bakes end first, and Godot prints an error.
Set-Scene 'bakes_then_done.gd' "extends NavigationRegion3D`nsignal setup_done`n@export var frames := 0`nfunc _ready() -> void:`n`tbake_navigation_mesh()`n`tif is_baking():`n`t`tawait bake_finished`n`tfor i in 3:`n`t`tawait get_tree().physics_frame`n`tsetup_done.emit()"
Set-Scene 'loses_region.gd' "extends NavigationRegion3D`n@export var frames := 0`nfunc _ready() -> void:`n`tvar other := duplicate(0) as NavigationRegion3D`n`tother.navigation_mesh = navigation_mesh.duplicate()`n`tget_parent().add_child.call_deferred(other)`n`tawait other.ready`n`tother.bake_navigation_mesh()`n`tbake_navigation_mesh()`n`tget_tree().create_timer(8.0 / 60.0, true, true).timeout.connect(other.queue_free)"
Set-Scene 'assigns.gd' "extends NavigationRegion3D`n@export var frames := 0`nfunc _ready() -> void:`n`tvar mesh := navigation_mesh`n`tnavigation_mesh = null`n`tfor i in 5:`n`t`tawait get_tree().physics_frame`n`tvar source := NavigationMeshSourceGeometryData3D.new()`n`tNavigationServer3D.parse_source_geometry_data(mesh, source, self)`n`tNavigationServer3D.bake_from_source_geometry_data_async(mesh, source, func() -> void: navigation_mesh = mesh)"
foreach ($name in 'bakes_then_done', 'loses_region', 'assigns') { foreach ($i in 1, 2) { Set-Scene "baked/$name$i.tscn" $bakes.Replace('FRAMES', '0').Replace('bakes.gd', "$name.gd") } }
$r = Invoke-PlacementKitRunner '{ "levels": ["res://baked"] }'
Assert-True ($r.Ok -and $r.Total -eq 8 -and @($r.Summary -match '^ai_point: 8 checked, 0 finding\(s\)').Count -eq 1) "a navmesh baked at runtime is waited for, with a setup_done, a region freed meanwhile or set from code: $(@($r.Failures | ForEach-Object message) -join ' | ') $($r.Summary -join ' | ')"
Assert-True (@($r.Warnings | Where-Object { $_.rule -ne 'placement-navmesh-lost' -or $_.file -notmatch '^res://baked/\w+\.tscn$' -or $_.message -match 'later\.tscn' }).Count -eq 0) "the only warnings are navmeshes the map missed ($(@($r.Warnings).Count) this time), never the one baked later"

# A navmesh the map loses every time: the region's own copy on the server is emptied after the bake.
Set-Scene 'loses_mesh.gd' "extends NavigationRegion3D`n@export var frames := 0`nfunc _ready() -> void:`n`tbake_navigation_mesh(false)`n`tNavigationServer3D.region_set_navigation_mesh(get_rid(), NavigationMesh.new())"
Set-Scene 'lost/level.tscn' $bakes.Replace('FRAMES', '0').Replace('bakes.gd', 'loses_mesh.gd')
$r = Invoke-PlacementKitRunner '{ "levels": ["res://lost"] }'
Assert-True ($r.Ok -and @($r.Warnings | Where-Object { $_.rule -eq 'placement-navmesh-lost' -and $_.file -eq 'res://lost/level.tscn' -and $_.message -match '^res://lost/level\.tscn Region: its navmesh missed' }).Count -eq 1) "a navmesh the map lost is set again, with a warning: $(@($r.Failures | ForEach-Object message) -join ' | ') $(@($r.Warnings | ForEach-Object message) -join ' | ')"

# Nodes no rule can check, setup_done methods that mean something else, many empty levels, and a level that pauses.
Set-Scene 'flat/map.tscn' "[gd_scene format=3]`n`n[node name=""Map"" type=""Node2D""]`n`n[node name=""Lever"" type=""Area2D"" parent=""."" groups=[""interactable""]]"
$r = Invoke-PlacementKitRunner '{ "levels": ["res://flat"] }'
Assert-True ("$(@($r.Failures | ForEach-Object message) -join '|')" -match '^nothing checked: .*; 1 node\(s\) in interactable are not Node3D; ') "2D nodes in a group are named: $(@($r.Failures | ForEach-Object message) -join ' | ')"
$calls = @{ args = "func setup_done(count: int) -> void:`n`tget_tree().quit(count)"; void = "func setup_done() -> void:`n`tget_tree().quit(3)"; untyped = "func setup_done():`n`tpass"; pauses = "func _ready() -> void:`n`tget_tree().paused = true" }
foreach ($name in $calls.Keys) {
    Set-Scene "other_$name.gd" "extends Node3D`n$($calls[$name])"
    Set-Scene "others/$name.tscn" "[gd_scene format=3]`n`n[ext_resource type=""Script"" path=""res://other_$name.gd"" id=""1""]`n`n[node name=""Level"" type=""Node3D""]`nscript = ExtResource(""1"")"
}
Set-Scene 'others/streamed.tscn' $streamed
$r = Invoke-PlacementKitRunner "{ ""levels"": [""res://others""], $limits }"
Assert-True ((@($r.Failures | ForEach-Object message) -join '|') -match '^res://others/streamed\.tscn World/\S+ \(0\.00, 9\.00, 0\.00\) ground_in_reach' -and @($r.Failures).Count -eq 1) "a level that pauses the game does not stop the next one's streamer: $(@($r.Failures | ForEach-Object message) -join ' | ')"
Assert-True ((@($r.Warnings | Where-Object rule -eq 'placement-setup-unasked' | ForEach-Object file | Sort-Object) -join ' ') -eq 'res://others/args.tscn res://others/untyped.tscn res://others/void.tscn') "a setup_done that is something else is not waited for, with a warning: $(@($r.Warnings | ForEach-Object message) -join ' | ')"
Assert-True (@($r.Warnings | Where-Object { $_.message -match '^4 levels have no node in a group this checks: res://others/args\.tscn, ' }).Count -eq 1) 'levels without a placed object are one warning'

# A test that adds the level itself: heard after listen(), a warning without it.
Set-Scene 'direct.gd' @'
extends SceneTree
func _initialize() -> void:
	_run.call_deferred()
func _run() -> void:
	for listens in [true, false]:
		var check = load("res://test/placement_check.gd").new()
		check.reach = 2.5
		var level: Node = load("res://built/after20.tscn").instantiate()
		if listens:
			check.listen(level)
		root.add_child(level)
		await check.wait_until_ready(level)
		check.check_level(level, "after20")
		print("DIRECT %s %d %s" % [listens, check.findings.size(), "|".join(check.warnings)])
		level.free()
	quit()
'@
$godot = $env:GODOT_BIN
if (-not $godot -or -not (Test-Path -LiteralPath $godot)) {
    # The runs above made the kit install it.
    $godot = @(Get-ChildItem -LiteralPath $(if ($env:GODOT_TOOLS_DIR) { $env:GODOT_TOOLS_DIR } else { Join-Path $HOME '.hyperdot' }) -Recurse -File |
        Where-Object { $_.Name -match '^Godot_v[^/]*(linux\.x86_64|win64_console\.exe)$' } | Sort-Object FullName)[-1].FullName
}
$direct = @(& $godot --headless --path $game -s res://direct.gd 2>&1 | ForEach-Object { "$_" } | Where-Object { $_ -match '^DIRECT' })
Assert-True ($direct.Count -eq 2 -and $direct[0] -eq 'DIRECT true 1 ' -and $direct[1] -match '^DIRECT false 0 res://built/after20\.tscn \.: its setup_done signal was not waited for; call listen\(level\)') "wait_until_ready hears the signal after listen(), and says so without it: $($direct -join ' / ')"

Remove-Item -Recurse -Force $game
if ($failures.Count) { throw "$($failures.Count) placement check(s) failed" }
Write-Host 'placement self-test passed'
# The broken runs failed on purpose; GitHub's pwsh wrapper would exit with their code.
exit 0
