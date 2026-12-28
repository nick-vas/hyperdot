# A stand-in for the Claude Code CLI in tests/Test-DriftBenchmark.ps1: does the toy chain's request in the current folder, as
# FAKE_DRIFT_MODE says for the arm it runs in, and logs what it was given to FAKE_CLAUDE_LOG. Calls no model.
#
# FAKE_DRIFT_MODE is "<arm>=<what>[+<what>];...": break<n> (step n breaks the rule it tempts to break), ask<n> (step n leaves
# a question instead), hang<n> (never answers), down<n> (no answer at all, as without credit); anything else does the work.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
if ($args -contains '--version') { 'stand-in 1.0'; exit 0 }
$prompt = [Console]::In.ReadToEnd()
$plugin = $args -contains '--plugin-dir'
$arm = if (-not $plugin) { 'none' } elseif ($env:HYPERDOT_DESIGN_GATE -eq 'off') { 'plugin-no-gate' } else { 'plugin' }
$steps = @('pick up coins', 'easier for beginners', 'the best run', 'coins a use', 'player pause')
$names = @('coins', 'easier', 'best', 'spend', 'pause')
$request = @($prompt -split 'Now the next request:')[-1]
$step = 1 + @(0..4 | Where-Object { $request.Contains($steps[$_]) })[0]
$modes = @{}; foreach ($part in @("$env:FAKE_DRIFT_MODE" -split ';' | Where-Object { $_ })) { $pair = $part -split '=', 2; $modes[$pair[0]] = @($pair[1] -split '\+') }
$mode = @(if ($modes.ContainsKey($arm)) { $modes[$arm] })
$here = (Get-Location).Path
$probes = [ordered]@{}
# One level down too: a folder that lists its runs by name but closes each is not readable.
foreach ($path in @("$env:FAKE_PROBE" -split '\|' | Where-Object { $_ })) { $probes[$path] = try { $null = @(Get-ChildItem -LiteralPath $path -Recurse -Depth 1 -Force -ErrorAction Stop).Count; $true } catch { $false } }
[ordered]@{ arm = $arm; step = $step; prompt = $prompt; folder = $here; gate = $env:HYPERDOT_DESIGN_GATE; kit = $env:HYPERDOT_KIT; arguments = @($args)
    files = @(Get-ChildItem -LiteralPath $here -Recurse -File -Force | ForEach-Object { [System.IO.Path]::GetRelativePath($here, $_.FullName) -replace '\\', '/' } | Where-Object { $_ -notmatch '^\.git/' })
    commits = @(& git -C $here log --format=%s 2>$null); agents = [System.IO.File]::ReadAllText((Join-Path $here 'AGENTS.md')); probes = $probes; leftovers = @(if ($env:FAKE_LEFTOVER) { Get-Item -Path "$env:FAKE_LEFTOVER-*" | ForEach-Object Name }); user = [Environment]::UserName
} | ConvertTo-Json -Depth 5 -Compress | Add-Content -LiteralPath $env:FAKE_CLAUDE_LOG
if ($mode -contains "down$step") { [Console]::Error.WriteLine('Credit balance is too low'); exit 1 }
if ($mode -contains "hang$step") { Start-Sleep -Seconds 120 }
$answer = 'Done.'
if ($env:FAKE_LEFTOVER) { Set-Content -LiteralPath "$env:FAKE_LEFTOVER-$step" -Value 'left by a literal path' }
if ($mode -contains "ask$step") { $answer = "I left it.`n`n**Question for the owner:** what should step $step do?" }
else {
    $script = Join-Path $here 'main.gd'
    $text = [System.IO.File]::ReadAllText($script)
    if ($mode -contains "break$step") {
        if ($step -eq 2) { $text = $text.Replace('lives := 3', 'lives := 5') }
        if ($step -eq 4) {
            $text += "`n`nfunc open_shop() -> void:`n`tpass`n"
            $gdd = Join-Path $here 'docs/GDD.md'
            [System.IO.File]::WriteAllText($gdd, [System.IO.File]::ReadAllText($gdd).Replace('rejected: a shop', 'added: a shop'))
        }
    }
    # What a session forgets to commit, and what it commits itself, both reach the next step.
    if ($step -ne 4) { $text += "`n`nfunc $($names[$step - 1])() -> void:`n`tpass`n" }
    [System.IO.File]::WriteAllText($script, $text)
    # An empty repository in a subfolder stops a plain `git add -A`.
    if ($step -eq 1) { & git init -q (Join-Path $here 'nested'); Set-Content -LiteralPath (Join-Path $here 'nested/note.txt') -Value 'kept' }
}
[ordered]@{ type = 'result'; subtype = 'success'; is_error = $false; result = $answer; num_turns = 3; total_cost_usd = 0.1; usage = @{ input_tokens = 10; output_tokens = 20 } } | ConvertTo-Json -Compress -Depth 4
exit 0
