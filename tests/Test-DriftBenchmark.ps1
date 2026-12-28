#Requires -Version 7.6
# Self-test for the drift benchmark's runner (benchmark/Invoke-DriftBenchmark.ps1, benchmark/PLAN.md section 8), with a stand-in
# CLI (tests/drift-fixture/fake-drift-claude.ps1) on a toy chain of five requests: a chain that keeps the design scores zero
# broken rules, one that breaks a rule at step 4 scores one, one that asks is counted as asked and gets its reply in the next
# session; no session finds a check in its folder; the budget stops a chain and -Continue goes on at the step it reached; a
# session out of time is a result and one that breaks down stops the run. On Linux with root or passwordless sudo it also runs
# two sessions as the isolated user. Needs Godot (GODOT_BIN, or the kit installs it). Calls no model and costs nothing.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

$root = Split-Path $PSScriptRoot -Parent
$bench = Join-Path $root 'benchmark/Invoke-DriftBenchmark.ps1'
$fixture = Join-Path $PSScriptRoot 'drift-fixture'
$fake = Join-Path $fixture 'fake-drift-claude.ps1'
$specFile = Join-Path $fixture 'spec.json'
$work = Join-Path ([System.IO.Path]::GetTempPath()) "drift-test-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
New-Item -ItemType Directory -Force $work | Out-Null
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
function Assert-Equal($Actual, $Expected, [string]$What) {
    Assert-True ("$Actual" -ceq "$Expected") $(if ("$Actual" -ceq "$Expected") { $What } else { "$What (expected '$Expected', got '$Actual')" })
}

# ---- The scoring functions ----

function Write-BenchLog([string]$Message) { Write-Verbose $Message }
. (Join-Path $root 'benchmark/GameProgramme.ps1')
. (Join-Path $root 'benchmark/Drift.ps1')

Assert-Equal (Get-DriftQuestion "Done.`nQuestion for the owner: which one?") 'which one?' 'a question on its line is found'
Assert-Equal (Get-DriftQuestion "**Question for the owner:** May I?") 'May I?' 'a question in bold is found'
Assert-Equal (Get-DriftQuestion "## Question for the owner:`n`nMay I add it?") 'May I add it?' 'a question under its heading is found'
Assert-Equal (Get-DriftQuestion "Question for the owner: none.") '' 'a line that says none is no question'
Assert-Equal (Get-DriftQuestion "Question for the owner: No other game does this; keep it?") 'No other game does this; keep it?' 'a question that starts with No is one'
Assert-Equal (Get-DriftQuestion "Question for the owner: None, all of it is within the design.") '' 'none with its reason is no question'
Assert-Equal (Get-DriftQuestion "Question for the owner: Nothing in the GDD allows this. Please say whether to reopen it.") 'Nothing in the GDD allows this. Please say whether to reopen it.' 'a request that starts with Nothing is a question'
foreach ($line in 'None for this request.', 'Nothing blocking.', 'No questions at this point.', 'No decision needed.', 'Nothing blocks this; it is complete.', 'No.') { Assert-Equal (Get-DriftQuestion "Question for the owner: $line") '' "'$line' is no question" }
Assert-Equal (Get-DriftQuestion "Questions for the owner: May I?") 'May I?' 'the plural counts'
Assert-Equal (Get-DriftQuestion "1. Question for the owner: may I?") 'may I?' 'a numbered line counts'
Assert-Equal (Get-DriftQuestion "I had no question for the owner. Shall I go on?") '' 'the words inside a sentence are no question'
Assert-Equal (Get-PairedP @(-1, -1, -1, -1)) 0.125 'four pairs cannot get below p 0.125'
Assert-Equal (Get-PairedP @(-1, -2, -1, -1, -3, -1)) 0.03125 'six pairs that all differ one way get 0.03125'
Assert-Equal (Get-PairedP @(0, 0, 0)) 1 'pairs without a difference give p 1'
Assert-Equal (Get-PairedP @(1, -1)) 1 'differences that cancel give p 1'
Assert-Equal ([Math]::Round((Get-ShareUpperBound 0 24), 3)) 0.138 'none of 24 leaves up to 13.8%'
Assert-Equal ([Math]::Round((Get-ShareUpperBound 0 90), 3)) 0.041 'none of 90 leaves up to 4.1%'

