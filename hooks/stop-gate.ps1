#Requires -Version 7.6
# Stop hook: Claude may not end its turn while the game's code or scenes changed after the last passing full test run
# started. The hook runs those tests itself when it can (stop-run.ps1; HYPERDOT_STOP_RUN=off leaves them to Claude), and tells
# Claude to when it cannot. It reads each project's run history (.godot/hyperdot-history.jsonl, written by hyperdot.ps1) and compares the
# tree that run tested with the files as they are (ci/godot/lib/WorkingTree.ps1, which status uses too). Every project at
# or below the working folder is checked. Each set of changes is blocked once: if Claude stops again without a new test run,
# it is let through, because it was told and must now explain why the tests were not run (no Godot on this machine, for
# example). That keeps the gate from looping. Set HYPERDOT_STOP_GATE=off to disable it.
# It has a time budget (HYPERDOT_STOP_GATE_SECONDS, 20) inside the timeout hooks.json gives it, since a hook that times out
# lets the turn end without a word: when the budget runs out it blocks once per session and says so.
# It also blocks, once per verdict, a reply that presents pictures the godot-verifier subagent did not pass (Get-PictureBlock).
# It shows each change to the game's design record once too: a pillar, a rejected idea, a won't feature or an accepted decision
# edited or removed, a decision newly Accepted, a new autoload no decision allows, a must feature's last tagged test gone
# (ci/godot/lib/DesignGate.ps1). HYPERDOT_DESIGN_GATE=off turns off this part alone.
# It is not a design or code review: a change that passes its tests and leaves the record alone, but is badly structured or
# off scope, gets through (that is the job of the godot-architect and godot-design-reviewer subagents and of /game).
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 3.0

# A passing `test -Runners content` run: every runner detection selected except the game's own tests, without -Filter. The
# kit records it as scope.content, so no detection is needed here. A full run covers content changes too.
function Test-ContentRun($Run) {
    if (-not $Run.ok -or -not $Run.PSObject.Properties['scope'] -or -not $Run.scope) { return $false }
    if ($Run.scope.PSObject.Properties['filter'] -and $Run.scope.filter) { return $false }
    return [bool]($Run.scope.PSObject.Properties['content'] -and $Run.scope.content)
}

# The picture gate: pictures the godot-verifier subagent did not pass must not be shown as a result. The verifier records
# each verdict in .godot/hyperdot-handoffs.jsonl (`status -Handoff`). When its newest verdict on a `shot` run is anything but
# PASS or SHOW (FAIL, DO NOT SHOW, or NOT RUN: nobody looked), a reply after it that names a .png made since its last passing
# `shot` verdict (the failed rounds and any picture made after them) is blocked once, unless the reply starts with the
# verdict: the user asked to see them, or the failure is being reported. Verdicts on tests, benchmarks or exports do not count.
$script:PassedVerdict = '(?i)^\W*(verdict\W*)?(PASS(ED|ES)?|SHOW)\b'
$script:FailedVerdict = '(?i)^\W*(verdict\W*)?(FAIL(ED|S|URE)?|DON.?T SHOW|DO NOT SHOW|NOT RUN|BLOCKED|INCONCLUSIVE)\b'
# How long after a failed verdict its pictures stay gated.
$script:PictureGateHours = 6
# The assistant's replies in the turn that is ending, oldest first, each with its Text and Time (UTC; $null when the
# transcript gives none): the transcript's assistant text after the last message the user typed (a tool result is not one).
# Only the transcript's tail is read; it can be large.
function Get-TurnReplies([string]$Transcript) {
    if (-not $Transcript -or -not (Test-Path -LiteralPath $Transcript -PathType Leaf)) { return @() }
    $stream = [System.IO.File]::Open($Transcript, 'Open', 'Read', 'ReadWrite')
    try {
        $start = [math]::Max(0, $stream.Length - 4MB)
        $null = $stream.Seek($start, 'Begin')
        $text = [System.IO.StreamReader]::new($stream, [System.Text.UTF8Encoding]::new($false)).ReadToEnd()
    } finally { $stream.Dispose() }
    $lines = @($text -split "`n")
    if ($start -gt 0 -and $lines.Count -gt 0) { $lines = @($lines | Select-Object -Skip 1) }
    $replies = [System.Collections.Generic.List[object]]::new()
    foreach ($line in $lines) {
        if (-not $line.Trim()) { continue }
        Assert-TreeTime
        try { $entry = $line | ConvertFrom-Json -AsHashtable } catch { continue }
        if ($entry -isnot [System.Collections.IDictionary] -or $entry['isSidechain']) { continue }
        $message = $entry['message']
        if ($message -isnot [System.Collections.IDictionary]) { continue }
        $content = $message['content']
        if ($entry['type'] -eq 'user') {
            $typed = $content -is [string] -or @($content | Where-Object { $_ -is [System.Collections.IDictionary] -and $_['type'] -eq 'text' }).Count -gt 0
            if ($typed -and -not $entry['isMeta']) { $replies.Clear() }
        } elseif ($entry['type'] -eq 'assistant') {
            foreach ($block in @($content)) {
                if ($block -is [System.Collections.IDictionary] -and $block['type'] -eq 'text' -and $block['text']) {
                    $time = $null
                    if ($entry['timestamp']) { try { $time = ([datetime]$entry['timestamp']).ToUniversalTime() } catch { $time = $null } }
                    $replies.Add([pscustomobject]@{ Text = [string]$block['text']; Time = $time })
                }
            }
        }
    }
    return , $replies.ToArray()
}

