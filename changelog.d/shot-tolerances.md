Added: `shot -Baseline` counts every pixel at full resolution by how far it moved (`compare.bands`), so a single wrong
pixel shows, which the quarter-size `changedPercent` misses. `shot-tolerances.json` in the baseline folder gives each
picture, rendering method or device its own allowance per band, with a required reason; with it, a picture no rule
covers may have no pixel 3 or more off, a picture over its allowance fails with `shot-changed` naming the band and the
reason, `compare.tolerance` shows the headroom, and rules that match no baseline picture are reported as stale.
`renderer` gains `method` and `device` from Godot's renderer line. See docs/shot-tolerances.md (#393).
