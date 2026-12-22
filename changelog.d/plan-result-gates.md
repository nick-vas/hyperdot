Changed: `plan`'s `tests` gates are done only when the newest full test run passed on the current files, with an optional `"minCoverage"`, and `runner:<name>`
  only when that runner passed in its last run and no later run failed before its runners (a build error); both used to be done as soon as the runner was set up. An open gate says why. The new check
  `test-framework` keeps the old meaning for `slice.tests` and `jam.tests`; older plans keep their place and get a warning. A passing `test` or `export -Run` that closes a
  phase's last gate starts the next phase in `plan.json` (`plan` does it for an older plan whose newest run covers the game), a met `tests` gate warns of failing tests in quarantine, and trimming the run history keeps the runs the gates read (#483).
