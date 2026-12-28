# `status`: everything that can be computed about where a game is, in one read-only pass, for /game to judge. It never
# decides whether a feature is done; it gathers the evidence: the GDD's features, the tests tagged with their ids, the
# plan, the latest runs, git activity and an inventory of the project.

# docs/GDD.md next to the project, or at the repository root unless that root is not a game (it has a .gdignore).
function Get-GddPath($Info) {
    $candidates = @((Join-Path $Info.ProjectDir 'docs/GDD.md'), (Join-Path $Info.ProjectDir 'GDD.md'))
    $root = Get-GitRoot $Info.ProjectDir
    if ($root -and -not (Test-Path -LiteralPath (Join-Path $root '.gdignore'))) { $candidates += Join-Path $root 'docs/GDD.md' }
    foreach ($path in $candidates) { if (Test-Path -LiteralPath $path) { return $path } }
    return $null
}

# docs/STYLE.md (templates/STYLE.md) next to the project, or at the repository root unless that root is not a game.
function Get-StyleGuidePath($Info) {
    $candidates = @((Join-Path $Info.ProjectDir 'docs/STYLE.md'))
    $root = Get-GitRoot $Info.ProjectDir
    if ($root -and -not (Test-Path -LiteralPath (Join-Path $root '.gdignore'))) { $candidates += Join-Path $root 'docs/STYLE.md' }
    foreach ($path in $candidates) { if (Test-Path -LiteralPath $path) { return $path } }
    return $null
}

# docs/STYLE.md and juice.json: what /look, shot's palette check and the juice runner check against.
function Get-LookSetup($Info) {
    $style = Get-StyleGuidePath $Info
    $resolutions = @()
    if ($style) {
        $line = [regex]::Match((Get-Content -LiteralPath $style -Raw), '(?m)^Resolutions:\s*(?<r>.+)$').Groups['r'].Value
        $resolutions = @($line -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '^\d+x\d+$' })
    }
    $juice = Read-JuiceConfig $Info.ProjectDir
    return [ordered]@{ styleGuide = $style; resolutions = $resolutions; juiceRules = $(if ($juice.Problem) { $null } else { Get-JuiceRuleCount $juice.Config })
        juiceProblem = $(if ($juice.Problem) { $juice.Problem } else { $null }) }
}

# The eight kinds of fun of the MDA framework (Hunicke, LeBlanc and Zubek); a feature's "Fun:" line names the ones it serves.
$script:FunKinds = @('sensation', 'fantasy', 'narrative', 'challenge', 'fellowship', 'discovery', 'expression', 'submission')
$script:GddPriorities = @('must', 'should', 'could', "won't")

# A rejected idea, one line under "## Changes" (or a jam's "## Cut list"): the date, the idea and the owner's words, so an
# agent can find it before proposing the idea again (game-design). Ideas that were features stay as "Priority: won't".
# A line is one when its date is followed by "rejected" ("2026-03-01: ... the playtesters rejected it" is an ordinary
# change); the form is then read without regard to case, and the idea ends at its first colon.
$script:GddRejectedCandidate = '(?i)^\s*(?:(?:[-*]|\d+\.)\s+)?\**\d{4}-\d{2}-\d{2}\**\s*,?\s*rejected\b'
$script:GddRejectedLine = '(?i)^\s*(?:[-*]|\d+\.)\s+\**(?<date>\d{4}-\d{2}-\d{2})\**\s*,\s*rejected\s*:\s*(?<idea>[^:]*?\S)\s*:\s*(?<words>\S.*?)\s*$'
$script:GddRejectedForm = '- yyyy-mm-dd, rejected: <the idea>: <the owner''s words>'

