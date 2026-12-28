# The design gate (#625): what a change did to the game's own design record, by rule and without a model. The record is the
# GDD's pillars, rejected ideas and "won't" features, the accepted decisions of docs/decisions/, the autoloads, and which
# "must" features have a tagged test. The Stop hook (hooks/stop-gate.ps1) shows each change to it once, and status lists the
# ones not shown yet. Needs WorkingTree.ps1 (git) and Status.ps1 (Read-Gdd, ConvertTo-Decision), nothing else of the kit.
#
# What a change is measured from is a baseline of its own, never a test run: a full `test` must pass before the turn may
# end, so the tree it tested already holds the change. The hook keeps the record it last saw in .godot/hyperdot-design.json;
# without that file the baseline is where the branch left the default branch.
#
# It cannot tell who approved a change. It makes sure that the change is put in front of the owner, no more.

$script:DesignStateVersion = 1
# At most this many commits that arrived from elsewhere are read to see whether a change came with them.
$script:DesignArrivedLimit = 12

function Get-DesignStateFile([string]$ProjectDir) { return Join-Path $ProjectDir '.godot/hyperdot-design.json' }

# A text as it is compared: without case, Markdown emphasis, extra spaces and a closing full stop.
function ConvertTo-DesignKey([string]$Text) {
    return (($Text -replace '[*_`]', '' -replace '\s+', ' ').Trim().TrimEnd('.').ToLowerInvariant())
}

