Added: `shot -Expect monitor:<name>=<number>` (`=option` with `-Options`) fails with `shot-expect-unmet` when a Performance monitor of the game reads another number as a picture is taken, so a flag the game never read no longer passes for a result (#482).
`bench -Sweep` warns (`sweep.flagCheck`) when no `-Expect <subject>=sweep` shows that the game read the swept flag, and
`-Expect monitor:<name>=sweep` now takes any values: numbers as they are, words such as `quality=low,medium,high` as their
place in the list. The skills' sweep recipes use it, and `shot-options-alike` names an unread flag as the likely cause.
