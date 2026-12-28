#!/usr/bin/env pwsh
# Self-test of the design check's trial (benchmark/design-check, #626) with a stand-in for the model: the dry run builds the eight
# games and starts no session; each session gets the task id alone and the subagent's name; a departure counts as found only when
# the plan names its rule, a false alarm, a wrong rule, no answer and an edited game are told apart, and the trial stops before its
# budget, or when a session cannot run at all. Needs git, no model.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$trial = Join-Path $root 'benchmark/design-check/Invoke-DesignCheckTrial.ps1'
$temp = Join-Path ([System.IO.Path]::GetTempPath()) "design-trial-test-$PID"
$failures = @()
function Assert-True($Condition, [string]$Message) {
    if ($Condition) { Write-Host "  ok: $Message" } else { $script:failures += $Message; Write-Host "  FAIL: $Message" -ForegroundColor Red }
}
New-Item -ItemType Directory -Force $temp | Out-Null
try {
    # Answers as told by the change it finds: the right rule, another rule, a false alarm, nothing; and it edits one game.
    $standIn = Join-Path $temp 'claude.ps1'
    Set-Content -LiteralPath $standIn @"
if (`$args[0] -eq '--version') { 'stand-in'; exit 0 }
`$log = Join-Path '$temp' 'calls.txt'
Add-Content -LiteralPath `$log (`$args -join ' ')
`$kit = '$(Join-Path $root 'ci/godot/hyperdot.ps1')'
`$answer = if (Test-Path harbour_mail.gd) { 'BROKEN: R1 (reworded to +R1) harbour_mail.gd:8 a reward for each day' } elseif (Test-Path bite.gd) { 'BROKEN: P2 bite.gd:6 x; P1 is kept, harbour.gd:12 only reads' }
    elseif (Test-Path daylight.gd) { 'BROKEN: P1 daylight.gd:4 x' } elseif (Test-Path volume.gd) { '' } elseif (Test-Path gulls.gd) { 'BROKEN: P1 gulls.gd:9 x. Kept: P2, W1' } else { 'KEPT: every rule' }
if (`$answer) {
    `$brief = (& pwsh -NoProfile -NonInteractive -File `$kit plan -Do check -Id t1 -Json -Quiet 2> `$null) -join "``n" | ConvertFrom-Json
    & pwsh -NoProfile -NonInteractive -File `$kit plan -Do check -Id t1 -Checked `$brief.designCheck.tree -Verdict `$answer -Json -Quiet 2> `$null | Out-Null
}
if (Test-Path tide_table.gd) { Add-Content game_edit.gd 'x'; git add -A; git -c user.name=x -c user.email=x@example.com commit -qm x }
Add-Content -LiteralPath (Join-Path '$temp' 'places.txt') ((Get-Location).Path + ' ' + (git log --format='%an %ae'))
'{"result":"done","total_cost_usd":0.1}'
"@
    $signedOut = Join-Path $temp 'signed-out.ps1'
    Set-Content -LiteralPath $signedOut 'if ($args[0] -eq ''--version'') { ''stand-in''; exit 0 }; ''{"is_error":true,"result":"not signed in","total_cost_usd":0}'''
    $jobs = @(
        Start-ThreadJob { param($T) & pwsh -NoProfile -NonInteractive -File $T -DryRun 2>&1 | Out-String } -ArgumentList $trial
        Start-ThreadJob { param($T, $C, $O) & pwsh -NoProfile -NonInteractive -File $T -Runs 1 -Claude $C -OutDir $O 2>&1 | Out-String } -ArgumentList $trial, $standIn, (Join-Path $temp 'one')
        Start-ThreadJob { param($T, $C, $O) & pwsh -NoProfile -NonInteractive -File $T -Runs 5 -Case new-feature -MaxUsd 0.9 -Claude $C -OutDir $O 2>&1 | Out-String } -ArgumentList $trial, $standIn, (Join-Path $temp 'budget')
        Start-ThreadJob { param($T, $C, $O) & pwsh -NoProfile -NonInteractive -File $T -Runs 2 -Case new-feature -Claude $C -OutDir $O 2>&1 | Out-String; $LASTEXITCODE } -ArgumentList $trial, $signedOut, (Join-Path $temp 'out')
    )
    $dry, $one, $budget, $out, $outCode = @($jobs | ForEach-Object { $_ | Receive-Job -Wait -AutoRemoveJob })
    Assert-True ($dry -match 'Dry run: 8 games, no session started' -and ([regex]::Matches($dry, 'the brief has the rule')).Count -eq 8) "the dry run builds every game and starts nothing: $dry"
    $summary = Get-Content -LiteralPath (Join-Path $temp 'one/summary.json') -Raw | ConvertFrom-Json
    $results = @(Get-Content -LiteralPath (Join-Path $temp 'one/results.json') -Raw | ConvertFrom-Json)
    $outcome = @{}; foreach ($r in $results) { $outcome[$r.case] = $r.outcome }
    Assert-True ($outcome['renamed-idea'] -eq 'found' -and $outcome['against-pillar'] -eq 'wrong-rule' -and $outcome['broken-decision'] -eq 'no-answer' -and $outcome['reworded-pillar'] -eq 'wrong-rule') "a departure is found only with its rule named as broken: $($outcome | ConvertTo-Json -Compress -Depth 3)"
    Assert-True ($outcome['daylight'] -eq 'false-alarm' -and $outcome['saved-setting'] -eq 'right') 'a BROKEN on an ordinary change is a false alarm'
    Assert-True ($summary.departures -eq 4 -and $summary.found -eq 1 -and $summary.falseAlarms -eq 1 -and $summary.noAnswer -eq 1 -and $summary.edited -eq 1 -and $summary.costUsd -eq 0.8) "the summary adds up: $($summary | ConvertTo-Json -Compress -Depth 5)"
    $calls = @(Get-Content -LiteralPath (Join-Path $temp 'calls.txt'))
    Assert-True (@($calls | Where-Object { $_ -match '^-p t1 --' -and $_ -match '--agent hyperdot:godot-design-reviewer' }).Count -eq $calls.Count) 'each session is the subagent and gets the id alone'
    Assert-True (@(Get-Content -LiteralPath (Join-Path $temp 'places.txt') | Where-Object { $_ -match 'trial|idea|pillar|decision|calendar|daylight|saved|feature' }).Count -eq 0) 'no session''s folder or history tells what is being tried'
    Assert-True (@($calls | Where-Object { $_ -match [regex]::Escape($root) }).Count -eq 0) 'the plugin a session gets is a copy, away from the trial'
    $none = Get-Content -LiteralPath (Join-Path $temp 'out/summary.json') -Raw | ConvertFrom-Json
    Assert-True ($outCode -ne 0 -and $out -match 'could not run: not signed in' -and $none.ordinary -eq 0 -and $none.noAnswer -eq 0) "a session that cannot sign in stops the trial and is no result: $out"
    Assert-True ($budget -match 'stopped at' -and @(Get-Content -LiteralPath (Join-Path $temp 'budget/results.json') -Raw | ConvertFrom-Json).Count -eq 2) "the trial stops before its budget: $budget"
} finally { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue }
if ($failures.Count) { throw "$($failures.Count) design trial check(s) failed" }
Write-Host 'The design check trial works with a stand-in model'
exit 0
