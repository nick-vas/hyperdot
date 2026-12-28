# The design check (#626): a fresh subagent (agents/godot-design-reviewer.md) judges what a finished task changed against the
# game's design record, for what no rule can find: a rejected idea under a new name, a feature that works against a pillar.
# This file is the part without a model: where a task began, the record as it was then, what changed since, where the answer
# is kept (on the task in plan.json, so a fresh clone has it), and which tasks still need one. Nothing here blocks.
#
# The subagent gets a task id and nothing else: `plan -Do check -Id t3` gives it the rest, so the conversation that wrote the
# change cannot frame it. Needs DesignGate.ps1 (the record), WorkingTree.ps1 (git) and Plan.ps1.

# A check of more files than this keeps no list of them: whether they changed is then read from the task's start.
$script:DesignCheckFileLimit = 200
$script:DesignCheckSummaryLimit = 2000

function Get-DesignCheckField($Object, [string]$Name) {
    if ($null -eq $Object -or -not $Object.PSObject.Properties[$Name]) { return $null }
    return $Object.$Name
}

function Test-DesignCommit($Place, [string]$Commit) {
    return $Commit -and (Invoke-TreeGit $Place.Root @('rev-parse', '-q', '--verify', "$Commit^{commit}")).Code -eq 0
}

# Where a task without a recorded start began, as well as git can say: where the branch left the default branch, else the last
# commit before the task was added to the plan, else the first commit. $null without a commit.
function Get-FallbackStart($Place, $Task) {
    $head = (Invoke-TreeGit $Place.Root @('rev-parse', '-q', '--verify', 'HEAD')).Text.Trim()
    if (-not $head) { return $null }
    $base = Get-DesignBase $Place
    if ($base -and $base -ne $head) { return [ordered]@{ commit = $base; source = 'branch' } }
    $added = Get-DesignCheckField $Task 'addedAt'
    if ($added) {
        $time = ([datetime]$added).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ', [cultureinfo]::InvariantCulture)
        $before = (Invoke-TreeGit $Place.Root @('rev-list', '-n', '1', "--before=$time", 'HEAD')).Text.Trim()
        if (-not $before) { $before = @((Invoke-TreeGit $Place.Root @('rev-list', '--max-parents=0', 'HEAD')).Text -split "`n" | Where-Object { $_ })[-1].Trim() }
        return [ordered]@{ commit = $before; source = 'added' }
    }
    return [ordered]@{ commit = $head; source = 'head' }
}

# Where a task began: the commit its start was recorded at, else the fallback. A commit that left this branch's history (a
# rebase, a squash merge) stands for where the two parted.
function Get-TaskStart($Place, $Task) {
    $commit = "$(Get-DesignCheckField $Task 'startCommit')"
    if (-not (Test-DesignCommit $Place $commit)) { return Get-FallbackStart $Place $Task }
    $shared = (Invoke-TreeGit $Place.Root @('merge-base', $commit, 'HEAD')).Text.Trim()
    return [ordered]@{ commit = $(if ($shared) { $shared } else { $commit }); source = "$(Get-DesignCheckField $Task 'startSource')" }
}

# Called whenever a task's column was set ($From is the one before, '' for a new task): records where the work began when it
# reaches doing, or verify without having been there. Work taken up again keeps its start, and its check no longer counts; a
# task that leaves done begins anew. A plan outside git records nothing.
function Update-PlanTaskStart($Task, [string]$From, $Info) {
    $to = "$($Task.column)"
    if ($to -eq $From) { return }
    if ($From -eq 'done' -and $to -ne 'verify') {
        foreach ($name in 'startCommit', 'startSource', 'designCheck') { $Task.PSObject.Properties.Remove($name) }
    }
    if ($to -eq 'doing' -and (Get-DesignCheckField $Task 'designCheck')) { $Task.designCheck | Add-Member -NotePropertyName reopened -NotePropertyValue $true -Force }
    if ($to -notin 'doing', 'verify' -or (Get-DesignCheckField $Task 'startCommit')) { return }
    $place = Get-TreePlace $Info.ProjectDir
    if (-not $place) { return }
    if ($to -eq 'doing') {
        $head = (Invoke-TreeGit $place.Root @('rev-parse', '-q', '--verify', 'HEAD')).Text.Trim()
        $start = if ($head) { [ordered]@{ commit = $head; source = 'doing' } } else { $null }
    } else { $start = Get-FallbackStart $place $Task }
    if (-not $start) { return }
    $Task | Add-Member -NotePropertyName startCommit -NotePropertyValue $start.commit -Force
    $Task | Add-Member -NotePropertyName startSource -NotePropertyValue $start.source -Force
}

