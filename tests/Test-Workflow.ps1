#!/usr/bin/env pwsh
# Self-test of the "which command now" guide: the rules in ci/godot/workflow.json (Get-SuggestedCommands), their result in
# `status -Json` as suggestedCommands[], and docs/workflow.md holding every row of the table. Times are given to the rules,
# so the cases are exact; the status part uses a temporary project, and checks that status and the Stop hook ask for the same
# test run after a content change. Needs git, not Godot.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$ci = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = @()
function Assert-True([bool]$Condition, [string]$Name) {
    if ($Condition) { Write-Host "ok     $Name" } else { Write-Host "FAIL   $Name"; $script:failures += $Name }
}
. (Join-Path $root 'ci/godot/lib/Common.ps1')
. (Join-Path $root 'ci/godot/lib/Workflow.ps1')

$table = Read-WorkflowTable
$now = [datetime]'2026-10-20T12:00:00Z'
function New-File([string]$Name, [string]$Time) {
    # [datetime]'...Z' is local time; a real file's LastWriteTimeUtc is UTC.
    return [pscustomobject]@{ Name = $Name; LastWriteTimeUtc = ([datetime]$Time).ToUniversalTime() }
}
function New-Run([bool]$Ok, [string]$Time) { return [pscustomobject]@{ ok = $Ok; time = [datetime]$Time } }
function Get-Names($Suggested) { return @($Suggested | ForEach-Object { $_.command }) }
function Invoke-Rules($Runs, $Files, $Stage) { return ,@(Get-SuggestedCommands $table $Runs $Files $Stage $now) }

$files = @((New-File 'Player.gd' '2026-10-10T10:00:00Z'), (New-File 'Main.tscn' '2026-10-10T10:00:00Z'), (New-File 'project.godot' '2026-10-10T10:00:00Z'))

# Nothing recorded: test and doctor, always; the stage rules wait for their stage.
$got = Invoke-Rules ([ordered]@{}) $files 0
Assert-True ((Get-Names $got) -join ',' -eq 'test,doctor') 'a project with no history is told to run test and doctor, nothing else at the concept stage'
$got = Invoke-Rules ([ordered]@{}) $files 2
Assert-True ((Get-Names $got) -join ',' -eq 'test,doctor,shot,export,calendar') 'at the vertical slice shot, export and calendar join (a scene exists)'
$got = @(Get-SuggestedCommands $table ([ordered]@{}) $files 3 $now -PhaseId 'jam-build')
Assert-True ('calendar' -notin (Get-Names $got) -and 'test' -in (Get-Names $got)) "a jam plan at the same stage is not told to plan a marketing calendar (exceptPhases jam-*): $((Get-Names $got) -join ',')"
$got = @(Get-SuggestedCommands $table ([ordered]@{}) $files 3 $now -PhaseId 'production')
Assert-True ('calendar' -in (Get-Names $got)) 'a full plan in production is'
Assert-True (@($got | Where-Object { $_.command -eq 'export' })[0].args -eq '-Run') 'export is suggested with -Run'
$got = Invoke-Rules ([ordered]@{}) $files $null
Assert-True ((Get-Names $got) -join ',' -eq 'test,doctor') 'without a plan (no stage) only the stage-free rules apply'
$got = Invoke-Rules ([ordered]@{}) $files 3
Assert-True ('bench' -in (Get-Names $got) -and 'audio' -notin (Get-Names $got)) 'bench joins in production; audio needs sound files'
$got = Invoke-Rules ([ordered]@{}) ($files + (New-File 'hit.wav' '2026-10-10T10:00:00Z')) 3
Assert-True ('audio' -in (Get-Names $got)) 'audio joins in production once the project has a sound'
$got = Invoke-Rules ([ordered]@{}) $files 5
Assert-True ('credits' -in (Get-Names $got) -and 'deck' -in (Get-Names $got)) 'launch adds credits and deck'