# Where the design files are: Root (the repository, or the project outside one), Prefix (the project's path below it),
# InGit, and AtRoot, whether docs/ at the root counts too (not when the root is no game: it has a .gdignore).
function Get-DesignPlace([string]$ProjectDir) {
    $place = Get-TreePlace $ProjectDir
    if (-not $place) { return [pscustomobject]@{ Root = $ProjectDir; Prefix = ''; InGit = $false; AtRoot = $false; Tests = @('') } }
    # The tests of a C# game may lie beside it, below its solution's folder.
    $code = Get-CodeDir ([System.IO.Path]::GetFullPath([System.IO.Path]::Join($place.Root, $place.Prefix)).TrimEnd('/', '\')) $place.Root
    $tests = $place.Prefix
    if ($code) {
        $below = [System.IO.Path]::GetRelativePath($place.Root, $code) -replace '\\', '/'
        $tests = if ($below -eq '.') { '' } else { "$below/" }
    }
    return [pscustomobject]@{ Root = $place.Root; Prefix = $place.Prefix; InGit = $true; Tests = @($tests)
        AtRoot = $place.Prefix -and -not (Test-Path -LiteralPath (Join-Path $place.Root '.gdignore')) }
}

# The lines `git grep -z -n` printed, as Path, Line and Text. $Commit is the prefix it puts before each path.
function Read-DesignGrep([string]$Text, [string]$Commit) {
    $skip = if ($Commit) { $Commit.Length + 1 } else { 0 }
    foreach ($line in $Text.Split("`n")) {
        $parts = $line.Split([char]0, 3)
        if ($parts.Count -lt 3) { continue }
        [pscustomobject]@{ Path = $parts[0].Substring($skip); Line = [int]$parts[1]; Text = $parts[2].TrimEnd("`r") }
    }
}

# The text of the design files by their path below the root: at $Commit, or on disk without one. $null when git cannot say.
function Read-DesignFiles($Place, [string]$Commit) {
    $folders = @("$($Place.Prefix)docs/decisions") + @(if ($Place.AtRoot) { 'docs/decisions' })
    $single = @("$($Place.Prefix)docs/GDD.md", "$($Place.Prefix)GDD.md") + @(if ($Place.AtRoot) { 'docs/GDD.md' }) + @("$($Place.Prefix)project.godot")
    $files = [ordered]@{}
    if ($Commit) {
        $found = Invoke-TreeGit $Place.Root (@('grep', '--no-color', '--no-column', '-a', '-n', '-z', '-e', '', $Commit, '--') + @($single + $folders | ForEach-Object { ":(top,literal)$_" }))
        if ($found.Code -gt 1) { return $null }
        foreach ($group in @(Read-DesignGrep $found.Text $Commit | Group-Object Path)) { $files[$group.Name] = (@($group.Group | ForEach-Object Text) -join "`n").TrimStart([char]0xFEFF) }
        return $files
    }
    foreach ($rel in $single) {
        $path = Join-Path $Place.Root $rel
        if (Test-Path -LiteralPath $path -PathType Leaf) { $files[$rel] = [System.IO.File]::ReadAllText($path) }
    }
    foreach ($rel in $folders) {
        $path = Join-Path $Place.Root $rel
        if (-not (Test-Path -LiteralPath $path -PathType Container)) { continue }
        foreach ($file in Get-ChildItem -LiteralPath $path -File -Filter '*.md') { $files["$rel/$($file.Name)"] = [System.IO.File]::ReadAllText($file.FullName) }
    }
    return $files
}

# Where each feature's GDD:F<n> tags are, by feature id: the files Find-FeatureTags reads, without the stubs.
function Read-DesignTags($Place, [string]$Commit) {
    $names = '*.gd', '*.cs', '*.flow.json', 'playthrough.json'
    $lines = @(if ($Place.InGit) {
        $specs = @(foreach ($base in $Place.Tests) { foreach ($name in $names) { ":(top,glob)$($base -replace '([\[\]*?\\])', '\$1')**/$name" } })
        $where = if ($Commit) { @($Commit) } else { @() }
        $found = Invoke-TreeGit $Place.Root (@('grep', '--no-color', '--no-column', '-a', '-n', '-z') + $(if ($Commit) { @() } else { @('--untracked') }) + @('-E', '-e', 'GDD:F[0-9]+') + $where + @('--') + $specs)
        if ($found.Code -le 1) { Read-DesignGrep $found.Text $Commit }
    } else {
        foreach ($file in @(Get-GameFiles $Place.Root)) {
            if ($file -notmatch '(\.gd|\.cs|\.flow\.json|[\\/]playthrough\.json)$') { continue }
            $text = [System.IO.File]::ReadAllText($file)
            if (-not $text.Contains('GDD:F')) { continue }
            $n = 0
            foreach ($line in $text.Split("`n")) { $n++; [pscustomobject]@{ Path = [System.IO.Path]::GetRelativePath($Place.Root, $file) -replace '\\', '/'; Line = $n; Text = $line } }
        }
    })
    $tags = [ordered]@{}
    foreach ($line in $lines) {
        if ($line.Path -match '(^|/)(addons|\.godot|bin|obj)/' -or $line.Path -match '\.stub\.json$') { continue }
        foreach ($m in [regex]::Matches($line.Text, '\bGDD:(F\d+)\b')) {
            $id = $m.Groups[1].Value
            if (-not $tags.Contains($id)) { $tags[$id] = [ordered]@{ file = $line.Path; line = $line.Line } }
        }
    }
    return $tags
}

# The autoloads of a project.godot: name, what it loads (without the "*" of an enabled singleton) and the line.
function Read-DesignAutoloads([string]$Text) {
    $autoloads = [ordered]@{}
    $section = ''; $n = 0
    foreach ($line in $Text -split "`r?`n") {
        $n++
        if ($line -match '^\s*\[(?<s>[^\]]+)\]') { $section = $Matches.s }
        elseif ($section -eq 'autoload' -and $line -match '^\s*"?(?<k>[^=";]+?)"?\s*=\s*"\*?(?<v>[^"]*)"') { $autoloads[$Matches.k] = [ordered]@{ target = $Matches.v; line = $n } }
    }
    return $autoloads
}

# The design record at $Commit, or of the files on disk without one: gdd ($null without one), decisions by file name,
# autoloads by name, and the first tag of each tested feature. $null when git cannot say.
function Get-DesignRecord($Place, [string]$Commit = '') {
    $files = Read-DesignFiles $Place $Commit
    if ($null -eq $files) { return $null }
    $gdd = $null
    foreach ($rel in @("$($Place.Prefix)docs/GDD.md", "$($Place.Prefix)GDD.md") + @(if ($Place.AtRoot) { 'docs/GDD.md' })) {
        if (-not $files.Contains($rel)) { continue }
        $read = Read-Gdd $rel $files[$rel]
        $gdd = [ordered]@{
            path = $rel; draft = [bool]$read.draft
            pillars = @($read.pillars | ForEach-Object { [ordered]@{ key = ConvertTo-DesignKey $_.text; text = $_.text; line = $_.line } })
            rejected = @($read.rejectedLines | ForEach-Object { [ordered]@{ key = ConvertTo-DesignKey "$($_.idea): $($_.words)"; text = "$($_.idea): $($_.words)"; line = $_.line } })
            wont = @($read.features | Where-Object { $_.priority -eq "won't" } | ForEach-Object { [ordered]@{ key = ConvertTo-DesignKey $_.title; text = "$($_.id) $($_.title)"; line = $_.line } })
            outOfScope = @($read.outOfScope | ForEach-Object { [ordered]@{ key = ConvertTo-DesignKey $_.text; text = $_.text; line = $_.line } })
            must = @($read.features | Where-Object { $_.priority -eq 'must' } | ForEach-Object { $_.id })
        }
        break
    }
    # As Get-Decisions: the project's own folder, else the one at the root.
    $decisions = [ordered]@{}
    $paths = @($files.Keys | Where-Object { $_ -match "^$([regex]::Escape($Place.Prefix))docs/decisions/[^/]+\.md$" })
    if ($paths.Count -eq 0 -and $Place.AtRoot) { $paths = @($files.Keys | Where-Object { $_ -match '^docs/decisions/[^/]+\.md$' }) }
    foreach ($rel in $paths | Sort-Object) {
        $d = ConvertTo-Decision $files[$rel] $rel
        $key = [System.IO.Path]::GetFileNameWithoutExtension($rel)
        $line = [regex]::Match($files[$rel], '(?m)^Status:')
        # The text the owner accepted. Its Check lines are compared one by one: a first one may be added at any time.
        $body = ConvertTo-DesignKey (@($files[$rel] -split "`r?`n" | Where-Object { $_ -notmatch $script:DecisionCheckLine }) -join ' ')
        $hash = [System.Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes($body))).Substring(0, 16)
        $decisions[$key] = [ordered]@{ path = $rel; number = $($d.number); title = $d.title; status = $d.status; accepted = $d.status -match '^\W*Accepted\b'
            autoloads = @($d.autoloads); checks = @($d.checks | ForEach-Object { ConvertTo-DesignKey $_ }); body = $hash
            line = $(if ($line.Success) { $files[$rel].Substring(0, $line.Index).Split("`n").Count } else { 1 }) }
    }
    $project = "$($Place.Prefix)project.godot"
    $autoloads = if ($files.Contains($project)) { Read-DesignAutoloads $files[$project] } else { [ordered]@{} }
    return [ordered]@{ gdd = $gdd; decisions = $decisions; projectFile = $project; autoloads = $autoloads; tests = (Read-DesignTags $Place $Commit) }
}

# Whether two autoload targets are the same script or scene: the same path, a path and the uid Godot wrote for it, or a file
# that was moved under its old name.
function Test-SameAutoload([string]$Before, [string]$After, [string]$ProjectDir) {
    if ($Before -ceq $After) { return $true }
    $file = { param([string]$Target) Join-Path $ProjectDir ($Target -replace '^res://', '') }
    if ($Before.StartsWith('uid://') -ne $After.StartsWith('uid://')) {
        $uid, $path = if ($Before.StartsWith('uid://')) { $Before, (& $file $After) } else { $After, (& $file $Before) }
        foreach ($source in "$path.uid", $path) {
            if ((Test-Path -LiteralPath $source -PathType Leaf) -and @(Get-Content -LiteralPath $source -TotalCount 1)[0] -match "$([regex]::Escape($uid))(?!\w)") { return $true }
        }
        return $false
    }
    return $Before.StartsWith('res://') -and (Split-Path $Before -Leaf) -ceq (Split-Path $After -Leaf) -and -not (Test-Path -LiteralPath (& $file $Before))
}

# The decision of $Record that is the one $From has as $Key, or $null: the same file, else one of the same number whose file $From
# does not have, so a renamed one. Two branches can give two decisions one number, so they are paired one to one: the same text
# first, then the same title, then what is left.
function Find-DesignDecision($Record, $From, [string]$Key) {
    $to = $Record['decisions']; $of = $From['decisions']
    if ($to.Contains($Key)) { return $to[$Key] }
    if (-not $of.Contains($Key) -or -not $of[$Key]['number']) { return $null }
    $number = $of[$Key]['number']
    $mine = @($of.Keys | Where-Object { $of[$_]['number'] -ceq $number -and -not $to.Contains($_) } | Sort-Object)
    $other = @($to.Keys | Where-Object { $to[$_]['number'] -ceq $number -and -not $of.Contains($_) } | Sort-Object)
    foreach ($part in 'body', 'title', 'number') {
        foreach ($name in $mine) {
            $same = @($other | Where-Object { $to[$_][$part] -ceq $of[$name][$part] })
            if ($same.Count -eq 0) { continue }
            if ($name -ceq $Key) { return $to[$same[0]] }
            $mine = @($mine | Where-Object { $_ -cne $name }); $other = @($other | Where-Object { $_ -cne $same[0] })
        }
    }
    return $null
}

# What the owner would see of a decision, to tell whether two records agree on it; '' without one.
function Get-DecisionSign($Decision) {
    if (-not $Decision) { return '' }
    return "$($Decision['accepted'])|$($Decision['body'])|$(@($Decision['checks']) -join ';')"
}

# The autoloads the accepted decisions of a record allow.
function Get-AllowedAutoloads($Record) {
    return @(foreach ($decision in @($Record['decisions'].Values)) { if ($decision['accepted']) { $decision['autoloads'] } })
}

# What $After changed in the design record of $Before: rule, item (what it is about, to match it with another record), file,
# line, removed ($true when the line is the one before the change, as nothing is left to point at) and text.
function Compare-DesignRecord($Before, $After, [string]$ProjectDir) {
    $changes = [System.Collections.Generic.List[object]]::new()
    $add = { param([string]$Rule, [string]$Item, [string]$File, [int]$Line, [bool]$Removed, [string]$Text)
        $changes.Add([ordered]@{ rule = $Rule; item = $Item; file = $File; line = $Line; removed = $Removed; text = $Text }) }
    $old = $Before['gdd']; $new = $After['gdd']
    # A draft is still being written, so nothing in it is protected. Whether it is one is read from before the change.
    $confirmed = $old -and -not $old['draft']
    if ($confirmed -and -not $new) { & $add 'gdd-removed' '' $old['path'] 1 $true 'the confirmed GDD was removed' }
    elseif ($confirmed) {
        if ($new['draft']) { & $add 'gdd-draft' '' $new['path'] 1 $false 'the confirmed GDD says "Status: draft" again, which ends its protection' }
        foreach ($kind in @(@('pillar', 'pillars', 'pillar'), @('rejected', 'rejected', 'rejected idea'), @('wont', 'wont', "won't feature"))) {
            $left = @($new[$kind[1]] | ForEach-Object { $_['key'] })
            foreach ($entry in @($old[$kind[1]])) {
                if ($entry['key'] -notin $left) { & $add "$($kind[0])-changed" $entry['key'] $old['path'] $entry['line'] $true "$($kind[2]) changed or removed: ""$($entry['text'])""" }
            }
        }
        foreach ($id in @($old['must'])) {
            if ($Before['tests'].Contains($id) -and -not $After['tests'].Contains($id)) {
                $tag = $Before['tests'][$id]
                & $add 'must-untested' $id $tag['file'] $tag['line'] $true "the last test tagged GDD:$id, a must feature, was removed"
            }
        }
    }
    foreach ($key in @($Before['decisions'].Keys)) {
        $was = $Before['decisions'][$key]
        if (-not $was['accepted']) { continue }
        $id = $was['number']
        $name = "decision $(if ($id) { "$id " })($($was['title']))"
        $is = Find-DesignDecision $After $Before $key
        if (-not $is) { & $add 'decision-removed' $key $was['path'] $was['line'] $true "accepted $name was removed"; continue }
        if (-not $is['accepted']) { & $add 'decision-changed' $key $is['path'] $is['line'] $false "$name was accepted and now says ""Status: $($is['status'])""" }
        elseif ($is['body'] -ne $was['body']) { & $add 'decision-changed' $key $is['path'] $is['line'] $false "the text of accepted $name changed" }
        elseif (@($was['checks'] | Where-Object { $_ -notin @($is['checks']) }).Count) { & $add 'decision-changed' $key $is['path'] $is['line'] $false "a Check line of accepted $name changed or was removed" }
    }
    $allowed = @(Get-AllowedAutoloads $After); $wasAllowed = @(Get-AllowedAutoloads $Before)
    foreach ($key in @($After['decisions'].Keys)) {
        $is = $After['decisions'][$key]
        if (-not $is['accepted']) { continue }
        $was = Find-DesignDecision $Before $After $key
        if (-not $was -or -not $was['accepted']) {
            & $add 'decision-accepted' $key $is['path'] $is['line'] $false "decision $(if ($is['number']) { "$($is['number']) " })($($is['title'])) is newly marked Accepted, which only the owner decides"
        }
    }
    # A game with neither a confirmed GDD nor a decision has not taken on the rule that a new autoload needs one.
    if ($confirmed -or $Before['decisions'].Count -or $After['decisions'].Count) {
        foreach ($name in @($After['autoloads'].Keys)) {
            if ($name -in $allowed) { continue }
            $is = $After['autoloads'][$name]
            if (-not $Before['autoloads'].Contains($name)) {
                & $add 'autoload-undecided' $name $After['projectFile'] $is['line'] $false "new autoload $name ($($is['target'])), which no accepted decision allows (a line ""Autoloads: $name"" in it does)"
            } elseif (-not (Test-SameAutoload $Before['autoloads'][$name]['target'] $is['target'] $ProjectDir)) {
                & $add 'autoload-undecided' $name $After['projectFile'] $is['line'] $false "autoload $name now loads $($is['target']) instead of $($Before['autoloads'][$name]['target']), which no accepted decision allows"
            } elseif ($name -in $wasAllowed) {
                & $add 'autoload-undecided' $name $After['projectFile'] $is['line'] $false "autoload $name is still there, but no accepted decision allows it any more"
            }
        }
    }
    return $changes.ToArray()
}

$script:DesignLists = @{ 'pillar-changed' = 'pillars'; 'rejected-changed' = 'rejected'; 'wont-changed' = 'wont' }
function Get-DesignKeys($Record, [string]$List) { return @(if ($Record['gdd']) { $Record['gdd'][$List] | ForEach-Object { $_['key'] } }) }

# Whether a change from $Before to $After came with $Known, the record of a commit that arrived from elsewhere: what it led to
# stands there too. $Fork is the record where that commit's line left this one: the commit must have made the change since, or
# merging any branch would excuse the loss of what it never had. $null when the files were moved to another branch, which
# rightly lacks what only the old one had.
function Test-ArrivedDesign($Change, $Known, $Fork, $Before, $After) {
    $item = $Change.item
    if ($script:DesignLists.ContainsKey($Change.rule)) {
        $list = $script:DesignLists[$Change.rule]
        $there = @(Get-DesignKeys $Known $list); $here = @(Get-DesignKeys $After $list)
        $from = if ($Fork) { $Fork } else { $Before }
        $was = @(Get-DesignKeys $from $list)
        # What stands there in its place is here too; entries added here do not matter.
        return $Known['gdd'] -and $item -in $was -and $item -notin $there -and @($there | Where-Object { $_ -notin $was -and $_ -notin $here }).Count -eq 0
    }
    switch ($Change.rule) {
        'gdd-removed' { return -not $Known['gdd'] -and (-not $Fork -or $Fork['gdd']) }
        'gdd-draft' { return $Known['gdd'] -and $Known['gdd']['draft'] -and (-not $Fork -or ($Fork['gdd'] -and -not $Fork['gdd']['draft'])) }
        'must-untested' { return -not $Known['tests'].Contains($item) -and (-not $Fork -or $Fork['tests'].Contains($item)) }
        'autoload-undecided' {
            $target = { param($Record) if ($Record['autoloads'].Contains($item)) { "$($Record['autoloads'][$item]['target'])|$($item -in @(Get-AllowedAutoloads $Record))" } else { '' } }
            return (& $target $Known) -ceq (& $target $After) -and (-not $Fork -or (& $target $Fork) -cne (& $target $After))
        }
        default {
            $from = if ($Change.rule -eq 'decision-accepted') { $After } else { $Before }
            $sign = { param($Record) Get-DecisionSign (Find-DesignDecision $Record $from $item) }
            return (& $sign $Known) -ceq (& $sign $After) -and (-not $Fork -or (& $sign $Fork) -cne (& $sign $After))
        }
    }
}

# Whether a change from $Before to $After takes back one shown at the stop before it, when the record went from $State's
# 'before' to $Before. Only what was shown can be taken back, and only to what it was. A decision that is not accepted now goes back
# to accepted only if it was not itself shown as newly accepted: the owner may have turned it down since.
function Test-UndoneDesign($Change, $State, $Before, $After) {
    $first = $State['before']
    if (-not $first) { return $false }
    $item = $Change.item
    $shown = @($State['shown'])
    if ($script:DesignLists.ContainsKey($Change.rule)) {
        $list = $script:DesignLists[$Change.rule]
        $was = @(Get-DesignKeys $first $list); $now = @(Get-DesignKeys $After $list)
        $added = @(Get-DesignKeys $Before $list | Where-Object { $_ -notin $was })
        $back = @($was | Where-Object { "$($Change.rule) $_" -in $shown -and $_ -in $now })
        if ($item -notin $added -or $back.Count -eq 0) { return $false }
        # Exactly as it was, or no more gone than came back (an addition nobody saw may be among them).
        return ($was -join "`n") -ceq ($now -join "`n") -or @($added | Where-Object { $_ -notin $now }).Count -le $back.Count
    }
    if ($Change.rule -eq 'autoload-undecided') {
        return "$($Change.rule) $item" -in $shown -and $first['autoloads'].Contains($item) -and $first['autoloads'][$item]['target'] -ceq $After['autoloads'][$item]['target']
    }
    if ($Change.rule -notlike 'decision-*') { return $false }
    $from = if ($Change.rule -eq 'decision-accepted') { $After } else { $Before }
    if (@($shown | Where-Object { $_ -match '^decision-\w+ (?<i>.*)$' -and $Matches.i -ceq $item }).Count -eq 0) { return $false }
    $old = Find-DesignDecision $first $from $item; $is = Find-DesignDecision $After $from $item
    if (-not ($old -and $old['accepted']) -and -not ($is -and $is['accepted'])) { return $true }
    $sign = Get-DecisionSign $is
    return (Get-DecisionSign $old) -ceq $sign -and ($Change.rule -ne 'decision-accepted' -or "$item $sign" -notin @($State['claimed']))
}

# Commits a remote-tracking branch was moved to by a fetch or a pull, newest first: not the ones pushed from here, which
# prove nothing about who made the change. -Ref: of that branch only.
function Get-FetchedCommits($Place, [string]$Ref = '--remotes') {
    $log = Invoke-TreeGit $Place.Root @('log', '-g', '-n', '300', '--format=%H %gs', $Ref, '--')
    if ($log.Code -ne 0) { return @() }
    return @($log.Text -split "`n" | Where-Object { $_ -match '^[0-9a-f]{40,} ' -and $_ -notmatch '^\S+ update by push' } | ForEach-Object { $_.Split(' ')[0] } | Select-Object -Unique)
}

# The commit a design record is compared with when the hook has kept none: where HEAD left its own branch on the server, if
# nothing was pushed to it from here (a fresh clone of the owner's branch), else where it left the default branch as it was last
# fetched, else as it is here. '' without one.
function Get-DesignBase($Place) {
    $branch = (Invoke-TreeGit $Place.Root @('symbolic-ref', '-q', '--short', 'HEAD')).Text.Trim()
    if ($branch) {
        $own = "refs/remotes/origin/$branch"
        $log = Invoke-TreeGit $Place.Root @('log', '-g', '-n', '300', '--format=%gs', $own, '--')
        if ($log.Code -eq 0 -and $log.Text -notmatch '(?m)^update by push') {
            $base = Invoke-TreeGit $Place.Root @('merge-base', 'HEAD', $own)
            if ($base.Code -eq 0 -and $base.Text.Trim()) { return $base.Text.Trim() }
        }
    }
    foreach ($ref in 'refs/remotes/origin/HEAD', 'refs/remotes/origin/main', 'refs/remotes/origin/master', 'refs/heads/main', 'refs/heads/master') {
        $name = $ref
        if ($ref -like '*/HEAD') {
            $name = (Invoke-TreeGit $Place.Root @('symbolic-ref', '-q', $ref)).Text.Trim()
            if (-not $name) { continue }
        }
        if ((Invoke-TreeGit $Place.Root @('rev-parse', '-q', '--verify', $name)).Code -ne 0) { continue }
        $from = @(if ($name -like 'refs/remotes/*') { Get-FetchedCommits $Place $name | Select-Object -First 1 }) + @($name) | Select-Object -First 1
        $base = Invoke-TreeGit $Place.Root @('merge-base', 'HEAD', $from)
        if ($base.Code -eq 0 -and $base.Text.Trim()) { return $base.Text.Trim() }
    }
    return (Invoke-TreeGit $Place.Root @('rev-parse', '-q', '--verify', 'HEAD')).Text.Trim()
}

# The commits that reached HEAD since $Head from elsewhere: fetched ones, and branches that were already there at the last
# stop ($Tips). HEAD itself counts when it was moved to one of them.
function Get-ArrivedCommits($Place, [string]$Head, [string[]]$Tips) {
    $now = (Invoke-TreeGit $Place.Root @('rev-parse', '-q', '--verify', 'HEAD')).Text.Trim()
    if (-not $now -or $now -eq $Head) { return @() }
    $known = [System.Collections.Generic.HashSet[string]]::new([string[]]@(@($Tips) + @(Get-FetchedCommits $Place) | Where-Object { $_ }))
    $new = if ($Head) { Invoke-TreeGit $Place.Root @('rev-list', '-n', '5000', 'HEAD', "^$Head") } else { $null }
    $reached = @($now) + @(if ($new -and $new.Code -eq 0) { $new.Text -split "`n" | Where-Object { $_ } })
    return @($reached | Select-Object -Unique | Where-Object { $known.Contains($_) } | Select-Object -First $script:DesignArrivedLimit)
}

# The state the hook left, or $null: none, damaged, or of another version.
function Read-DesignState([string]$ProjectDir) {
    $file = Get-DesignStateFile $ProjectDir
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { return $null }
    try { $state = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json -AsHashtable -DateKind String } catch { return $null }
    if ($state -isnot [System.Collections.IDictionary] -or $state['version'] -ne $script:DesignStateVersion) { return $null }
    foreach ($part in 'decisions', 'autoloads', 'tests') { if ($state['record'] -isnot [System.Collections.IDictionary] -or $state['record'][$part] -isnot [System.Collections.IDictionary]) { return $null } }
    return $state
}

# The changes to the design record that were not shown yet: changes[], since (what they are measured from) and State, what
# Save-DesignState keeps once they are. $null when the game has no design record, before or now.
function Get-DesignReport([string]$ProjectDir) {
    $state = Read-DesignState $ProjectDir
    try { return Get-DesignReportSince $ProjectDir $state }
    catch [System.TimeoutException] { throw }
    # A record that reads as JSON but holds something else is as good as none, or it would fail on every stop.
    catch { if (-not $state) { throw }; return Get-DesignReportSince $ProjectDir $null }
}

function Get-DesignReportSince([string]$ProjectDir, $State) {
    $place = Get-DesignPlace $ProjectDir
    $current = Get-DesignRecord $place
    $base = $null; $since = ''; $head = ''
    if ($state) { $base = $state['record']; $since = 'the last time this was checked'; $head = "$($state['head'])" }
    elseif ($place.InGit) {
        $head = Get-DesignBase $place
        if ($head) { $base = Get-DesignRecord $place $head; $since = "commit $($head.Substring(0, 7))" }
    }
    $has = { param($Record) $Record -and ($Record['gdd'] -or $Record['decisions'].Count) }
    if (-not (& $has $current) -and -not (& $has $base)) { return $null }
    $changes = @(if ($base) { Compare-DesignRecord $base $current $ProjectDir })
    if ($changes.Count -and $State) { $changes = @($changes | Where-Object { -not (Test-UndoneDesign $_ $State $base $current) }) }
    $now = ''; $branch = ''; $tips = @()
    if ($place.InGit) {
        $now = (Invoke-TreeGit $place.Root @('rev-parse', '-q', '--verify', 'HEAD')).Text.Trim()
        $branch = (Invoke-TreeGit $place.Root @('symbolic-ref', '-q', 'HEAD')).Text.Trim()
        $tips = @((Invoke-TreeGit $place.Root @('for-each-ref', '--sort=-committerdate', '--count=500', '--format=%(objectname)', 'refs/heads', 'refs/remotes')).Text -split "`n" | Where-Object { $_ } | Select-Object -Unique)
        # On another branch that does not hold where this one was, things are as they were where the two parted, or as they are there.
        $parted = if ($changes.Count -and $State -and $head -and $now -and "$($State['branch'])" -cne $branch) { (Invoke-TreeGit $place.Root @('merge-base', $now, $head)).Text.Trim() } else { $head }
        $moved = $parted -ne $head
        if ($moved -and $parted) {
            $record = Get-DesignRecord $place $parted
            if ($record) { $changes = @($changes | Where-Object { -not (Test-ArrivedDesign $_ $record $null $base $current) }) }
        }
        $records = @{}
        foreach ($commit in @(if ($changes.Count) { Get-ArrivedCommits $place $head @(if ($State) { $State['tips'] }) })) {
            $record = Get-DesignRecord $place $commit
            if (-not $record) { continue }
            $fork = $null
            if (-not $moved -and $commit -ne $now) {
                $from = (Invoke-TreeGit $place.Root @('merge-base', $commit, $head)).Text.Trim()
                if (-not $from) { continue }
                if (-not $records.ContainsKey($from)) { $records[$from] = Get-DesignRecord $place $from }
                $fork = $records[$from]
                if (-not $fork) { continue }
            }
            $changes = @($changes | Where-Object { -not (Test-ArrivedDesign $_ $record $fork $base $current) })
            if ($changes.Count -eq 0) { break }
        }
    }
    # What can be taken back at the next stop without a word: what is shown now. After that it stands.
    $claimed = @(@(if ($State) { $State['claimed'] }) + @($changes | Where-Object { $_.rule -eq 'decision-accepted' } | ForEach-Object { "$($_.item) $(Get-DecisionSign $current['decisions'][$_.item])" }) | Where-Object { $_ } | Select-Object -Unique -Last 100)
    return [pscustomobject]@{ Changes = @($changes); Since = $since; Root = $place.Root
        State = [ordered]@{ version = $script:DesignStateVersion; head = $now; branch = $branch; tips = $tips; record = $current; claimed = $claimed
            before = $(if ($changes.Count) { $base } else { $null }); shown = @($changes | ForEach-Object { "$($_.rule) $($_.item)" }) } }
}

# Keeps the record as the new baseline. Without changes it makes no .godot folder: one is what tells that a game was imported.
function Save-DesignState([string]$ProjectDir, $Report) {
    $file = Get-DesignStateFile $ProjectDir
    if (-not (Test-Path -LiteralPath (Split-Path $file))) {
        if ($Report.Changes.Count -eq 0) { return }
        New-Item -ItemType Directory -Force (Split-Path $file) | Out-Null
    }
    [System.IO.File]::WriteAllText($file, ($Report.State | ConvertTo-Json -Depth 10 -Compress), [System.Text.UTF8Encoding]::new($false))
}

# "docs/GDD.md:12 (before the change): pillar changed or removed: ..."
function Format-DesignChange($Change) { return "$($Change.file):$($Change.line)$(if ($Change.removed) { ' (before the change)' }): $($Change.text)" }

# What is wrong with the Check lines of accepted decisions, for status: each one that names nothing the kit can find, and one
# line for all the decisions without any. $Tags is Find-FeatureTags' answer.
function Get-DecisionCheckProblems([object[]]$Decisions, $Info, [hashtable]$Tags) {
    $accepted = @($Decisions | Where-Object { $_.status -match '^\W*Accepted\b' })
    $rules = $null; $broken = ''
    if (@($accepted | Where-Object { $_.checks -match '^architecture\b' }).Count) {
        $before = $script:CatchStops
        $script:CatchStops = $true
        try { $rules = (Get-ArchitectureConfig $Info.ProjectDir).rules } catch { $broken = $_.Exception.Message }
        finally { $script:CatchStops = $before }
    }
    foreach ($d in $accepted) {
        foreach ($check in @($d.checks)) {
            $problem = ''
            if ($check -match '^review\b') { continue }
            elseif ($check -match '^GDD:(?<id>[FS]\d+)$') {
                $id = $Matches.id
                if (@($Tags[$id] | Where-Object { $_ -and -not $_.stub }).Count -eq 0) { $problem = "no test is tagged GDD:$id" }
            } elseif ($check -match '^architecture\s+(?<r>[\w-]+)$') {
                $rule = $Matches.r
                if ($broken) { $problem = "architecture.json cannot be read ($broken)" }
                elseif (-not $rules.Contains($rule)) { $problem = "the architecture runner has no rule '$rule'" }
                elseif ($rules[$rule] -ne 'error') { $problem = "architecture.json sets '$rule' to '$($rules[$rule])', so nothing fails when it is broken; set it to ""error""" }
            } elseif ($check -match '(^|/)([^/]+\.flow\.json|playthrough\.json)$') {
                $path = $check -replace '^res://', ''
                $repo = Get-GitRoot $Info.ProjectDir
                if (@(@($Info.ProjectDir) + @($repo | Where-Object { $_ }) | Where-Object { Test-Path -LiteralPath (Join-Path $_ $path) -PathType Leaf }).Count -eq 0) { $problem = 'there is no such file' }
            } else { $problem = 'it is none of: GDD:F<n>, a .flow.json file, architecture <rule>, review' }
            if ($problem) { "Decision $($d.number) $($d.title): ""Check: $check"" keeps nothing: $problem" }
        }
    }
    $without = @($accepted | Where-Object { @($_.checks).Count -eq 0 })
    if ($without.Count) {
        "$($without.Count) accepted decision(s) name no check ($(@($without | Select-Object -First 5 | ForEach-Object { if ($_.number) { $_.number } else { $_.title } }) -join ', ')$(if ($without.Count -gt 5) { ', ...' })): add a line ""Check: "" with what keeps it (GDD:F<n>, a .flow.json file, architecture <rule>, or review)"
    }
}
