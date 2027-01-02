# Shared helpers: logging, running native programs, scanning Godot logs.

# All console output goes through here so -Json can send it to stderr and keep stdout for the result.
function Write-Console {
    param([Parameter(Position = 0)][string]$Text = '', [switch]$NoNewline, [System.ConsoleColor]$ForegroundColor)
    Write-RunLog $Text -NoNewline:$NoNewline
    if ($script:JsonMode) {
        if ($NoNewline) { [Console]::Error.Write($Text) } else { [Console]::Error.WriteLine($Text) }
        return
    }
    $arguments = @{ Object = $Text; NoNewline = $NoNewline }
    if ($PSBoundParameters.ContainsKey('ForegroundColor')) { $arguments.ForegroundColor = $ForegroundColor }
    Write-Host @arguments
}

function Write-CiLog([string]$Message) { Write-Console "[hyperdot] $Message" }

# HYPERDOT_NO_INSTALL=1: the run uses what is on the machine and stops where it would download something. The plugin's Stop
# hook sets it, as nobody is there to agree to an install.
function Test-NoInstall { return $env:HYPERDOT_NO_INSTALL -eq '1' }

# HYPERDOT_COVERAGE names a folder: a run started with it set writes there, one line each the first time, the command,
# every function of the kit it enters and the error code it stops with, so tests/Get-KitCoverage.ps1 can tell what the
# self-tests exercise. A breakpoint on each function's name records the entry; nothing changes when it is not set.
$script:CoverageFile = $null
$script:CoverageSeen = $null
function Start-KitCoverage([string]$Command) {
    if (-not $env:HYPERDOT_COVERAGE) { return }
    New-Item -ItemType Directory -Force -Path $env:HYPERDOT_COVERAGE | Out-Null
    $script:CoverageFile = Join-Path $env:HYPERDOT_COVERAGE "$PID-$([guid]::NewGuid().ToString('N').Substring(0, 8)).txt"
    $script:CoverageSeen = [System.Collections.Generic.HashSet[string]]::new()
    Add-KitCoverage "command:$Command"
    # The self-test that started this run (the nearest tests/Test-*.ps1 among the parent processes) and the CI job, so
    # tests/Get-CoverageMap.ps1 can say which test reaches what.
    $process = Get-Process -Id $PID
    for ($depth = 0; $process -and $depth -lt 8; $depth++) {
        $line = try { $process.CommandLine } catch { $null }
        if ($line -match '(?<t>Test-[\w-]+)\.ps1') { Add-KitCoverage "test:$($Matches.t)"; break }
        $process = try { $process.Parent } catch { $null }
    }
    if ($env:GITHUB_JOB) { Add-KitCoverage "job:$env:GITHUB_JOB" }
    $names = @(Get-KitFunctionNames)
    if ($names.Count) { Set-PSBreakpoint -Command $names -Action { Add-KitCoverage "function:$($_.Command)" } | Out-Null }
}
# The names of the kit's functions. Parsing every lib file takes seconds and a CI job starts the kit hundreds of times, so
# the first start writes the names to the coverage folder and later ones read them. The file is named after the hash of
# what was parsed, so a changed copy of the kit gets a list of its own; it is not a .txt, which would count as a record.
function Get-KitFunctionNames {
    $sources = @(Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.ps1' -File | Sort-Object Name) + @(Get-Item -LiteralPath (Join-Path (Split-Path $PSScriptRoot) 'hyperdot.ps1') -Force)
    $hash = [System.Security.Cryptography.IncrementalHash]::CreateHash([System.Security.Cryptography.HashAlgorithmName]::SHA256)
    $texts = foreach ($source in $sources) {
        $bytes = [System.IO.File]::ReadAllBytes($source.FullName)
        $hash.AppendData($bytes)
        [System.Text.Encoding]::UTF8.GetString($bytes)
    }
    $list = Join-Path ([System.IO.Path]::GetFullPath($env:HYPERDOT_COVERAGE, $PWD.ProviderPath)) "functions-$([Convert]::ToHexString($hash.GetHashAndReset()).Substring(0, 32)).list"
    if ([System.IO.File]::Exists($list)) { return [System.IO.File]::ReadAllLines($list) }
    $names = foreach ($text in $texts) {
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($text, [ref]$null, [ref]$null)
        $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true) | ForEach-Object { $_.Name }
    }
    $names = [string[]]@($names | Where-Object { $_ -notin 'Start-KitCoverage', 'Add-KitCoverage', 'Get-KitFunctionNames' } | Sort-Object -Unique)
    # Written whole under another name and then moved: tests start the kit several times at once. Losing that race is fine.
    $part = "$list.$PID.part"
    [System.IO.File]::WriteAllLines($part, $names)
    try { [System.IO.File]::Move($part, $list) } catch { Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue }
    return $names
}
function Add-KitCoverage([string]$Entry) {
    if ($script:CoverageFile -and $script:CoverageSeen.Add($Entry)) { Add-Content -LiteralPath $script:CoverageFile -Value $Entry }
}

# Commands the kit suggests in its own output, written so they can be pasted as they are: the kit's real path, and
# -Project when the project is not the current folder (the kit usually lives outside the game).
$script:KitScript = $null
$script:KitProject = $null
function Format-KitCommand([string]$Arguments) {
    $path = if ($script:KitScript) { $script:KitScript -replace '\\', '/' } else { 'hyperdot.ps1' }
    if ($path -match '\s') { $path = "`"$path`"" }
    $project = ''
    if ($script:KitProject -and [System.IO.Path]::GetFullPath($script:KitProject).TrimEnd('\', '/') -ne $PWD.Path.TrimEnd('\', '/')) {
        $project = " -Project `"$($script:KitProject -replace '\\', '/')`""
    }
    return "pwsh $path $Arguments$project"
}

# Whether $Path is $Root or inside it. A plain StartsWith would count <root>-assets as inside <root>, so the root is compared
# with a trailing separator. Windows and macOS file systems ignore case by default; Linux's does not.
function Test-PathInside([string]$Path, [string]$Root) {
    $full = ([System.IO.Path]::GetFullPath($Path) -replace '\\', '/').TrimEnd('/')
    $base = ([System.IO.Path]::GetFullPath($Root) -replace '\\', '/').TrimEnd('/')
    $comparison = if ($IsWindows -or $IsMacOS) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
    return $full.Equals($base, $comparison) -or $full.StartsWith("$base/", $comparison)
}

# Every line of a run, the tools' output included, goes to one log file (hyperdot.log in the results folder). With -Quiet
# the console shows only the kit's own [hyperdot] lines, so an agent reading the output pays for the verdict and not for
# thousands of lines of engine and compiler output; the details stay one file away.
$script:QuietMode = $false
$script:RunLogWriter = $null
$script:RunLogPath = $null

# test wipes its -Results folder, so a folder with anything in it must be one of its own (#525): it holds the summary.json of a test run, or a
# run log whose first line says that test made the folder (a run that was stopped has no summary). The log of another command proves
# nothing about the rest: build, export, shot and others write theirs into a folder without wiping it, and keep that line when it is there.
$script:TestResultsLine = '[hyperdot] Test results: test wipes this folder before each run'
function Test-TestResultsLog([string]$Log) {
    if (-not (Test-Path -LiteralPath $Log -PathType Leaf)) { return $false }
    try { return "$(Get-Content -LiteralPath $Log -TotalCount 1)" -eq $script:TestResultsLine }
    catch [System.IO.IOException], [System.UnauthorizedAccessException] { return $false }
}
function Test-TestSummary([string]$File) {
    if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { return $false }
    try {
        # A test run's is some KB; a file of many MB is another tool's, and would take seconds and GBs to parse.
        if ([System.IO.FileInfo]::new($File).Length -gt 20MB) { return $false }
        $read = Get-Content -LiteralPath $File -Raw | ConvertFrom-Json -AsHashtable -NoEnumerate
        # Keys Write-RunSummary writes together: a saved detect -Json has runners and godotVersion too.
        return $read -is [System.Collections.IDictionary] -and @('runners', 'godotVersion', 'minCoverage' | Where-Object { -not $read.Contains($_) }).Count -eq 0
    } catch [System.ArgumentException], [System.IO.IOException], [System.UnauthorizedAccessException] { return $false }
}
# Files that are nobody's work: the wipe keeps a .gdignore (it keeps Godot out of the folder), and systems leave the others.
$script:NobodysFiles = '.gdignore', '.DS_Store', 'Thumbs.db', 'desktop.ini'

# What a wipe of $Dir would delete that is not from a test run (the kit's own log and $NobodysFiles aside).
function Get-ForeignResultItems([string]$Dir) {
    if (-not (Test-Path -LiteralPath $Dir -PathType Container)) { return @() }
    $items = @(Get-ChildItem -LiteralPath $Dir -Force | Where-Object { $_.Name -ne 'hyperdot.log' -and ($_.PSIsContainer -or $_.Name -notin $script:NobodysFiles) })
    if ($items.Count -eq 0 -or (Test-TestResultsLog (Join-Path $Dir 'hyperdot.log')) -or (Test-TestSummary (Join-Path $Dir 'summary.json'))) { return @() }
    return $items
}

# deck, playtest and clip write into a folder that may hold somebody's own files (#551), and replace only what an earlier run wrote.
# What $Dir holds besides the files named $Own; a file in the place of the folder counts too.
function Get-ForeignItems([string]$Dir, [string[]]$Own) {
    if (Test-Path -LiteralPath $Dir -PathType Leaf) { return @(Get-Item -LiteralPath $Dir -Force) }
    if (-not (Test-Path -LiteralPath $Dir)) { return @() }
    return @(Get-ChildItem -LiteralPath $Dir -Force | Where-Object { $_.PSIsContainer -or $_.Name -cnotin (@($Own) + $script:NobodysFiles) })
}
function Assert-NoForeignItems([object[]]$Items, [string]$Command, [string]$Advice) {
    if (@($Items).Count -eq 0) { return }
    Stop-GodotCi "$Command would replace $(@($Items).Count) item(s) that no earlier run of it made ($(@($Items | Select-Object -First 3 | ForEach-Object FullName) -join ', ')); move them away, or $Advice" 'unsafe-results-dir'
}

# Whether $File is the log of a Godot the kit ran: Godot's header, or the marks of the kit's tool $Tool where the game turns the header off
# (application/run/print_header). A log's name alone proves nothing. An empty log is what a killed run leaves: its first lines were not
# written yet, and nobody keeps an empty file.
function Test-GodotRunLog([string]$File, [string]$Tool) {
    if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { return $false }
    return (Get-Item -LiteralPath $File -Force).Length -eq 0 -or [bool](Select-String -LiteralPath $File -Pattern "^(Godot Engine v|@@$Tool[ -])" -CaseSensitive -Quiet)
}

# A folder of its own for a raw recording, inside the results folder: a recording can be GBs, more than a /tmp in memory holds, and
# under a fixed name it would replace somebody's file (#551), as would a short one that reads as a date (recording-20261224). The caller deletes it; one that a killed run left goes here, as the
# results folder is locked while its command runs.
function New-RecordingDir([string]$ResultsDir) {
    foreach ($old in @(Get-ChildItem -LiteralPath $ResultsDir -Directory -Filter 'hyperdot-recording-*' | Where-Object Name -CMatch '^hyperdot-recording-[0-9a-f]{32}$')) {
        $files = @(Get-ChildItem -LiteralPath $old.FullName -Force)
        if ($files.Count -eq 0 -or ($files.Count -eq 1 -and -not $files[0].PSIsContainer -and $files[0].Extension -eq '.avi')) { Remove-Item -LiteralPath $old.FullName -Recurse -Force }
    }
    return (New-Item -ItemType Directory -Path (Join-Path $ResultsDir "hyperdot-recording-$([guid]::NewGuid().ToString('n'))")).FullName
}

