Changed: `clip` says what its footage is: `clip.json` has the renderer that drew it, the recording's own size and how long it is black or frozen, with a
  warning for a renderer other than the project's, a black start, and a clip that is mostly black or still; the weekly brief's clips comment repeats them.
  `-Resolution` keeps the picture's shape (bars, not a stretch), only pixel art is scaled with nearest neighbour, `-Skip` (`Marketing-Skip:` in a commit)
  starts past a fade-in, and `-Renderer project` records with the project's renderer on Linux (#474).
