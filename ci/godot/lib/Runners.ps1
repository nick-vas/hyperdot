# The interchangeable test runners. Each writes JUnit or TRX into its own results folder and is then
# summarised the same way (Write-TestSummary).
#
#   dotnet     dotnet test on the solution: xUnit, NUnit, MSTest and any gdUnit4Net suites in it
#   gdunit4    gdUnit4Net only, on the Godot project's csproj; [RequireGodotRuntime] tests run in headless Godot
#   godottest  Chickensoft GoDotTest: the game runs its own suites from a runner scene
#   gut        GUT (GDScript): .gutconfig.json if present, else test_*.gd next to any GutTest script
#   smoke      plays the main scene for N frames and fails on any engine or script error
#   validate   loads every script, scene and resource and instantiates every scene (tools/validate.gd)
#   architecture  a static scan of the scripts for structural problems (lib/Architecture.ps1); warnings unless configured
#   juice      a bot run that checks each gameplay event got its feedback in time (lib/Juice.ps1, juice.json)
#   playthrough  the game's bot plays to the ending; fails unless every milestone line is logged, in order
#              (lib/Playthrough.ps1, playthrough.json)
#   l10n       translation tables: duplicate, untranslated, missing and too long keys; translation remaps and localized
#              sounds against their source, with ffmpeg (lib/Localization.ps1); every character of every translation
#              against the project's fonts, in headless Godot (tools/glyphs.gd)
#   data       data tables against data.json: ids, fields, types, ranges, references (lib/Data.ps1); no Godot needed
#   textsize   text sizes in real pixels on a small screen such as the Steam Deck's (lib/TextSize.ps1, textsize.json)
#   layout     screens on phones, a tablet and an ultrawide: off screen, notch, touch target size (lib/Layout.ps1, layout.json)
#   placement  where levels put AI points, interactables, zip lines and landmarks, against limits read from the game's
#              script constants (lib/Placement.ps1, placement.json, templates/placement_check.gd)
#   art        colours, fonts and the lineup in scenes and resources against docs/STYLE.md; warnings until the art lock
#              (lib/Art.ps1, art.json, docs/art-checks.md)
#
# -Filter means: dotnet/gdunit4 `dotnet test --filter`; godottest suite name; gut test name.

# gdUnit4Net reads GODOT_BIN and the Godot arguments from here; other frameworks ignore the GdUnit4
# section. No TreatNoTestsAsError: with a filter, projects without a match would fail the run, and
# Write-TestSummary already fails runs that report nothing. CompileProcessTimeout: gdUnit4Net rebuilds the project in
# the editor before running, and its 20 s default runs out on a loaded machine or a cold Windows runner; the kit
# then runs no Godot test and only the exit code says so. TempDir, when given, is the test host's TMPDIR (New-DotnetTempDir).
# FixedFps above 0 adds --fixed-fps to the Godot gdUnit4Net starts: each frame is then 1/FixedFps s of game time, run as fast
# as the CPU allows, so a test that waits for physics ticks no longer waits for the wall clock (test -FixedFps).
# ConfigDir, when given, is the test host's XDG_CONFIG_HOME (New-TestEditorConfig).
function New-RunSettings([string]$ResultsDir, [string]$TempDir, [int]$FixedFps = 0, [string]$ConfigDir) {
    $path = Join-Path $ResultsDir 'godot.runsettings'
    $variables = "<GODOT_BIN>$([System.Security.SecurityElement]::Escape($env:GODOT_BIN))</GODOT_BIN>"
    if ($TempDir) { $variables += "`n      <TMPDIR>$([System.Security.SecurityElement]::Escape($TempDir))</TMPDIR>" }
    if ($ConfigDir) { $variables += "`n      <XDG_CONFIG_HOME>$([System.Security.SecurityElement]::Escape($ConfigDir))</XDG_CONFIG_HOME>" }
    Set-Content -LiteralPath $path -Encoding utf8 -Value @"
<?xml version="1.0" encoding="utf-8"?>
<RunSettings>
  <RunConfiguration>
    <MaxCpuCount>1</MaxCpuCount>
    <TestSessionTimeout>1800000</TestSessionTimeout>
    <EnvironmentVariables>
      $variables
    </EnvironmentVariables>
  </RunConfiguration>
  <GdUnit4>
    <Parameters>--headless$(if ($FixedFps -gt 0) { " --fixed-fps $FixedFps" })</Parameters>
    <DisplayName>FullyQualifiedName</DisplayName>
    <CaptureStdOut>true</CaptureStdOut>
    <CompileProcessTimeout>180000</CompileProcessTimeout>
  </GdUnit4>
</RunSettings>
"@
    return $path
}

# gdUnit4Net's adapter talks to the Godot it starts over a pipe with a fixed name, gdunit4-message-pipe. On Linux and
# macOS .NET makes that pipe a socket in the temp folder (TMPDIR/CoreFxPipe_gdunit4-message-pipe), so two test runs that
# share TMPDIR share the socket: the second run's Godot replaces the first's, both adapters reach the second Godot, and
# the first run reports "gdUnit4 found N tests but ran 0" although its tests were fine. Each dotnet test therefore gets a
# temp folder of its own, given to the test host (and through it to Godot) by the run settings. A socket path holds at
# most 103 characters on macOS (107 on Linux), so under a long TMPDIR the folder goes in /tmp. Windows names its pipes
# globally, not in a folder: there it returns nothing and the run keeps the inherited temp folder.
function New-DotnetTempDir {
    if ($IsWindows) { return $null }
    $name = "hd-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
    $dir = Join-Path ([System.IO.Path]::GetTempPath()) $name
    if ("$dir/CoreFxPipe_gdunit4-message-pipe".Length -gt 103) { $dir = Join-Path '/tmp' $name }
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    return $dir
}

