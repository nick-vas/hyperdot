Fixed: Untested work no longer passes for tested. The Stop hook now takes a run for the files it started on, so an edit made
  while the tests ran is caught; counts a run as full only when every detected runner ran (`-Runners gut` no longer does);
  gates every project in the folder and the C# code of its solution beside it; treats any verifier verdict but PASS or SHOW as not passed; and blocks once per session
  when it cannot compare the game in time (`HYPERDOT_STOP_GATE_SECONDS`) instead of letting the turn end without a word. A
  runner whose tests were all skipped fails, `failureDelta.newlySkipped` names tests that stopped running, and `status` calls a
  feature `testedAndPassing` only after a passing full run on the game as it is now, with `notPassingBecause` and
  `lastFullTest` saying why not. After updating, the first turn with changes since the last run asks for one full test run, as older history lines do not
  say whether a run was full (#484, #485).
