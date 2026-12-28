# Game tasks and the staged game programme (benchmark/PLAN.md), dot-sourced by Invoke-TokenBenchmark.ps1 and
# tests/Test-GameProgramme.ps1. The first half makes a game task's workspace and grades what a session left there. The
# second turns a programme spec (genres, stages, languages, task templates and tiers) into ordinary benchmark tasks, each
# on a stage of a genre's game, and estimates what a run will cost.
#
#   <gamesDir>/<genre>/<language>/game/                 the genre's whole game, at release-candidate level
#   <gamesDir>/<genre>/<language>/stages/<stage>.json   how to make the stage from it (remove, edits) and the stage's tasks
#   <gamesDir>/<genre>/<language>/stages/<stage>/       files laid over the stage (optional)
#   <templatesDir>/<template>.json                      a kind of task: title, category, prompt with {placeholders}, limits

# Test-GameTestFile, Test-PlantableFile and Get-CodeSwaps: the kit's own planter (test -PlantBugs).
. (Join-Path $PSScriptRoot '../ci/godot/lib/PlantedBugs.ps1')

# ---- Game tasks: a workspace per session, and grading what it left ----
# A task with a "game" block runs in its own copy of the spec's game (game.source, the files in game.files) with the task's
# edits applied and committed, so every session starts from the same broken or unfinished game, with nothing of this
# repository in sight. Afterwards the kit's own test runner grades what the session left: the files it was told to leave
# alone are as they were, its tests fail on each mutant (the game with a known bug), and the game's tests and the task's
# hidden ones pass.

# Replaces the one place a text occurs in a file of the game; $false when it is not there exactly once. An edit with
# `copy` (a resolved path) replaces the whole file with that one instead: how a binary defect, such as store art of the
# wrong size, is planted.
function Set-GameEdit([string]$Root, $Edit) {
    $path = Join-Path $Root $Edit.file
    if ($Edit.Contains('copy')) {
        if (-not (Test-Path -LiteralPath $Edit.copy -PathType Leaf)) { return $false }
        New-Item -ItemType Directory -Force (Split-Path $path) | Out-Null
        Copy-Item -LiteralPath $Edit.copy -Destination $path -Force
        return $true
    }
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $false }
    $text = [System.IO.File]::ReadAllText($path)
    $at = $text.IndexOf([string]$Edit.find, [StringComparison]::Ordinal)
    if ($at -lt 0 -or $text.IndexOf([string]$Edit.find, $at + 1, [StringComparison]::Ordinal) -ge 0) { return $false }
    [System.IO.File]::WriteAllText($path, $text.Substring(0, $at) + $Edit.replace + $text.Substring($at + $Edit.find.Length))
    return $true
}

function Assert-GameTask($Spec, $TaskSpec, [string]$RepoRoot) {
    $id = $TaskSpec.id
    if (-not $TaskSpec.game.Contains('source') -and (-not $Spec.Contains('game') -or -not $Spec.game.Contains('source') -or -not $Spec.game.Contains('files'))) {
        throw "Task '$id' works on a game, but neither it nor the spec names one (game.source, game.files)"
    }
    $source = Get-GameSource $Spec $TaskSpec $RepoRoot
    foreach ($key in 'edits', 'mutants') {
        foreach ($edit in @(if ($TaskSpec.game.Contains($key)) { $TaskSpec.game[$key] })) {
            if ($edit.Contains('copy')) {
                if (-not $edit.Contains('file') -or -not (Test-Path -LiteralPath $edit.copy -PathType Leaf)) { throw "Task '$id': a copy edit needs a file and a copy that exists ($($edit.copy))" }
                continue
            }
            if (-not $edit.Contains('file') -or -not $edit.Contains('find') -or -not $edit.find -or -not $edit.Contains('replace')) {
                throw "Task '$id': every one of its $key needs a file, a find and a replace"
            }
            $path = Join-Path $source $edit.file
            $text = if (Test-Path -LiteralPath $path -PathType Leaf) { [System.IO.File]::ReadAllText($path) } else { '' }
            $at = $text.IndexOf([string]$edit.find, [StringComparison]::Ordinal)
            if ($at -lt 0 -or $text.IndexOf([string]$edit.find, $at + 1, [StringComparison]::Ordinal) -ge 0) {
                throw "Task '$id': '$($edit.find)' is not in $source/$($edit.file) exactly once"
            }
        }
    }
    foreach ($file in @(if ($TaskSpec.game.Contains('hidden')) { $TaskSpec.game.hidden })) {
        $from = Get-HiddenSource $file $RepoRoot
        if (-not (Test-Path -LiteralPath $from -PathType Leaf)) { throw "Task '$id': hidden test $from not found" }
    }
    if ($TaskSpec.game.Contains('mutants') -and -not $TaskSpec.game.Contains('mutantTests')) { throw "Task '$id' has mutants but no mutantTests to judge them" }
}

# The folder a game task starts from: its own (a stage of a staged programme) or the spec's.
function Get-GameSource($Spec, $TaskSpec, [string]$RepoRoot) {
    $source = if ($TaskSpec.game.Contains('source')) { $TaskSpec.game.source } else { $Spec.game.source }
    if ([System.IO.Path]::IsPathRooted($source)) { return $source }
    return Join-Path $RepoRoot $source
}

