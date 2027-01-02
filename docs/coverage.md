# Coverage map

What covers each part of the kit: every command, documented error code, lib file, tool, skill, subagent and workflow
job, with the self-tests (`tests/`) and `self-test.yml` steps that exercise it. Made by `pwsh tests/Get-CoverageMap.ps1`
from what the tests say (the commands they run, the codes they check, the files they name) and what their kit runs
reached (`tests/coverage-records.json`, refreshed with `-From <records>`; see the script). Do not edit it by hand: the
`lint` job runs `Get-CoverageMap.ps1 -Check`, which fails when something has no row here. `tests/Get-KitCoverage.ps1`
gives the percentages and the floors CI holds them to.

| Part | Items | Covered |
|---|---|---|
| [Commands](#commands) | 24 | 24 |
| [Error codes](#error-codes) | 103 | 99 |
| [Library files](#library-files) | 54 | 52 |
| [Tools](#tools) | 39 | 39 |
| [Skills](#skills) | 61 | 61 |
| [Subagents](#subagents) | 3 | 3 |
| [Workflow jobs, actions and hooks](#workflow-jobs-actions-and-hooks) | 41 | 38 |

## Commands

The values of `hyperdot.ps1`'s `-Command`, and the self-tests and workflow steps that run them.

| Command | Covered by |
|---|---|
| `test` | `Test-Art.ps1`, `Test-AtmosphereCs.ps1`, `Test-AudioSpaceCs.ps1`, `Test-Balance.ps1`, `Test-BuildSize.ps1`, `Test-CommandFlags.ps1`, `Test-DotnetTempDir.ps1`, `Test-EditCheck.ps1` and 60 more |
| `build` | `Test-BuildSize.ps1`, `Test-CrashRetry.ps1`, `Test-ErrorCodes.ps1`, `Test-ResultsDir.ps1`, `Test-ResultsLock.ps1`, `Test-StopRun.ps1` |
| `export` | `Test-BuildSize.ps1`, `Test-CrashRetry.ps1`, `Test-ErrorCodes.ps1`, `Test-ExportGut.ps1`, `Test-ExportRun.ps1`, `Test-GameVersion.ps1`, `Test-GpuValidation.ps1`, `Test-ShaderBaker.ps1` and 2 more |
| `setup` | `Test-AddonSmokeTool.ps1`, `Test-Atmosphere.ps1`, `Test-AudioSpace.ps1`, `Test-BenchmarkIsolation.ps1`, `Test-DownloadFailed.ps1`, `Test-DriftBenchmark.ps1`, `Test-DriftChains.ps1`, `Test-EngineClaims.ps1` and 23 more |
| `detect` | `Test-CommandFlags.ps1`, `Test-Detect.ps1`, `Test-ErrorCodes.ps1`, `Test-ExportGut.ps1`, `Test-ExportRun.ps1`, `Test-FixedFps.ps1`, `Test-Localization.ps1`, `Test-OldState.ps1` and 7 more |
| `doctor` | `Test-Addons.ps1`, `Test-Art.ps1`, `Test-AssetManifest.ps1`, `Test-Audio.ps1`, `Test-Context.ps1`, `Test-DoctorFixture.ps1`, `Test-ErrorCodes.ps1`, `Test-EvalGraders.ps1` and 16 more |
| `init` | `Test-DesignCheck.ps1`, `Test-DesignGate.ps1`, `Test-ErrorCodes.ps1`, `Test-ErrorKeys.ps1`, `Test-InitializeGame.ps1`, `Test-OldState.ps1`, `Test-Plan.ps1`, `Test-PlantedBugs.ps1` and 7 more |
| `plan` | `Test-Brief.ps1`, `Test-Calendar.ps1`, `Test-CommandFlags.ps1`, `Test-DesignCheck.ps1`, `Test-DesignCheckTrial.ps1`, `Test-ErrorCodes.ps1`, `Test-Plan.ps1`, `Test-PlanGates.ps1` and 4 more |
| `bench` | `Test-BenchAllocations.ps1`, `Test-BenchHotspots.ps1`, `Test-BenchRendering.ps1`, `Test-BenchScene.ps1`, `Test-BenchSubjects.ps1`, `Test-BenchSweep.ps1`, `Test-ErrorCodes.ps1`, `Test-Foliage.ps1` and 8 more |
| `shot` | `Test-Atmosphere.ps1`, `Test-BenchSubjects.ps1`, `Test-BenchSweep.ps1`, `Test-Capture.ps1`, `Test-ColorVision.ps1`, `Test-ErrorCodes.ps1`, `Test-Foliage.ps1`, `Test-GpuValidation.ps1` and 14 more |
| `status` | `Test-Art.ps1`, `Test-AssetManifest.ps1`, `Test-Calendar.ps1`, `Test-CommandFlags.ps1`, `Test-DesignCheck.ps1`, `Test-DesignGate.ps1`, `Test-ErrorCodes.ps1`, `Test-ErrorKeys.ps1` and 11 more |
| `audio` | `Test-Audio.ps1`, `Test-ErrorCodes.ps1`, `Test-LateExit.ps1`, `Test-SceneCount.ps1` |
| `soak` | `Test-CommandFlags.ps1`, `Test-Soak.ps1` |
| `credits` | `Test-CrashRetry.ps1`, `Test-Credits.ps1`, `Test-ErrorCodes.ps1`, `Test-LateExit.ps1`, `Test-ResultsLock.ps1` |
| `sfx` | `Test-Sfx.ps1` |
| `playtest` | `Test-Playtest.ps1` |
| `help` | `Test-ErrorCodes.ps1`, `Test-FixedFps.ps1`, `Test-Help.ps1` |
| `deck` | `Test-Deck.ps1` |
| `telemetry` | `Test-Telemetry.ps1` |
| `calendar` | `Test-Calendar.ps1` |
| `brief` | `Test-Brief.ps1`, `Test-ErrorCodes.ps1` |
| `promo` | `Test-Promo.ps1` |
| `clip` | `Test-Clip.ps1`, `Test-ErrorCodes.ps1`, `Test-LateExit.ps1` |
| `palette` | `Test-Art.ps1`, `Test-PaletteFiles.ps1` |

## Error codes

The codes in [`docs/json.md`](json.md#error-codes), and the tests that raise them and check them in the JSON.

| Code | Covered by |
|---|---|
| `build-failed` | `Test-ErrorCodes.ps1`, `Test-PlanGates.ps1`, `Test-StopRun.ps1` |
| `import-failed` | `Test-ErrorCodes.ps1` |
| `engine-errors` | `Test-BenchSweep.ps1`, `Test-Capture.ps1`, `Test-CrashRetry.ps1`, `Test-Deck.ps1`, `Test-ExportGut.ps1`, `Test-ExportRun.ps1`, `Test-Soak.ps1` |
| `tests-failed` | `Test-Deck.ps1`, `Test-ErrorCodes.ps1`, `Test-ErrorKeys.ps1`, `Test-Evidence.ps1`, `Test-Flaky.ps1`, `Test-Flows.ps1`, `Test-Handoffs.ps1`, `Test-Layout.ps1` and 12 more |
| `invalid-quarantine` | `Test-Flaky.ps1` |
| `coverage-below-minimum` | `Test-ErrorCodes.ps1`, `Test-GdCoverage.ps1`, `Test-PlanGates.ps1` |
| `no-coverage` | `Test-ErrorCodes.ps1` |
| `coverage-tool-failed` | `Test-GdCoverage.ps1`, `Test-PlanGates.ps1` |
| `export-failed` | `Test-ErrorCodes.ps1`, `Test-Plan.ps1` |
| `no-presets` | `Test-ErrorCodes.ps1` |
| `preset-not-found` | `Test-ErrorCodes.ps1` |
| `export-run-skipped` | `Test-ExportRun.ps1` |
| `export-no-path` | `Test-CrashRetry.ps1`, `Test-ErrorCodes.ps1` |
| `export-no-keystore` | **none** |
| `export-template-missing` | **none** |
| `unsafe-results-dir` | `Test-Clip.ps1`, `Test-Deck.ps1`, `Test-Playtest.ps1`, `Test-ResultsDir.ps1` |
| `results-busy` | `Test-ResultsLock.ps1`, `Test-StopRun.ps1` |
| `doctor-problems` | `Test-ErrorCodes.ps1`, `Test-Gdd.ps1`, `Test-Steam.ps1`, `Test-Workflow.ps1` |
| `gdmerge-not-found` | `Test-SceneMerge.ps1` |
| `invalid-arguments` | `Test-Audio.ps1`, `Test-BenchAllocations.ps1`, `Test-BenchHotspots.ps1`, `Test-BenchRendering.ps1`, `Test-BenchSubjects.ps1`, `Test-BenchSweep.ps1`, `Test-Brief.ps1`, `Test-BuildSize.ps1` and 35 more |
| `install-needed` | `Test-StopRun.ps1` |
| `plan-busy` | `Test-PlanLock.ps1` |
| `no-plan` | `Test-ErrorCodes.ps1` |
| `invalid-plan` | `Test-ErrorCodes.ps1`, `Test-Plan.ps1`, `Test-ProjectSync.ps1` |
| `unknown-gate` | `Test-ErrorCodes.ps1`, `Test-Plan.ps1` |
| `auto-gate` | `Test-Plan.ps1` |
| `unknown-task` | `Test-DesignCheck.ps1`, `Test-ErrorCodes.ps1`, `Test-Plan.ps1`, `Test-ProjectSync.ps1` |
| `wip-limit` | `Test-ErrorCodes.ps1`, `Test-Plan.ps1` |
| `gate-tasks-open` | `Test-Plan.ps1` |
| `command-timeout` | `Test-Plan.ps1`, `Test-Structure.ps1` |
| `project-credentials` | `Test-ProjectSync.ps1` |
| `project-error` | `Test-ProjectSync.ps1` |
| `project-column-missing` | `Test-ProjectSync.ps1` |
| `invalid-mcp-config` | `Test-ErrorCodes.ps1` |
| `aseprite-not-found` | `Test-ErrorCodes.ps1`, self-test.yml local-windows: MCP config is written |
| `bench-over-budget` | `Test-BenchSweep.ps1`, `Test-Deck.ps1`, `Test-ErrorCodes.ps1`, self-test.yml measure: bench |
| `bench-over-draw-calls` | `Test-BenchHotspots.ps1` |
| `bench-over-load-time` | `Test-BenchHotspots.ps1` |
| `bench-over-allocations` | `Test-BenchAllocations.ps1` |
| `bench-scene-replaced` | `Test-BenchScene.ps1` |
| `bench-size` | `Test-BenchScene.ps1`, `Test-Deck.ps1` |
| `bench-failed` | `Test-ErrorCodes.ps1` |
| `bench-sweep-failed` | `Test-BenchSubjects.ps1`, `Test-BenchSweep.ps1` |
| `bench-subject-missing` | `Test-BenchAllocations.ps1`, `Test-BenchSubjects.ps1`, `Test-BenchSweep.ps1` |
| `shot-failed` | `Test-ErrorCodes.ps1` |
| `shot-flow-failed` | `Test-ShotFlow.ps1` |
| `deck-failed` | `Test-Deck.ps1` |
| `gpu-validation-errors` | `Test-GpuValidation.ps1` |
| `no-gpu-validation` | `Test-GpuValidation.ps1` |
| `soak-failed` | `Test-Soak.ps1` |
| `soak-leak` | `Test-Soak.ps1` |
| `soak-metric-growth` | `Test-Soak.ps1` |
| `soak-unclean-stop` | `Test-Soak.ps1` |
| `web-run-failed` | `Test-Web.ps1` |
| `no-browser` | `Test-ErrorCodes.ps1` |
| `shot-changed` | `Test-ShotChanged.ps1`, `Test-ShotFlow.ps1` |
| `shot-no-baseline` | `Test-ShotChanged.ps1`, `Test-ShotFlow.ps1` |
| `shot-size` | `Test-Deck.ps1`, `Test-ShotChanged.ps1`, `Test-ShotSize.ps1` |
| `shot-expect-unmet` | `Test-ShotOptions.ps1` |
| `shot-text` | `Test-TextFonts.ps1`, self-test.yml measure: shot -Locale -Pseudo finds cut-off |
| `shot-off-palette` | `Test-Palette.ps1`, `Test-ShotOptions.ps1` |
| `shot-subject-missing` | `Test-ShotOptions.ps1` |
| `shot-subject-small` | `Test-ShotOptions.ps1` |
| `shot-options-out-of-range` | `Test-ShotOptions.ps1` |
| `shot-options-alike` | `Test-ShotOptions.ps1` |
| `no-palette` | `Test-Palette.ps1`, `Test-PaletteFiles.ps1` |
| `no-display` | `Test-Clip.ps1`, `Test-Deck.ps1`, `Test-ErrorCodes.ps1` |
| `no-ffmpeg` | `Test-ErrorCodes.ps1` |
| `clip-failed` | `Test-Clip.ps1` |
| `audio-failed` | `Test-ErrorCodes.ps1` |
| `audio-silent` | `Test-Audio.ps1` |
| `audio-clipping` | `Test-Audio.ps1` |
| `audio-off-target` | `Test-Audio.ps1` |
| `audio-style` | `Test-Audio.ps1` |
| `no-asset-manifest` | `Test-ErrorCodes.ps1` |
| `credits-invalid` | `Test-Credits.ps1` |
| `credits-not-generated` | `Test-Credits.ps1` |
| `engine-notices-failed` | `Test-Credits.ps1` |
| `no-playtest-sessions` | `Test-Playtest.ps1` |
| `no-playtest-events` | `Test-Playtest.ps1` |
| `invalid-playtest-schema` | `Test-Playtest.ps1` |
| `invalid-playtest-config` | `Test-Playtest.ps1` |
| `shallow-checkout` | `Test-GameVersion.ps1` |
| `unknown-godot-version` | **none** |
| `download-failed` | `Test-DownloadFailed.ps1` |
| `checksum-mismatch` | **none** |
| `install-busy` | `Test-InstallLock.ps1` |
| `export-busy` | `Test-GameVersion.ps1` |
| `calendar-unavailable` | `Test-Calendar.ps1`, `Test-Telemetry.ps1` |
| `promo-no-git` | `Test-Promo.ps1` |
| `promo-no-workflow` | `Test-Promo.ps1` |
| `promo-no-repository` | `Test-Promo.ps1` |
| `promo-no-token` | `Test-Promo.ps1` |
| `promo-settings` | `Test-Promo.ps1` |
| `promo-tag-exists` | `Test-Promo.ps1` |
| `promo-api` | `Test-Promo.ps1` |
| `brief-missing` | `Test-Brief.ps1` |
| `brief-exists` | `Test-Brief.ps1` |
| `invalid-answer` | `Test-Brief.ps1` |
| `brief-incomplete` | `Test-Brief.ps1` |
| `gdd-exists` | `Test-Brief.ps1` |
| `unexpected-error` | `Test-ErrorCodes.ps1`, `Test-Steam.ps1` |
| `failed` | `Test-ErrorCodes.ps1`, `Test-GameVersion.ps1`, `Test-OldGodotBin.ps1` |

## Library files

`ci/godot/lib/*.ps1`: the tests whose kit runs enter its functions (recorded) or that load it themselves; "Reached" counts the functions some recorded kit run entered (a test that calls them in-process, such as `Test-Data.ps1`, is not recorded). The tests entering most of them come first.

| File | Reached | Covered by |
|---|---|---|
| `Addons.ps1` | 11/22 | `Test-Addons.ps1`, `Test-Steam.ps1`, `Test-SelectJobs.ps1`, `Test-Gdd.ps1`, `Test-Plan.ps1`, `Test-Workflow.ps1`, `Test-AssetManifest.ps1`, `Test-Audio.ps1` and 7 more |
| `Architecture.ps1` | 4/30 | `Test-ArchitectureFixtures.ps1`, `Test-Detect.ps1`, `Test-EngineClaims.ps1`, `Test-Structure.ps1`, `Test-ResultsDir.ps1` |
| `Art.ps1` | 0/47 | `Test-Art.ps1`, `Test-Atmosphere.ps1`, `Test-Look.ps1`, `Test-PostProcessing.ps1` |
| `Assets.ps1` | 12/16 | `Test-Addons.ps1`, `Test-Plan.ps1`, `Test-Art.ps1`, `Test-Atmosphere.ps1`, `Test-Look.ps1`, `Test-Palette.ps1`, `Test-PlanGates.ps1`, `Test-Sfx.ps1` and 14 more |
| `Audio.ps1` | 9/24 | `Test-Localization.ps1`, `Test-SelectJobs.ps1`, `Test-Audio.ps1`, `Test-ErrorCodes.ps1`, `Test-AssetManifest.ps1`, `Test-Addons.ps1`, `Test-Clip.ps1`, `Test-Context.ps1` and 9 more |
| `Brief.ps1` | 16/18 | `Test-Brief.ps1` |
| `BuildSize.ps1` | 4/4 | `Test-BuildSize.ps1`, `Test-SelectJobs.ps1`, `Test-ErrorCodes.ps1` |
| `Calendar.ps1` | 22/22 | `Test-Calendar.ps1`, `Test-Promo.ps1`, `Test-CoverageRecording.ps1` |
| `Clip.ps1` | 3/7 | `Test-Clip.ps1`, `Test-Promo.ps1` |
| `Common.ps1` | 55/111 | `Test-ErrorKeys.ps1`, `Test-Flaky.ps1`, `Test-Deck.ps1`, `Test-BenchSweep.ps1`, `Test-GpuValidation.ps1`, `Test-Localization.ps1`, `Test-Plan.ps1`, `Test-Flows.ps1` and 87 more |
| `Content.ps1` | 0/8 | `Test-Plan.ps1`, `Test-PlanGates.ps1` |
| `Context.ps1` | 10/12 | `Test-Context.ps1`, `Test-Help.ps1`, `Test-ReadmeLists.ps1`, `Test-DoctorFixture.ps1`, `Test-Gdd.ps1`, `Test-Plan.ps1`, `Test-Workflow.ps1`, `Test-Addons.ps1` and 8 more |
| `Credits.ps1` | 6/10 | `Test-Credits.ps1`, `Test-ErrorCodes.ps1` |
| `Data.ps1` | 0/24 | `Test-Data.ps1`, `Test-FailureProblems.ps1` |
| `Deck.ps1` | 3/6 | `Test-Deck.ps1` |
| `DesignCheck.ps1` | 0/21 | `Test-DesignCheck.ps1` |
| `DesignGate.ps1` | 0/25 | `Test-DesignGate.ps1` |
| `Detect.ps1` | 11/21 | `Test-Addons.ps1`, `Test-BuildSize.ps1`, `Test-DoctorFixture.ps1`, `Test-Plan.ps1`, `Test-Steam.ps1`, `Test-BenchmarkRepin.ps1`, `Test-CrashRetry.ps1`, `Test-Detect.ps1` and 54 more |
| `Doctor.ps1` | 13/30 | `Test-DoctorFixture.ps1`, `Test-Addons.ps1`, `Test-RepoHygiene.ps1`, `Test-Steam.ps1`, `Test-EngineClaims.ps1`, `Test-SelectJobs.ps1`, `Test-AssetManifest.ps1`, `Test-Audio.ps1` and 9 more |
| `GdCoverage.ps1` | 0/5 | `Test-GdCoverage.ps1` |
| `GdStatements.ps1` | 0/1 | `Test-GdCoverage.ps1`, `Test-PlantedBugs.ps1` |
| `Help.ps1` | 9/11 | `Test-Help.ps1`, `Test-ReadmeLists.ps1`, `Test-ErrorCodes.ps1` |
| `Init.ps1` | 13/22 | `Test-Promo.ps1`, `Test-KitPaths.ps1`, `Test-SceneMerge.ps1`, `Test-UpdatePins.ps1`, `Test-Plan.ps1`, `Test-ErrorCodes.ps1`, `Test-OldState.ps1` |
| `Juice.ps1` | 2/9 | `Test-JuiceLog.ps1`, `Test-Gdd.ps1`, `Test-Plan.ps1`, `Test-AssetManifest.ps1`, `Test-ErrorKeys.ps1`, `Test-Flaky.ps1`, `Test-Handoffs.ps1`, `Test-Workflow.ps1` |
| `Layout.ps1` | 3/3 | `Test-Layout.ps1`, `Test-Deck.ps1` |
| `Localization.ps1` | 19/22 | `Test-Localization.ps1`, `Test-Data.ps1`, `Test-Detect.ps1`, `Test-FailureProblems.ps1`, `Test-Addons.ps1`, `Test-AssetManifest.ps1`, `Test-Audio.ps1`, `Test-BenchHotspots.ps1` and 35 more |
| `Measure.ps1` | 12/34 | `Test-GpuValidation.ps1`, `Test-PerformanceSkill.ps1`, `Test-SelectJobs.ps1`, `Test-ShotFlow.ps1`, `Test-ShotSize.ps1`, `Test-BenchSweep.ps1`, `Test-Deck.ps1`, `Test-ErrorCodes.ps1` and 45 more |
| `Palette.ps1` | 3/19 | `Test-Palette.ps1`, `Test-Art.ps1`, `Test-Atmosphere.ps1`, `Test-Look.ps1`, `Test-Plan.ps1`, `Test-PlanGates.ps1`, `Test-ShotFlow.ps1`, `Test-ShotOverlays.ps1` and 7 more |
| `Placement.ps1` | 2/2 | `Test-Placement.ps1` |
| `Plan.ps1` | 37/53 | `Test-Plan.ps1`, `Test-Calendar.ps1`, `Test-Promo.ps1`, `Test-Art.ps1`, `Test-PlanGates.ps1`, `Test-Sfx.ps1`, `Test-ProjectSync.ps1`, `Test-ErrorCodes.ps1` and 6 more |
| `PlantedBugs.ps1` | 0/24 | `Test-GdCoverage.ps1`, `Test-PlantedBugs.ps1` |
| `Platforms.ps1` | 1/1 | `Test-Platforms.ps1`, `Test-Addons.ps1`, `Test-AssetManifest.ps1`, `Test-Audio.ps1`, `Test-Context.ps1`, `Test-DoctorFixture.ps1`, `Test-ErrorCodes.ps1`, `Test-Flaky.ps1` and 7 more |
| `Playtest.ps1` | 8/15 | `Test-Playtest.ps1` |
| `Playthrough.ps1` | 3/3 | `Test-Playthrough.ps1` |
| `Promo.ps1` | 27/27 | `Test-Promo.ps1` |
| `Report.ps1` | 29/40 | `Test-ErrorKeys.ps1`, `Test-Flaky.ps1`, `Test-Flows.ps1`, `Test-Localization.ps1`, `Test-Plan.ps1`, `Test-Telemetry.ps1`, `Test-Calendar.ps1`, `Test-ArchitectureFixtures.ps1` and 36 more |
| `Runners.ps1` | 7/20 | `Test-DotnetTempDir.ps1`, `Test-Flaky.ps1`, `Test-Flows.ps1`, `Test-StaleTres.ps1`, `Test-CoverageTool.ps1`, `Test-CrashRetry.ps1`, `Test-Detect.ps1`, `Test-FailureProblems.ps1` and 15 more |
| `Setup.ps1` | 11/29 | `Test-DownloadFailed.ps1`, `Test-BenchSweep.ps1`, `Test-Flows.ps1`, `Test-InstallLock.ps1`, `Test-Art.ps1`, `Test-Detect.ps1`, `Test-Dock.ps1`, `Test-ExportGut.ps1` and 44 more |
| `Sfx.ps1` | 5/6 | `Test-SelectJobs.ps1`, `Test-Sfx.ps1` |
| `ShotCompare.ps1` | 0/15 | `Test-ShotChanged.ps1` |
| `SimRules.ps1` | 0/7 | `Test-SimulationRules.ps1` |
| `Soak.ps1` | 5/15 | `Test-Soak.ps1` |
| `SoundStyle.ps1` | 0/8 | **none** |
| `SoundUsage.ps1` | 0/6 | **none** |
| `Status.ps1` | 18/26 | `Test-Gdd.ps1`, `Test-Plan.ps1`, `Test-Brief.ps1`, `Test-ArchitectureFixtures.ps1`, `Test-Art.ps1`, `Test-Data.ps1`, `Test-DesignGate.ps1`, `Test-Evidence.ps1` and 19 more |
| `Steam.ps1` | 9/10 | `Test-Steam.ps1`, `Test-Addons.ps1`, `Test-AssetManifest.ps1`, `Test-Audio.ps1`, `Test-Context.ps1`, `Test-DoctorFixture.ps1`, `Test-ErrorCodes.ps1`, `Test-Flaky.ps1` and 6 more |
| `Store.ps1` | 8/12 | `Test-Store.ps1`, `Test-Addons.ps1`, `Test-AssetManifest.ps1`, `Test-Audio.ps1`, `Test-Context.ps1`, `Test-DoctorFixture.ps1`, `Test-ErrorCodes.ps1`, `Test-Flaky.ps1` and 6 more |
| `Structure.ps1` | 0/11 | `Test-Structure.ps1` |
| `Telemetry.ps1` | 11/11 | `Test-Telemetry.ps1` |
| `TextSize.ps1` | 3/5 | `Test-TextSize.ps1`, `Test-Layout.ps1`, `Test-Deck.ps1` |
| `Version.ps1` | 3/15 | `Test-GameVersion.ps1`, `Test-KitPaths.ps1` |
| `Web.ps1` | 3/3 | `Test-SelectJobs.ps1`, `Test-Web.ps1`, `Test-ErrorCodes.ps1` |
| `Workflow.ps1` | 3/3 | `Test-Workflow.ps1`, `Test-Art.ps1`, `Test-Plan.ps1`, `Test-Gdd.ps1` |
| `WorkingTree.ps1` | 0/18 | `Test-DesignGate.ps1`, `Test-DoctorFixture.ps1`, `Test-Evidence.ps1`, `Test-FailureDelta.ps1`, `Test-GdCoverage.ps1`, `Test-Plan.ps1`, `Test-PlanGates.ps1`, `Test-PlantedBugs.ps1` and 4 more |

## Tools

`ci/godot/tools/`: the tests that name the tool, or whose kit runs entered a function that starts it.

| Tool | Covered by |
|---|---|
| `bench.gd` | `Test-BenchHotspots.ps1`, `Test-BenchSweep.ps1`, `Test-Deck.ps1`, `Test-ErrorCodes.ps1`, `Test-GpuValidation.ps1`, `Test-SelectJobs.ps1` |
| `cover.gd` | `Test-GdCoverage.ps1` |
| `editcheck_names.gd` | `Test-EditCheck.ps1`, `Test-StrictWarnings.ps1` |
| `editcheck.gd` | `Test-EditCheck.ps1`, `Test-StrictWarnings.ps1` |
| `flow_player.gd` | Test-Capture.ps1 (through shot.gd), Test-ColorVision.ps1 (through shot.gd), Test-Deck.ps1 (through flows.gd), Test-Deck.ps1 (through shot.gd), Test-ErrorCodes.ps1 (through flows.gd), Test-ErrorCodes.ps1 (through shot.gd), Test-ErrorKeys.ps1 (through flows.gd), Test-Flaky.ps1 (through flows.gd) and 14 more |
| `flows.gd` | `Test-Deck.ps1`, `Test-ErrorCodes.ps1`, `Test-ErrorKeys.ps1`, `Test-Flaky.ps1`, `Test-Flows.ps1`, `Test-Layout.ps1`, `Test-Localization.ps1`, `Test-MonoAudio.ps1` and 6 more |
| `glyphs.gd` | `Test-Localization.ps1` |
| `Heatmap.cs` | `Test-Playtest.ps1` |
| `Initialize-HyperdotGame.ps1` | `Test-Context.ps1`, `Test-DoctorFixture.ps1`, `Test-InitializeGame.ps1`, `Test-UpdatePins.ps1` |
| `Invoke-AddonSmoke.ps1` | `Test-AddonSmokeTool.ps1` |
| `Invoke-Canary.ps1` | `Test-UpdatePins.ps1` |
| `KitJob.cs` | `Test-StopRun.ps1` |
| `layout.gd` | `Test-Deck.ps1`, `Test-Layout.ps1` |
| `meshes.gd` | `Test-Art.ps1` |
| `mix.gd` | `Test-Audio.ps1`, `Test-ErrorCodes.ps1` |
| `names.gd` | `Test-EditCheck.ps1`, `Test-PerformanceSkill.ps1`, `Test-PostProcessing.ps1`, `Test-StrictWarnings.ps1` |
| `New-BannedSymbols.ps1` | `Test-SimulationRules.ps1` |
| `notices.gd` | `Test-Credits.ps1`, `Test-ErrorCodes.ps1` |
| `Palette.cs` | `Test-Palette.ps1`, `Test-PaletteFiles.ps1` |
| `placement.gd` | `Test-Placement.ps1`, `Test-Rigging.ps1` |
| `Publish-PrComment.ps1` | `Test-PrComment.ps1`, self-test.yml csharp (through godot.yml test), self-test.yml explicit-runners (through godot.yml test), self-test.yml zero-config (through godot.yml test) |
| `Publish-Release.ps1` | self-test.yml csharp (through godot.yml release) |
| `run_marker.gd` | `Test-LateExit.ps1`, `Test-StrictWarnings.ps1` |
| `run.gd` | `Test-Balance.ps1`, `Test-Clip.ps1`, `Test-Deck.ps1`, `Test-ErrorCodes.ps1`, `Test-ErrorKeys.ps1`, `Test-Flaky.ps1`, `Test-Flows.ps1`, `Test-Layout.ps1` and 9 more |
| `Sfxr.cs` | `Test-Sfx.ps1` |
| `shot.gd` | `Test-Capture.ps1`, `Test-ColorVision.ps1`, `Test-Deck.ps1`, `Test-ErrorCodes.ps1`, `Test-GpuValidation.ps1`, `Test-Palette.ps1`, `Test-ShotChanged.ps1`, `Test-StrictWarnings.ps1` |
| `stage.gd` | Test-Audio.ps1 (through mix.gd), Test-BenchHotspots.ps1 (through bench.gd), Test-BenchSweep.ps1 (through bench.gd), Test-Capture.ps1 (through shot.gd), Test-ColorVision.ps1 (through shot.gd), Test-Deck.ps1 (through bench.gd), Test-Deck.ps1 (through shot.gd), Test-ErrorCodes.ps1 (through bench.gd) and 8 more |
| `stand_in.gd` | Test-Deck.ps1 (through validate.gd), Test-ErrorCodes.ps1 (through validate.gd), Test-ErrorKeys.ps1 (through validate.gd), Test-Flaky.ps1 (through validate.gd), Test-Flows.ps1 (through validate.gd), Test-Layout.ps1 (through validate.gd), Test-Localization.ps1 (through glyphs.gd), Test-Localization.ps1 (through validate.gd) and 8 more |
| `styles.gd` | `Test-Art.ps1` |
| `Test-Skills.ps1` | `Test-SkillFixtures.ps1`, `Test-UpdatePins.ps1`, self-test.yml lint |
| `text_fonts.gd` | `Test-TextFonts.ps1` |
| `textsize.gd` | `Test-Deck.ps1`, `Test-TextSize.ps1` |
| `Update-AddonStatus.ps1` | `Test-Addons.ps1` |
| `Update-Changelog.ps1` | `Test-Changelog.ps1`, `Test-ReleasePr.ps1` |
| `Update-GodotNames.ps1` | `Test-GodotNames.ps1` |
| `Update-Versions.ps1` | `Test-DoctorFixture.ps1`, `Test-UpdatePins.ps1`, `Test-WorkflowLint.ps1` |
| `validate_logger.gd` | Test-Deck.ps1 (through validate.gd), Test-ErrorCodes.ps1 (through validate.gd), Test-ErrorKeys.ps1 (through validate.gd), Test-Flaky.ps1 (through validate.gd), Test-Flows.ps1 (through validate.gd), Test-Layout.ps1 (through validate.gd), Test-Localization.ps1 (through glyphs.gd), Test-Localization.ps1 (through validate.gd) and 8 more |
| `validate.gd` | `Test-Deck.ps1`, `Test-ErrorCodes.ps1`, `Test-ErrorKeys.ps1`, `Test-Flaky.ps1`, `Test-Flows.ps1`, `Test-Layout.ps1`, `Test-Localization.ps1`, `Test-MonoAudio.ps1` and 7 more |
| `web-smoke.mjs` | `Test-ErrorCodes.ps1` |

## Skills

`.agents/skills/`: every skill is checked by the skill validator and needs an entry in `docs/help.md`; other tests listed run something the skill quotes.

| Skill | Covered by |
|---|---|
| `algorithms` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `animation` | `Test-EngineClaims.ps1`, `Test-Help.ps1`, `Test-Rigging.ps1`, `Test-Skills.ps1` |
| `anti-cheat` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `asset-pipeline` | `Test-Geometry.ps1`, `Test-Help.ps1`, `Test-Skills.ps1` |
| `automation-hooks` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `calendar` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `camera` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `console-cert` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `debug-tools` | `Test-Capture.ps1`, `Test-Help.ps1`, `Test-Skills.ps1` |
| `determinism` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `game` | `Test-Help.ps1`, `Test-Plan.ps1`, `Test-Skills.ps1` |
| `game-ai` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `game-audio` | `Test-AudioSpace.ps1`, `Test-Help.ps1`, `Test-Skills.ps1` |
| `game-data` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `game-design` | `Test-Data.ps1`, `Test-Help.ps1`, `Test-Skills.ps1` |
| `game-juice` | `Test-Help.ps1`, `Test-Rigging.ps1`, `Test-Skills.ps1` |
| `game-plan` | `Test-Context.ps1`, `Test-Help.ps1`, `Test-Plan.ps1`, `Test-Skills.ps1` |
| `game-playtest` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `game-telemetry` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `godot-addons` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `godot-diagnose` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `godot-editor-bridge` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `godot-export-release` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `godot-pitfalls` | `Test-EngineClaims.ps1`, `Test-Help.ps1`, `Test-Skills.ps1` |
| `godot-shaders-vfx` | `Test-SkillShaders.ps1`, `Test-Foliage.ps1`, `Test-Help.ps1`, `Test-Physics.ps1`, `Test-PostProcessing.ps1`, `Test-Skills.ps1`, `Test-Water.ps1` |
| `godot-test-loop` | `Test-Help.ps1`, `Test-Skills.ps1`, `Test-UpdatePins.ps1` |
| `input` | `Test-EngineClaims.ps1`, `Test-Help.ps1`, `Test-Skills.ps1` |
| `kit` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `kit-review` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `legal` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `lighting` | `Test-Atmosphere.ps1`, `Test-Help.ps1`, `Test-Skills.ps1` |
| `listen` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `llm` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `localization` | `Test-EngineClaims.ps1`, `Test-Help.ps1`, `Test-Skills.ps1` |
| `look` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `materials` | `Test-Help.ps1`, `Test-MaterialRecipes.ps1`, `Test-Skills.ps1` |
| `math` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `mobile-web` | `Test-EngineClaims.ps1`, `Test-Help.ps1`, `Test-Skills.ps1` |
| `modding` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `multiplayer` | `Test-EngineClaims.ps1`, `Test-Help.ps1`, `Test-Skills.ps1` |
| `narrative` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `new-game` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `patterns` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `performance` | `Test-Help.ps1`, `Test-PerformanceSkill.ps1`, `Test-Skills.ps1` |
| `physics` | `Test-Help.ps1`, `Test-Physics.ps1`, `Test-Skills.ps1` |
| `procgen` | `Test-Foliage.ps1`, `Test-Help.ps1`, `Test-Skills.ps1` |
| `progression` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `release-readiness` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `requests` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `retro` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `saves` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `servers` | `Test-Help.ps1`, `Test-Skills.ps1`, `Test-Soak.ps1` |
| `steam` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `store-page` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `typography` | `Test-Help.ps1`, `Test-Skills.ps1`, `Test-Typography.ps1` |
| `ui-accessibility` | `Test-EngineClaims.ps1`, `Test-Help.ps1`, `Test-Skills.ps1` |
| `ui-flows` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `verify-before-done` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `weekly-review` | `Test-Help.ps1`, `Test-Skills.ps1` |
| `world` | `Test-Help.ps1`, `Test-Skills.ps1`, `Test-World.ps1` |
| `xr` | `Test-Help.ps1`, `Test-Skills.ps1`, `Test-Xr.ps1` |

## Subagents

`agents/`: the Claude Code plugin's subagents.

| Subagent | Covered by |
|---|---|
| `godot-architect` | `Test-Handoffs.ps1`, `Test-Help.ps1` |
| `godot-design-reviewer` | `Test-DesignCheck.ps1`, `Test-DesignCheckTrial.ps1`, `Test-Help.ps1` |
| `godot-verifier` | `Test-Context.ps1`, `Test-Handoffs.ps1`, `Test-Help.ps1`, `Test-Plan.ps1`, `Test-ReadmeLists.ps1`, `Test-SelectJobs.ps1`, `Test-StopGate.ps1`, `Test-Structure.ps1` and 1 more |

## Workflow jobs, actions and hooks

A job of `self-test.yml` is a test itself (it lists what it runs); another workflow's job is covered by the self-test jobs that call it and the tests of the scripts it runs.

| Job | Covered by |
|---|---|
| canary.yml/try | `Test-UpdatePins.ps1`; weekly against new releases; `Test-UpdatePins.ps1` checks its exit checks and pairing; `Test-WorkflowLint.ps1` checks that it has no write permission or token |
| canary.yml/propose | `Test-EngineClaims.ps1`, `Test-VersionMentions.ps1`; opens the pull request and the issues with the write token, from the patch `try` made; `Test-WorkflowLint.ps1` checks that it runs no upstream code; the rest needs the real repository |
| evals.yml/evals | `Test-ClaudeAuth.ps1`; runs `claude plugin eval`, which costs money; started by hand |
| godot.yml/test | `Test-PrComment.ps1`, self-test.yml csharp, self-test.yml explicit-runners, self-test.yml zero-config |
| godot.yml/export | self-test.yml csharp, self-test.yml explicit-runners, self-test.yml zero-config |
| godot.yml/release | self-test.yml csharp |
| pages.yml/build | `Test-SelectJobs.ps1`, `Test-Site.ps1` |
| pages.yml/deploy | **none**; publishes the site the build job made and `Test-Site.ps1` checked; runs on main only |
| project-sync.yml/live | `Test-ProjectSync.ps1`; runs `Test-ProjectSync.ps1 -Live` against GitHub on a private project; needs the `HYPERDOT_PROJECT_TOKEN` secret |
| promo.yml/promo | **none** |
| promo.yml/clips | **none** |
| release-pr.yml/propose | `Test-ReleasePr.ps1`, `Test-SelectJobs.ps1`, `Test-WorkflowLint.ps1` |
| release.yml/release | `Test-ReleaseNotes.ps1`, `Test-ReleasePr.ps1`, `Test-SelectJobs.ps1`, `Test-WorkflowLint.ps1` |
| self-test.yml/lint | itself (on every pull request, push to main and nightly run); runs `Test-Addons.ps1`, `Test-ArchitectureFixtures.ps1`, `Test-AssetManifest.ps1`, `Test-BenchmarkRepin.ps1`, `Test-Brief.ps1`, `Test-Calendar.ps1`, `Test-Changelog.ps1`, `Test-ClaudeAuth.ps1`, `Test-CommandFlags.ps1`, `Test-Context.ps1`, `Test-CoverageMap.ps1`, `Test-CoverageRecording.ps1`, `Test-CoverageTool.ps1`, `Test-CrashRetry.ps1`, `Test-Data.ps1`, `Test-DesignCheck.ps1`, `Test-DesignCheckTrial.ps1`, `Test-DesignGate.ps1`, `Test-Detect.ps1`, `Test-DocLinks.ps1`, `Test-DoctorFixture.ps1`, `Test-DotnetTempDir.ps1`, `Test-DownloadFailed.ps1`, `Test-EngineClaims.ps1`, `Test-EvalGraders.ps1`, `Test-FailureDelta.ps1`, `Test-FailureProblems.ps1`, `Test-FixedFps.ps1`, `Test-GameDevBench.ps1`, `Test-GameVersion.ps1`, `Test-Gdd.ps1`, `Test-Handoffs.ps1`, `Test-Help.ps1`, `Test-HyperdotLabel.ps1`, `Test-InitializeGame.ps1`, `Test-InstallAddon.ps1`, `Test-InstallLock.ps1`, `Test-JobTimes.ps1`, `Test-JuiceLog.ps1`, `Test-KitDotnet.ps1`, `Test-KitPaths.ps1`, `Test-LibNames.ps1`, `Test-OldGodotBin.ps1`, `Test-OldState.ps1`, `Test-PlanLock.ps1`, `Test-Platforms.ps1`, `Test-Playtest.ps1`, `Test-PowerShellPatterns.ps1`, `Test-PrComment.ps1`, `Test-ProcessTimeout.ps1`, `Test-ProjectSync.ps1`, `Test-Promo.ps1`, `Test-ReadmeLists.ps1`, `Test-ReleaseNotes.ps1`, `Test-ReleasePr.ps1`, `Test-RepoHygiene.ps1`, `Test-ResultsLock.ps1`, `Test-ReviewPairs.ps1`, `Test-SceneCount.ps1`, `Test-SceneMerge.ps1`, `Test-SelectJobs.ps1`, `Test-Sfx.ps1`, `Test-Site.ps1`, `Test-SkillFixtures.ps1`, `Test-Steam.ps1`, `Test-StopGate.ps1`, `Test-StopRun.ps1`, `Test-Store.ps1`, `Test-Structure.ps1`, `Test-Telemetry.ps1`, `Test-TestDuration.ps1`, `Test-TestsNotRun.ps1`, `Test-TokenBenchmark.ps1`, `Test-UpdatePins.ps1`, `Test-VersionMentions.ps1`, `Test-Workflow.ps1`, `Test-WorkflowLint.ps1`, `Test-Skills.ps1`, 2 step(s) of its own |
| self-test.yml/plan | itself (on every pull request, push to main and nightly run); runs `Test-Plan.ps1` |
| self-test.yml/zero-config | itself (on a pull request when the files it exercises change; always on pushes to main and in the nightly run) |
| self-test.yml/csharp | itself (on a pull request when the files it exercises change; always on pushes to main and in the nightly run) |
| self-test.yml/explicit-runners | itself (on a pull request when the files it exercises change; always on pushes to main and in the nightly run) |
| self-test.yml/init | itself (on a pull request when the files it exercises change; always on pushes to main and in the nightly run); runs `Test-AddonSmokeTool.ps1`, `Test-AtmosphereCs.ps1`, `Test-AudioSpaceCs.ps1`, `Test-Balance.ps1`, `Test-EngineClaims.ps1`, `Test-ErrorKeys.ps1`, `Test-Evidence.ps1`, `Test-Flaky.ps1`, `Test-FoliageCs.ps1`, `Test-FootIKCs.ps1`, `Test-GdCoverage.ps1`, `Test-GeometryCs.ps1`, `Test-GodotNames.ps1`, `Test-KitInCSharpGame.ps1`, `Test-Localization.ps1`, `Test-NetSim.ps1`, `Test-PhysicsCs.ps1`, `Test-Placement.ps1`, `Test-PlanarReflectionCs.ps1`, `Test-PlanGates.ps1`, `Test-PlaytestTracker.ps1`, `Test-PostProcessingCs.ps1`, `Test-ReportPins.ps1`, `Test-ResultsDir.ps1`, `Test-Rigging.ps1`, `Test-SimulationRules.ps1`, `Test-SkillShaders.ps1`, `Test-StopRun.ps1`, `Test-SyncTest.ps1`, `Test-Typography.ps1`, `Test-WaterCs.ps1`, `Test-WorldCs.ps1`, `Test-Xr.ps1`, 5 step(s) of its own |
| self-test.yml/measure | itself (on a pull request when the files it exercises change; always on pushes to main and in the nightly run); runs `Test-Art.ps1`, `Test-Atmosphere.ps1`, `Test-Audio.ps1`, `Test-AudioSpace.ps1`, `Test-BenchAllocations.ps1`, `Test-BenchHotspots.ps1`, `Test-BenchRendering.ps1`, `Test-BenchScene.ps1`, `Test-BenchSubjects.ps1`, `Test-BenchSweep.ps1`, `Test-Capture.ps1`, `Test-Clip.ps1`, `Test-ColorVision.ps1`, `Test-Credits.ps1`, `Test-Deck.ps1`, `Test-EditCheck.ps1`, `Test-ErrorCodes.ps1`, `Test-Flows.ps1`, `Test-Foliage.ps1`, `Test-Geometry.ps1`, `Test-KitPaths.ps1`, `Test-LateExit.ps1`, `Test-Layout.ps1`, `Test-LightingGI.ps1`, `Test-Look.ps1`, `Test-MaterialRecipes.ps1`, `Test-MonoAudio.ps1`, `Test-OrphanNodes.ps1`, `Test-Palette.ps1`, `Test-PaletteFiles.ps1`, `Test-PerformanceSkill.ps1`, `Test-Physics.ps1`, `Test-Playthrough.ps1`, `Test-PostProcessing.ps1`, `Test-Shadows.ps1`, `Test-ShotChanged.ps1`, `Test-ShotFlow.ps1`, `Test-ShotLateExit.ps1`, `Test-ShotOptions.ps1`, `Test-ShotOverlays.ps1`, `Test-ShotScene.ps1`, `Test-ShotSize.ps1`, `Test-Soak.ps1`, `Test-StaleTres.ps1`, `Test-StrictWarnings.ps1`, `Test-TextFonts.ps1`, `Test-TextSize.ps1`, `Test-UnseenScreens.ps1`, `Test-ValidateOldGodot.ps1`, `Test-Water.ps1`, `Test-World.ps1`, 4 step(s) of its own |
| self-test.yml/game-benchmark | itself (on a pull request when the files it exercises change; always on pushes to main and in the nightly run); runs `Test-BenchmarkIsolation.ps1`, `Test-DriftBenchmark.ps1`, `Test-DriftChains.ps1`, `Test-GameBenchmark.ps1`, `Test-GameProgramme.ps1`, `Test-ProfileComparison.ps1`, 1 step(s) of its own |
| self-test.yml/changes | itself (on every pull request, push to main and nightly run) |
| self-test.yml/game-programme | itself (on a pull request when the files it exercises change; always on pushes to main and in the nightly run); runs `Test-GameProgramme.ps1`, 1 step(s) of its own |
| self-test.yml/field-test | itself (on a pull request when the files it exercises change; always on pushes to main and in the nightly run); runs `Test-FieldTest.ps1`, `Test-PlantedBugs.ps1`, 1 step(s) of its own |
| self-test.yml/web | itself (on a pull request when the files it exercises change; always on pushes to main and in the nightly run); runs `Test-BuildSize.ps1`, `Test-ExportGut.ps1`, `Test-ExportRun.ps1`, `Test-GpuValidation.ps1`, `Test-ShaderBaker.ps1`, `Test-Web.ps1` |
| self-test.yml/action | itself (on a pull request when the files it exercises change; always on pushes to main and in the nightly run) |
| self-test.yml/local-windows | itself (on a pull request when the files it exercises change; always on pushes to main and in the nightly run); runs `Test-CrashRetry.ps1`, `Test-OldGodotBin.ps1`, `Test-ProcessTimeout.ps1`, `Test-StopRun.ps1`, 7 step(s) of its own |
| self-test.yml/local-macos | itself (in the nightly run and when started by hand); runs `Test-Flows.ps1`, 2 step(s) of its own |
| self-test.yml/coverage | itself (on every pull request, push to main and nightly run) |
| token-benchmark.yml/plan | `Test-BenchmarkIsolation.ps1`, `Test-FieldTest.ps1`, `Test-GameBenchmark.ps1`, `Test-GameProgramme.ps1`, `Test-ProfileComparison.ps1`, `Test-TokenBenchmark.ps1`; plans the matrix for the benchmark job; started by hand |
| token-benchmark.yml/benchmark | `Test-BenchmarkIsolation.ps1`, `Test-ClaudeAuth.ps1`, `Test-FieldTest.ps1`, `Test-GameBenchmark.ps1`, `Test-GameProgramme.ps1`, `Test-ProfileComparison.ps1`, `Test-SelectJobs.ps1`, `Test-TokenBenchmark.ps1` and 1 more; each real run costs money; `-DryRun` is what the self-test runs |
| token-benchmark.yml/gamedevbench | `Test-ClaudeAuth.ps1`, `Test-GameDevBench.ps1`; each real run costs money; started by hand, and it proves its setup with a stand-in model first |
| token-benchmark.yml/design-check | `Test-ClaudeAuth.ps1`, `Test-DesignCheckTrial.ps1`; each real run costs money; started by hand; `Test-DesignCheckTrial.ps1` runs the trial with a stand-in model |
| token-benchmark.yml/drift | `Test-ClaudeAuth.ps1`, `Test-DriftBenchmark.ps1`, `Test-SelectJobs.ps1`, `Test-TokenBenchmark.ps1`, `Test-WorkflowLint.ps1`; each real run costs money; `Test-DriftBenchmark.ps1` runs its script with a stand-in; started by hand |
| token-benchmark.yml/calibrate | `Test-ClaudeAuth.ps1`, `Test-GameBenchmark.ps1`, `Test-ReviewPairs.ps1` |
| actions/apt | self-test.yml init, self-test.yml lint, self-test.yml measure, self-test.yml web |
| actions/godot | self-test.yml action, self-test.yml csharp (through godot.yml), self-test.yml explicit-runners (through godot.yml), self-test.yml zero-config (through godot.yml) |
| hooks/edit-check.ps1 | `Test-EditCheck.ps1`, `Test-SelectJobs.ps1` |
| hooks/project-sync.ps1 | `Test-ProjectSync.ps1` |
| hooks/stop-gate.ps1 | `Test-DesignGate.ps1`, `Test-Evidence.ps1`, `Test-ProfileComparison.ps1`, `Test-SelectJobs.ps1`, `Test-StopGate.ps1`, `Test-StopRun.ps1`, `Test-Workflow.ps1`, self-test.yml init: Agent efficiency |
| hooks/stop-run.ps1 | `Test-StopRun.ps1` |

## Gaps

- Code `export-no-keystore`
- Code `export-template-missing`
- Code `unknown-godot-version`
- Code `checksum-mismatch`
- File `SoundStyle.ps1`
- File `SoundUsage.ps1`
- Job `pages.yml/deploy`: publishes the site the build job made and `Test-Site.ps1` checked; runs on main only
- Job `promo.yml/promo`
- Job `promo.yml/clips`