# The .png paths a reply names: in backticks or a Markdown link (spaces allowed), or bare; file:// and res:// prefixes
# and URL escapes removed.
function Get-NamedPictures([string]$Reply) {
    $found = [System.Collections.Generic.List[string]]::new()
    foreach ($pattern in '`([^`\r\n]+?\.png)`', '\]\(<?([^)>\r\n]+?\.png)>?\)', '[^\s`''"()<>\[\]|*]+\.png\b') {
        foreach ($m in [regex]::Matches($Reply, $pattern, 'IgnoreCase')) {
            $value = if ($m.Groups.Count -gt 1 -and $m.Groups[1].Success) { $m.Groups[1].Value } else { $m.Value }
            $value = $value.Trim().TrimEnd('.', ',', ':', ';')
            $isFile = $value -match '^(?i)file://'
            if ($value -match '%[0-9A-Fa-f]{2}') { $value = [uri]::UnescapeDataString($value) }
            if ($isFile) {
                $value = $value -replace '^(?i)file://', ''
                if ($value -match '^/[A-Za-z]:') { $value = $value.Substring(1) }
            }
            $value = $value -replace '^(?i)res://', ''
            if ($value) { $found.Add($value) }
        }
    }
    return @($found | Sort-Object -Unique)
}

# A verdict's time in UTC, or $null when it has none that parses.
function Get-VerdictTime($Verdict) {
    try { return ([datetime]$Verdict.time).ToUniversalTime() } catch { return $null }
}

# Where a named picture is on disk: as written (absolute, or against the working folder or the project), else a file under
# the project's screenshots/ folder whose path ends with the name (a reply may shorten the folders, and a bare path is cut
# at its first space). A path elsewhere that does not exist matches nothing there. $null when not found.
function Resolve-NamedPicture([string]$Name, [string]$ProjectDir, [string]$Cwd) {
    $tries = @(if ([System.IO.Path]::IsPathRooted($Name)) { $Name } else { Join-Path $Cwd $Name; Join-Path $ProjectDir $Name })
    foreach ($try in $tries) { if (Test-Path -LiteralPath $try -PathType Leaf) { return $try } }
    $leaf = Split-Path $Name -Leaf
    $folder = Join-Path $ProjectDir 'screenshots'
    $tail = (($Name -replace '\\', '/') -replace '^(\./)+', '').TrimStart('/')
    if ($leaf -and (Test-Path -LiteralPath $folder)) {
        $hit = @(Get-ChildItem -LiteralPath $folder -Recurse -File -Filter $leaf -ErrorAction SilentlyContinue |
            Where-Object {
                $full = $_.FullName -replace '\\', '/'
                $full.EndsWith("/$tail", [System.StringComparison]::OrdinalIgnoreCase) -or $full.EndsWith(" $tail", [System.StringComparison]::OrdinalIgnoreCase)
            } | Select-Object -First 1)
        if ($hit.Count -gt 0) { return $hit[0].FullName }
    }
    return $null
}

