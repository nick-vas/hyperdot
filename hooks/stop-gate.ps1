#Requires -Version 7.6
# Stop hook: Claude may not end its turn while the game's code or scenes changed after the last passing full test run.
# It reads the project's run history (.godot/hyperdot-history.jsonl, written by hyperdot.ps1) and the changed files git
# reports. Each set of changes is blocked once: if Claude stops again without a new test run, it is let through, because
# it was told and must now explain why the tests were not run (no Godot on this machine, for example). That keeps the
# gate from looping. Set HYPERDOT_STOP_GATE=off to disable it.
# It also blocks, once per verdict, a reply that presents pictures the godot-verifier subagent did not pass (Get-PictureBlock).
# It checks only that the tests passed after the last edit. It is not a design or code review: a change that passes its
# tests but is badly structured or off scope gets through (that is the godot-architect subagent's and /game's job).
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 3.0

function Exit-Allow { exit 0 }

# Runners that run the game's own tests; validate, smoke and the rest only check that it loads and holds together. The same
# four as $script:GameTestRunners in ci/godot/lib/Detect.ps1, which `-Runners content` leaves out: keep them in step.
$script:TestRunners = 'dotnet', 'gdunit4', 'godottest', 'gut'
$script:Detected = $null

# The runners a plain `test` would run on the project, from the kit's own detection; $null when that fails.
function Get-DetectedRunners([string]$ProjectDir) {
    if ($null -eq $script:Detected) {
        $script:Detected = @{ Runners = $null }
        try {
            $kitScript = Join-Path $PSScriptRoot '../ci/godot/hyperdot.ps1'
            $result = & (Get-Process -Id $PID).Path -NoProfile -File $kitScript detect -Json -Project $ProjectDir 2>$null | ConvertFrom-Json
            if ($result -and $result.ok) { $script:Detected.Runners = @($result.runners) }
        } catch { Write-Verbose "detect failed, so no runners are known: $($_.Exception.Message)" }
    }
    return $script:Detected.Runners
}

# A run that could have caught a broken change: no -Filter, and the game's tests ran (a real test runner, or every
# detected runner when the project has no tests). `-Runners none`, `-Runners validate` or a filtered run is not one, nor a
# `-Runners content` run: the kit marks one only when it left a test runner out, so it needs no detection to tell.
function Test-FullRun($Run, [string]$ProjectDir) {
    if (-not $Run.PSObject.Properties['scope'] -or -not $Run.scope) { return $false }
    if ($Run.scope.PSObject.Properties['filter'] -and $Run.scope.filter) { return $false }
    if ($Run.scope.PSObject.Properties['content'] -and $Run.scope.content) { return $false }
    $ran = @(if ($Run.scope.PSObject.Properties['runners']) { $Run.scope.runners | Where-Object { $_ } })
    if (@($ran | Where-Object { $_ -in $script:TestRunners }).Count -gt 0) { return $true }
    $detected = Get-DetectedRunners $ProjectDir
    if ($null -eq $detected -or @($detected | Where-Object { $_ -in $script:TestRunners }).Count -gt 0) { return $false }
    return @($detected | Where-Object { $_ -notin $ran }).Count -eq 0
}

# When a file last changed: the later of its write and creation times, as a copy or an unpacked archive keeps the write time
# of its source. A deleted one has no time of its own, so its nearest remaining folder's (which changed when it went).
function Get-ChangeTime([string]$Path) {
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    while (-not $item) {
        $Path = Split-Path $Path
        if (-not $Path) { return $null }
        $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    }
    if ($item.CreationTimeUtc -gt $item.LastWriteTimeUtc) { return $item.CreationTimeUtc }
    return $item.LastWriteTimeUtc
}

