Added: `test` suggests `-FixedFps` with the game's own tick rate when a gdUnit4 run took over 10 s and its tests wait for
  frames on the wall clock (`fixedFpsHint` in the JSON); the result does not change (#583).