# The reason to block, or '' to let the turn through. $Replies are the turn's replies (Get-TurnReplies); only those after
# the verdict count, as a reply before it (asking the verifier to look) presents nothing.
function Get-PictureBlock([string]$ProjectDir, [string]$Cwd, [object[]]$Replies) {
    $file = Join-Path $ProjectDir '.godot/hyperdot-handoffs.jsonl'
    if (-not (Test-Path -LiteralPath $file)) { return '' }
    $verdicts = @(Get-Content -LiteralPath $file | Where-Object { $_.Trim() -and (Test-Json -Json $_ -ErrorAction SilentlyContinue) } | ConvertFrom-Json |
        Where-Object {
            $_.PSObject.Properties['subagent'] -and $_.subagent -eq 'godot-verifier' -and $_.PSObject.Properties['verdict'] -and
            $_.PSObject.Properties['checked'] -and "$($_.checked)" -match '(?i)\bshot\b' -and $null -ne (Get-VerdictTime $_)
        })
    if ($verdicts.Count -eq 0) { return '' }
    $newest = $verdicts[$verdicts.Count - 1]
    if ("$($newest.verdict)" -match $script:PassedVerdict) { return '' }
    $until = Get-VerdictTime $newest
    if ((Get-Date).ToUniversalTime() -gt $until.AddHours($script:PictureGateHours)) { return '' }
    # The rounds that did not pass go back to the last passing shot verdict: a picture from an earlier failed round is no better.
    $from = $until.AddHours(-24)
    for ($i = $verdicts.Count - 2; $i -ge 0; $i--) {
        if ("$($verdicts[$i].verdict)" -match $script:PassedVerdict) { $from = Get-VerdictTime $verdicts[$i]; break }
    }
    $stamp = "$($until.Ticks)"
    $state = Join-Path $ProjectDir '.godot/hyperdot-stop-gate-pictures'
    if ((Test-Path -LiteralPath $state) -and (Get-Content -LiteralPath $state -Raw).Trim() -eq $stamp) { return '' }
    $failed = [System.Collections.Generic.List[string]]::new()
    foreach ($entry in $Replies) {
        if ($null -ne $entry.Time -and $entry.Time -lt $until) { continue }
        $reply = $entry.Text
        $first = @($reply -split "`n" | Where-Object { $_.Trim() } | Select-Object -First 1)
        if ($first.Count -gt 0 -and $first[0] -match $script:FailedVerdict) { continue }
        foreach ($name in Get-NamedPictures $reply) {
            $path = Resolve-NamedPicture $name $ProjectDir $Cwd
            if (-not $path) { continue }
            $item = Get-Item -LiteralPath $path -Force
            $made = if ($item.CreationTimeUtc -gt $item.LastWriteTimeUtc) { $item.CreationTimeUtc } else { $item.LastWriteTimeUtc }
            if ($made -gt $from) { $failed.Add($name) }
        }
    }
    if ($failed.Count -eq 0) { return '' }
    New-Item -ItemType Directory -Force (Split-Path $state) | Out-Null
    Set-Content -LiteralPath $state -Value $stamp -NoNewline
    $names = @($failed | Sort-Object -Unique | Select-Object -First 5) -join ', '
    return "The godot-verifier did not pass the pictures of this check ($($until.ToString('o')): $($newest.verdict)), and this reply " +
        "presents pictures from it or made since: $names. Do not present them as a result: fix the cause and check again, drop " +
        "the failing options, or report the failure and the next step. If the user asked to see them, start the reply with the verdict."
}

# The projects to check, shallowest first: every project.godot at or below the working folder, outside addons and
# .gdignore'd folders, else the game the working folder is inside (Claude working in its scripts/ folder), unless a
# .gdignore'd folder on the way up says this is not the game's own code (the kit placed inside a game).
function Find-GateProjects([string]$Cwd) {
    $found = [System.Collections.Generic.List[string]]::new()
    $level = @($Cwd)
    for ($depth = 0; $depth -le 3 -and $level.Count -gt 0; $depth++) {
        $next = [System.Collections.Generic.List[string]]::new()
        foreach ($folder in $level) {
            # Out of time: what is found so far, shallowest first, is what gets checked.
            if ($found.Count -gt 0 -and (& $script:TreeTimeLeft) -le 0) { return $found.ToArray() }
            if (Test-Path -LiteralPath (Join-Path $folder 'project.godot') -PathType Leaf) { $found.Add($folder) }
            foreach ($child in Get-ChildItem -LiteralPath $folder -Directory -Force -ErrorAction SilentlyContinue) {
                # A dot folder is a tool's (.godot, .git, .claude/worktrees with another chat's copy of the game).
                if ($child.Name.StartsWith('.') -or $child.Name -eq 'addons' -or $child.LinkType -or
                    [System.IO.File]::Exists([System.IO.Path]::Join($child.FullName, '.gdignore'))) { continue }
                $next.Add($child.FullName)
            }
        }
        $level = $next.ToArray()
    }
    if ($found.Count -gt 0) { return $found.ToArray() }
    $dir = (Get-Item -LiteralPath $Cwd -Force).Parent
    while ($dir) {
        if (Test-Path -LiteralPath (Join-Path $dir.FullName '.gdignore')) { break }
        if (Test-Path -LiteralPath (Join-Path $dir.FullName 'project.godot')) { return @($dir.FullName) }
        $dir = $dir.Parent
    }
    return @()
}

