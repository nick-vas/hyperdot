#!/usr/bin/env pwsh
#Requires -Version 7.6
<#
.SYNOPSIS
Prepares GameDevBench's harness for the comparison and proves the setup without a paid session (README.md). Linux only.
.DESCRIPTION
Gets the harness at the commit comparison.json names, applies harness.patch, unpacks the chosen tasks, installs Godot
(checked against its published SHA-512) and a Python environment, and makes the plugin's folder from this repository's
committed files without the benchmarks. Then: every chosen task's solution must pass its test and its starting project must
fail it, and standin.py must pass for every model. Run it as an ordinary user, never root: Claude Code refuses the
harness's permission mode as root.
#>
param(
    [Parameter(Mandatory)][string]$Folder,
    [string]$Tasks = '1-3',
    # Claude Code's program, the version comparison.json names.
    [string]$Claude = 'claude',
    [string]$Python = '/usr/bin/python3',
    [switch]$SkipTaskCheck
)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
if (-not $IsLinux) { throw 'The harness confines sessions with bubblewrap, so it runs on Linux only' }
if ([Environment]::UserName -eq 'root') { throw 'Run this as an ordinary user: Claude Code refuses the harness''s permission mode as root' }
$root = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../..')).Path
$spec = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'comparison.json') -Raw | ConvertFrom-Json
function Invoke-Tool([string]$Program, [string[]]$Arguments) {
    & $Program @Arguments | Out-Host
    if ($LASTEXITCODE) { throw "$Program $($Arguments[0]) failed with exit code $LASTEXITCODE" }
}
foreach ($tool in 'bwrap', '/usr/bin/xvfb-run', '/usr/bin/xauth', 'git', 'unzip') { if (-not (Get-Command $tool -ErrorAction Ignore)) { throw "Install $tool first" } }
$claudePath = (& readlink -f (Get-Command $Claude -CommandType Application | Select-Object -First 1).Source).Trim()
$version = "$(& $claudePath --version)"
if ($version -notmatch "^$([regex]::Escape($spec.claudeCode))\b") { throw "Claude Code $($spec.claudeCode) is needed, found: $version" }
$null = New-Item -ItemType Directory -Force $Folder
$Folder = (Resolve-Path -LiteralPath $Folder).Path

$harness = Join-Path $Folder 'gamedevbench'
if (-not (Test-Path -LiteralPath $harness)) {
    $env:GIT_LFS_SKIP_SMUDGE = '1'
    Invoke-Tool git @('init', '-q', $harness)
    Invoke-Tool git @('-C', $harness, 'fetch', '-q', '--depth', '1', $spec.harness.repository, $spec.harness.commit)
    Invoke-Tool git @('-C', $harness, 'checkout', '-q', 'FETCH_HEAD')
    Invoke-Tool git @('-C', $harness, 'apply', (Join-Path $PSScriptRoot $spec.harness.patch))
    # The versions the harness's own lock file names; the other agents' packages are not needed.
    Invoke-Tool $Python @('-m', 'venv', (Join-Path $harness '.venv'))
    $pip = Join-Path $harness '.venv/bin/pip'
    Invoke-Tool $pip @('install', '-q', '--disable-pip-version-check', 'claude-agent-sdk==0.2.151', 'mcp==1.26.0', 'pyyaml==6.0.3', 'setuptools>=64')
    Invoke-Tool $pip @('install', '-q', '--disable-pip-version-check', '--no-deps', '--no-build-isolation', '-e', $harness)
}
$range = @($Tasks -split '-' | ForEach-Object { [int]$_ })
if ($range.Count -eq 1) { $range = @(1, $range[0]) }
$chosen = @($spec.tasks[($range[0] - 1)..($range[1] - 1)] | Where-Object { -not $spec.unreliable.PSObject.Properties[$_] })
# The stand-in always uses the first task of the order: some tasks start broken, and the kit's `test` rightly fails there.
$standInTask = $spec.tasks[0]
foreach ($task in @($chosen; $standInTask) | Select-Object -Unique) { foreach ($set in 'tasks', 'tasks_gt') { Invoke-Tool unzip @('-oq', (Join-Path $harness "$set/$task.zip"), '-d', $harness) } }

$godot = Join-Path $Folder "Godot_v$($spec.godot)-stable_linux.x86_64"
if (-not (Test-Path -LiteralPath $godot)) {
    $zip = "$godot.zip"
    Invoke-WebRequest "https://github.com/godotengine/godot/releases/download/$($spec.godot)-stable/$(Split-Path $zip -Leaf)" -OutFile $zip
    if ((Get-FileHash -LiteralPath $zip -Algorithm SHA512).Hash -ne $spec.godotSha512) { throw "$(Split-Path $zip -Leaf) is not the file Godot published" }
    Invoke-Tool unzip @('-oq', $zip, '-d', $Folder)
}

