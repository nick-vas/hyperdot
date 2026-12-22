Fixed: `playtest` no longer passes with an empty report when none of the events could be counted (another version, names that are not in the
  schema): it fails with `no-playtest-events` and the most common reason. `playtest.warnings` says how many events were left out (#475).
