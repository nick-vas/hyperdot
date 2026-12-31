#!/usr/bin/env pwsh
# Self-test of the install lock: two runs installing the same Godot at once take turns instead of sharing the zip, a
# run that dies holding the lock does not keep it, and a run that waits longer than HYPERDOT_TIMEOUT stops with
# `install-busy`. pwsh stands in for the installs, so this needs neither Godot nor the network.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

$root = Split-Path $PSScriptRoot
$pwshPath = (Get-Process -Id $PID).Path
$dir = Join-Path ([IO.Path]::GetTempPath()) "install-lock-$PID"
New-Item -ItemType Directory -Force $dir | Out-Null
$log = Join-Path $dir 'turns.log'
$failures = @()

# A stand-in install: takes the lock, writes when it starts and ends, and holds the lock for $Seconds.
# Waits until a stand-in has taken the lock (it writes its start line inside the lock), so the next one really waits behind it.
function Wait-StandInStart([string]$Name) {
    $until = [datetime]::UtcNow.AddSeconds(60)
    while ([datetime]::UtcNow -lt $until) {
        if ((Test-Path -LiteralPath $log) -and @(Get-Content -LiteralPath $log) -contains "$Name start") { return }
        Start-Sleep -Milliseconds 50
    }
    throw "stand-in $Name never took the lock"
}