# Whether a file is game content: $Full is its absolute path. Paths outside the project (a monorepo's root files), the
# kit's and the engine's output folders at the project root, and C# build output (bin/ or obj/ below a .csproj) are not.
function Test-GameFile([string]$Full, [string]$ProjectDir, [string]$CodePattern, [string]$SkipPattern) {
    if ($Full -notmatch $CodePattern) { return $false }
    $rel = [System.IO.Path]::GetRelativePath($ProjectDir, $Full) -replace '\\', '/'
    if ($rel -eq '..' -or $rel.StartsWith('../') -or [System.IO.Path]::IsPathRooted($rel)) { return $false }
    if ($rel -match $SkipPattern) { return $false }
    $parts = @($rel -split '/')
    for ($i = 0; $i -lt $parts.Count - 1; $i++) {
        if ($parts[$i] -notin 'bin', 'obj') { continue }
        $above = if ($i -eq 0) { $ProjectDir } else { Join-Path $ProjectDir ($parts[0..($i - 1)] -join '/') }
        if (@(Get-ChildItem -LiteralPath $above -Filter '*.csproj' -File -ErrorAction SilentlyContinue).Count -gt 0) { return $false }
    }
    return $true
}

# A passing `test -Runners content` run: every runner detection selected except the game's own tests, without -Filter. The
# kit records it as scope.content, so no detection is needed here. A full run covers content changes too.
function Test-ContentRun($Run) {
    if (-not $Run.ok -or -not $Run.PSObject.Properties['scope'] -or -not $Run.scope) { return $false }
    if ($Run.scope.PSObject.Properties['filter'] -and $Run.scope.filter) { return $false }
    return [bool]($Run.scope.PSObject.Properties['content'] -and $Run.scope.content)
}

# What project.godot loads as autoloads: res:// paths relative to the project, and uid:// ids as written (a scene's header
# carries its uid). Such a scene is code, whatever it holds.
function Get-AutoloadPaths([string]$ProjectDir) {
    $file = Join-Path $ProjectDir 'project.godot'
    if (-not (Test-Path -LiteralPath $file)) { return @() }
    $inAutoload = $false
    return @(foreach ($line in [System.IO.File]::ReadAllLines($file)) {
        if ($line -match '^\s*\[(?<s>[^\]]+)\]') { $inAutoload = $Matches.s -eq 'autoload' }
        elseif ($inAutoload -and $line -match '="\*?res://(?<p>[^"]+)"') { $Matches.p }
        elseif ($inAutoload -and $line -match '="\*?(?<u>uid://[^"]+)"') { $Matches.u }
    })
}

# Whether a changed file is content: a text scene or resource (.tscn, .tres) that adds no behaviour. It is code when it
# embeds a script, when a resource in it has a script of its own (a weapon's stats: data the logic reads), when it is an
# autoload, or when its wiring changed ($WiringChanged: a signal connection, or which script a node uses). A deleted file
# and a binary .scn or .res are code: nothing can be read from them.
function Test-ContentFile([string]$Full, [string]$ProjectDir, [string[]]$Autoloads, [bool]$WiringChanged) {
    if ($Full -notmatch '\.(tscn|tres)$' -or -not (Test-Path -LiteralPath $Full -PathType Leaf)) { return $false }
    if ($WiringChanged) { return $false }
    $rel = [System.IO.Path]::GetRelativePath($ProjectDir, $Full) -replace '\\', '/'
    if ($rel -in $Autoloads) { return $false }
    $section = ''
    foreach ($line in [System.IO.File]::ReadAllLines($Full)) {
        if ($line -match '^\[(?<s>\w+)') {
            $section = $Matches.s
            if ($section -in 'gd_scene', 'gd_resource' -and $line -match 'uid="(?<u>uid://[^"]+)"' -and $Matches.u -in $Autoloads) { return $false }
            if ($section -eq 'sub_resource' -and $line -match 'type="(GDScript|CSharpScript)"') { return $false }
        } elseif ($section -in 'resource', 'sub_resource' -and $line -match '^(script\s*=|script/source\s*=)') { return $false }
    }
    return $true
}

# Wiring lines in a scene: a signal connection, a script resource, a node's script, or an animation track that calls a
# method. A change to one is behaviour. (Groups, unique names and exported values are not read: the content runners and
# the next full run cover them; docs/workflow.md says so.)
$script:WiringPattern = '^(\[connection |\[ext_resource[^]]*type="Script"|script = |tracks/[0-9]+/type = "method"|tracks/[0-9]+/keys = .*"method": )'

