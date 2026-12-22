# What a recorded test run says about the game as it is now: whether it was a full run, and which game files changed since it
# started. The one place that decides it (#484, #485): the Stop hook (hooks/stop-gate.ps1) and status call it. Needs only git,
# and nothing from the other lib files, as the hook loads this file alone.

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
        $left = [int][Math]::Max(1, [Math]::Min([int]::MaxValue, (& $script:TreeTimeLeft)))
        if (-not $process.WaitForExit($left)) {
            try { $process.Kill($true) } catch [System.InvalidOperationException] { Write-Verbose 'It exited meanwhile.' }
            throw [System.TimeoutException]::new("git $($GitArgs[0]) did not finish in time")
        }
    }
    $process.WaitForExit()
    return [pscustomobject]@{ Code = $process.ExitCode; Text = $out.GetAwaiter().GetResult() }
}

function Get-TreeRoot([string]$Dir) {
    $top = Invoke-TreeGit $Dir @('rev-parse', '--show-toplevel')
    if ($top.Code -ne 0 -or -not $top.Text.Trim()) { return $null }
    return $top.Text.Trim()
}

# The git tree of the working folder as it is now, tracked and untracked files alike (what .gitignore leaves in), without
# touching the repository's own index: the history stamps each test run with it. $null outside a repository or when git fails.
# The index is copied first so git's stat cache makes `add -A` quick; the copy is the only thing written to.
function Get-WorkingTreeId([string]$Dir) {
    $root = Get-TreeRoot $Dir
    if (-not $root) { return $null }
    $index = Invoke-TreeGit $root @('rev-parse', '--path-format=absolute', '--git-path', 'index')
    $copy = Join-Path ([System.IO.Path]::GetTempPath()) "hyperdot-index-$([guid]::NewGuid().ToString('N'))"
    try {
        if ($index.Code -eq 0 -and $index.Text.Trim() -and (Test-Path -LiteralPath $index.Text.Trim())) { Copy-Item -LiteralPath $index.Text.Trim() -Destination $copy }
        if ((Invoke-TreeGit $root @('add', '-A') $copy).Code -ne 0) { return $null }
        $tree = Invoke-TreeGit $root @('write-tree') $copy
        if ($tree.Code -ne 0 -or -not $tree.Text.Trim()) { return $null }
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

# Whether a file is game content: $Full is its absolute path. Paths outside the project (a monorepo's root files), the
# kit's and the engine's output folders at the project root, C# build output (bin/ or obj/ below a .csproj) and the files of
# another project inside this one (Godot skips a folder with its own project.godot) are not.
function Test-GameFile([string]$Full, [string]$ProjectDir) {
    if ($Full -notmatch $script:GameFilePattern) { return $false }
    $rel = [System.IO.Path]::GetRelativePath($ProjectDir, $Full) -replace '\\', '/'
    if ($rel -eq '..' -or $rel.StartsWith('../') -or [System.IO.Path]::IsPathRooted($rel)) { return $false }
    if ($rel -match $script:GameSkipPattern) { return $false }
    $parts = @($rel -split '/')
    $above = $ProjectDir
    for ($i = 0; $i -lt $parts.Count - 1; $i++) {
        if ($parts[$i] -in 'bin', 'obj' -and @(Get-ChildItem -LiteralPath $above -Filter '*.csproj' -File -ErrorAction SilentlyContinue).Count -gt 0) { return $false }
        $above = Join-Path $above $parts[$i]
        if ([System.IO.File]::Exists((Join-Path $above 'project.godot'))) { return $false }
    }
    return $true
}

# Every game file on disk, for a project git cannot answer for.
function Get-GameFiles([string]$ProjectDir) {
    $folders = [System.Collections.Generic.Stack[string]]::new()
    $folders.Push($ProjectDir)
    return @(while ($folders.Count -gt 0) {
        Assert-TreeTime
        $folder = $folders.Pop()
        foreach ($item in Get-ChildItem -LiteralPath $folder -Force -ErrorAction SilentlyContinue) {
            if (-not $item.PSIsContainer) { if (Test-GameFile $item.FullName $ProjectDir) { $item.FullName } }
            elseif ($item.Name -notin '.git', '.godot' -and -not $item.LinkType) { $folders.Push($item.FullName) }
        }
    })
}

# The game files (absolute paths) that differ between $Base, a tree or commit, and $Current, the tree of the working folder:
# by content, not file times, which a checkout changes and a copy keeps. -Lines keeps only the files with a changed line that
# matches it (git's -G). $null when git cannot compare (no tree, or one git has pruned since).
function Get-GameChanges([string]$ProjectDir, [string]$Base, [string]$Current, [string]$Lines = '') {
    if (-not $Base -or -not $Current) { return $null }
    $root = Get-TreeRoot $ProjectDir
    if (-not $root) { return $null }
    $gitArgs = @('diff-tree', '-r', '--name-only', '-z', '--no-renames', '--no-ext-diff') + $(if ($Lines) { @('-G', $Lines) } else { @() }) + @($Base, $Current, '--')
    $diff = Invoke-TreeGit $root $gitArgs
    if ($diff.Code -ne 0) { return $null }
    # The comma keeps an empty list a list: $null means "not known".
    return , @($diff.Text -split "`0" | Where-Object { $_ } | ForEach-Object { Join-Path $root $_ } | Where-Object { Test-GameFile $_ $ProjectDir })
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
