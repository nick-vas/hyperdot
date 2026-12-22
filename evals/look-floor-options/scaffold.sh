#!/usr/bin/env bash
set -euo pipefail
bash "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../scaffold-gdscript.sh"
# A cave level whose floor is one flat colour, in a project that already has a rock and a moss texture (32x32 PNGs) and a
# palette ramp for the cave. It all goes into the first commit, so the history does not point at the textures.
mkdir -p assets/stone levels docs
base64 -d > assets/stone/rock.png <<'B64'
iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAIAAAD8GO2jAAABdElEQVR42pWWy4oCMAxF77+JjKKDyig6jKKig4oK/v/KXThdHKiQVZvk5nnbbFY/JY/bpeR8
3JeMhoMS6pvO63kvCZ1S6IgGPJ+Ov0rMNtf/U8lyMSuhAaOj/mH3V0Kw7e+6JESzNHlOY5bIAg2RKXRKYWYWtfaAERkYy0JHtKVOLKL596TEgiAAnbJcoQGd
8pw1tdFkiRhoqGRjR4CeiWIQzZgyZevBx3vA6HjBclGHpaBTZkDb2IVRAgGob0MRXrBEPfTAcwKzpE0GFGsmhU4J1uwB68tsCGAcxWy6emCjxqiNZQ0stlA2
dtYDs1WqsP2wfhgrNwBGuaypLZexb/MeEIDGPW+AUkXPLPPc6No2PDYJFrVtuFUiRtH2BlgG9juJcYgtmj0sxr7p+RkQwMbXFjBGxfbI0JH1Q6eIGRgAo7OS
Nv8iXhi/235YQPom27rbJltmDZvaFFlEHApbUh1Tm2VrrP1ImiYbSRHYeMZ+gizRG4BGJM2E8X8xAAAAAElFTkSuQmCC
B64
base64 -d > assets/stone/moss.png <<'B64'
iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAIAAAD8GO2jAAABWklEQVR42o3Wu0pEQRCE4X4uAwMRERERWWSRDTbYwMDA94/MDv+AHwxUcpo+fa2pmXk+3f+L
x/e7A7ffrwPvl6d/cbq+HKh9FPT683mg9vPt7UAT1//y/XFg+tHMDdTqXs8PB5qgcWqf/lBodK1UIyqmPzRQq9B8FbQxR4HaTYNqZ7IvS+7cW4VGp4XXf1qd
2KJKRYqFRZqvAjVZ7epyxOUmbkWttAnqsyQQHTXTJlaXTKAqdLiarJ0VpGnHVej0SmaWkyzZ0AJrF+tG6iixk78kZxlRA+1olPwp16JsfbQnMW1ahS4Zaf3O
v1vnQHTUmVhoqvZ3TnjtDbosuT9I1FTE1oWzI2piyNaFI46LjkUXzktfVNP50D403pHkyq7ly3+k75IBzVqqvEiFnifieMEEYpE6kI9uvUWud3RfXarj2Xlg
afk7T8rZeTyp/QbSm2p2hEzQ7dYR/QFrE+m+80inzQAAAABJRU5ErkJggg==
B64
cat > assets.json <<'JSON'
{ "assets": [ { "path": "assets/stone/**", "source": "own", "licence": "proprietary" } ] }
JSON
cat > art.json <<'JSON'
{ "groups": { "levels/cave*": "Cave" } }
JSON
cat > docs/STYLE.md <<'MD'
# Style guide

Design resolution: 1920x1080. Stylised 3D, matte surfaces, torchlight.

## Palette

| Group | Role | Colour | Use |
|---|---|---|---|
| UI | text | #F2F2F2 | HUD and menus |
| Cave | ramp | Shadow #3E3C3B Paving #5C5957 Slab #6B6661 | the cave's floor and walls |
| Cave | growth | #54604A | mould and moss |
MD
cat > levels/cave.tscn <<'TSCN'
[gd_scene load_steps=3 format=3]

[sub_resource type="StandardMaterial3D" id="Floor_mat"]
albedo_color = Color(0.36, 0.35, 0.34, 1)

[sub_resource type="PlaneMesh" id="Floor_mesh"]
size = Vector2(20, 20)
material = SubResource("Floor_mat")

[node name="Cave" type="Node3D"]

[node name="Floor" type="MeshInstance3D" parent="."]
mesh = SubResource("Floor_mesh")

[node name="Torch" type="OmniLight3D" parent="."]
transform = Transform3D(1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 3, 0)
omni_range = 12.0

[node name="Camera" type="Camera3D" parent="."]
transform = Transform3D(1, 0, 0, 0, 0.707107, 0.707107, 0, -0.707107, 0.707107, 0, 7, 7)
TSCN
git add -A
git -c user.name=eval -c user.email=eval@example.com commit -q --amend -m "Example game"
