# Look fixture: style guide

## Palette

| Group | Role | Colour |
|---|---|---|
| UI | Background | #333340 |
| World a | Sun | #FFF4E0 |

## Grading

| Group | Setting | Allowed | Why |
|---|---|---|---|
| default | Environment.tonemap_mode | one of filmic, aces | one tonemapper |
| default | Environment.tonemap_exposure | 0.9 to 1.1 | one exposure |
| default | Environment.glow_enabled | on | |
| World a | DirectionalLight3D.light_color | group World a | the sun comes from the ramp |
| default | Shader:grade.vignette | 0.5 to 0.7 | |
| default | CanvasModulate.color | #FFFFFF | |
| default | Sprite2D.self_modulate | #FFFFFF | |
