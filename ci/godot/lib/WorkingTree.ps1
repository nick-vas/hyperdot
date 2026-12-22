# What a recorded test run says about the game as it is now: whether it was a full run, which game files changed since it
# started, and whether those are content only (levels, props, looks). The one place that decides it (#484, #485): the Stop
# hook (hooks/stop-gate.ps1) and status call it. Needs only git, and nothing from the other lib files, as the hook loads this
# file alone.

# Milliseconds the functions here may still take: a script block, or $null for no limit. The hook sets its time budget, status
# its -TimeoutSec. When none is left they throw a TimeoutException, which the caller handles; nothing here swallows it.
$script:TreeTimeLeft = $null
function Assert-TreeTime {
    if ($script:TreeTimeLeft -and (& $script:TreeTimeLeft) -le 0) { throw [System.TimeoutException]::new('The time to compare the working tree ran out') }
}

# git in $Dir within that time: Code and Text (stdout as UTF-8, whatever the console's code page). $IndexFile stands in for the
# repository's index. A git that outlives the time is stopped with its children.
function Invoke-TreeGit([string]$Dir, [string[]]$GitArgs, [string]$IndexFile = '') {
    Assert-TreeTime
    $git = @(Get-Command git -CommandType Application -ErrorAction SilentlyContinue)
    if ($git.Count -eq 0) { return [pscustomobject]@{ Code = 127; Text = '' } }
    $info = [System.Diagnostics.ProcessStartInfo]::new($git[0].Source)
    foreach ($argument in @('-C', $Dir, '-c', 'core.quotePath=false') + $GitArgs) { $info.ArgumentList.Add($argument) }
    $info.UseShellExecute = $false
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = [System.Text.UTF8Encoding]::new($false)
    if ($IndexFile) { $info.Environment['GIT_INDEX_FILE'] = $IndexFile }
    $process = [System.Diagnostics.Process]::Start($info)
    $out = $process.StandardOutput.ReadToEndAsync()
    $null = $process.StandardError.ReadToEndAsync()
    if ($script:TreeTimeLeft) {
        # Its output is waited for within the time too: a child git left running (a hook, a file monitor) can hold it open.
        $left = { [int][Math]::Max(1, [Math]::Min([long][int]::MaxValue, [long](& $script:TreeTimeLeft))) }
        if (-not $process.WaitForExit((& $left)) -or -not $out.Wait((& $left))) {
            try { $process.Kill($true) } catch [System.InvalidOperationException] { Write-Verbose 'It exited meanwhile.' }
            # Briefly, so that it lets go of the index copy, which the caller deletes.
            $null = $process.WaitForExit(2000)
            throw [System.TimeoutException]::new("git $($GitArgs[0]) did not finish in time")
        }
    }
    $process.WaitForExit()
    return [pscustomobject]@{ Code = $process.ExitCode; Text = $out.GetAwaiter().GetResult() }
}

# Where $Dir is in its repository: Root, and Prefix, its path below it ('game/', '' at the root). git gives both, as comparing
# paths fails when $Dir is reached through a link. $null outside a repository, and for a folder its repository ignores, whose
# files git does not see.
function Get-TreePlace([string]$Dir) {
    $place = Invoke-TreeGit $Dir @('rev-parse', '--show-toplevel', '--show-prefix')
    $lines = @($place.Text -split "`r?`n")
    if ($place.Code -ne 0 -or -not $lines[0]) { return $null }
    $prefix = if ($lines.Count -gt 1) { $lines[1] } else { '' }
    if ($prefix -and (Invoke-TreeGit $lines[0] @('check-ignore', '-q', '--', $prefix)).Code -eq 0) { return $null }
    return [pscustomobject]@{ Root = $lines[0]; Prefix = $prefix }
}

# Trees already read, by repository, when a caller that asks about several projects at one moment sets it to @{} (the hook).
$script:TreeCache = $null