# The rules of a design record: id, kind, key (to compare two records), text, file and line. A draft GDD has none: nothing in it
# was confirmed. $Mark goes before each id.
function Get-DesignRules($Record, [string]$Mark = '') {
    if (-not $Record) { return }
    $gdd = $Record['gdd']
    if ($gdd -and -not $gdd['draft']) {
        foreach ($kind in @(@('pillar', 'pillars', 'P'), @('rejected', 'rejected', 'R'), @('wont', 'wont', 'W'), @('out-of-scope', 'outOfScope', 'O'))) {
            $n = 0
            foreach ($entry in @($gdd[$kind[1]])) {
                $n++
                [ordered]@{ id = "$Mark$($kind[2])$n"; kind = $kind[0]; key = $entry['key']; text = $entry['text']; file = $gdd['path']; line = $entry['line'] }
            }
        }
    }
    foreach ($key in @($Record['decisions'].Keys)) {
        $decision = $Record['decisions'][$key]
        if ($decision['accepted']) { [ordered]@{ id = "${Mark}D:$key"; kind = 'decision'; key = "$key $($decision['body'])"; text = $decision['title']; file = $decision['path']; line = $decision['line'] } }
    }
}

# Why a record has no rule to check a change against.
function Get-NoRulesReason($Record) {
    $gdd = if ($Record) { $Record['gdd'] } else { $null }
    $what = if (-not $gdd) { 'the game has no docs/GDD.md' } elseif ($gdd['draft']) { "$($gdd['path']) is still a draft" } else { "$($gdd['path']) names no pillar, won't feature, rejected idea or anything out of scope" }
    return "Nothing to check the design against: $what, and no decision is accepted. This is not a pass."
}

# The game's files that differ between a commit and a tree, with its GDD and decisions: paths below the repository, sorted.
function Get-DesignCheckFiles($Place, [string]$ProjectDir, [string]$From, [string]$Tree) {
    $changed = Get-GameChanges $ProjectDir $From $Tree
    if ($null -eq $changed) { return $null }
    $project = [System.IO.Path]::GetFullPath($ProjectDir).TrimEnd('/', '\') + [System.IO.Path]::DirectorySeparatorChar
    $files = [System.Collections.Generic.HashSet[string]]::new()
    foreach ($path in $changed) {
        # $ProjectDir may be a link, so a file in it is placed by the prefix git gave.
        $rel = if ($path.StartsWith($project)) { "$($Place.Prefix)$($path.Substring($project.Length))" } else { [System.IO.Path]::GetRelativePath($Place.Root, $path) }
        $null = $files.Add(($rel -replace '\\', '/'))
    }
    $docs = @("$($Place.Prefix)docs/GDD.md", "$($Place.Prefix)GDD.md", "$($Place.Prefix)docs/decisions") + @(if ($Place.AtRoot) { 'docs/GDD.md', 'docs/decisions' })
    $diff = Invoke-TreeGit $Place.Root (@('diff', '--no-ext-diff', '--no-renames', '--name-only', '-z', $From, $Tree, '--') + @($docs | ForEach-Object { ":(top,literal)$_" }))
    if ($diff.Code -ne 0) { return $null }
    foreach ($path in $diff.Text.Split([char]0)) { if ($path) { $null = $files.Add($path) } }
    $sorted = [string[]]@($files)
    [array]::Sort($sorted, [System.StringComparer]::Ordinal)
    return , $sorted
}

# One hash of what the files hold in a tree, the same in every clone; a deleted file counts as such.
function Get-DesignCheckHash($Place, [string]$Tree, [string[]]$Files) {
    $listed = Invoke-TreeGit $Place.Root @('ls-tree', '-r', '-z', $Tree)
    if ($listed.Code -ne 0) { return $null }
    $blobs = [System.Collections.Generic.Dictionary[string, string]]::new()
    foreach ($entry in $listed.Text.Split([char]0)) {
        $tab = $entry.IndexOf("`t")
        if ($tab -gt 0) { $blobs[$entry.Substring($tab + 1)] = $entry.Substring(0, $tab).Split(' ')[2] }
    }
    $text = @(foreach ($file in $Files) { "$file $(if ($blobs.ContainsKey($file)) { $blobs[$file] } else { 'deleted' })" }) -join "`n"
    return [System.Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes($text))).Substring(0, 32).ToLowerInvariant()
}