# Features are "### F<n> <name>" headings with one "Priority:" line, one "Fun:" line and "Done when:" bullets
# (templates/GDD.md). The lines are kept as written, with their line numbers, so Get-GddProblems can name each mistake
# and its one fix; nothing here guesses what a malformed line meant. Rejected ideas are read the same way: a line under
# Changes or Cut list whose date is followed by "rejected" is one, or a malformed one for Get-GddRejectionProblems. Text in
# HTML comments and code fences is not read for them, and a heading in either does not change the section.
# Pillars are the list items under "## Pillars", an item's following lines included. $Text stands in for the file (the design
# gate reads a GDD out of a commit).
function Read-Gdd([string]$Path, [string]$Text = '') {
    if (-not $PSBoundParameters.ContainsKey('Text')) { $Text = "$(Get-Content -LiteralPath $Path -Raw)" }
    $pillars = [System.Collections.Generic.List[object]]::new(); $inPillar = $false
    $outOfScope = [System.Collections.Generic.List[object]]::new(); $inOut = $false
    $features = [System.Collections.Generic.List[object]]::new()
    $rejected = [System.Collections.Generic.List[object]]::new()
    $rejectedMalformed = [System.Collections.Generic.List[object]]::new()
    $current = $null; $inDoneWhen = $false; $afterFun = $false; $section = ''; $inComment = $false; $inFence = $false
    $lines = @($text -split "`\r?`\n")
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $line = $lines[$i]; $number = $i + 1
        # What a reader sees of the line: no code fence, no HTML comment (whole, opened here or closed here).
        $visible = $line
        if ($inComment) {
            $end = $visible.IndexOf('-->')
            if ($end -lt 0) { $visible = '' } else { $inComment = $false; $visible = $visible.Substring($end + 3) }
        }
        if ($inFence -or $visible -match '^\s*(```|~~~)') {
            if ($visible -match '^\s*(```|~~~)') { $inFence = -not $inFence }
            $visible = ''
        } else {
            $visible = $visible -replace '<!--.*?-->', ''
            $start = $visible.IndexOf('<!--')
            if ($start -ge 0) { $inComment = $true; $visible = $visible.Substring(0, $start) }
        }
        if ($visible -match '^##\s+(?<s>.+?)\s*$') { $section = $Matches.s } elseif ($visible -match '^#\s') { $section = '' }
        if ($section -match '^Pillars\b' -and $visible -match '^\s*(?:[-*]|\d+[.)])\s+(?<p>\S.*?)\s*$') { $pillars.Add([ordered]@{ text = $Matches.p; line = $number }); $inPillar = $true }
        elseif ($inPillar -and $visible.Trim() -and $visible -notmatch '^\s*(#|[-*]\s|\d+[.)](\s|$))') { $pillars[$pillars.Count - 1].text += " $($visible.Trim())" }
        else { $inPillar = $false }
        # "Out of scope": each list item, or each paragraph, but not the template's own sentence.
        $said = $visible.Trim()
        if ($section -notmatch '^Out of scope\b' -or -not $said -or $said -match '^#' -or $said -match '^([-*]\s+)?(What this game deliberately does not do|none|n/a|tbd|todo|nothing( yet| so far| decided yet)?)\.?$') { $inOut = $false }
        elseif ($visible -match '^\s*(?:[-*]|\d+[.)])\s+(?<o>\S.*?)\s*$') { $outOfScope.Add([ordered]@{ text = $Matches.o; line = $number }); $inOut = $true }
        elseif ($inOut) { $outOfScope[$outOfScope.Count - 1].text += " $said" }
        else { $outOfScope.Add([ordered]@{ text = $said; line = $number }); $inOut = $true }
        if ($section -match '^(Changes|Cut list)\b' -and $visible -match $script:GddRejectedCandidate) {
            $m = [regex]::Match($visible, $script:GddRejectedLine)
            $day = [datetime]::MinValue
            $dated = $m.Success -and [datetime]::TryParseExact($m.Groups['date'].Value, 'yyyy-MM-dd', [cultureinfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$day)
            if ($dated) { $rejected.Add([ordered]@{ idea = $m.Groups['idea'].Value; date = $m.Groups['date'].Value; words = $m.Groups['words'].Value; line = $number; feature = $null }) }
            else { $rejectedMalformed.Add([ordered]@{ line = $number; text = $visible.Trim(); date = $(if ($m.Success) { $m.Groups['date'].Value } else { '' }) }) }
        }
        # The line right after "Fun:" must not carry on its text (explanations go after a blank line or on a line of their own key).
        if ($afterFun -and $current) {
            $afterFun = $false
            if ($line.Trim() -and $line -notmatch "^[A-Z][A-Za-z' -]*:" -and $line -notmatch '^\s*([-*]|\d+\.)\s' -and $line -notmatch '^#') { $current.funSpill = $number }
        }
        if ($line -match '^###\s+(?<id>F\d+)\s+(?<title>.+?)\s*$') {
            $current = [ordered]@{ id = $Matches.id; title = $Matches.title; line = $number; priority = $null; fun = @()
                priorityLines = [System.Collections.Generic.List[object]]::new(); funLines = [System.Collections.Generic.List[object]]::new(); funSpill = $null
                doneWhen = [System.Collections.Generic.List[string]]::new() }
            $features.Add($current); $inDoneWhen = $false
        } elseif ($line -match '^#{1,3}\s') {
            $current = $null; $inDoneWhen = $false
        } elseif ($current) {
            if ($line -match '^Priority:\s*(?<p>.*?)\s*$') {
                # Curly apostrophes and "wont" are the same word; anything else is kept as written for the problem report.
                $value = $Matches.p.ToLowerInvariant() -replace '[\u2018\u2019]', "'"
                if ($value -eq 'wont') { $value = "won't" }
                $current.priorityLines.Add([ordered]@{ line = $number; value = $value })
                if ($current.priorityLines.Count -eq 1) { $current.priority = $value }
                $inDoneWhen = $false
            }
            elseif ($line -match '^Fun:\s*(?<f>.*?)\s*$') {
                $current.funLines.Add([ordered]@{ line = $number; value = $Matches.f })
                if ($current.funLines.Count -eq 1) {
                    $current.fun = @($Matches.f -split ',' | ForEach-Object { $_.Trim().ToLowerInvariant() } | Where-Object { $_ -in $script:FunKinds })
                }
                $afterFun = $true; $inDoneWhen = $false
            }
            elseif ($line -match '^Done when:') { $inDoneWhen = $true }
            elseif ($inDoneWhen -and $line -match '^\s*[-*]\s+(?<c>.+)$') { $current.doneWhen.Add($Matches.c.Trim()) }
        }
    }
    $pitch = [regex]::Match($text, '(?ms)^## Pitch\s*\r?\n\s*(?<p>[^\r\n#].*?)\s*$').Groups['p'].Value
    # "## First session, step by step": each numbered step is S<number>, the id a flow, test or stub tags as GDD:S<n>.
    $session = [regex]::Match($text, '(?ms)^## First session[^\r\n]*\r?\n(?<s>.*?)(?=^## |\z)').Groups['s'].Value
    $steps = @(foreach ($m in [regex]::Matches($session, '(?m)^[ \t]*(?<n>\d+)\.[ \t]+(?<t>\S[^\r\n]*?)[ \t]*\r?$')) {
        [ordered]@{ id = "S$($m.Groups['n'].Value)"; text = $m.Groups['t'].Value }
    })
    return [ordered]@{
        path = $Path; draft = ($text -match '(?i)Status:\s*draft'); pitch = $pitch; pillars = @($pillars); outOfScope = @($outOfScope); firstSession = $steps
        features = @($features | ForEach-Object { $_.doneWhen = @($_.doneWhen); $_.priorityLines = @($_.priorityLines); $_.funLines = @($_.funLines); $_ })
        rejectedLines = @($rejected); rejectedMalformed = @($rejectedMalformed)
    }
}

# Every idea the owner turned down: the dated rejected lines, then the "Priority: won't" features (no date or words of
# their own; the reason is under the heading). game-design reads this before proposing a feature.
function Get-GddRejected($Gdd) {
    $wont = @(foreach ($f in $Gdd.features) {
        if ($f.priority -eq "won't") { [ordered]@{ idea = $f.title; date = $null; words = $null; line = $f.line; feature = $f.id } }
    })
    return @(@($Gdd.rejectedLines) + $wont)
}

# Rejected lines status cannot read, each with the one form to write. A warning, never a failure: a rejection log that
# is slightly off still tells a person what was turned down, and no GDD written before the form existed breaks.
function Get-GddRejectionProblems($Gdd) {
    return @(foreach ($bad in $Gdd.rejectedMalformed) {
        $shown = if ($bad.text.Length -gt 80) { $bad.text.Substring(0, 77) + '...' } else { $bad.text }
        $problem = if ($bad.date) { "'$($bad.date)' is not a date (rejected idea)" } else { "'$shown' is not a rejected idea in the form status reads" }
        [ordered]@{ line = $bad.line; problem = $problem; fix = "Write it as ""$script:GddRejectedForm"" (a list item with a real date, the idea without a colon, then the owner's words), one per line" }
    })
}

