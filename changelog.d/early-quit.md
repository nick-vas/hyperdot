Fixed: a game that quits by itself with exit code 0 before `-Frames` no longer passes unnoticed (#532): `smoke` fails and names the frame, and
  `export -Run` warns (`exports[].run.warning`, `warnings[]`) when the build ends almost at once. A game that ends on purpose, such as a bot's run,
  prints `[Run] quit by design` before it quits. `juice` and `playthrough` are unchanged.