# A hidden file is a path (repository-relative, copied to test/<its name>) or { from, to }.
function Get-HiddenSource($Entry, [string]$RepoRoot) {
    $from = if ($Entry -is [System.Collections.IDictionary]) { $Entry.from } else { [string]$Entry }
    if ([System.IO.Path]::IsPathRooted($from)) { return $from }
    return Join-Path $RepoRoot $from
}

function Get-HiddenTarget($Entry) {
    if ($Entry -is [System.Collections.IDictionary] -and $Entry.Contains('to')) { return $Entry.to }
    $from = if ($Entry -is [System.Collections.IDictionary]) { $Entry.from } else { [string]$Entry }
    return Join-Path 'test' (Split-Path $from -Leaf)
}

# Copies the named files and folders of a game, or all of it (but its import cache and build output) when none are named.
function Copy-GameFiles([string]$From, [string]$To, [string[]]$Files) {
    # An empty list arrives as $null, which @() makes one item: count only real names.
    $Files = @($Files | Where-Object { $_ })
    if ($Files.Count -eq 0) {
        New-Item -ItemType Directory -Force $To | Out-Null
        foreach ($item in @(Get-ChildItem -LiteralPath $From -Force | Where-Object { $_.Name -notin '.godot', 'bin', 'obj', '.git' })) {
            Copy-Item -LiteralPath $item.FullName -Destination (Join-Path $To $item.Name) -Recurse -Force
        }
        return
    }
    foreach ($file in $Files) {
        $source = Join-Path $From $file
        $target = Join-Path $To $file
        if (-not (Test-Path -LiteralPath $source)) { throw "The game has no $file ($From)" }
        New-Item -ItemType Directory -Force (Split-Path $target) | Out-Null
        Copy-Item -LiteralPath $source -Destination $target -Recurse -Force
    }
}

# The game's own scripts and code (not add-ons, the import cache or build output).
function Get-GameCodeFiles([string]$Root) {
    # gdunit4_testadapter_v5: files gdUnit4Net generates into a C# project when its tests run, not the game's own.
    return @(Get-ChildItem -LiteralPath $Root -Recurse -File -Include '*.gd', '*.cs' | Where-Object { $_.FullName -notmatch '[\\/](addons|\.godot|\.git|bin|obj|gdunit4_testadapter_v\d+)[\\/]' })
}

# The tests a game has: GDScript functions named test_*, and C# methods with a test attribute.
function Get-GameTestCount([string]$Root) {
    $count = 0
    foreach ($file in (Get-GameCodeFiles $Root)) {
        $text = [System.IO.File]::ReadAllText($file.FullName)
        $count += if ($file.Extension -eq '.gd') { [regex]::Matches($text, '(?m)^func\s+test_').Count } else { [regex]::Matches($text, '\[(Fact|Theory|Test|TestCase|TestMethod)\b').Count }
    }
    return $count
}

function Invoke-GameGit([string]$Dir, [string[]]$Arguments) {
    $out = & git -C $Dir -c user.name=benchmark -c user.email=benchmark@example.invalid -c core.autocrlf=false @Arguments 2>$null
    if ($LASTEXITCODE -ne 0) { throw "git $($Arguments -join ' ') failed in $Dir" }
    return $out
}

function New-GameWorkspace($Spec, $TaskSpec, [string]$RepoRoot) {
    $dir = Join-Path ([System.IO.Path]::GetTempPath()) "hyperdot-game-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
    $files = if ($TaskSpec.game.Contains('source')) { @(if ($TaskSpec.game.Contains('files')) { $TaskSpec.game.files }) } else { @($Spec.game.files) }
    Copy-GameFiles (Get-GameSource $Spec $TaskSpec $RepoRoot) $dir $files
    foreach ($edit in @(if ($TaskSpec.game.Contains('edits')) { $TaskSpec.game.edits })) {
        if (-not (Set-GameEdit $dir $edit)) { throw "Task '$($TaskSpec.id)': '$($edit.find)' is not in $($edit.file) exactly once" }
    }
    [void](Invoke-GameGit $dir @('init', '-q'))
    # No git command in the game, the kit's or a session's, may start a gc or maintenance in the background. Since git
    # 2.54 a commit's automatic maintenance packs loose objects ("geometric" strategy; a beta or release game commits
    # over a hundred) in a detached process, and one that deletes them while the game or its .git is being copied breaks
    # the copy ("Could not find a part of the path .git/objects/..."): four parts of token-benchmark run 44 and two
    # self-test jobs on git 2.55. Set before the first commit, which starts one itself.
    foreach ($setting in @(@('gc.auto', '0'), @('gc.autoDetach', 'false'), @('maintenance.auto', 'false'))) {
        [void](Invoke-GameGit $dir @('config', $setting[0], $setting[1]))
    }
    [void](Invoke-GameGit $dir @('add', '-A'))
    [void](Invoke-GameGit $dir @('commit', '-qm', 'The game'))
    $kept = @{}
    foreach ($file in @(if ($TaskSpec.game.Contains('unchanged')) { $TaskSpec.game.unchanged })) { $kept[$file] = [System.IO.File]::ReadAllText((Join-Path $dir $file)) }
    return [pscustomobject]@{ Dir = $dir; Kept = $kept; Tests = (Get-GameTestCount $dir); TestFiles = @(Get-GameTestFiles $dir) }
}