# Every way a GDD's features break the grammar status and doctor read, each with its line and the one fix to make. These
# are rules, not judgement: an agent applies the fix as written. Each feature has exactly one "Priority:" line (must,
# should, could or won't) and exactly one "Fun:" line, alone on its line: one or more of the eight kinds, comma-separated,
# or "none" at any priority (credits, crash reports, cloud saves: work a game needs that serves no kind of fun).
function Get-GddProblems($Gdd) {
    $kinds = $script:FunKinds -join ', '
    $problems = [System.Collections.Generic.List[object]]::new()
    $add = { param($Feature, $Line, [string]$Problem, [string]$Fix) $problems.Add([ordered]@{ feature = $Feature.id; line = $Line; problem = "$($Feature.id) $($Feature.title): $Problem"; fix = $Fix }) }
    foreach ($group in @($Gdd.features | Group-Object { $_.id } | Where-Object Count -gt 1)) {
        $first = @($group.Group)[0]
        & $add $first @($group.Group)[1].line "$($group.Count) features have the id $($group.Name)" "Give each feature its own id: renumber the later ones to the next free F<number>, and retag their tests"
    }
    foreach ($f in $Gdd.features) {
        $priorities = @($f.priorityLines)
        if ($priorities.Count -eq 0) { & $add $f $f.line 'has no "Priority:" line' "Add a line ""Priority: must"" (or should, could, won't) under the heading" }
        if ($priorities.Count -gt 1) { & $add $f $priorities[1].line "has $($priorities.Count) ""Priority:"" lines" 'Keep one "Priority:" line and delete the others' }
        if ($priorities.Count -ge 1 -and $priorities[0].value -notin $script:GddPriorities) {
            & $add $f $priorities[0].line "'$($priorities[0].value)' is not a priority" "Write one of: Priority: must, Priority: should, Priority: could, Priority: won't"
        }
        $funs = @($f.funLines)
        if ($funs.Count -eq 0) {
            & $add $f $f.line 'has no "Fun:" line' "Add the kinds it serves (""Fun: challenge, discovery""; kinds: $kinds), or ""Fun: none"" when it serves none"
            continue
        }
        if ($funs.Count -gt 1) { & $add $f $funs[1].line "has $($funs.Count) ""Fun:"" lines" 'Merge them into one "Fun:" line, kinds comma-separated' }
        $value = "$($funs[0].value)"
        # Empty pieces (a trailing comma) are left out: the line that carries on is its own problem.
        $tokens = @($value -split ',' | ForEach-Object { $_.Trim().ToLowerInvariant() } | Where-Object { $_ })
        if (-not $value.Trim()) {
            & $add $f $funs[0].line '"Fun:" is empty' "Write the kinds it serves, comma-separated ($kinds), or ""Fun: none"" when it serves none"
        } elseif ($tokens -contains 'none') {
            if ($tokens.Count -gt 1) { & $add $f $funs[0].line '"Fun: none" is combined with other kinds' 'Write either "Fun: none" or the kinds, not both' }
        } else {
            $bad = @($tokens | Where-Object { $_ -notin $script:FunKinds })
            if ($bad.Count) {
                $good = @($tokens | Where-Object { $_ -in $script:FunKinds })
                $lead = @($bad | ForEach-Object { if ($_ -match "^(?<k>$($script:FunKinds -join '|'))\b") { $Matches.k } } | Where-Object { $_ })
                $keep = @(@($good) + @($lead) | Select-Object -Unique)
                $fix = if ($keep.Count) { "Write ""Fun: $($keep -join ', ')"" and put the rest on a line of its own below it, after a blank line" } else { "Use only these words, comma-separated: $kinds (or ""none"" when it serves none)" }
                & $add $f $funs[0].line "'$($bad -join "', '")' is not a kind of fun" $fix
            }
        }
        if ($f.funSpill) { & $add $f $f.funSpill 'the "Fun:" line carries on onto the next line' 'Keep "Fun:" to the kinds alone and leave a blank line before any explanation' }
    }
    return @($problems)
}

# Must and should features whose "Fun:" line is "none": work the game needs that serves no kind of fun. Not a problem;
# status lists them so a design review sees them, and they are not the first to cut, as a could feature serving none is.
function Get-SupportFeatures($Gdd) {
    return @(foreach ($f in $Gdd.features) {
        $funs = @($f.funLines)
        if ($f.priority -in 'must', 'should' -and $funs.Count -eq 1 -and "$($funs[0].value)".Trim().ToLowerInvariant() -eq 'none') {
            [ordered]@{ id = $f.id; title = $f.title; priority = $f.priority }
        }
    })
}

# What keeps a decision, one a line (templates/ADR.md): "Check: GDD:F3", "Check: test/flows/shop.flow.json",
# "Check: architecture too-many-autoloads" or "Check: review".
$script:DecisionCheckLine = '^\s*(?:[-*]\s+)?Check:\s*(?<c>.*?)\s*$'

# One decision from its text (templates/ADR.md). "Autoloads:" names the autoloads it allows. HTML comments are not read for it
# or for the checks.
function ConvertTo-Decision([string]$Text, [string]$Path) {
    $heading = [regex]::Match($Text, '(?m)^#\s+(?<n>\d+)\.\s+(?<t>.+?)\s*$')
    $lines = @(($Text -replace '(?s)<!--.*?-->', '') -split "`r?`n")
    return [ordered]@{
        number = $heading.Success ? $heading.Groups['n'].Value : $null
        title = $heading.Success ? $heading.Groups['t'].Value : [System.IO.Path]::GetFileNameWithoutExtension($Path)
        status = [regex]::Match($Text, '(?m)^Status:\s*(?<s>.+?)\s*$').Groups['s'].Value
        feature = [regex]::Match($Text, '(?m)^Feature:\s*(?<f>F\d+)').Groups['f'].Value
        autoloads = @(foreach ($line in $lines) { if ($line -match '^Autoloads:\s*(?<a>.+?)\s*$') { $Matches.a -split ',' | ForEach-Object { $_.Trim().Trim('`') } | Where-Object { $_ -and $_ -ne 'none' } } })
        checks = @(foreach ($line in $lines) { if ($line -match $script:DecisionCheckLine -and $Matches.c) { $Matches.c.Trim('`') } })
        path = $Path
    }
}

# Architecture decisions (docs/decisions/NNNN-title.md, templates/ADR.md), wherever the GDD would be.
function Get-Decisions($Info) {
    $dirs = @((Join-Path $Info.ProjectDir 'docs/decisions'))
    $root = Get-GitRoot $Info.ProjectDir
    if ($root -and -not (Test-Path -LiteralPath (Join-Path $root '.gdignore'))) { $dirs += Join-Path $root 'docs/decisions' }
    $dir = $dirs | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $dir) { return @() }
    return @(Get-ChildItem -LiteralPath $dir -File -Filter '*.md' | Sort-Object Name | ForEach-Object {
        ConvertTo-Decision "$(Get-Content -LiteralPath $_.FullName -Raw)" $_.FullName
    })
}

# Tests, flows and code that name a feature (GDD:F<n>) or a first-session step (GDD:S<n>). Stubs (*.stub.json: a flow or
# playthrough.json not written yet, which no runner plays) are marked stub, so they never count as tests.
function Find-FeatureTags($Info) {
    $root = if ($Info.Solution) { Split-Path $Info.Solution } else { $Info.ProjectDir }
    $tags = @{}
    foreach ($filter in '*.gd', '*.cs', '*.flow.json', 'playthrough.json', '*.stub.json') {
        foreach ($file in @(Find-ProjectFiles -Root $root -Filter $filter)) {
            # Most files carry no tag: one read each, and only a file that has one is read line by line (a game has hundreds of scripts).
            if (-not [System.IO.File]::ReadAllText($file.FullName).Contains('GDD:')) { continue }
            $n = 0
            foreach ($line in [System.IO.File]::ReadLines($file.FullName)) {
                $n++
                foreach ($m in [regex]::Matches($line, '\bGDD:([FS]\d+)\b')) {
                    $id = $m.Groups[1].Value
                    if (-not $tags.ContainsKey($id)) { $tags[$id] = [System.Collections.Generic.List[object]]::new() }
                    $tags[$id].Add([ordered]@{ file = ([System.IO.Path]::GetRelativePath($root, $file.FullName) -replace '\\', '/'); line = $n
                        stub = $file.Name.EndsWith('.stub.json', [StringComparison]::OrdinalIgnoreCase) })
                }
            }
        }
    }
    return $tags
}