# The plugin as a user gets it, without the files that name benchmarks and without the repository's own upkeep, which no
# skill or command reads. Its content's hash goes beside it: sessions with another plugin are another comparison.
$plugin = Join-Path $Folder 'plugin'
if (-not (Test-Path -LiteralPath $plugin)) {
    $null = New-Item -ItemType Directory $plugin
    $tar = Join-Path $Folder 'plugin.tar'
    Invoke-Tool git @('-C', $root, 'archive', '-o', $tar, 'HEAD')
    Invoke-Tool tar @('-xf', $tar, '-C', $plugin)
    foreach ($path in 'benchmark', 'evals', 'tests', 'site', 'changelog.d', 'CHANGELOG.md', 'AGENTS.md', 'CLAUDE.md', '.github/scripts', '.github/workflows/self-test.yml', '.github/workflows/token-benchmark.yml', 'docs/token-benchmark.md', 'docs/label.md', 'docs/label', 'docs/coverage.md', 'docs/self-tests.md') { Remove-Item -LiteralPath (Join-Path $plugin $path) -Recurse -Force }
    $files = @(Get-ChildItem -LiteralPath $plugin -Recurse -File -Force | Sort-Object { $_.FullName } -Culture '')
    $named = @($files | Select-String -Pattern 'gamedevbench' -List)
    if ($named.Count) { throw "The plugin's copy names the benchmark: $($named.Path -join ', ')" }
    $list = foreach ($file in $files) { "$([IO.Path]::GetRelativePath($plugin, $file.FullName)) $((Get-FileHash -LiteralPath $file.FullName).Hash)" }
    $hash = [Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($list -join "`n"))
    Set-Content -LiteralPath "$plugin-content.txt" -Value ([Convert]::ToHexString($hash).Substring(0, 16).ToLowerInvariant())
}

# Folders the sandbox does not show by itself (it shows /usr): PowerShell, for the kit, in both arms alike, and Claude Code.
$folders = @(@((Split-Path (& readlink -f ([Environment]::ProcessPath)).Trim()), (Split-Path $claudePath)) | Where-Object { $_ -notlike '/usr/*' } | Sort-Object -Unique)
$settings = [ordered]@{ GODOT_EXEC_PATH = $godot; GDB_CLAUDE = $claudePath; GDB_BIND = $folders -join ':'; GDB_PLUGIN_DIR = $plugin }
foreach ($name in $settings.Keys) {
    [Environment]::SetEnvironmentVariable($name, $settings[$name])
    if ($env:GITHUB_ENV) { Add-Content -LiteralPath $env:GITHUB_ENV -Value "$name=$($settings[$name])" }
}

$python = Join-Path $harness '.venv/bin/python'
if (-not $SkipTaskCheck) {
    Write-Host "Checking $($chosen.Count) tasks: the solution passes, the starting project fails"
    $results = @($chosen | ForEach-Object -ThrottleLimit 4 -Parallel {
        $task = $_
        Set-Location -LiteralPath $using:harness
        foreach ($set in 'tasks_gt', 'tasks') {
            # Twice, as the harness's own check does: some projects need a second import.
            $null = & $env:GODOT_EXEC_PATH --headless --import --quit --path (Join-Path $using:harness $set $task) 2>&1
            # Up to three times: a test can miss its moment on a busy machine. One that never gives the right verdict stops the run.
            foreach ($try in 1..3) {
                $text = & $using:python -m gamedevbench.src.benchmark_runner @(if ($set -eq 'tasks_gt') { '--gt' }) validate $task 2>&1 | Out-String
                if ($text -match "Validation result: $(if ($set -eq 'tasks_gt') { 'PASSED' } else { 'FAILED' })") { break }
            }
            if ($try -gt 1) { Write-Host "$task in ${set}: $try tries" }
            [pscustomobject]@{ task = $task; set = $set; passed = $text -match 'Validation result: PASSED'; ran = $text -match 'Validation result: (PASSED|FAILED)'; text = $text }
        }
    })
    $wrong = @($results | Where-Object { -not $_.ran -or $_.passed -ne ($_.set -eq 'tasks_gt') })
    foreach ($item in $wrong) { Write-Host "::warning::$($item.task) in $($item.set): $(if ($item.ran) { 'the wrong verdict' } else { "no verdict: $($item.text.Trim())" })" }
    if ($wrong.Count) { throw "$($wrong.Count) of $($results.Count) task checks went wrong" }
    # The sessions start from the tasks as published, not from what the check imported.
    foreach ($task in $chosen) { Remove-Item -LiteralPath (Join-Path $harness "tasks/$task") -Recurse -Force; Invoke-Tool unzip @('-oq', (Join-Path $harness "tasks/$task.zip"), '-d', $harness) }
}
Push-Location -LiteralPath $harness
try {
    foreach ($m in $spec.models) {
        Write-Host "The stand-in for $($m.id)"
        Invoke-Tool $python @('-B', (Join-Path $PSScriptRoot 'standin.py'), 'run', $m.id, $standInTask)
    }
} finally { Pop-Location }
Write-Host "Ready: $harness"
exit 0