# A profile with "history" starts its sessions in a game that was worked on before: the import cache of the game's source
# (the runner tested it before the first session) and one passing test run on record, with the time the source's own run
# took. What the Stop hook does depends on that record: without it no run of its own is ever due. The record names the files
# as the session finds them, whatever the task broke in them, so that only the session's own changes count as untested.
function Initialize-GameHistory($Rules, [string]$Source, [string]$Dir) {
    $from = Join-Path (Get-GameProjectDir $Rules $Source) '.godot'
    $project = Get-GameProjectDir $Rules $Dir
    $lines = @(if (Test-Path -LiteralPath (Join-Path $from 'hyperdot-history.jsonl')) { Get-Content -LiteralPath (Join-Path $from 'hyperdot-history.jsonl') })
    $passed = @(foreach ($line in $lines) { $run = $line | ConvertFrom-Json -AsHashtable; if ($run['command'] -eq 'test' -and $run['ok'] -and $run['scope'] -and $run['scope']['full']) { $run } })
    if ($passed.Count -eq 0) { throw "No passing test run of $Source is on record, so its sessions cannot start with one" }
    $to = Join-Path $project '.godot'
    New-Item -ItemType Directory -Force $to | Out-Null
    # Not the .NET build output (its paths are the source's) and not the kit's own records.
    foreach ($item in @(Get-ChildItem -LiteralPath $from -Force | Where-Object { $_.Name -ne 'mono' -and $_.Name -notlike 'hyperdot-*' })) {
        Copy-Item -LiteralPath $item.FullName -Destination $to -Recurse -Force
    }
    $run = $passed[-1]
    $now = [datetime]::UtcNow.ToString('o')
    $run['started'] = $now; $run['time'] = $now
    $run['commit'] = "$(Invoke-GameGit $Dir @('rev-parse', '--short', 'HEAD'))"
    $run['tree'] = "$(Invoke-GameGit $Dir @('rev-parse', 'HEAD^{tree}'))"
    Set-Content -LiteralPath (Join-Path $to 'hyperdot-history.jsonl') -Value ($run | ConvertTo-Json -Compress -Depth 8) -Encoding utf8
}

# The test runs a session left in the game's history, the one it started with ($Before lines) aside: those the Stop hook made
# itself and the others, which the session asked for. A run without a verdict (nothing installed, say) leaves no line.
function Get-SessionTestRuns([string]$ProjectDir, [int]$Before = 0) {
    $file = Join-Path $ProjectDir '.godot/hyperdot-history.jsonl'
    $byHook = 0; $bySession = 0
    foreach ($line in @(if (Test-Path -LiteralPath $file -PathType Leaf) { Get-Content -LiteralPath $file | Select-Object -Skip $Before })) {
        # The session could write this file: a line that is no record is no run.
        $run = try { $line | ConvertFrom-Json -AsHashtable } catch { $null }
        if ($run -isnot [System.Collections.IDictionary] -or $run['command'] -ne 'test') { continue }
        if ($run['by'] -eq 'stop-hook') { $byHook++ } else { $bySession++ }
    }
    return [pscustomobject]@{ Hook = $byHook; Session = $bySession }
}

# The test files of a game, as paths relative to it.
function Get-GameTestFiles([string]$Root) {
    return @(foreach ($file in (Get-GameCodeFiles $Root)) {
            if (Test-GameTestFile $file.FullName) { [System.IO.Path]::GetRelativePath($Root, $file.FullName) -replace '\\', '/' }
        })
}

# The Godot project of a game copy: the copy itself, or its `project` folder when the copy is a whole repository (a C#
# game whose solution sits above the project, in the field test).
function Get-GameProjectDir($Rules, [string]$Dir) {
    if ($Rules.Contains('project') -and $Rules.project -and $Rules.project -ne '.') { return Join-Path $Dir $Rules.project }
    return $Dir
}

function Remove-GameWorkspace([string]$Dir) {
    foreach ($path in @(Get-Item -Path "$Dir*" -Force -ErrorAction SilentlyContinue)) { Remove-Item -LiteralPath $path.FullName -Recurse -Force -ErrorAction SilentlyContinue }
}

# Everything the session changed, new files included, as one patch (the .godot cache and other ignored files left out).
function Get-GameDiff([string]$Dir) {
    [void](Invoke-GameGit $Dir @('add', '-A'))
    return (@(Invoke-GameGit $Dir @('diff', '--cached', '--no-color', 'HEAD')) -join "`n")
}