# The paths (relative to the repository) among $Paths whose wiring lines differ between $Base (the tree or commit the last
# full run tested) and the working tree. git matches the lines itself (-G) and names the files (-z), so the user's diff
# prefixes and path quoting do not matter; it is asked about every file and the answer filtered here, as hundreds of paths
# on the command line can pass Windows' length limit. $null when git cannot compare (an unknown or pruned base): then any
# wiring in a scene counts as a change.
function Get-WiringChanges([string]$Root, [string]$Base, [string[]]$Paths) {
    $changed = [System.Collections.Generic.HashSet[string]]::new()
    # The comma keeps the set whole: PowerShell would unroll an empty one to $null.
    if ($Paths.Count -eq 0) { return , $changed }
    $out = @(& git -C $Root -c core.quotePath=false diff --name-only -z --no-ext-diff --no-renames -G $script:WiringPattern $Base -- 2>$null)
    if ($LASTEXITCODE -ne 0) { return $null }
    foreach ($path in @(Split-GitPaths $out)) { if ($path -in $Paths) { $null = $changed.Add($path) } }
    return , $changed
}

# The paths (relative to the repository) whose content differs from $Base, the tree or commit the last full run tested:
# changed or deleted since, or not in it at all. By content, not file times, which a copy or an unpacked archive keeps from
# its source. $null when git cannot compare; then file times decide.
function Get-ChangedSince([string]$Root, [string]$Base) {
    $changed = [System.Collections.Generic.HashSet[string]]::new()
    $diff = @(& git -C $Root -c core.quotePath=false diff --name-only -z --no-ext-diff --no-renames $Base -- 2>$null)
    if ($LASTEXITCODE -ne 0) { return $null }
    foreach ($path in @(Split-GitPaths $diff)) { $null = $changed.Add($path) }
    $tested = [System.Collections.Generic.HashSet[string]]::new()
    $listed = @(& git -C $Root -c core.quotePath=false ls-tree -r --name-only -z $Base 2>$null)
    if ($LASTEXITCODE -ne 0) { return $null }
    foreach ($path in @(Split-GitPaths $listed)) { $null = $tested.Add($path) }
    $new = @(& git -C $Root -c core.quotePath=false ls-files --others --exclude-standard -z 2>$null)
    if ($LASTEXITCODE -ne 0) { return $null }
    foreach ($path in @(Split-GitPaths $new)) { if (-not $tested.Contains($path)) { $null = $changed.Add($path) } }
    return , $changed
}

