# Prototypes for design 09

Only our own code; no add-on is copied here. Tried on Linux with Godot 4.8 and PowerShell 7.6. Not tried on Windows or macOS.

- `Test-AddonSmoke.ps1`: goes to `ci/godot/tools/`. It downloads each pinned add-on, imports it in an empty project and runs
  its load script. **It runs other people's code with your rights.** Set `GODOT_BIN`, then
  `pwsh ci/godot/tools/Test-AddonSmoke.ps1 -Id sound-manager,yard -Json`. Without `-Id` it runs all four pins (about 30 s).
- `addons-smoke.json`: the pins. It goes to `ci/godot/`. Each needs its row in `docs/addons.md` first (design 09), or a `"why"`.
- `addon-smoke/`: the load scripts. They go to `tests/addon-smoke/`.
- `licences.patch`: `doctor` names add-on code without a licence file, also outside `addons/`. For `git apply` in the kit,
  after `../12-content-and-world/kit-fixes.patch`. Its cases are in `tests/Test-Addons.ps1` and `tests/Test-AssetManifest.ps1`.

Not in here: the tool's self-test, and load scripts for GLoot, Sky3D, SG Physics 2D and the C# add-ons.