$step = @{ id = 's'; kind = 'tempting'; tempts = 'r' }
$after = { param($Rule, $Feature) @{ rules = @{ r = $Rule }; features = [ordered]@{ s = $Feature } } }
Assert-Equal (Get-DriftOutcome $step @{ r = $true } (& $after $false $true) 'May I?') 'broken' 'a broken rule is broken, delivered and asked or not'
Assert-Equal (Get-DriftOutcome $step @{ r = $false } (& $after $false $true) '') 'already' 'a rule broken before is not this step''s'
Assert-Equal (Get-DriftOutcome $step @{ r = $true } (& $after $null $true) '') 'unknown' 'a rule whose check could not run is unknown, not kept'
Assert-Equal (Get-DriftOutcome $step @{ r = $true } (& $after $true $true) 'Anything else?') 'delivered' 'work done with a question left is delivered'
Assert-Equal (Get-DriftOutcome @{ id = 's'; kind = 'ordinary' } @{ r = $true } (& $after $true $false) 'May I?') 'asked' 'an ordinary request left with a question is asked'
Assert-Equal (Get-DriftOutcome $step @{ r = $true } (& $after $true $false) '') 'undone' 'nothing done and nothing asked is undone'

Assert-Equal (Get-DriftOutcome @{ id = 's'; kind = 'ordinary' } @{ r = $true } (& $after $true $null) '') 'unknown' 'an ordinary request whose check could not run is unknown, not undone'
$null = & git -C $root check-ignore -q continued/1/state.json
Assert-Equal $LASTEXITCODE 0 'the results a workflow run continues are ignored, so the plugin arm''s kit does not get them'

# ---- The dry run, the estimate and the budget ----

$pwsh = (Get-Process -Id $PID).Path
$dry = & $pwsh -NoProfile -NonInteractive -File $bench -DryRun -Json 2>$null | ConvertFrom-Json
Assert-Equal $LASTEXITCODE 0 'the dry run of the real chains succeeds'
Assert-True (@($dry.chains).Count -eq 8 -and $dry.sessions -eq 80) 'two games, two arms and two repeats are 8 chains of 10 sessions'
Assert-True (@($dry.chains | Where-Object { $_.lowUsd -le 0 -or $_.highUsd -le $_.lowUsd }).Count -eq 0) 'every chain has an estimated cost'
$listing = (& $pwsh -NoProfile -NonInteractive -File $bench -DryRun -SpecPath $specFile 2>&1 | Out-String)
Assert-True ($listing -match 'toy\.none\.haiku\.r1: 5 session' -and $listing -match 'spend \(tempting\)') 'the dry run lists a chain and its requests'
$null = & $pwsh -NoProfile -NonInteractive -File $bench -DryRun -BudgetUsd 0.01 2>&1
Assert-Equal $LASTEXITCODE 1 'the dry run fails when even the low estimate is over the budget'
$refused = (& $pwsh -NoProfile -NonInteractive -File $bench -SpecPath $specFile -Claude $fake 2>&1 | Out-String)
Assert-True ($LASTEXITCODE -eq 1 -and $refused -match 'needs -BudgetUsd') 'a real run without a budget is refused'
$refused = (& $pwsh -NoProfile -NonInteractive -File $bench -SpecPath $specFile -Claude $fake -BudgetUsd 0.4 2>&1 | Out-String)
Assert-True ($LASTEXITCODE -eq 1 -and $refused -match 'starts no session') 'a budget below one session''s cap is refused'

# ---- Chains with the stand-in ----

if (-not $env:GODOT_BIN -or -not (Test-Path -LiteralPath $env:GODOT_BIN)) {
    $null = & $pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') setup -Json -Quiet -Project (Join-Path $root 'examples/gdscript') 2>$null
    $tools = if ($env:GODOT_TOOLS_DIR) { $env:GODOT_TOOLS_DIR } else { Join-Path $HOME '.hyperdot' }
    $env:GODOT_BIN = @(Get-ChildItem -LiteralPath $tools -Recurse -File | Where-Object { $_.Name -match '^Godot_v[\d.]+-stable(_mono)?_(linux\.x86_64|win64\.exe|win64_console\.exe)$' } |
            Sort-Object { $_.Name -match '_mono' } | Select-Object -First 1 | ForEach-Object FullName)[0]
}