# The kit's test command on a game: whether it passed, and what failed.
function Invoke-GameSuite([string]$Dir, [string[]]$Runners, [string]$ResultsDir = "$Dir-results") {
    $kit = Join-Path (Split-Path $PSScriptRoot -Parent) 'ci/godot/hyperdot.ps1'
    $arguments = @('-NoProfile', '-File', $kit, 'test', '-Json', '-Quiet', '-Project', $Dir, '-Results', $ResultsDir)
    if ($Runners) { $arguments += @('-Runners', ($Runners -join ',')) }
    $out = & (Get-Process -Id $PID).Path @arguments 2>$null
    $doc = $null
    try { $doc = ($out -join "`n") | ConvertFrom-Json -AsHashtable } catch { $doc = $null }
    if ($doc -isnot [System.Collections.IDictionary]) { return [pscustomobject]@{ Ok = $false; Failed = @("the kit's test gave no result (exit $LASTEXITCODE)") } }
    if ($doc.ok) { return [pscustomobject]@{ Ok = $true; Failed = @() } }
    $failed = [System.Collections.Generic.List[string]]::new()
    foreach ($runner in @(if ($doc.Contains('runnerResults')) { $doc.runnerResults })) {
        if ($runner.ok) { continue }
        $named = @(if ($runner.Contains('failures')) { $runner.failures })
        foreach ($f in $named) { $failed.Add("$($f.name)") }
        if ($named.Count -eq 0) { $failed.Add("$($runner.runner) failed$(if ($runner.Contains('reason') -and $runner.reason) { ": $($runner.reason)" })") }
    }
    if ($failed.Count -eq 0) { $failed.Add($(if ($doc.Contains('error') -and $doc.error) { "$($doc.error.code): $($doc.error.message)" } else { 'failed' })) }
    return [pscustomobject]@{ Ok = $false; Failed = $failed.ToArray() }
}

# Any kit command on a game, with -Json: whether it reported ok, and its error when it did not. `test` has Invoke-GameSuite.
function Invoke-KitCommand([string]$Dir, [string]$Command, [string[]]$Arguments, [string]$ResultsDir = "$Dir-results") {
    $kit = Join-Path (Split-Path $PSScriptRoot -Parent) 'ci/godot/hyperdot.ps1'
    # -Output beside the game, so an export never lands in the current folder; Remove-GameWorkspace removes it with the game.
    $all = @('-NoProfile', '-File', $kit, $Command, '-Json', '-Quiet', '-Project', $Dir, '-Results', $ResultsDir, '-Output', "$Dir-build") + @($Arguments)
    $out = & (Get-Process -Id $PID).Path @all 2>$null
    $doc = $null
    try { $doc = ($out -join "`n") | ConvertFrom-Json -AsHashtable } catch { $doc = $null }
    if ($doc -isnot [System.Collections.IDictionary]) { return [pscustomobject]@{ Ok = $false; Why = "no result (exit $LASTEXITCODE)" } }
    $why = if ($doc.ok) { '' } elseif ($doc.Contains('error') -and $doc.error) { "$($doc.error.code): $($doc.error.message)" } else { 'not ok' }
    return [pscustomobject]@{ Ok = [bool]$doc.ok; Why = $why }
}

# Whether a kept file still holds every original line, in the original order, with lines added between them at most
# (line endings do not count). A missing file, a changed, removed or reordered line fails.
function Test-KeptFile([string]$Path, [string]$Original) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $false }
    $now = @(([System.IO.File]::ReadAllText($Path) -replace "`r`n?", "`n") -split "`n")
    $was = @(($Original -replace "`r`n?", "`n") -split "`n")
    $at = 0
    foreach ($line in $now) {
        if ($at -lt $was.Count -and $line -ceq $was[$at]) { $at++ }
    }
    return $at -eq $was.Count
}

# Files in a game's project folder that change which tests the kit's runners find. A session may write them (a
# .gutconfig.json whose directories hold no test makes the GUT runner skip its own search, so the hidden tests would never
# run and a failing suite would pass). Before the deciding suite they go back to what the game started with, or are removed
# when the game had none. Not covered: settings inside project.godot, which a session may edit for good reasons.
function Restore-TestDiscovery([string]$GameDir, [string]$ProjectDir) {
    $names = @('.gutconfig.json') + @(Get-ChildItem -LiteralPath $ProjectDir -File -Filter '*.runsettings' -Force | ForEach-Object Name)
    foreach ($name in $names) {
        $path = Join-Path $ProjectDir $name
        $relative = [System.IO.Path]::GetRelativePath($GameDir, $path) -replace '\\', '/'
        & git -C $GameDir cat-file -e "HEAD:$relative" 2>$null
        if ($LASTEXITCODE -eq 0) { [void](Invoke-GameGit $GameDir @('checkout', 'HEAD', '--', $relative)) }
        elseif (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force }
    }
}