function Start-StandIn([string]$Name, [double]$Seconds, [switch]$Die, [string]$Lock = 'godot-test') {
    $exit = if ($Die) { 'exit 3' } else { '' }
    $script = @"
`$ErrorActionPreference = 'Stop'
`$env:GODOT_TOOLS_DIR = '$dir'
. '$root/ci/godot/lib/Common.ps1'
. '$root/ci/godot/lib/Setup.ps1'
Use-InstallLock '$Lock' {
    Add-Content -LiteralPath '$log' -Value '$Name start'
    Start-Sleep -Milliseconds $([int]($Seconds * 1000))
    Add-Content -LiteralPath '$log' -Value '$Name end'
    $exit
}
"@
    $file = Join-Path $dir "$Name.ps1"
    Set-Content -LiteralPath $file -Value $script
    return Start-Process -FilePath $pwshPath -ArgumentList @('-NoProfile', '-File', "`"$file`"") -PassThru `
        -RedirectStandardError (Join-Path $dir "$Name.err") -RedirectStandardOutput (Join-Path $dir "$Name.out")
}

try {
    # Two at once: the turns never overlap.
    $first = Start-StandIn 'a' 2
    Wait-StandInStart 'a'
    $second = Start-StandIn 'b' 0.5
    $first.WaitForExit(); $second.WaitForExit()
    $turns = @(Get-Content -LiteralPath $log)
    $expected = @('a start', 'a end', 'b start', 'b end')
    if (($turns -join '|') -ne ($expected -join '|')) {
        $failures += "overlapping installs: $($turns -join ', '), expected $($expected -join ', ')"
    }

    # A run that dies holding the lock releases it.
    Remove-Item -LiteralPath $log
    $dead = Start-StandIn 'dead' 0 -Die
    $dead.WaitForExit()
    $after = Start-StandIn 'after' 0
    if (-not $after.WaitForExit(20000)) { $failures += 'the lock was still held after its run died' }
    elseif (@(Get-Content -LiteralPath $log) -notcontains 'after end') { $failures += 'the run after a dead one did not install' }

    # Waiting past HYPERDOT_TIMEOUT stops setup with install-busy.
    # The lock setup takes for Godot 0.0.0, which it names 0.0 (the GDScript example needs the standard build).
    $holder = Start-StandIn 'holder' 15 -Lock '0.0-stable-standard'
    Wait-StandInStart 'holder'
    $saved = $env:HYPERDOT_TIMEOUT, $env:GODOT_TOOLS_DIR, $env:GODOT_BIN, $env:HYPERDOT_INSTALLED
    $env:HYPERDOT_TIMEOUT = '2'; $env:GODOT_TOOLS_DIR = $dir; $env:GODOT_BIN = $null; $env:HYPERDOT_INSTALLED = $null
    try {
        $json = & $pwshPath -NoProfile -File (Join-Path $root 'ci/godot/hyperdot.ps1') setup -Json -Quiet `
            -Project (Join-Path $root 'examples/gdscript') -GodotVersion 0.0.0 2>$null
        $code = $LASTEXITCODE
    } finally {
        $env:HYPERDOT_TIMEOUT, $env:GODOT_TOOLS_DIR, $env:GODOT_BIN, $env:HYPERDOT_INSTALLED = $saved
    }
    $holder.Kill(); $holder.WaitForExit()
    $doc = $json | ConvertFrom-Json
    if ($code -ne 1 -or $doc.error.code -ne 'install-busy') {
        $failures += "setup behind a held lock: exit $code, code '$($doc.error.code)', expected 1 and install-busy ($($doc.error.message))"
    }

    # An install of the export templates that is stopped halfway is not taken for a finished one: the next run installs all of them.
    # The download and the unpacking are stand-ins; the first run stops at its third file.
    $install = @"
param([int]`$StopAt, [string]`$Tools = '$dir', [int]`$SlowMs)
`$ErrorActionPreference = 'Stop'
`$env:GODOT_TOOLS_DIR = `$Tools
`$env:GITHUB_ENV = `$null; `$env:GITHUB_PATH = `$null  # In CI setup would pass this stand-in on to the steps after this one.
. '$root/ci/godot/lib/Common.ps1'
. '$root/ci/godot/lib/Setup.ps1'
function Get-GodotPaths { [pscustomobject]@{ Tag = 'test'; ToolsDir = '$dir/godot-test'; Bin = '$pwshPath'; TemplatesDir = '$dir/templates/0.0.test'; TemplatesFile = 'templates.tpz'; BaseUrl = '' } }
function Save-RequiredDownload(`$Url, `$File) { Set-Content -LiteralPath `$File -Value 'zip' }
function Confirm-DownloadChecksum { }
function Expand-Zip(`$Archive, `$To) {
    `$null = New-Item -ItemType Directory -Force "`$To/templates"
    foreach (`$n in 'version.txt', 'android_debug.apk', 'linux_release.x86_64', 'web_release.zip', 'windows_release_x86_64.exe') { Set-Content -LiteralPath "`$To/templates/`$n" -Value 'new'; Start-Sleep -Milliseconds `$SlowMs }
}
`$script:Moves = 0
function Move-Item { `$script:Moves++; if (`$script:Moves -eq `$StopAt) { [Environment]::Exit(9) }; Microsoft.PowerShell.Management\Move-Item @args }
Install-GodotTools -Version '0.0' -Mono `$false -Templates
"@
    $file = Join-Path $dir 'templates.ps1'
    Set-Content -LiteralPath $file -Value $install
    $templates = Join-Path $dir 'templates/0.0.test'
    New-Item -ItemType Directory -Force $templates | Out-Null
    Set-Content -LiteralPath (Join-Path $templates 'my_own.zip') -Value 'mine'
    $null = & $pwshPath -NoProfile -File $file -StopAt 3 2>&1
    $stopped = @(Get-ChildItem -LiteralPath $templates -File | ForEach-Object Name)
    if ($LASTEXITCODE -ne 9 -or $stopped.Count -ne 3 -or $stopped -contains 'version.txt') { $failures += "a stopped install should leave two templates and no version.txt, got exit ${LASTEXITCODE}: $($stopped -join ', ')" }
    $said = & $pwshPath -NoProfile -File $file 2>&1 | Out-String
    $now = @(Get-ChildItem -LiteralPath $templates -File | ForEach-Object Name)
    if ($now.Count -ne 6 -or $now -notcontains 'version.txt') { $failures += "the next run should install all five templates and keep the user's own, got: $($now -join ', ') ($said)" }
    if (Test-Path -LiteralPath "$templates.part") { $failures += 'the folder the templates are unpacked in should be gone' }
    $said = & $pwshPath -NoProfile -File $file 2>&1 | Out-String
    if ($said -notmatch 'already installed') { $failures += "a finished install should be used as it is: $said" }

    # Two runs with tools folders of their own share the templates folder, in the user's home: they take turns there too.
    Remove-Item -LiteralPath $templates -Recurse -Force
    $runs = @(foreach ($n in 1, 2) {
        Start-Process -FilePath $pwshPath -ArgumentList @('-NoProfile', '-File', "`"$file`"", '-Tools', "`"$dir/tools$n`"", '-SlowMs', '400') -PassThru `
            -RedirectStandardError (Join-Path $dir "both$n.err") -RedirectStandardOutput (Join-Path $dir "both$n.out")
        Start-Sleep -Milliseconds 900
    })
    foreach ($run in $runs) { $run.WaitForExit() }
    $now = @(Get-ChildItem -LiteralPath $templates -File | ForEach-Object Name)
    if (@($runs | Where-Object ExitCode -ne 0).Count -or $now.Count -ne 5) { $failures += "two installs with tools folders of their own should both end well with five templates: exit $(@($runs | ForEach-Object ExitCode) -join ' and '), $($now -join ', ')" }
} finally {
    Remove-Item -Recurse -Force -LiteralPath $dir -ErrorAction SilentlyContinue
}

if ($failures) {
    foreach ($failure in $failures) { Write-Host "FAIL $failure" }
    exit 1
}
Write-Host 'Installs take turns, a dead run frees the lock, a long wait stops with install-busy, and a stopped template install is repeated'
exit 0