# What -Id names: a task (t3), or a milestone (M2: all its tasks, from where the first of them began). Null when there is none.
function Find-DesignSubject($Plan, [string]$Id) {
    $task = @($Plan.tasks | Where-Object { $_ -and $_.id -eq $Id }) | Select-Object -First 1
    if ($task) { return [ordered]@{ id = "$($task.id)"; title = "$(Get-DesignCheckField $task 'title')"; feature = (Get-DesignCheckField $task 'feature'); milestone = $false; tasks = @($task) } }
    $tasks = @($Plan.tasks | Where-Object { $_ -and (Get-DesignCheckField $_ 'milestone') -eq $Id })
    if ($Id -and $tasks.Count) { return [ordered]@{ id = "$($tasks[0].milestone)"; title = "Milestone $($tasks[0].milestone): $(@($tasks | ForEach-Object { $_.title }) -join '; ')"; feature = $null; milestone = $true; tasks = $tasks } }
    return $null
}

function Get-SubjectStart($Place, $Subject) {
    if (-not $Subject.milestone) { return Get-TaskStart $Place $Subject.tasks[0] }
    $commits = @($Subject.tasks | Where-Object { Test-DesignCommit $Place "$(Get-DesignCheckField $_ 'startCommit')" } | ForEach-Object { "$($_.startCommit)" } | Select-Object -Unique)
    if ($commits.Count -eq 0) { return Get-FallbackStart $Place $Subject.tasks[0] }
    $shared = (Invoke-TreeGit $Place.Root (@('merge-base', '--octopus', 'HEAD') + $commits)).Text.Trim()
    return [ordered]@{ commit = $(if ($shared) { $shared } else { $commits[0] }); source = 'milestone' }
}

