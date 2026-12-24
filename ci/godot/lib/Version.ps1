# The game's version for export -GameVersion: a version given by hand (a tag such as v1.2.3-rc.1), or "auto", read from
# git's tags; and the Android version code made from it.

# Splits a version such as v1.2.3-rc.1 into the numbers Godot can export (1.2.3) and all of it without the v
# (1.2.3-rc.1). $null when it does not start with one to four dot-separated numbers.
function ConvertTo-GameVersion([string]$Value) {
    $match = [regex]::Match($Value, '^v?(?<numbers>\d+(\.\d+){0,3})(?<label>[-+].*)?$')
    if (-not $match.Success) { return $null }
    return [ordered]@{ numbers = $match.Groups['numbers'].Value; full = ($Value -replace '^v', '') }
}

# The version of a commit from the nearest tag and the commits since it (git describe --tags --long):
#   on the tag v1.2.3-rc.1        numbers 1.2.3      full 1.2.3-rc.1
#   4 commits after it            numbers 1.2.3.4    full 1.2.3-rc.1+4.gabc1234
#   no tag, 12 commits            numbers 0.0.0.12   full 0.0.0+12.gabc1234
# After a tag the numbers are the tag's major.minor.patch (missing ones 0, a fourth one replaced) and the commit count as
# a fourth number, so every build between two tags has its own Windows file version. $null for a tag that does not
# start with a version number.
function Format-DescribedVersion([string]$Tag, [int]$Commits, [string]$Commit) {
    $version = ConvertTo-GameVersion $(if ($Tag) { $Tag } else { '0.0.0' })
    if ($null -eq $version) { return $null }
    if ($Tag -and $Commits -eq 0) { return $version }
    $parts = $version.numbers.Split('.')
    $three = @(foreach ($i in 0..2) { if ($i -lt $parts.Count) { $parts[$i] } else { '0' } })
    # Semantic versioning's build metadata: after a + (or after the tag's own, joined with a dot).
    $build = "$Commits.g$Commit"
    $full = if ($version.full.Contains('+')) { "$($version.full).$build" } else { "$($version.full)+$build" }
    return [ordered]@{ numbers = "$($three -join '.').$Commits"; full = $full }
}

# -GameVersion auto: the version of the commit checked out in $Dir (Format-DescribedVersion), from the nearest tag that
# starts with v and a digit. A shallow clone has neither the tags nor the commits to count, and its version would be
# wrong without a word, so it stops with shallow-checkout instead.
function Get-GitGameVersion([string]$Dir) {
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
        Stop-GodotCi '-GameVersion auto reads the version from git, which is not installed. Install it, or pass a version such as 1.2.3' 'invalid-arguments'
    }
    $shallow = @(& git -C $Dir rev-parse --is-shallow-repository 2>$null)
    if ($LASTEXITCODE -ne 0 -or $shallow.Count -eq 0) {
        Stop-GodotCi "-GameVersion auto reads the version from git, and $Dir is not in a git repository. Pass a version such as 1.2.3" 'invalid-arguments'
    }
    if ("$($shallow[0])".Trim() -eq 'true') {
        Stop-GodotCi ("-GameVersion auto needs the whole history and its tags, and $Dir is a shallow clone. Check out with " +
            "fetch-depth: 0 (actions/checkout), or run git fetch --unshallow --tags") 'shallow-checkout'
    }
    $tag = ''
    $described = @(& git -C $Dir describe --tags --long --match 'v[0-9]*' 2>$null)
    if ($LASTEXITCODE -eq 0 -and $described.Count -gt 0) {
        $text = "$($described[0])".Trim()
        $match = [regex]::Match($text, '^(?<tag>.+)-(?<commits>\d+)-g(?<commit>[0-9a-f]+)$')
        if (-not $match.Success) { Stop-GodotCi "git describe printed '$text', which is not <tag>-<commits>-g<commit>" 'invalid-arguments' }
        $tag = $match.Groups['tag'].Value
        $commits = [int]$match.Groups['commits'].Value
        $commit = $match.Groups['commit'].Value
    } else {
        # No tag yet: every commit counts.
        $count = @(& git -C $Dir rev-list --count HEAD 2>$null)
        if ($LASTEXITCODE -ne 0 -or $count.Count -eq 0) {
            Stop-GodotCi "-GameVersion auto found no commit in $Dir. Commit first, or pass a version such as 1.2.3" 'invalid-arguments'
        }
        $commits = [int]"$($count[0])".Trim()
        $commit = Get-HeadCommit $Dir
    }
    $version = Format-DescribedVersion $tag $commits $commit
    if ($null -eq $version) { Stop-GodotCi "The tag $tag does not start with a version number such as v1.2.3" 'invalid-arguments' }
    $version.tag = $null
    if ($tag) { $version.tag = $tag }
    $version.commits = $commits
    $version.commit = $commit
    return $version
}

