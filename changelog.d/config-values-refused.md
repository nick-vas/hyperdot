Fixed: values in `textsize.json`, `layout.json`, `juice.json` and `architecture.json` that switched a check off without a word are now `invalid-arguments`, naming the file and the setting (#530): a size or time that is not a number (`"minPx": "nine"`), empty `checks`, `feedback` or `resolutions`, and an unknown setting in `architecture.json` (`rule` for `rules`) or `juice.json`.
Also refused: `checks` that leave nothing to check (`small-control` without `minControlDp` or a touch profile), a check name in the wrong case, a
part of a `layout.json` profile that is neither `touch` nor four insets, and a `simulation` entry that names no folder. A size of
0 still turns its limit off. Keys that start with `$` (`"$comment"`) are comments in these files, as in `data.json`. A `simulation` entry
may start with `./`, and one that matches no script is a warning. `status` and `doctor` no longer stop on a `juice.json` the juice runner
cannot use: they warn and answer in full (`look.juiceProblem`).