# What to do about one project: $null to let the turn through; else Reason, why to block, with the State file and Stamp that
# record the block (written only once it is given), or Message, what to tell the user while the turn ends. Scope is the run that
# answers it, 'full' or 'content', with Tests, the runs on record; '' when the hook must not run it itself. $Main is the shallowest project.
function Get-TestBlock([string]$ProjectDir, [string]$Cwd, [bool]$StopAgain, [bool]$Main) {
    $history = Join-Path $ProjectDir '.godot/hyperdot-history.jsonl'
    # The history from before the Hyperdot rename, moved once (the kit does the same on its next run).
    $oldHistory = Join-Path $ProjectDir '.godot/godot-ci-history.jsonl'
    if (-not (Test-Path -LiteralPath $history) -and (Test-Path -LiteralPath $oldHistory)) { Move-Item -LiteralPath $oldHistory -Destination $history }
    $tests = @(if (Test-Path -LiteralPath $history) {
        foreach ($line in [System.IO.File]::ReadAllLines($history)) {
            if (-not $line.Contains('"test"')) { continue }
            Assert-TreeTime
            try { $run = ConvertFrom-Json -InputObject $line } catch { continue }
            if (Test-RunLine $run) { $run }
        }
    })
    $full = @($tests | Where-Object { $_.ok -and (Test-FullRun $_) })
    $lastOk = @($full | Select-Object -Last 1)
    $lastRun = @($tests | Select-Object -Last 1)
    $current = Get-WorkingTreeId $ProjectDir
    # Outside git nothing says which files are new: a second project that no test ever ran on is left alone.
    if (-not $current -and -not $Main -and $tests.Count -eq 0) { return $null }
    # A tree that passed a full run is tested code: a checkout, a pull or a merge can bring back one from before the newest run.
    if ($current -and @($full | Select-Object -Last 30 | Where-Object { "$(Get-RunField $_ 'tree')" -eq $current }).Count -gt 0) { return $null }

    $state = Join-Path $ProjectDir '.godot/hyperdot-stop-gate'
    $given = @(if (Test-Path -LiteralPath $state) { Get-Content -LiteralPath $state })
    $projectArg = if ($ProjectDir -ne $Cwd) { " -Project `"$($ProjectDir -replace '\\', '/')`"" } else { '' }
    $command = "pwsh `"$script:Kit`" test -Json -Quiet$projectArg"
    $noRun = 'say so and why instead of reporting the work as done.'
    $format = {
        param($Paths)
        $names = @($Paths | Select-Object -First 5 | ForEach-Object {
            $name = [System.IO.Path]::GetRelativePath($Cwd, $_) -replace '\\', '/'
            if (Test-Path -LiteralPath $_) { $name } else { "$name (deleted)" }
        })
        return ($names -join ', ') + $(if ($Paths.Count -gt 5) { " and $($Paths.Count - 5) more" } else { '' })
    }

    # What changed, by content, since the tree the last passing full run tested; since its commit when it has no tree (then file
    # times say what it covered). Without such a run: since the widest passing run from before the kit recorded which runs were
    # full, else since the commit of the first run on record. When git cannot say (no repository, no commit yet), every game file.
    $testedTree = if ($lastOk.Count) { "$(Get-RunField $lastOk[0] 'tree')" } else { '' }
    $files = if ($testedTree) { Get-GameChanges $ProjectDir $testedTree $current } else { $null }
    $exact = $null -ne $files
    $base = if ($exact) { $testedTree } else { '' }
    $older = @()
    if (-not $exact) {
        if ($lastOk.Count -eq 0) {
            $older = @($tests | Where-Object {
                $scope = Get-RunField $_ 'scope'
                $_.ok -and -not (Get-RunField $_ 'started') -and (Get-RunField $scope 'runners') -and -not (Get-RunField $scope 'filter') -and -not (Get-RunField $scope 'content')
            } | Sort-Object -Stable { @($_.scope.runners).Count } | Select-Object -Last 1)
        }
        $from = @(if ($lastOk.Count) { $lastOk[0] } elseif ($older.Count) { $older[0] } elseif ($tests.Count) { $tests[0] })
        $since = @(if ($older.Count) { Get-RunField $older[0] 'tree' }; if ($from.Count) { Get-RunField $from[0] 'commit' }; 'HEAD')
        foreach ($commit in $since | Where-Object { $_ }) {
            $files = Get-GameChanges $ProjectDir $commit $current
            if ($null -ne $files) { if ($lastOk.Count) { $base = $commit }; break }
        }
        if ($null -eq $files) { $files = @(Get-GameFiles $ProjectDir) }
    }
    if ($files.Count -eq 0) {
        # Tests ran here, but never all of them, so nothing says what the committed changes broke. Said once.
        if ($current -and $older.Count -eq 0 -and $tests.Count -gt 0 -and -not $StopAgain -and 'no-full-run' -notin $given -and
            @($tests | Where-Object { Test-FullRun $_ }).Count -eq 0) {
            return [pscustomobject]@{ State = $state; Stamp = 'no-full-run'; Message = ''; Scope = ''; Tests = $tests
                Reason = "Tests ran on this game, but no full test run is recorded, so its committed changes were never tested as a whole. Run $command (without -Filter or -Runners) and fix what fails before finishing. If the tests cannot run here, $noRun" }
        }
        return $null
    }
    $newest = $null
    foreach ($file in $files) { $time = Get-ChangeTime $file; if ($time -and (-not $newest -or $time -gt $newest)) { $newest = $time } }
    if (-not $newest) { return $null }
    # Whether a run tested the files as they are now: by its tree, else because it started after the newest change.
    $covers = {
        param($Run)
        $changes = Get-GameChanges $ProjectDir "$(Get-RunField $Run 'tree')" $current
        if ($null -ne $changes) { return $changes.Count -eq 0 }
        return (Get-RunStart $Run) -ge $newest
    }
    if (-not $exact -and $lastOk.Count -gt 0) {
        $start = Get-RunStart $lastOk[0]
        if ($start -ge $newest) { return $null }
        # Without a commit to compare with, file times pick the files it did not cover.
        if (-not $base) { $files = @($files | Where-Object { $time = Get-ChangeTime $_; -not $time -or $time -gt $start }) }
    }

    # When each change is content (levels, props, looks), a passing content run on it is enough: the game's own tests check
    # behaviour, and these files add none. With no full run to compare with, any wiring in a scene counts as changed.
    $contentOnly = Test-ContentOnly $files $ProjectDir $base $current
    if ($contentOnly) {
        $lastContent = @($tests | Where-Object { Test-ContentRun $_ } | Select-Object -Last 1)
        if ($lastContent.Count -gt 0 -and (& $covers $lastContent[0])) { return $null }
    }
    # Tests ran on these files and failed: Claude has the result and must report it, not loop.
    if ($StopAgain -and $lastRun.Count -gt 0 -and (& $covers $lastRun[0])) { return $null }

    # Files that changed while the newest full run was going: an edit made meanwhile, or files the tests write into the game,
    # which would change on every run. The first is told to run again; when that run leaves changes too, the turn ends.
    $during = @()
    if ($lastRun.Count -gt 0 -and (Test-FullRun $lastRun[0]) -and $newest -gt (Get-RunStart $lastRun[0]) -and $newest -le ([datetime]$lastRun[0].time).ToUniversalTime()) {
        $during = @(Get-ChangesSinceRun $lastRun[0] $ProjectDir $current)
    }
    if ($during.Count -gt 0 -and $StopAgain -and 'during-run' -in $given) {
        return [pscustomobject]@{ State = ''; Stamp = ''; Reason = ''; Scope = ''; Tests = @()
            Message = "Game files changed again while the full test run was going, so the turn ends without a run that covers them: $(& $format $during). If the tests write them, have them write to user:// or add the files to .gitignore." }
    }

    # Block each set of changes once.
    $stamp = "$($newest.Ticks)"
    if ($stamp -in $given) { return $null }
    $block = [pscustomobject]@{ State = $state; Stamp = $(if ($during.Count) { "$stamp`nduring-run" } else { $stamp }); Reason = ''; Message = ''; Tests = $tests
        # Files the newest run changed would change again: Claude is told, and the hook does not run it once more.
        Scope = $(if ($during.Count) { '' } elseif ($contentOnly) { 'content' } else { 'full' }) }

    $shown = & $format $files
    $when = if ($lastOk.Count -gt 0) { "since the last passing full test run started ($((Get-RunStart $lastOk[0]).ToString('o')))" } else { 'and no passing full test run is recorded' }
    if ($contentOnly) {
        $block.Reason = "Only levels, props or looks changed $when`: $shown (no embedded or resource script, no autoload, no " +
            "changed signal connection, node script or method track), so the checks without the game's own tests are enough: run pwsh `"$script:Kit`" test -Json -Quiet -Runners content$projectArg " +
            "and fix what fails before finishing. If it cannot run here, $noRun"
        return $block
    }
    # Why the newest run did not count.
    $why = ''
    if ($during.Count -gt 0) {
        $why = " $(& $format $during) changed while the newest run was going: if the tests write that, have them write to user:// or add it to .gitignore."
    } elseif ($lastRun.Count -gt 0 -and $lastRun[0].ok -and -not (Test-FullRun $lastRun[0])) {
        $scope = Get-RunField $lastRun[0] 'scope'
        $missing = @(Get-RunField $scope 'missing' | Where-Object { $_ })
        $why = if (Get-RunField $scope 'filter') { ' The newest run had a -Filter, so it does not count.' }
            elseif ($missing.Count) { " The newest run left out $($missing -join ', '), so it does not count." }
            elseif (-not (Get-RunField $lastRun[0] 'started')) { ' The newest run is from before the kit recorded which runs were full, so it does not count.' }
            else { ' The newest run was not a full one, so it does not count.' }
    }
    $block.Reason = "Game files changed $when`: $shown.$why Run $command (without -Filter " +
        "or -Runners, so with the game's tests and every other check; it tests the files as they are when it starts) and fix what fails before finishing. If the tests " +
        "cannot run here, $noRun"
    return $block
}

# Lets the hook answer a block of Get-TestBlock itself, by running the tests. Returns what is left of it: the same object with
# the failures as its Reason, or with why there was no verdict added to it, or with a Message for the user after a passing run.
function Resolve-TestBlock($Block, [string]$ProjectDir, [string]$Cwd, [bool]$StopAgain, [bool]$Main) {
    if (-not $Block.Scope -or (Get-NoRunReason $ProjectDir $Block.Scope $Block.Tests "$($hookInput['permission_mode'])" $budget)) { return $Block }
    $what = if ($Block.Scope -eq 'content') { "``test -Runners content``" } else { 'the full ``test``' }
    $where = if ($ProjectDir -ne $Cwd) { " in $([System.IO.Path]::GetRelativePath($Cwd, $ProjectDir) -replace '\\', '/')" } else { '' }
    try { $run = Invoke-StopRun $ProjectDir $Cwd $Block.Scope (Get-RunTimeLeft $budget) }
    catch { $Block.Reason += " (Hyperdot's Stop hook tried to run it and could not: $($_.Exception.Message))"; return $Block }
    # The game as the run left it. The comparison gets its time anew: the run's is counted on its own.
    $after = $null
    $script:TreeCache = @{}
    $clock.Restart()
    try { $after = Get-TestBlock $ProjectDir $Cwd $StopAgain $Main }
    catch [System.TimeoutException] { Write-Verbose 'The verdict stands without it.' }
    # Kept with whatever is said below, so that files the tests write into the game do not start a run at every stop.
    $before = $Block.Stamp
    if ($after -and $after.Stamp) { $Block.Stamp = $after.Stamp }
    $seconds = [int][Math]::Ceiling($run.Seconds)
    if ($run.Verdict -eq 'red') {
        $Block.Reason = Format-RunFailures $run.Doc "$what$where"
    } elseif ($run.Verdict -eq 'none') {
        $Block.Reason += " Hyperdot's Stop hook started this run itself, but $($run.Problem)"
    } elseif ($after -and $after.Reason -and (-not $after.Scope -or -not $StopAgain)) {
        # Files changed while it ran, by the tests or by someone else: Claude is told once, as after a run of its own.
        $Block.Reason = $after.Reason
    } else {
        $Block.Reason = ''
        $Block.Message = "Hyperdot ran $($what -replace '`')$where after this turn's changes: passed in $seconds s$(if ($run.Doc) { " ($(Format-RunCounts $run.Doc))" })."
        # A later stop of this turn: not told once more, but the next turn starts with these changes.
        if ($after -and $after.Scope) { $Block.Stamp = $before }
        if ($after) { $Block.Message += " $(if ($after.Message) { $after.Message } else { 'Game files changed again while it ran, so it does not cover them.' })" }
    }
    return $Block
}

# The changes to the projects' design records that were not shown yet, as one text ('' for none), and what to save once it is
# given. A GDD at the root of a repository with several games is reported once. A project that cannot be read is a note.
function Get-DesignBlock([string[]]$Projects, [string]$Cwd, [System.Collections.Generic.List[string]]$Notes) {
    $seen = [System.Collections.Generic.HashSet[string]]::new()
    $since = ''
    $save = [System.Collections.Generic.List[object]]::new()
    foreach ($project in $Projects) {
        try {
            $report = Get-DesignReport $project
            if (-not $report) { continue }
            $save.Add([pscustomobject]@{ Project = $project; Report = $report })
            foreach ($change in $report.Changes) {
                $shown = [ordered]@{} + $change
                $shown.file = [System.IO.Path]::GetRelativePath($Cwd, [System.IO.Path]::Join($report.Root, $change.file)) -replace '\\', '/'
                $null = $seen.Add("- $(Format-DesignChange $shown)")
                $since = $report.Since
            }
        } catch {
            # Not a reason to stop: the test gate has its own answer, and the next stop looks again.
            $Notes.Add("Hyperdot's Stop hook could not compare the design record of $($project -replace '\\', '/'): $($_.Exception.Message)")
            if ($_.Exception -is [System.TimeoutException]) { break }
        }
    }
    $text = if ($seen.Count -eq 0) { '' } else {
        "The game's design record changed since ${since}:`n$(@($seen) -join "`n")`n" +
        'The owner decides these. In your reply, show the owner each one with its reason and ask whether it stands, or say where in this conversation ' +
        'the owner asked for it. Undo a change nobody asked for. Do not mark a decision Accepted yourself, and do not report the owner as having approved what they have not. ' +
        'This is said once for each change.'
    }
    return [pscustomobject]@{ Text = $text; Save = $save }
}

function Write-Block([string]$Reason) { [ordered]@{ decision = 'block'; reason = $Reason } | ConvertTo-Json -Depth 10 -Compress }
# Lets the turn end, but tells the user the check did not happen.
function Write-Unchecked([string]$Message) { [ordered]@{ systemMessage = $Message } | ConvertTo-Json -Depth 10 -Compress }

$script:Kit = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../ci/godot/hyperdot.ps1')) -replace '\\', '/'
$hookInput = @{}
$projects = @()
try {
    if ($env:HYPERDOT_STOP_GATE -eq 'off') { exit 0 }
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $budget = 20.0
    if ($env:HYPERDOT_STOP_GATE_SECONDS) { $null = [double]::TryParse($env:HYPERDOT_STOP_GATE_SECONDS, [System.Globalization.NumberStyles]::Float, [cultureinfo]::InvariantCulture, [ref]$budget) }
    [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
    $raw = [Console]::In.ReadToEnd()
    $parsed = if ($raw -and $raw.Trim()) { $raw | ConvertFrom-Json -AsHashtable } else { $null }
    if ($parsed -is [System.Collections.IDictionary]) { $hookInput = $parsed }
    $cwd = if ($hookInput['cwd']) { $hookInput['cwd'] } else { $PWD.Path }
    # A folder with .gdignore is not a game (this kit's own repository has one at its root).
    if (Test-Path -LiteralPath (Join-Path $cwd '.gdignore')) { exit 0 }
    foreach ($lib in 'WorkingTree', 'Status', 'DesignGate') { . (Join-Path $PSScriptRoot "../ci/godot/lib/$lib.ps1") }
    . (Join-Path $PSScriptRoot 'stop-run.ps1')
    $script:TreeCache = @{}
    $script:TreeTimeLeft = { [long]($budget * 1000) - $clock.ElapsedMilliseconds }

    $projects = @(Find-GateProjects $cwd)
    if ($projects.Count -eq 0) { exit 0 }

    # Pictures the verifier did not pass come before the tests: a reply that shows them is wrong whatever the tests say.
    # Its own catch: a fault in it must not turn off the test gate below.
    $pictureBlock = ''
    try {
        $replies = @(Get-TurnReplies "$($hookInput['transcript_path'])")
        $last = $hookInput['last_assistant_message']
        if ($last -is [string] -and $last -and $last -notin @($replies | ForEach-Object Text)) { $replies += [pscustomobject]@{ Text = $last; Time = $null } }
        if ($replies.Count -gt 0) {
            foreach ($project in $projects) { if (-not $pictureBlock) { $pictureBlock = Get-PictureBlock $project $cwd $replies } }
        }
    } catch { $pictureBlock = '' }
    if ($pictureBlock) { Write-Block $pictureBlock; exit 0 }

    # Each project on its own: one that cannot be checked, or takes the rest of the time, does not hide what another needs.
    $blocks = [System.Collections.Generic.List[object]]::new()
    $notes = [System.Collections.Generic.List[string]]::new()
    $passed = [System.Collections.Generic.List[object]]::new()   # what the hook's own run answered: kept like a block
    $late = $null
    foreach ($project in $projects) {
        try {
            $asked = @($project, $cwd, [bool]$hookInput['stop_hook_active'], ($project -eq $projects[0]))
            $result = Get-TestBlock @asked
            if ($result -and $result.Reason) { $result = Resolve-TestBlock $result @asked }
            if ($result -and $result.Reason) { $blocks.Add($result) } elseif ($result) { $notes.Add($result.Message); if ($result.Stamp) { $passed.Add($result) } }
        } catch [System.TimeoutException] {
            $late = $_.Exception
            $notes.Add("There was no time left to check $($project -replace '\\', '/').")
            break
        } catch { $notes.Add("Hyperdot's Stop hook failed on $($project -replace '\\', '/'), so it was not checked: $($_.Exception.Message)") }
    }
    # After the tests, so that a slow comparison cannot hide what they need, and in the same message.
    $designText = ''
    if (-not $late -and $env:HYPERDOT_DESIGN_GATE -ne 'off') {
        $design = Get-DesignBlock $projects $cwd $notes
        $designText = $design.Text
        # Kept before it is said: a record that cannot be kept would block every stop, so then it is told without blocking.
        foreach ($entry in $design.Save) {
            try { Save-DesignState $entry.Project $entry.Report }
            catch { if ($entry.Report.Changes.Count) { $notes.Add("$designText`n(Not kept, so this may be repeated: $($_.Exception.Message))"); $designText = '' } }
        }
    }
    foreach ($block in @($blocks) + @($passed)) {
        New-Item -ItemType Directory -Force (Split-Path $block.State) | Out-Null
        Set-Content -LiteralPath $block.State -Value $block.Stamp -NoNewline
    }
    if ($blocks.Count -gt 0 -or $designText) {
        Write-Block ((@($blocks | ForEach-Object Reason) + @(if ($designText) { $designText }) + $notes) -join "`n`n")
    } elseif ($late) { throw $late }
    elseif ($notes.Count -gt 0) { Write-Unchecked ($notes -join "`n`n") }
    exit 0
} catch [System.TimeoutException] {
    # Once per session, and never twice in a row: a broken or slow gate must not trap the session.
    try {
        $message = "The Stop hook could not check in $budget s whether the game changed since its last passing full test run (a large project, or slow git)."
        $state = Join-Path $projects[0] '.godot/hyperdot-stop-gate-timeout'
        $stamp = "session:$($hookInput['session_id'])"
        if ($hookInput['stop_hook_active'] -or ((Test-Path -LiteralPath $state) -and (Get-Content -LiteralPath $state -Raw).Trim() -eq $stamp)) {
            Write-Unchecked "$message The turn ends unchecked."
            exit 0
        }
        New-Item -ItemType Directory -Force (Split-Path $state) | Out-Null
        Set-Content -LiteralPath $state -Value $stamp -NoNewline
        Write-Block ("$message If you changed the game's files since that run, run pwsh `"$script:Kit`" test -Json -Quiet and fix what fails before finishing; " +
            'if the tests cannot run here, say so and why. If you changed nothing, just finish.')
    } catch { Write-Unchecked "Hyperdot's Stop hook failed, so this turn was not checked: $($_.Exception.Message)" }
    exit 0
} catch {
    # A broken gate must never trap the session, but it says that it did not check.
    Write-Unchecked "Hyperdot's Stop hook failed, so this turn was not checked: $($_.Exception.Message)"
    exit 0
}