# Before it runs a test, gdUnit4Net opens the project in a headless Godot editor for 1000 main-loop iterations
# (`-e --headless --quit-after 1000`), to compile the runner scene it adds. An idle editor sleeps
# interface/editor/timers/low_processor_mode_sleep_usec (6.9 ms) each iteration, so that wait alone is 7 s of every C#
# test run. On Linux, where Godot reads its editor settings from XDG_CONFIG_HOME, the test host gets a config folder of its
# own in the run's temp folder whose settings lower the sleep to 1 ms: the editor's work is the same, the wait about 1 s. Not
# lower: at 0.1 ms, Godot 4.8.0's editor aborted in 12 of 65 rebuilds on one busy machine, at 1 ms in 0 of 25 (#663). The user's
# own editor settings are never read or changed. Returns the folder, or nothing where it does not apply (no temp folder, not
# Linux, no Godot version).
function New-TestEditorConfig([string]$TempDir, [string]$GodotVersion) {
    if (-not $TempDir -or -not $IsLinux -or $GodotVersion -notmatch '^(\d+)\.(\d+)') { return $null }
    $dir = Join-Path $TempDir 'config/godot'
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    Set-Content -LiteralPath (Join-Path $dir "editor_settings-$($Matches[1]).$($Matches[2]).tres") -Encoding utf8 -Value @'
[gd_resource type="EditorSettings" format=3]

[resource]
interface/editor/timers/low_processor_mode_sleep_usec = 1000
'@
    return (Join-Path $TempDir 'config')
}

# Whether a solution holds gdUnit4Net suites and another test project. dotnet test runs a solution's test projects at the same time,
# and gdUnit4Net first builds the game, a build it stops after 30 s whatever CompileProcessTimeout says ("dotnet build timed out after
# 30 seconds", then "found N tests but ran 0"): beside a heavy test project on a slow Windows machine that is too short. -m:1 runs the
# projects one after another.
function Test-GdUnitBesideOthers([string]$Target) {
    if ($Target -notmatch '\.slnx?$') { return $false }
    $tests = @(Find-ProjectFiles -Root (Split-Path $Target) -Filter '*.csproj' | Where-Object { Test-ContainsText @($_) 'Microsoft\.NET\.Test\.Sdk|gdUnit4\.test\.adapter' })
    return $tests.Count -gt 1 -and (Test-ContainsText $tests 'gdUnit4\.test\.adapter')
}

# The exit code of a gdUnit4Net rebuild (the editor step above) that crashed and left its project's tests not run, or 0. Godot's
# headless editor can abort as it quits (exit 134, 'Parameter "singleton" is null' in is_cmdline_mode); gdUnit4Net then runs
# nothing. Each test project writes a .trx, which holds both the rebuild's exit code and the results. 0 too when another project
# of the solution has a failed test: the run is red for a reason of its own, which a repeat could hide.
$script:RunRebuildCrashes = [System.Collections.Generic.List[int]]::new()
function Get-RebuildCrash([string]$ResultsDir) {
    $crash = 0
    foreach ($file in @(Get-ChildItem -LiteralPath $ResultsDir -File -Filter '*.trx' -Recurse)) {
        $text = [System.IO.File]::ReadAllText($file.FullName)
        if ($text -match '<UnitTestResult [^>]*\boutcome="(Failed|Error|Timeout|Aborted)"') { return 0 }
        if ($text -match 'Rebuild Godot Project ends with exit code: (-?\d+)') {
            $code = [int]$Matches[1]
            if ((Test-GodotCrashCode $code) -and -not $text.Contains('<UnitTestResult ')) { $crash = $code }
        }
    }
    return $crash
}