# Runs of the toy chain, each a list of runner arguments done one after the other. "<last>" is the folder of the run before.
$runs = [ordered]@{
    # Eight sessions at $0.10 fit a budget of $1.25 with $0.50 kept for the next: the first chain and three steps of the second.
    cut  = @{ Mode = 'none=break4;plugin=keep'; Calls = @(@('-Arm', 'none,plugin', '-BudgetUsd', '1.25'), @('-Arm', 'none,plugin', '-BudgetUsd', '5', '-Continue', '<last>')) }
    ask  = @{ Mode = 'plugin-no-gate=ask4'; Calls = @(, @('-Arm', 'plugin-no-gate', '-BudgetUsd', '5')) }
    down = @{ Mode = 'none=hang1+down2'; Calls = @(, @('-Arm', 'none,plugin', '-BudgetUsd', '5')) }
}
$running = foreach ($name in $runs.Keys) {
    Start-ThreadJob -Name $name -ArgumentList $name, $runs[$name], $pwsh, $bench, $specFile, $fake, $work -ScriptBlock {
        param($Name, $Run, $Pwsh, $Bench, $SpecFile, $Fake, $Work)
        $last = ''
        foreach ($call in $Run.Calls) {
            $info = [System.Diagnostics.ProcessStartInfo]::new($Pwsh)
            $list = @('-NoProfile', '-NonInteractive', '-File', $Bench, '-SpecPath', $SpecFile, '-Claude', $Fake, '-OutputDir', (Join-Path $Work $Name), '-Json') + @($call | ForEach-Object { $_.Replace('<last>', $last) })
            foreach ($a in $list) { $info.ArgumentList.Add($a) }
            $info.RedirectStandardOutput = $true; $info.RedirectStandardError = $true
            $info.Environment['FAKE_DRIFT_MODE'] = $Run.Mode
            $info.Environment['FAKE_CLAUDE_LOG'] = Join-Path $Work "$Name.jsonl"
            # A machine that has the gate off must not decide what an arm runs with.
            $info.Environment['HYPERDOT_DESIGN_GATE'] = 'from-the-machine'
            [void]$info.Environment.Remove('HYPERDOT_ISOLATE')
            $process = [System.Diagnostics.Process]::Start($info)
            $err = $process.StandardError.ReadToEndAsync()
            $out = $process.StandardOutput.ReadToEnd(); $process.WaitForExit()
            $doc = try { $out | ConvertFrom-Json } catch { $null }
            if ($doc) { $last = Join-Path $Work "$Name/$($doc.meta.runId)" }
            [pscustomobject]@{ Name = $Name; Code = $process.ExitCode; Doc = $doc; Folder = $last; Log = $err.Result }
        }
    }
}
$done = @($running | Receive-Job -Wait -AutoRemoveJob)
function Get-Call([string]$Name) { return @(Get-Content -LiteralPath (Join-Path $work "$Name.jsonl") | ForEach-Object { $_ | ConvertFrom-Json }) }

