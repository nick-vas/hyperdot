# The design check (#626): a fresh subagent (agents/godot-design-reviewer.md) judges what a finished task changed against the
# game's design record, for what no rule can find: a rejected idea under a new name, a feature that works against a pillar.
# This file is the part without a model: where a task began, the record as it was then, what changed since, where the answer
# is kept (on the task in plan.json, so a fresh clone has it), and which tasks still need one. Nothing here blocks.
#
# The subagent gets a task id and nothing else: `plan -Do check -Id t3` gives it the rest, so the conversation that wrote the
# change cannot frame it. Needs DesignGate.ps1 (the record), WorkingTree.ps1 (git) and Plan.ps1.

# A change of more files than this is listed by folder where it is deepest.
$script:DesignCheckFileLimit = 200
$script:DesignCheckSummaryLimit = 2000

function Get-DesignCheckField($Object, [string]$Name) {
    if ($null -eq $Object -or -not $Object.PSObject.Properties[$Name]) { return $null }
    return $Object.$Name
}

function Test-DesignCommit($Place, [string]$Commit) {
    return $Commit -and (Invoke-TreeGit $Place.Root @('rev-parse', '-q', '--verify', "$Commit^{commit}")).Code -eq 0
}

# Where this branch left the default branch; '' on the default branch itself, or when the two did not part. Not Get-DesignBase,
# which may answer with the branch's own copy on the server: work that is there already is still the task's.
function Get-BranchStart($Place, [string]$Head) {
    $branch = (Invoke-TreeGit $Place.Root @('symbolic-ref', '-q', '--short', 'HEAD')).Text.Trim()
    $default = (Invoke-TreeGit $Place.Root @('symbolic-ref', '-q', 'refs/remotes/origin/HEAD')).Text.Trim()
    foreach ($ref in @($default, 'refs/remotes/origin/main', 'refs/remotes/origin/master', 'refs/heads/main', 'refs/heads/master') | Where-Object { $_ }) {
        if (-not (Test-DesignCommit $Place $ref)) { continue }
        if ($branch -ceq ($ref -replace '^refs/(heads|remotes/origin)/', '')) { return '' }
        $base = (Invoke-TreeGit $Place.Root @('merge-base', 'HEAD', $ref)).Text.Trim()
        return $(if ($base -ne $Head) { $base } else { '' })
    }
    return ''
}