# Two runs in one results folder at once would wipe each other's files and overwrite each other's log (#581), so a run holds an
# exclusive lock for its folder. The system releases it when a run is killed. The lock file is in the kit's own folder, named
# after the results folder: inside it, the wipe and the check for other people's files would need an exception. The path is
# compared as written, so a folder reached through a link has a lock of its own there.
# Returns $false when another run has the folder. Where no lock file can be written, runs go on without one.
$script:ResultsLock = $null
function Enter-ResultsLock([string]$Dir) {
    Exit-ResultsLock
    $key = ([System.IO.Path]::GetFullPath($Dir) -replace '\\', '/').TrimEnd('/')
    if ($IsWindows -or $IsMacOS) { $key = $key.ToLowerInvariant() }
    $hash = [System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes($key))
    try {
        $locks = Join-Path (Get-ToolsDir) 'locks'
        New-Item -ItemType Directory -Force $locks | Out-Null
        $file = Join-Path $locks "results-$([Convert]::ToHexString($hash).Substring(0, 32).ToLowerInvariant()).lock"
        $script:ResultsLock = [System.IO.File]::Open($file, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
    } catch {
        # Held by another run: ERROR_SHARING_VIOLATION on Windows, EWOULDBLOCK on Linux and macOS.
        if ($_.Exception.GetBaseException().HResult -in 0x80070020, 11, 35) { return $false }
        Write-CiLog "No lock on the results folder, so do not start a second run in it: $($_.Exception.GetBaseException().Message)"
    }
    return $true
}
function Exit-ResultsLock {
    if ($script:ResultsLock) { $script:ResultsLock.Dispose(); $script:ResultsLock = $null }
}

# plan.json is read, changed and written back by every plan command that changes it, and by a run that begins a phase: two at
# once (the plugin's two Stop hooks run in parallel) would lose one's change, so each holds this lock from its read to its
# write. Waits up to $WaitSec seconds. Returns the lock, for the caller to dispose; $null when another has it for longer; and
# $true when no lock file can be written, where plans are changed without one as before.
function Enter-PlanLock([string]$PlanPath, [double]$WaitSec) {
    $key = [System.IO.Path]::GetFullPath($PlanPath) -replace '\\', '/'
    if ($IsWindows -or $IsMacOS) { $key = $key.ToLowerInvariant() }
    $hash = [System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes($key))
    $watch = [System.Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        try {
            $locks = Join-Path (Get-ToolsDir) 'locks'
            New-Item -ItemType Directory -Force $locks | Out-Null
            $file = Join-Path $locks "plan-$([Convert]::ToHexString($hash).Substring(0, 32).ToLowerInvariant()).lock"
            return [System.IO.File]::Open($file, [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None)
        } catch {
            if ($_.Exception.GetBaseException().HResult -notin 0x80070020, 11, 35) { return $true }
            if ($watch.Elapsed.TotalSeconds -ge $WaitSec) { return $null }
            Start-Sleep -Milliseconds 100
        }
    }
}

# -TestResults: test's own log, once Assert-SafeToClear let the folder pass.
function Start-RunLog([string]$Path, [switch]$TestResults) {
    New-Item -ItemType Directory -Force (Split-Path $Path) | Out-Null
    $marked = $TestResults -or (Test-TestResultsLog $Path)
    $script:RunLogWriter = [System.IO.StreamWriter]::new($Path, $false, [System.Text.UTF8Encoding]::new($false))
    $script:RunLogWriter.AutoFlush = $true
    if ($marked) { $script:RunLogWriter.WriteLine($script:TestResultsLine) }
    $script:RunLogPath = $Path
}

function Write-RunLog([string]$Text, [switch]$NoNewline) {
    if (-not $script:RunLogWriter) { return }
    if ($NoNewline) { $script:RunLogWriter.Write($Text) } else { $script:RunLogWriter.WriteLine($Text) }
}

# One line per run of a command that changes or checks the game (test, build, export, bench, shot, audio, soak, credits, deck, doctor), kept in the project's .godot folder (never committed, survives a
# wiped results folder). The Stop hook reads it to tell whether code changed since the last passing test run,
# /retro reads recurring error codes from it, and each test run compares its failures with the previous one's.
$script:HistoryCommand = $null
$script:HistoryProject = $null
$script:HistoryStart = $null
$script:HistoryTestRun = $null
# The commit and working tree a test run started on (@{ commit; tree }): what it tested. Files edited while it ran are not
# in it, so the Stop hook and status count them as changed since (#484).
$script:HistoryTested = $null
# More keys for this run's history line, set by the command (export: run, presets, launched); readers skip unknown keys.
$script:HistoryExtra = $null

function Start-RunHistory([string]$Command, [string]$ProjectDir) {
    $script:HistoryCommand = $Command
    $script:HistoryProject = $ProjectDir
    $script:HistoryStart = Get-Date
    $script:HistoryTestRun = $null
    $script:HistoryExtra = $null
    $script:HistoryTested = $null
    if ($Command -eq 'test') {
        try { $script:HistoryTested = @{ commit = Get-HeadCommit $ProjectDir; tree = Get-WorkingTreeId $ProjectDir } }
        catch { Write-RunLog "[hyperdot] Could not read the working tree: $_" }
    }
    $script:RunErrorKeys.Clear()
}

# The commit checked out in $Dir (short hash), or $null outside git. Uncommitted changes are not part of it.
function Get-HeadCommit([string]$Dir) {
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) { return $null }
    $git = Invoke-GitBounded $Dir @('rev-parse', '--short', 'HEAD') 'head commit'
    if ($git.Code -ne 0 -or $git.Lines.Count -eq 0) { return $null }
    return "$($git.Lines[0])".Trim()
}

# The run log as it is now, while the run still writes it (shared read, so Windows does not refuse it).
function Read-RunLogLines {
    if (-not $script:RunLogPath -or -not (Test-Path -LiteralPath $script:RunLogPath)) { return @() }
    $stream = [System.IO.FileStream]::new($script:RunLogPath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    try { $text = [System.IO.StreamReader]::new($stream).ReadToEnd() } finally { $stream.Dispose() }
    return @($text -split '\r?\n')
}

# A test run's part of its history line: the runners that failed, the scope (runners and -Filter) and the failing test
# ids (Get-FailureIds), which the next run with the same scope compares itself with (Get-FailureDelta). -Extra adds more
# keys to the line (test -Retry's flaky and quarantined ids); readers skip keys they do not know, so lines only grow.
function Set-TestRunHistory($Scope, $Failing, [string[]]$FailedRunners, [System.Collections.IDictionary]$Extra = @{}) {
    $script:HistoryTestRun = [ordered]@{
        failedRunners = @($FailedRunners | Where-Object { $_ }); scope = $Scope
        failures = @($Failing.Ids); failuresTruncated = [bool]$Failing.Truncated
    }
    foreach ($key in $Extra.Keys) { $script:HistoryTestRun[$key] = $Extra[$key] }
}

# Of the history lines about to be dropped (oldest first), those plan's gates may still need: the newest export -Run, the
# newest full test run, the newest that passed and measured coverage, for each runner the newest test run without -Filter that had it, and the
# newest that failed before its runners (no scope), without which an older pass would look like the last word.
function Select-GateHistory([string[]]$Lines) {
    $seen = [System.Collections.Generic.HashSet[string]]::new()
    $keep = [System.Collections.Generic.List[string]]::new()
    for ($i = $Lines.Count - 1; $i -ge 0; $i--) {
        $line = $Lines[$i]
        $needed = $false
        if ($line -match '"command":"export"' -and $line -match '"run":true') { $needed = $seen.Add('export') }
        elseif ($line -match '"command":"test"') {
            try { $run = ConvertFrom-Json -InputObject $line } catch { continue }
            if (-not (Test-RunLine $run)) { continue }
            $scope = Get-RunField $run 'scope'
            if (-not $scope) {
                # Lines from before scope existed name their failed runners: another case than a run that never reached them.
                if (-not $run.ok -and $seen.Add("unscoped|$(@(Get-RunField $run 'failedRunners' | Where-Object { $_ }).Count -gt 0)")) { $keep.Insert(0, $line) }
                continue
            }
            if (Get-RunField $scope 'filter') { continue }
            foreach ($runner in @(Get-RunField $scope 'runners')) { if ($seen.Add("runner|$runner")) { $needed = $true } }
            if (Test-FullRun $run) {
                if ($seen.Add('full')) { $needed = $true }
                if ((Test-SuitePassed $run) -and (Test-PlanNumber (Get-RunField $run 'coverage')) -and $seen.Add('coverage')) { $needed = $true }
            }
        }
        if ($needed) { $keep.Insert(0, $line) }
    }
    return @($keep)
}

function Add-RunHistory([bool]$Ok, [string]$Code) {
    if (-not $script:HistoryCommand) { return }
    # A run that only found something missing on this machine says nothing about the game: a line for it would stand as its newest run.
    if ($Code -eq 'install-needed') { return }
    $file = Join-Path $script:HistoryProject '.godot/hyperdot-history.jsonl'
    $entry = [ordered]@{
        time = (Get-Date).ToUniversalTime().ToString('o'); started = $script:HistoryStart.ToUniversalTime().ToString('o')
        command = $script:HistoryCommand; ok = $Ok; code = $Code
        seconds = [math]::Round(((Get-Date) - $script:HistoryStart).TotalSeconds, 1)
    }
    # Who started it, when that is not a person or an agent: the plugin's Stop hook names itself.
    if ($env:HYPERDOT_RUN_BY -match '^[a-z][a-z-]{0,29}$') { $entry['by'] = $env:HYPERDOT_RUN_BY }
    if ($script:HistoryTestRun) {
        foreach ($key in $script:HistoryTestRun.Keys) { $entry[$key] = $script:HistoryTestRun[$key] }
    } elseif ($script:JsonDoc.Contains('runnerResults')) {
        $entry['failedRunners'] = @($script:JsonDoc['runnerResults'] | Where-Object { -not $_.ok } | ForEach-Object { $_.runner })
    }
    if ($script:HistoryExtra) {
        foreach ($key in $script:HistoryExtra.Keys) {
            # Lists stay lists (an if expression would unroll a one-item list); other values go in as they are.
            $value = $script:HistoryExtra[$key]
            if ($value -is [System.Collections.IList]) { $entry[$key] = [object[]]@($value) } else { $entry[$key] = $value }
        }
    }
    # Where and with what errors: status groups runs by error key (Get-RecurringErrors).
    try {
        if ($script:HistoryTested) { $entry['commit'] = $script:HistoryTested.commit; $entry['tree'] = $script:HistoryTested.tree }
        else { $entry['commit'] = Get-HeadCommit $script:HistoryProject }
        $entry['errorKeys'] = @(Get-RunErrorKeys @(Read-RunLogLines) @($script:RunErrorKeys))
    } catch {
        Write-RunLog "[hyperdot] Could not read the run's error keys: $_"
        if (-not $entry.Contains('errorKeys')) { $entry['errorKeys'] = @() }
    }
    try {
        New-Item -ItemType Directory -Force (Split-Path $file) | Out-Null
        Add-Content -LiteralPath $file -Value ($entry | ConvertTo-Json -Compress -Depth 4) -Encoding utf8
        # Over 2,500 lines, the newest 2,000 are kept: status and telemetry read the whole file. The lines
        # plan's gates read are kept too, wherever they are: frequent runs would otherwise push them out.
        $kept = @(Get-Content -LiteralPath $file)
        if ($kept.Count -gt 2500) {
            $newest = @($kept | Select-Object -Last 2000)
            $head = @(Select-GateHistory @($kept | Select-Object -First ($kept.Count - 2000)))
            [System.IO.File]::WriteAllLines($file, [string[]]@(@($head) + @($newest)))
        }
    } catch {
        # History is a convenience; a read-only project must not fail the run.
        Write-RunLog "[hyperdot] Could not record the run in ${file}: $_"
    }
    $script:HistoryCommand = $null
    $script:HistoryTestRun = $null
}

# -Json: stdout carries exactly one JSON document (schema "hyperdot/1"); every log line goes to stderr.
# Functions add their part with Set-JsonField; the entry point prints the result at the end.
$script:JsonMode = $false
$script:JsonDoc = [ordered]@{}

function Enable-JsonMode([string]$Command) {
    $script:JsonMode = $true
    $script:JsonDoc = [ordered]@{ schema = 'hyperdot/1'; command = $Command; ok = $true }
}
function Set-JsonField([string]$Name, $Value) { if ($script:JsonMode) { $script:JsonDoc[$Name] = $Value } }
# Set by a command that runs Godot on the project: adds what the run changed in the game's files (Get-NewProjectChanges).
$script:ChangeProbe = $null
function Write-JsonResult {
    if ($script:RunLogPath) { Set-JsonField log $script:RunLogPath }
    if ($script:ChangeProbe) { & $script:ChangeProbe }
    if ($script:JsonMode) { [Console]::Out.WriteLine(($script:JsonDoc | ConvertTo-Json -Depth 8)) }
}

# Code is a stable, machine-readable reason: callers can branch on it, while Message is for people.
# A command made of other commands' checks (deck) sets $script:CatchStops while it runs one of them: a stop is then thrown
# as an exception carrying its code (Data['HyperdotCode']), so that command can record the part and go on to the next.
$script:CatchStops = $false
function Stop-GodotCi([string]$Message, [string]$Code = 'failed') {
    Add-KitCoverage "error:$Code"
    if ($script:CatchStops) {
        $stop = [System.Exception]::new($Message)
        $stop.Data['HyperdotCode'] = $Code
        throw $stop
    }
    Write-Console "[hyperdot] ERROR: $Message" -ForegroundColor Red
    if ($script:RunLogPath -and $script:QuietMode) { Write-Console "[hyperdot] Full log: $script:RunLogPath" }
    Add-RunHistory $false $Code
    if ($script:JsonMode) {
        $script:JsonDoc['ok'] = $false
        $script:JsonDoc['error'] = [ordered]@{ code = $Code; message = $Message }
        Write-JsonResult
    }
    exit 1
}

# Takes the comments out of an object of a game's config file: keys that start with "$" ("$comment"), as in data.json.
function Remove-CommentKeys([System.Collections.IDictionary]$Table) {
    foreach ($key in @($Table.Keys)) { if ("$key".StartsWith('$')) { $Table.Remove($key) } }
}

# A number setting of a game's config file as a double: 0 or more, plain or in quotes ("9"). Anything else stops with the file
# and the setting named: the tools read a word or null as 0, which switches a limit off and passes (#530).
function ConvertTo-SettingNumber($Value, [string]$File, [string]$Name) {
    $number = 0.0
    if (($Value -is [string] -or $Value -is [System.ValueType]) -and $Value -isnot [bool] -and
        [double]::TryParse([string]::Format([cultureinfo]::InvariantCulture, '{0}', $Value), [System.Globalization.NumberStyles]::Float, [cultureinfo]::InvariantCulture, [ref]$number) -and
        [double]::IsFinite($number) -and $number -ge 0) { return $number }
    Stop-GodotCi "${File}: ""$Name"" must be a number, 0 or more, not $(ConvertTo-Json -InputObject $Value -Depth 10 -Compress)" 'invalid-arguments'
}

# Collapsible log groups on GitHub Actions, plain headers elsewhere.
function Start-LogGroup([string]$Title) {
    if ($script:QuietMode) { Write-RunLog "== $Title ==" }
    elseif ($env:GITHUB_ACTIONS) { Write-Console "::group::$Title" } else { Write-Console "== $Title ==" }
}
function Stop-LogGroup { if ($env:GITHUB_ACTIONS -and -not $script:QuietMode) { Write-Console '::endgroup::' } }

# Runs a program, streaming its output (stdout and stderr) to the console (the run log only, with -Quiet) and, if given,
# a log file. Returns the exit code instead of throwing, so callers decide what a failure means.
# Seconds a program may run before it counts as hung (a deadlock, an await that never resumes). Without a limit a hung
# Godot stalls a local run, and the agent waiting on it, forever. HYPERDOT_TIMEOUT overrides it; 0 turns it off.
function Get-ProcessTimeout {
    if (-not $env:HYPERDOT_TIMEOUT) { return 1800 }
    $seconds = 0
    if (-not [int]::TryParse($env:HYPERDOT_TIMEOUT, [ref]$seconds) -or $seconds -lt 0) {
        Stop-GodotCi "HYPERDOT_TIMEOUT must be a whole number of seconds: $env:HYPERDOT_TIMEOUT" 'invalid-arguments'
    }
    return $seconds
}

# Every program the kit starts gets HYPERDOT_RUN=1 in its environment, so a game can tell a kit run (tests, flows, shot,
# clip, audio -Mix, soak, export -Run of a release build, dotnet test) from a player's and keep away from the player's saves
# and settings: OS.GetEnvironment("HYPERDOT_RUN") (issue 309). An environment variable rather than an argument: it reaches
# the processes dotnet test and gdUnit4 start, and cannot clash with the user arguments games and the kit's tools read.
# Set on each child's start info, never on the kit's own process, so a shell that ran the kit does not keep it.
$script:KitRunVariable = 'HYPERDOT_RUN'
function Set-KitRunEnvironment([System.Diagnostics.ProcessStartInfo]$StartInfo) {
    $StartInfo.Environment[$script:KitRunVariable] = '1'
}

# Ties the programs the kit starts to the kit's own life (#462): when the kit's pwsh ends in a way that skips its finally
# blocks (an agent stopping it with TaskStop, a kill), they and their children end too, instead of holding memory and the
# display. Open-KitTie before the program starts, Register-KitChild once it has, Unregister-KitChild after it has ended.
# Windows: the kit's own process is in a job that ends everything in it when the kit's process ends, while a tied program
# runs (tools/KitJob.cs); a child is in the job from its creation, so none of its children can start outside it.
# Linux and macOS: a small sh watchdog polls the kit's PID each second and kills the program's tree once the kit is gone, and
# exits by itself when the program does. None of this ever fails the run: without it, a NOTE says so once.
$script:KitTieNoted = $false
function Write-KitTieNote([string]$Reason) {
    if ($script:KitTieNoted) { return }
    $script:KitTieNoted = $true
    Write-CiLog "NOTE: the programs the kit starts are not tied to its life ($Reason): if the kit is killed, end them by hand"
}
function Open-KitTie {
    $tie = [pscustomobject]@{ Job = $false; Watch = $null }
    if (-not $IsWindows) { return $tie }
    try {
        if (-not ('GodotCi.KitJob' -as [type])) { Add-Type -Path (Join-Path $PSScriptRoot '../tools/KitJob.cs') }
        $reason = [GodotCi.KitJob]::Enter()
        if ($reason) { Write-KitTieNote $reason } else { $tie.Job = $true }
    } catch { Write-KitTieNote $_.Exception.Message }
    return $tie
}
function Register-KitChild($Tie, [System.Diagnostics.Process]$Process) {
    if ($null -eq $Tie -or $IsWindows) { return }
    # The tree is killed children first, so none is handed to init before it is found; without pgrep (a minimal container),
    # Linux lists a process's children in /proc.
    $watch = 'end() { for c in $(pgrep -P "$1" 2>/dev/null || cat /proc/"$1"/task/*/children 2>/dev/null); do end "$c"; done; kill -9 "$1" 2>/dev/null; }
while kill -0 "$1" 2>/dev/null; do kill -0 "$2" 2>/dev/null || exit 0; sleep 1; done
end "$2"'
    try {
        $info = [System.Diagnostics.ProcessStartInfo]::new('/bin/sh')
        foreach ($argument in @('-c', $watch, 'hyperdot-watch', "$PID", "$($Process.Id)")) { $info.ArgumentList.Add($argument) }
        $info.UseShellExecute = $false
        # Its own pipes, never the kit's stdout: an inherited one would keep a -Json reader waiting after the kit is gone.
        $info.RedirectStandardInput = $true
        $info.RedirectStandardOutput = $true
        $info.RedirectStandardError = $true
        $Tie.Watch = [System.Diagnostics.Process]::Start($info)
    } catch { Write-KitTieNote "no watchdog: $($_.Exception.Message)" }
}
# Unties a program that has ended: on Windows, once no tied program runs, what one left running on purpose (a build server)
# lives on; elsewhere the watchdog ends (it would within a second anyway; this keeps a reused PID out of its reach). Once only.
function Unregister-KitChild($Tie) {
    if ($null -eq $Tie) { return }
    if ($Tie.Job) { $Tie.Job = $false; [GodotCi.KitJob]::Leave() }
    if ($Tie.Watch) {
        try { if (-not $Tie.Watch.HasExited) { $Tie.Watch.Kill() } } catch [System.InvalidOperationException] { Write-Verbose 'It exited meanwhile.' }
        $Tie.Watch.Dispose()
        $Tie.Watch = $null
    }
}

# Runs a program, shows (or logs) stdout and stderr line by line, and returns its exit code. A program that outlives
# Get-ProcessTimeout is stopped with its child processes and returns 124, the exit code of coreutils' timeout.
# -DoneLine (a regex) is the line after which the program has nothing left to do: from the first line that matches it,
# the program gets -DoneGraceSec more to exit, then it is stopped with its children as on a timeout and returns 124 (#461:
# a scene that blocks Godot's shutdown would otherwise hold the run for the whole time limit). -AbortLine (a regex) is the
# line from which the run can never finish: the program is stopped at once and 125 is returned (#731: a GUT release that
# does not run on the Godot errors in its own scripts before any test runs, and would otherwise hold the run for the whole
# time limit); a line matching -DoneLine first wins, as the program was done. $script:LastLoggedRun says
# how the last run ended: Pid, DoneSeen, Aborted, StoppedAfterDone (true when the grace ran out) and GraceSec. -Environment adds
# variables to the program's environment only (the kit's own is left as it is). -TimeoutSec is a time limit of its own for a
# program known to be short; HYPERDOT_TIMEOUT, when set, goes before it.
$script:LastLoggedRun = $null
function Invoke-Logged {
    param([string]$FilePath, [string[]]$ArgumentList = @(), [string]$LogFile, [string]$DoneLine, [string]$AbortLine, [int]$DoneGraceSec = 10, [hashtable]$Environment = @{}, [int]$TimeoutSec = 0, [int]$OwnLimitSec = 0)
    $show = if ($script:QuietMode) { { Write-RunLog $_ } } else { { Write-Console $_ } }
    $command = @(Get-Command $FilePath -CommandType Application -ErrorAction SilentlyContinue)
    if ($command.Count -eq 0) { Stop-GodotCi "Program not found: $FilePath" }
    $info = [System.Diagnostics.ProcessStartInfo]::new($command[0].Source)
    foreach ($argument in $ArgumentList) { $info.ArgumentList.Add($argument) }
    $info.UseShellExecute = $false
    Set-KitRunEnvironment $info
    foreach ($name in $Environment.Keys) { $info.Environment[$name] = "$($Environment[$name])" }
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = [System.Text.UTF8Encoding]::new($false)
    $info.StandardErrorEncoding = [System.Text.UTF8Encoding]::new($false)
    $timeout = if ($OwnLimitSec -gt 0) { $OwnLimitSec } elseif ($TimeoutSec -gt 0 -and -not $env:HYPERDOT_TIMEOUT) { $TimeoutSec } else { Get-ProcessTimeout }
    $writer = if ($LogFile) { [System.IO.StreamWriter]::new($LogFile, $false, [System.Text.UTF8Encoding]::new($false)) }
    # Tied before it starts: on Windows the job is ready, so the program and anything it starts are in it from the first instant.
    $tie = Open-KitTie
    try { $process = [System.Diagnostics.Process]::Start($info) }
    catch { Unregister-KitChild $tie; if ($writer) { $writer.Dispose() }; throw }
    Register-KitChild $tie $process
    $run = [pscustomobject]@{ Pid = $process.Id; DoneSeen = $false; Aborted = $false; StoppedAfterDone = $false; GraceSec = $DoneGraceSec }
    $script:LastLoggedRun = $run
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    # When the program is stopped, in ms on the clock: the time limit, moved earlier by the grace after the done line; none: MaxValue.
    # Plain arithmetic, as it is read once per line of output.
    $doneAtMs = -1
    $deadlineMs = if ($timeout -gt 0) { [long]$timeout * 1000 } else { [long]::MaxValue }
    $readers = @($process.StandardOutput, $process.StandardError)
    $pending = @($readers[0].ReadLineAsync(), $readers[1].ReadLineAsync())
    $timedOut = $false
    $aborted = $false
    try {
        while ($null -ne $pending[0] -or $null -ne $pending[1]) {
            $wait = 1000
            if ($deadlineMs -ne [long]::MaxValue) {
                $left = $deadlineMs - $clock.ElapsedMilliseconds
                if ($left -le 0) { $timedOut = $true; break }
                $wait = [Math]::Min($wait, $left)
            }
            $open = @(foreach ($i in 0, 1) { if ($null -ne $pending[$i]) { $i } })
            $tasks = [System.Threading.Tasks.Task[]]@(foreach ($i in $open) { $pending[$i] })
            $done = [System.Threading.Tasks.Task]::WaitAny($tasks, [int]$wait)
            if ($done -lt 0) {
                # A child the program started (a build server) can keep the pipes open after the program itself exits.
                if ($process.HasExited) { break }
                continue
            }
            $stream = $open[$done]
            $line = $pending[$stream].Result
            if ($null -eq $line) { $pending[$stream] = $null; continue }
            $pending[$stream] = $readers[$stream].ReadLineAsync()
            if ($writer) { $writer.WriteLine($line) }
            $line | ForEach-Object $show
            if ($DoneLine -and $doneAtMs -lt 0 -and $line -match $DoneLine) {
                $doneAtMs = $clock.ElapsedMilliseconds; $run.DoneSeen = $true
                $deadlineMs = [Math]::Min($deadlineMs, $doneAtMs + [long]$DoneGraceSec * 1000)
            }
            # A line from which the run can never finish (#731): stop the program at once, with its children, instead of
            # holding the run for the whole time limit. Only before the done line: a program that said it was done is
            # left to the grace above, however its last words read.
            if ($AbortLine -and $doneAtMs -lt 0 -and $line -match $AbortLine) {
                $aborted = $true; $run.Aborted = $true
                try { $process.Kill($true) } catch [System.InvalidOperationException] { Write-Verbose 'It exited meanwhile.' }
                if ($writer) { $writer.WriteLine("[hyperdot] $FilePath was stopped at a line matching $AbortLine") }
                break
            }
        }
        # Both pipes can close while the program runs on (it redirected its output elsewhere): wait only for the time left, and at
        # least a moment, so a program that closed its pipes as it exited, right at the limit, is not taken for one still running.
        if (-not $timedOut -and -not $aborted -and $deadlineMs -ne [long]::MaxValue) {
            $left = [Math]::Max(250, $deadlineMs - $clock.ElapsedMilliseconds)
            if (-not $process.WaitForExit([int][Math]::Min([int]::MaxValue, $left))) { $timedOut = $true }
        }
        if ($timedOut) {
            try { $process.Kill($true) } catch [System.InvalidOperationException] { Write-Verbose 'It exited meanwhile.' }
            # Stopped by the grace when it ran out before the time limit would have.
            $run.StoppedAfterDone = $doneAtMs -ge 0 -and ($timeout -le 0 -or $doneAtMs + $DoneGraceSec * 1000 -lt $timeout * 1000)
            $message = if ($run.StoppedAfterDone) {
                "[hyperdot] $FilePath printed that it was done but was still running $DoneGraceSec s later, and was stopped"
            } else { "[hyperdot] $FilePath was still running after $timeout s and was stopped$(if ($OwnLimitSec -le 0) { ' (raise HYPERDOT_TIMEOUT if it needs longer)' })" }
            if ($writer) { $writer.WriteLine($message) }
            if ($OwnLimitSec -le 0) { Write-Console $message -ForegroundColor $(if ($run.StoppedAfterDone) { 'Yellow' } else { 'Red' }) }
        }
    } finally {
        if ($writer) { $writer.Dispose() }
    }
    $process.WaitForExit()
    Unregister-KitChild $tie
    if ($timedOut) { return 124 }
    if ($aborted) { return 125 }
    return $process.ExitCode
}

# A time limit for a read-only command (status, plan, doctor), set by -TimeoutSec: every step that can wait on something outside the script (git, gh,
# a long folder walk) is bounded by what is left of it, and a step that ran out is skipped and listed in the result's "partial" field, with
# what it was waiting for, so a hang on one thing (an editor holding git, a GitHub call) costs the limit and not the whole run.
# -CallShare (doctor, #513): the share of the limit one outside program may take, so that a hung git or Godot leaves time for the checks
# that need neither; once a git call has outlived it, the git calls after it are skipped.
$script:CommandDeadline = $null
$script:GitHung = $false
$script:CutWalks = 0   # folder walks (Find-ProjectFiles) the limit stopped midway
$script:PartialSteps = [System.Collections.Generic.List[object]]::new()
function Set-CommandDeadline([int]$Seconds, [double]$CallShare = 1) {
    $script:PartialSteps.Clear()
    $script:GitHung = $false
    $script:CommandDeadline = if ($Seconds -gt 0) { [pscustomobject]@{ Seconds = $Seconds; CallShare = $CallShare; Clock = [System.Diagnostics.Stopwatch]::StartNew() } } else { $null }
}
# Milliseconds left, 0 when the limit has passed, $null without a limit.
function Get-DeadlineLeftMs {
    if (-not $script:CommandDeadline) { return $null }
    return [long][Math]::Max(0, $script:CommandDeadline.Seconds * 1000 - $script:CommandDeadline.Clock.ElapsedMilliseconds)
}
function Test-DeadlinePassed { $left = Get-DeadlineLeftMs; return ($null -ne $left -and $left -le 0) }
# Notes a step that was cut short or skipped; the same step is listed once.
function Add-PartialStep([string]$Step, [string]$WaitingOn) {
    if (@($script:PartialSteps | Where-Object { $_.step -eq $Step }).Count -gt 0) { return }
    $script:PartialSteps.Add([ordered]@{ step = $Step; waitingOn = $WaitingOn })
}
function Test-PartialStep([string]$Step) { return @($script:PartialSteps | Where-Object { $_.step -eq $Step }).Count -gt 0 }
# The result's "partial" field: $null when nothing was cut short.
function Get-PartialResult {
    if ($script:PartialSteps.Count -eq 0) { return $null }
    $share = $script:CommandDeadline.CallShare
    $ranOut = "The time limit (-TimeoutSec $($script:CommandDeadline.Seconds)$(if ($share -lt 1) { "; one outside call may take $([int]($share * 100))% of it, but at least 2 s, within the limit" })) ran out"
    return [ordered]@{ reason = 'timeout'; timeoutSec = $script:CommandDeadline.Seconds
        skipped = @($script:PartialSteps); note = "${ranOut}: the facts below are what was gathered; raise -TimeoutSec, or run the command again once what it waited for answers" }
}

# Runs a program for its output, bounded by what is left of the command's time limit (none: it waits as long as the program runs). Returns
# Lines (stdout, with stderr after it when $MergeStderr), the exit code, and TimedOut: a program that outlives the limit is stopped with its
# children and returns 124, and so does one that exits while a child it left behind keeps its output open; with the limit already passed nothing is started. Never throws for a missing program: Code is 127.
function Invoke-ExternalBounded([string]$FilePath, [string[]]$ArgumentList = @(), [switch]$MergeStderr) {
    if (Test-DeadlinePassed) { return [pscustomobject]@{ Lines = @(); Code = 124; TimedOut = $true } }
    $command = @(Get-Command $FilePath -CommandType Application -ErrorAction SilentlyContinue)
    if ($command.Count -eq 0) { return [pscustomobject]@{ Lines = @(); Code = 127; TimedOut = $false } }
    $info = [System.Diagnostics.ProcessStartInfo]::new($command[0].Source)
    foreach ($argument in $ArgumentList) { $info.ArgumentList.Add($argument) }
    $info.UseShellExecute = $false
    Set-KitRunEnvironment $info
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = [System.Text.UTF8Encoding]::new($false)
    $info.StandardErrorEncoding = [System.Text.UTF8Encoding]::new($false)
    $process = [System.Diagnostics.Process]::Start($info)
    $out = $process.StandardOutput.ReadToEndAsync()
    $err = $process.StandardError.ReadToEndAsync()
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $left = Get-DeadlineLeftMs
    # At least 2 s: a share of a short limit is less than a git that works takes on a busy machine.
    if ($null -ne $left) { $left = [Math]::Min($left, [Math]::Max(2000, [long]($script:CommandDeadline.Seconds * 1000 * $script:CommandDeadline.CallShare))) }
    $exited = if ($null -eq $left) { $process.WaitForExit(); $true } else { $process.WaitForExit([int][Math]::Min([int]::MaxValue, $left)) }
    if (-not $exited) {
        try { $process.Kill($true) } catch [System.InvalidOperationException] { Write-Verbose 'It exited meanwhile.' }
        $process.WaitForExit()
        return [pscustomobject]@{ Lines = @(); Code = 124; TimedOut = $true }
    }
    $process.WaitForExit()
    # The reads finish once the pipes close, which a child left running in the background can put off for good.
    if ($null -ne $left) {
        $rest = [int][Math]::Min([int]::MaxValue, [Math]::Max(100, $left - $clock.ElapsedMilliseconds))
        if (-not [System.Threading.Tasks.Task]::WaitAll([System.Threading.Tasks.Task[]]@($out, $err), $rest)) { return [pscustomobject]@{ Lines = @(); Code = 124; TimedOut = $true } }
    }
    $text = $out.GetAwaiter().GetResult()
    if ($MergeStderr) { $text += $err.GetAwaiter().GetResult() }
    return [pscustomobject]@{ Lines = @($text -split "`r?`n" | Where-Object { $_ -ne '' }); Code = $process.ExitCode; TimedOut = $false }
}

# git in $Dir, bounded by the command's time limit; a call that ran out is noted as a partial step ($What names the step, the git
# subcommand is what it waited for). Returns the same object as Invoke-ExternalBounded.
function Invoke-GitBounded([string]$Dir, [string[]]$GitArgs, [string]$What) {
    if ($script:GitHung) { Add-PartialStep $What "git $($GitArgs[0]) (not run: an earlier git call hung)"; return [pscustomobject]@{ Lines = @(); Code = 124; TimedOut = $true } }
    # Past the limit nothing is started, so git is not to blame.
    if ($script:CommandDeadline -and $script:CommandDeadline.CallShare -lt 1 -and (Test-DeadlinePassed)) {
        Add-PartialStep $What "the time limit, before git $($GitArgs[0]) was run"
        return [pscustomobject]@{ Lines = @(); Code = 124; TimedOut = $true }
    }
    $result = Invoke-ExternalBounded 'git' (@('-C', $Dir) + $GitArgs)
    if ($result.TimedOut) {
        Add-PartialStep $What "git $($GitArgs[0])"
        # One the limit itself cut short may have been about to answer; what follows is skipped for the limit.
        $script:GitHung = $script:CommandDeadline.CallShare -lt 1 -and -not (Test-DeadlinePassed)
    }
    return $result
}

# Godot 4.7's C# asks for .NET 8 (4.8's for .NET 10) with rollForward LatestMajor (GodotSharp/Api/*/GodotPlugins.runtimeconfig.json), so a Godot
# the kit starts runs on the newest .NET runtime installed. On .NET 11 (GitHub's ubuntu-26.04 image 20261111) godottest under
# coverlet hit a CLR assert at shutdown, "Attempt to reattach detached thread" (ebr.cpp:144), after every test passed (#264).
# DOTNET_ROLL_FORWARD=Major, which takes precedence over the runtimeconfig's setting (seen in the host trace), keeps the runtime Godot was built for when it is
# installed and still allows the lowest newer major when it is not. Every process the kit starts inherits it; a value the user
# set is kept. Returns the value in force.
# A game whose csproj targets a newer .NET than its Godot was built for (net10.0 on Godot 4.7) cannot load its assembly on Godot's own
# (#612): $Target, the .NET major the game targets, then gets LatestMajor when Major would pick an older one. Without a runtime newer
# than the target LatestMajor is the target's. With one it would be that newer one, so Major stays when it already reaches the
# target, as it does when no older runtime from Godot's own up is installed.
$script:KitRollForward = $null
function Set-DotnetRollForward([int]$Godot = 0, [int]$Target = 0) {
    # A value that is not the one set here before is the user's.
    if ($env:DOTNET_ROLL_FORWARD -and $env:DOTNET_ROLL_FORWARD -cne $script:KitRollForward) { return $env:DOTNET_ROLL_FORWARD }
    $value = 'Major'
    if ($Target -gt $Godot) {
        $installed = @(Get-DotnetRuntimeMajors | Where-Object { $_ -ge $Godot } | Sort-Object)
        $reached = $installed.Count -gt 0 -and $installed[-1] -gt $Target -and $installed[0] -ge $Target
        if (-not $reached) { $value = 'LatestMajor' }
    }
    $script:KitRollForward = $value
    $env:DOTNET_ROLL_FORWARD = $value
    return $value
}
# The majors of the .NET runtimes installed; prereleases, which the roll-forward passes over, left out. None when dotnet does not
# start: a command that builds nothing goes on without it.
function Get-DotnetRuntimeMajors {
    if (-not (Get-Command dotnet -ErrorAction SilentlyContinue)) { return @() }
    try { $runtimes = Invoke-ExternalBounded 'dotnet' @('--list-runtimes') } catch {
        Write-CiLog "WARNING: dotnet does not start, so its runtimes are not known: $($_.Exception.Message)"
        return @()
    }
    return @(foreach ($line in $runtimes.Lines) { if ("$line" -match '^Microsoft\.NETCore\.App (?<m>\d+)\.[\d.]+ ') { [int]$Matches.m } })
}

# How the last Invoke-Logged run (one with -DoneLine) ended after its done line: $null when it exited by itself (with 0, or with an
# exit code of its own such as GUT's 1 for a failed test), or ended before the done line; then the exit code is the caller's to
# judge. Otherwise everything was printed and the run is judged on that, with a warning (#461, #471): Godot was stopped
# -DoneGraceSec after its done line (124) because something blocks the game's shutdown (a thread joined in _exit_tree), or, with
# -CrashToo (shot), it crashed on the way out; without it a crash stays the caller's to judge. $Done says what was done ("its last
# picture (after res://main.tscn)"), $Kept what the run keeps ("the pictures are kept"). The record is also added to
# $script:RunLateExits, which a test runner turns into a late-exit warning (runnerResults[].warnings). -AutoloadsOnly: a check
# that reads files with the game's autoloads loaded but plays nothing, so its late exit says nothing sure about players (#615).
$script:RunLateExits = [System.Collections.Generic.List[object]]::new()
function Get-LateExit([int]$Code, [string]$Done, [string]$Kept, [switch]$CrashToo, [switch]$AutoloadsOnly) {
    $run = $script:LastLoggedRun
    if (-not $run -or -not $run.DoneSeen -or -not ($Code -eq 124 -or ($CrashToo -and (Test-GodotCrashCode $Code)))) { return $null }
    $stopped = $Code -eq 124
    $message = if ($stopped) {
        "Godot did not exit within $($run.GraceSec) s of $Done and was stopped; $Kept. Something blocks the game's shutdown, such as a thread joined in _exit_tree: " +
            $(if ($AutoloadsOnly) { "this check loads the game's autoloads but does not play the game, so only a run of the game (the smoke runner) can tell whether a player quitting waits too" }
                else { 'a player quitting waits for it too' })
    } else { "Godot crashed (exit $Code) after $Done; $Kept. The game fails on the way out: a player quitting hits it too" }
    $late = [ordered]@{ graceSec = $run.GraceSec; stopped = $stopped; exitCode = $(if ($stopped) { $null } else { $Code }); message = $message }
    Write-CiLog "WARN: $message"
    $script:RunLateExits.Add($late)
    return $late
}

# Runs of the game itself (smoke, juice, playthrough, clip) go through tools/run.gd, which starts it as Godot does and
# prints "@@run done" in the last frame of --quit-after, given to it as HYPERDOT_RUN_FRAMES (Invoke-Logged -Environment), or
# "@@run done early <frame>" as the game quits before that: the run's done line (#471, #495).
$script:RunDoneLine = '^@@run done( early \d+)?$'
# The frame at which the game quit by itself, from its log; $null when it ran to its last frame. Godot tells nobody the exit
# code it was asked for until it has exited, so when the kit has to stop such a game that code is lost.
function Get-RunQuitFrame([string]$Log) {
    foreach ($line in @(Get-Content -LiteralPath $Log)) { if ($line -match '^@@run done early (\d+)$') { return [int]$Matches[1] } }
    return $null
}
# A game that ends on purpose before -Frames (a bot's run) prints this line before it quits. The game says it, not a switch of the
# kit's: a switch would also pass the failed start-up check that quits the same run (#532).
$script:QuitByDesignLine = '[Run] quit by design'
function Test-QuitByDesign([string]$Log) {
    return @(Get-Content -LiteralPath $Log | Where-Object { $_.TrimStart().StartsWith($script:QuitByDesignLine, [StringComparison]::Ordinal) }).Count -gt 0
}
# What the late exit of a run came after, for Get-LateExit's message.
function Get-RunEnd([string]$Log) {
    $frame = Get-RunQuitFrame $Log
    return $(if ($null -eq $frame) { 'the last frame' } else { "quitting by itself at frame $frame, with an exit code the kit cannot know," })
}
# The arguments that do it. A game with a main loop of its own (application/run/main_loop_type) keeps it: when it is a GDScript
# class on SceneTree, a small script that extends it adds the same marker (tools/run_marker.gd), and the main scene is named,
# as Godot loads none by itself for a script. $Scene is the scene the caller adds after these arguments. Another main loop (C#,
# a GDExtension, one that is no SceneTree) runs as it is: no done line, so a blocked shutdown holds it until the time limit.
function Get-RunWrapperArgs([string]$ProjectDir, [string]$Scene) {
    $tool = { param([string]$Name) (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot "../tools/$Name")).Path -replace '\\', '/' }
    $settings = Join-Path $ProjectDir 'project.godot'
    $text = if (Test-Path -LiteralPath $settings) { Get-Content -LiteralPath $settings -Raw } else { '' }
    if ($text -notmatch '(?m)^run/main_loop_type="(?!SceneTree")(?<c>[^"]*)"') { return @('-s', (& $tool 'run.gd')) }
    $class = $Matches.c
    $main = if ($Scene) { $Scene } elseif ($text -match '(?m)^run/main_scene="(?<s>[^"]+)"' -and $text -notmatch '(?m)^run/main_scene\.') { $Matches.s } else { '' }
    if (-not $main -or -not (Test-GDScriptSceneTree $ProjectDir $class)) { return @() }
    # Godot 4.4 runs no scene at all for a uid:// on the command line, so the scene goes by its path.
    if (-not $Scene -and $main -like 'uid://*') {
        $main = Find-SceneByUid $ProjectDir $main
        if (-not $main) { return @() }
    }
    # A member, not an _init: GDScript would skip the game's own _init for it, and super() does not parse when there is none.
    $file = Join-Path $ProjectDir '.godot/hyperdot-run-loop.gd'
    Set-Content -LiteralPath $file -Encoding utf8NoBOM -Value @("extends $class", '', '@warning_ignore("unsafe_method_access", "unused_private_class_variable")', "var _hyperdot_marker: Node = load(`"$(& $tool 'run_marker.gd')`").new().watch(root)")
    return @('-s', ((Resolve-Path -LiteralPath $file).Path -replace '\\', '/')) + $(if (-not $Scene) { @($main) })
}

# The GDScript warnings Godot leaves off that the kit's own scripts would give: they leave types out where GDScript infers them.
$script:KitScriptWarnings = @('untyped_declaration', 'inferred_declaration', 'unsafe_property_access', 'unsafe_method_access', 'unsafe_cast', 'unsafe_call_argument', 'return_value_discarded')

$script:TempScripts = $null
# The path of a script in tools/ to start Godot with. Godot holds it to the project's GDScript warnings, although it is not
# in the project, so in a game that treats one of the warnings above as an error it would not compile (#599). Such a game
# gets a copy of the kit's scripts that ignores the warnings it raised, in the kit's own folder and never in the game's.
function Get-GodotTool([string]$Name, [string]$ProjectDir) {
    # The placement runner's check is a template, because a game's own tests can copy it.
    $files = @(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot '../tools') -Filter '*.gd' -File) + @(Get-Item -LiteralPath (Join-Path $PSScriptRoot '../templates/placement_check.gd') -Force)
    $tool = @($files | Where-Object Name -CEQ $Name)[0].FullName
    $raised = @(foreach ($file in 'project.godot', 'override.cfg') {
            $settings = Join-Path $ProjectDir $file
            if (-not (Test-Path -LiteralPath $settings)) { continue }
            foreach ($m in [regex]::Matches((Get-Content -LiteralPath $settings -Raw), '(?m)^gdscript/warnings/(?<name>\w+)(\.\w+)*\s*=\s*2\s*$')) { $m.Groups['name'].Value }
        })
    $ignored = @($script:KitScriptWarnings | Where-Object { $_ -in $raised })
    if (-not $ignored.Count) { return $tool -replace '\\', '/' }
    # Named after what is in it: another kit or other warnings get a folder of their own, and a folder in place is complete.
    $line = "@warning_ignore_start(`"$($ignored -join '", "')`")"
    $scripts = [ordered]@{}
    foreach ($file in @($files | Sort-Object Name)) {
        # In place of the first comment, so the line numbers in an error stay right.
        $scripts[$file.Name] = [regex]::new('(?m)^#[^\r\n]*').Replace([System.IO.File]::ReadAllText($file.FullName), $line, 1)
    }
    $bytes = [System.Text.Encoding]::UTF8.GetBytes(($scripts.Keys | ForEach-Object { "$_`n$($scripts[$_])" }) -join "`n")
    $hash = [System.Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($bytes)).Substring(0, 16).ToLowerInvariant()
    $dir = Join-Path (Get-ToolsDir) "scripts/$hash"
    if (-not (Test-Path -LiteralPath $dir)) {
        $new = "$dir-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
        try { [void][System.IO.Directory]::CreateDirectory($new) }
        catch {
            # The kit's folder cannot be written to: a copy for this run, which Remove-TempScripts deletes.
            if (-not $script:TempScripts) { $script:TempScripts = Join-Path ([System.IO.Path]::GetTempPath()) "hyperdot-scripts-$([guid]::NewGuid().ToString('N'))" }
            $dir = Join-Path $script:TempScripts $hash
            $new = "$dir-new"
            if (-not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $new -Force) }
        }
    }
    if (-not (Test-Path -LiteralPath $dir)) {
        foreach ($file in $scripts.Keys) { [System.IO.File]::WriteAllText((Join-Path $new $file), $scripts[$file]) }
        try { [System.IO.Directory]::Move($new, $dir) }
        catch {
            # Another run was first.
            Remove-Item -LiteralPath $new -Recurse -Force
            if (-not (Test-Path -LiteralPath $dir)) { throw }
        }
    }
    return (Resolve-Path -LiteralPath (Join-Path $dir $Name)).Path -replace '\\', '/'
}