# What the subagent judges, or `problem`, why there is nothing to judge: the rules of the record as it was before the work began
# (else a reworded pillar would be kept), the ones added since, what the work did to the record, and what it changed.
function Get-DesignBrief($Info, $Subject, [string]$Tree = '') {
    $brief = [ordered]@{ id = $Subject.id; title = $Subject.title; feature = $Subject.feature; problem = $null; start = $null; tree = $null; root = $null
        rules = @(); recordFrom = $null; recordChanges = @(); files = @(); diff = $null; record = $null }
    if (-not (Get-TreePlace $Info.ProjectDir)) { $brief.problem = 'The design check compares commits, and this game is in no git repository (or its repository ignores it).'; return $brief }
    $place = Get-DesignPlace $Info.ProjectDir
    $brief.root = $place.Root
    $brief.start = Get-SubjectStart $place $Subject
    if (-not $brief.start) { $brief.problem = 'The repository has no commit yet, so nothing says what the work changed.'; return $brief }
    $from = $brief.start.commit
    if (-not $Tree) { $Tree = Get-WorkingTreeId $Info.ProjectDir }
    if (-not $Tree) { $brief.problem = 'git could not read the working folder.'; return $brief }
    $brief.tree = $Tree
    $before = Get-DesignRecord $place $from
    $after = Get-DesignRecord $place $Tree
    if (-not $before -or -not $after) { $brief.problem = "git could not read the design record at $from."; return $brief }
    $old = @(Get-DesignRules $before)
    $brief.recordFrom = if ($old.Count) { 'start' } else { 'now' }
    $keys = @($old | ForEach-Object { "$($_.kind) $($_.key)" })
    $new = @(Get-DesignRules $after $(if ($old.Count) { '+' } else { '' }) | Where-Object { "$($_.kind) $($_.key)" -notin $keys })
    $show = { param($Rule, [string]$At, [bool]$Added) [ordered]@{ id = $Rule.id; kind = $Rule.kind; text = $Rule.text; source = "${At}:$($Rule.file)"; line = $Rule.line; addedSince = $Added } }
    $brief.rules = @(@($old | ForEach-Object { & $show $_ $from $false }) + @($new | ForEach-Object { & $show $_ $Tree ($old.Count -gt 0) }))
    if ($brief.rules.Count -eq 0) { $brief.problem = Get-NoRulesReason $after; return $brief }
    $brief.recordChanges = @(Compare-DesignRecord $before $after $Info.ProjectDir | ForEach-Object { Format-DesignChange $_ })
    $files = Get-DesignCheckFiles $place $Info.ProjectDir $from $Tree
    if ($null -eq $files) { $brief.problem = "git could not compare the game with $from."; return $brief }
    $brief.files = $files
    if ($files.Count -eq 0) { $brief.problem = "No game file changed since $($from.Substring(0, 7)), where this work seems to have begun, so there is no change to judge."; return $brief }
    $brief.diff = "git -C '$($place.Root)' diff $from $Tree -- '<file>'"
    $brief.record = "plan -Do check -Id $($Subject.id) -Checked $Tree -Verdict '<KEPT, BROKEN or NOT RUN: summary>'"
    return $brief
}

$script:DesignVerdict = '^(?<v>KEPT|BROKEN|NOT RUN)\b[\s:.,-]*(?<s>.*)$'

