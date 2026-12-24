Fixed: `deck`, `playtest` and `clip` deleted or replaced files they had not made in a `-Results` or `-Output` folder that holds other files. They now
  replace only what an earlier run wrote and stop with `unsafe-results-dir` on anything else in `textsize/`, `layout/` or `heatmaps/`, on a
  `playtest.json` or `playtest.md` that is no report, and on a video, log or `clip.json` that `clip` did not make. `clip` and `audio -Mix` record in a
  folder of their own, so an `.avi` beside the results is left alone, and an `export` retried after a crash keeps a folder that has its file's name.
  A `playtest` that stops on a setting keeps the earlier heat maps (#551).