function Invoke-DotnetTest([string]$Target, [string]$ResultsDir, [string]$Filter, [bool]$Coverage, [string]$Prefix, [int]$FixedFps = 0, [string]$GodotVersion) {
    $oneAtATime = Test-GdUnitBesideOthers $Target
    $temp = New-DotnetTempDir
    try {
        $settings = New-RunSettings $ResultsDir $temp $FixedFps (New-TestEditorConfig $temp $GodotVersion)
        $arguments = @('test', $Target, '--settings', $settings, '--results-directory', $ResultsDir,
            '--logger', "trx;LogFilePrefix=$Prefix")
        # The build before it has restored what is on the machine (Restore-InstalledPackages).
        if (Test-NoInstall) { $arguments += '--no-restore' }
        if ($Filter) { $arguments += '--filter', $Filter }
        if ($Coverage) { $arguments += '--collect', 'XPlat Code Coverage' }
        if ($oneAtATime) { $arguments += '-m:1' }
        Start-LogGroup "dotnet test $Target"
        # The output is kept in the results folder: a build that cannot write its dll leaves no test result, and the report names the locked file from it.
        $log = Join-Path $ResultsDir "$Prefix.log"
        $code = Invoke-Logged dotnet $arguments $log
        # A crash of the engine's, not the game's, before any test: run again, up to twice, as the import is (Invoke-GodotRetried).
        for ($retry = 1; $retry -le 2 -and ($crash = Get-RebuildCrash $ResultsDir); $retry++) {
            Write-CiLog "Godot crashed while gdUnit4Net compiled its test scene (exit $crash), so its tests did not run; retry $retry of 2"
            $script:RunRebuildCrashes.Add($crash)
            # The results of the crashed run would count beside the repeat's.
            Get-ChildItem -LiteralPath $ResultsDir -Force | Where-Object { $_.Name -ne '.gdignore' -and $_.FullName -ne $settings } | Remove-Item -Recurse -Force
            $code = Invoke-Logged dotnet $arguments $log
        }
        Stop-LogGroup
        return $code
    } finally {
        if ($temp) { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

# One case per file from tools/validate.gd's markers; errors printed between a file's markers fail it. With $EngineErrors (a list), the
# errors Godot's own C# bindings log (see EngineInternalPattern) do not fail the file that was running: they are added to the list as
# @{ where = <the file, or $null outside every file>; text = <the error line> }, to be reported as warnings. A file fails on its own end marker
# (anything but ok) or on an error of its own printed between its markers.
function ConvertFrom-ValidateLog([string]$LogFile, [string]$Marker = 'validate', [System.Collections.Generic.List[object]]$EngineErrors = $null) {
    $cases = @(); $current = $null; $buffer = @(); $outside = @(); $since = @()
    # The project's own errors among some lines; the engine's are noted in $EngineErrors against $where.
    $select = {
        param([string[]]$Lines, $where)
        if ($null -eq $EngineErrors) { return @(Select-GodotErrors $Lines) }
        $split = Split-GodotErrors $Lines
        foreach ($text in $split.Engine) { $EngineErrors.Add([ordered]@{ where = $where; text = $text.Trim() }) }
        return @($split.Own)
    }
    $lines = @(Get-Content -LiteralPath $LogFile | ForEach-Object { $_ -replace "`e\[[0-9;]*m", '' })
    # Godot 4.5+: validate.gd's logger prints each file's errors on stdout before its end marker ("@@validate error").
    # stderr reaches the log out of order with stdout, so its lines between a file's markers may be another file's: then
    # only the logger's lines are the file's, and stderr counts as outside any file.
    $logged = @($lines | Where-Object { $_.StartsWith("@@$Marker error ") }).Count -gt 0
    foreach ($line in $lines) {
        # What follows the runner's "done" line is the engine shutting down (a crash there is not a verdict on any file).
        if ($line -match "^@@$Marker done\b") { break }
        if ($line -match "^@@$Marker begin (?<path>.+)`$") {
            $current = $Matches.path; $buffer = @(); $since = @()
        } elseif ($current -and $line.StartsWith("@@$Marker end $current ")) {
            # Matched by the known path rather than a regex: paths may contain spaces.
            $status = $line.Substring("@@$Marker end $current ".Length)
            $problems = @(& $select $buffer $current)
            if ($status -ne 'ok') { $problems = @($status) + $problems }
            # One mistake in a script is three lines: that it does not compile, why, and that it did not load. Only the why counts.
            $causes = @($problems | Where-Object { $_ -notmatch '^\s*script does not compile$|Failed to load script' } | Select-Object -Unique)
            $cases += @{ Name = $current; Failure = ($problems -join "`n"); Problems = [math]::Max(1, $causes.Count) }
            $current = $null
        } elseif ($current) {
            $since += $line
            if ($line.StartsWith("@@$Marker error ")) { $buffer += $line.Substring("@@$Marker error ".Length) }
            elseif ($logged) { $outside += $line }
            else { $buffer += $line }
        } else {
            $outside += $line
        }
    }
    # A file whose end marker never came stopped Godot (a crash, OS.crash, a time-out): it fails, with what was printed
    # after its begin marker, rather than being left out.
    if ($current) {
        $crash = @($since | Where-Object { $_ -match 'Program crashed with signal|was still running after' } | ForEach-Object { $_.Trim() })
        $cases += @{ Name = $current; Failure = (@("Godot stopped while checking this file") + $crash + @(& $select $since $current)) -join "`n" }
    }
    # Errors outside any file (before the first: autoloads, project settings; with the logger, all of stderr) belong to the
    # project as a whole, unless a file already reported the same error (stderr can reach the log away from its file's markers).
    $reported = ($cases | ForEach-Object { $_.Failure }) -join "`n"
    $startup = @(& $select $outside $null | Where-Object { -not $reported.Contains(($_ -replace '^\s*(SHADER ERROR|SCRIPT ERROR|ERROR):\s*', '').Trim()) })
    # An error's "at: _ready (res://addons/x/y.gd:20)" line follows it: keep it, so the failure names its file and line.
    $startup = @(foreach ($text in $startup) {
        $text
        $index = [array]::IndexOf($outside, $text)
        if ($index -ge 0 -and $index + 1 -lt $outside.Count -and $outside[$index + 1] -match '^\s*at: ') { $outside[$index + 1].Trim() }
    })
    if ($startup.Count -gt 0) { $cases += @{ Name = 'project startup'; Failure = ($startup -join "`n") } }
    return $cases
}

# What Godot prints at exit about objects nobody freed (4.7.2: `5 ObjectDB instances were leaked at exit`, `1 RID of type "CanvasItem"
# was leaked`, `N resources still in use at exit`): the lines of $Lines that say so, without colour codes. Mono's teardown noise
# ("Leaked unsafe reference") is not one of them.
function Get-ExitLeakLines([string[]]$Lines) {
    return @($Lines | ForEach-Object { ($_ -replace "`e\[[0-9;]*m", '').Trim() } |
        Where-Object { $_ -match '(?i)\bleaked at exit\b|\bRIDs? (?:allocations )?of type .+ (?:was|were) leaked\b|resources? still in use at exit' })
}

# The exit code of a runner that prints `@@<marker> done` when it has judged everything (validate, flows): a crash after that line, with
# every case ok, is the engine's shutdown (Get-ShutdownCrashVerdict) and becomes a warning in $EngineErrors; anything else keeps its failure.
# A leak Godot reports at exit (Get-ExitLeakLines) belongs to no single case: it is always a warning, named with the last case that ran,
# and when the exit code fails the runner it is also part of that failure, so a failed runner never comes without a reason.
function Get-RunnerExitVerdict([int]$Code, [string]$LogFile, [string]$Marker, [object[]]$Cases, $EngineErrors, [string]$What) {
    $lines = @(Get-Content -LiteralPath $LogFile)
    $done = @($lines | Where-Object { $_ -match "^@@$Marker done\b" }).Count -gt 0
    $judgedAll = $done -and @($Cases | Where-Object { $_.Failure }).Count -eq 0
    $verdict = Get-ShutdownCrashVerdict $Code $lines $judgedAll @() $What
    if ($verdict.Warning) {
        Write-CiLog "WARN: $($verdict.Warning)"
        $EngineErrors.Add([ordered]@{ where = $null; text = $verdict.Warning })
    }
    $leaks = @(Get-ExitLeakLines $lines)
    if ($leaks.Count -gt 0) {
        $begun = @($lines | ForEach-Object { if ($_ -match "^@@$Marker begin (?<path>.+)`$") { $Matches.path } })
        $last = if ($begun.Count -gt 0) { $begun[-1] } else { $null }
        $text = "Godot reported a leak at exit$(if ($last) { " (the last $What to run: $last; any $What may have caused it)" }): $($leaks -join '; ')"
        Write-CiLog "WARN: $text"
        $EngineErrors.Add([ordered]@{ where = $last; text = $text; rule = 'exit-leak' })
        if ($verdict.Failure) { $verdict.Failure = "$($verdict.Failure); at exit: $($leaks -join '; ')" }
    }
    return $verdict
}

# Runs a script block with a throwaway user:// folder (Linux: XDG_DATA_HOME, Windows: APPDATA, macOS: HOME, the only one Godot reads
# there) and returns what it returns: a setting saved by whoever played last (a camera-sway toggle once turned a menu flow red on one machine) must not reach a
# flow, and what a flow saves is not left behind.
function Invoke-WithFreshUserFolder([scriptblock]$Do) {
    $userHome = Join-Path ([System.IO.Path]::GetTempPath()) "hyperdot-user-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
    $savedData = $env:XDG_DATA_HOME; $savedAppData = $env:APPDATA; $savedHome = $env:HOME
    try {
        New-Item -ItemType Directory -Force $userHome | Out-Null
        if ($IsWindows) { $env:APPDATA = $userHome } elseif ($IsMacOS) { $env:HOME = $userHome } else { $env:XDG_DATA_HOME = $userHome }
        & $Do
    } finally {
        $env:XDG_DATA_HOME = $savedData; $env:APPDATA = $savedAppData; $env:HOME = $savedHome
        Remove-Item -LiteralPath $userHome -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# The flows with no assert, wait_until or wait_signal step (#478): tools/flow_player.gd prints `@@flow unchecked <path>` for each.
function Get-UncheckedFlows([string]$LogFile) {
    return @(Get-Content -LiteralPath $LogFile | ForEach-Object { if ($_ -match '^@@flow unchecked (?<path>.+)$') { $Matches.path } })
}

# The errors Godot's own C# bindings logged while a runner ran (ConvertFrom-ValidateLog's $EngineErrors): they fail nothing, so they go to
# findings.json as warnings (rule engine-internal-error; runnerResults[].warnings, and the pull request comment) with the file that was running.
function Write-EngineErrorFindings($EngineErrors, [string]$Runner, [string]$ResultsDir) {
    if ($EngineErrors.Count -eq 0) { return }
    # An entry may name its rule (exit-leak, flow-without-check, test-without-assert); the rest are engine-internal-error.
    $findings = @($EngineErrors | ForEach-Object { [ordered]@{ rule = ($_.Contains('rule') ? $_['rule'] : 'engine-internal-error'); severity = 'warning'; file = $_.where; line = $null; message = $_.text } })
    ConvertTo-Json -InputObject $findings -Depth 4 | Set-Content -LiteralPath (Join-Path $ResultsDir 'findings.json') -Encoding utf8
    $internal = @($EngineErrors | Where-Object { -not $_.Contains('rule') })
    if ($internal.Count -eq 0) { return }
    $where = @($internal | Group-Object { $_.where ? $_.where : 'outside every file' } | ForEach-Object { "$($_.Name) x$($_.Count)" })
    Write-CiLog "${Runner}: Godot's own C# bindings logged $($internal.Count) error(s) ($($where -join ', ')): warnings, not failures (godotengine/godot#124587); $(Format-KitCommand 'test') again, or load every C# resource through a cache"
}

# Godot's arguments for a GUT run of a project, with its JUnit file in $ResultsDir.
function Get-GutArguments([string]$Project, [string]$ResultsDir, [string]$Filter) {
    $gutArgs = @('--headless', '--path', $Project, '-s', 'addons/gut/gut_cmdln.gd', '-gexit', '-gdisable_colors',
        "-gjunit_xml_file=$(Join-Path $ResultsDir 'gut.junit.xml')")
    if (-not (Test-Path -LiteralPath (Join-Path $Project '.gutconfig.json'))) {
        # Search every folder that holds a script extending GutTest.
        Get-GutTestFiles $Project | ForEach-Object { ConvertTo-ResPath $Project $_.DirectoryName } |
            Sort-Object -Unique | ForEach-Object { $gutArgs += "-gdir=$_" }
    }
    if ($Filter) { $gutArgs += "-gunit_test_name=$Filter" }
    return $gutArgs
}

# GUT skips a test script that does not load (a parse error) with a warning, "Ignoring script ... because it does not
# extend GutTest", and the run still passes. Such a script fails as a case named after the file, with its parse error when
# the log has one: one that extends GutTest on disk, or that the log says failed to load (it may extend another test).
function Get-GutLoadFailures([string]$LogFile, [string]$ProjectDir) {
    $lines = @(Get-Content -LiteralPath $LogFile | ForEach-Object { $_ -replace "`e\[[0-9;]*m", '' })
    $seen = @{}
    foreach ($line in $lines) {
        if ($line -notmatch 'Ignoring script (?<res>res://.+?) because it does not extend GutTest') { continue }
        $res = $Matches.res
        if ($seen.ContainsKey($res)) { continue }
        $seen[$res] = $true
        $why = @(for ($i = 0; $i -lt $lines.Count - 1; $i++) {
            if ($lines[$i] -match '^\s*SCRIPT ERROR:' -and $lines[$i + 1].Contains("($res`:")) { "$($lines[$i].Trim()) $($lines[$i + 1].Trim())" }
        })
        $failedToLoad = @($lines | Where-Object { $_.Contains("Failed to load script `"$res`"") }).Count -gt 0
        $file = Join-Path $ProjectDir $res.Substring(6)
        $isTest = (Test-Path -LiteralPath $file) -and (Get-Content -LiteralPath $file -Raw) -match '(?m)^extends\s+GutTest\b'
        if (-not ($isTest -or $failedToLoad -or $why)) { continue }
        @{ Name = $res; Failure = (@("$res does not load, so GUT skipped its tests") + $why) -join "`n"; Problems = [math]::Max(1, @($why | Select-Object -Unique).Count) }
    }
}

# A [physics] setting of project.godot (common/<name>; also as physics/common/<name> before any section), or $Default.
function Get-PhysicsSetting([string]$ProjectDir, [string]$Name, [int]$Default) {
    $file = Join-Path $ProjectDir 'project.godot'
    if (-not (Test-Path -LiteralPath $file)) { return $Default }
    $section = ''
    foreach ($line in @(Get-Content -LiteralPath $file)) {
        if ($line -match '^\s*\[(?<s>[^\]]+)\]\s*$') { $section = $Matches.s; continue }
        $key = if ($section -eq 'physics') { "common/$Name" } elseif ($section -eq '') { "physics/common/$Name" } else { $null }
        if (-not $key -or $line -notmatch "^\s*$([regex]::Escape($key))\s*=\s*(?<n>\d+)\s*$") { continue }
        $value = 0
        if ([int]::TryParse($Matches.n, [System.Globalization.NumberStyles]::None, [cultureinfo]::InvariantCulture, [ref]$value) -and $value -gt 0) { return $value }
        return $Default
    }
    return $Default
}

# The game's physics tick rate (project.godot physics/common/physics_ticks_per_second; Godot's default 60).
function Get-PhysicsTickRate([string]$ProjectDir) { return Get-PhysicsSetting $ProjectDir 'physics_ticks_per_second' 60 }

# test -FixedFps against the game's tick rate: at another rate a rendered frame is not one physics tick, so tests that wait
# for frames and tests that wait for ticks no longer see the same time. Returns a warning, or $null when they match.
function Get-FixedFpsWarning([string]$ProjectDir, [int]$FixedFps) {
    if ($FixedFps -le 0) { return $null }
    $ticks = Get-PhysicsTickRate $ProjectDir
    if ($ticks -eq $FixedFps) { return $null }
    $perFrame = [math]::Round($ticks / $FixedFps, 2)
    $max = Get-PhysicsSetting $ProjectDir 'max_physics_steps_per_frame' 8
    $capped = if ($perFrame -gt $max) { " (Godot runs at most $max a frame, physics/common/max_physics_steps_per_frame, so game physics also slows down)" } else { '' }
    return "-FixedFps $FixedFps differs from the game's physics tick rate ($ticks per second, project.godot physics/common/physics_ticks_per_second): each frame runs $perFrame physics ticks$capped, so tests that wait for frames and tests that wait for ticks see different times. Use -FixedFps $ticks"
}

# A test run whose gdUnit4 tests waited for the wall clock: how -FixedFps would save that, as fixedFpsHint in the JSON, or $null (#583).
# $RunnerSeconds: seconds per runner. Not with -Coverage, which gained 2 s of 89 on the C# example, nor with -Filter, where the
# tests that ran may not be the ones that wait. A comment that names a frame wait is no wait.
$script:FixedFpsHintSeconds = 10
function Get-FixedFpsHint([string]$ProjectDir, $RunnerSeconds, [int]$FixedFps, [bool]$Coverage, [string]$Filter) {
    if ($FixedFps -gt 0 -or $Coverage -or $Filter) { return $null }
    $slow = @($RunnerSeconds.Keys | Where-Object { $_ -in 'dotnet', 'gdunit4' -and $RunnerSeconds[$_] -gt $script:FixedFpsHintSeconds } | Sort-Object { $RunnerSeconds[$_] } -Descending)
    if ($slow.Count -eq 0) { return $null }
    $waits = $false
    foreach ($file in Find-ProjectFiles $ProjectDir '*.cs') {
        $text = [System.IO.File]::ReadAllText($file.FullName)
        if ($text -cmatch '\bGdUnit4\b|\[TestSuite\b' -and $text -cmatch '(?m)^(?!\s*(?://|/?\*)).*\b(?:SimulateFrames|PhysicsFrame)\b') { $waits = $true; break }
    }
    if (-not $waits) { return $null }
    $ticks = Get-PhysicsTickRate $ProjectDir
    $seconds = $RunnerSeconds[$slow[0]]
    return [ordered]@{
        fps = $ticks; runner = $slow[0]; seconds = $seconds
        message = "$($slow[0]) took $($seconds.ToString([cultureinfo]::InvariantCulture)) s, and gdUnit4 tests here wait for frames on the wall clock: test -FixedFps $ticks (the game's physics tick rate) runs those as fast as the CPU allows. Tests tied to audio, the network or .NET timers can behave differently with it"
    }
}

# GoDotTest's last line, once every test has run: Godot gets a short grace to exit after it (#471). Not with -Coverage: coverlet
# writes its file only after Godot exits, which a stop would lose.
$script:GoDotTestDoneLine = 'Test results: Passed: \d+ \| Failed: \d+'
function Invoke-TestRunner {
    param([string]$Runner, $Info, [string]$ResultsDir, [string]$Filter, [bool]$Coverage, [int]$Frames, [string[]]$GameArgs, [int]$FixedFps = 0)

    # A .gdignore stays, as in test's own wipe.
    if (Test-Path -LiteralPath $ResultsDir) { Get-ChildItem -LiteralPath $ResultsDir -Force | Where-Object { $_.Name -ne '.gdignore' } | Remove-Item -Recurse -Force }
    New-Item -ItemType Directory -Force $ResultsDir | Out-Null
    $godot = $env:GODOT_BIN
    $project = $Info.ProjectDir
    $code = 0
    # Late exits of this runner's Godot runs (Get-LateExit), added to its warnings below (#471).
    $script:RunLateExits.Clear()
    $script:RunRebuildCrashes.Clear()

    switch ($Runner) {
        'dotnet' {
            if (-not $Info.Solution) { Stop-GodotCi "dotnet runner: no .sln/.csproj found (pass -Solution)" }
            $code = Invoke-DotnetTest $Info.Solution $ResultsDir $Filter $Coverage 'dotnet' $FixedFps $Info.GodotVersion
        }
        'gdunit4' {
            $csproj = if ($Info.Solution -like '*.csproj') { $Info.Solution } else {
                (Get-ChildItem -LiteralPath $project -File -Filter '*.csproj' | Select-Object -First 1).FullName }
            if (-not $csproj) { Stop-GodotCi "gdunit4 runner: no .csproj in $project" }
            if ((Get-Content -LiteralPath $csproj -Raw) -notmatch 'gdUnit4\.test\.adapter') {
                Stop-GodotCi "gdunit4 runner: $csproj does not reference gdUnit4.test.adapter"
            }
            $code = Invoke-DotnetTest $csproj $ResultsDir $Filter $Coverage 'gdunit4' $FixedFps $Info.GodotVersion
        }
        'godottest' {
            $log = Join-Path $ResultsDir 'godottest.log'
            $sceneArgs = if ($Info.GoDotTestScene) { @($Info.GoDotTestScene) } else { @() }
            $testArgs = @('--headless', '--path', $project) + $sceneArgs + @("--run-tests$(if ($Filter) { "=$Filter" })", '--quit-on-finish')
            Start-LogGroup "GoDotTest $($Info.GoDotTestScene)"
            if ($Coverage) {
                # The editor runs the Debug build; an ExportRelease folder left by an export must not be used.
                $bin = Join-Path $project '.godot/mono/temp/bin/Debug'
                if (-not (Test-Path -LiteralPath $bin)) { Stop-GodotCi "godottest: no Debug build in $bin" }
                $tool = Invoke-CoverageStep { Get-DotnetTool 'coverlet.console' 'coverlet' }
                New-Item -ItemType Directory -Force (Join-Path $ResultsDir 'coverage') | Out-Null
                if ($tool.Error) {
                    # No test ran: this runner fails, and the results of the others are kept (#541).
                    Set-Content -LiteralPath $log -Value "coverlet, which runs GoDotTest for -Coverage, could not be installed: $($tool.Error)"
                    $code = 1
                } else {
                    $target = $godot; $targetArgs = @($testArgs) + '--coverage'
                    $environment = Get-DotnetToolEnvironment
                    # DOTNET_ROOT is for coverlet alone: Godot reads it too, and could load another .NET than without -Coverage. On Windows
                    # nothing plain takes it out again, so it is set only where Program Files has no .NET, which Godot would load first.
                    if ($environment.Count -gt 0) {
                        if (-not $IsWindows) { $target = '/usr/bin/env'; $targetArgs = @('-u', 'DOTNET_ROOT', $godot) + $targetArgs }
                        elseif (Test-Path -LiteralPath (Join-Path $env:ProgramFiles 'dotnet/host/fxr')) { $environment = @{} }
                    }
                    # coverlet hands --targetargs to its target as one string, so quote the paths.
                    $targetArgs = ($targetArgs | ForEach-Object { if ($_ -match '\s') { """$_""" } else { $_ } }) -join ' '
                    $code = Invoke-Logged $tool.Value @($bin, '--target', $target, '--targetargs', $targetArgs,
                        '--format', 'cobertura', '--output', (Join-Path $ResultsDir 'coverage/godottest.cobertura.xml'),
                        '--exclude-by-file', '**/test/**/*.cs', '--exclude-assemblies-without-sources', 'MissingAll') $log -Environment $environment
                }
            } else {
                $code = Invoke-Logged $godot $testArgs $log -DoneLine $script:GoDotTestDoneLine
            }
            Stop-LogGroup
            if (Get-LateExit $code 'its results' 'the results are judged') { $code = 0 }
            ConvertFrom-GoDotTestLog $log (Join-Path $ResultsDir 'godottest.junit.xml')
        }
        'gut' {
            if (-not (Test-Path -LiteralPath (Join-Path $project 'addons/gut/gut_cmdln.gd'))) {
                Stop-GodotCi "gut runner: addons/gut is missing"
            }
            $gutArgs = Get-GutArguments $project $ResultsDir $Filter
            Start-LogGroup 'GUT'
            # GUT prints "Results saved to <file>" once its JUnit file is written: Godot gets a short grace to exit after it, and
            # one stopped then is judged on that file, with a warning (#471). A script error whose stack frame is inside
            # addons/gut, seen before those results, ends the runner at once (#731): the usual cause is this GUT release not
            # running on this Godot, and waiting for the time limit says nothing about it. Only before the done line: an error
            # GUT reports once its results are saved is judged on the results file.
            $code = Invoke-Logged $godot $gutArgs (Join-Path $ResultsDir 'gut.log') -DoneLine '^Results saved to ' -AbortLine '^\s*at:.*addons[/\\]gut[/\\]'
            Stop-LogGroup
            if ($code -eq 125) {
                Stop-GodotCi 'the GUT run was stopped at a script error whose stack frame is inside addons/gut, before GUT saved its results; the usual cause is a GUT release that does not run on this Godot. Point GODOT_BIN at a supported Godot, or commit addons/gut for this one yourself'
            }
            if (Get-LateExit $code 'its results' 'the results are judged') { $code = 0 }
            $unloaded = @(Get-GutLoadFailures (Join-Path $ResultsDir 'gut.log') $project)
            if ($unloaded.Count -gt 0) { Write-JUnitCases (Join-Path $ResultsDir 'gut-load.junit.xml') 'gut' $unloaded }
            $unasserted = @(Get-GutUnassertedTests $ResultsDir | ForEach-Object {
                [ordered]@{ where = $_.File; text = "$($_.Name) asserted nothing, so it passes whatever the game does: assert what it should show, or call pass_test() when getting to its end is the check"; rule = 'test-without-assert' } })
            Write-EngineErrorFindings $unasserted 'gut' $ResultsDir
        }
        'validate' {
            $log = Join-Path $ResultsDir 'validate.log'
            $tool = Get-GodotTool 'validate.gd' $project
            Start-LogGroup 'Validate scripts, scenes and resources'
            # After "@@validate done N" Godot gets a short grace to exit (#471); Get-RunnerExitVerdict judges a late exit.
            $code = Invoke-Logged $godot @('--headless', '--path', $project, '-s', $tool) $log -DoneLine '^@@validate done\b'
            Stop-LogGroup
            $engineErrors = [System.Collections.Generic.List[object]]::new()
            $cases = @(ConvertFrom-ValidateLog $log 'validate' $engineErrors)
            $verdict = Get-RunnerExitVerdict $code $log 'validate' $cases $engineErrors 'file'
            if ($verdict.Failure) { $cases += @{ Name = 'validate'; Failure = $verdict.Failure } }
            # A Godot stopped a grace after its done line had judged every file: its 124 is not the run's (#471).
            if ($code -eq 124 -and $script:LastLoggedRun.DoneSeen) { $code = 0 }
            Write-EngineErrorFindings $engineErrors 'validate' $ResultsDir
            Write-JUnitCases (Join-Path $ResultsDir 'validate.junit.xml') 'validate' $cases
        }
        'flows' {
            $log = Join-Path $ResultsDir 'flows.log'
            $tool = Get-GodotTool 'flows.gd' $project
            Start-LogGroup 'UI flows'
            $code = Invoke-WithFreshUserFolder {
                $attempt = 0
                do {
                    $attempt++
                    $code = Invoke-Logged $godot @('--headless', '--path', $project, '-s', $tool, '--', $Filter) $log -DoneLine '^@@flow done\b'
                    # A crash before the "done" line may be the engine's, not a flow's: the flows are run once more, and a second crash fails.
                    $again = (Test-GodotCrashCode $code) -and -not (Select-String -LiteralPath $log -Pattern '^@@flow done\b' -Quiet) -and $attempt -lt 2
                    if ($again) { Write-CiLog "Godot crashed during the flows (exit $code) before the last one ended; running them once more" }
                } while ($again)
                $code
            }
            Stop-LogGroup
            # A flow fails on its own end line or on an error of its own between its markers; the engine's own errors are warnings.
            $engineErrors = [System.Collections.Generic.List[object]]::new()
            $cases = @(ConvertFrom-ValidateLog $log 'flow' $engineErrors)
            $verdict = Get-RunnerExitVerdict $code $log 'flow' $cases $engineErrors 'flow'
            if ($verdict.Failure) { $cases += @{ Name = 'flows'; Failure = $verdict.Failure } }
            foreach ($path in @(Get-UncheckedFlows $log)) {
                $engineErrors.Add([ordered]@{ where = $path; text = 'the flow has no assert, wait_until or wait_signal step, so it passes whatever the game does: add one that checks what the steps should cause'; rule = 'flow-without-check' })
            }
            # A Godot stopped a grace after its done line had run every flow: its 124 is not the run's (#471).
            if ($code -eq 124 -and $script:LastLoggedRun.DoneSeen) { $code = 0 }
            Write-EngineErrorFindings $engineErrors 'flows' $ResultsDir
            Write-JUnitCases (Join-Path $ResultsDir 'flows.junit.xml') 'flows' $cases
        }
        'juice' {
            $code = Invoke-JuiceRunner $Info $ResultsDir $GameArgs
        }
        'playthrough' {
            $code = Invoke-PlaythroughRunner $Info $ResultsDir $GameArgs
        }
        'architecture' {
            $code = Invoke-ArchitectureRunner $project $ResultsDir $Info.GodotVersion
        }
        'l10n' {
            $code = Invoke-LocalizationRunner $project $ResultsDir
        }
        'data' {
            $code = Invoke-DataRunner $project $ResultsDir
        }
        'layout' {
            $code = Invoke-LayoutRunner $Info $ResultsDir
        }
        'textsize' {
            $code = Invoke-TextSizeRunner $Info $ResultsDir
        }
        'placement' {
            $code = Invoke-PlacementRunner $Info $ResultsDir
        }
        'art' {
            $code = Invoke-ArtRunner $Info $ResultsDir
        }
        'smoke' {
            $log = Join-Path $ResultsDir 'smoke.log'
            Start-LogGroup "Smoke run ($Frames frames$(if ($FixedFps -gt 0) { " at a fixed $FixedFps fps" }))"
            # tools/run.gd marks the last frame: a game whose shutdown blocks is stopped a short grace after it, a warning (#471).
            $smokeArgs = @('--headless', '--path', $project, '--quit-after', "$Frames") + $(if ($FixedFps -gt 0) { @('--fixed-fps', "$FixedFps") }) +
                @(Get-RunWrapperArgs $project) + $(if ($GameArgs) { @('--') + $GameArgs })
            $code = Invoke-Logged $godot $smokeArgs $log -DoneLine $script:RunDoneLine -Environment @{ HYPERDOT_RUN_FRAMES = $Frames }
            Stop-LogGroup
            # Nothing else judges a smoke run, so one that quit by itself and then blocked fails: it may have quit with an error code (#495).
            $quitAt = if (Get-LateExit $code (Get-RunEnd $log) 'the run is judged on its log') { $code = 0; Get-RunQuitFrame $log } else { $null }
            if ($null -ne $quitAt) { $code = 1 }
            $errors = @(Get-GodotLogErrors $log)
            # One that quit by itself with exit code 0 played less than it was asked to: a failure, unless the game says it is meant (#532).
            $shortAt = if ($code -eq 0) { Get-RunQuitFrame $log } else { $null }
            if ($null -ne $shortAt -and (Test-QuitByDesign $log)) { Write-CiLog "smoke: the game quit by design at frame $shortAt of $Frames"; $shortAt = $null }
            if ($null -ne $shortAt) { $code = 1 }
            $message = if ($null -ne $shortAt) {
                "The game quit by itself at frame $shortAt, before the $Frames frames of the run: a failed start-up check, or a relaunch through a store's client? A game that ends on purpose prints '$($script:QuitByDesignLine)' before it quits, or is run with fewer -Frames$(if ($errors) { "`n" + ($errors -join "`n") })"
            } elseif ($null -ne $quitAt) { "The game quit by itself at frame $quitAt and then blocked its shutdown (a thread joined in _exit_tree?), so it was stopped and its exit code is unknown$(if ($errors) { "`n" + ($errors -join "`n") })" }
                elseif ($code -ne 0) { "Godot exited with $code" }
                elseif ($errors.Count -gt 0) { $errors -join "`n" }
                else { "Main scene ran $Frames frames without errors" }
            if ($errors.Count -gt 0 -and $code -eq 0) { $code = 1 }
            Write-SingleCaseJUnit (Join-Path $ResultsDir 'smoke.junit.xml') 'smoke' ($code -eq 0) $message
        }
    }

    # dotnet's coverage collector writes into per-run GUID folders; gather it in one place.
    if ($Coverage) {
        $coverageDir = Join-Path $ResultsDir 'coverage'
        New-Item -ItemType Directory -Force $coverageDir | Out-Null
        # Matched below the results folder only, as in Write-TestSummary.
        $base = (Get-Item -LiteralPath $ResultsDir -Force).FullName.TrimEnd('\', '/').Length
        Get-ChildItem -LiteralPath $ResultsDir -Recurse -File -Filter 'coverage.cobertura.xml' |
            Where-Object { $_.FullName.Substring($base) -notmatch '[\\/](coverage|In)[\\/]' } |
            ForEach-Object { Move-Item -LiteralPath $_.FullName (Join-Path $coverageDir "$Runner-$($_.Directory.Name).cobertura.xml") }
    }

    $summary = Write-TestSummary $Runner $ResultsDir $code ([bool]$Filter)
    $findings = Join-Path $ResultsDir 'findings.json'
    $warnings = @(if (Test-Path -LiteralPath $findings) {
        Get-Content -LiteralPath $findings -Raw | ConvertFrom-Json | Where-Object { $_ -and $_.severity -eq 'warning' }
    })
    # A Godot the kit stopped a grace after its done line: judged on what it printed, and a warning (#471).
    $warnings += @(foreach ($late in $script:RunLateExits) {
        [pscustomobject]@{ rule = 'late-exit'; severity = 'warning'; file = $null; line = $null; message = $late.message }
    })
    # A dotnet test repeated because Godot crashed before the tests (#663): never a silent green.
    if ($script:RunRebuildCrashes.Count) {
        $warnings += [pscustomobject]@{ rule = 'rebuild-crash'; severity = 'warning'; file = $null; line = $null
            message = "Godot crashed (exit $($script:RunRebuildCrashes -join ', ')) while gdUnit4Net compiled its test scene, before its tests; dotnet test was repeated $($script:RunRebuildCrashes.Count) time(s). Godot 4.8's headless editor does this now and then on Linux; if it comes back often, look for a [Tool] script, an autoload or an editor plugin that crashes the editor" }
    }
    $summary | Add-Member -NotePropertyName Warnings -NotePropertyValue $warnings
    # The l10n runner's glyph check, per locale and font, for -Json (runnerResults[].glyphs).
    $glyphs = Join-Path $ResultsDir 'glyphs.json'
    if ($Runner -eq 'l10n' -and (Test-Path -LiteralPath $glyphs)) {
        $summary | Add-Member -NotePropertyName Glyphs -NotePropertyValue (Get-Content -LiteralPath $glyphs -Raw | ConvertFrom-Json)
    }
    # The art runner's colour inventory, for -Json (runnerResults[].inventory).
    $inventory = Join-Path $ResultsDir 'art-inventory.json'
    if ($Runner -eq 'art' -and (Test-Path -LiteralPath $inventory)) {
        $summary | Add-Member -NotePropertyName Inventory -NotePropertyValue @(Get-Content -LiteralPath $inventory -Raw | ConvertFrom-Json)
    }
    # What the art runner could not check, and why, for -Json (runnerResults[].notes).
    $artNotes = Join-Path $ResultsDir 'art-notes.json'
    if ($Runner -eq 'art' -and (Test-Path -LiteralPath $artNotes)) {
        $summary | Add-Member -NotePropertyName Notes -NotePropertyValue @(Get-Content -LiteralPath $artNotes -Raw | ConvertFrom-Json)
    }
    return $summary
}

# Invoke-TestRunner with test -Retry and quarantine.json. A runner that still fails after its quarantined tests are set
# aside is run again, whole and with the same -Filter, up to $Retry more times, until an attempt passes; each failed
# attempt's results are kept next to the last one as <runner>.attempt<N>. The result is the last attempt's, plus Attempts
# and Flaky: the tests that failed in an earlier attempt but not in the last, which the run reports and records, so a pass
# on a retry is never a silent green. The whole runner is rerun because not every framework's filter can name a list of
# tests, and the run's own -Filter must still apply.
function Invoke-TestRunnerWithRetry {
    param([string]$Runner, $Info, [string]$ResultsDir, [string]$Filter, [bool]$Coverage, [int]$Frames, [string[]]$GameArgs,
        [int]$Retry = 0, [object[]]$Quarantine = @(), [int]$FixedFps = 0)

    $attempts = [System.Collections.Generic.List[object]]::new()
    while ($true) {
        $result = Invoke-TestRunner -Runner $Runner -Info $Info -ResultsDir $ResultsDir -Filter $Filter -Coverage $Coverage -Frames $Frames -GameArgs $GameArgs -FixedFps $FixedFps
        $result = Set-RunQuarantine $result $Quarantine
        $attempts.Add($result)
        if ($result.Ok -or $attempts.Count -gt $Retry) { break }
        $kept = "$ResultsDir.attempt$($attempts.Count)"
        if (Test-Path -LiteralPath $kept) { Remove-Item -LiteralPath $kept -Recurse -Force }
        Move-Item -LiteralPath $ResultsDir -Destination $kept
        Write-CiLog "$Runner failed on attempt $($attempts.Count) of $($Retry + 1); running it again (-Retry $Retry). That attempt's results: $kept"
    }
    $flaky = @(Get-FlakyTests $attempts.ToArray())
    foreach ($f in $flaky) { Write-CiLog "FLAKY ${Runner}: $($f.Name) failed on attempt $($f.FailedAttempt) and passed on attempt $($attempts.Count)$(if ($f.Message) { " ($($f.Message))" })" }
    foreach ($q in $result.Quarantined) { Write-CiLog "QUARANTINED ${Runner}: $($q.Name) failed; not counted until $($q.Until) (owner $($q.Owner))" }
    $result | Add-Member -Force -NotePropertyName Attempts -NotePropertyValue $attempts.Count
    $result | Add-Member -Force -NotePropertyName Flaky -NotePropertyValue $flaky
    return $result
}
