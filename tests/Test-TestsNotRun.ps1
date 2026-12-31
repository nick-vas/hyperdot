#!/usr/bin/env pwsh
# Self-test of the dotnet runner's guard against tests that were found but never ran: gdUnit4Net exits 0 with no
# results when its in-Godot rebuild fails or times out, and that must fail the run, not pass it. Synthetic TRX files,
# shaped like the adapter's (gdUnit4.test.adapter 3.0.0); runs without Godot or .NET.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
foreach ($lib in 'Common', 'Report', 'Runners', 'Setup') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
$failures = @()
$dir = Join-Path ([System.IO.Path]::GetTempPath()) "notrun-$PID"
New-Item -ItemType Directory -Force -Path $dir | Out-Null

function New-Trx([string]$Name, [string[]]$Outcomes, [string]$StdOut) {
    $results = @(for ($i = 0; $i -lt $Outcomes.Count; $i++) {
        "<UnitTestResult testName=`"Suite.Case$i`" outcome=`"$($Outcomes[$i])`" />"
    })
    $path = Join-Path $dir $Name
    Set-Content -LiteralPath $path -Encoding utf8 -Value @"
<?xml version="1.0" encoding="utf-8"?>
<TestRun xmlns="http://microsoft.com/schemas/VisualStudio/TeamTest/2010">
  <Results>$($results -join '')</Results>
  <ResultSummary outcome="Completed"><Output><StdOut>$([System.Security.SecurityElement]::Escape($StdOut))</StdOut></Output></ResultSummary>
</TestRun>
"@
    return $path
}
function Read-One([string]$Path) { $totals = New-TestTotals; Read-Trx $Path $totals; return $totals }