# At the end of a run: the copies it made because the kit's own folder cannot be written to.
function Remove-TempScripts {
    if ($script:TempScripts) { Remove-Item -LiteralPath $script:TempScripts -Recurse -Force -ErrorAction SilentlyContinue; $script:TempScripts = $null }
}

# The res:// path of the text scene whose header has this uid; '' when none has (a binary scene).
function Find-SceneByUid([string]$ProjectDir, [string]$Uid) {
    foreach ($file in @(Find-ProjectFiles $ProjectDir '*.tscn')) {
        $first = @(Get-Content -LiteralPath $file.FullName -TotalCount 1)
        if ($first.Count -and "$($first[0])".Contains("uid=`"$Uid`"")) {
            return 'res://' + ([System.IO.Path]::GetRelativePath($ProjectDir, $file.FullName) -replace '\\', '/')
        }
    }
    return ''
}

# Whether a class_name is a GDScript class on SceneTree, directly or through other GDScript classes, by the list Godot keeps of
# the project's classes. A constructor that takes arguments cannot be extended blindly, so it does not count.
function Test-GDScriptSceneTree([string]$ProjectDir, [string]$Class) {
    $cache = Join-Path $ProjectDir '.godot/global_script_class_cache.cfg'
    if (-not (Test-Path -LiteralPath $cache)) { return $false }
    $classes = @{}
    foreach ($m in [regex]::Matches((Get-Content -LiteralPath $cache -Raw), '\{[^{}]*\}')) {
        $entry = @{}
        foreach ($p in [regex]::Matches($m.Value, '"(?<k>base|class|language|path)": &?"(?<v>[^"]*)"')) { $entry[$p.Groups['k'].Value] = $p.Groups['v'].Value }
        if ($entry['class']) { $classes[$entry['class']] = $entry }
    }
    foreach ($step in 1..20) {
        if ($Class -ceq 'SceneTree') { return $true }
        if (-not $classes.ContainsKey($Class) -or $classes[$Class]['language'] -ne 'GDScript') { return $false }
        $script = Join-Path $ProjectDir ("$($classes[$Class]['path'])" -replace '^res://', '')
        if (-not (Test-Path -LiteralPath $script) -or (Get-Content -LiteralPath $script -Raw) -match '(?m)^func _init\(\s*[^\s)]') { return $false }
        $Class = $classes[$Class]['base']
    }
    return $false
}

# True for an exit code that is a crash: 128 and up is a signal (134 is an abort), a negative one is a Windows NTSTATUS code.
function Test-GodotCrashCode([int]$Code) { return ($Code -ge 128 -or $Code -lt 0) }

# What a runner's exit code adds to the cases it judged: a failure, or a warning. A Godot that crashed after everything had been judged
# ($JudgedAll) is a crash in its shutdown (observed: exit 134, `FATAL: Condition "csharp_lang && !csharp_lang->script_bindings.is_empty()"`
# in the mono teardown, followed by hundreds of "Leaked unsafe reference" lines), nothing the change under test did: a warning with the FATAL
# line. A crash with something not judged, or with $ErrorsBefore (errors printed before the crash), still fails, and so does any other nonzero
# exit. $What names what was judged ('rule', 'flow'), for the message. A Godot the kit stopped a grace after its done line (Invoke-Logged
# -DoneLine, #471) had printed everything: it is judged as an exit with 0, and Get-LateExit records the late exit as a warning.
function Get-ShutdownCrashVerdict([int]$Code, [string[]]$Lines, [bool]$JudgedAll, [string[]]$ErrorsBefore, [string]$What) {
    if ($Code -eq 124 -and $script:LastLoggedRun -and $script:LastLoggedRun.DoneSeen) {
        $null = Get-LateExit $Code 'the end of its run' "every $What was judged" -AutoloadsOnly:($What -eq 'file')
        $Code = 0
    }
    if ($Code -eq 0) { return [pscustomobject]@{ Failure = (@($ErrorsBefore) -join "`n"); Warning = '' } }
    if ((Test-GodotCrashCode $Code) -and $JudgedAll -and @($ErrorsBefore).Count -eq 0) {
        $fatal = [array]::FindIndex($Lines, [Predicate[string]]{ param($l) $l -match 'FATAL:' })
        $line = if ($fatal -ge 0) { $Lines[$fatal].Trim() } else { 'no FATAL line in the log' }
        return [pscustomobject]@{ Failure = ''; Warning = "Godot crashed at shutdown (exit $Code) after every $What was judged: $line" }
    }
    return [pscustomobject]@{ Failure = "Godot exited with $Code"; Warning = '' }
}

# Deletes the file a crashed job wrote. A folder of that name is the job's only when it is a macOS .app; any other is somebody's own (#551).
function Remove-JobOutput([string]$Path) {
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return }
    if ((Test-Path -LiteralPath $Path -PathType Container) -and [System.IO.Path]::GetExtension($Path) -ne '.app') { return }
    Remove-Item -LiteralPath $Path -Recurse -Force
}

# Runs Godot for a job that is safe to repeat (an import, an export) and runs it again, up to twice, when Godot crashed:
# an exit code of 128 and up is a signal (observed: 134, an abort, on 4.7.2 when the import cache is stale and, 4 times
# in 23 headless runs, at shutdown after a finished export: `Parameter "singleton" is null`); on Windows a crash is a
# negative NTSTATUS code (observed: -1073741819, an access violation). An ordinary failure is never repeated, and a
# crash that happens every time still fails after the third run. -Output, the file the job writes, is deleted before a
# repeat, so a file left by the crashed run is never mistaken for the repeat's (Remove-JobOutput). Returns the last exit code and how many
# repeats ran.
function Invoke-GodotRetried {
    param([string[]]$ArgumentList, [string]$LogFile, [string]$What, [string]$Output, [string]$FilePath = $env:GODOT_BIN, [scriptblock]$BeforeRetry)
    $code = Invoke-Logged $FilePath $ArgumentList $LogFile
    $retries = 0
    while (($code -ge 128 -or $code -lt 0) -and $retries -lt 2) {
        $retries++
        Write-CiLog "Godot crashed during $What (exit $code); retry $retries of 2"
        Remove-JobOutput $Output
        if ($BeforeRetry) { & $BeforeRetry }
        $code = Invoke-Logged $FilePath $ArgumentList $LogFile
    }
    return [pscustomobject]@{ Code = $code; Retries = $retries }
}

# Runs a program and stops the whole run if it fails.
function Invoke-Checked {
    param([string]$FilePath, [string[]]$ArgumentList = @())
    $code = Invoke-Logged -FilePath $FilePath -ArgumentList $ArgumentList
    if ($code -ne 0) { Stop-GodotCi "$FilePath $($ArgumentList -join ' ') exited with $code" }
}

function Get-ToolsDir {
    if ($env:GODOT_TOOLS_DIR) { return $env:GODOT_TOOLS_DIR }
    $dir = Join-Path $HOME '.hyperdot'
    # Before Hyperdot the downloads lived in ~/.godot-ci: moved once, so Godot and .NET are not fetched again.
    $old = Join-Path $HOME '.godot-ci'
    if (-not (Test-Path -LiteralPath $dir) -and (Test-Path -LiteralPath $old)) {
        Move-Item -LiteralPath $old -Destination $dir
        Write-CiLog "Moved $old to $dir (the kit is now Hyperdot)"
    }
    return $dir
}

# Before Hyperdot the kit kept a game's run history and its GUT stamp under godot-ci names. Each is moved once to its new
# name, so the Stop hook, status and the failure delta keep the history, and an installed GUT stays the kit's own.
function Move-OldKitState([string]$ProjectDir) {
    $renames = @(
        @('.godot/godot-ci-history.jsonl', '.godot/hyperdot-history.jsonl'),
        @('addons/gut/.godot-ci-version', 'addons/gut/.hyperdot-version')
    )
    foreach ($rename in $renames) {
        $old = Join-Path $ProjectDir $rename[0]
        $new = Join-Path $ProjectDir $rename[1]
        if ((Test-Path -LiteralPath $old) -and -not (Test-Path -LiteralPath $new)) {
            Move-Item -LiteralPath $old -Destination $new
            Write-CiLog "Moved $($rename[0]) to $($rename[1]) (the kit is now Hyperdot)"
        }
    }
}

# Engine-internal messages that say nothing about the project. Extend per project with the
# HYPERDOT_IGNORE_ERRORS environment variable (a regex).
$script:KnownNoise = @(
    # The Android export plugin can read editor settings during headless shutdown (timing-dependent).
    'EditorSettings not instantiated yet when getting setting',
    # Seen once on a cold 4.7.2 import: a C++ engine singleton read during editor shutdown. No script or file is named.
    '^\s*ERROR: Parameter "singleton" is null\.$',
    # 4.7.2, with a window and the Dummy audio driver (bench, shot) or Movie Maker (audio -Mix): quitting while a sound
    # plays leaves its stream (an AudioStreamWAV) referenced at shutdown. Any game with music hits it; headless runs do not.
    '^\s*ERROR: \d+ resources? still in use at exit',
    # The godot-mcp editor bridge starts a server on a fixed port; with the editor open on the same project the port is taken.
    '^\s*ERROR: \[godot-mcp\] Failed to start server on 127\.0\.0\.1:\d+: Already in use',
    # 4.7.2 Android exports of a project without application/config/icon: the build uses Godot's icon. doctor warns.
    '^\s*ERROR: No project icon specified',
    # 4.5.1 .NET with an Android preset: the same settings read at shutdown as above, in other words.
    '^\s*ERROR: Condition "!EditorSettings::get_singleton\(\) \|\| ',
    # The headless renderer has no custom samplers: a shader that hands TEXTURE to its own function is fine with a display.
    '^\s*ERROR: Condition "!actions\.custom_samplers\.has\('
)

# Godot's own prefixes, matched case-sensitively (-cmatch): a game that prints "Error: no save file yet" is not an engine error.
$script:GodotErrorPattern = '^\s*(SCRIPT ERROR|SHADER ERROR|ERROR|USER ERROR):|Unhandled [Ee]xception|Failed to load script'

# One regex for the error lines to leave out: the known noise and HYPERDOT_IGNORE_ERRORS. An invalid HYPERDOT_IGNORE_ERRORS
# stops the run; -Lenient leaves it out instead (for the run history, which must never stop a run).
function Get-IgnoredErrorsRegex([switch]$Lenient) {
    $ignore = @($script:KnownNoise)
    if ($env:HYPERDOT_IGNORE_ERRORS) {
        $valid = $true
        try { [void][regex]::new($env:HYPERDOT_IGNORE_ERRORS) } catch { $valid = $false }
        if ($valid) { $ignore += $env:HYPERDOT_IGNORE_ERRORS }
        elseif (-not $Lenient) { Stop-GodotCi "HYPERDOT_IGNORE_ERRORS is not a valid regex: $env:HYPERDOT_IGNORE_ERRORS" 'invalid-arguments' }
    }
    return ($ignore | ForEach-Object { "(?:$_)" }) -join '|'
}

# A machine without Vulkan (a cloud runner under Xvfb): Godot 4.7.2 logs "Required Vulkan instance extension VK_KHR_surface
# not found" and a bare 'Condition "err != OK"' from drivers/vulkan/, then "switching to OpenGL 3" and draws with it. Those
# errors are the machine, not the project, but only when the switch is in the same log: on their own they are a real
# Vulkan failure. The bare condition is the Vulkan driver's only by its "at:" line, so both lines of each error go.
$script:RendererFallbackPattern = 'required Vulkan version, switching to OpenGL'
function Remove-RendererFallbackNoise([string[]]$Lines) {
    $clean = @($Lines | ForEach-Object { $_ -replace "`e\[[0-9;]*m", '' })
    if (-not @($clean | Where-Object { $_ -match $script:RendererFallbackPattern }).Count) { return $Lines }
    $kept = [System.Collections.Generic.List[string]]::new()
    for ($i = 0; $i -lt $clean.Count; $i++) {
        $next = if ($i + 1 -lt $clean.Count) { $clean[$i + 1] } else { '' }
        $isError = $clean[$i] -cmatch '^\s*ERROR:'
        if ($isError -and ($clean[$i] -match 'Required Vulkan instance extension VK_KHR_surface not found' -or $next -match '^\s+at: .*drivers[/\\]vulkan[/\\]')) {
            Write-CiLog "Ignored: $($clean[$i].Trim()) (no Vulkan on this machine; Godot switched to OpenGL 3)"
            if ($next -match '^\s+at: ') { $i++ }
            continue
        }
        $kept.Add($Lines[$i])
    }
    return $kept.ToArray()
}

# The renderer a windowed run drew with, from Godot's own line (Vulkan 1.x, OpenGL API, D3D12, Metal), and whether Godot
# fell back to OpenGL 3 because the machine has no Vulkan. Headless runs print no renderer line: driver is then null.
# The renderer line names the rendering method that drew (not the one asked for: without Vulkan, Forward+ and Mobile
# print Compatibility; Mobile prints "Forward Mobile", reported as Mobile) and the device, e.g. "Vulkan 1.3.280 - Forward+ - Using Device #0: NVIDIA - GeForce RTX 3060" or
# "OpenGL API 4.5 (Core Profile) Mesa 25.2.8 - Compatibility - Using Device: Mesa - llvmpipe (LLVM 20.1.2, 256 bits)".
function Get-RenderingInfo([string[]]$Lines) {
    $driver = $null; $method = $null; $device = $null
    foreach ($raw in $Lines) {
        $line = $raw -replace "`e\[[0-9;]*m", ''
        $found = if ($line -match '^Vulkan \d') { 'vulkan' } elseif ($line -match '^OpenGL API ') { 'opengl3' } elseif ($line -match '^D3D12 ') { 'd3d12' } elseif ($line -match '^Metal ') { 'metal' } else { $null }
        if (-not $found) { continue }
        $driver = $found
        if ($line -match ' - (?<method>Forward\+|Forward Mobile|Mobile|Compatibility) - Using Device(?: #\d+)?: (?<device>.+?)\s*$') {
            $method = if ($Matches.method -eq 'Forward Mobile') { 'Mobile' } else { $Matches.method }; $device = $Matches.device
        }
        break
    }
    $fallback = @($Lines | Where-Object { $_ -match $script:RendererFallbackPattern }).Count -gt 0
    return [ordered]@{ driver = $driver; method = $method; device = $device; fallbackFromVulkan = $fallback }
}

# Godot often exits 0 after printing errors, so builds, exports and smoke runs also scan the log.
# Returns the offending lines (empty when clean).
function Select-GodotErrors([string[]]$Lines) {
    $Lines = @(Remove-RendererFallbackNoise $Lines)
    $pattern = $script:GodotErrorPattern
    $ignoreRegex = Get-IgnoredErrorsRegex
    $errors = @()
    foreach ($raw in $Lines) {
        $line = $raw -replace "`e\[[0-9;]*m", ''
        if ($line -cmatch $pattern) {
            if ($line -match $ignoreRegex) { Write-CiLog "Ignored known engine noise: $line" }
            else { $errors += $line }
        }
    }
    return $errors
}

# Errors Godot's own C# bindings log when a managed wrapper is collected under the engine ("Handle is not initialized." from
# SwapGCHandleForType, godotengine/godot#124587). Whatever was running when one was logged did not cause it: a flow in progress has not failed
# because of it, and a rerun usually passes. The lines under an error (its managed stack trace) can name the bindings when its first line does not.
$script:EngineInternalPattern = 'Handle is not initialized|\bSwapGCHandleForType\b|\bGCHandle\b|\bScriptManagerBridge\b'

# Select-GodotErrors, with the engine's own errors told apart: Own are the project's errors, Engine the bindings' (see EngineInternalPattern).
function Split-GodotErrors([string[]]$Lines) {
    $Lines = @(Remove-RendererFallbackNoise $Lines)
    $pattern = $script:GodotErrorPattern
    $ignoreRegex = Get-IgnoredErrorsRegex
    $clean = @($Lines | ForEach-Object { $_ -replace "`e\[[0-9;]*m", '' })
    $own = @(); $engine = @()
    for ($i = 0; $i -lt $clean.Count; $i++) {
        $line = $clean[$i]
        if ($line -cnotmatch $pattern) { continue }
        if ($line -match $ignoreRegex) { Write-CiLog "Ignored known engine noise: $line"; continue }
        $block = $line
        for ($j = $i + 1; $j -lt [math]::Min($clean.Count, $i + 12); $j++) {
            if ($clean[$j] -notmatch '^\s' -or $clean[$j] -cmatch $pattern) { break }
            $block += "`n" + $clean[$j]
        }
        if ($block -match $script:EngineInternalPattern) { $engine += $line } else { $own += $line }
    }
    return [pscustomobject]@{ Own = @($own); Engine = @($engine) }
}

# The path Godot says it looked at for a missing export template ("No export template found at the expected path: ..."),
# or $null when the log does not say so.
function Get-MissingExportTemplate([string]$LogFile) {
    # Godot 4.7.2 prints the path on the line after the message, older and other builds on the same line.
    $text = (Get-Content -LiteralPath $LogFile -Raw) -replace "`e\[[0-9;]*m", ''
    $hit = [regex]::Match($text, 'No export template found at the expected path:[ \t]*\r?\n?[ \t]*(?<path>[^\r\n]*\S)')
    return $hit.Success ? $hit.Groups['path'].Value : $null
}

# Which Android keystore an export could not sign with, 'release' or 'debug', or $null when the log does not say so.
# Godot 4.7.2: "Code Signing: Could not find release keystore, unable to export." (and the same for debug).
function Get-MissingExportKeystore([string]$LogFile) {
    $text = (Get-Content -LiteralPath $LogFile -Raw) -replace "`e\[[0-9;]*m", ''
    $hit = [regex]::Match($text, '(?i)could not find (?<kind>release|debug) keystore')
    return $hit.Success ? $hit.Groups['kind'].Value.ToLowerInvariant() : $null
}

# Why an export failed, in Godot's own words, or $null when its log says no more than that it failed. First the configuration
# errors, which stop an export; then what apksigner said, which Godot prints as a warning ("Code Signing: 'apksigner' returned
# with error #2", then its output, a Java stack trace: the first exception's message, "keystore password was incorrect"); then
# the first other error, as a broken script or image prints one too and does not stop an export.
function Get-ExportFailureReason([string]$LogFile) {
    $lines = @(Get-Content -LiteralPath $LogFile | ForEach-Object { $_ -replace "`e\[[0-9;]*m", '' })
    $errors = @(Get-GodotErrorDetails $lines | Where-Object { $_.Text -match '^(USER |SCRIPT |SHADER )?ERROR:' -and $_.Text -notmatch 'Project export for preset .* failed' })
    $configuration = @($errors | Where-Object { $_.Text -match 'due to configuration errors:' })
    $signing = @($lines | Select-String -Pattern "Code Signing: 'apksigner' returned with error" | Select-Object -First 1)
    if ($configuration.Count) { $reason = $configuration[0].Text }
    elseif ($signing.Count) {
        $said = @($lines | Select-Object -Skip $signing[0].LineNumber | ForEach-Object { $_ -replace '^WARNING: Code Signing: output:\s*', '' } |
                Where-Object { $_ -match '^\s*([\w$]+\.)+\w*(Exception|Error): \S' } | Select-Object -First 1)
        $reason = "apksigner could not sign it$(if ($said.Count) { ': ' + ($said[0].Trim() -replace '^\S+?: ', '') })"
    }
    elseif ($errors.Count) { $reason = $errors[0].Text }
    else { return $null }
    $reason = ($reason -replace '^(USER |SCRIPT |SHADER )?ERROR:\s*', '' -replace '\s+', ' ').Trim().TrimEnd('.')
    return $reason.Length -gt 400 ? "$($reason.Substring(0, 400))..." : $reason
}

# The warning for an Android preset with signing switched off ("package/signed", on when the file does not say), or $null. Not a
# failure: some pipelines sign afterwards.
function Get-UnsignedAndroidWarning($Preset) {
    if ($Preset.Platform -ne 'Android' -or "$($Preset.Options['package/signed'])" -ne 'false') { return $null }
    return "Export '$($Preset.Name)' is not signed (package/signed=false in export_presets.cfg): no Android device installs it and Google Play does not take it until it is signed"
}

# The message for an export that has no keystore to sign with ($Kind from Get-MissingExportKeystore): the variables Godot
# reads, and for a release build the debug build that needs none of them.
function Get-KeystoreHint([string]$Preset, [string]$Kind) {
    $upper = $Kind.ToUpperInvariant()
    $vars = "set GODOT_ANDROID_KEYSTORE_${upper}_PATH, _USER and _PASSWORD"
    if ($Kind -eq 'release') {
        return "Export '$Preset' needs a release keystore: $vars (godot-export-release), or pass -DebugBuild for a debug build signed with the debug keystore"
    }
    return "Export '$Preset' needs a debug keystore: $vars, or set export/android/debug_keystore in the editor settings"
}

# The error lines of a log (Get-GodotLogErrors), each followed by where Godot said it happened ("at res://x.gd:20") when the
# backtrace under it names a file; an error from an autoload at startup then carries its place into the failure.
function Get-GodotErrorsLocated([string[]]$Lines) {
    @(foreach ($d in Get-GodotErrorDetails $Lines) { if ($d.File) { "$($d.Text) at $($d.File):$($d.Line)" } else { $d.Text } })
}

# Always wrap calls in @(...): an empty result comes back as nothing.
function Get-GodotLogErrors([string]$LogFile) { return Select-GodotErrors @(Get-Content -LiteralPath $LogFile) }

# Error keys, after Activision's build server for Call of Duty (docs/gdc/call-of-duty-error-keys.md): every failure got a
# one-sentence summary made from the error lines of its log, and failures were grouped by it, so anyone could see whether
# an error had happened before, how often, and since when. Here a key is the error line with what changes from run to
# run taken out: numbers become N (line numbers, sizes, object ids, node names like @Node2D@23), hex addresses X. res://
# and user:// paths are kept, without their line number, and when the line names no path, the first project frame of the
# "at:"/backtrace lines under it is added ("... at res://player.gd"), so the same message from two scripts stays apart.
function Get-ErrorKey([string]$Text, [string]$File) {
    $text = (($Text -replace "`e\[[0-9;]*m", '') -replace '\s+', ' ').Trim()
    # Odd items are the paths (the capture group), kept as they are; their ":<line>" starts the item after them.
    $parts = [regex]::Split($text, '((?:res|user)://[^\s:''"()<>,\[\]]+)')
    $key = -join @(for ($i = 0; $i -lt $parts.Count; $i++) {
        if ($i % 2) { $parts[$i]; continue }
        $part = if ($i -gt 0) { $parts[$i] -replace '^:\d+', '' } else { $parts[$i] }
        $part -replace '\b0[xX][0-9A-Fa-f]+\b', 'X' -replace '(?<![A-Za-z_\d.])\d+(?:\.\d+)*', 'N'
    })
    if ($File -and $key -notmatch '(res|user)://') { $key = "$key at $File" }
    if ($key.Length -gt 240) { $key = $key.Substring(0, 240) }
    return $key
}

# Engine bugs the kit knows by their error line: when Godot prints one, the error's Text says what it really is, so a run
# does not end on a line that says nothing about the cause (#731: Godot 4.4.0 prints "Do not use progress dialog (task)
# while flushing the message queue" for any project, an engine bug fixed in 4.4.1). Only the Text a human reads carries a
# hint: keys are made from the raw line, and Select-/Split-GodotErrors never see one, so -Expected and HYPERDOT_IGNORE_ERRORS
# compare as before.
$script:EngineBugHints = @(
    [pscustomobject]@{
        Pattern = 'Do not use progress dialog \(task\) while flushing the message queue'
        Hint = 'This is a Godot 4.4.0 engine bug, fixed in 4.4.1: use Godot 4.4.1 or newer, or let the kit install it'
    }
)
function Add-EngineBugHint([string]$Text, [string]$Line) {
    foreach ($hint in $script:EngineBugHints) {
        if ($Line -match $hint.Pattern) { return "$Text ($($hint.Hint))" }
    }
    return $Text
}

# The Godot error lines of a log (Select-GodotErrors' lines, known noise left out without a word), each with Text (the line,
# trimmed), File and Line (the res:// location on the line, or else the first one in the indented "at:"/backtrace lines
# under it, frames in addons/ only when there is no other), Key (Get-ErrorKey) and Index (its line number in $Lines, from 0).
function Get-GodotErrorDetails([string[]]$Lines, [switch]$Lenient) {
    $Lines = @(Remove-RendererFallbackNoise $Lines)
    $ignoreRegex = Get-IgnoredErrorsRegex -Lenient:$Lenient
    $location = '(?<file>res://[^\s:()''"]+):(?<line>\d+)'
    for ($i = 0; $i -lt $Lines.Count; $i++) {
        # A cheap test first: a log can run to many thousands of lines, and few are errors.
        if ($Lines[$i] -cnotmatch 'ERROR|xception|Failed to load') { continue }
        $line = $Lines[$i] -replace "`e\[[0-9;]*m", ''
        if ($line -cnotmatch $script:GodotErrorPattern -or $line -match $ignoreRegex) { continue }
        $at = [regex]::Match($line, $location)
        if (-not $at.Success) {
            $frames = @(for ($j = $i + 1; $j -lt [math]::Min($Lines.Count, $i + 8); $j++) {
                $next = $Lines[$j] -replace "`e\[[0-9;]*m", ''
                if ($next -notmatch '^\s' -or $next -cmatch $script:GodotErrorPattern) { break }
                foreach ($m in [regex]::Matches($next, $location)) { $m }
            })
            $own = @($frames | Where-Object { $_.Groups['file'].Value -notlike 'res://addons/*' })
            $at = if ($own) { $own[0] } elseif ($frames) { $frames[0] } else { $at }
        }
        $file = $at.Success ? $at.Groups['file'].Value : $null
        # "Cannot export project with preset ... due to configuration errors:" says why on the lines under it, which carry no ERROR prefix.
        $text = $line.Trim()
        if ($line -match 'configuration errors:\s*$') {
            $why = @(for ($j = $i + 1; $j -lt [math]::Min($Lines.Count, $i + 6); $j++) {
                $next = ($Lines[$j] -replace "`e\[[0-9;]*m", '').Trim()
                if (-not $next -or $next -cmatch $script:GodotErrorPattern) { break }
                $next
            })
            if ($why) { $text = "$text $($why -join ' ')" }
        }
        $text = Add-EngineBugHint $text $line
        [pscustomobject]@{ Text = $text; File = $file; Line = $at.Success ? [int]$at.Groups['line'].Value : $null; Key = (Get-ErrorKey $line $file); Index = $i }
    }
}

# The distinct error keys of a run's log, in the order they first appear, at most $Cap: Godot's error lines, a Godot crash
# ("Program crashed with signal 11", the signal kept) and a program the kit stopped for running too long. $Extra (keys
# already made, such as soak's) come first. A key without a location is dropped when the same error also appears with
# one (the kit prints an error line again, without the backtrace under it, when it fails a run).
function Get-RunErrorKeys([string[]]$Lines, [string[]]$Extra = @(), [int]$Cap = 20) {
    $keys = [System.Collections.Generic.List[string]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($key in $Extra | Where-Object { $_ }) { if ($seen.Add($key)) { $keys.Add($key) } }
    $details = @{}
    foreach ($d in Get-GodotErrorDetails $Lines -Lenient) { $details[$d.Index] = $d }
    $located = [System.Collections.Generic.HashSet[string]]::new([string[]]@($details.Values | Where-Object File | ForEach-Object { Get-ErrorKey $_.Text '' }), [StringComparer]::Ordinal)
    for ($i = 0; $i -lt $Lines.Count; $i++) {
        if (-not $details.ContainsKey($i) -and $Lines[$i] -cnotmatch 'crashed|still running') { continue }
        $line = $Lines[$i] -replace "`e\[[0-9;]*m", ''
        $key = $null
        if ($details.ContainsKey($i)) {
            if ($details[$i].File -or -not $located.Contains($details[$i].Key)) { $key = $details[$i].Key }
        } elseif ($line -match 'Program crashed with signal (?<s>\d+)') {
            $key = "Program crashed with signal $($Matches.s)"
        } elseif ($line -match '^\[hyperdot\] (?<p>.+) was still running after \d+ s and was stopped') {
            $key = "$(Split-Path -Leaf $Matches.p) was still running at the time limit and was stopped"
        }
        if ($key -and $seen.Add($key)) { $keys.Add($key) }
    }
    return @($keys | Select-Object -First $Cap)
}

# engineErrors[] in the JSON (message, file, line, key; the first 30) from Get-GodotErrorDetails. The keys also go to the
# run's history line, for errors read from logs the run log does not hold (soak's processes).
$script:RunErrorKeys = [System.Collections.Generic.List[string]]::new()
function Set-EngineErrors([object[]]$Details) {
    foreach ($d in $Details) { $script:RunErrorKeys.Add($d.Key) }
    Set-JsonField engineErrors @($Details | Select-Object -First 30 | ForEach-Object { [ordered]@{ message = $_.Text; file = $_.File; line = $_.Line; key = $_.Key } })
}

# -Expected: error lines that are known to be harmless in this run (compared after trimming). -Hint ends the message.
function Assert-GodotLogClean([string]$LogFile, [string]$What, [string[]]$Expected = @(), [string]$Hint = '') {
    $errors = @(Get-GodotLogErrors $LogFile | Where-Object { $_.Trim() -notin $Expected })
    if ($errors.Count -gt 0) {
        Write-Console '[hyperdot] Godot reported errors:' -ForegroundColor Red
        $details = @(Get-GodotErrorDetails @(Get-Content -LiteralPath $LogFile) | Where-Object { $_.Text -notin $Expected })
        # Each error as Godot printed it, its place on a line of its own under it: this goes to the run log too, where one error must
        # not become a second key (Get-RunErrorKeys).
        foreach ($d in $details | Select-Object -First 30) {
            $line, $why = $d.Text -split '(?<=configuration errors:) ', 2
            Write-Console "  $line"
            if ($why) { Write-Console "      $why" }
            if ($d.File -and -not $d.Text.Contains("$($d.File):$($d.Line)")) { Write-Console "      at: $($d.File):$($d.Line)" }
        }
        Set-EngineErrors $details
        Stop-GodotCi "$What produced errors (set HYPERDOT_IGNORE_ERRORS to ignore a known message)$Hint" 'engine-errors'
    }
}

# File search that skips folders which never hold the user's own files (and are often huge).
$script:PrunedDirs = @('.git', '.godot', 'addons', 'bin', 'obj', 'node_modules', '.godot-pipelines',
    'test-results', 'TestResults', 'audio-results')

# Godot imports whatever lands inside the project, and the next export packs it (screenshots, a whole previous build):
# an output folder the kit writes inside the project gets an empty .gdignore first. Find-ProjectFiles then skips it
# too, so the next audio run does not measure the last one's mix.wav.
function Add-OutputGdignore([string]$Dir, [string]$ProjectDir) {
    $full = [System.IO.Path]::GetFullPath($Dir)
    $relative = [System.IO.Path]::GetRelativePath($ProjectDir, $full)
    if ($relative -eq '.' -or $relative.StartsWith('..') -or [System.IO.Path]::IsPathRooted($relative)) { return }
    $marker = Join-Path $full '.gdignore'
    if (Test-Path -LiteralPath $marker) { return }
    New-Item -ItemType Directory -Force $full | Out-Null
    New-Item -ItemType File -Path $marker | Out-Null
    Write-CiLog "Added $($marker): the output folder is inside the project"
}

$script:PrunedDirSet = [System.Collections.Generic.HashSet[string]]::new([string[]]$script:PrunedDirs, [System.StringComparer]::OrdinalIgnoreCase)

# The files under a folder that match a filter, folder by folder (breadth first), each folder's files and subfolders by name.
# Subfolders that are never the user's own are skipped: the PrunedDirs, every folder whose name starts with a dot (.git, .godot,
# .claude, whose worktrees are whole copies of the game, as Godot skips them too), and a folder with a .gdignore file (this kit's
# own folder has one), the way Godot does. Only subfolders are checked: the root is where the search was asked to look.
# Walked with .NET's enumeration, not Get-ChildItem: detect, plan and status walk the project half a dozen times, and the
# pipeline per folder made each walk about a second for 4,500 files (tens of seconds in all). Like Get-ChildItem without -Force,
# it skips hidden and system entries and folders it cannot read.
function Find-ProjectFiles {
    param([string]$Root, [string]$Filter)
    $options = [System.IO.EnumerationOptions]::new()
    $options.MatchCasing = [System.IO.MatchCasing]::CaseInsensitive      # as -Filter was: *.CS finds a.cs on Linux too
    $comparer = [System.StringComparer]::CurrentCultureIgnoreCase
    $queue = [System.Collections.Generic.Queue[System.IO.DirectoryInfo]]::new()
    $queue.Enqueue([System.IO.DirectoryInfo]::new((Resolve-Path -LiteralPath $Root).Path))
    while ($queue.Count -gt 0) {
        # Past the command's time limit the walk stops where it is: the files found so far are all there is.
        if (Test-DeadlinePassed) { Add-PartialStep 'project files' "reading folder $($queue.Peek().FullName)"; $script:CutWalks++; break }
        $dir = $queue.Dequeue()
        $files = [System.IO.FileInfo[]]@($dir.EnumerateFiles($Filter, $options))
        if ($files.Count -gt 1) {
            $names = [string[]]::new($files.Count)
            for ($i = 0; $i -lt $files.Count; $i++) { $names[$i] = $files[$i].Name }
            [System.Array]::Sort($names, $files, $comparer)
        }
        $files
        $subs = [System.IO.DirectoryInfo[]]@($dir.EnumerateDirectories('*', $options))
        if ($subs.Count -gt 1) {
            $names = [string[]]::new($subs.Count)
            for ($i = 0; $i -lt $subs.Count; $i++) { $names[$i] = $subs[$i].Name }
            [System.Array]::Sort($names, $subs, $comparer)
        }
        foreach ($sub in $subs) {
            $name = $sub.Name
            if ($name.StartsWith('.') -or $script:PrunedDirSet.Contains($name) -or $name.StartsWith('gdunit4_testadapter', [System.StringComparison]::OrdinalIgnoreCase)) { continue }
            if ([System.IO.File]::Exists((Join-Path $sub.FullName '.gdignore'))) { continue }
            $queue.Enqueue($sub)
        }
    }
}

# A stored time as UTC. ConvertFrom-Json turns ISO 8601 strings into DateTime values, and PowerShell turns those back
# into US-format text ("10/23/2026 05:57:27") that the PC's culture may not parse (day-first cultures fail on month 23),
# so never round-trip a time through text: take the DateTime as it is, and parse strings with the invariant culture.
function ConvertTo-UtcTime($Value) {
    if ($Value -is [datetime]) { return $Value.ToUniversalTime() }
    if ($Value -is [System.DateTimeOffset]) { return $Value.UtcDateTime }
    return [datetime]::Parse([string]$Value, [cultureinfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AdjustToUniversal -bor [System.Globalization.DateTimeStyles]::AssumeUniversal)
}

# Rows to a CSV file with numbers as 59.5 under every culture: Export-Csv writes them in the current one (59,5 in de-DE),
# which a spreadsheet or script in another culture misreads, and which the next run's rows would then disagree with.
function Export-InvariantCsv([object[]]$Rows, [string]$Path, [switch]$Append) {
    $culture = [cultureinfo]::CurrentCulture
    try {
        [cultureinfo]::CurrentCulture = [cultureinfo]::InvariantCulture
        $Rows | Export-Csv -LiteralPath $Path -Append:$Append -Encoding utf8
    } finally { [cultureinfo]::CurrentCulture = $culture }
}

# res:// path of a file inside the project.
function ConvertTo-ResPath([string]$ProjectDir, [string]$File) {
    $relative = [System.IO.Path]::GetRelativePath($ProjectDir, $File) -replace '\\', '/'
    return "res://$relative"
}

function ConvertTo-SafeName([string]$Text) { return ($Text -replace '[^A-Za-z0-9._-]+', '-').Trim('-') }

# Repository root, or $null outside a repository or when Git isn't installed (`& git` would otherwise
# throw under $ErrorActionPreference = 'Stop').
# The files git reports as changed or new (not ignored) under a folder, path -> status ("M", "??"), or $null outside a repository.
function Get-ProjectChangeSet([string]$Dir) {
    if (-not (Get-GitRoot $Dir)) { return $null }
    $git = Invoke-GitBounded $Dir @('status', '--porcelain=v1', '--untracked-files=all', '--', '.') 'changed files'
    if ($git.Code -ne 0) { return $null }
    $set = [ordered]@{}
    foreach ($line in $git.Lines) { if ($line.Length -gt 3) { $set[$line.Substring(3).Trim('"')] = $line.Substring(0, 2).Trim() } }
    return $set
}

# What a run changed: entries of $After that $Before lacked or had with another status, without the kit's own results folders and
# the build output. A mono editor adds [dotnet] to project.godot and writes .cs.uid files; this is where a user sees it.
function Get-NewProjectChanges($Before, $After) {
    if ($null -eq $Before -or $null -eq $After) { return @() }
    @(foreach ($path in $After.Keys) {
        if ($path -match '(^|/)(test-results|[\w-]+-results|\.godot|bin|obj)/') { continue }
        if (-not $Before.Contains($path) -or $Before[$path] -ne $After[$path]) { [ordered]@{ path = $path; status = $After[$path] } }
    })
}

# A repository found stays found for the run (status and plan ask for it a dozen times), as long as its .git is still there; a miss is
# never remembered, since a command can start a repository.
$script:GitRootCache = @{}
# The repository's root without git: the nearest folder at or above $Dir with a .git (a folder, or a file in a worktree), or $null.
function Find-GitFolderRoot([string]$Dir) {
    $folder = [System.IO.DirectoryInfo]::new((Resolve-Path -LiteralPath $Dir).Path)
    while ($folder) {
        $marker = Join-Path $folder.FullName '.git'
        if ([System.IO.Directory]::Exists($marker) -or [System.IO.File]::Exists($marker)) { return $folder.FullName -replace '\\', '/' }
        $folder = $folder.Parent
    }
    return $null
}
function Get-GitRoot([string]$Dir) {
    if ($script:GitRootCache.ContainsKey($Dir)) {
        $cached = $script:GitRootCache[$Dir]
        $marker = Join-Path $cached '.git'
        if ([System.IO.Directory]::Exists($marker) -or [System.IO.File]::Exists($marker)) { return $cached }
        $script:GitRootCache.Remove($Dir)
    }
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) { return $null }
    # doctor: a git that hangs or has no time left must not turn "unknown" into "no repository", which its checks would then report (#513).
    if ($script:CommandDeadline -and $script:CommandDeadline.CallShare -lt 1) {
        $git = if ($script:GitHung -or (Test-DeadlinePassed)) { $null } else { Invoke-ExternalBounded 'git' @('-C', $Dir, 'rev-parse', '--show-toplevel') }
        if (-not $git -or $git.TimedOut) {
            if ($git -and -not (Test-DeadlinePassed)) { $script:GitHung = $true }
            $found = Find-GitFolderRoot $Dir
            if ($found) { $script:GitRootCache[$Dir] = $found }
            return $found
        }
    } else { $git = Invoke-GitBounded $Dir @('rev-parse', '--show-toplevel') 'git repository' }
    if ($git.Code -ne 0 -or $git.Lines.Count -eq 0) { return $null }
    $script:GitRootCache[$Dir] = $git.Lines[0]
    return $git.Lines[0]
}

# The .NET a Godot's C# needs, from the first minor that needs it (the target framework of GodotSharp's .nuspec on NuGet,
# and GodotSharp/Api/*/GodotPlugins.runtimeconfig.json): 10.0 from Godot 4.8 (its upgrade guide: "The new minimum required
# .NET version is 10.0"), 8.0 before. ci/godot/tools/Update-Versions.ps1 adds a row when a new Godot needs a newer .NET,
# here and in Initialize-HyperdotGame.ps1, which keeps a copy as it cannot load the kit's libs.
$script:GodotDotnetFrom = [ordered]@{ '4.8' = '10.0' }
function Get-GodotDotnetChannel([string]$GodotVersion) {
    $channel = '8.0'
    if ($GodotVersion -notmatch '^(?<a>\d+)\.(?<b>\d+)') { return $channel }
    $version = [version]::new([int]$Matches.a, [int]$Matches.b)
    $from = [version]'0.0'
    foreach ($minor in $script:GodotDotnetFrom.Keys) {
        if ($version -ge [version]$minor -and [version]$minor -ge $from) { $from = [version]$minor; $channel = $script:GodotDotnetFrom[$minor] }
    }
    return $channel
}

# The .NET majors a csproj targets: every netN.0 in <TargetFramework> and <TargetFrameworks>, an Android or other condition
# included (-Unconditioned: only those without one on the element, its PropertyGroup or a <When>), commented-out ones left
# out. Sorted, unique; empty when none.
function Get-CsprojDotnetMajors([string]$Csproj, [switch]$Unconditioned) {
    $text = [regex]::Replace($Csproj, '(?s)<!--.*?-->', '')
    if ($Unconditioned) {
        # (?<!/)>: a self-closing <PropertyGroup Condition="..." /> holds nothing, and must not reach the next group's end.
        $text = [regex]::Replace($text, '(?s)<PropertyGroup\s[^>]*\bCondition\s*=[^>]*(?<!/)>.*?</PropertyGroup>', '')
        $text = [regex]::Replace($text, '(?s)<When\s[^>]*\bCondition\s*=[^>]*(?<!/)>.*?</When>', '')
    }
    $majors = foreach ($m in [regex]::Matches($text, '<TargetFrameworks?(?<attrs>\s[^>]*)?>(?<f>[^<]+)</TargetFrameworks?>')) {
        if ($Unconditioned -and $m.Groups['attrs'].Value -match '\bCondition\s*=') { continue }
        foreach ($framework in $m.Groups['f'].Value.Split(';')) {
            $tfm = [regex]::Match($framework.Trim(), '^net(?<n>\d+)\.0$')
            if ($tfm.Success) { [int]$tfm.Groups['n'].Value }
        }
    }
    return @($majors | Sort-Object -Unique)
}

# Godot's release tags drop a .0 patch and write prereleases as rc1, not rc.1: Godot.NET.Sdk 4.6.0 is
# tag 4.6-stable and 4.7.0-rc.1 is 4.7-rc1.
function ConvertTo-GodotVersion([string]$Version) {
    $v = $Version -replace '-(rc|beta|dev|alpha)\.(\d)', '-$1$2'
    return $v -replace '^(\d+\.\d+)\.0(?=-|$)', '$1'
}

# "src/Foo.cs(12,5): error CS1002: ; expected [proj]" lines from dotnet build -> structured errors.
function Get-DotnetDiagnostics([string]$LogFile) {
    $seen = @{}
    foreach ($line in Get-Content -LiteralPath $LogFile) {
        # Compiler errors name a file, line and column; restore and project errors (NU1605, MSB...) only the project.
        $m = [regex]::Match($line, '^\s*(?<file>.+?)(?:\((?<line>\d+),(?<col>\d+)\))? : error (?<code>\w+): (?<msg>.*?)(?: \[[^\]]+\])?$')
        if (-not $m.Success) { $m = [regex]::Match($line, '^\s*(?<file>.+?)\((?<line>\d+),(?<col>\d+)\): error (?<code>\w+): (?<msg>.*?)(?: \[[^\]]+\])?$') }
        if ($m.Success -and -not $seen.ContainsKey($m.Value)) {
            $seen[$m.Value] = $true
            [ordered]@{ file = $m.Groups['file'].Value
                line = $m.Groups['line'].Success ? [int]$m.Groups['line'].Value : $null
                column = $m.Groups['col'].Success ? [int]$m.Groups['col'].Value : $null
                code = $m.Groups['code'].Value; message = $m.Groups['msg'].Value.Trim() }
        }
    }
}

# Where a failure happened: the first .cs/.gd location with a line number in the text, as an absolute path (C# stack
# traces) or a res:// path (Godot backtraces). Frames inside addons/ (GUT, gdUnit4) are the framework, not the failure.
# A .NET frame's path ("in C:\Users\Jane Doe\game\Test.cs:line 12") may hold spaces, so after " in " the path runs to
# the first .cs:line N.
function Get-FailureLocation([string]$Text) {
    $pattern = '(?<![\w:/])(?<file>(?:[A-Za-z]:[\\/]|/)[^\s:]+\.(?:cs|gd))(?::line |:)(?<line>\d+)|(?<=\bin )(?<file>(?:[A-Za-z]:[\\/]|/)[^:\r\n]+?\.cs):line (?<line>\d+)|res://(?<res>[^\s:()]+\.(?:gd|cs|tscn|tres)):(?<rline>\d+)'
    $inAddon = $null
    foreach ($m in [regex]::Matches($Text, $pattern)) {
        if ($m.Groups['res'].Success) {
            if ($m.Groups['res'].Value -like 'addons/*') {
                # Only the testing frameworks' own frames are never the failure; another add-on's file is better than none
                # (an autoload in addons/ that fails at startup).
                if (-not $inAddon -and $m.Groups['res'].Value -notmatch '^addons/(gut|gdUnit4|gdunit4)/') { $inAddon = [pscustomobject]@{ File = $m.Groups['res'].Value; Line = [int]$m.Groups['rline'].Value } }
                continue
            }
            return [pscustomobject]@{ File = $m.Groups['res'].Value; Line = [int]$m.Groups['rline'].Value }
        }
        $file = $m.Groups['file'].Value
        if ($file -match '[\\/]addons[\\/]') { continue }
        # A tool of the kit asked Godot to load the file; its own line in the backtrace is not where the failure is.
        if ($file -match '[\\/]ci[\\/]godot[\\/]tools[\\/]') { continue }
        if ($env:GITHUB_WORKSPACE) {
            $relative = [System.IO.Path]::GetRelativePath($env:GITHUB_WORKSPACE, $file)
            if (-not $relative.StartsWith('..')) { $file = $relative -replace '\\', '/' }
        }
        return [pscustomobject]@{ File = $file; Line = [int]$m.Groups['line'].Value }
    }
    return $inAddon
}

# Edits (insert, delete, substitute, swap two neighbours) between two names, ignoring case; anything above $Max comes back
# as $Max + 1. The same measure as Example.Core's Suggest.Distance (docs/algorithms.md).
function Get-EditDistance([string]$A, [string]$B, [int]$Max = 1000) {
    $A = $A.ToUpperInvariant(); $B = $B.ToUpperInvariant()
    $Max = [Math]::Min($Max, [Math]::Max($A.Length, $B.Length))
    if ([Math]::Abs($A.Length - $B.Length) -gt $Max) { return $Max + 1 }
    $before = [int[]]::new($B.Length + 1); $previous = [int[]]::new($B.Length + 1); $current = [int[]]::new($B.Length + 1)
    for ($j = 0; $j -le $B.Length; $j++) { $previous[$j] = $j }
    for ($i = 1; $i -le $A.Length; $i++) {
        $current[0] = $i; $rowBest = $i
        for ($j = 1; $j -le $B.Length; $j++) {
            $d = [Math]::Min([Math]::Min($previous[$j] + 1, $current[$j - 1] + 1), $previous[$j - 1] + [int]($A[$i - 1] -cne $B[$j - 1]))
            if ($i -gt 1 -and $j -gt 1 -and $A[$i - 1] -ceq $B[$j - 2] -and $A[$i - 2] -ceq $B[$j - 1]) { $d = [Math]::Min($d, $before[$j - 2] + 1) }
            $current[$j] = $d
            if ($d -lt $rowBest) { $rowBest = $d }
        }
        if ($rowBest -gt $Max) { return $Max + 1 }
        $before, $previous, $current = $previous, $current, $before
    }
    return [Math]::Min($previous[$B.Length], $Max + 1)
}

# "Did you mean": the candidate closest to a mistyped name, or $null when none is near enough to be the same word (one edit
# up to six letters, two up to nine, ...). The first of equally close candidates wins.
function Get-ClosestName([string]$Typed, [string[]]$Candidates) {
    $max = [Math]::Max(1, [Math]::Floor(($Typed.Length - 1) / 3))
    $best = $null; $bestDistance = $max + 1
    foreach ($candidate in $Candidates) {
        $d = Get-EditDistance $Typed $candidate ([Math]::Min($max, $bestDistance))
        if ($d -lt $bestDistance) { $best = $candidate; $bestDistance = $d }
        if ($bestDistance -eq 0) { break }
    }
    return $best
}

# The sets of values hyperdot.ps1's parameters take, read from its param block: parameter name -> its values. The sets are
# [ArgumentCompletions] (tab completion, which PowerShell does not enforce while it binds), so a wrong value reaches the
# script, where Assert-KitArguments answers it; the help, the skill and context checks and the coverage report read the
# same attributes, so each set is written once.
function Get-KitParameterSets($ParamBlock) {
    $sets = [ordered]@{}
    foreach ($p in $ParamBlock.Parameters) {
        $attribute = @($p.Attributes | Where-Object { $_.TypeName.Name -in 'ArgumentCompletions', 'ValidateSet' })
        if ($attribute.Count) { $sets[$p.Name.VariablePath.UserPath] = @($attribute[0].PositionalArguments | ForEach-Object { "$($_.Value)" }) }
    }
    return $sets
}

# The flag a parameter is written as: its alias when it has one (-Profile binds to $PlanProfile), else its name.
function Get-KitFlagName($Parameter) {
    $alias = @($Parameter.Attributes | Where-Object { $_.TypeName.Name -eq 'Alias' } | ForEach-Object { $_.PositionalArguments } | ForEach-Object { $_.Value })
    if ($alias.Count) { return $alias[0] }
    return $Parameter.Name.VariablePath.UserPath
}

# Which command reads which parameter (by variable name, as $PSBoundParameters has it: -Profile is PlanProfile). A flag
# given to a command that does not read it is refused, not ignored: an agent that passed soak -BudgetMs would believe a
# frame budget was checked. tests/Test-CommandFlags.ps1 holds this table to hyperdot.ps1: every parameter is listed, and
# no command's own code reads a parameter its row leaves out.
# -Results and -Output only say where files go: every command takes them, so a script can hand the same folders to each
# command it runs, and one that writes nothing there ignores them without hiding a check that did not run. (test wants a results folder of
# its own: it refuses one that bench, soak or shot made, and wipes what they added to one of its own.)
$script:KitAnyCommandFlags = @('Command', 'Project', 'Solution', 'GodotVersion', 'Json', 'Quiet', 'UnboundArguments', 'Results', 'Output')
$script:KitCommandFlags = [ordered]@{
    test      = @('Runners', 'Filter', 'Retry', 'Coverage', 'MinCoverage', 'Frames', 'FixedFps', 'GameArgs', 'PlantBugs', 'PlantIn')
    build     = @()
    export    = @('Preset', 'Run', 'DebugBuild', 'Browser', 'GameVersion', 'GitHubOutput', 'Frames', 'GameArgs', 'GpuValidation')
    setup     = @('Templates')
    detect    = @('Runners', 'Preset', 'GitHubOutput')
    doctor    = @('Runners', 'ReportIssue', 'TimeoutSec')
    init      = @('Agents', 'Plugin', 'CopySkills', 'PluginSource', 'Mcp', 'McpDiagnostics', 'McpAseprite', 'Promo', 'Simulation', 'SceneMerge')
    plan      = @('Do', 'Id', 'Game', 'Title', 'Column', 'Board', 'Feature', 'Item', 'PlanProfile', 'Gate', 'Phase', 'Override', 'TimeoutSec', 'Checked', 'Verdict')
    status    = @('Runners', 'Handoff', 'Checked', 'Verdict', 'SaveStructure', 'TimeoutSec')
    bench     = @('Scene', 'Seconds', 'Warmup', 'Resolution', 'Uncapped', 'MaxFps', 'Headless', 'BudgetMs', 'Label', 'GameArgs', 'HotspotCell',
        'MaxDrawCalls', 'MaxLoadMs', 'GpuValidation', 'GpuProfile', 'Sweep', 'Rounds', 'Expect', 'MaxAllocBytesPerFrame')
    shot      = @('Scene', 'Frames', 'Resolution', 'GameArgs', 'Baseline', 'MaxChangedPercent', 'Locale', 'Pseudo', 'ColorVision',
        'MaxOffPalettePercent', 'PaletteTolerance', 'Palette', 'GpuValidation', 'RequireResolution', 'NameBySize', 'Options', 'Expect', 'MinOptionDifference', 'HideGroup', 'Flow', 'Wait', 'ForceResolution',
        'RampTolerance', 'MinSubjectPercent')
    deck      = @('Scene', 'Seconds', 'Warmup', 'Frames', 'BudgetMs', 'MaxDrawCalls', 'MaxLoadMs', 'GameArgs', 'Locale', 'Pseudo', 'GpuValidation',
        'Resolution', 'MaxAllocBytesPerFrame')
    soak      = @('Clients', 'Seconds', 'Warmup', 'GameArgs', 'MaxGrowthMbPerHour', 'MaxMetricGrowth', 'JunkPps', 'PlayersPerClient',
        'StopGraceSeconds', 'RequireCleanStop', 'StopByFile')
    audio     = @('Mix', 'TargetLufs', 'MaxOnsetMs', 'Seconds', 'Scene', 'GameArgs', 'SoundSet', 'Baseline')
    sfx       = @('Sound', 'Count', 'Seed', 'Vary', 'Amount', 'PeakDb')
    playtest  = @('Sessions', 'Schema', 'HotspotCell')
    credits   = @()
    help      = @('Topic')
    telemetry = @('Topic', 'Last')
    calendar  = @('Source', 'Days', 'Offline', 'Comparable')
    brief     = @('Do', 'Id', 'Value', 'Quote', 'TextFile')
    promo     = @('Do', 'Id', 'DryRun', 'GitHubOutput')
    clip      = @('Scene', 'Seconds', 'Skip', 'Resolution', 'Renderer', 'GameArgs', 'Label')
    palette   = @()
}
# What a refusal adds for a flag that is easily taken for another command's.
$script:KitFlagHints = @{
    Topic        = ' (help <name>)'
    DebugBuild   = ' (a debug build in place of a release build)'
    ReportIssue  = ' (it offers to file an issue about kit files that are not committed)'
    CopySkills   = ' (how the skills reach the game)'
    PluginSource = ' (how the skills reach the game)'
    Promo        = ' (it adds the weekly marketing brief workflow); the brief itself is the promo command'
    FixedFps     = ' (smoke and the Godot gdUnit4 starts)'
    Last         = ' (how many runs of each command to read)'
    TimeoutSec   = ' (a Godot run has HYPERDOT_TIMEOUT)'
    Sweep        = ' (one run per value)'
    Rounds       = ' (bench -Sweep -Rounds repeats the sweep)'
    Expect       = ' (what the run must have measured)'
}

# A parameter given to a command that does not read it: invalid-arguments, naming the commands that do.
function Assert-KitCommandFlags($ParamBlock, [string]$Command, [hashtable]$Bound) {
    if (-not $script:KitCommandFlags.Contains($Command)) { return }
    $own = @($script:KitAnyCommandFlags) + @($script:KitCommandFlags[$Command])
    foreach ($p in $ParamBlock.Parameters) {
        $name = $p.Name.VariablePath.UserPath
        if (-not $Bound.ContainsKey($name) -or $name -in $own) { continue }
        $takers = @($script:KitCommandFlags.Keys | Where-Object { $name -in $script:KitCommandFlags[$_] })
        $hint = if ($script:KitFlagHints.ContainsKey($name)) { $script:KitFlagHints[$name] } else { '' }
        Stop-GodotCi "-$(Get-KitFlagName $p) is for $($takers -join ', '), not $Command$hint" 'invalid-arguments'
    }
}

# The numbers each int and double parameter of hyperdot.ps1 takes, by variable name; a key <command>/<name> is that
# command's own range. Min and Max are included unless AboveMin; Off is a value outside them that turns the check off, as the
# default does. Is finishes "-<flag> must be ". NaN and infinity are never in range: every comparison with NaN is false, so a
# limit of NaN would pass anything. The table has a row named Count, so count the rows with .Keys.Count. tests/Test-CommandFlags.ps1 holds the table to the param block.
$script:KitArgumentRanges = @{
    PlantBugs             = @{ Min = 0; Max = 100; Is = '0 (off) to 100 bugs' }
    TimeoutSec            = @{ Min = 0; Max = 86400; Is = '0 (no limit) to 86400 seconds' }
    MinCoverage           = @{ Min = 0; Max = 100; Is = 'a percentage from 0 (off) to 100' }
    # Godot's --quit-after 0 never quits, so neither -Frames nor -Seconds may be 0.
    Frames                = @{ Min = 1; Is = '1 or more' }
    FixedFps              = @{ Min = 0; Is = "a rate of game frames per second (the game's physics tick rate), or 0 for real time" }
    Seconds               = @{ Min = 0; AboveMin = $true; Max = 604800; Is = 'above 0 and at most 604800 (a week)' }
    'clip/Seconds'        = @{ Min = 1; Max = 30; Is = '1 to 30 for clip' }
    Warmup                = @{ Min = 0; Max = 604800; Is = '0 to 604800 seconds' }
    BudgetMs              = @{ Min = 0; Is = '0 (no budget) or more milliseconds' }
    MaxDrawCalls          = @{ Min = 0; Is = '0 (no limit) or more' }
    MaxLoadMs             = @{ Min = 0; Is = '0 (no limit) or more milliseconds' }
    # Unlike -MaxDrawCalls and -MaxLoadMs, 0 is a limit here.
    MaxAllocBytesPerFrame = @{ Min = 0; Off = -1; Is = '-1 (off), 0 (no allocation at all) or more' }
    HotspotCell           = @{ Min = 0; Is = 'a size above 0 (or 0 for the default)' }
    'playtest/HotspotCell' = @{ Min = 0; AboveMin = $true; Is = "a size above 0 (leave it out for playtest.json's cell or the default)" }
    Rounds                = @{ Min = 1; Max = 20; Is = '1 to 20' }
    MaxFps                = @{ Min = 0; Is = '0 (no cap) or more' }
    MaxChangedPercent     = @{ Min = 0; Max = 100; Off = -1; Is = 'a percentage of pixels, 0 to 100 (or -1, off)' }
    MaxOffPalettePercent  = @{ Min = 0; Max = 100; Off = -1; Is = 'a percentage of pixels, 0 to 100 (or -1, off)' }
    PaletteTolerance      = @{ Min = 0.5; Max = 50; Is = 'a CIEDE2000 distance from 0.5 to 50' }
    MinOptionDifference   = @{ Min = 0; Max = 100; Is = 'a percentage from 0 to 100' }
    MinSubjectPercent     = @{ Min = 0; Max = 100; Is = 'a percentage from 0 to 100' }
    RampTolerance         = @{ Min = 0; Max = 100; Is = 'in CIE L*, 0 to 100' }
    Wait                  = @{ Min = 0; Max = 600; Is = '0 to 600 seconds of real time after the frames' }
    Skip                  = @{ Min = 0; Max = 30; Is = '0 to 30 seconds' }
    Clients               = @{ Min = 1; Is = '1 or more' }
    PlayersPerClient      = @{ Min = 1; Is = '1 or more' }
    JunkPps               = @{ Min = 0; Is = '0 (no flood) or more' }
    MaxGrowthMbPerHour    = @{ Min = 0; Is = '0 (report only) or more' }
    StopGraceSeconds      = @{ Min = 0; Max = 604800; Is = '0 to 604800 seconds' }
    Count                 = @{ Min = 1; Is = '1 or more' }
    Amount                = @{ Min = 0; AboveMin = $true; Max = 1; Is = 'above 0 and at most 1 (a share of each range)' }
    PeakDb                = @{ Max = 0; Is = '0 or less (dBFS)' }
    # -70 LUFS is the gate below which loudness is not measured (ITU-R BS.1770).
    TargetLufs            = @{ Min = -70; Max = 0; Is = '-70 to 0 LUFS' }
    MaxOnsetMs            = @{ Min = 0; Is = '0 milliseconds or more' }
    Last                  = @{ Min = 1; Is = 'at least 1' }
    Days                  = @{ Min = 1; Max = 1095; Is = '1 to 1095 (how far ahead to list events)' }
}
# The largest side of an image in Godot (its Image class: "16384x16384 pixels due to graphics hardware limitations").
$script:KitMaxResolution = 16384

function Test-KitNumberInRange([double]$Value, [hashtable]$Range) {
    if (-not [double]::IsFinite($Value)) { return $false }
    if ($Range.ContainsKey('Off') -and $Value -eq $Range['Off']) { return $true }
    if ($Range.ContainsKey('Min') -and ($Value -lt $Range['Min'] -or ($Range['AboveMin'] -and $Value -eq $Range['Min']))) { return $false }
    return -not ($Range.ContainsKey('Max') -and $Value -gt $Range['Max'])
}

# Whether text is a window size Godot can open: two whole numbers from 1 to $KitMaxResolution.
function Test-KitResolution([string]$Text) {
    $m = [regex]::Match($Text, '\A(?<w>[0-9]{1,5})x(?<h>[0-9]{1,5})\z')
    if (-not $m.Success) { return $false }
    foreach ($side in 'w', 'h') { if ([int]$m.Groups[$side].Value -lt 1 -or [int]$m.Groups[$side].Value -gt $script:KitMaxResolution) { return $false } }
    return $true
}

# Whether text is written like a Godot version: 4.8, 4.8.1, 4.8-rc1, Godot.NET.Sdk's 4.8.0-rc.1, the release tag 4.8-stable, or
# a build of one's own (4.8-custom, with GODOT_BIN); the suffixes Get-GodotVersionFromProject reads from a .csproj.
function Test-KitGodotVersion([string]$Text) {
    return $Text -cmatch '\A[0-9]{1,4}\.[0-9]{1,4}(\.[0-9]{1,4})?(-[a-z]+\.?[0-9]{0,4})?\z'
}

# The values that belong to no set: numbers out of range, a size no window can have, a version no Godot can have. Checked
# before a project is looked for, so nothing is installed, built or started for them. An empty -Resolution or -GodotVersion is
# one not given (a workflow passes its empty input on).
function Assert-KitArgumentValues($ParamBlock, [string]$Command, [hashtable]$Bound) {
    foreach ($p in $ParamBlock.Parameters) {
        $name = $p.Name.VariablePath.UserPath
        if (-not $Bound.ContainsKey($name)) { continue }
        $range = $script:KitArgumentRanges["$Command/$name"] ?? $script:KitArgumentRanges[$name]
        if ($range -and -not (Test-KitNumberInRange $Bound[$name] $range)) { Stop-GodotCi "-$(Get-KitFlagName $p) must be $($range['Is']), not $($Bound[$name])" 'invalid-arguments' }
    }
    $resolution = "$($Bound['Resolution'])"
    if ($resolution -and -not (Test-KitResolution $resolution)) {
        Stop-GodotCi "-Resolution must be <width>x<height>, each 1 to $script:KitMaxResolution, like 1920x1080, not '$resolution'" 'invalid-arguments'
    }
    $version = "$($Bound['GodotVersion'])"
    if ($version -and -not (Test-KitGodotVersion $version)) {
        Stop-GodotCi "-GodotVersion must be a Godot release, like 4.7.2 or 4.8-rc1, not '$version'" 'invalid-arguments'
    }
}

# What PowerShell would have refused before the script started, refused here with invalid-arguments so -Json still gives
# one document: a flag hyperdot.ps1 does not have, a word too many, a command or a value outside its set. (A flag left
# without its value, or a value of the wrong type such as -Retry abc, still fails in PowerShell's binding.)
function Assert-KitArguments($ParamBlock, [hashtable]$Bound) {
    $flags = @{}   # variable name -> the flag as written
    foreach ($p in $ParamBlock.Parameters) { if ($p.Name.VariablePath.UserPath -ne 'UnboundArguments') { $flags[$p.Name.VariablePath.UserPath] = Get-KitFlagName $p } }
    $names = @($flags.Values | Sort-Object)
    if ($Bound.ContainsKey('UnboundArguments')) {
        $words = @($Bound['UnboundArguments'] | ForEach-Object { "$_" })
        $flag = @($words | Where-Object { $_ -match '^-[A-Za-z]' })
        if ($flag.Count) {
            $name = $flag[0].TrimStart('-').TrimEnd(':')
            $closest = Get-ClosestName $name.ToLowerInvariant() @($names | ForEach-Object { $_.ToLowerInvariant() })
            $suggestion = if ($closest) { " (did you mean -$(@($names | Where-Object { $_ -eq $closest })[0])?)" } else { '' }
            Stop-GodotCi "-$name is not a parameter of hyperdot.ps1$suggestion; docs/reference.md lists them all" 'invalid-arguments'
        }
        $gameFlag = @($words | Where-Object { $_.StartsWith('--') })
        if ($gameFlag.Count) {
            Stop-GodotCi "'$($gameFlag[0])' belongs to no parameter: the game's own flags go to -GameArgs as one list, e.g. -GameArgs '--seed=3','$($gameFlag[0])'" 'invalid-arguments'
        }
        Stop-GodotCi "'$($words -join ' ')' belongs to no parameter: name the parameter it is for (e.g. -Project <folder>) and quote a value with spaces" 'invalid-arguments'
    }
    $sets = Get-KitParameterSets $ParamBlock
    foreach ($name in $sets.Keys) {
        if (-not $Bound.ContainsKey($name)) { continue }
        $value = "$($Bound[$name])"
        if ($value -in $sets[$name]) { continue }
        $closest = if ($value -match "[A-Za-z]") { Get-ClosestName $value.ToLowerInvariant() $sets[$name] } else { $null }
        $suggestion = if ($closest) { " (did you mean ${closest}?)" } else { '' }
        if ($name -eq 'Command') { Stop-GodotCi "'$value' is not a command of hyperdot.ps1$suggestion; the commands: $($sets[$name] -join ', ')" 'invalid-arguments' }
        Stop-GodotCi "-$($flags[$name]) $value is not one of: $($sets[$name] -join ', ')$suggestion" 'invalid-arguments'
    }
}

# A build that cannot write its output because a process still holds it (a game a bot run left open keeps its dll):
# MSBuild reports MSB3027 or MSB3021, or the operating system's own words, and `dotnet test` then fails with no test
# result at all. The text for the first such line, naming the file and, when MSBuild says, the process holding it; $null
# when the lines hold none.
function Get-LockedFileProblem([string[]]$Lines) {
    foreach ($line in $Lines) {
        $m = [regex]::Match($line, 'MSB3027: Could not copy "(?<src>[^"]+)" to "(?<dst>[^"]+)"\..*?locked by: "(?<who>[^"]+)"')
        if ($m.Success) { return "the build could not write $($m.Groups['dst'].Value): it is locked by $($m.Groups['who'].Value); close that process (a game a bot run left open?) and run again" }
        $m = [regex]::Match($line, "(?:MSB3021|MSB3027)[^']*(?:Unable to copy file|Could not copy) ""(?<src>[^""]+)"" to ""(?<dst>[^""]+)""[^']*'(?<file>[^']+)' because it is being used by another process")
        if ($m.Success) { return "the build could not write $($m.Groups['dst'].Value): '$($m.Groups['file'].Value)' is being used by another process; close it (a game a bot run left open?) and run again" }
        $m = [regex]::Match($line, "The process cannot access the file '(?<file>[^']+)' because it is being used by another process")
        if ($m.Success) { return "the build could not write '$($m.Groups['file'].Value)': it is being used by another process; close it (a game a bot run left open?) and run again" }
    }
    return $null
}