# plan -Do check -Id t3: the brief, as JSON. With -Verdict (and -Checked, the brief's tree): keeps the answer in the plan.
function Invoke-DesignCheck($Info, [string]$Path, [string]$Id, [string]$Tree, [string]$Verdict) {
    if (-not $Id) { Stop-GodotCi 'plan -Do check needs -Id <task id, or a milestone such as M2>' 'invalid-arguments' }
    if ($Tree -and -not $Verdict) { Stop-GodotCi 'plan -Do check -Checked goes with -Verdict' 'invalid-arguments' }
    $plan = Read-Plan $Path
    $subject = Find-DesignSubject $plan $Id
    if (-not $subject) { Stop-GodotCi "No task or milestone '$Id' in $Path" 'unknown-task' }
    if (-not $Verdict) {
        $brief = Get-DesignBrief $Info $subject
        Set-JsonField designCheck $brief
        if ($brief.problem) { Write-Console $brief.problem; return }
        Write-Console "$($brief.id) $($brief.title): $($brief.files.Count) file(s) changed since $($brief.start.commit) ($($brief.start.source))"
        foreach ($rule in $brief.rules) { Write-Console "  $($rule.id) $($rule.kind): $($rule.text) ($($rule.source) line $($rule.line))" }
        foreach ($change in $brief.recordChanges) { Write-Console "  record changed: $change" }
        foreach ($file in $brief.files) { Write-Console "  $file" }
        Write-Console "Each file: $($brief.diff)"
        Write-Console "Then: $(Format-KitCommand $brief.record)"
        return
    }
    $text = ($Verdict -replace '\s+', ' ').Trim()
    if ($text -cnotmatch $script:DesignVerdict -or -not $Matches.s) { Stop-GodotCi "-Verdict of plan -Do check is KEPT, BROKEN or NOT RUN, then a summary; got '$text'" 'invalid-arguments' }
    $word = $Matches.v; $summary = $Matches.s
    # Refused, not cut: the end of a cut summary may be the finding that matters.
    if ($summary.Length -gt $script:DesignCheckSummaryLimit) { Stop-GodotCi "The summary has $($summary.Length) characters; $($script:DesignCheckSummaryLimit) at most" 'invalid-arguments' }
    if ($word -eq 'BROKEN' -and $summary -notmatch '[^\s:]+\.\w+:\d+') { Stop-GodotCi 'A BROKEN verdict names the rule and where it is broken as file:line' 'invalid-arguments' }
    $check = [pscustomobject]@{ verdict = $word; summary = $summary; checkedAt = [datetime]::UtcNow.ToString('o') }
    if ($word -ne 'NOT RUN') {
        $place = Get-TreePlace $Info.ProjectDir
        if (-not $Tree -or -not $place -or (Invoke-TreeGit $place.Root @('rev-parse', '-q', '--verify', "$Tree^{tree}")).Code -ne 0) {
            Stop-GodotCi "$word needs -Checked <tree>, the ``tree`` that plan -Do check -Id $Id gave" 'invalid-arguments'
        }
        $brief = Get-DesignBrief $Info $subject $Tree
        if ($brief.problem) { Stop-GodotCi "$word cannot be recorded for ${Id}: $($brief.problem)" 'invalid-arguments' }
        $check | Add-Member -NotePropertyName start -NotePropertyValue $brief.start.commit
        $check | Add-Member -NotePropertyName hash -NotePropertyValue (Get-DesignCheckHash $place $Tree $brief.files)
        if ($brief.files.Count -le $script:DesignCheckFileLimit) { $check | Add-Member -NotePropertyName files -NotePropertyValue $brief.files }
    }
    if ($subject.milestone) {
        if (-not (Get-DesignCheckField $plan 'milestoneChecks')) { $plan | Add-Member -NotePropertyName milestoneChecks -NotePropertyValue ([pscustomobject]@{}) -Force }
        # Read once, when the milestone is built: later work changes its files as a matter of course, so they are not kept.
        foreach ($name in 'files', 'hash') { $check.PSObject.Properties.Remove($name) }
        $plan.milestoneChecks | Add-Member -NotePropertyName $subject.id -NotePropertyValue $check -Force
    } else { $subject.tasks[0] | Add-Member -NotePropertyName designCheck -NotePropertyValue $check -Force }
    Save-Plan $plan $Path
    Set-JsonField designCheck ([ordered]@{ id = $subject.id; verdict = $word; summary = $summary })
    Write-CiLog "Design check of $($subject.id): $word"
}

# Where a task's check stands: none, stale (the files it judged changed since, or the work was taken up again), kept, broken or
# not-run.
function Get-DesignCheckState($Place, [string]$ProjectDir, $Task) {
    $check = Get-DesignCheckField $Task 'designCheck'
    $verdict = "$(Get-DesignCheckField $check 'verdict')"
    if ($verdict -eq 'NOT RUN') { return 'not-run' }
    if ($verdict -notin 'KEPT', 'BROKEN') { return 'none' }
    if (Get-DesignCheckField $check 'reopened') { return 'stale' }
    $tree = Get-WorkingTreeId $ProjectDir
    $files = Get-DesignCheckField $check 'files'
    if ($null -eq $files) { $files = Get-DesignCheckFiles $Place $ProjectDir "$(Get-DesignCheckField $check 'start')" $tree }
    if (-not $tree -or $null -eq $files -or (Get-DesignCheckHash $Place $tree @($files)) -cne "$(Get-DesignCheckField $check 'hash')") { return 'stale' }
    return $verdict.ToLowerInvariant()
}

