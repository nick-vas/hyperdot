Fixed: Plan gates that say the tests passed no longer hold because a runner exists. `tests` (`beta.tests`) needs a passing full run
  on the game as it is now, and `runner:<name>` (`production.playthrough`) that runner's newest run passing on it; an open gate's
  `detail` says why and what to run. New: the check `tests-setup` (a test framework is set up), which `slice.tests` and
  `jam.tests` use in new plans, and `"minCoverage"` on a `tests` gate. `test` records its coverage in the run history, and `plan`
  starts the next phase's clock when an automatic gate closes a phase. In an existing plan these gates open until the suite
  passes once on this machine; set `tests-setup` on `slice.tests` for the old meaning (#483).