# The picture gate: pictures the godot-verifier subagent did not pass must not be shown as a result. The verifier records
# each verdict in .godot/hyperdot-handoffs.jsonl (`status -Handoff`). When its newest verdict on a `shot` run says FAIL or
# DO NOT SHOW, a reply after it that names a .png made since its last passing `shot` verdict (the failed rounds and any
# picture made after them) is blocked once, unless the reply starts with the verdict: the user asked to see them, or the
# failure is being reported. Verdicts on tests, benchmarks or exports do not count.
$script:FailedVerdict = '(?i)^\W*(verdict\W*)?(FAIL(ED|S|URE)?|DON.?T SHOW|DO NOT SHOW)\b'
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
    if ("$($newest.verdict)" -notmatch $script:FailedVerdict) { return '' }
    $until = Get-VerdictTime $newest
    if ((Get-Date).ToUniversalTime() -gt $until.AddHours($script:PictureGateHours)) { return '' }
    # The failed rounds go back to the last passing shot verdict: a picture from an earlier failed round is no better.
    $from = $until.AddHours(-24)
    for ($i = $verdicts.Count - 2; $i -ge 0; $i--) {
        if ("$($verdicts[$i].verdict)" -notmatch $script:FailedVerdict) { $from = Get-VerdictTime $verdicts[$i]; break }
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
            $item = Get-Item -LiteralPath $path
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
# The paths of NUL-separated git output (-z): no quoting, so names with spaces or non-ASCII letters come through as they are.
function Split-GitPaths([object[]]$Output) {
    return @(($Output -join "`n") -split "`0" | Where-Object { $_ })
}

try {
    if ($env:HYPERDOT_STOP_GATE -eq 'off') { Exit-Allow }
    # git writes UTF-8; read it as such on Windows too, where the console code page is often something else.
    [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
    $raw = [Console]::In.ReadToEnd()
    $hookInput = if ($raw -and $raw.Trim()) { $raw | ConvertFrom-Json -AsHashtable } else { $null }
    if ($hookInput -isnot [System.Collections.IDictionary]) { $hookInput = @{} }
    $cwd = if ($hookInput['cwd']) { $hookInput['cwd'] } else { $PWD.Path }
    # A folder with .gdignore is not a game (this kit's own repository has one at its root).
    if (Test-Path -LiteralPath (Join-Path $cwd '.gdignore')) { Exit-Allow }

    # The shallowest project.godot at or below the working folder, skipping addons and .gdignore'd folders.
    $project = @(Get-ChildItem -LiteralPath $cwd -Filter project.godot -Recurse -Depth 3 -File -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -notmatch '[\\/](addons|\.godot)[\\/]' } |
        Where-Object {
            $dir = $_.Directory
            $ignored = $false
            while ($dir -and $dir.FullName.Length -gt $cwd.Length) {
                if (Test-Path -LiteralPath (Join-Path $dir.FullName '.gdignore')) { $ignored = $true; break }
                $dir = $dir.Parent
            }
            -not $ignored
        } | Sort-Object { $_.FullName.Length } | Select-Object -First 1)
    $projectDir = if ($project.Count -gt 0) { $project[0].DirectoryName } else { $null }
    # Or the game the working folder is inside (Claude working in its scripts/ folder), unless a .gdignore'd folder on
    # the way up says this is not the game's own code (the kit placed inside a game).
    if (-not $projectDir) {
        $dir = (Get-Item -LiteralPath $cwd).Parent
        while ($dir) {
            if (Test-Path -LiteralPath (Join-Path $dir.FullName '.gdignore')) { break }
            if (Test-Path -LiteralPath (Join-Path $dir.FullName 'project.godot')) { $projectDir = $dir.FullName; break }
            $dir = $dir.Parent
        }
    }
    if (-not $projectDir) { Exit-Allow }

    # Pictures the verifier failed come before the tests: a reply that shows them is wrong whatever the tests say.
    # Its own catch: a fault in it must not turn off the test gate below.
    $pictureBlock = ''
    try {
        $replies = @(Get-TurnReplies "$($hookInput['transcript_path'])")
        $last = $hookInput['last_assistant_message']
        if ($last -is [string] -and $last -and $last -notin @($replies | ForEach-Object Text)) { $replies += [pscustomobject]@{ Text = $last; Time = $null } }
        if ($replies.Count -gt 0) { $pictureBlock = Get-PictureBlock $projectDir $cwd $replies }
    } catch { $pictureBlock = '' }
    if ($pictureBlock) {
        [ordered]@{ decision = 'block'; reason = $pictureBlock } | ConvertTo-Json -Depth 10 -Compress
        exit 0
    }

    $history = Join-Path $projectDir '.godot/hyperdot-history.jsonl'
    # The history from before the Hyperdot rename, moved once (the kit does the same on its next run).
    $oldHistory = Join-Path $projectDir '.godot/godot-ci-history.jsonl'
    if (-not (Test-Path -LiteralPath $history) -and (Test-Path -LiteralPath $oldHistory)) { Move-Item -LiteralPath $oldHistory -Destination $history }
    $tests = @(if (Test-Path -LiteralPath $history) {
        Get-Content -LiteralPath $history | Where-Object { Test-Json -Json $_ -ErrorAction SilentlyContinue } | ConvertFrom-Json |
            Where-Object { $_.command -eq 'test' }
    })
    # The newest passing full run, looking back from the end so a run with the game's tests needs no detection.
    $lastOk = @()
    for ($i = $tests.Count - 1; $i -ge 0; $i--) {
        if ($tests[$i].ok -and (Test-FullRun $tests[$i] $projectDir)) { $lastOk = @($tests[$i]); break }
    }
    $lastRun = @($tests | Select-Object -Last 1)

    # A tree that passed a full run is tested code, whatever the file times say: a checkout, a pull or a merge that brings
    # back a tested tree changes times and not the code. The history stamps each test run with its working tree.
    $testedTrees = @($tests | Where-Object { $_.ok -and $_.PSObject.Properties['tree'] -and $_.tree } | Select-Object -Last 30 |
        Where-Object { Test-FullRun $_ $projectDir } | ForEach-Object { "$($_.tree)" })
    if ($testedTrees.Count -gt 0) {
        $treeLib = Join-Path $PSScriptRoot '../ci/godot/lib/WorkingTree.ps1'
        if (Test-Path -LiteralPath $treeLib) {
            . $treeLib
            $current = Get-WorkingTreeId $projectDir
            if ($current -and $current -in $testedTrees) { Exit-Allow }
        }
    }

    # What changed: files git reports as modified, new or deleted, plus those committed since the last passing run (its
    # history line records the commit), or, outside git, every source file.
    $codePattern = '\.(cs|gd|tscn|scn|tres|res|gdshader|gdshaderinc|csproj|sln|cfg|godot|json|csv|po)$'
    # Output folders of the kit and the engine, at the project's root only: scripts/build/ or levels/bin/ are the game's own.
    # plan/ is the kit's plan (`plan -Do done` rewrites plan/plan.json). bin/ and obj/ are C# build output only beside a .csproj.
    $skipPattern = '^(\.godot|addons|plan|test-results|bench-results|audio-results|soak-results|screenshots|build)(/|$)'
    $files = @()
    $untracked = [System.Collections.Generic.HashSet[string]]::new()
    $root = @(& git -C $cwd rev-parse --show-toplevel 2>$null)
    if ($LASTEXITCODE -eq 0 -and $root.Count -gt 0) {
        $root = "$($root[0])".Trim()
        $fields = @(Split-GitPaths @(& git -C $root -c core.quotePath=false status --porcelain=v1 -z --untracked-files=all 2>$null))
        $paths = [System.Collections.Generic.List[string]]::new()
        for ($i = 0; $i -lt $fields.Count; $i++) {
            if ($fields[$i].Length -lt 4) { continue }
            $paths.Add($fields[$i].Substring(3))
            if ($fields[$i].StartsWith('??')) { $null = $untracked.Add($fields[$i].Substring(3)) }
            # A rename or copy is followed by its old name.
            if ($fields[$i][0] -in 'R', 'C') { $i++ }
        }
        $since = @(@($lastOk) + @($tests | Select-Object -Last 1) | Where-Object { $_.PSObject.Properties['commit'] -and $_.commit } | Select-Object -First 1)
        if ($since.Count -gt 0) {
            $committed = @(Split-GitPaths @(& git -C $root -c core.quotePath=false diff --name-only -z $since[0].commit HEAD -- 2>$null))
            if ($LASTEXITCODE -eq 0) { foreach ($p in $committed) { $paths.Add($p) } }
        }
        $files = @($paths | Sort-Object -Unique | ForEach-Object { Join-Path $root $_ } |
            Where-Object { Test-GameFile $_ $projectDir $codePattern $skipPattern })
    } else {
        $files = @(Get-ChildItem -LiteralPath $projectDir -Recurse -File -ErrorAction SilentlyContinue |
            Where-Object { Test-GameFile $_.FullName $projectDir $codePattern $skipPattern } | ForEach-Object FullName)
    }
    if ($files.Count -eq 0) { Exit-Allow }
    $newest = (@($files | ForEach-Object { Get-ChangeTime $_ } | Where-Object { $_ }) | Measure-Object -Maximum).Maximum
    if (-not $newest) { Exit-Allow }

    if ($lastOk.Count -gt 0 -and ([datetime]$lastOk[0].time).ToUniversalTime() -ge $newest) { Exit-Allow }

    # The changes after the last passing full run. When each is content (levels, props, looks), a passing content run after
    # them is enough: the game's own tests check behaviour, and these files add none.
    # What the last full run tested: its working tree (uncommitted changes included), else its commit. Without either (no
    # full run passed) there is nothing tested to compare with: every change is pending, and any wiring counts as changed.
    $base = if ($lastOk.Count -eq 0) { '' }
        elseif ($lastOk[0].PSObject.Properties['tree'] -and $lastOk[0].tree) { "$($lastOk[0].tree)" }
        elseif ($lastOk[0].PSObject.Properties['commit'] -and $lastOk[0].commit) { "$($lastOk[0].commit)" }
        else { '' }
    $sinceTested = if ($root -is [string] -and $base) { Get-ChangedSince $root $base } else { $null }
    $fullTime = if ($lastOk.Count -gt 0) { ([datetime]$lastOk[0].time).ToUniversalTime() } else { [datetime]::MinValue }
    $pending = @($files | Where-Object {
        if ($null -ne $sinceTested) { $sinceTested.Contains(([System.IO.Path]::GetRelativePath($root, $_) -replace '\\', '/')) }
        else { $t = Get-ChangeTime $_; -not $t -or $t -gt $fullTime }
    })
    $contentOnly = $false
    if ($pending.Count -gt 0 -and @($pending | Where-Object { $_ -notmatch '\.(tscn|tres)$' }).Count -eq 0) {
        $autoloads = Get-AutoloadPaths $projectDir
        $wiring = $null
        if ($null -ne $sinceTested) {
            $rels = @($pending | ForEach-Object { [System.IO.Path]::GetRelativePath($root, $_) -replace '\\', '/' })
            $wiring = Get-WiringChanges $root $base @($rels | Where-Object { -not $untracked.Contains($_) })
        }
        $contentOnly = $true
        foreach ($file in $pending) {
            $rel = if ($root -is [string]) { [System.IO.Path]::GetRelativePath($root, $file) -replace '\\', '/' } else { '' }
            # A new file has no earlier version: any wiring in it is a change. Outside git, or when git cannot compare, too.
            $changedWiring = if ($null -eq $wiring -or $untracked.Contains($rel)) {
                (Test-Path -LiteralPath $file -PathType Leaf) -and [bool](Select-String -LiteralPath $file -Pattern $script:WiringPattern -Quiet)
            } else { $wiring.Contains($rel) }
            if (-not (Test-ContentFile $file $projectDir $autoloads $changedWiring)) { $contentOnly = $false; break }
        }
    }
    if ($contentOnly) {
        $lastContent = @($tests | Where-Object { Test-ContentRun $_ } | Select-Object -Last 1)
        if ($lastContent.Count -gt 0 -and ([datetime]$lastContent[0].time).ToUniversalTime() -ge $newest) { Exit-Allow }
    }
    # Tests ran after the last change and failed: Claude has the result and must report it, not loop.
    if ($hookInput['stop_hook_active'] -and $lastRun.Count -gt 0 -and ([datetime]$lastRun[0].time).ToUniversalTime() -ge $newest) { Exit-Allow }

    # Block each set of changes once.
    $state = Join-Path $projectDir '.godot/hyperdot-stop-gate'
    $stamp = "$($newest.Ticks)"
    if ((Test-Path -LiteralPath $state) -and (Get-Content -LiteralPath $state -Raw).Trim() -eq $stamp) { Exit-Allow }
    New-Item -ItemType Directory -Force (Split-Path $state) | Out-Null
    Set-Content -LiteralPath $state -Value $stamp -NoNewline

    $kit = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../ci/godot/hyperdot.ps1')) -replace '\\', '/'
    $projectArg = if ($projectDir -ne $cwd) { " -Project `"$($projectDir -replace '\\', '/')`"" } else { '' }
    # A content block names only the scenes after the full run; the files it covered are not the ones to look at.
    $listed = @(if ($contentOnly) { $pending } else { $files })
    $shown = @($listed | Select-Object -First 5 | ForEach-Object {
        $name = [System.IO.Path]::GetRelativePath($cwd, $_) -replace '\\', '/'
        if (Test-Path -LiteralPath $_) { $name } else { "$name (deleted)" }
    })
    $more = if ($listed.Count -gt 5) { " and $($listed.Count - 5) more" } else { '' }
    $when = if ($lastOk.Count -gt 0) { "since the last passing full test run ($($lastOk[0].time))" } else { 'and no passing full test run is recorded' }
    $reason = if ($contentOnly) {
        "Only levels, props or looks changed $when`: $($shown -join ', ')$more (no embedded or resource script, no autoload, no " +
        "changed signal connection, node script or method track), so the checks without the game's own tests are enough: run pwsh `"$kit`" test -Json -Quiet -Runners content$projectArg " +
        "and fix what fails before finishing. If it cannot run here, say so and why instead of reporting the work as done."
    } else {
        "Game files changed $when`: $($shown -join ', ')$more. Run pwsh `"$kit`" test -Json -Quiet$projectArg (without -Filter, " +
        "and with the game's tests among the runners) and fix what fails before finishing. If the tests cannot run here, say so " +
        "and why instead of reporting the work as done."
    }
    [ordered]@{ decision = 'block'; reason = $reason } | ConvertTo-Json -Depth 10 -Compress
    exit 0
} catch {
    # A broken gate must never trap the session.
    exit 0
}