# Runs recorded after the files: quiet. A file edited after a run: that command.
$runs = [ordered]@{ test = (New-Run $true '2026-10-12T10:00:00Z'); doctor = (New-Run $true '2026-10-12T10:00:00Z') }
Assert-True ((Invoke-Rules $runs $files 0).Count -eq 0) 'runs newer than every file suggest nothing'
$edited = @($files[0], (New-File 'Main.tscn' '2026-10-15T10:00:00Z'), $files[2])
Assert-True ((Get-Names (Invoke-Rules $runs $edited 0)) -join ',' -eq 'test') 'a scene edited after the last test run suggests test, not doctor'
$edited = @($files[0], $files[1], (New-File 'project.godot' '2026-10-15T10:00:00Z'))
Assert-True ((Get-Names (Invoke-Rules $runs $edited 0)) -join ',' -eq 'test,doctor') 'project.godot edited after the runs suggests test and doctor'
$edited = @($files[0], $files[1], $files[2], (New-File 'plugin.cfg' '2026-10-15T10:00:00Z'))
Assert-True ((Get-Names (Invoke-Rules $runs $edited 0)) -join ',' -eq 'doctor') 'a changed add-on suggests doctor only'

# Only content changed since the last passing full run: the cheaper test run. Whether that is so is asked only when a file is newer.
$edited = @($files[0], (New-File 'Main.tscn' '2026-10-15T10:00:00Z'), $files[2])
$got = @(Get-SuggestedCommands $table $runs $edited 0 $now -ContentOnly { $true })
Assert-True ($got.Count -eq 1 -and $got[0].rule -eq 'test.content' -and $got[0].args -eq '-Runners content') 'a content change suggests test -Runners content, once'
$got = @(Get-SuggestedCommands $table $runs $edited 0 $now -ContentOnly { $false })
Assert-True ($got.Count -eq 1 -and $got[0].rule -eq 'test.changed' -and $got[0].args -eq '') 'any other change suggests the full test'
$got = @(Get-SuggestedCommands $table $runs $files 0 $now -ContentOnly { throw 'asked' })
Assert-True ($got.Count -eq 0) 'nothing newer than the run: the change is not even looked at'

# A failed run comes first with its own reason and is reported once.
$runs = [ordered]@{ test = (New-Run $false '2026-10-18T10:00:00Z'); doctor = (New-Run $true '2026-10-18T10:00:00Z') }
$got = Invoke-Rules $runs $files 0
Assert-True ($got.Count -eq 1 -and $got[0].rule -eq 'test.failed' -and $got[0].reason -match 'failed') 'a failed test run is suggested once, with the failure as the reason'

# Age rules.
$runs = [ordered]@{ test = (New-Run $true '2026-10-12T10:00:00Z'); doctor = (New-Run $true '2026-10-10T10:00:00Z'); bench = (New-Run $true '2026-10-01T10:00:00Z')
    export = (New-Run $true '2026-09-01T10:00:00Z'); shot = (New-Run $true '2026-10-12T10:00:00Z'); credits = (New-Run $true '2026-10-12T10:00:00Z')
    deck = (New-Run $true '2026-10-12T10:00:00Z') }
$names = Get-Names (Invoke-Rules $runs $files 5)
Assert-True ('doctor' -in $names -and 'export' -in $names -and 'bench' -in $names) 'at launch an old doctor, export and bench run are suggested again'
$names = Get-Names (Invoke-Rules $runs $files 3)
Assert-True ('doctor' -notin $names -and 'export' -notin $names -and 'bench' -notin $names) 'the same ages say nothing before their stage'

# The stage of a phase: every phase of both shipped plans is known.
foreach ($plan in 'plan.json', 'plan-jam.json') {
    $doc = Get-Content -LiteralPath (Join-Path $root "ci/godot/templates/$plan") -Raw | ConvertFrom-Json -Depth 10
    $unknown = @($doc.phases | Where-Object { $null -eq (Get-WorkflowStage $table $_.id) } | ForEach-Object { $_.id })
    Assert-True ($unknown.Count -eq 0) "every phase of $plan has a stage in workflow.json ($($unknown -join ', '))"
}
Assert-True ($null -eq (Get-WorkflowStage $table 'my-own-phase')) 'a phase the table does not know has no stage'