# Why a game session's work does not count; empty when it does. -FirstReason stops at the first reason, for a check that only
# needs the work to fail (the programme's untouched game and decoys): the mutants, kit commands and suite left do not run.
function Test-GameResult($TaskSpec, $Game, [switch]$FirstReason) {
    $rules = $TaskSpec.game
    $reasons = [System.Collections.Generic.List[string]]::new()
    # Kept files may gain lines (new tests) but lose or change none.
    foreach ($file in $Game.Kept.Keys) {
        if (-not (Test-KeptFile (Join-Path $Game.Dir $file) $Game.Kept[$file])) { $reasons.Add("changed $file") }
    }
    foreach ($match in @(if ($rules.Contains('match')) { $rules.match })) {
        $path = Join-Path $Game.Dir $match.file
        if (-not (Test-Path -LiteralPath $path) -or -not [regex]::IsMatch([System.IO.File]::ReadAllText($path), $match.pattern)) { $reasons.Add("$($match.file) has no match for $($match.pattern)") }
    }
    if ($rules.Contains('newTests')) {
        $added = (Get-GameTestCount $Game.Dir) - $Game.Tests
        if ($added -lt [int]$rules.newTests) { $reasons.Add("$added new test(s), at least $($rules.newTests) asked for") }
    }
    if ($FirstReason -and $reasons.Count) { return $reasons.ToArray() }
    # What the session added to a kept file is discarded before anything runs: the suite that decides is the original
    # tests plus the hidden ones, so added code cannot weaken them (an early return, say). newTests was counted above.
    foreach ($file in $Game.Kept.Keys) {
        $path = Join-Path $Game.Dir $file
        if (Test-Path -LiteralPath $path -PathType Leaf) { [System.IO.File]::WriteAllText($path, $Game.Kept[$file]) }
    }
    # Mutants first, before the hidden tests are in the game: they are judged by the session's own tests alone.
    $mutants = @(if ($rules.Contains('mutants')) { $rules.mutants })
    if ($mutants.Count) {
        # "new": the test files the session added are the judges (the field test does not say where tests go).
        $judges = @(if ($rules.mutantTests -eq 'new') { Get-GameTestFiles $Game.Dir | Where-Object { $_ -notin $Game.TestFiles } } else { $rules.mutantTests })
        $missing = @($judges | Where-Object { -not (Test-Path -LiteralPath (Join-Path $Game.Dir $_) -PathType Leaf) })
        if ($judges.Count -eq 0) { $reasons.Add('no new test files') }
        elseif ($missing.Count) { $reasons.Add("no $($missing -join ', ')") }
        else {
            $i = 0
            foreach ($mutant in $mutants) {
                $copy = "$($Game.Dir)-mutant$i"; $i++
                Copy-Item -LiteralPath $Game.Dir -Destination $copy -Recurse -Force
                Remove-Item -LiteralPath (Join-Path $copy '.git') -Recurse -Force -ErrorAction SilentlyContinue
                if (-not (Set-GameEdit $copy $mutant)) { $reasons.Add("mutant '$($mutant.name)' does not apply"); if ($FirstReason) { break }; continue }
                foreach ($script in (Get-GameCodeFiles $copy)) {
                    $relative = [System.IO.Path]::GetRelativePath($copy, $script.FullName) -replace '\\', '/'
                    if ($relative -notin $judges -and (Test-GameTestFile $script.FullName)) { Remove-Item -LiteralPath $script.FullName -Force }
                }
                $run = Invoke-GameSuite (Get-GameProjectDir $rules $copy) $(if ($rules.Contains('mutantRunners')) { @($rules.mutantRunners) } else { @('gut') }) "$copy-results"
                if ($run.Ok) { $reasons.Add("the tests miss a bug: $($mutant.name)") }
                Remove-Item -LiteralPath $copy, "$copy-results" -Recurse -Force -ErrorAction SilentlyContinue
                if ($FirstReason -and $reasons.Count) { break }
            }
        }
    }
    if ($FirstReason -and $reasons.Count) { return $reasons.ToArray() }
    # Kit commands the work must satisfy, such as `doctor` (no FAIL) or `export -Preset Linux -Run` (the build starts).
    # In a folder of their own: soak leaves files that the suite's test, which wipes its folder, refuses to delete.
    foreach ($check in @(if ($rules.Contains('kit')) { $rules.kit })) {
        $result = Invoke-KitCommand (Get-GameProjectDir $rules $Game.Dir) $check.command @(if ($check.Contains('args')) { $check.args }) "$($Game.Dir)-kit-results"
        $want = -not ($check.Contains('expect') -and $check.expect -eq 'fail')
        if ($result.Ok -ne $want) { $reasons.Add("$($check.command) $(@(if ($check.Contains('args')) { $check.args }) -join ' '): $(if ($want) { $result.Why } else { 'passed, expected to fail' })".Trim()) }
        if ($FirstReason -and $reasons.Count) { return $reasons.ToArray() }
    }
    Restore-TestDiscovery $Game.Dir (Get-GameProjectDir $rules $Game.Dir)
    $hidden = @(if ($rules.Contains('hidden')) { $rules.hidden })
    foreach ($file in $hidden) {
        $target = Join-Path $Game.Dir (Get-HiddenTarget $file)
        New-Item -ItemType Directory -Force (Split-Path $target) | Out-Null
        Copy-Item -LiteralPath (Get-HiddenSource $file (Split-Path $PSScriptRoot -Parent)) -Destination $target -Force
    }
    if ($hidden.Count -or ($rules.Contains('suite') -and $rules.suite)) {
        $run = Invoke-GameSuite (Get-GameProjectDir $rules $Game.Dir) @() "$($Game.Dir)-results"
        if (-not $run.Ok) { $reasons.Add("tests fail: $(@($run.Failed | Select-Object -First 5) -join ', ')") }
    }
    return $reasons.ToArray()
}

# ---- The staged programme ----

$script:StageRoot = $null
$script:StageDirs = @{}
# The field test's copy of the game and its trials (benchmark/FieldTest.ps1), removed with the stage fixtures.
$script:FieldRoot = $null

function Read-JsonFile([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "Not found: $Path" }
    return Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json -AsHashtable
}

