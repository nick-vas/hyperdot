#!/usr/bin/env pwsh
# Self-test of export -GameVersion and of setup's download names. -GameVersion auto reads the version from git (the
# nearest v* tag and the commits since it, in temporary repositories), a shallow clone stops with shallow-checkout before
# Godot is downloaded, Android's version code is major*1,000,000 + minor*1,000 + patch and is written into Android
# presets only, and Get-GodotPaths names the macOS, Linux and Windows builds. An export that is killed has its version
# taken out of project.godot and export_presets.cfg by the next command, unless they were edited since, and never while
# another export runs (#526; a shell script stands in for Godot, so this part needs Linux or macOS). Needs git; runs without Godot.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
foreach ($lib in 'Common', 'Setup', 'Version') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
# In this process a stop throws instead of ending it, so its code can be checked.
function Stop-GodotCi([string]$Message, [string]$Code = 'failed') { throw "stop $($Code): $Message" }
$failures = @()

function Format-Version($Version) { if ($null -eq $Version) { 'null' } else { "$($Version.numbers) | $($Version.full)" } }

# Versions given by hand.
foreach ($case in @(
        @('v1.2.3-rc.1', '1.2.3 | 1.2.3-rc.1'), @('1.2', '1.2 | 1.2'), @('1.2.3.4', '1.2.3.4 | 1.2.3.4'),
        @('1.2.3.4.5', 'null'), @('release-1', 'null'), @('auto', 'null'))) {
    $got = Format-Version (ConvertTo-GameVersion $case[0])
    if ($got -ne $case[1]) { $failures += "ConvertTo-GameVersion $($case[0]): $got, expected $($case[1])" }
}

# git describe's parts: on a tag, after a tag, without a tag.
foreach ($case in @(
        @('v1.2.3-rc.1', 0, 'abc1234', '1.2.3 | 1.2.3-rc.1'),
        @('v1.2.3', 4, 'abc1234', '1.2.3.4 | 1.2.3+4.gabc1234'),
        @('v2', 3, 'f00d123', '2.0.0.3 | 2+3.gf00d123'),
        @('v1.2.3.9', 1, 'abc1234', '1.2.3.1 | 1.2.3.9+1.gabc1234'),
        @('v1.2.3+build5', 2, 'abc1234', '1.2.3.2 | 1.2.3+build5.2.gabc1234'),
        @('', 12, 'abc1234', '0.0.0.12 | 0.0.0+12.gabc1234'),
        @('vX', 1, 'abc1234', 'null'))) {
    $got = Format-Version (Format-DescribedVersion $case[0] $case[1] $case[2])
    if ($got -ne $case[3]) { $failures += "Format-DescribedVersion '$($case[0])' $($case[1]): $got, expected $($case[3])" }
}

# Android version codes.
foreach ($case in @(
        @('1.2.3', 1002003), @('1.2.3.4', 1002003), @('0.1', 1000), @('2100', 2100000000), @('2101', $null),
        @('0.0.0.5', $null), @('1.1000.0', $null), @('1.0.1000', $null))) {
    $got = Get-AndroidVersionCode $case[0]
    if ($got -ne $case[1]) { $failures += "Get-AndroidVersionCode $($case[0]): $got, expected $(if ($null -eq $case[1]) { 'null' } else { $case[1] })" }
}