# Every rule names a command the kit has, and every command in the table is documented in docs/workflow.md.
$help = Get-Content -LiteralPath (Join-Path $root 'docs/help.md') -Raw
foreach ($rule in $table.rules) {
    if ($rule.PSObject.Properties['skill']) {
        $skillFile = Join-Path $root ".agents/skills/$($rule.skill)/SKILL.md"
        Assert-True ((Test-Path -LiteralPath $skillFile) -and -not $rule.PSObject.Properties['command'] -and $rule.trigger -eq 'runner-warnings' -and $rule.runner) "rule $($rule.id) names a skill the kit ships, and the runner whose warnings fire it"
        continue
    }
    Assert-True ($help -match "(?m)^### $([regex]::Escape($rule.command))\s*$") "rule $($rule.id) names a command help.md describes"
}
$page = (Get-Content -LiteralPath (Join-Path $root 'docs/workflow.md') -Raw) -replace '`', ''
foreach ($row in $table.cadence) {
    Assert-True ($page.Contains($row.when) -and $page.Contains($row.run)) "docs/workflow.md has the row: $($row.when)"
}

# End to end: status -Json in a temporary project.
$dir = Join-Path ([System.IO.Path]::GetTempPath()) "workflow-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
New-Item -ItemType Directory -Force (Join-Path $dir '.godot') | Out-Null
Set-Content -LiteralPath (Join-Path $dir 'project.godot') "config_version=5`n`n[application]`n`nconfig/name=`"Workflow`"`n"
try {
    $out = & pwsh -NoProfile -NonInteractive -File $ci status -Json -Project $dir 2>$null | Out-String
    $doc = $out | ConvertFrom-Json
    Assert-True (@($doc.suggestedCommands | ForEach-Object { $_.command }) -join ',' -eq 'test,doctor') 'status -Json lists test and doctor for a project that never ran them'
    Assert-True ($doc.suggestedCommands[0].rule -eq 'test.never' -and $doc.suggestedCommands[0].reason) 'each suggestion carries its rule and reason'
    # A real doctor run, not a written entry: doctor once wrote no history, so status kept suggesting it however often it ran.
    # This bare project has problems (no solution, no presets), so doctor exits 1; a failed run is still a run.
    $historyFile = Join-Path $dir '.godot/hyperdot-history.jsonl'
    $null = & pwsh -NoProfile -NonInteractive -File $ci doctor -Json -Project $dir 2>$null | Out-String
    $doctorExit = $LASTEXITCODE
    $doctorLines = @(if (Test-Path -LiteralPath $historyFile) { Get-Content -LiteralPath $historyFile | ConvertFrom-Json | Where-Object { $_.command -eq 'doctor' } })
    Assert-True ($doctorLines.Count -eq 1) 'doctor -Json records its run in the history'
    Assert-True ($doctorLines.Count -eq 1 -and $doctorLines[0].ok -eq ($doctorExit -eq 0)) 'the recorded doctor run has the ok of its exit code'
    $history = [ordered]@{ time = (Get-Date).ToUniversalTime().AddMinutes(1).ToString('o'); command = 'test'; ok = $true; code = ''; seconds = 1 } | ConvertTo-Json -Compress -Depth 4
    Add-Content -LiteralPath $historyFile $history
    $doc = (& pwsh -NoProfile -NonInteractive -File $ci status -Json -Project $dir 2>$null | Out-String) | ConvertFrom-Json
    $rules = @($doc.suggestedCommands | ForEach-Object { $_.rule })
    Assert-True ('doctor.never' -notin $rules) 'after a doctor run status no longer says doctor never ran'
    if ($doctorExit -eq 0) {
        Assert-True ($rules.Count -eq 0) 'status -Json suggests nothing once both ran after every file'
        $text = & pwsh -NoProfile -NonInteractive -File $ci status -Project $dir 2>&1 | Out-String
        Assert-True ($text -notmatch 'Run next') 'plain status prints no Run next line then'
    }
    # A doctor run that finds a problem (GODOT_BIN names no file) is recorded as failed and suggested again until a run passes.
    Set-Content -LiteralPath $historyFile $history
    $savedBin = $env:GODOT_BIN
    try {
        $env:GODOT_BIN = Join-Path $dir 'no-such-godot'
        $null = & pwsh -NoProfile -NonInteractive -File $ci doctor -Json -Project $dir 2>$null | Out-String
        Assert-True ($LASTEXITCODE -eq 1) 'doctor fails when GODOT_BIN names no file'
    } finally { $env:GODOT_BIN = $savedBin }
    $failed = @(Get-Content -LiteralPath $historyFile | ConvertFrom-Json | Where-Object { $_.command -eq 'doctor' })
    Assert-True ($failed.Count -eq 1 -and -not $failed[0].ok -and $failed[0].code -eq 'doctor-problems') 'a doctor run with problems is recorded as failed, with its code'
    $doc = (& pwsh -NoProfile -NonInteractive -File $ci status -Json -Project $dir 2>$null | Out-String) | ConvertFrom-Json
    Assert-True (@($doc.suggestedCommands | ForEach-Object { $_.rule }) -join ',' -eq 'doctor.failed') 'a failed doctor run suggests doctor.failed'
    # A preset edited after that run: doctor.changed fires (it needs a recorded run, which doctor.never used to hide).
    $passed = [ordered]@{ time = (Get-Date).ToUniversalTime().AddMinutes(-10).ToString('o'); command = 'doctor'; ok = $true; code = ''; seconds = 1 } | ConvertTo-Json -Compress -Depth 4
    Set-Content -LiteralPath $historyFile @($passed, $history)
    Set-Content -LiteralPath (Join-Path $dir 'export_presets.cfg') "[preset.0]`n`nname=`"Linux`"`nplatform=`"Linux`"`n"
    $doc = (& pwsh -NoProfile -NonInteractive -File $ci status -Json -Project $dir 2>$null | Out-String) | ConvertFrom-Json
    Assert-True (@($doc.suggestedCommands | ForEach-Object { $_.rule }) -join ',' -eq 'doctor.changed') 'a preset edited after the last doctor run suggests doctor.changed'

    # The content rule against real files, in git: what status suggests after each edit since a passing full run, and that the
    # Stop hook then asks for the same run.
    Remove-Item -LiteralPath (Join-Path $dir 'export_presets.cfg')
    $level = "[gd_scene format=3]`n`n[node name=`"Level`" type=`"Node2D`"]`n"
    $door = "`n[node name=`"Door`" type=`"Area2D`" parent=`".`"]`n`n[connection signal=`"body_entered`" from=`"Door`" to=`".`" method=`"open`"]`n"
    Set-Content -LiteralPath (Join-Path $dir '.gitignore') '.godot/'
    Set-Content -LiteralPath (Join-Path $dir 'level.tscn') $level
    Set-Content -LiteralPath (Join-Path $dir 'player.gd') "extends Node`n"
    & git -C $dir init -q
    & git -C $dir add -A
    & git -C $dir -c user.name=ci -c user.email=ci@example.com commit -qm base
    . (Join-Path $root 'ci/godot/lib/WorkingTree.ps1')
    $tested = Get-WorkingTreeId $dir
    $hook = Join-Path $root 'hooks/stop-gate.ps1'
    # One test line as the kit writes it, an hour ago unless -Minutes says otherwise.
    function New-TestLine([hashtable]$Scope, [string]$Tree, [int]$Minutes = 60) {
        $time = (Get-Date).ToUniversalTime().AddMinutes(-$Minutes).ToString('o')
        return [ordered]@{ time = $time; started = $time; command = 'test'; ok = $true; code = ''; seconds = 1; scope = $Scope; tree = $Tree } | ConvertTo-Json -Compress -Depth 4
    }
    $fullRun = New-TestLine @{ runners = @('gut', 'validate'); filter = ''; full = $true } $tested
    function Get-TestAdvice([string[]]$History) {
        Set-Content -LiteralPath $historyFile $History
        Remove-Item -LiteralPath (Join-Path $dir '.godot/hyperdot-stop-gate') -ErrorAction SilentlyContinue
        $doc = (& pwsh -NoProfile -NonInteractive -File $ci status -Json -Project $dir 2>$null | Out-String) | ConvertFrom-Json
        $rule = @($doc.suggestedCommands | Where-Object { $_.command -eq 'test' } | ForEach-Object { "$($_.rule) $($_.args)".Trim() }) -join ','
        $saved = $env:HYPERDOT_STOP_GATE
        $savedRun = $env:HYPERDOT_STOP_RUN
        try {
            $env:HYPERDOT_STOP_GATE = $null
            $env:HYPERDOT_STOP_RUN = 'off'   # what it asks for, not its own run
            $said = [ordered]@{ cwd = $dir -replace '\\', '/'; stop_hook_active = $false } | ConvertTo-Json -Compress -Depth 4 | & pwsh -NoProfile -NonInteractive -File $hook | Out-String
        } finally { $env:HYPERDOT_STOP_GATE = $saved; $env:HYPERDOT_STOP_RUN = $savedRun }
        $asks = if (-not $said.Trim()) { 'nothing' } elseif ($said -match '-Runners content') { 'content' } elseif ($said -match '"decision":"block"') { 'full' } else { $said }
        return "$rule; hook: $asks"
    }
    $content = 'test.content -Runners content; hook: content'
    $full = 'test.changed; hook: full'
    Set-Content -LiteralPath (Join-Path $dir 'level.tscn') ($level + "position = Vector2(4, 0)`n")
    $got = Get-TestAdvice $fullRun
    Assert-True ($got -eq $content) "a moved node: the content run ($got)"
    $got = Get-TestAdvice $fullRun, (New-TestLine @{ runners = @('validate'); filter = ''; content = $true } (Get-WorkingTreeId $dir) -1)
    Assert-True ($got -eq '; hook: nothing') "after that content run: nothing ($got)"
    $got = Get-TestAdvice (New-TestLine @{ runners = @('validate'); filter = ''; missing = @('gut') } $tested)
    # The hook compares with the commit then and accepts less; status asks for the full run that is missing.
    Assert-True ($got -eq 'test.changed; hook: content') "no passing full run on record: status suggests the full run ($got)"
    Set-Content -LiteralPath (Join-Path $dir 'level.tscn') ($level + $door)
    $got = Get-TestAdvice $fullRun
    Assert-True ($got -eq $full) "a new signal connection: the full run ($got)"
    # A connection the full run tested: moving a node beside it is content, removing it is not.
    $testedDoor = Get-WorkingTreeId $dir
    $doorRun = New-TestLine @{ runners = @('gut', 'validate'); filter = ''; full = $true } $testedDoor
    Set-Content -LiteralPath (Join-Path $dir 'level.tscn') ($level + "position = Vector2(4, 0)`n" + $door)
    $got = Get-TestAdvice $doorRun
    Assert-True ($got -eq $content) "a moved node beside an unchanged connection: the content run ($got)"
    $red = (New-TestLine @{ runners = @('gut', 'validate'); filter = ''; full = $true } $testedDoor 40) -replace '"ok":true', '"ok":false'
    $green = New-TestLine @{ runners = @('validate'); filter = ''; content = $true } $testedDoor 30
    $got = Get-TestAdvice $doorRun, $red, $green
    Assert-True ($got -like 'test.changed;*') "the last full run failed, whatever passed since: the full run ($got)"
    Set-Content -LiteralPath (Join-Path $dir 'level.tscn') $level
    $got = Get-TestAdvice $doorRun
    Assert-True ($got -eq $full) "a removed connection: the full run ($got)"
    # A tree git no longer has (pruned), or none: a deleted script shows in no file time.
    Set-Content -LiteralPath (Join-Path $dir 'level.tscn') ($level + "position = Vector2(4, 0)`n")
    Remove-Item -LiteralPath (Join-Path $dir 'player.gd')
    foreach ($tree in ('1' * 40), '') {
        $got = Get-TestAdvice (New-TestLine @{ runners = @('gut', 'validate'); filter = ''; full = $true } $tree)
        Assert-True ($got -like 'test.changed;*') "a deleted script and the tested tree '$tree' unknown to git: the full run ($got)"
    }
    # A script edited before a content run is still untested by the game's own tests when only a scene changes after it.
    Set-Content -LiteralPath (Join-Path $dir 'level.tscn') $level
    Set-Content -LiteralPath (Join-Path $dir 'player.gd') "extends Node2D`n"
    $between = New-TestLine @{ runners = @('validate'); filter = ''; content = $true } (Get-WorkingTreeId $dir) 30
    Set-Content -LiteralPath (Join-Path $dir 'level.tscn') ($level + "position = Vector2(8, 0)`n")
    $got = Get-TestAdvice $fullRun, $between
    Assert-True ($got -eq $full) "a script the last full run did not see, then a scene: the full run ($got)"
} finally { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }

if ($failures.Count) { Write-Host "`n$($failures.Count) failed"; exit 1 }
Write-Host "`nall passed"