# The newest run of each command, from the history Read-RunHistory returned. A line that is valid JSON but not a run (a
# number, a string, an object without "command") is skipped, as Get-LastFullTestRun skips it.
# The newest test run without -Filter that ran each runner, as "test:<runner>", for workflow.json's runner-warnings rules:
# a later test -Runners gut does not hide the art runner's warnings.
function Get-LastRunnerRuns([object[]]$History) {
    $last = [ordered]@{}
    foreach ($entry in $History) {
        if ($entry -isnot [psobject] -or -not $entry.PSObject.Properties['command'] -or $entry.command -ne 'test') { continue }
        $scope = $entry.PSObject.Properties['scope'] ? $entry.scope : $null
        if (-not $scope -or -not $scope.PSObject.Properties['runners'] -or ($scope.PSObject.Properties['filter'] -and $scope.filter)) { continue }
        foreach ($runner in @($scope.runners)) { $last["test:$runner"] = $entry }
    }
    return $last
}

function Get-LastRuns([object[]]$History) {
    $last = [ordered]@{}
    foreach ($entry in $History) {
        if ($entry -isnot [psobject] -or $entry -is [string] -or -not $entry.PSObject.Properties['command'] -or $entry.command -isnot [string]) { continue }
        $last[$entry.command] = $entry
    }
    return $last
}

# The newest test run that ran every runner of the project without -Filter: a passing run of one runner or of a few
# tests says nothing about features tagged elsewhere. A run that failed before its runners (no scope) counts, as a failure;
# one that passed without any (`-Runners none`, a build) says nothing.
function Get-LastFullTestRun([object[]]$History, [string[]]$Runners) {
    $last = $null
    foreach ($entry in $History) {
        if (-not (Test-RunLine $entry)) { continue }
        $scope = Get-RunField $entry 'scope'
        if ($scope) {
            if ($scope.PSObject.Properties['filter'] -and $scope.filter) { continue }
            $ran = @($scope.PSObject.Properties['runners'] ? $scope.runners : @())
            if (-not (Test-FullRun $entry) -and @($Runners | Where-Object { $_ -notin $ran }).Count -gt 0) { continue }
        } elseif ($entry.ok) { continue }
        $last = $entry
    }
    return $last
}

# What the last full test run says about the game as it is now, for status: time, ok, current ($false when game files changed
# since it started, $null when that could not be read) and changedFiles (the first 10).
function Get-FullTestEvidence($Run, $Info) {
    if (-not $Run) { return $null }
    $changed = $null
    $script:TreeTimeLeft = { $left = Get-DeadlineLeftMs; $null -eq $left ? [long]::MaxValue : $left }
    try { $changed = Get-ChangesSinceRun $Run $Info.ProjectDir (Get-WorkingTreeId $Info.ProjectDir) }
    catch [System.TimeoutException] { Add-PartialStep 'changes since the last full test run' 'the working tree' }
    finally { $script:TreeTimeLeft = $null }
    return [ordered]@{
        time = (Get-RunStart $Run).ToString('o'); ok = [bool]$Run.ok
        current = $(if ($null -eq $changed) { $null } else { $changed.Count -eq 0 })
        changedFiles = @($changed | Where-Object { $_ } | Select-Object -First 10 | ForEach-Object { (ConvertTo-ResPath $Info.ProjectDir $_) -replace '^res://(?=\.\./)', '' })
    }
}

# Whether everything that changed since the last full test run is content, by the Stop hook's rule: then
# `test -Runners content` is enough. The answer is no when it is not known: the last full run failed or there is none, git cannot
# compare with the tree it tested (file times do not show a deleted script or a removed connection), or the time ran out.
function Test-ContentChange([object[]]$History, $Info) {
    $full = @($History | Where-Object { (Test-RunLine $_) -and (Test-FullRun $_) } | Select-Object -Last 1)
    if ($full.Count -eq 0 -or -not $full[0].ok) { return $false }
    $script:TreeTimeLeft = { $left = Get-DeadlineLeftMs; $null -eq $left ? [long]::MaxValue : $left }
    try {
        $current = Get-WorkingTreeId $Info.ProjectDir
        $base = "$(Get-RunField $full[0] 'tree')"
        $changes = Get-GameChanges $Info.ProjectDir $base $current
        if ($null -eq $changes) { return $false }
        return Test-ContentOnly $changes $Info.ProjectDir $base $current
    } catch [System.TimeoutException] {
        Add-PartialStep 'whether only content changed since the last full test run' 'the working tree'
        return $false
    } finally { $script:TreeTimeLeft = $null }
}

# Whether a test id of the history ("<runner>|<name>") is of the test file $File, a path below $Root. GUT and the flows name
# the file by its path in the project, C# runners the class, which may be called otherwise than its file; a runner that gives a
# script's bare name (gdUnit4) is matched by that.
function Test-IdOfFile([string]$Id, [string]$File, [string]$Root, [string]$ProjectDir) {
    $name = ($Id -replace '^[^|]*\|', '') -replace '^res://', ''
    $full = Join-Path $Root $File
    if ($File -like '*.cs') {
        $classes = if (Test-Path -LiteralPath $full -PathType Leaf) { @([regex]::Matches([System.IO.File]::ReadAllText($full), '(?m)^[^/"\r\n]*\b(?:class|struct|record)\s+(?<c>\w+)') | ForEach-Object { $_.Groups['c'].Value }) }
            else { @([System.IO.Path]::GetFileNameWithoutExtension($File)) }
        foreach ($class in $classes) { if ($name -cmatch "(?<!\w)$([regex]::Escape($class))(?!\w)") { return $true } }
        return $false
    }
    $path = [System.IO.Path]::GetRelativePath($ProjectDir, $full) -replace '\\', '/'
    if ($name.Contains('/')) { return $name -ceq $path -or $name.StartsWith("$path.", [StringComparison]::Ordinal) -or $name.StartsWith("${path}:", [StringComparison]::Ordinal) }
    $leaf = (Split-Path $File -Leaf) -replace '\.(gd|flow\.json|json)$', ''
    return $name -cmatch "(?<!\w)$([regex]::Escape($leaf))(?!\w)"
}

# Why a feature's tagged tests do not show that it works now, or $null when they do. A test that was skipped, quarantined or
# passed only on a retry counts against every feature tagged in its file: a tag names a file and a line, not a test.
function Get-UnprovenReason([object[]]$Tagged, $Run, $Evidence, $Info) {
    if ($Tagged.Count -eq 0) { return 'no test is tagged with it' }
    if (-not $Run) { return 'no full test run is recorded' }
    if (-not $Run.ok) { return 'the last full test run failed' }
    if ($null -eq $Evidence.current) { return 'what changed since the last full test run could not be read' }
    if (-not $Evidence.current) { return "the game changed since the last full test run ($($Evidence.changedFiles[0]))" }
    $root = $Info.Solution ? (Split-Path $Info.Solution) : $Info.ProjectDir   # what Find-FeatureTags' paths are relative to
    foreach ($kind in 'skipped', 'quarantined', 'flaky') {
        $ids = @(Get-RunField $Run $kind | Where-Object { $_ })
        foreach ($id in $ids) {
            foreach ($file in @($Tagged | ForEach-Object { $_.file } | Select-Object -Unique)) {
                if (Test-IdOfFile "$id" $file $root $Info.ProjectDir) { return "a test in $file is ${kind}: $("$id" -replace '^[^|]*\|', '')" }
            }
        }
        $count = if ($kind -eq 'skipped') { Get-RunField $Run 'skippedCount' } else { $null }
        if ($count -and $count -gt $ids.Count) { return "$count tests were skipped, and the history names only $($ids.Count) of them" }
    }
    return $null
}