# GameCI's Android version code: major * 1,000,000 + minor * 1,000 + patch (a fourth number is left out). $null when
# minor or patch is over 999, or the code is not between 1 and 2,100,000,000, Google Play's largest.
function Get-AndroidVersionCode([string]$Numbers) {
    $parts = $Numbers.Split('.')
    if (@($parts | Where-Object { $_ -notmatch '^\d{1,9}$' }).Count -gt 0) { return $null }
    $values = @(foreach ($i in 0..2) { if ($i -lt $parts.Count) { [long]$parts[$i] } else { [long]0 } })
    if ($values[1] -gt 999 -or $values[2] -gt 999) { return $null }
    $code = $values[0] * 1000000 + $values[1] * 1000 + $values[2]
    if ($code -lt 1 -or $code -gt 2100000000) { return $null }
    return [int]$code
}

# export_presets.cfg's text with version/code=$Code in the options of every Android preset (an existing version/code
# replaced, a missing one added). Line endings are kept.
function Set-AndroidVersionCode([string]$Text, [int]$Code) {
    $newline = if ($Text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $lines = $Text -split '\r?\n'
    $android = @{}
    $index = $null
    foreach ($line in $lines) {
        if ($line -match '^\[preset\.(\d+)\]$') { $index = $Matches[1] }
        elseif ($line -match '^\[') { $index = $null }
        elseif ($null -ne $index -and $line -eq 'platform="Android"') { $android[$index] = $true }
    }
    $out = [System.Collections.Generic.List[string]]::new()
    $inAndroidOptions = $false
    foreach ($line in $lines) {
        if ($line -match '^\[') {
            $inAndroidOptions = $line -match '^\[preset\.(\d+)\.options\]$' -and $android.ContainsKey($Matches[1])
            $out.Add($line)
            if ($inAndroidOptions) { $out.Add("version/code=$Code") }
            continue
        }
        if ($inAndroidOptions -and $line -match '^version/code=') { continue }
        $out.Add($line)
    }
    return $out -join $newline
}

# project.godot's text with its config/version line set to $Line (added under [application] when there is none). The
# replacements are script blocks: a string would read $0, $1 and $& in the line as groups of the match.
function Set-ProjectVersionLine([string]$Content, [string]$Line) {
    if ($Content -match '(?m)^config/version=') { return $Content -replace '(?m)^config/version=[^\r\n]*', { $Line } }
    return $Content -replace '(?m)^\[application\]\s*$', { "[application]`n`n$Line" }
}

# export -GameVersion changes project.godot and export_presets.cfg for the export and puts them back in a finally block, which
# a killed kit never reaches (#526). So the originals are saved first, in one file under .godot/ that is there from before
# the first write until both files are back, and the next command that finds it finishes the job
# (Restore-InterruptedExport). An exclusive lock, which the system releases when its holder dies, tells a killed export
# from one that is still running, and makes two of them on one project take turns.
$script:VersionStateFile = '.godot/hyperdot-export-version.json'
$script:VersionLockFile = '.godot/hyperdot-export-version.lock'

# The lock, or $null while another run holds it.
function Open-VersionLock([string]$ProjectDir) {
    try { return [System.IO.File]::Open((Join-Path $ProjectDir $script:VersionLockFile), [System.IO.FileMode]::OpenOrCreate, [System.IO.FileAccess]::ReadWrite, [System.IO.FileShare]::None) }
    catch [System.IO.IOException] {
        # Held by another run: ERROR_SHARING_VIOLATION on Windows, EWOULDBLOCK on Linux and macOS. A read-only or full disk is neither.
        if ($_.Exception.GetBaseException().HResult -in 0x80070020, 11, 35) { return $null }
        throw
    }
}

# Starts a change of the version, once no other export is in one: waits for it (HYPERDOT_TIMEOUT at most), then puts back
# what an export killed meanwhile left. Close-VersionChange ends it.
function Open-VersionChange([string]$ProjectDir) {
    New-Item -ItemType Directory -Force (Join-Path $ProjectDir '.godot') | Out-Null
    $limit = Get-ProcessTimeout
    $watch = [System.Diagnostics.Stopwatch]::StartNew()
    $waiting = $false
    while ($null -eq ($lock = Open-VersionLock $ProjectDir)) {
        if ($limit -gt 0 -and $watch.Elapsed.TotalSeconds -ge $limit) {
            Stop-GodotCi ("Another export -GameVersion of this project has been running for $([int]$watch.Elapsed.TotalSeconds) s " +
                "($(Join-Path $ProjectDir $script:VersionLockFile) is locked). Wait for it to finish, or stop it, and retry") 'export-busy'
        }
        if (-not $waiting) { Write-CiLog 'Waiting for another export -GameVersion of this project: both change its project.godot'; $waiting = $true }
        Start-Sleep -Milliseconds 500
    }
    try {
        $null = Restore-VersionFiles $ProjectDir
        # Still there: a file edited since that kill has its version. Kept, so the commands after this export go on saying so.
        $stateFile = Join-Path $ProjectDir $script:VersionStateFile
        $earlier = if ([System.IO.File]::Exists($stateFile)) { [System.IO.File]::ReadAllText($stateFile) } else { $null }
    } catch { $lock.Dispose(); throw }
    return [pscustomobject]@{ ProjectDir = $ProjectDir; Lock = $lock; Files = @(); Earlier = $earlier }
}

# Written aside and renamed, so a kill leaves all of it or none.
function Write-VersionState([string]$ProjectDir, [string]$Json) {
    $stateFile = Join-Path $ProjectDir $script:VersionStateFile
    [System.IO.File]::WriteAllText("$stateFile.tmp", $Json)
    [System.IO.File]::Move("$stateFile.tmp", $stateFile, $true)
}

# Saves the originals, then writes the changed files. $Edits: Name (in the project folder), Line (the version line put in) and
# Text (the whole new file).
function Write-VersionChange($Change, [string]$Version, $Edits) {
    $Change.Files = @(foreach ($edit in $Edits) {
        $path = Join-Path $Change.ProjectDir $edit.Name
        [pscustomobject]@{ Name = $edit.Name; Path = $path; Line = $edit.Line; Original = [System.IO.File]::ReadAllBytes($path); Written = [System.Text.UTF8Encoding]::new($false).GetBytes($edit.Text) }
    })
    $state = [ordered]@{ version = $Version; earlier = $Change.Earlier; files = @(foreach ($file in $Change.Files) {
        [ordered]@{ name = $file.Name; line = $file.Line; original = [Convert]::ToBase64String($file.Original); written = [Convert]::ToBase64String($file.Written) } }) }
    Write-VersionState $Change.ProjectDir (ConvertTo-Json -InputObject $state -Depth 5)
    foreach ($file in $Change.Files) { [System.IO.File]::WriteAllBytes($file.Path, $file.Written) }
}

# The bytes of a project.godot edited since the export wrote it, with the version line it had before, or without one; $null when
# the export's line is not there once. Read as Latin-1, which keeps every byte.
function Undo-ProjectVersionLine([byte[]]$Bytes, $File) {
    $latin = [System.Text.Encoding]::Latin1
    $text = $latin.GetString($Bytes)
    if ((Get-LineCount $text $File.Line) -ne 1) { return $null }
    $had = [regex]::Match($latin.GetString($File.Original), '(?m)^config/version=[^\r\n]*')
    $line = [regex]"(?m)^$([regex]::Escape($File.Line))(?<end>\r?\n|\r?\z)"
    return , $latin.GetBytes($line.Replace($text, { param($m) if ($had.Success) { $had.Value + $m.Groups['end'].Value } else { '' } }, 1))
}

# Puts the files back and lets the next export go. The originals stay saved when that fails, for the next command. An edit made
# during the export is kept: in project.godot only the version line goes back, and another file is left for the next command to name.
function Close-VersionChange($Change) {
    try {
        $left = @(foreach ($file in $Change.Files) {
            if (-not [System.IO.File]::Exists($file.Path)) { continue }
            $bytes = [System.IO.File]::ReadAllBytes($file.Path)
            $now = [Convert]::ToBase64String($bytes)
            if ($now -ceq [Convert]::ToBase64String($file.Original)) { continue }
            if ($now -ceq [Convert]::ToBase64String($file.Written)) { [System.IO.File]::WriteAllBytes($file.Path, $file.Original); continue }
            $undone = if ($file.Name -eq 'project.godot') { Undo-ProjectVersionLine $bytes $file } else { $null }
            if ($null -eq $undone) { $file.Name; continue }
            [System.IO.File]::WriteAllBytes($file.Path, $undone)
            Write-CiLog "$($file.Name) was edited during the export: the edit is kept, and the version is as before"
        })
        if ($left.Count) { Write-CiLog "WARNING: $($left -join ' and ') was edited during the export, so it was left alone: the next command says what to put back" }
        elseif ($Change.Earlier) { Write-VersionState $Change.ProjectDir $Change.Earlier }
        elseif ($Change.Files.Count -gt 0) { [System.IO.File]::Delete((Join-Path $Change.ProjectDir $script:VersionStateFile)) }
    } finally { $Change.Lock.Dispose() }
}

function Get-LineCount([string]$Text, [string]$Line) { return [regex]::Matches($Text, "(?m)^$([regex]::Escape($Line))\r?$").Count }

# Puts back what a killed export left, with the lock held. A file is written only when it is, byte for byte, what that
# export wrote (or an empty project.godot: killed inside the write). One edited since is left alone; while it still has
# the export's version line, or is empty, it is named, on every command, with what to do. $null when there is nothing to say, else
# version, restored[], edited[] and message.
function Restore-VersionFiles([string]$ProjectDir) {
    $stateFile = Join-Path $ProjectDir $script:VersionStateFile
    if (-not [System.IO.File]::Exists($stateFile)) { return $null }
    $restored = @()
    $edited = @()
    $advice = @()
    $version = $null
    $json = [System.IO.File]::ReadAllText($stateFile)   # outside the try: a file that is only locked is not a damaged one
    try {
        $state = ConvertFrom-Json $json -AsHashtable
        $version = $state['version']
        $earlier = $state['earlier']
        $files = @(foreach ($file in $state['files']) {
            @{ Name = $file['name']; Line = $file['line']; Original = [Convert]::FromBase64String($file['original']); Written = $file['written'] } })
    } catch {
        [System.IO.File]::Delete($stateFile)
        $message = "An export -GameVersion was killed and the originals it saved cannot be read: check config/version in project.godot and version/code in export_presets.cfg (git diff)"
        Write-CiLog "WARNING: $message"
        return [ordered]@{ version = $null; restored = @(); edited = @(); message = $message }
    }
    foreach ($file in $files) {
        $path = Join-Path $ProjectDir $file.Name
        if (-not [System.IO.File]::Exists($path)) { continue }
        $bytes = [System.IO.File]::ReadAllBytes($path)
        $now = [Convert]::ToBase64String($bytes)
        if ($now -ceq [Convert]::ToBase64String($file.Original)) { continue }
        if ($now -ceq $file.Written -or ($bytes.Length -eq 0 -and $file.Name -eq 'project.godot')) {
            [System.IO.File]::WriteAllBytes($path, $file.Original)
            $restored += $file.Name
            continue
        }
        if ($bytes.Length -eq 0) {
            # Killed inside the write, or every preset removed in the editor since: only the user knows.
            $edited += $file.Name
            $advice += "$($file.Name) is empty, by the kill or by an edit since, so it was left alone: take it back from git, or delete $script:VersionStateFile if it should be empty"
            continue
        }
        $original = [System.Text.Encoding]::UTF8.GetString($file.Original)
        if ((Get-LineCount ([System.Text.Encoding]::UTF8.GetString($bytes)) $file.Line) -le (Get-LineCount $original $file.Line)) { continue }
        $edited += $file.Name
        $key = $file.Line.Split('=')[0]
        $had = @([regex]::Matches($original, "(?m)^$([regex]::Escape($key))=[^\r\n]*") | ForEach-Object { $_.Value })
        $advice += "$($file.Name) was edited since, so it was left alone, and still has that export's $($file.Line): " +
            $(if ($had.Count) { "put back $($had -join ', ')" } else { "remove the line (there was no $key)" })
    }
    if ($edited.Count -eq 0) {
        # A file edited after a kill before this one still has that export's version: its saved originals are next.
        if ($earlier) { Write-VersionState $ProjectDir $earlier; $before = Restore-VersionFiles $ProjectDir } else { [System.IO.File]::Delete($stateFile); $before = $null }
        if ($before) {
            $before.restored = @(@($restored) + @($before.restored) | Select-Object -Unique)
            return $before
        }
    }
    if ($restored.Count + $edited.Count -eq 0) { return $null }
    $parts = @(if ($restored.Count) { "$($restored -join ' and ') put back as before it" }) + $advice
    $message = "An export -GameVersion $version could not undo its changes (it was killed, or a file was edited while it ran): $($parts -join '; ')"
    if ($edited.Count) { $message += ". To keep the version instead, delete $script:VersionStateFile" }
    Write-CiLog "$(if ($edited.Count) { 'WARNING: ' })$message"
    return [ordered]@{ version = $version; restored = $restored; edited = $edited; message = $message }
}

# At the start of every command on a project: undoes a killed export -GameVersion (Restore-VersionFiles) and reports it as
# interruptedExport. $true when a file was put back. An export that is still running holds the lock and is left alone.
function Restore-InterruptedExport([string]$ProjectDir) {
    if (-not [System.IO.File]::Exists((Join-Path $ProjectDir $script:VersionStateFile))) { return $false }
    try {
        $lock = Open-VersionLock $ProjectDir
        if ($null -eq $lock) { Write-CiLog "NOTE: an export -GameVersion of this project is running; until it ends, project.godot has its version"; return $false }
        try { $report = Restore-VersionFiles $ProjectDir } finally { $lock.Dispose() }
    } catch [System.IO.IOException], [System.UnauthorizedAccessException] {
        # A folder that cannot be written to must not stop a command that only reads.
        $report = [ordered]@{ version = $null; restored = @(); edited = @(); message = "An export -GameVersion was killed and its changes could not be undone: $($_.Exception.Message)" }
        Write-CiLog "WARNING: $($report.message)"
    }
    if ($null -eq $report) { return $false }
    Set-JsonField interruptedExport $report
    return $report.restored.Count -gt 0
}