# Where a task without a recorded start began, as well as git can say: where the branch left the default branch, else the last
# commit before the task was added to the plan, else the first commit. Source head: nobody can say. $null without a commit.
function Get-FallbackStart($Place, $Task) {
    $head = (Invoke-TreeGit $Place.Root @('rev-parse', '-q', '--verify', 'HEAD')).Text.Trim()
    if (-not $head) { return $null }
    $base = Get-BranchStart $Place $head
    if ($base) { return [ordered]@{ commit = $base; source = 'branch' } }
    $time = $null
    $added = Get-DesignCheckField $Task 'addedAt'
    if ($added) { try { $time = ([datetime]$added).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ', [cultureinfo]::InvariantCulture) } catch { Write-Verbose "addedAt is no date: $added" } }
    if (-not $time) { return [ordered]@{ commit = $head; source = 'head' } }
    $before = (Invoke-TreeGit $Place.Root @('rev-list', '-n', '1', "--before=$time", 'HEAD')).Text.Trim()
    if (-not $before) { $before = @((Invoke-TreeGit $Place.Root @('rev-list', '--max-parents=0', 'HEAD')).Text -split "`n" | Where-Object { $_ })[-1].Trim() }
    return [ordered]@{ commit = $before; source = 'added' }
}

# Where a task began: the commit its start was recorded at, else the fallback. Source shallow: the commit was recorded, but this
# clone lacks the history to find it, and the oldest commit it has says nothing. A commit that left this branch's history (a
# rebase, a squash merge) stands for where the two parted.
function Get-TaskStart($Place, $Task) {
    $commit = "$(Get-DesignCheckField $Task 'startCommit')"
    if (-not (Test-DesignCommit $Place $commit)) {
        $start = Get-FallbackStart $Place $Task
        if ($start -and $commit -and (Invoke-TreeGit $Place.Root @('rev-parse', '--is-shallow-repository')).Text.Trim() -eq 'true') { $start.source = 'shallow' }
        return $start
    }
    $shared = (Invoke-TreeGit $Place.Root @('merge-base', $commit, 'HEAD')).Text.Trim()
    return [ordered]@{ commit = $(if ($shared) { $shared } else { $commit }); source = "$(Get-DesignCheckField $Task 'startSource')" }
}

# Called whenever a task's column was set ($From is the one before, '' for a new task): records where the work began when it
# reaches doing, or verify without having been there. Work taken up again keeps its start, and its check no longer counts; a
# task that leaves done begins anew. A plan outside git records nothing.
function Update-PlanTaskStart($Task, [string]$From, $Info) {
    $to = "$($Task.column)"
    if ($to -eq $From) { return }
    # How often the work was taken up again: a milestone's check covers the tasks as they were.
    if (($From -eq 'done' -and $to -ne 'verify') -or ($to -eq 'doing' -and (Get-DesignCheckField $Task 'startCommit'))) {
        $Task | Add-Member -NotePropertyName reworks -NotePropertyValue (1 + [int](Get-DesignCheckField $Task 'reworks')) -Force
    }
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

# Whether $Text names a rule by its id: P1, not P12 and not +P1.
function Test-RuleNamed([string]$Text, [string]$Id) { return $Text -cmatch "(?<![\w+])$([regex]::Escape($Id))(?![\w-])" }

# Why a record has no rule to check a change against. No apostrophe in it: an agent may quote it in a shell.
function Get-NoRulesReason($Record) {
    $gdd = if ($Record) { $Record['gdd'] } else { $null }
    $what = if (-not $gdd) { 'the game has no docs/GDD.md' } elseif ($gdd['draft']) { "$($gdd['path']) is still a draft" } else { "$($gdd['path']) names no pillar, no rejected idea or feature and nothing out of scope" }
    return "Nothing to check the design against: $what, and no decision is accepted. This is not a pass."
}

# Not the game: the kit's output, the plan, hidden files, Godot's own side files, and notes (docs/, but for the design record,
# and Markdown beside project.godot). Paths below the project.
$script:DesignCheckSkip = '^(plan|test-results|bench-results|audio-results|soak-results|screenshots|build|docs)/|(^|/)\.|\.(uid|import)$|^[^/]+\.md$'

# Whether a file (its path below the repository) is the game's: its design record, or anything below the project but the above, a
# project inside it, C# build output, and folders Godot ignores (.gdignore), of which C# code still counts, except the kit's own.
function Test-DesignCheckFile($Place, [string]$ProjectDir, [string]$Path, [hashtable]$Known) {
    $prefix = $Place.Prefix
    if ($Path -cmatch "^$([regex]::Escape($prefix))((docs/)?GDD\.md|docs/decisions/.+)$" -or ($Place.AtRoot -and $Path -cmatch '^docs/(GDD\.md|decisions/.+)$')) { return $true }
    if (-not $Path.StartsWith($prefix, [StringComparison]::Ordinal)) { return $false }
    $rel = $Path.Substring($prefix.Length)
    if ($rel -match $script:DesignCheckSkip -or -not (Test-OwnFolder $rel $ProjectDir $Known)) { return $false }
    $slash = $rel.LastIndexOf('/')
    if ($slash -lt 0) { return $true }
    $folder = $rel.Substring(0, $slash)
    $key = "ignored|$folder"
    if (-not $Known.ContainsKey($key)) {
        $ignored = ''
        for ($at = $folder; $at; $at = $(if ($at.Contains('/')) { $at.Substring(0, $at.LastIndexOf('/')) } else { '' })) {
            $path = [System.IO.Path]::Join($ProjectDir, $at)
            if ([System.IO.File]::Exists([System.IO.Path]::Join($path, 'ci/godot/hyperdot.ps1')) -or [System.IO.File]::Exists([System.IO.Path]::Join($path, 'hyperdot.ps1'))) { $ignored = 'kit'; break }
            if ([System.IO.File]::Exists([System.IO.Path]::Join($path, '.gdignore'))) { $ignored = 'folder' }
        }
        $Known[$key] = $ignored
    }
    return -not $Known[$key] -or ($Known[$key] -eq 'folder' -and $rel -match '\.cs$')
}

# The game's files that differ between a commit and a tree, assets and add-ons too, with its GDD and decisions: paths below the
# repository, sorted. Over the limit, the deepest are given as their folder ("art/trees/").
function Get-DesignCheckFiles($Place, [string]$ProjectDir, [string]$From, [string]$Tree) {
    $changed = Get-GameChanges $ProjectDir $From $Tree
    $diff = Invoke-TreeGit $Place.Root @('diff', '--no-ext-diff', '--no-renames', '--name-only', '-z', $From, $Tree, '--')
    if ($null -eq $changed -or $diff.Code -ne 0) { return $null }
    $files = [System.Collections.Generic.HashSet[string]]::new()
    $known = @{}
    foreach ($path in $diff.Text.Split([char]0)) { if ($path -and (Test-DesignCheckFile $Place $ProjectDir $path $known)) { $null = $files.Add($path) } }
    # C# code its solution has beside the project. $ProjectDir may be a link, so what is below it was taken from git above.
    $project = [System.IO.Path]::GetFullPath($ProjectDir).TrimEnd('/', '\') + [System.IO.Path]::DirectorySeparatorChar
    foreach ($path in $changed) { if (-not $path.StartsWith($project)) { $null = $files.Add(([System.IO.Path]::GetRelativePath($Place.Root, $path) -replace '\\', '/')) } }
    while ($files.Count -gt $script:DesignCheckFileLimit) {
        $depth = (@(foreach ($path in $files) { $path.TrimEnd('/').Split('/').Count }) | Measure-Object -Maximum).Maximum
        if ($depth -lt 2) { break }
        $next = [System.Collections.Generic.HashSet[string]]::new()
        foreach ($path in $files) {
            $bare = $path.TrimEnd('/')
            $null = $next.Add($(if ($bare.Split('/').Count -eq $depth) { $bare.Substring(0, $bare.LastIndexOf('/') + 1) } else { $path }))
        }
        $files = $next
    }
    $folders = @($files | Where-Object { $_.EndsWith('/') })
    # What a listed folder holds is in it already.
    $sorted = [string[]]@(foreach ($path in $files) { if (@($folders | Where-Object { $path -cne $_ -and $path.StartsWith($_, [StringComparison]::Ordinal) }).Count -eq 0) { $path } })
    [array]::Sort($sorted, [System.StringComparer]::Ordinal)
    return , $sorted
}

# One hash of what the files and folders hold in a tree, the same in every clone; a deleted one counts as such. Of a folder, only the
# game's files: not the .import files Godot writes beside the pictures.
function Get-DesignCheckHash($Place, [string]$ProjectDir, [string]$Tree, [string[]]$Files) {
    $listed = Invoke-TreeGit $Place.Root @('ls-tree', '-r', '-z', $Tree)
    if ($listed.Code -ne 0) { return $null }
    $held = [System.Collections.Generic.Dictionary[string, object]]::new()
    foreach ($file in $Files) { $held[$file] = [System.Collections.Generic.List[string]]::new() }
    $folders = @($Files | Where-Object { $_.EndsWith('/') })
    $known = @{}
    foreach ($entry in $listed.Text.Split([char]0)) {
        $tab = $entry.IndexOf("`t")
        if ($tab -le 0) { continue }
        $path = $entry.Substring($tab + 1)
        $id = $entry.Substring(0, $tab).Split(' ')[2]
        if ($held.ContainsKey($path)) { $held[$path].Add($id) }
        foreach ($folder in $folders) {
            if (-not $path.StartsWith($folder, [StringComparison]::Ordinal)) { continue }
            $beside = $Place.Prefix -and -not $path.StartsWith($Place.Prefix, [StringComparison]::Ordinal) -and $path -match $script:CodeFilePattern
            if ($beside -or (Test-DesignCheckFile $Place $ProjectDir $path $known)) { $held[$folder].Add("$path $id") }
        }
    }
    $text = @(foreach ($file in $Files) { "$file $(if ($held[$file].Count) { $held[$file] -join "`n" } else { 'deleted' })" }) -join "`n"
    return [System.Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes($text))).Substring(0, 32).ToLowerInvariant()
}

# What -Id names: a task (t3), or a milestone (M2: all its tasks, from where the first of them began). Null when there is none.
function Find-DesignSubject($Plan, [string]$Id) {
    $task = @($Plan.tasks | Where-Object { $_ -and $_.id -eq $Id }) | Select-Object -First 1
    if ($task) { return [ordered]@{ id = "$($task.id)"; title = "$(Get-DesignCheckField $task 'title')"; feature = (Get-DesignCheckField $task 'feature'); milestone = $false; tasks = @($task) } }
    $tasks = @($Plan.tasks | Where-Object { $_ -and (Get-DesignCheckField $_ 'milestone') -eq $Id })
    if ($Id -and $tasks.Count) { return [ordered]@{ id = "$($tasks[0].milestone)"; title = "Milestone $($tasks[0].milestone): $(@($tasks | ForEach-Object { Get-DesignCheckField $_ 'title' }) -join '; ')"; feature = $null; milestone = $true; tasks = $tasks } }
    return $null
}

# Where the subject's work began, and the tasks nobody can say it of (unknown), git could only guess it of (guessed), or this shallow
# clone does not show it of (shallow). A milestone begins with the first of its tasks: one
# without a start of its own counts with its fallback, or its work would be left out without a word.
function Get-SubjectStart($Place, $Subject) {
    $starts = @(foreach ($task in $Subject.tasks) { $start = Get-TaskStart $Place $task; if ($start) { [ordered]@{ id = "$($task.id)"; commit = $start.commit; source = $start.source } } })
    if ($starts.Count -eq 0) { return $null }
    $commits = @($starts | ForEach-Object commit | Select-Object -Unique)
    $shared = if ($commits.Count -gt 1) { (Invoke-TreeGit $Place.Root (@('merge-base', '--octopus') + $commits)).Text.Trim() } else { '' }
    return [ordered]@{ commit = $(if ($shared) { $shared } else { $commits[0] }); source = $(if ($Subject.milestone) { 'milestone' } else { $starts[0].source })
        unknown = @($starts | Where-Object { $_.source -eq 'head' } | ForEach-Object id)
        guessed = @($starts | Where-Object { $_.source -notin 'doing', 'branch', 'shallow' } | ForEach-Object id)
        shallow = @($starts | Where-Object { $_.source -eq 'shallow' } | ForEach-Object id) }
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
    if ($brief.start.shallow.Count) { $brief.problem = "This shallow clone lacks the commit where $($brief.start.shallow -join ', ') began. Get the history first: git fetch --unshallow"; return $brief }
    $from = $brief.start.commit
    if (-not $Tree) { $Tree = Get-WorkingTreeId $Info.ProjectDir }
    if (-not $Tree) { $brief.problem = 'git could not read the working folder.'; return $brief }
    $brief.tree = $Tree
    $before = Get-DesignRecord $place $from
    $after = Get-DesignRecord $place $Tree
    if (-not $before -or -not $after) { $brief.problem = "git could not read the design record at $from."; return $brief }
    $name = { param($Rule) "$($Rule.kind) $($Rule.key)" }
    $old = @(Get-DesignRules $before)
    $brief.recordFrom = if ($old.Count) { 'start' } else { 'now' }
    $keys = @($old | ForEach-Object { & $name $_ })
    $now = @(Get-DesignRules $after $(if ($old.Count) { '+' } else { '' }))
    $show = { param($Rule, [string]$At, [bool]$Added) [ordered]@{ id = $Rule.id; kind = $Rule.kind; text = $Rule.text; source = "${At}:$($Rule.file)"; line = $Rule.line; addedSince = $Added } }
    $brief.rules = @(@($old | ForEach-Object { & $show $_ $from $false }) + @($now | Where-Object { (& $name $_) -notin $keys } | ForEach-Object { & $show $_ $Tree ($old.Count -gt 0) }))
    if ($brief.rules.Count -eq 0) { $brief.problem = Get-NoRulesReason $after; return $brief }
    # What is out of scope is no part of the design gate's comparison.
    $left = @($now | ForEach-Object { & $name $_ })
    $brief.recordChanges = @(
        Compare-DesignRecord $before $after $Info.ProjectDir | ForEach-Object { Format-DesignChange $_ }
        $old | Where-Object { $_.kind -eq 'out-of-scope' -and (& $name $_) -notin $left } | ForEach-Object { "$($_.file):$($_.line) (before the change): out of scope entry changed or removed: ""$($_.text)""" }
    )
    $files = Get-DesignCheckFiles $place $Info.ProjectDir $from $Tree
    if ($null -eq $files) { $brief.problem = "git could not compare the game with $from."; return $brief }
    $brief.files = $files
    if ($files.Count -eq 0) { $brief.problem = "No game file changed since $($from.Substring(0, 7)), where this work seems to have begun, so there is no change to judge."; return $brief }
    $brief.diff = "git -C '$($place.Root -replace "'", "'\''")' diff $from $Tree -- '<file>'"
    $brief.record = "plan -Do check -Id $($Subject.id) -Checked $Tree -Verdict '<KEPT, BROKEN or NOT RUN: summary>'"
    return $brief
}

$script:DesignVerdict = '^(?<v>KEPT|BROKEN|NOT RUN)\b[\s:.,-]*(?<s>.*)$'

# The tasks a milestone's check covers, each with how often it was reworked: one added or taken up again since is not among them.
function Get-MilestoneTasks([object[]]$Tasks) { return @($Tasks | ForEach-Object { "$($_.id)@$([int](Get-DesignCheckField $_ 'reworks'))" }) }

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
    $kept = Get-DesignCheckField $plan 'milestoneChecks'
    $earlier = "$(Get-DesignCheckField $(if ($subject.milestone) { Get-DesignCheckField $kept $subject.id } else { Get-DesignCheckField $subject.tasks[0] 'designCheck' }) 'verdict')"
    if ($word -eq 'NOT RUN' -and $earlier -in 'KEPT', 'BROKEN') {
        # What was found stands until a check that ran says otherwise.
        Set-JsonField designCheck ([ordered]@{ id = $subject.id; verdict = $word; summary = $summary; stands = $earlier })
        Write-CiLog "The design check of $($subject.id) was not run; its earlier answer stands: $earlier"
        return
    }
    $check = [pscustomobject]@{ verdict = $word; summary = $summary; checkedAt = [datetime]::UtcNow.ToString('o') }
    if ($word -ne 'NOT RUN') {
        $place = if (Get-TreePlace $Info.ProjectDir) { Get-DesignPlace $Info.ProjectDir } else { $null }
        if (-not $Tree -or -not $place -or (Invoke-TreeGit $place.Root @('rev-parse', '-q', '--verify', "$Tree^{tree}")).Code -ne 0) {
            Stop-GodotCi "$word needs -Checked <tree>, the ``tree`` that plan -Do check -Id $Id gave" 'invalid-arguments'
        }
        $brief = Get-DesignBrief $Info $subject $Tree
        if ($brief.problem) { Stop-GodotCi "$word cannot be recorded for ${Id}: $($brief.problem)" 'invalid-arguments' }
        if ($word -eq 'BROKEN' -and @($brief.rules | Where-Object { Test-RuleNamed $summary $_.id }).Count -eq 0) {
            Stop-GodotCi "A BROKEN verdict names the rule by its id: $(@($brief.rules | ForEach-Object id) -join ', ')" 'invalid-arguments'
        }
        # Later work changes a milestone's files as a matter of course, so only which tasks it had is kept.
        if ($subject.milestone) { $check | Add-Member -NotePropertyName tasks -NotePropertyValue @(Get-MilestoneTasks $subject.tasks) }
        else {
            $check | Add-Member -NotePropertyName hash -NotePropertyValue (Get-DesignCheckHash $place $Info.ProjectDir $Tree $brief.files)
            $check | Add-Member -NotePropertyName files -NotePropertyValue $brief.files
        }
    }
    if ($subject.milestone) {
        if (-not $kept) { $plan | Add-Member -NotePropertyName milestoneChecks -NotePropertyValue ([pscustomobject]@{}) -Force }
        $plan.milestoneChecks | Add-Member -NotePropertyName $subject.id -NotePropertyValue $check -Force
    } else { $subject.tasks[0] | Add-Member -NotePropertyName designCheck -NotePropertyValue $check -Force }
    Save-Plan $plan $Path
    Set-JsonField designCheck ([ordered]@{ id = $subject.id; verdict = $word; summary = $summary })
    Write-CiLog "Design check of $($subject.id): $word"
}

# Whether the subject changed no game file since it began, so that there is nothing to judge (any more).
function Test-NoChange($Place, [string]$ProjectDir, $Start) {
    $tree = Get-WorkingTreeId $ProjectDir
    if (-not $Start -or -not $tree -or $Start.shallow.Count) { return $false }
    $files = Get-DesignCheckFiles $Place $ProjectDir $Start.commit $tree
    return $null -ne $files -and $files.Count -eq 0
}

# Where the check of a task or milestone stands: none, no-change (nothing to judge), stale (a task: the files it judged changed since,
# or the work was taken up again; a milestone: a task was added or taken up again), kept, broken or not-run.
# $Start is where it began (Get-SubjectStart).
function Get-DesignCheckState($Place, [string]$ProjectDir, $Subject, $Check, $Start) {
    $verdict = "$(Get-DesignCheckField $Check 'verdict')"
    if ($verdict -eq 'NOT RUN') { return 'not-run' }
    $state = 'none'
    if ($verdict -in 'KEPT', 'BROKEN') {
        $same = if ($Subject.milestone) {
            $covered = @(Get-DesignCheckField $Check 'tasks')
            @(Get-MilestoneTasks $Subject.tasks | Where-Object { $_ -notin $covered }).Count -eq 0
        } else {
            $files = Get-DesignCheckField $Check 'files'
            $tree = Get-WorkingTreeId $ProjectDir
            -not (Get-DesignCheckField $Check 'reopened') -and $tree -and $null -ne $files -and (Get-DesignCheckHash $Place $ProjectDir $tree @($files)) -ceq "$(Get-DesignCheckField $Check 'hash')"
        }
        if ($same) { return $verdict.ToLowerInvariant() }
        $state = 'stale'
        # From a guessed start, no change is no proof that what was found is mended.
        if ($Start -and $Start.guessed.Count) { return $state }
    }
    return $(if (Test-NoChange $Place $ProjectDir $Start) { 'no-change' } else { $state })
}

# The design checks that status lists: the tasks in verify (or $Ids, those just moved) and the milestones whose tasks are all
# built, each with its state, and the warnings for them. rules is how many the record has now. $null when there is nothing to
# list, or no git.
function Get-DesignCheckReport($Plan, $Info, [string[]]$Ids = @()) {
    $tasks = @($Plan.tasks | Where-Object { $_ -and $(if ($Ids.Count) { $_.id -in $Ids } else { $_.column -eq 'verify' }) })
    # A milestone is due once it is built; one built before the kit recorded where tasks begin is left alone.
    $built = @($Plan.tasks | Where-Object { $_ -and (Get-DesignCheckField $_ 'milestone') } | Group-Object milestone | Where-Object {
        @($_.Group | Where-Object { $_.column -notin 'verify', 'done' }).Count -eq 0 -and @($_.Group | Where-Object { Get-DesignCheckField $_ 'startCommit' }).Count -and
        (-not $Ids.Count -or @($_.Group | Where-Object { $_.id -in $Ids }).Count) })
    if ($tasks.Count + $built.Count -eq 0 -or -not (Get-TreePlace $Info.ProjectDir)) { return $null }
    $place = Get-DesignPlace $Info.ProjectDir
    $entry = { param([string]$Id, [string]$State, $Check) [ordered]@{ id = $Id; state = $State; verdict = (Get-DesignCheckField $Check 'verdict'); summary = (Get-DesignCheckField $Check 'summary'); checkedAt = (Get-DesignCheckField $Check 'checkedAt') } }
    $starts = @{}
    $listed = @(foreach ($task in $tasks) {
        $subject = Find-DesignSubject $Plan "$($task.id)"
        $check = Get-DesignCheckField $task 'designCheck'
        $starts[$subject.id] = Get-SubjectStart $place $subject
        & $entry $subject.id (Get-DesignCheckState $place $Info.ProjectDir $subject $check $starts[$subject.id]) $check
    })
    $milestones = @(foreach ($group in $built) {
        $check = Get-DesignCheckField (Get-DesignCheckField $Plan 'milestoneChecks') $group.Name
        $subject = Find-DesignSubject $Plan $group.Name
        $starts[$group.Name] = Get-SubjectStart $place $subject
        & $entry $group.Name (Get-DesignCheckState $place $Info.ProjectDir $subject $check $starts[$group.Name]) $check
    })
    $all = @($listed + $milestones)
    $due = @($all | Where-Object { $_.state -eq 'none' } | ForEach-Object id)
    $notRun = @($all | Where-Object { $_.state -eq 'not-run' })
    $record = Get-DesignRecord $place
    $rules = @(Get-DesignRules $record).Count
    # A record that is gone now may have been there when the work began.
    $some = $rules
    if (-not $some) {
        foreach ($id in $due) {
            $start = $starts[$id]
            if ($start) { $some = @(Get-DesignRules (Get-DesignRecord $place $start.commit)).Count }
            if ($some) { break }
        }
    }
    $how = { param([string[]]$Which) "give the godot-design-reviewer subagent the id alone ($($Which -join ', '))" }
    $stale = @($all | Where-Object { $_.state -eq 'stale' } | ForEach-Object id)
    # Straight to verify on main, or by hand: the start is a guess, so "no change" is not known to be true.
    $guessed = @($all | Where-Object { $starts[$_.id] -and $starts[$_.id].guessed.Count } | ForEach-Object id)
    # Of a milestone only as it is moved: nothing could end the warning later.
    $unsure = @($(if ($Ids.Count) { $all } else { $listed }) | Where-Object { $_.state -eq 'no-change' -and $_.id -in $guessed } | ForEach-Object id)
    $cut = @($all | Where-Object { $_.state -in 'none', 'stale' -and $starts[$_.id] -and $starts[$_.id].shallow.Count } | ForEach-Object id)
    $warnings = @(
        if ($cut.Count) { "This shallow clone lacks the commit where $($cut -join ', ') began, so whether the design check is due, and of what, cannot be told here: git fetch --unshallow, then ask again" }
        if ($unsure.Count) { "No change found to check against the design for $($unsure -join ', '), but where the work began is a guess (it never was in doing, or its commit is gone): if it changed the game before it was in the plan, nobody judged that" }
        # One line for the game, not one for each task.
        if (-not $some -and $due.Count + $notRun.Count) { "Design check of $(@($due + @($notRun | ForEach-Object id)) -join ', '): $(Get-NoRulesReason $record)" }
        elseif ($due.Count) { "No design check yet for $($due -join ', '): $(& $how $due)" }
        if ($stale.Count) { "Worked on again since the design check: $($stale -join ', '). Check again: $(& $how $stale)" }
        foreach ($one in $listed) {
            if ($one.state -eq 'broken') { "The design check of $($one.id) found a broken rule, and the owner decides whether the work or the design changes: $($one.summary)" }
            elseif ($one.state -eq 'stale' -and $one.verdict -eq 'BROKEN') { "The last design check of $($one.id) found a broken rule, and no check since says it is mended: $($one.summary)" }
            elseif ($one.state -eq 'no-change' -and $Ids.Count -and $one.id -notin $guessed) { "$($one.id) changed no game file since its work began, so there is no design check to make. If it did change some, it was moved to doing too late" }
        }
        if ($some) { foreach ($one in $notRun) { "The design check of $($one.id) could not be run: $($one.summary)" } }
    )
    return [ordered]@{ rules = $rules; tasks = $listed; milestones = $milestones; warnings = $warnings }
}

# After tasks reached verify or done: a command cannot start a subagent, so it says that a design check is due. Never holds a move back.
function Write-DesignCheckDue($Plan, $Info, [string[]]$Ids) {
    $check = Get-DesignCheckReport $Plan $Info $Ids
    Set-JsonField designCheck $check
    if ($check) { foreach ($warning in $check.warnings) { Write-CiLog "WARN: $warning" } }
}
