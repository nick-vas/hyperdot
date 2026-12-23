#!/usr/bin/env pwsh
# Self-test of `export -Run`'s answer about builds it did not launch (#473), on a copy of examples/gdscript with a Windows
# and a Linux preset: a build only another system can run is export-run-skipped, with the export itself done; both together
# pass, with a warning that names the one not launched; a build that fails when launched says launched false; one that quits at the start
# passes with a warning, unless it says it does so by design (#532); without -Run nothing is said. Needs Godot (GODOT_BIN, or the kit installs it) and its export templates, on Linux or Windows.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$failed = 0
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $script:failed++ }
}
$work = Join-Path ([System.IO.Path]::GetTempPath()) "export-run-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
$game = Join-Path $work 'game'
function Invoke-Export([string[]]$Arguments) {
    $out = & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') export -Json -Quiet -Project $game -Output (Join-Path $work 'out') -Results (Join-Path $work 'results') @Arguments 2>$null
    return ($out | Out-String | ConvertFrom-Json)
}
function Get-Code($Result) { return $(if ($Result.ok) { 'ok' } else { $Result.error.code }) }
try {
    New-Item -ItemType Directory $work | Out-Null
    Copy-Item -Recurse (Join-Path $root 'examples/gdscript') $game
    foreach ($folder in '.godot', 'addons') { if (Test-Path -LiteralPath (Join-Path $game $folder)) { Remove-Item -LiteralPath (Join-Path $game $folder) -Recurse -Force } }
    $preset = { param([int]$Index, [string]$Name, [string]$Platform, [string]$File)
        "[preset.$Index]`n`nname=`"$Name`"`nplatform=`"$Platform`"`nrunnable=true`ncustom_features=`"`"`nexport_filter=`"all_resources`"`ninclude_filter=`"`"`nexclude_filter=`"test/*, addons/gut/*`"`nexport_path=`"../build/$File`"`n`n[preset.$Index.options]`n`nbinary_format/embed_pck=false`nbinary_format/architecture=`"x86_64`"`n`n" }
    Set-Content -LiteralPath (Join-Path $game 'export_presets.cfg') ((& $preset 0 'Windows' 'Windows Desktop' 'game.exe') + (& $preset 1 'Linux' 'Linux' 'game.x86_64') +
        "[preset.2]`n`nname=`"Mac`"`nplatform=`"macOS`"`nrunnable=true`nexport_filter=`"all_resources`"`ninclude_filter=`"`"`nexclude_filter=`"test/*, addons/gut/*`"`nexport_path=`"../build/game.zip`"`n`n[preset.2.options]`n`napplication/bundle_identifier=`"org.example.game`"`ncodesign/codesign=0`nnotarization/notarization=0`nbinary_format/architecture=`"universal`"`n")
    # A universal macOS build wants the ETC2 textures imported.
    $projectFile = Join-Path $game 'project.godot'
    $project = Get-Content -LiteralPath $projectFile -Raw
    $etc = 'textures/vram_compression/import_etc2_astc=true'
    Set-Content -LiteralPath $projectFile -Value $(if ($project -match '(?m)^\[rendering\]') { $project.Replace('[rendering]', "[rendering]`n`n$etc") } else { "$project`n[rendering]`n`n$etc" })
    $own = if ($IsWindows) { 'Windows' } else { 'Linux' }
    $other = if ($IsWindows) { 'Linux' } else { 'Windows' }

    $r = Invoke-Export @('-Preset', $other, '-Run')
    $entry = @($r.exports)[0]
    Assert-True ((Get-Code $r) -eq 'export-run-skipped' -and $r.error.message -match "'$other'") "-Run of a $other build here: $(Get-Code $r)"
    Assert-True ($entry.run.launched -eq $false -and $entry.run.reason -match "starts only on ${other}: run export -Run there" -and (Test-Path -LiteralPath $entry.file)) "the build is there, and says why it was not launched: $($entry.run | ConvertTo-Json -Compress -Depth 4)"
    $r = Invoke-Export @('-Preset', 'Mac', '-Run')
    Assert-True ((Get-Code $r) -eq 'export-run-skipped' -and $r.error.message -match 'launches no macOS builds') "-Run of a macOS build: $(Get-Code $r) $($r.error.message)"
    $r = Invoke-Export @('-Preset', "$other,$own", '-Run')
    $runs = @{}; foreach ($e in @($r.exports)) { $runs[$e.preset] = $e.run }
    Assert-True ($r.ok -and $runs[$own].launched -and $null -eq $runs[$own].reason -and -not $runs[$other].launched) "both: passes, $own launched and $other not ($(Get-Code $r))"
    Assert-True (@($r.warnings).Count -eq 1 -and $r.warnings[0] -match "'$other'" -and $r.warnings[0] -notmatch "'$own'") "the warning names the one not launched: $($r.warnings)"
    $line = Get-Content -LiteralPath (Join-Path $game '.godot/hyperdot-history.jsonl') | Select-Object -Last 1 | ConvertFrom-Json
    Assert-True ($line.run -and (@($line.launched) -join ',') -eq $own) 'the history names the one launched'
    $r = Invoke-Export @('-Preset', $other)
    Assert-True ($r.ok -and -not @($r.exports)[0].PSObject.Properties['run'] -and -not $r.PSObject.Properties['warnings']) 'without -Run: no run field, no warning'
    # The action (and the reusable workflow, one preset a job) asks for a launch only of what its runner can launch: an
    # Android or macOS job must still export, or no release is published. Its step runs here with a stand-in for the kit.
    $outputs = Join-Path $work 'outputs.txt'
    $env:GITHUB_OUTPUT = $outputs
    try { & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') detect -GitHubOutput -Project $game *> $null } finally { $env:GITHUB_OUTPUT = $null }
    $launchable = (@(Get-Content -LiteralPath $outputs | Where-Object { $_ -like 'launchable-presets=*' })[0]) -replace '^launchable-presets=', ''
    Assert-True ($launchable -eq "[`"$own`"]") "detect says what this machine can launch: $launchable"
    $action = Get-Content -LiteralPath (Join-Path $root '.github/actions/godot/action.yml') -Raw
    $step = [regex]::Match($action, '(?s)RUN_EXPORTS: .*?\n      run: \|\r?\n(?<body>.*?)\r?\n\r?\n    # Only a complete install')
    Assert-True $step.Success 'the action has its run step'
    $script = Join-Path $work 'step.ps1'
    Set-Content -LiteralPath $script -Value $step.Groups['body'].Value
    $stub = Join-Path $work 'stub.ps1'
    Set-Content -LiteralPath $stub -Value 'param($Command, $Project, $GodotVersion, $Results, $Output, $Preset, [switch]$Run, [switch]$GitHubOutput) Write-Host "stub run=$Run"; exit 0'
    $saved = @{}
    $values = @{ GITHUB_OUTPUT = $outputs; RUNNER_TEMP = $work; RUNNER_OS = 'X'; NAME = 'g'; COMMAND = 'export'; CLI = $stub; RUN_EXPORTS = 'true'; PRESETS = '["Windows","Linux","Mac"]'; LAUNCHABLE = $launchable; PRESET = '' }
    foreach ($key in $values.Keys) { $saved[$key] = [Environment]::GetEnvironmentVariable($key); [Environment]::SetEnvironmentVariable($key, $values[$key]) }
    try {
        foreach ($case in @(@{ Preset = $own; Run = $true }, @{ Preset = 'Mac'; Run = $false }, @{ Preset = $other; Run = $false }, @{ Preset = ''; Run = $true })) {
            $env:PRESET = $case.Preset
            $said = (& pwsh -NoProfile -NonInteractive -File $script 2>&1 | Out-String).Trim()
            Assert-True ($LASTEXITCODE -eq 0 -and $said -match "stub run=$($case.Run)" -and ($said -match '::warning::run-exports') -eq (-not $case.Run)) "the action with preset '$($case.Preset)': $said"
        }
    } finally { foreach ($key in $saved.Keys) { [Environment]::SetEnvironmentVariable($key, $saved[$key]) } }
    # A build that quits by itself at the start is a warning, unless it says that it ends on purpose; one that plays all its
    # frames has none, however few or many they are (#532). Only the build quits: the export itself runs the editor.
    $mainFile = Join-Path $game 'main.gd'
    $main = Get-Content -LiteralPath $mainFile -Raw
    # 5 divides the 2 s of sleep evenly and 600 does not; 120 is the default.
    foreach ($frames in '1', '5', '120', '600') {
        $r = Invoke-Export @('-Preset', $own, '-Run', '-Frames', $frames)
        Assert-True ($r.ok -and @($r.exports)[0].run.launched -and $null -eq @($r.exports)[0].run.warning -and -not $r.PSObject.Properties['warnings']) "a build that plays its $frames frames: no warning ($(Get-Code $r), $(@($r.exports)[0].run | ConvertTo-Json -Depth 4 -Compress))"
    }
    Set-Content -LiteralPath $mainFile -Value "$main`nfunc _enter_tree() -> void:`n`tif OS.has_feature(`"template`"): get_tree().quit()"
    $r = Invoke-Export @('-Preset', "$other,$own", '-Run')
    $runs = @{}; foreach ($e in @($r.exports)) { $runs[$e.preset] = $e.run }
    Assert-True ($r.ok -and $runs[$own].launched -and $runs[$own].warning -match "'$own' build quit by itself" -and $null -eq $runs[$other].warning) "a build that quits at the start: $(Get-Code $r), $($runs[$own] | ConvertTo-Json -Depth 4 -Compress)"
    $told = @($r.PSObject.Properties['warnings'] ? $r.warnings : @())
    Assert-True ($told.Count -eq 2 -and $told -contains $runs[$own].warning) "both warnings are named, the early quit and the build not launched: $($told -join ' | ')"
    Set-Content -LiteralPath $mainFile -Value "$main`nfunc _enter_tree() -> void:`n`tif OS.has_feature(`"template`"):`n`t`tprint(`"[Run] quit by design`")`n`t`tget_tree().quit()"
    $r = Invoke-Export @('-Preset', $own, '-Run')
    Assert-True ($r.ok -and $null -eq @($r.exports)[0].run.warning -and -not $r.PSObject.Properties['warnings']) "a build that says it quits by design: no warning ($(Get-Code $r))"
    Set-Content -LiteralPath $mainFile -Value $main
    # A build that prints an engine error when it is launched.
    Add-Content -LiteralPath (Join-Path $game 'main.gd') -Value "`nfunc _notification(what: int) -> void:`n`tif what == NOTIFICATION_READY and OS.has_feature(`"template`"): push_error(`"broken in the build`")"
    $r = Invoke-Export @('-Preset', $own, '-Run')
    Assert-True ((Get-Code $r) -eq 'engine-errors' -and @($r.exports)[0].run.launched -eq $false) "a build that fails when launched: $(Get-Code $r), launched $(@($r.exports)[0].run.launched)"
} finally {
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
}
if ($failed) { throw "$failed export -Run check(s) failed" }
Write-Host 'export -Run self-test passed'
# Some kit runs failed on purpose; GitHub's pwsh wrapper would exit with the last one's code.
exit 0