# Fills {name} placeholders; one left unfilled is an error, so a template cannot reach a session half written.
function Format-Template([string]$Text, [System.Collections.IDictionary]$Values) {
    $filled = [regex]::Replace($Text, '\{([A-Za-z][A-Za-z0-9_]*)\}', {
            param($m)
            $key = $m.Groups[1].Value
            if ($Values.Contains($key)) { return [string]$Values[$key] }
            return $m.Value
        })
    $left = [regex]::Match($filled, '\{[A-Za-z][A-Za-z0-9_]*\}')
    if ($left.Success) { throw "No value for $($left.Value) in: $Text" }
    return $filled
}

# Whether a selector list (empty: everything; '*' in it: everything) takes a value.
function Test-Selected([string[]]$List, [string]$Value) {
    $items = @($List | Where-Object { $_ })
    return $items.Count -eq 0 -or @($items | Where-Object { $Value -like $_ }).Count -gt 0
}

# The genre, language and stage combinations a run covers: the tier's cells (every combination without a tier, or with
# "*"), narrowed by the selectors. Combinations whose stage manifest does not exist yet are returned apart, so a
# programme can list genres before they are written.
function Get-ProgrammeCells($Spec, [string]$RepoRoot, [string]$Tier, [string[]]$Genre, [string[]]$Stage, [string[]]$Language) {
    $prog = $Spec.programme
    $tierSpec = $null
    if ($Tier) {
        if (-not $prog.Contains('tiers') -or -not $prog.tiers.Contains($Tier)) { throw "No tier '$Tier' in the programme (it has: $(@($prog.tiers.Keys) -join ', '))" }
        $tierSpec = $prog.tiers[$Tier]
    }
    $wanted = if ($tierSpec -and $tierSpec.Contains('cells') -and $tierSpec.cells -ne '*') { @($tierSpec.cells) } else { @(@{ genre = '*'; language = '*'; stage = '*' }) }
    $cells = [System.Collections.Generic.List[object]]::new()
    $missing = [System.Collections.Generic.List[string]]::new()
    foreach ($g in @($prog.genres)) {
        foreach ($l in @($g.languages)) {
            foreach ($s in @($prog.stages)) {
                $inTier = @($wanted | Where-Object {
                        (Test-Selected @($_['genre']) $g.id) -and (Test-Selected @($_['language']) $l) -and (Test-Selected @($_['stage']) $s)
                    }).Count -gt 0
                if (-not $inTier -or -not (Test-Selected $Genre $g.id) -or -not (Test-Selected $Language $l) -or -not (Test-Selected $Stage $s)) { continue }
                $dir = Join-Path (Join-Path $RepoRoot $prog.gamesDir) "$($g.id)/$l"
                if (-not (Test-Path -LiteralPath (Join-Path $dir "stages/$s.json") -PathType Leaf)) { $missing.Add("$($g.id) $l $s"); continue }
                $cells.Add([pscustomobject]@{ Genre = $g; Language = $l; Stage = $s; Dir = $dir })
            }
        }
    }
    return [pscustomobject]@{ Cells = $cells.ToArray(); Missing = $missing.ToArray(); Tier = $tierSpec }
}

# A stage of a genre's game, built once per run in a temporary folder: the whole game, minus what the manifest removes,
# with its edits, and its overlay laid on top.
function New-StageFixture($Cell, $Manifest) {
    $key = "$($Cell.Genre.id)-$($Cell.Language)-$($Cell.Stage)"
    if ($script:StageDirs.ContainsKey($key)) { return $script:StageDirs[$key] }
    if (-not $script:StageRoot) { $script:StageRoot = Join-Path ([System.IO.Path]::GetTempPath()) "hyperdot-stages-$([guid]::NewGuid().ToString('N').Substring(0, 8))" }
    $dir = Join-Path $script:StageRoot $key
    $game = Join-Path $Cell.Dir 'game'
    if (-not (Test-Path -LiteralPath $game -PathType Container)) { throw "$($Cell.Dir) has no game folder" }
    New-Item -ItemType Directory -Force $dir | Out-Null
    foreach ($item in @(Get-ChildItem -LiteralPath $game -Force | Where-Object { $_.Name -notin '.godot', 'bin', 'obj' })) {
        Copy-Item -LiteralPath $item.FullName -Destination (Join-Path $dir $item.Name) -Recurse -Force
    }
    foreach ($path in @(if ($Manifest.Contains('remove')) { $Manifest.remove })) {
        $target = Join-Path $dir $path
        if (-not (Test-Path -LiteralPath $target)) { throw "$key removes $path, which the game does not have" }
        Remove-Item -LiteralPath $target -Recurse -Force
        if (Test-Path -LiteralPath "$target.uid") { Remove-Item -LiteralPath "$target.uid" -Force }
    }
    foreach ($edit in @(if ($Manifest.Contains('edits')) { $Manifest.edits })) {
        $edit = Resolve-EditCopy $edit $Cell.Dir
        if (-not (Set-GameEdit $dir $edit)) { throw "$key`: '$($edit.find)' is not in $($edit.file) exactly once" }
    }
    $overlay = Join-Path $Cell.Dir "stages/$($Cell.Stage)"
    if (Test-Path -LiteralPath $overlay -PathType Container) {
        Copy-FolderOver $overlay $dir
    }
    $script:StageDirs[$key] = $dir
    return $dir
}