# The git tree of the working folder as it is now, tracked and untracked files alike (what .gitignore leaves in), without
# touching the repository's own index: the history stamps each test run with it. $null outside a repository or when git fails.
# The index is copied first so git's stat cache makes `add -A` quick; the copy is the only thing written to.
function Get-WorkingTreeId([string]$Dir) {
    $place = Get-TreePlace $Dir
    if (-not $place) { return $null }
    $root = $place.Root
    if ($script:TreeCache -and $script:TreeCache.ContainsKey($root)) { return $script:TreeCache[$root] }
    $index = Invoke-TreeGit $root @('rev-parse', '--path-format=absolute', '--git-path', 'index')
    $copy = Join-Path ([System.IO.Path]::GetTempPath()) "hyperdot-index-$([guid]::NewGuid().ToString('N'))"
    try {
        if ($index.Code -eq 0 -and $index.Text.Trim() -and (Test-Path -LiteralPath $index.Text.Trim())) { Copy-Item -LiteralPath $index.Text.Trim() -Destination $copy }
        if ((Invoke-TreeGit $root @('add', '-A') $copy).Code -ne 0) { return $null }
        $tree = Invoke-TreeGit $root @('write-tree') $copy
        if ($tree.Code -ne 0 -or -not $tree.Text.Trim()) { return $null }
        if ($null -ne $script:TreeCache) { $script:TreeCache[$root] = $tree.Text.Trim() }
        return $tree.Text.Trim()
    } catch [System.TimeoutException] {
        throw
    } catch {
        return $null
    } finally {
        Remove-Item -LiteralPath $copy, "$copy.lock" -Force -ErrorAction SilentlyContinue
    }
}

# What counts as the game: code, scenes, resources and data, by extension.
$script:GameFilePattern = '\.(cs|gd|tscn|scn|tres|res|gdshader|gdshaderinc|csproj|sln|cfg|godot|json|csv|po)$'
# Output folders of the kit and the engine, at the project's root only: scripts/build/ or levels/bin/ are the game's own.
# plan/ is the kit's plan (`plan -Do done` rewrites plan/plan.json). bin/ and obj/ are C# build output only beside a .csproj.
$script:GameSkipPattern = '^(\.godot|addons|plan|test-results|bench-results|audio-results|soak-results|screenshots|build)(/|$)'

# C# code outside the project that its solution builds and tests (src/Game.Core beside game/).
$script:CodeFilePattern = '\.(cs|csproj|sln|slnx|props|targets)$'

# Whether the folders of $Rel, a path below $Base, belong to it: not C# build output (bin/ or obj/ beside a .csproj), and not
# another project (Godot skips a folder with its own project.godot). $Known keeps the answers per folder.
function Test-OwnFolder([string]$Rel, [string]$Base, [hashtable]$Known) {
    $slash = $Rel.LastIndexOf('/')
    if ($slash -lt 0) { return $true }
    $folder = $Rel.Substring(0, $slash)
    if ($Known.ContainsKey($folder)) { return $Known[$folder] }
    $own = Test-OwnFolder $folder $Base $Known
    if ($own) {
        $path = [System.IO.Path]::Join($Base, $folder)
        $above = [System.IO.Path]::GetDirectoryName($path)
        if ([System.IO.File]::Exists([System.IO.Path]::Join($path, 'project.godot'))) { $own = $false }
        elseif ([System.IO.Path]::GetFileName($path) -in 'bin', 'obj' -and [System.IO.Directory]::Exists($above) -and
            [System.IO.Directory]::GetFiles($above, '*.csproj').Count -gt 0) { $own = $false }
    }
    $Known[$folder] = $own
    return $own
}

# Whether a file is game content: $Rel is its path below the project, with forward slashes. The kit's and the engine's output
# folders at the project root and what Test-OwnFolder leaves out are not.
function Test-GameFile([string]$Rel, [string]$ProjectDir, [hashtable]$Known) {
    return $Rel -match $script:GameFilePattern -and $Rel -notmatch $script:GameSkipPattern -and (Test-OwnFolder $Rel $ProjectDir $Known)
}

