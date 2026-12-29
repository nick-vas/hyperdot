Changed: `test -PlantBugs` also takes out whole statements and swaps `true` and `false`, and works on several copies of the game at once.
They count within the number you give, so the same code gets other bugs than before. It uses half the processor's cores, at most 4; `HYPERDOT_PLANT_JOBS=1` keeps it to one copy, for tests that cannot run beside themselves.