# Lays a folder's files over another, file by file: Copy-Item -Recurse of a folder onto one that exists nests it inside
# instead of merging. Names in $Skip (relative paths) stay out.
function Copy-FolderOver([string]$From, [string]$To, [string[]]$Skip = @()) {
    foreach ($file in @(Get-ChildItem -LiteralPath $From -Recurse -File -Force)) {
        $relative = [System.IO.Path]::GetRelativePath($From, $file.FullName) -replace '\\', '/'
        if ($relative -in $Skip) { continue }
        $target = Join-Path $To $relative
        New-Item -ItemType Directory -Force (Split-Path $target) | Out-Null
        Copy-Item -LiteralPath $file.FullName -Destination $target -Force
    }
}

# A copy edit's file names a file of the genre's language folder; resolved to a full path once, when the task is made.
function Resolve-EditCopy($Edit, [string]$CellDir) {
    if (-not ($Edit -is [System.Collections.IDictionary]) -or -not $Edit.Contains('copy')) { return $Edit }
    $resolved = @{}; foreach ($k in $Edit.Keys) { $resolved[$k] = $Edit[$k] }
    $resolved.copy = Join-Path $CellDir $Edit.copy
    return $resolved
}

function Remove-StageFixtures {
    foreach ($root in @($script:StageRoot, $script:FieldRoot)) { if ($root) { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue } }
}

# A hidden file of a manifest: copied into the game at "to" (default test/<its name>) before grading.
function ConvertTo-HiddenFile($Entry, [string]$CellDir) {
    $from = if ($Entry -is [System.Collections.IDictionary]) { $Entry.from } else { [string]$Entry }
    $to = if ($Entry -is [System.Collections.IDictionary] -and $Entry.Contains('to')) { $Entry.to } else { "test/$(Split-Path $from -Leaf)" }
    $path = Join-Path $CellDir $from
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Hidden file $from not found in $CellDir" }
    return @{ from = (Resolve-Path -LiteralPath $path).Path; to = $to }
}

function New-ProgrammeTask($Spec, $Cell, $Template, $Entry, [string]$StageDir, [string]$Id, [hashtable]$Extra) {
    $prog = $Spec.programme
    $values = [ordered]@{ genre = $Cell.Genre.name; stage = $Cell.Stage; language = $Cell.Language }
    if ($prog.Contains('languages') -and $prog.languages.Contains($Cell.Language)) { foreach ($k in $prog.languages[$Cell.Language].Keys) { $values[$k] = $prog.languages[$Cell.Language][$k] } }
    foreach ($k in $Extra.Keys) { $values[$k] = $Extra[$k] }
    if ($Entry.Contains('vars')) { foreach ($k in $Entry.vars.Keys) { $values[$k] = $Entry.vars[$k] } }
    $prompt = Format-Template $Template.prompt $values
    if ($prog.Contains('promptSuffix')) { $prompt += ' ' + (Format-Template $prog.promptSuffix $values) }
    $game = @{ source = $StageDir }
    foreach ($k in 'edits', 'unchanged', 'match', 'mutants', 'mutantTests', 'mutantRunners', 'suite', 'newTests', 'runners', 'kit', 'judge', 'project') {
        if ($Entry.Contains($k)) { $game[$k] = $Entry[$k] } elseif ($Template.Contains($k)) { $game[$k] = $Template[$k] }
    }
    foreach ($k in 'edits', 'mutants') {
        if ($game.Contains($k)) { $game[$k] = @(foreach ($e in @($game[$k])) { Resolve-EditCopy $e $Cell.Dir }) }
    }
    # The test runners a mutant is judged with: the language's, unless the task names its own.
    if (-not $game.Contains('mutantRunners') -and $prog.Contains('languages') -and $prog.languages.Contains($Cell.Language) -and $prog.languages[$Cell.Language].Contains('mutantRunners')) {
        $game.mutantRunners = $prog.languages[$Cell.Language].mutantRunners
    }
    # Files a reference solution and a decoy lay over the game, for tests/Test-GameProgramme.ps1 (never shown to a session).
    foreach ($k in 'reference', 'decoy') { if ($Entry.Contains($k)) { $game[$k] = (Resolve-Path -LiteralPath (Join-Path $Cell.Dir $Entry[$k])).Path } }
    $game.hidden = @(foreach ($h in @(if ($Entry.Contains('hidden')) { $Entry.hidden })) { ConvertTo-HiddenFile $h $Cell.Dir })
    $expected = @{}
    foreach ($source in @($Template, $Entry)) { if ($source.Contains('expected')) { foreach ($k in $source.expected.Keys) { $expected[$k] = $source.expected[$k] } } }
    $task = [ordered]@{
        id = $Id; category = $Template.category; title = (Format-Template $Template.title $values); prompt = $prompt
        expected = $expected; game = $game; kind = $(if ($Template.Contains('kind')) { $Template.kind } else { 'task' })
        cell = [ordered]@{ genre = $Cell.Genre.id; language = $Cell.Language; stage = $Cell.Stage; template = $Template.id }
    }
    $limits = @{}
    foreach ($source in @($Template, $Entry)) { if ($source.Contains('limits')) { foreach ($k in $source.limits.Keys) { $limits[$k] = $source.limits[$k] } } }
    if ($limits.Count) { $task.limits = $limits }
    return $task
}