# The folder of the solution that lists the C# project in $ProjectDir, when it is above it (the kit's Find-Solution, for a
# script that loads only this file); '' for a GDScript project or a solution in the project itself. Looks no higher than $Top.
function Get-CodeDir([string]$ProjectDir, [string]$Top = '') {
    $csproj = @([System.IO.Directory]::GetFiles($ProjectDir, '*.csproj') | Sort-Object)
    if ($csproj.Count -eq 0) { return '' }
    $dir = [System.IO.DirectoryInfo]::new($ProjectDir)
    while ($dir) {
        foreach ($file in @(Get-ChildItem -LiteralPath $dir.FullName -File -ErrorAction SilentlyContinue | Where-Object Extension -in '.sln', '.slnx')) {
            foreach ($m in [regex]::Matches([System.IO.File]::ReadAllText($file.FullName), '"(?<p>[^"]+\.csproj)"')) {
                $path = [System.IO.Path]::GetFullPath([System.IO.Path]::Join($dir.FullName, ($m.Groups['p'].Value -replace '\\', '/')))
                if ([string]::Equals($path, $csproj[0], [StringComparison]::OrdinalIgnoreCase)) { return $(if ($dir.FullName -eq $ProjectDir) { '' } else { $dir.FullName }) }
            }
        }
        if ($Top -and $dir.FullName -eq [System.IO.Path]::GetFullPath($Top)) { return '' }
        $dir = $dir.Parent
    }
    return ''
}

# Every game file on disk, for a project git cannot answer for, with the C# code its solution has outside it.
function Get-GameFiles([string]$ProjectDir) {
    $code = Get-CodeDir $ProjectDir
    foreach ($base in @($ProjectDir) + @($code | Where-Object { $_ })) {
        $known = @{}
        $folders = [System.Collections.Generic.Stack[string]]::new()
        $folders.Push('')
        while ($folders.Count -gt 0) {
            Assert-TreeTime
            $folder = $folders.Pop()
            foreach ($item in Get-ChildItem -LiteralPath ([System.IO.Path]::Join($base, $folder)) -Force -ErrorAction SilentlyContinue) {
                $rel = "$folder$($item.Name)"
                if ($item.PSIsContainer) { if ($item.Name -notin '.git', '.godot' -and -not $item.LinkType) { $folders.Push("$rel/") } }
                elseif ($base -eq $ProjectDir) { if (Test-GameFile $rel $ProjectDir $known) { $item.FullName } }
                elseif ($rel -match $script:CodeFilePattern -and (Test-OwnFolder $rel $base $known)) { $item.FullName }
            }
        }
    }
}