# History times are UTC ISO strings, which ConvertFrom-Json turns into dates; print them back the same way.
function Format-RunTime($Time) { ([datetime]$Time).ToUniversalTime().ToString('yyyy-MM-dd HH:mm') + ' UTC' }

function Get-GitActivity([string]$Dir) {
    $root = Get-GitRoot $Dir
    if (-not $root) { return $null }
    # Each call is bounded by the command's time limit (-TimeoutSec): one that ran out leaves its field $null and the step is listed in "partial".
    $git = { param([string[]]$GitArgs) @((Invoke-GitBounded $root $GitArgs 'git activity').Lines) }
    $changed = @(& $git @('log', '--since=7.days', '--name-only', '--format=') | Where-Object { $_ } | Sort-Object -Unique)
    return [ordered]@{
        branch = (& $git @('rev-parse', '--abbrev-ref', 'HEAD') | Select-Object -First 1)
        lastCommit = (& $git @('log', '-1', '--format=%cI') | Select-Object -First 1)
        commits7Days = @(& $git @('log', '--since=7.days', '--format=%h')).Count
        commits28Days = @(& $git @('log', '--since=28.days', '--format=%h')).Count
        filesChanged7Days = $changed.Count
        uncommitted = @(& $git @('status', '--porcelain')).Count
        recent = @(& $git @('log', '-10', '--format=%cs %s'))
    }
}

# Keys of one [section] in project.godot.
function Get-ProjectSectionKeys([string]$ProjectGodot, [string]$Section) {
    $m = [regex]::Match($ProjectGodot, '(?ms)^\[' + [regex]::Escape($Section) + '\]\s*$(?<body>.*?)(?=^\[|\z)')
    if (-not $m.Success) { return @() }
    return @([regex]::Matches($m.Groups['body'].Value, '(?m)^(?<k>[\w/.-]+)\s*=') | ForEach-Object { $_.Groups['k'].Value })
}

function Get-ProjectInventory($Info) {
    $project = $Info.ProjectDir
    $projectGodot = Get-Content -LiteralPath (Join-Path $project 'project.godot') -Raw
    $isTest = { param($f) $f.FullName -match '[\\/](tests?|gdunit4_testadapter[^\\/]*)[\\/]' }
    $scenes = @(Find-ProjectFiles -Root $project -Filter '*.tscn')
    $scripts = @(@(Find-ProjectFiles -Root $project -Filter '*.gd') + @(Find-ProjectFiles -Root $project -Filter '*.cs'))
    $todos = [System.Collections.Generic.List[object]]::new()
    foreach ($file in $scripts | Where-Object { -not (& $isTest $_) }) {
        if ([System.IO.File]::ReadAllText($file.FullName) -notmatch '\b(TODO|FIXME|HACK)\b') { continue }      # one read; only a file with a marker is read line by line
        $n = 0
        foreach ($line in [System.IO.File]::ReadLines($file.FullName)) {
            $n++
            if ($line -match '\b(TODO|FIXME|HACK)\b[:\s]*(?<t>.*)$') {
                $todos.Add([ordered]@{ file = (ConvertTo-ResPath $project $file.FullName); line = $n; text = $Matches.t.Trim() })
            }
        }
    }
    $main = [regex]::Match($projectGodot, '(?m)^run/main_scene="(?<s>[^"]+)"').Groups['s'].Value
    return [ordered]@{
        mainScene = $main ? $main : $null
        scenes = @($scenes | ForEach-Object { ConvertTo-ResPath $project $_.FullName } | Select-Object -First 60)
        sceneCount = $scenes.Count
        scriptCount = @($scripts | Where-Object { -not (& $isTest $_) }).Count
        testFileCount = @($scripts | Where-Object { & $isTest $_ }).Count + @(Find-ProjectFiles -Root $project -Filter '*.flow.json').Count
        autoloads = @(Get-ProjectSectionKeys $projectGodot 'autoload')
        inputActions = @(Get-ProjectSectionKeys $projectGodot 'input')
        todoCount = $todos.Count
        todos = @($todos | Select-Object -First 15)
    }
}

# The handoff log, .godot/hyperdot-handoffs.jsonl: one line each time a subagent (godot-verifier, godot-architect) hands
# its verdict back, so /game, /retro and status can see what was asked and answered after the conversation is gone. The
# newest $script:HandoffLimit lines are kept; .godot/ is never committed.
$script:HandoffLimit = 200
function Get-HandoffFile([string]$ProjectDir) { return Join-Path $ProjectDir '.godot/hyperdot-handoffs.jsonl' }

# The log's entries, oldest first; damaged lines are skipped.
function Read-Handoffs([string]$ProjectDir) {
    $file = Get-HandoffFile $ProjectDir
    if (-not (Test-Path -LiteralPath $file)) { return @() }
    return @(foreach ($line in Get-Content -LiteralPath $file) {
        if (-not $line.Trim()) { continue }
        try { ConvertFrom-Json -InputObject $line } catch { Write-RunLog "[hyperdot] Skipped a damaged line in ${file}" }
    })
}

# status -Handoff <subagent> -Checked <what> -Verdict <answer>: appends one line (time, subagent, checked, verdict, commit)
# and keeps the newest $script:HandoffLimit. One line of text each; the subagent name as Claude Code names agents.
function Add-Handoff([string]$ProjectDir, [string]$Subagent, [string]$Checked, [string]$Verdict) {
    $clean = { param([string]$Text, [int]$Max) $one = ($Text -replace '\s+', ' ').Trim(); if ($one.Length -gt $Max) { $one.Substring(0, $Max) } else { $one } }
    if ($Subagent -cnotmatch '^[a-z0-9][a-z0-9-]{0,63}$') {
        Stop-GodotCi "-Handoff '$Subagent' is not a subagent name (lowercase letters, digits and hyphens, such as godot-verifier)" 'invalid-arguments'
    }
    $what = & $clean $Checked 500
    $answer = & $clean $Verdict 300
    # The Stop hook reads the verifier's verdict: a wording it cannot place would let pictures nobody passed through.
    if ($Subagent -eq 'godot-verifier' -and $answer -and $answer -notmatch '^(PASS|FAIL|SHOW|DO NOT SHOW|NOT RUN)\b') {
        Stop-GodotCi "-Verdict of godot-verifier starts with PASS, FAIL, SHOW, DO NOT SHOW or NOT RUN (the kit could not run); got '$answer'" 'invalid-arguments'
    }
    if (-not $what -or -not $answer) { Stop-GodotCi 'status -Handoff needs -Checked (what was checked) and -Verdict (the answer, such as PASS or FAIL)' 'invalid-arguments' }
    $entry = [ordered]@{
        time = (Get-Date).ToUniversalTime().ToString('o'); subagent = $Subagent; checked = $what; verdict = $answer
        commit = Get-HeadCommit $ProjectDir
    }
    $file = Get-HandoffFile $ProjectDir
    $lines = @(if (Test-Path -LiteralPath $file) { Get-Content -LiteralPath $file | Where-Object { $_.Trim() } })
    $lines = @(@($lines) + @($entry | ConvertTo-Json -Depth 10 -Compress) | Select-Object -Last $script:HandoffLimit)
    New-Item -ItemType Directory -Force (Split-Path $file) | Out-Null
    [System.IO.File]::WriteAllLines($file, [string[]]$lines, [System.Text.UTF8Encoding]::new($false))
    Set-JsonField handoff $entry
    Set-JsonField handoffsKept $lines.Count
    Write-CiLog "Handoff recorded in ${file}: $Subagent, $answer ($($lines.Count) kept)"
}