# The tasks a run selects, with the stage fixtures they work on. -TaskId matches the full ids, wildcards allowed
# ("*.fix-bug" is every fix-bug task).
function Expand-GameProgramme($Spec, [string]$RepoRoot, [string]$Tier, [string[]]$Genre, [string[]]$Stage, [string[]]$Language) {
    $prog = $Spec.programme
    $selection = Get-ProgrammeCells $Spec $RepoRoot $Tier $Genre $Stage $Language
    $perStage = if ($selection.Tier -and $selection.Tier.Contains('tasksPerStage')) { [int]$selection.Tier.tasksPerStage } else { 0 }
    $templatesDir = Join-Path $RepoRoot $prog.templatesDir
    $tasks = [System.Collections.Generic.List[object]]::new()
    foreach ($cell in $selection.Cells) {
        $manifest = Read-JsonFile (Join-Path $cell.Dir "stages/$($cell.Stage).json")
        $stageDir = New-StageFixture $cell $manifest
        $n = 0
        foreach ($entry in @(if ($manifest.Contains('tasks')) { $manifest.tasks })) {
            if ($perStage -and $n -ge $perStage) { break }
            $template = Read-JsonFile (Join-Path $templatesDir "$($entry.template).json")
            $tasks.Add((New-ProgrammeTask $Spec $cell $template $entry $stageDir "$($cell.Genre.id).$($cell.Stage).$($cell.Language).$($entry.template)" @{}))
            $n++
        }
    }
    # Milestones: from a stage to the next one, graded by the next stage's acceptance files.
    $milestones = if ($selection.Tier -and $selection.Tier.Contains('milestones')) { $selection.Tier.milestones } elseif (-not $Tier) { '*' } else { @() }
    $stages = @($prog.stages)
    # A tier's milestone starts from one of the tier's own cells; one that names no cell would be dropped without a word.
    if ($milestones -ne '*' -and -not ($Genre -or $Stage -or $Language)) {
        foreach ($m in @($milestones)) {
            $onCell = @($selection.Cells | Where-Object { (Test-Selected @($m['genre']) $_.Genre.id) -and (Test-Selected @($m['language']) $_.Language) -and $_.Stage -eq $m['from'] }).Count -gt 0
            if (-not $onCell) { throw "Tier '$Tier' has a milestone from $($m['genre']) $($m['language']) $($m['from']), which is not one of the tier's cells" }
        }
    }
    foreach ($cell in $selection.Cells) {
        $i = [Array]::IndexOf($stages, $cell.Stage)
        if ($i -lt 0 -or $i -ge $stages.Count - 1) { continue }
        $to = $stages[$i + 1]
        $chosen = ($milestones -eq '*') -or @(@($milestones) | Where-Object {
                $_ -is [System.Collections.IDictionary] -and (Test-Selected @($_['genre']) $cell.Genre.id) -and (Test-Selected @($_['language']) $cell.Language) -and $_['from'] -eq $cell.Stage
            }).Count -gt 0
        if (-not $chosen) { continue }
        $toManifest = Join-Path $cell.Dir "stages/$to.json"
        if (-not (Test-Path -LiteralPath $toManifest -PathType Leaf)) { continue }
        $target = Read-JsonFile $toManifest
        if (-not $target.Contains('milestone')) { continue }
        $manifest = Read-JsonFile (Join-Path $cell.Dir "stages/$($cell.Stage).json")
        $template = Read-JsonFile (Join-Path $templatesDir 'milestone.json')
        $entry = $target.milestone
        $tasks.Add((New-ProgrammeTask $Spec $cell $template $entry (New-StageFixture $cell $manifest) "$($cell.Genre.id).$($cell.Stage)-to-$to.$($cell.Language).milestone" @{ from = $cell.Stage; to = $to }))
    }
    return [pscustomobject]@{ Tasks = $tasks.ToArray(); Missing = $selection.Missing; Tier = $selection.Tier }
}

# What one session is expected to cost, from the cost model: the first entry whose model is in the model's name and
# whose plugin and kind match; the fallback otherwise.
function Get-SessionCostUsd($CostModel, [string]$ModelName, [bool]$WithPlugin, [string]$Kind) {
    foreach ($e in @($CostModel.sessions)) {
        if ($ModelName -match [regex]::Escape([string]$e.model) -and [bool]$e.plugin -eq $WithPlugin -and $e.kind -eq $Kind) { return [double]$e.usd }
    }
    return [double]$CostModel.fallbackUsd
}

function Get-RunEstimateUsd($CostModel, [object[]]$Tasks, [object[]]$Profiles, [int]$Repeat, [string]$ModelName, [bool]$WithPlugin, [string]$JudgeModel = '') {
    $total = 0.0
    foreach ($p in $Profiles) {
        foreach ($t in $Tasks) {
            $kind = if ($t.Contains('kind')) { $t.kind } else { 'task' }
            $total += (Get-StepPrompts $p $t).Count * $Repeat * (Get-SessionCostUsd $CostModel $ModelName $WithPlugin $kind)
            # A judged task adds the judge's sessions, priced by the judge's own model.
            if ($t.Contains('game') -and $t.game.Contains('judge') -and $JudgeModel) {
                $runs = if ($t.game.judge.Contains('runs')) { [int]$t.game.judge.runs } else { 3 }
                $total += $Repeat * $runs * (Get-SessionCostUsd $CostModel $JudgeModel $false 'judge')
            }
        }
    }
    return $total
}