$found = "Discover:  TestSuite Example.Tests.ControlsTest with 8 TestCases found.`nDiscover tests done, 2 TestSuites and total 3 Tests found."
# A build that cannot write its dll because a game still has it open is named, with the process when MSBuild says.
$lockLines = @('Build FAILED.', '  C:\g\Game.csproj : error MSB3027: Could not copy "obj\Debug\net8.0\Game.dll" to "bin\Debug\net8.0\Game.dll". Exceeded retry count of 10. Failed. The file is locked by: "Game (4321)" [C:\g\Game.csproj]')
$locked = Get-LockedFileProblem $lockLines
if (-not $locked -or $locked -notmatch 'Game\.dll: it is locked by Game \(4321\)') { $failures += "MSB3027 should name the dll and the process: $locked" }
$osLine = 'error MSB3021: Unable to copy file "obj/Game.dll" to "bin/Game.dll". The process cannot access the file ''/g/bin/Game.dll'' because it is being used by another process.'
if ((Get-LockedFileProblem @($osLine)) -notmatch "bin/Game\.dll: '/g/bin/Game\.dll' is being used by another process") { $failures += "MSB3021 should name the file: $(Get-LockedFileProblem @($osLine))" }
if ($null -ne (Get-LockedFileProblem @('error CS1002: ; expected', 'Build FAILED.'))) { $failures += 'an ordinary compile error is not a locked file' }
try {
    # The rebuild failed: three found, none ran, the adapter exited 0. One failure that names the cause.
    $t = Read-One (New-Trx 'failed-build.trx' @() "$found`nCleaning up runner file at x/GdUnit4TestRunnerScene.cs due to compilation failure`nTest execution stopped.")
    if ($t.Failed -ne 1) { $failures += "a rebuild failure should count as one failure, got $($t.Failed)" }
    elseif ($t.Failures[0].Message -notmatch 'found 3 tests but ran 0: .*compilation failure') { $failures += "message should give the counts and the cause: $($t.Failures[0].Message)" }

    # Only some ran (the session died part way): still a failure.
    $t = Read-One (New-Trx 'partial.trx' @('Passed') $found)
    if ($t.Failed -ne 1 -or $t.Passed -ne 1) { $failures += "1 of 3 ran: expected 1 passed and 1 failure, got $($t.Passed) passed, $($t.Failed) failed" }

    # Every found test ran: no extra failure.
    $t = Read-One (New-Trx 'healthy.trx' @('Passed', 'Passed', 'Failed') $found)
    if ($t.Total -ne 3 -or $t.Failed -ne 1) { $failures += "healthy run: expected 3 results and only the real failure, got $($t.Total) and $($t.Failed)" }

    # With -Filter, tests the filter left out are found but never run (a Windows CI run with FullyQualifiedName~RunState
    # matched no gdUnit4 test): not a failure, unless the rebuild names its failure.
    $totals = New-TestTotals; Read-Trx (New-Trx 'filtered.trx' @() "$found`nCompleted tests for assembly: x/Example.dll") $totals $true
    if ($totals.Failed -ne 0) { $failures += "a filter that matches no gdUnit4 test is not a failure, got $($totals.Failed)" }
    $totals = New-TestTotals; Read-Trx (New-Trx 'filtered-broken.trx' @() "$found`nCleaning up runner file at x/GdUnit4TestRunnerScene.cs due to compilation failure") $totals $true
    if ($totals.Failed -ne 1) { $failures += "a filtered run whose rebuild failed still fails, got $($totals.Failed)" }

    # Each way the rebuild names its failure counts for a filtered run too.
    foreach ($line in 'Test project build fails with 2 errors', 'Godot did not complete within 120 s', 'Godot compilation TIMEOUT') {
        $totals = New-TestTotals; Read-Trx (New-Trx 'filtered-named.trx' @() "$found`n$line") $totals $true
        if ($totals.Failed -ne 1) { $failures += "a filtered run whose log says '$line' still fails, got $($totals.Failed)" }
    }

    # What Godot printed during the tests stands in the output behind ':: ', without its indent. An error there fails the run
    # although every test passed, and names the project's file under it.
    $printed = @('Set current working directory to: /home/jane/My Game', '.. ERROR: the editor of the rebuild, not the tests', ':: Godot Engine v4.8.stable.mono', ':: ERROR: planted engine error', ':: at: push_error (core/variant/variant_utility.cpp:1024)', ':: C# backtrace (most recent call first):',
        ':: [0] void Hud.OnHit() (/home/jane/My Game/ui/Hud.cs:12)', ':: ERROR: System.NullReferenceException: Object reference not set to an instance of an object.', ':: at: void Hud.Draw() (res://ui/Hud.cs:30)',
        ':: [0] void Godot.Bridge.ScriptManagerBridge.FrameCallback() (/root/godot/ScriptManagerBridge.cs:82)')
    $t = Read-One (New-Trx 'engine-errors.trx' @('Passed', 'Passed', 'Passed') (@($found) + $printed -join "`n"))
    if ($t.Passed -ne 3 -or $t.Failed -ne 1) { $failures += "engine errors beside 3 passed tests should be one failure, got $($t.Passed) passed, $($t.Failed) failed" }
    elseif ($t.Failures[0].Name -ne 'gdUnit4 (engine errors)' -or $t.Failures[0].Problems -ne 2 -or $t.Failures[0].Message -ne
        "ERROR: planted engine error at res://ui/Hud.cs:12`nERROR: System.NullReferenceException: Object reference not set to an instance of an object. at res://ui/Hud.cs:30") { $failures += "the failure should name both errors and their places: $($t.Failures[0].Name), $($t.Failures[0].Problems): $($t.Failures[0].Message)" }
    # An error a test causes on purpose can be named, and one of Godot's own C# bindings is not the game's.
    $env:HYPERDOT_IGNORE_ERRORS = 'planted engine error|NullReferenceException'
    try { $t = Read-One (Join-Path $dir 'engine-errors.trx') } finally { Remove-Item Env:HYPERDOT_IGNORE_ERRORS }
    if ($t.Failed -ne 0) { $failures += "HYPERDOT_IGNORE_ERRORS should leave out an expected error of a C# test, got $($t.Failed) failed" }
    $t = Read-One (New-Trx 'bindings.trx' @('Passed', 'Passed', 'Passed') "$found`n:: ERROR: System.InvalidOperationException: Handle is not initialized.") 6>$null
    if ($t.Failed -ne 0) { $failures += "an error of Godot's C# bindings should not fail the tests, got $($t.Failed) failed" }

    # Other frameworks' TRX (xUnit, no discovery line) are read as before.
    $t = Read-One (New-Trx 'xunit.trx' @('Passed', 'Passed') "xUnit.net VSTest Adapter v2.8.2`nERROR: a line of a test's own")
    if ($t.Total -ne 2 -or $t.Failed -ne 0) { $failures += "xUnit run: expected 2 passed, got $($t.Total) total, $($t.Failed) failed" }

    # The runner as a whole: exit code 0 and 291 passing core tests do not hide the in-Godot suite that never ran.
    $runner = Join-Path $dir 'runner'
    New-Item -ItemType Directory -Force -Path $runner | Out-Null
    Move-Item (Join-Path $dir 'failed-build.trx') $runner
    Move-Item (Join-Path $dir 'xunit.trx') $runner
    $summary = Write-TestSummary 'dotnet' $runner 0 2>$null
    if ($summary.Ok) { $failures += 'the dotnet runner should fail when found tests never ran, even with exit code 0' }

    # Results below a folder named coverage (a checkout in ~/coverage) are still read: only a coverage folder inside the
    # results counts. A failure's path with spaces (C:\Users\Jane Doe) still gives its file and line.
    $nested = Join-Path $dir 'coverage/My Game/test-results/dotnet'
    New-Item -ItemType Directory -Force -Path $nested | Out-Null
    $trace = 'at Game.Tests.ScoreTest.Hit() in /home/jane/My Game/test/ScoreTest.cs:line 12'
    Set-Content -LiteralPath (Join-Path $nested 'spaces.trx') -Encoding utf8 -Value @"
<?xml version="1.0" encoding="utf-8"?>
<TestRun xmlns="http://microsoft.com/schemas/VisualStudio/TeamTest/2010">
  <Results><UnitTestResult testName="Game.Tests.ScoreTest.Ok" outcome="Passed" /><UnitTestResult testName="Game.Tests.ScoreTest.Hit" outcome="Failed"><Output><ErrorInfo><Message>Expected 2 but was 1</Message><StackTrace>$trace</StackTrace></ErrorInfo></Output></UnitTestResult></Results>
</TestRun>
"@
    $summary = Write-TestSummary 'dotnet' $nested 1 2>$null
    if ($summary.Total -ne 2) { $failures += "results below a parent folder named coverage should be read, got $($summary.Total) results" }
    elseif ("$($summary.Failures[0].File):$($summary.Failures[0].Line)" -ne '/home/jane/My Game/test/ScoreTest.cs:12') {
        $failures += "a stack trace path with spaces should give its file and line, got '$($summary.Failures[0].File):$($summary.Failures[0].Line)'"
    }
    foreach ($trace in 'at A.B() in C:\Users\Jane Doe\game\test\ScoreTest.cs:line 7', 'at A.B() in /home/jane/game/ScoreTest.cs:line 7') {
        $at = Get-FailureLocation $trace
        if (-not $at -or $at.Line -ne 7 -or $at.File -notlike '*ScoreTest.cs') { $failures += "no file and line in: $trace" }
    }

    # An error an autoload prints at startup is outside every file: the project-startup case keeps the "at:" line under it, so
    # the failure names the add-on's file and line. The testing frameworks' own frames still name nothing.
    $startupLog = Join-Path $dir 'validate.log'
    Set-Content -LiteralPath $startupLog -Value @(
        'SCRIPT ERROR: Invalid access to property or key ''scene_file_path'' on a base object of type ''null instance''.',
        '          at: _ready (res://addons/ggt-core/ggt.gd:20)',
        '@@validate begin res://main.tscn', '@@validate end res://main.tscn ok')
    $startup = @(ConvertFrom-ValidateLog $startupLog | Where-Object { $_.Name -eq 'project startup' })
    $location = if ($startup.Count -eq 1) { Get-FailureLocation $startup[0].Failure } else { $null }
    if (-not $location -or $location.File -ne 'addons/ggt-core/ggt.gd' -or $location.Line -ne 20) {
        $failures += "a startup error of an autoload should name its file and line, got '$($startup | ForEach-Object { $_.Failure })'"
    }
    # An export that cannot find its template: the path is read from the log, and the lines under "configuration errors:" join
    # the error's message.
    $exportLog = Join-Path $dir 'export.log'
    Set-Content -LiteralPath $exportLog -Value @('ERROR: Cannot export project with preset "Linux" due to configuration errors:',
        'No export template found at the expected path: /opt/templates/4.7.2.stable/linux_release.x86_64', 'Project export for preset "Linux" failed.')
    if ((Get-MissingExportTemplate $exportLog) -ne '/opt/templates/4.7.2.stable/linux_release.x86_64') { $failures += 'the missing template path should be read from the log' }
    $details = @(Get-GodotErrorDetails @(Get-Content -LiteralPath $exportLog))
    if ($details.Count -lt 1 -or $details[0].Text -notmatch 'configuration errors: No export template found at the expected path: /opt') { $failures += "the error should carry the line under it, got '$($details | ForEach-Object Text)'" }
    # The same message as Godot 4.7.2 prints it: the path on the next line, with a second template under it.
    Set-Content -LiteralPath $exportLog -Value @('ERROR: Cannot export project with preset "Linux/X11" due to configuration errors:',
        'No export template found at the expected path:', 'C:/Users/Jane/AppData/Roaming/Godot/export_templates/4.7.2.stable.mono/linux_debug.x86_64',
        'No export template found at the expected path:', 'C:/Users/Jane/AppData/Roaming/Godot/export_templates/4.7.2.stable.mono/linux_release.x86_64')
    if ((Get-MissingExportTemplate $exportLog) -ne 'C:/Users/Jane/AppData/Roaming/Godot/export_templates/4.7.2.stable.mono/linux_debug.x86_64') { $failures += "a path on the next line should be read, got '$(Get-MissingExportTemplate $exportLog)'" }
    $details = @(Get-GodotErrorDetails @(Get-Content -LiteralPath $exportLog))
    if ($details.Count -lt 1 -or $details[0].Text -notmatch 'configuration errors: No export template found at the expected path: C:/Users') { $failures += "the next line should join the message, got '$($details | ForEach-Object Text)'" }
    # An Android export with no keystore to sign with: which one is read from the log, and the message names the fix.
    Set-Content -LiteralPath $exportLog -Value @('ERROR: Code Signing: Could not find release keystore, unable to export.',
        'ERROR: Project export for preset "Android" failed.')
    if ((Get-MissingExportKeystore $exportLog) -ne 'release') { $failures += "a missing release keystore should be read from the log, got '$(Get-MissingExportKeystore $exportLog)'" }
    $hint = Get-KeystoreHint 'Android' 'release'
    if ($hint -notmatch 'GODOT_ANDROID_KEYSTORE_RELEASE_PATH' -or $hint -notmatch '-DebugBuild') { $failures += "the release keystore hint should name the variables and -DebugBuild, got '$hint'" }
    Set-Content -LiteralPath $exportLog -Value "`e[1;31mERROR:`e[0;91m Code Signing: Could not find debug keystore, unable to export.`e[0m"
    if ((Get-MissingExportKeystore $exportLog) -ne 'debug') { $failures += "a missing debug keystore should be read through colour codes, got '$(Get-MissingExportKeystore $exportLog)'" }
    $hint = Get-KeystoreHint 'Android' 'debug'
    if ($hint -notmatch 'GODOT_ANDROID_KEYSTORE_DEBUG_PATH' -or $hint -match '-DebugBuild') { $failures += "the debug keystore hint should name the debug variables and not offer -DebugBuild, got '$hint'" }
    # Why an export failed (#577), as Godot 4.8.0 logs it: apksigner's words come as a warning, a configuration error as an error.
    $failed = 'ERROR: Project export for preset "Android" failed.'
    foreach ($case in @(
            @('apksigner could not sign it: keystore password was incorrect', @('java.io.IOException: printed by apksigner as it ran', "WARNING: Code Signing: 'apksigner' returned with error #2",
                    '     at: add_message (./editor/export/editor_export_platform.h:274)', 'WARNING: Code Signing: output: ', 'Picked up JAVA_TOOL_OPTIONS: -Dhttps.proxyPort=1',
                    'Failed to load signer "signer #1"', 'java.io.IOException: keystore password was incorrect', "`tat java.base/sun.security.pkcs12.PKCS12KeyStore.engineLoad(PKCS12KeyStore.java:2112)",
                    'Caused by: java.security.UnrecoverableKeyException: failed to decrypt safe contents entry', $failed)),
            @('apksigner could not sign it', @("WARNING: Code Signing: 'apksigner' returned with error #1", 'WARNING: Code Signing: output: ', $failed)),
            @('Cannot export project with preset "Android" due to configuration errors: Unable to find Android SDK build-tools'' apksigner command. Please check in the Android SDK directory',
                @("`e[1;31mERROR:`e[0;91m Cannot export project with preset `"Android`" due to configuration errors:`e[0m", 'Unable to find Android SDK build-tools'' apksigner command.', 'Please check in the Android SDK directory.', '', $failed)),
            @('apksigner could not sign it: keystore password was incorrect', @('SCRIPT ERROR: Parse Error: Identifier "x" not declared in the current scope.', "WARNING: Code Signing: 'apksigner' returned with error #2",
                    'WARNING: Code Signing: output: java.io.IOException: keystore password was incorrect', $failed)),
            @('Cannot export project with preset "Android" due to configuration errors: Unable to find Android SDK package', @('ERROR: Failed loading resource: res://x.png.',
                    'ERROR: Cannot export project with preset "Android" due to configuration errors:', 'Unable to find Android SDK package.', $failed)),
            @('Export: Could not unzip temporary unaligned APK', @('ERROR: Export: Could not unzip temporary unaligned APK.', $failed)),
            @('', @($failed)))) {
        Set-Content -LiteralPath $exportLog -Value $case[1]
        if ("$(Get-ExportFailureReason $exportLog)" -cne $case[0]) { $failures += "the reason of a failed export should be '$($case[0])', got '$(Get-ExportFailureReason $exportLog)'" }
    }
    foreach ($case in @(@('Android', 'false', $true), @('Android', 'true', $false), @('Android', $null, $false), @('Linux', 'false', $false))) {
        $signing = [pscustomobject]@{ Name = 'A'; Platform = $case[0]; Options = $(if ($null -ne $case[1]) { @{ 'package/signed' = $case[1] } } else { @{} }) }
        if (($null -ne (Get-UnsignedAndroidWarning $signing)) -ne $case[2]) { $failures += "a $($case[0]) preset with package/signed '$($case[1])' should $(if ($case[2]) { 'warn' } else { 'not warn' }) that it is unsigned" }
    }
    # An error under an autoload names where it happened.
    $located = @(Get-GodotErrorsLocated @("SCRIPT ERROR: Invalid access to property or key 'x' on a base object of type 'null instance'.", '          at: _ready (res://addons/ggt-core/ggt.gd:20)'))
    if ($located.Count -ne 1 -or $located[0] -notmatch 'at res://addons/ggt-core/ggt\.gd:20$') { $failures += "an error should carry its place, got '$located'" }
    Set-Content -LiteralPath $exportLog -Value 'ERROR: something else'
    if ($null -ne (Get-MissingExportTemplate $exportLog)) { $failures += 'a log without the message should give no template path' }
    if ($null -ne (Get-MissingExportKeystore $exportLog)) { $failures += 'a log without the message should give no keystore' }
    # An export checks its template files before the import and the build: Linux lacking, Windows present, others unchecked.
    $tpl = Join-Path $dir 'templates'
    New-Item -ItemType Directory -Force -Path $tpl | Out-Null
    Set-Content -LiteralPath (Join-Path $tpl 'windows_release_x86_64.exe') 'x'
    Set-Content -LiteralPath (Join-Path $tpl 'windows_debug_x86_64.exe') 'x'
    $winPreset = [pscustomobject]@{ Name = 'W'; Platform = 'Windows Desktop'; Options = @{} }
    $linuxPreset = [pscustomobject]@{ Name = 'L'; Platform = 'Linux'; Options = @{} }
    $webPreset = [pscustomobject]@{ Name = 'Web'; Platform = 'Web'; Options = @{} }
    if (@(Get-MissingExportTemplates $winPreset $tpl).Count -ne 0) { $failures += 'a Windows preset with its two templates present should miss none' }
    $lost = @(Get-MissingExportTemplates $linuxPreset $tpl)
    if ($lost.Count -ne 2 -or (Split-Path -Leaf $lost[0]) -ne 'linux_release.x86_64') { $failures += "a Linux preset with no templates should miss linux_release.x86_64 and linux_debug.x86_64, got '$lost'" }
    if (@(Get-MissingExportTemplates $webPreset $tpl).Count -ne 0) { $failures += 'a platform with uncertain file names is not checked early' }
    # The editor-bridge add-on's port message is noise, not a project error.
    if ('ERROR: [godot-mcp] Failed to start server on 127.0.0.1:6550: Already in use' -notmatch (Get-IgnoredErrorsRegex)) { $failures += 'the godot-mcp port message should be known noise' }
    # A runner that found no test says so in `Reason`, and a normal failing run has none.
    $empty = Join-Path $dir 'empty-results'
    New-Item -ItemType Directory -Force -Path $empty | Out-Null
    $summary = Write-TestSummary 'dotnet' $empty 0 2>$null
    if ($summary.Ok -or $summary.Reason -notmatch 'no test results \(exit code 0\).*static class') { $failures += "a dotnet run with no results should give a reason, got '$($summary.Reason)'" }
    $summary = Write-TestSummary 'gut' $empty 0 2>$null
    if ($summary.Reason -notmatch '^reported no test results' -or $summary.Reason -match 'static') { $failures += "another runner's reason should not blame static classes, got '$($summary.Reason)'" }
    if (Get-FailureLocation 'at: _run (res://addons/gut/gut.gd:100)') { $failures += 'a GUT frame should not be a failure location' }
    $own = Get-FailureLocation "at: _run (res://addons/gut/gut.gd:100)`nat: f (res://game/player.gd:5)"
    if (-not $own -or $own.File -ne 'game/player.gd') { $failures += 'a project frame should win over an add-on frame' }
} finally {
    Remove-Item -Recurse -Force -LiteralPath $dir -ErrorAction SilentlyContinue
}

if ($failures.Count -gt 0) {
    foreach ($failure in $failures) { Write-Host "FAIL: $failure" }
    exit 1
}
Write-Host 'found-but-not-run gdUnit4 tests fail the dotnet runner, a filter that skips them does not; healthy, partial and xUnit runs read as before'
exit 0