function Invoke-Status($Info) {
    # Its own evidence and the plan's tests gate ask about the same moment: the working tree is read once.
    $script:TreeCache = @{}
    $script:GateCache = @{}
    $warnings = [System.Collections.Generic.List[string]]::new()

    $gddPath = Get-GddPath $Info
    $gdd = if ($gddPath) { Read-Gdd $gddPath } else { $null }
    $tags = if (Test-DeadlinePassed) { Add-PartialStep 'feature tags' 'the time limit, before the tests were searched for GDD tags'; @{} } else { Find-FeatureTags $Info }
    $history = @(Read-RunHistory $Info.ProjectDir)
    $runs = Get-LastRuns $history
    $lastTest = $runs.Contains('test') ? $runs['test'] : $null
    $lastFullTest = Get-LastFullTestRun $history @($Info.Runners)
    $evidence = Get-FullTestEvidence $lastFullTest $Info

    $plan = $null; $tasks = @(); $planDoc = $null
    $planPath = Get-PlanPath $Info
    if (Test-Path -LiteralPath $planPath) {
        # status never fails on what it finds: a plan it cannot read is a warning, and plan is null.
        $problems = @()
        try { $planDoc = Get-Content -LiteralPath $planPath -Raw | ConvertFrom-Json -Depth 10 } catch { $problems = @("it is not valid JSON: $($_.Exception.Message)") }
        if ($problems.Count -eq 0) { $problems = @(Get-PlanProblems $planDoc) }
        if ($problems.Count -eq 0) { Add-PlanDefaults $planDoc }
        if ($problems.Count -eq 0) {
            try {
                $state = Get-PlanState $planDoc $Info
                $tasks = @($planDoc.tasks | Where-Object { $_ } | ForEach-Object { Get-PlanTaskJson $_ })
                $plan = [ordered]@{
                    path = $planPath
                    board = (Get-PlanProjectBoard $planDoc)
                    currentPhase = ($state.current ? [ordered]@{ id = $state.current.id; name = $state.current.name; goal = $state.current.goal } : $null)
                    openGates = @($state.current ? @($state.current.gates | Where-Object { -not $_.done } | ForEach-Object { [ordered]@{ id = $_.id; text = $_.text; auto = $_.auto; detail = $_.detail; openTasks = @($_.openTasks) } }) : @())
                    wipLimit = $state.wipLimit; columns = $state.board; tasks = $tasks
                    currentMilestone = $state.currentMilestone; unplanned = @($state.unplanned)
                }
                foreach ($w in $state.warnings) { $warnings.Add($w) }
            } catch { $problems = @($_.Exception.Message) }
        }
        if ($problems.Count) {
            $warnings.Add("$planPath cannot be read, so the plan is left out: $(($problems -join '; ').TrimEnd('.')). Fix it, then run plan")
            $plan = $null; $tasks = @(); $planDoc = $null
        }
    }

    $features = @(); $firstSession = @(); $gddProblems = @(); $rejected = @()
    if ($gdd) {
        if ($gdd.draft) { $warnings.Add("$gddPath is still a draft; confirm it with the user before measuring progress against it") }
        # The grammar problems doctor fails on (Get-GddProblems), each with its one fix.
        $gddProblems = @(Get-GddProblems $gdd)
        foreach ($gddProblem in $gddProblems) { $warnings.Add("GDD line $($gddProblem.line): $($gddProblem.problem). Fix: $($gddProblem.fix)") }
        $rejected = @(Get-GddRejected $gdd)
        foreach ($bad in @(Get-GddRejectionProblems $gdd)) { $warnings.Add("GDD line $($bad.line): $($bad.problem). Fix: $($bad.fix)") }
        $ids = @($gdd.features | ForEach-Object id)
        $features = @(foreach ($f in $gdd.features) {
            $tagged = $tags.Contains($f.id) ? @($tags[$f.id] | Where-Object { -not $_.stub } | ForEach-Object { [ordered]@{ file = $_.file; line = $_.line } }) : @()
            $linked = @($tasks | Where-Object { $_.feature -eq $f.id })
            $unproven = Get-UnprovenReason $tagged $lastFullTest $evidence $Info
            $passing = $null -eq $unproven
            if ($plan -and $linked.Count -eq 0 -and $f.priority -ne "won't" -and -not $passing) { $warnings.Add("$($f.id) $($f.title) has no plan task") }
            if ($f.priority -eq 'must' -and $tagged.Count -eq 0) { $warnings.Add("$($f.id) $($f.title) is a must but no test is tagged GDD:$($f.id)") }
            [ordered]@{ id = $f.id; title = $f.title; priority = $f.priority; fun = @($f.fun); doneWhen = $f.doneWhen
                taggedTests = $tagged; tasks = @($linked | ForEach-Object { [ordered]@{ id = $_.id; column = $_.column } })
                # Evidence only: tagged tests exist, and the latest full test run passed on the game as it is now, with none of them
                # skipped, quarantined or flaky. Whether that proves the feature is /game's call.
                testedAndPassing = [bool]$passing; notPassingBecause = $unproven }
        })
        foreach ($id in $tags.Keys | Where-Object { $_ -like 'F*' -and $_ -notin $ids }) { $warnings.Add("GDD:$id is tagged in tests but not in the GDD") }
        # The first session, step by step: which steps a flow, test or playthrough.json plays, and which only have a stub.
        $stepIds = @($gdd.firstSession | ForEach-Object id)
        $firstSession = @(foreach ($s in $gdd.firstSession) {
            $found = $tags.Contains($s.id) ? @($tags[$s.id]) : @()
            [ordered]@{ id = $s.id; text = $s.text
                tests = @($found | Where-Object { -not $_.stub } | ForEach-Object { [ordered]@{ file = $_.file; line = $_.line } })
                stubs = @($found | Where-Object { $_.stub } | ForEach-Object { [ordered]@{ file = $_.file; line = $_.line } }) }
        })
        foreach ($id in $tags.Keys | Where-Object { $_ -like 'S*' -and $_ -notin $stepIds }) {
            $warnings.Add("GDD:$id is tagged in tests but the GDD's first session has no step $($id.Substring(1))")
        }
        $bare = @($firstSession | Where-Object { $_.tests.Count -eq 0 -and $_.stubs.Count -eq 0 } | ForEach-Object id)
        if (-not $gdd.draft -and $bare.Count) {
            $warnings.Add("First-session step(s) $($bare -join ', ') have no flow, test or stub tagged GDD:S<n>: /game writes stubs from the GDD's steps")
        }
        foreach ($t in $tasks | Where-Object { $_.feature -and $_.feature -notin $ids }) { $warnings.Add("Task $($t.id) points at $($t.feature), which is not in the GDD") }
    }
    if ($lastTest -and -not $lastTest.ok) { $warnings.Add("The latest test run failed ($($lastTest.code), $(Format-RunTime $lastTest.time))") }
    if (-not $lastTest) { $warnings.Add('No test run is recorded yet; run test -Json -Quiet') }

    # Tests that passed only on a retry (test -Retry), most often first: each may hide a real bug in the test or the game.
    $flaky = Get-FlakyOffenders $history
    foreach ($f in $flaky.tests | Where-Object { $_.count -ge 2 }) {
        $warnings.Add("$($f.runner) $($f.name) passed only on a retry in $($f.count) of the last $($flaky.testRuns) test runs ($($flaky.days) days): find the cause (timing, state left by another test, the network)")
    }
    $duration = Get-TestDuration $history
    $budget = if ($planDoc -and $planDoc.PSObject.Properties['testBudgetSeconds']) { [double]$planDoc.testBudgetSeconds } else { $null }
    $duration['budgetSeconds'] = $budget
    if ($null -ne $duration.medianSeconds) {
        if ($budget -and $duration.medianSeconds -gt $budget) {
            $warnings.Add("Passing test runs take a median of $($duration.medianSeconds) s, over the budget of $budget s (plan.json testBudgetSeconds): run the slow runners less often in the inner loop (-Runners, -Filter) or speed them up")
        } elseif ($null -ne $duration.previousMedianSeconds -and $duration.medianSeconds -ge 1.5 * $duration.previousMedianSeconds -and $duration.medianSeconds - $duration.previousMedianSeconds -ge 30) {
            $warnings.Add("Passing test runs grew from a median of $($duration.previousMedianSeconds) s to $($duration.medianSeconds) s: find what got slower before it becomes the norm")
        }
    }
    # Errors grouped by key across the history: whether the latest failure's error is new or was there before this change.
    $recurring = @(Get-RecurringErrors $history)
    foreach ($e in @(Get-OlderErrors $history $recurring) | Select-Object -First 3) {
        $warnings.Add("The latest $($e.lastSeen.command) run failed with an error first seen $(Format-RunTime $e.firstSeen.time)$(if ($e.firstSeen.commit) { " at commit $($e.firstSeen.commit)" }), in $($e.count) runs since: $($e.key). It predates the current change: check whether it is the cause before changing code for it")
    }
    $quarantine = Read-Quarantine $Info.ProjectDir
    foreach ($problem in $quarantine.Problems) { $warnings.Add("quarantine.json: $problem") }
    foreach ($q in $quarantine.Entries | Where-Object Expired) { $warnings.Add("The quarantine of $($q.Runner) $($q.Name) ended on $($q.Until) (owner $($q.Owner)): fix the test or delete it") }

    $decisions = @(Get-Decisions $Info)
    foreach ($d in $decisions | Where-Object { $_.status -match '^Proposed' }) { $warnings.Add("Decision $($d.number) $($d.title) awaits the user's answer") }
    foreach ($problem in @(Get-DecisionCheckProblems $decisions $Info $tags)) { $warnings.Add($problem) }
    # What changed in the design record since the Stop hook last showed it (DesignGate.ps1). status only reads it.
    $design = $null
    $script:TreeTimeLeft = { $left = Get-DeadlineLeftMs; $null -eq $left ? [long]::MaxValue : $left }
    try { $design = Get-DesignReport $Info.ProjectDir }
    catch [System.TimeoutException] { Add-PartialStep 'changes to the design record' 'git' }
    catch { $warnings.Add("The design record could not be compared: $($_.Exception.Message)") }
    finally { $script:TreeTimeLeft = $null }
    if ($design) { foreach ($change in $design.Changes) { $warnings.Add("Design record changed, not shown to the owner yet: $(Format-DesignChange $change)") } }

    # The tasks waiting for acceptance and the built milestones, with where their design check stands (DesignCheck.ps1).
    $designCheck = $null
    if ($plan) {
        $script:TreeTimeLeft = { $left = Get-DeadlineLeftMs; $null -eq $left ? [long]::MaxValue : $left }
        try { $designCheck = Get-DesignCheckReport $planDoc $Info }
        catch [System.TimeoutException] { Add-PartialStep 'design checks of the tasks' 'git' }
        catch { $warnings.Add("The design checks could not be read: $($_.Exception.Message)") }
        finally { $script:TreeTimeLeft = $null }
        if ($designCheck) { foreach ($warning in $designCheck.warnings) { $warnings.Add($warning) } }
    }

    # Placeholders in assets.json (stand-ins to replace before release; doctor fails on one past its due date).
    $placeholderReport = Get-AssetPlaceholders $Info.ProjectDir
    $placeholders = [ordered]@{ count = @($placeholderReport.entries).Count; pastDue = @($placeholderReport.entries | Where-Object { $_.pastDue }).Count
        entries = @($placeholderReport.entries) }
    foreach ($p in @($placeholderReport.entries | Where-Object { $_.pastDue })) { $warnings.Add("Placeholder $($p.path) was due on $($p.due) (assets.json): replace it, or agree a new date") }
    $git = Get-GitActivity $Info.ProjectDir
    $inventory = if (Test-DeadlinePassed) { Add-PartialStep 'project inventory' 'the time limit, before the project was read'; $null } else { Get-ProjectInventory $Info }
    # Which kit command to run now (workflow.json): the stage comes from the plan's phase, the files' times from the disk.
    $table = Read-WorkflowTable
    $stage = if (-not $plan) { $null } elseif ($plan.currentPhase) { Get-WorkflowStage $table $plan.currentPhase.id } else { 6 }
    $projectFiles = @(Find-ProjectFiles -Root $Info.ProjectDir -Filter '*')
    $addonsDir = Join-Path $Info.ProjectDir 'addons'
    if (Test-Path -LiteralPath $addonsDir) {
        $projectFiles += @(Get-ChildItem -LiteralPath $addonsDir -Recurse -File | Where-Object { $_.Name -in 'plugin.cfg' -or $_.Name -like '*.gdextension' })
    }
    $ruleRuns = [ordered]@{}
    foreach ($key in $runs.Keys) { $ruleRuns[$key] = $runs[$key] }
    $runnerRuns = Get-LastRunnerRuns $history
    foreach ($key in $runnerRuns.Keys) { $ruleRuns[$key] = $runnerRuns[$key] }
    $suggested = @(Get-SuggestedCommands $table $ruleRuns $projectFiles $stage -PhaseId $(if ($plan -and $plan.currentPhase) { $plan.currentPhase.id } else { '' }) -ContentOnly { Test-ContentChange $history $Info })
    $allHandoffs = @(Read-Handoffs $Info.ProjectDir)
    [array]::Reverse($allHandoffs)
    $handoffs = @($allHandoffs | Select-Object -First 20)

    Set-JsonField gdd ($gdd ? [ordered]@{ path = $gdd.path; draft = $gdd.draft; pitch = $gdd.pitch; pillars = @($gdd.pillars | ForEach-Object { $_.text }); featureCount = $features.Count
        firstSession = $firstSession; problems = @($gddProblems); supportFeatures = @(Get-SupportFeatures $gdd); rejected = $rejected } : $null)
    Set-JsonField features $features
    # The GDD's Content table, built against planned where the kit can count (#370); plan -Do size projects the rest.
    $contentRead = if ($gdd) { Read-GddContent $Info } else { $null }
    Set-JsonField content $(if ($contentRead) { @($contentRead.Rows) } else { @() })
    # In production the plan's warnings may already hold them.
    if ($contentRead) { foreach ($problem in $contentRead.Problems) { if (-not $warnings.Contains($problem)) { $warnings.Add($problem) } } }
    Set-JsonField plan $plan
    Set-JsonField decisions $decisions
    Set-JsonField designCheck $(if ($designCheck) { [ordered]@{ rules = $designCheck.rules; tasks = $designCheck.tasks; milestones = $designCheck.milestones } } else { $null })
    Set-JsonField design $(if ($design) { [ordered]@{ since = $design.Since; changes = @($design.Changes | ForEach-Object {
        [ordered]@{ rule = $_.rule; file = $_.file; line = $_.line; removed = $_.removed; text = $_.text } }) } } else { $null })
    $look = Get-LookSetup $Info
    Set-JsonField look $look
    if ($look.juiceProblem) { $warnings.Add("The juice runner cannot use juice.json: $($look.juiceProblem)") }
    # What got worse in the code since plan/structure.json was saved (Structure.ps1); last, as it reads every script.
    $structureReport = Get-StructureReport $Info
    $structure = $structureReport.Structure
    if ($structureReport.Problem) { $warnings.Add($structureReport.Problem) }
    if ($structure) { foreach ($change in @(Format-StructureChanges $structure)) { $warnings.Add($change) } }
    Set-JsonField structure $structure
    Set-JsonField runs $runs
    Set-JsonField lastFullTest $evidence
    Set-JsonField flakyTests $flaky
    Set-JsonField testDuration $duration
    Set-JsonField recurringErrors @($recurring | Select-Object -First 10)
    Set-JsonField quarantine @(foreach ($q in $quarantine.Entries) {
        [ordered]@{ runner = $q.Runner; name = $q.Name; owner = $q.Owner; until = $q.Until; reason = $q.Reason; expired = $q.Expired } })
    Set-JsonField git $git
    Set-JsonField inventory $inventory
    Set-JsonField placeholders $placeholders
    Set-JsonField handoffs $handoffs
    Set-JsonField suggestedCommands $suggested
    Set-JsonField warnings @($warnings)
    $partial = Get-PartialResult
    Set-JsonField partial $partial

    if (-not $script:JsonMode) {
        Write-Console ''
        if ($partial) { Write-Console "PARTIAL: $($partial.note). Skipped: $(($partial.skipped | ForEach-Object { "$($_.step) (waiting for $($_.waitingOn))" }) -join '; ')" }
        if ($gdd) {
            Write-Console "GDD: $($gdd.path)$(if ($gdd.draft) { ' (draft)' })"
            if ($firstSession) {
                $played = @($firstSession | Where-Object { $_.tests.Count -gt 0 }).Count
                $stubbed = @($firstSession | Where-Object { $_.tests.Count -eq 0 -and $_.stubs.Count -gt 0 }).Count
                Write-Console "  First session: $($firstSession.Count) step(s), $played played by a test, $stubbed only stubbed"
            }
            foreach ($f in $features) {
                $mark = if ($f.testedAndPassing) { 'tested' } elseif ($f.taggedTests.Count -gt 0) { 'tagged' } else { '      ' }
                Write-Console ("  {0} {1,-4} {2,-8} {3}" -f $mark, $f.id, ($f.priority ? $f.priority : ''), $f.title)
            }
            $dated = @($rejected | Where-Object { $_.date } | Sort-Object { $_.date } -Descending)
            if ($rejected.Count) { Write-Console "  Rejected: $($rejected.Count) idea(s)$(if ($dated.Count) { ", newest $($dated[0].date): $($dated[0].idea)" }) (read them before proposing a feature)" }
        } else { Write-Console 'GDD: none (run /game to draft one from the code)' }
        if ($plan) { Write-Console "Plan: $($plan.currentPhase ? $plan.currentPhase.name : 'complete'); board $(($plan.columns.GetEnumerator() | ForEach-Object { "$($_.Key) $($_.Value)" }) -join ' | ')" }
        else { Write-Console "Plan: none ($(Format-KitCommand 'plan -Do init'))" }
        if ($plan -and $plan.currentMilestone) { Write-Console "  Milestone: $($plan.currentMilestone.id) $($plan.currentMilestone.name) ($($plan.currentMilestone.date)), open: $($plan.currentMilestone.openTasks -join ', ')" }
        if ($plan -and $plan.unplanned.Count) { Write-Console "  Unplanned: $($plan.unplanned.Count) open task(s) tied to no feature, gate or milestone ($($plan.unplanned -join ', '))" }
        if ($lastTest) { Write-Console "Last test run: $(Format-RunTime $lastTest.time) $(if ($lastTest.ok) { 'passed' } else { "failed ($($lastTest.code))" })" }
        if ($flaky.tests) { Write-Console "Flaky in the last $($flaky.days) days: $(($flaky.tests | Select-Object -First 3 | ForEach-Object { "$($_.name) x$($_.count)" }) -join ', ')" }
        foreach ($e in $recurring | Where-Object { $_.count -ge 2 } | Select-Object -First 3) {
            Write-Console "Error seen in $($e.count) runs ($($e.failedRuns) failed) since $(Format-RunTime $e.firstSeen.time): $($e.key)"
        }
        if ($quarantine.Entries) { Write-Console "Quarantined: $(($quarantine.Entries | ForEach-Object { "$($_.Name) (until $($_.Until)$(if ($_.Expired) { ', ENDED' }))" }) -join ', ')" }
        if ($git) { Write-Console "Git: $($git.commits7Days) commit(s) this week, $($git.uncommitted) uncommitted change(s), last commit $($git.lastCommit)" }
        Write-Console "Look: $(if ($look.styleGuide) { "style guide ($($look.resolutions -join ', '))" } else { 'no style guide (/look writes one)' }); $(if ($look.juiceRules) { "$($look.juiceRules) juice rule(s)" } elseif ($look.juiceProblem) { 'a juice.json the juice runner cannot use' } else { 'no juice.json' })"
        if ($decisions) { Write-Console "Decisions: $($decisions.Count) ($(@($decisions | Where-Object { $_.status -match '^Proposed' }).Count) awaiting you)" }
        if ($placeholders.count) { Write-Console "Placeholders: $($placeholders.count) in assets.json ($($placeholders.pastDue) past due)" }
        foreach ($h in $handoffs | Select-Object -First 3) { Write-Console "Handoff $(Format-RunTime $h.time): $($h.subagent) checked $($h.checked): $($h.verdict)" }
        foreach ($c in $suggested) {
            $what = if ($c.Contains('skill')) { "/$($c.skill)" } else { Format-KitCommand ("$($c.command) $($c.args)").Trim() }
            Write-Console "Run next: $what ($($c.reason))"
        }
        if ($inventory) { Write-Console "Project: $($inventory.sceneCount) scenes, $($inventory.scriptCount) scripts, $($inventory.testFileCount) test files, $($inventory.todoCount) TODO(s)" }
        if ($structure) {
            Write-Console "Structure: $(if ($structure.worse) { 'worse than' } else { 'no worse than' }) the baseline of $($structure.saved)$(if ($structure.leftOut) { "; not compared: $(($structure.leftOut | ForEach-Object { "$($_.rule) ($($_.reason))" }) -join '; ')" })"
        }
        foreach ($w in $warnings) { Write-Console "WARNING: $w" -ForegroundColor Yellow }
    }
}