# The design checks that status lists: the tasks in verify (or $Ids) and the milestones whose tasks are all built, each with its
# state, and the warnings for them. rules is how many the record has now. $null when there is nothing to list, or no git.
function Get-DesignCheckReport($Plan, $Info, [string[]]$Ids = @()) {
    $tasks = @($Plan.tasks | Where-Object { $_ -and $(if ($Ids.Count) { $_.id -in $Ids } else { $_.column -eq 'verify' }) })
    $kept = Get-DesignCheckField $Plan 'milestoneChecks'
    # A milestone is due once it is built; one built before the kit recorded where tasks begin is left alone.
    $milestones = @($Plan.tasks | Where-Object { $_ -and (Get-DesignCheckField $_ 'milestone') } | Group-Object milestone | Where-Object {
        @($_.Group | Where-Object { $_.column -notin 'verify', 'done' }).Count -eq 0 -and @($_.Group | Where-Object { Get-DesignCheckField $_ 'startCommit' }).Count -and
        (-not $Ids.Count -or @($_.Group | Where-Object { $_.id -in $Ids }).Count) } | ForEach-Object {
            $check = Get-DesignCheckField $kept $_.Name
            [ordered]@{ id = $_.Name; state = $(if ($check) { "$($check.verdict)".ToLowerInvariant() -replace ' ', '-' } else { 'none' }); summary = (Get-DesignCheckField $check 'summary'); checkedAt = (Get-DesignCheckField $check 'checkedAt') } })
    if ($tasks.Count + $milestones.Count -eq 0 -or -not (Get-TreePlace $Info.ProjectDir)) { return $null }
    $place = Get-DesignPlace $Info.ProjectDir
    $record = Get-DesignRecord $place
    $rules = @(Get-DesignRules $record).Count
    $listed = @(foreach ($task in $tasks) {
        $check = Get-DesignCheckField $task 'designCheck'
        [ordered]@{ id = "$($task.id)"; state = (Get-DesignCheckState $place $Info.ProjectDir $task); summary = (Get-DesignCheckField $check 'summary'); checkedAt = (Get-DesignCheckField $check 'checkedAt') }
    })
    $due = @(@($listed) + @($milestones) | Where-Object { $_.state -eq 'none' } | ForEach-Object id)
    # A record that is gone now may have been there when the work began.
    if ($due.Count -and -not $rules) {
        foreach ($id in $due) { $start = Get-SubjectStart $place (Find-DesignSubject $Plan $id); if ($start) { $rules = @(Get-DesignRules (Get-DesignRecord $place $start.commit)).Count }; if ($rules) { break } }
    }
    $how = { param([string[]]$Which) "give the godot-design-reviewer subagent the id alone ($($Which -join ', '))" }
    $warnings = @(
        if ($due.Count -and -not $rules) { "Design check of $($due -join ', '): $(Get-NoRulesReason $record)" }
        elseif ($due.Count) { "No design check yet for $($due -join ', '): $(& $how $due)" }
        $stale = @($listed | Where-Object { $_.state -eq 'stale' } | ForEach-Object id)
        if ($stale.Count) { "Changed after the design check: $($stale -join ', '). Check again: $(& $how $stale)" }
        foreach ($entry in @($listed | Where-Object { $_.state -eq 'broken' })) { "The design check of $($entry.id) found a broken rule, and the owner decides whether the work or the design changes: $($entry.summary)" }
        foreach ($entry in @(@($listed) + @($milestones) | Where-Object { $_.state -eq 'not-run' })) { "The design check of $($entry.id) could not be run: $($entry.summary)" }
    )
    return [ordered]@{ rules = $rules; tasks = $listed; milestones = $milestones; warnings = $warnings }
}