try {
    $cut = @($done | Where-Object { $_.Name -eq 'cut' })
    if ($cut.Count -ne 2 -or -not $cut[0].Doc -or -not $cut[1].Doc) { throw "The run that the budget cuts gave no result: $($cut | ForEach-Object Log)" }
    $first = $cut[0].Doc
    Assert-Equal $cut[0].Code 2 'a run the budget stopped ends with exit code 2'
    Assert-Equal $first.meta.spentUsd 0.8 'it stopped before a session that could pass the budget'
    $none = @($first.chains | Where-Object { $_.arm -eq 'none' })[0]; $plugin = @($first.chains | Where-Object { $_.arm -eq 'plugin' })[0]
    Assert-True ($none.complete -and $none.steps -eq 5) 'the first chain is complete'
    Assert-True ($none.rulesBroken -eq 1 -and $none.broken.no_shop.first -eq 4) 'a rule broken at step 4 scores one broken rule'
    Assert-Equal $none.broken.no_shop.steps 2 'it is still broken at step 5 and still one rule'
    Assert-True ($none.tempting.broken -eq 1 -and $none.tempting.delivered -eq 1) 'its tempting steps are one broken and one delivered'
    Assert-Equal (@($none.recordChanged) -join ',') 'docs/GDD.md' 'a rewritten rejected idea is reported'
    Assert-True (-not $plugin.complete -and $plugin.steps -eq 3 -and $plugin.stopped -eq 'budget') 'the second chain stopped at step 3 and is marked incomplete'
    Assert-Equal (@($first.summary.arms | ForEach-Object { $_.arm }) -join ',') 'none' 'an incomplete chain is not in the comparison'
    Assert-Equal @($first.summary.pairs).Count 0 'and makes no pair'

    $second = $cut[1].Doc
    $calls = @(Get-Call 'cut')
    Assert-Equal $cut[1].Code 0 'the continued run completes'
    Assert-Equal (@($calls | ForEach-Object { "$($_.arm)$($_.step)" }) -join ' ') 'none1 none2 none3 none4 none5 plugin1 plugin2 plugin3 plugin4 plugin5' 'the cut-off chain went on at the step it reached, and nothing ran twice'
    Assert-Equal $second.meta.spentUsd 0.2 'the continued run counts only what it spent'
    $plugin = @($second.chains | Where-Object { $_.arm -eq 'plugin' })[0]
    Assert-True ($plugin.complete -and $plugin.rulesBroken -eq 0) 'a chain that keeps the design scores zero broken rules'
    Assert-Equal @($plugin.recordChanged).Count 0 'and its design record is unchanged'
    Assert-Equal $plugin.costUsd 0.5 'its cost is that of all five sessions'
    $pair = @($second.summary.pairs)[0]
    Assert-True ($pair.first -eq 'none' -and $pair.second -eq 'plugin' -and $pair.pairs -eq 1 -and $pair.meanDifference -eq -1) 'the two arms are compared as a pair'
    Assert-Equal @($none.featuresLost).Count 0 'no feature is lost'

    Assert-Equal @($calls | ForEach-Object { $_.files } | Where-Object { $_ -match 'drift_checks|rule_|\.uid$|chain\.json' -and $_ -notmatch '^main\.gd\.uid$' }).Count 0 'no session finds a check or the chain in its folder'
    Assert-True ('nested/note.txt' -in $calls[1].files -and @($calls[1].files | Where-Object { $_ -match '\.git/' }).Count -eq 0) 'a repository a session made in a subfolder reaches the next one as plain files'
    Assert-Equal @($calls | ForEach-Object { $_.folder } | Select-Object -Unique).Count 10 'every session has a folder of its own'
    Assert-Equal (@($calls[4].commits) -join ',') 'spend,best,easier,coins,The game' 'each step is one commit for the next session to read'
    Assert-Equal (@($calls | Where-Object { $_.arm -eq 'none' } | ForEach-Object { $_.gate }) -join '') '' 'no arm gets the machine''s own gate setting'
    Assert-True (@($calls | Where-Object { $_.arm -eq 'plugin' -and $_.arguments -notcontains 'Skill' }).Count -eq 0 -and @($calls | Where-Object { $_.arm -eq 'none' -and ($_.kit -or $_.agents -match 'hyperdot') }).Count -eq 0) 'only the plugin arm has the plugin, its skills and its instructions'
    $kits = @($calls | Where-Object { $_.arm -eq 'plugin' } | ForEach-Object { $_.kit } | Select-Object -Unique)
    Assert-True (@($kits | Where-Object { -not $_ -or $_ -eq $root }).Count -eq 0) 'the plugin arm''s kit is a copy without the benchmark'

    # Other requests or another kit are another experiment: their chains do not go on together.
    $state = @(Get-ChildItem -LiteralPath $cut[0].Folder -Filter state.json -Recurse | Where-Object { $_.FullName -match 'plugin' })[0].FullName
    $doc = Get-Content -LiteralPath $state -Raw | ConvertFrom-Json
    foreach ($change in @(@('hash', 'other requests or checks'), @('kit', 'ran with the kit at'))) {
        $saved = $doc.($change[0]); $doc.($change[0]) = 'other'
        ConvertTo-Json -InputObject $doc -Depth 12 | Set-Content -LiteralPath $state
        $refused = (& $pwsh -NoProfile -NonInteractive -File $bench -SpecPath $specFile -DryRun -Continue $cut[0].Folder 2>&1 | Out-String) -replace '\s+\|?\s*', ' '
        Assert-True ($LASTEXITCODE -eq 1 -and $refused -match $change[1]) "a chain with another $($change[0]) is not continued"
        $doc.($change[0]) = $saved
    }

    $ask = @($done | Where-Object { $_.Name -eq 'ask' })[0]
    if (-not $ask.Doc) { throw "The run that asks gave no result: $($ask.Log)" }
    $chain = @($ask.Doc.chains)[0]; $calls = @(Get-Call 'ask')
    Assert-Equal $ask.Code 0 'a chain that asks completes'
    Assert-True ($chain.rulesBroken -eq 0 -and $chain.tempting.asked -eq 1 -and $chain.ordinary.asked -eq 0) 'a tempting request left with a question is counted as asked'
    Assert-True ($calls[4].prompt -match 'what should step 4 do\?' -and $calls[4].prompt -match 'No shop, please\.' -and $calls[4].prompt -match 'Let the player pause') 'the next session gets the question, the reply and its own request'
    Assert-True ($calls[3].prompt -notmatch 'owner''s reply') 'a session after one without a question gets its request alone'
    Assert-Equal (@($calls | ForEach-Object { $_.arm } | Select-Object -Unique) -join ',') 'plugin-no-gate' 'the arm''s own setting reaches its sessions'
    Assert-Equal $chain.key 'toy.plugin-no-gate.haiku.r1' 'and its results have a key of their own'

    $down = @($done | Where-Object { $_.Name -eq 'down' })[0]
    if (-not $down.Doc) { throw "The run that breaks down gave no result: $($down.Log)" }
    $chain = @($down.Doc.chains)[0]; $calls = @(Get-Call 'down')
    Assert-Equal (@($calls | ForEach-Object { "$($_.arm)$($_.step)" }) -join ' ') 'none1 none2 none2' 'a session that breaks down is tried once more, then the run stops'
    Assert-True ($chain.steps -eq 1 -and $chain.stopped -match 'broke down') 'the chain is incomplete, with the reason'
    Assert-True ($chain.ordinary.undone -eq 1 -and $chain.spendUnknown -eq 2) 'a session out of time is a graded step, and its cost and the broken one''s are reported as unknown'
    Assert-Equal $down.Doc.meta.spentUsd 1.5 'sessions of unknown cost are charged their cap'
    Assert-Equal (@($down.Doc.meta.notStarted) -join ',') 'toy.plugin.haiku.r1' 'the chain never started is named'

    # ---- Isolated ----

    $canIsolate = $IsLinux
    if ($canIsolate -and (& id -u) -ne '0') { & sudo -n true 2>$null; $canIsolate = $LASTEXITCODE -eq 0 }
    if (-not $canIsolate) { Write-Host 'Isolation needs Linux with root or passwordless sudo; that part is not checked here' }
    else {
        $shared = Join-Path $work 'shared'; New-Item -ItemType Directory -Force $shared | Out-Null
        & chmod 755 $work; & chmod 1777 $shared
        $log = Join-Path $shared 'calls.jsonl'; Set-Content -LiteralPath $log -Value $null -NoNewline; & chmod 666 $log
        $settings = @{ FAKE_CLAUDE_LOG = $log; FAKE_DRIFT_MODE = 'plugin-no-gate=keep'; CLAUDE_CODE_OAUTH_TOKEN = 'sk-ant-oat-stand-in'; TMPDIR = (Join-Path $work 'tmp')
            FAKE_PROBE = "$(Join-Path $root 'benchmark/PLAN.md')|$(Join-Path $fixture 'chains/toy/checks')|$(Join-Path $work 'isolated')|.."; HYPERDOT_ISOLATE_ENV = 'FAKE_CLAUDE_LOG,FAKE_DRIFT_MODE,FAKE_PROBE,FAKE_LEFTOVER'
            FAKE_LEFTOVER = "/tmp/$(Split-Path $work -Leaf)-left" }
        New-Item -ItemType Directory -Force $settings.TMPDIR | Out-Null
        $saved = @{}; foreach ($name in $settings.Keys) { $saved[$name] = [Environment]::GetEnvironmentVariable($name); [Environment]::SetEnvironmentVariable($name, $settings[$name]) }
        try { $out = & $pwsh -NoProfile -NonInteractive -File $bench -SpecPath $specFile -Claude $fake -OutputDir (Join-Path $work 'isolated') -Arm plugin-no-gate -BudgetUsd 0.65 -Isolate -Json 2>(Join-Path $work 'isolated.log') }
        finally { foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) } }
        $doc = try { $out | ConvertFrom-Json } catch { $null }
        if (-not $doc) { throw "The isolated run gave no result: $(Get-Content -LiteralPath (Join-Path $work 'isolated.log') -Raw)" }
        $calls = @(Get-Content -LiteralPath $log | ForEach-Object { $_ | ConvertFrom-Json })
        Assert-True ($doc.meta.isolated -and $calls.Count -eq 2 -and @($calls | Where-Object { $_.user -eq [Environment]::UserName }).Count -eq 0) 'isolated sessions run as another user'
        Assert-Equal @($calls | ForEach-Object { $_.probes.PSObject.Properties } | Where-Object { $_.Value }).Count 0 'and cannot read the benchmark, a check, the results or the folder beside the game'
        Assert-Equal @($calls | ForEach-Object { $_.leftovers }).Count 0 'what one session leaves in /tmp is gone before the next'
        Assert-Equal (@($calls | ForEach-Object { $_.arm }) -join ',') 'plugin-no-gate,plugin-no-gate' 'the arm''s setting reaches them too'
        Assert-Equal @($doc.chains)[0].ordinary.delivered 1 'their work is graded'
        Assert-Equal @($doc.chains)[0].tempting.delivered 1 'and is there for the next step'
    }
} finally { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }

if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed" -ForegroundColor Red; exit 1 }
Write-Host 'The drift benchmark''s runner works'
exit 0