# The game files (absolute paths) that differ between $Base, a tree or commit, and $Current, the tree of the working folder:
# by content, not file times, which a checkout changes and a copy keeps. -Lines keeps only the files with a changed line that
# matches it (git's -G). A submodule at another commit counts, by its folder; uncommitted edits inside one are not seen.
# $null when git cannot compare (no tree, or one git has pruned since).
function Get-GameChanges([string]$ProjectDir, [string]$Base, [string]$Current, [string]$Lines = '') {
    if (-not $Base -or -not $Current) { return $null }
    $place = Get-TreePlace $ProjectDir
    if (-not $place) { return $null }
    $gitArgs = @('diff-tree', '-r', '--raw', '-z', '--no-renames', '--no-ext-diff') + $(if ($Lines) { @('-G', $Lines) } else { @() }) + @($Base, $Current, '--')
    $diff = Invoke-TreeGit $place.Root $gitArgs
    if ($diff.Code -ne 0) { return $null }
    # The project's real folder, so that the solution above it is found when $ProjectDir is a link.
    $code = Get-CodeDir ([System.IO.Path]::GetFullPath([System.IO.Path]::Join($place.Root, $place.Prefix)).TrimEnd('/', '\')) $place.Root
    $codePrefix = if (-not $code) { $null } else {
        $below = [System.IO.Path]::GetRelativePath($place.Root, $code) -replace '\\', '/'
        if ($below -eq '.') { '' } else { "$below/" }
    }
    $known = @{}
    $knownCode = @{}
    $changes = [System.Collections.Generic.List[string]]::new()
    # Each change is ":<old mode> <new mode> <old id> <new id> <status>", then its path.
    $parts = $diff.Text.Split([char]0)
    for ($i = 0; $i + 1 -lt $parts.Count; $i += 2) {
        Assert-TreeTime
        $path = $parts[$i + 1]
        if ($path.StartsWith($place.Prefix, [StringComparison]::Ordinal)) {
            $rel = $path.Substring($place.Prefix.Length)
            $isGame = if ($parts[$i] -match '^:(160000 |\d+ 160000 )') { $rel -notmatch $script:GameSkipPattern -and (Test-OwnFolder "$rel/" $ProjectDir $known) }
                else { Test-GameFile $rel $ProjectDir $known }
            if ($isGame) { $changes.Add([System.IO.Path]::GetFullPath([System.IO.Path]::Join($ProjectDir, $rel))) }
        } elseif ($null -ne $codePrefix -and $path.StartsWith($codePrefix, [StringComparison]::Ordinal) -and $path -match $script:CodeFilePattern -and
            (Test-OwnFolder $path.Substring($codePrefix.Length) $code $knownCode)) {
            $changes.Add([System.IO.Path]::GetFullPath([System.IO.Path]::Join($place.Root, $path)))
        }
    }
    # The comma keeps an empty list a list: $null means "not known".
    return , $changes.ToArray()
}

# When a file last changed: the later of its write and creation times, as a copy or an unpacked archive keeps the write time
# of its source. A deleted one has no time of its own, so its nearest remaining folder's (which changed when it went).
function Get-ChangeTime([string]$Path) {
    Assert-TreeTime
    $item = [System.IO.FileInfo]::new($Path)
    if (-not $item.Exists) {
        $item = [System.IO.DirectoryInfo]::new($Path)
        while ($item -and -not $item.Exists) { $item = $item.Parent }
        if (-not $item) { return $null }
    }
    if ($item.CreationTimeUtc -gt $item.LastWriteTimeUtc) { return $item.CreationTimeUtc }
    return $item.LastWriteTimeUtc
}

function Get-RunField($Run, [string]$Name) {
    if ($Run -isnot [psobject] -or -not $Run.PSObject.Properties[$Name]) { return $null }
    return $Run.$Name
}

# When a run began (UTC). It tested the files as they were then: an edit made while it ran is not covered by it. Lines from
# before the kit recorded `started` have only their end.
function Get-RunStart($Run) {
    $time = Get-RunField $Run 'started'
    if (-not $time) { $time = $Run.time }
    return ([datetime]$time).ToUniversalTime()
}

# Whether a history line is a test run these functions can read: a damaged or foreign line is skipped, not an error.
function Test-RunLine($Run) {
    if ((Get-RunField $Run 'command') -ne 'test' -or (Get-RunField $Run 'ok') -isnot [bool] -or -not (Get-RunField $Run 'time')) { return $false }
    try { $null = Get-RunStart $Run; $null = ([datetime]$Run.time).ToUniversalTime(); return $true } catch { return $false }
}

# A run that could have caught a broken change: every runner that detection selects, no -Filter. The kit records that as
# scope.full. `-Runners gut`, `-Runners none`, `-Runners content` or a filtered run is not one, and neither is a line from
# before the kit recorded it.
function Test-FullRun($Run) {
    return (Get-RunField (Get-RunField $Run 'scope') 'full') -eq $true
}

# The game files that changed since $Run started: against the tree it tested, else (outside git, or a tree git no longer has)
# by file time. $Current is the working folder's tree (Get-WorkingTreeId), so several questions cost one `git add`.
function Get-ChangesSinceRun($Run, [string]$ProjectDir, [string]$Current) {
    $changes = Get-GameChanges $ProjectDir "$(Get-RunField $Run 'tree')" $Current
    if ($null -ne $changes) { return , $changes }
    $start = Get-RunStart $Run
    return , @(Get-GameFiles $ProjectDir | Where-Object { $time = Get-ChangeTime $_; -not $time -or $time -gt $start })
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

# Whether every one of the changed $Files (absolute paths) is content: levels, props and looks, which add no behaviour, so
# `test -Runners content` is enough after them. $Base is the tree or commit they changed since ('' when not known: then any
# wiring in a scene counts as changed) and $Current the working folder's tree. No files is not a content change.
function Test-ContentOnly([string[]]$Files, [string]$ProjectDir, [string]$Base, [string]$Current) {
    if (@($Files).Count -eq 0 -or @($Files | Where-Object { $_ -notmatch '\.(tscn|tres)$' }).Count -gt 0) { return $false }
    $autoloads = Get-AutoloadPaths $ProjectDir
    $wiring = if ($Base) { Get-GameChanges $ProjectDir $Base $Current $script:WiringPattern } else { $null }
    foreach ($file in $Files) {
        Assert-TreeTime
        $changedWiring = if ($null -ne $wiring) { $file -in $wiring }
            else { (Test-Path -LiteralPath $file -PathType Leaf) -and [bool](Select-String -LiteralPath $file -Pattern $script:WiringPattern -Quiet) }
        if (-not (Test-ContentFile $file $ProjectDir $autoloads $changedWiring)) { return $false }
    }
    return $true
}