# version/code goes into Android presets only: replaced where it is, added where it is not; CRLF is kept.
$cfg = @(
    '[preset.0]', '', 'name="Windows"', 'platform="Windows Desktop"', '', '[preset.0.options]', '', 'version/code=7', 'binary_format/embed_pck=false', '',
    '[preset.1]', '', 'name="Android"', 'platform="Android"', '', '[preset.1.options]', '', 'gradle_build/use_gradle_build=false', 'version/code=1', 'version/name=""', '',
    '[preset.2]', '', 'name="Android AAB"', 'platform="Android"', '', '[preset.2.options]', '', 'gradle_build/use_gradle_build=true', ''
) -join "`r`n"
$patched = Set-AndroidVersionCode $cfg 1002003
$sections = [ordered]@{}
$current = ''
foreach ($line in $patched -split "`r`n") {
    if ($line -match '^\[') { $current = $line; $sections[$current] = @() } else { $sections[$current] += $line }
}
if ((@($sections['[preset.0.options]'] | Where-Object { $_ -like 'version/code=*' }) -join ',') -ne 'version/code=7') { $failures += "the Windows preset's options changed: $($sections['[preset.0.options]'] -join ' / ')" }
foreach ($section in '[preset.1.options]', '[preset.2.options]') {
    $codes = @($sections[$section] | Where-Object { $_ -like 'version/code=*' })
    if (($codes -join ',') -ne 'version/code=1002003') { $failures += "$section should have version/code=1002003 once: $($codes -join ',')" }
}
if (-not ($sections['[preset.1.options]'] -contains 'version/name=""') -or -not ($sections['[preset.2.options]'] -contains 'gradle_build/use_gradle_build=true')) { $failures += 'other options were lost' }
if ($patched -match "[^`r]`n") { $failures += 'a CRLF file got LF line endings' }
if (($patched -split "`r`n").Count -ne ($cfg -split "`r`n").Count + 1) { $failures += "expected exactly one line more (preset.2's version/code): $(($cfg -split "`r`n").Count) -> $(($patched -split "`r`n").Count)" }
if ((Set-AndroidVersionCode "[preset.0]`nplatform=`"Linux`"`n" 5) -ne "[preset.0]`nplatform=`"Linux`"`n") { $failures += 'a file without Android presets should not change' }

# Download names and paths for each OS and flavour.
$expected = @(
    @('macos', 'x86_64', $true, 'Godot_v4.7.2-stable_mono_macos.universal', '*/4.7.2-stable-mono/Godot_mono.app/Contents/MacOS/Godot', '*/Library/Application Support/Godot/export_templates/4.7.2.stable.mono'),
    @('macos', 'arm64', $false, 'Godot_v4.7.2-stable_macos.universal', '*/4.7.2-stable-standard/Godot.app/Contents/MacOS/Godot', '*/Library/Application Support/Godot/export_templates/4.7.2.stable'),
    @('linux', 'x86_64', $true, 'Godot_v4.7.2-stable_mono_linux_x86_64', '*/Godot_v4.7.2-stable_mono_linux_x86_64/Godot_v4.7.2-stable_mono_linux.x86_64', '*/godot/export_templates/4.7.2.stable.mono'),
    @('linux', 'arm64', $false, 'Godot_v4.7.2-stable_linux.arm64', '*/4.7.2-stable-standard/Godot_v4.7.2-stable_linux.arm64', '*/godot/export_templates/4.7.2.stable'),
    @('windows', 'x86_64', $true, 'Godot_v4.7.2-stable_mono_win64', '*/Godot_v4.7.2-stable_mono_win64/Godot_v4.7.2-stable_mono_win64_console.exe', '*/Godot/export_templates/4.7.2.stable.mono'),
    @('windows', 'x86_64', $false, 'Godot_v4.7.2-stable_win64.exe', '*/Godot_v4.7.2-stable_win64_console.exe', '*/Godot/export_templates/4.7.2.stable'))
foreach ($case in $expected) {
    $paths = Get-GodotPaths '4.7.2' 'stable' $case[2] -Os $case[0] -Arch $case[1]
    $label = "$($case[0]) $($case[1]) $(if ($case[2]) { 'mono' } else { 'standard' })"
    if ($paths.Package -ne $case[3]) { $failures += "${label}: package $($paths.Package), expected $($case[3])" }
    if (($paths.Bin -replace '\\', '/') -notlike $case[4]) { $failures += "${label}: binary $($paths.Bin), expected $($case[4])" }
    if (($paths.TemplatesDir -replace '\\', '/') -notlike $case[5]) { $failures += "${label}: templates $($paths.TemplatesDir), expected $($case[5])" }
    if ($paths.BaseUrl -ne 'https://github.com/godotengine/godot-builds/releases/download/4.7.2-stable') { $failures += "${label}: base URL $($paths.BaseUrl)" }
}
# Since 4.8 (its first beta; the dev snapshots before it were universal) macOS has one build per processor (#514).
foreach ($case in @(@('4.8', 'stable', $true, 'arm64', 'Godot_v4.8-stable_mono_macos.arm64'), @('4.8', 'beta1', $false, 'x86_64', 'Godot_v4.8-beta1_macos.x86_64'),
        @('4.10.1', 'stable', $false, 'arm64', 'Godot_v4.10.1-stable_macos.arm64'), @('4.7', 'stable', $false, 'arm64', 'Godot_v4.7-stable_macos.universal'),
        @('4.8', 'dev6', $false, 'arm64', 'Godot_v4.8-dev6_macos.universal'), @('4.9', 'dev1', $false, 'arm64', 'Godot_v4.9-dev1_macos.arm64'), @('4', 'stable', $false, 'arm64', 'Godot_v4-stable_macos.universal'))) {
    $package = (Get-GodotPaths $case[0] $case[1] $case[2] -Os 'macos' -Arch $case[3]).Package
    if ($package -ne $case[4]) { $failures += "macOS $($case[0])-$($case[1]) $($case[3]): package $package, expected $($case[4])" }
}
try { $null = Get-GodotPaths '4.7.2' 'stable' $true -Os 'freebsd' -Arch 'x86_64'; $failures += 'an unknown OS should stop' }
catch { if ("$_" -notmatch 'Windows, Linux and macOS') { $failures += "an unknown OS: $_" } }

# -GameVersion auto in real repositories.
if (-not (Get-Command git -ErrorAction SilentlyContinue)) { Write-Host 'FAIL git is needed for the rest of this test'; exit 1 }
function Invoke-TestGit([string]$Dir, [string[]]$GitArgs) {
    $out = @(& git -C $Dir -c user.name=test -c user.email=test@example.com -c commit.gpgsign=false -c tag.gpgsign=false @GitArgs 2>$null)
    if ($LASTEXITCODE -ne 0) { throw "git $($GitArgs -join ' ') exited with $LASTEXITCODE" }
    return $out
}
function Get-StopCode([scriptblock]$Block) {
    try { $null = & $Block; return 'none' }
    catch { if ("$_" -match '^stop (?<code>[a-z-]+):') { return $Matches.code } else { return "error: $_" } }
}
$temp = Join-Path ([IO.Path]::GetTempPath()) "game-version-$PID"
$repo = Join-Path $temp 'repo'
try {
    New-Item -ItemType Directory -Force $repo | Out-Null
    $null = Invoke-TestGit $repo @('init', '-q')
    Set-Content -LiteralPath (Join-Path $repo 'project.godot') -Value "config_version=5`n`n[application]`n`nconfig/name=`"Version test`"`nconfig/version=`"9.9`"" -NoNewline
    Set-Content -LiteralPath (Join-Path $repo 'export_presets.cfg') -Value ('[preset.0]', '', 'name="Android"', 'platform="Android"', 'export_path="build/game.apk"', '', '[preset.0.options]', '', 'version/code=1' -join "`n")
    $null = Invoke-TestGit $repo @('add', '-A')
    $null = Invoke-TestGit $repo @('commit', '-q', '-m', 'one')
    $head = "$(@(Invoke-TestGit $repo @('rev-parse', '--short', 'HEAD'))[0])".Trim()

    $v = Get-GitGameVersion $repo
    if ((Format-Version $v) -ne "0.0.0.1 | 0.0.0+1.g$head" -or $null -ne $v.tag -or $v.commits -ne 1) { $failures += "no tag: $(Format-Version $v), tag $($v.tag)" }

    $null = Invoke-TestGit $repo @('tag', 'v0.1.0')
    $v = Get-GitGameVersion $repo
    if ((Format-Version $v) -ne '0.1.0 | 0.1.0' -or $v.tag -ne 'v0.1.0' -or $v.commits -ne 0) { $failures += "on v0.1.0: $(Format-Version $v), tag $($v.tag), commits $($v.commits)" }

    foreach ($n in 2, 3) {
        Add-Content -LiteralPath (Join-Path $repo 'project.godot') -Value "`n; $n"
        $null = Invoke-TestGit $repo @('commit', '-q', '-a', '-m', "commit $n")
    }
    $null = Invoke-TestGit $repo @('tag', 'release-7')   # not v<digit>: not a version tag
    $v = Get-GitGameVersion $repo
    if ((Format-Version $v) -notmatch '^0\.1\.0\.2 \| 0\.1\.0\+2\.g[0-9a-f]{7,}$' -or $v.tag -ne 'v0.1.0') { $failures += "2 commits after v0.1.0: $(Format-Version $v), tag $($v.tag)" }

    $null = Invoke-TestGit $repo @('tag', '-a', 'v1.0.0-rc.1', '-m', 'first release candidate')
    $v = Get-GitGameVersion $repo
    if ((Format-Version $v) -ne '1.0.0 | 1.0.0-rc.1' -or $v.tag -ne 'v1.0.0-rc.1') { $failures += "on the annotated v1.0.0-rc.1: $(Format-Version $v)" }

    # A shallow clone stops with shallow-checkout; a folder outside git with invalid-arguments.
    $shallow = Join-Path $temp 'shallow'
    $null = Invoke-TestGit $temp @('clone', '-q', '--depth', '1', [Uri]::new($repo).AbsoluteUri, $shallow)
    $code = Get-StopCode { Get-GitGameVersion $shallow }
    if ($code -ne 'shallow-checkout') { $failures += "a shallow clone: $code, expected shallow-checkout" }
    $plain = New-Item -ItemType Directory (Join-Path $temp 'plain')
    $code = Get-StopCode { Get-GitGameVersion $plain.FullName }
    if ($code -ne 'invalid-arguments') { $failures += "a folder outside git: $code, expected invalid-arguments" }

    # Through the script: both stop before Godot is set up, and leave project.godot as it was.
    $cli = Join-Path $root 'ci/godot/hyperdot.ps1'
    $saved = @{}
    foreach ($name in @('GODOT_BIN', 'HYPERDOT_INSTALLED', 'GODOT_TOOLS_DIR', 'EVAL_GODOT_BIN')) {
        $saved[$name] = [Environment]::GetEnvironmentVariable($name)
        [Environment]::SetEnvironmentVariable($name, $null)
    }
    # An empty tools folder (a run's lock on its results folder is all that may appear in it, #581): if the version check came after setup, Godot's download would start here.
    $env:GODOT_TOOLS_DIR = Join-Path $temp 'tools'
    try {
        $doc = & pwsh -NoProfile -NonInteractive -File $cli export -Json -Quiet -Project $shallow -GameVersion auto -Results (Join-Path $temp 'results') 2>$null | ConvertFrom-Json
        if ($doc.error.code -ne 'shallow-checkout' -or $doc.error.message -notmatch 'fetch-depth: 0') { $failures += "export -GameVersion auto in a shallow clone: $($doc.error.code) $($doc.error.message)" }
        # A version whose minor is over 999 makes no Android version code.
        $before = Get-Content -LiteralPath (Join-Path $repo 'project.godot') -Raw
        $doc = & pwsh -NoProfile -NonInteractive -File $cli export -Json -Quiet -Project $repo -GameVersion 1.1000.0 -Results (Join-Path $temp 'results') 2>$null | ConvertFrom-Json
        if ($doc.error.code -ne 'invalid-arguments' -or $doc.error.message -notmatch "Android's version code") { $failures += "export -GameVersion 1.1000.0 with an Android preset: $($doc.error.code) $($doc.error.message)" }
        if ((Get-Content -LiteralPath (Join-Path $repo 'project.godot') -Raw) -ne $before) { $failures += 'project.godot changed after a failed version check' }
        if (@(Get-ChildItem -LiteralPath (Join-Path $temp 'tools') -Exclude 'locks' -ErrorAction Ignore).Count) { $failures += 'Godot setup started before the version was checked' }
    } finally {
        foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
    }
} finally {
    if (Test-Path -LiteralPath $temp) { Remove-Item -Recurse -Force -LiteralPath $temp }
}

# An edit made while the export runs is kept, and only the version goes back; two killed exports are both undone.
$temp = Join-Path ([IO.Path]::GetTempPath()) "game-version-edit-$PID"
New-Item -ItemType Directory -Force $temp | Out-Null
try {
    $projectFile = Join-Path $temp 'project.godot'
    $presetsFile = Join-Path $temp 'export_presets.cfg'
    $stateFile = Join-Path $temp '.godot/hyperdot-export-version.json'
    $latin = [Text.Encoding]::Latin1
    $presets = "[preset.0]`nplatform=`"Android`"`n[preset.0.options]`nversion/code=7`n"
    function Start-Change([string]$Version) {
        $change = Open-VersionChange $temp
        $line = "config/version=`"$Version`""
        Write-VersionChange $change $Version @(@{ Name = 'project.godot'; Line = $line; Text = (Set-ProjectVersionLine ([IO.File]::ReadAllText($projectFile)) $line) },
            @{ Name = 'export_presets.cfg'; Line = 'version/code=9000000'; Text = (Set-AndroidVersionCode ([IO.File]::ReadAllText($presetsFile)) 9000000) })
        return $change
    }
    foreach ($had in "config/version=`"1.2 `$& `u{e9}`"`r`n", '') {
        [IO.File]::WriteAllText($projectFile, "[application]`r`n${had}config/name=`"x`"`r`n")
        [IO.File]::WriteAllText($presetsFile, $presets)
        $change = Start-Change '9.0.0'
        # An edit with a byte that is not UTF-8.
        [IO.File]::WriteAllBytes($projectFile, [byte[]]([IO.File]::ReadAllBytes($projectFile) + $latin.GetBytes("my/edit=`"`u{e9}`"")))
        Close-VersionChange $change
        $text = $latin.GetString([IO.File]::ReadAllBytes($projectFile))
        $want = $latin.GetString([Text.Encoding]::UTF8.GetBytes($had))
        if ($text -match '9\.0\.0' -or -not $text.EndsWith("my/edit=`"`u{e9}`"") -or ($had -and -not $text.Contains($want)) -or (-not $had -and $text -match 'config/version')) { $failures += "an edit during the export should be kept and the version '$($had.Trim())' put back: $text" }
        if ([IO.File]::ReadAllText($presetsFile) -cne $presets -or (Test-Path -LiteralPath $stateFile)) { $failures += 'the file nobody edited should be as before, with nothing left saved' }
    }
    # Presets edited during the export: left alone, and named by the next command with what to put back.
    $change = Start-Change '9.0.0'
    [IO.File]::AppendAllText($presetsFile, "extra=1`n")
    Close-VersionChange $change
    $told = Restore-VersionFiles $temp
    if ($null -eq $told -or $told.edited -notcontains 'export_presets.cfg' -or $told.message -notmatch 'version/code=7' -or [IO.File]::ReadAllText($presetsFile) -notmatch 'extra=1') { $failures += "presets edited during the export should be kept and named: $($told | ConvertTo-Json -Depth 5 -Compress)" }
    [IO.File]::Delete($stateFile)

    # Killed, edited, killed again: the second kill does not lose what was said about the first.
    [IO.File]::WriteAllText($projectFile, "[application]`nconfig/version=`"1.2`"`n")
    [IO.File]::WriteAllText($presetsFile, $presets)
    (Start-Change '7.7.7').Lock.Dispose()
    [IO.File]::AppendAllText($projectFile, "my/edit=1`n")
    (Start-Change '8.8.8').Lock.Dispose()
    foreach ($time in 'first', 'second') {
        $told = Restore-VersionFiles $temp
        if ($null -eq $told -or $told.version -ne '7.7.7' -or (@($told.edited) -join ',') -ne 'project.godot' -or $told.message -notmatch 'config/version="1\.2"') { $failures += "after two kills the edited file should still be named ($time time): $($told | ConvertTo-Json -Depth 5 -Compress)" }
    }
    if ([IO.File]::ReadAllText($projectFile) -notmatch '7\.7\.7[\s\S]*my/edit=1') { $failures += 'the second kill should be undone and the edit kept' }

    # Only a lock that is held counts as another export: any other error is said as it is.
    $said = try { $null = Open-VersionLock (Join-Path $temp 'missing'); 'nothing' } catch { $_.Exception.GetBaseException().GetType().Name }
    if ($said -ne 'DirectoryNotFoundException') { $failures += "a lock file that cannot be made should be its own error, not 'busy': $said" }
} finally { Remove-Item -Recurse -Force -LiteralPath $temp }

# A killed export (#526): the next command puts both files back, byte for byte.
if ($IsWindows) { Write-Host 'skipped: the killed export (its stand-in for Godot is a shell script)' } else {
    $temp = Join-Path ([IO.Path]::GetTempPath()) "game-version-kill-$PID"
    $game = Join-Path $temp 'game'
    $projectFile = Join-Path $game 'project.godot'
    $presetsFile = Join-Path $game 'export_presets.cfg'
    $stateFile = Join-Path $game '.godot/hyperdot-export-version.json'
    $started = Join-Path $temp 'started'
    $go = Join-Path $temp 'go'
    # CRLF, a byte order mark, a byte that is not UTF-8 and no newline at the end: what a round trip through text loses.
    $projectBytes = [byte[]](@(0xEF, 0xBB, 0xBF) + [Text.Encoding]::UTF8.GetBytes("config_version=5`r`n`r`n[application]`r`n`r`nconfig/name=`"Kill`"`r`nconfig/version=`"1.2`"`r`nconfig/features=PackedStringArray(`"4.8`")`r`n; caf") + @(0xE9))
    $presetsBytes = [Text.Encoding]::UTF8.GetBytes((('[preset.0]', '', 'name="Android"', 'platform="Android"', 'export_path="build/game.apk"', '', '[preset.0.options]', '', 'version/code=7', '') -join "`r`n"))
    function Reset-Game {
        Remove-Item -Force -ErrorAction SilentlyContinue -LiteralPath $started, $go
        [IO.File]::WriteAllBytes($projectFile, $projectBytes)
        [IO.File]::WriteAllBytes($presetsFile, $presetsBytes)
    }
    function Test-Bytes([string]$Path, [byte[]]$Bytes) { return [Convert]::ToHexString([IO.File]::ReadAllBytes($Path)) -eq [Convert]::ToHexString($Bytes) }
    function Assert-Original([string]$When) {
        if (-not (Test-Bytes $projectFile $projectBytes)) { $script:failures += "${When}: project.godot is not as it was: $([IO.File]::ReadAllText($projectFile))" }
        if (-not (Test-Bytes $presetsFile $presetsBytes)) { $script:failures += "${When}: export_presets.cfg is not as it was: $([IO.File]::ReadAllText($presetsFile))" }
        if (Test-Path -LiteralPath $stateFile) { $script:failures += "${When}: the saved originals are still there" }
    }
    function Start-Export([string]$Version, [string]$Name, [int]$Timeout = 120) {
        $info = [Diagnostics.ProcessStartInfo]::new((Get-Process -Id $PID).Path)
        foreach ($a in '-NoProfile', '-NonInteractive', '-File', $cli, 'export', '-Json', '-Quiet', '-Project', $game, '-GameVersion', $Version, '-Output', (Join-Path $temp "out-$Name"), '-Results', (Join-Path $temp "results-$Name")) { $info.ArgumentList.Add($a) }
        $info.Environment['HYPERDOT_TIMEOUT'] = "$Timeout"
        $info.RedirectStandardOutput = $true
        $info.RedirectStandardError = $true
        $process = [Diagnostics.Process]::Start($info)
        return [pscustomobject]@{ Process = $process; Out = $process.StandardOutput.ReadToEndAsync(); Err = $process.StandardError.ReadToEndAsync() }
    }
    function Wait-Until([scriptblock]$Condition, [string]$What) {
        $clock = [Diagnostics.Stopwatch]::StartNew()
        while (-not (& $Condition)) {
            if ($clock.Elapsed.TotalSeconds -gt 90) { throw "waited 90 s for $What" }
            Start-Sleep -Milliseconds 100
        }
    }
    # An export with both files changed, killed as TaskStop or the system would: no finally block runs.
    function Stop-ExportHalfway {
        Reset-Game
        $run = Start-Export '9.9.9' 'killed'
        Wait-Until { $run.Process.HasExited -or (Test-Path -LiteralPath $started) } 'the export to start'
        if ($run.Process.HasExited) { throw "the export ended before it could be killed: $($run.Out.Result) $($run.Err.Result)" }
        $run.Process.Kill()
        $run.Process.WaitForExit()
        if ([IO.File]::ReadAllText($projectFile) -notmatch 'config/version="9\.9\.9"' -or [IO.File]::ReadAllText($presetsFile) -notmatch 'version/code=9009009') { throw 'the killed export had not written its version' }
    }
    function Invoke-Detect {
        $doc = & pwsh -NoProfile -NonInteractive -File $cli detect -Json -Quiet -Project $game 2>(Join-Path $temp 'detect.err') | Out-String | ConvertFrom-Json
        $told = if ($doc.PSObject.Properties['interruptedExport']) { $doc.interruptedExport } else { $null }
        return [pscustomobject]@{ Ok = $doc.ok; Told = $told; Log = (Get-Content -LiteralPath (Join-Path $temp 'detect.err') -Raw) }
    }
    $saved = @{}
    foreach ($name in 'GODOT_BIN', 'HYPERDOT_INSTALLED', 'XDG_DATA_HOME', 'HOME', 'https_proxy') { $saved[$name] = [Environment]::GetEnvironmentVariable($name) }
    try {
        New-Item -ItemType Directory -Force (Join-Path $game '.godot') | Out-Null
        $godot = Join-Path $temp 'godot'
        # Only an export does anything: it says it started, waits for the file "go" and writes the build.
        Set-Content -LiteralPath $godot -Value "#!/bin/sh`nmode=; for a in `"`$@`"; do case `"`$a`" in --export-*) mode=export;; esac; last=`$a; done`n[ -n `"`$mode`" ] || exit 0`ntouch '$started'`nwhile [ ! -f '$go' ]; do sleep 0.1; done`ncp '$projectFile' `"`$last.seen`"`necho built > `"`$last`""
        & chmod +x $godot
        $env:GODOT_BIN = $godot
        $env:HYPERDOT_INSTALLED = $null
        $env:XDG_DATA_HOME = Join-Path $temp 'data'
        $env:HOME = $temp
        $env:https_proxy = 'http://127.0.0.1:9'   # nothing here may download: it fails instead of taking its time
        # The Godot of config/features above: without its templates here the kit would download them.
        $templates = (Get-GodotPaths '4.8' 'stable' $false).TemplatesDir
        New-Item -ItemType Directory -Force $templates | Out-Null
        Set-Content -LiteralPath (Join-Path $templates 'version.txt') -Value '4.8.stable'

        Stop-ExportHalfway
        $r = Invoke-Detect
        Assert-Original 'after a killed export'
        if (-not $r.Ok -or $null -eq $r.Told -or $r.Told.version -ne '9.9.9' -or (@($r.Told.restored) -join ',') -ne 'project.godot,export_presets.cfg' -or @($r.Told.edited).Count) { $failures += "the command after a killed export should say what it restored: $($r.Told | ConvertTo-Json -Depth 5 -Compress)" }
        if ($r.Log -notmatch 'project\.godot and export_presets\.cfg') { $failures += "the log should name the restored files: $($r.Log)" }
        if ($null -ne (Invoke-Detect).Told) { $failures += 'a restored export should be told once' }

        # Edited after the kill: left alone and told every time, while the other file is restored; quiet once the version is out.
        Stop-ExportHalfway
        $edited = [byte[]]([IO.File]::ReadAllBytes($projectFile) + [Text.Encoding]::UTF8.GetBytes("`r`nconfig/description=`"mine`"`r`n"))
        [IO.File]::WriteAllBytes($projectFile, $edited)
        foreach ($time in 'first', 'second') {
            $r = Invoke-Detect
            if (-not (Test-Bytes $projectFile $edited)) { $failures += "an edit made after the kill was overwritten ($time command)" }
            if (-not (Test-Bytes $presetsFile $presetsBytes)) { $failures += "export_presets.cfg should be restored although project.godot was edited ($time command)" }
            if ($null -eq $r.Told -or (@($r.Told.edited) -join ',') -ne 'project.godot' -or $r.Told.message -notmatch 'config/version="1\.2"') { $failures += "an edited project.godot should be named with the line it had ($time command): $($r.Told | ConvertTo-Json -Depth 5 -Compress)" }
        }
        # An export with a version in between neither changes that edit nor makes the kit forget it.
        Set-Content -LiteralPath $go -Value ''
        $run = Start-Export '2.0.0' 'between'
        $run.Process.WaitForExit()
        $doc = $run.Out.Result | ConvertFrom-Json
        if (-not $doc.ok -or -not (Test-Bytes $projectFile $edited) -or -not (Test-Bytes $presetsFile $presetsBytes)) { $failures += "an export over an edited project.godot should put the edited file back: $($run.Out.Result)" }
        $r = Invoke-Detect
        if ($null -eq $r.Told -or $r.Told.version -ne '9.9.9' -or (@($r.Told.edited) -join ',') -ne 'project.godot') { $failures += "an edited project.godot should still be named after another export: $($r.Told | ConvertTo-Json -Depth 5 -Compress)" }
        $text = [IO.File]::ReadAllText($projectFile).Replace('config/version="9.9.9"', 'config/version="1.3"')
        [IO.File]::WriteAllText($projectFile, $text)
        $r = Invoke-Detect
        if ($null -ne $r.Told -or [IO.File]::ReadAllText($projectFile) -ne $text -or (Test-Path -LiteralPath $stateFile)) { $failures += "once the version was corrected by hand nothing is left to say: $($r.Told | ConvertTo-Json -Depth 5 -Compress)" }

        # Killed after the originals were saved and before anything was written (or put back by git): nothing to do or say.
        Stop-ExportHalfway
        [IO.File]::WriteAllBytes($projectFile, $projectBytes)
        [IO.File]::WriteAllBytes($presetsFile, $presetsBytes)
        if ($null -ne (Invoke-Detect).Told) { $failures += 'files that are as they were should not be reported' }
        Assert-Original 'killed before the first write'

        # Killed inside the write: an empty project.godot is nobody's edit.
        Stop-ExportHalfway
        [IO.File]::WriteAllBytes($projectFile, [byte[]]@())
        $null = Invoke-Detect
        Assert-Original 'killed inside the write'
        # An empty export_presets.cfg can be an edit (every preset removed): named, not written, and the originals are kept.
        Stop-ExportHalfway
        [IO.File]::WriteAllBytes($presetsFile, [byte[]]@())
        $r = Invoke-Detect
        if ($null -eq $r.Told -or (@($r.Told.edited) -join ',') -ne 'export_presets.cfg' -or $r.Told.message -notmatch 'is empty' -or [IO.FileInfo]::new($presetsFile).Length -ne 0 -or -not (Test-Path -LiteralPath $stateFile)) { $failures += "an empty export_presets.cfg should be named and left alone: $($r.Told | ConvertTo-Json -Depth 5 -Compress)" }
        [IO.File]::Delete($stateFile)

        # Saved originals that cannot be read stop nothing, and nothing is written from them.
        Stop-ExportHalfway
        Set-Content -LiteralPath $stateFile -Value '{"version": "9.9'
        $r = Invoke-Detect
        if (-not $r.Ok -or $null -eq $r.Told -or [IO.File]::ReadAllText($projectFile) -notmatch '9\.9\.9') { $failures += "damaged saved originals: ok $($r.Ok), $($r.Told | ConvertTo-Json -Depth 5 -Compress)" }

        # The next command is an export with a version of its own: it must not take the killed one's for the original.
        Stop-ExportHalfway
        Set-Content -LiteralPath $go -Value ''
        $run = Start-Export '3.0.0' 'after'
        $run.Process.WaitForExit()
        $doc = $run.Out.Result | ConvertFrom-Json
        if (-not $doc.ok) { $failures += "the export after a killed one: $($doc.error.message)" }
        if (-not $doc.PSObject.Properties['interruptedExport'] -or $doc.interruptedExport.version -ne '9.9.9') { $failures += 'an export after a killed one should report interruptedExport' }
        Assert-Original 'after an export that followed a killed one'

        # While an export runs, another command leaves its files alone and a second -GameVersion waits its turn; one that waits
        # longer than HYPERDOT_TIMEOUT stops with export-busy.
        Reset-Game
        $first = Start-Export '4.0.0' 'first'
        Wait-Until { $first.Process.HasExited -or (Test-Path -LiteralPath $started) } 'the first export to start'
        $r = Invoke-Detect
        if ($null -ne $r.Told -or [IO.File]::ReadAllText($projectFile) -notmatch 'config/version="4\.0\.0"') { $failures += "a command during an export changed its files: $($r.Told | ConvertTo-Json -Depth 5 -Compress)" }
        $busy = Start-Export '6.0.0' 'busy' 2
        $busy.Process.WaitForExit()
        $doc = $busy.Out.Result | ConvertFrom-Json
        if ($doc.ok -or $doc.error.code -ne 'export-busy') { $failures += "an export behind another for longer than HYPERDOT_TIMEOUT: $($busy.Out.Result)" }
        if ([IO.File]::ReadAllText($projectFile) -notmatch 'config/version="4\.0\.0"') { $failures += 'an export that gave up waiting changed the running one''s files' }
        $second = Start-Export '5.0.0' 'second'
        Wait-Until { $second.Process.HasExited -or (Test-Path -LiteralPath (Join-Path $temp 'results-second/hyperdot.log')) -and (Get-Content -Raw -LiteralPath (Join-Path $temp 'results-second/hyperdot.log')) -match 'Waiting for another export' } 'the second export to wait'
        Set-Content -LiteralPath $go -Value ''
        foreach ($case in @(@($first, 'first', '4.0.0'), @($second, 'second', '5.0.0'))) {
            $case[0].Process.WaitForExit()
            $doc = $case[0].Out.Result | ConvertFrom-Json
            $seen = Join-Path $temp "out-$($case[1])/Android/game.apk.seen"
            if (-not $doc.ok) { $failures += "the $($case[1]) of two exports: $($doc.error.message)" }
            elseif ([IO.File]::ReadAllText($seen) -notmatch "config/version=`"$([regex]::Escape($case[2]))`"") { $failures += "the $($case[1]) of two exports was made with another version" }
        }
        Assert-Original 'after two exports at once'
    } catch { $failures += "the killed export: $_" }
    finally {
        Set-Content -LiteralPath $go -Value ''   # ends a stand-in still waiting
        foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
        Start-Sleep -Milliseconds 300
        Remove-Item -Recurse -Force -LiteralPath $temp
    }
}

if ($failures) { $failures | ForEach-Object { Write-Host "FAIL $_" -ForegroundColor Red }; exit 1 }
Write-Host 'GameVersion: versions from tags and commits, shallow clones refused, Android version codes in Android presets only, the files of a killed export restored, and macOS, Linux and Windows download names'
exit 0
