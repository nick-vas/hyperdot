<!-- hyperdot milestones -->
# Milestones

Production, as playable builds 2 to 6 weeks apart. Each section is `## M<n> <name> - yyyy-mm-dd` (each number once; the date the build is
playable), its content as `- <kind>: <count>` lines with the kinds of the GDD's Content table, and one `Test:` line: what a
person or a bot plays end to end to call it done (a `playthrough.json` checkpoint, a level played through, a playtest).
Together the milestones build every "must" count of the Content table; `plan` checks the spacing, the Test lines and the
counts (production.milestones), `plan -Do size` says what fits, and `plan -Do milestones` makes a task per line.
Remove the first line of this file to keep a format of your own: then only its existence is checked.

## M1 First playable chapter - yyyy-mm-dd

- levels: 0

Test:
