#Requires -Version 7.6
<#
.SYNOPSIS
Checks every task of a staged game programme (benchmark/PLAN.md) without a model: its grading must catch the planted
defect, pass the task's reference solution, and fail its decoy.

.DESCRIPTION
For each task the selection covers, three copies of its stage, made as a session's would be:

  untouched   the defect as planted, nothing done: grading must fail (unless the task is graded by its answer alone)
  reference   the files of the task's `reference` folder laid over it: grading must pass, and its answer.md (if any)
              must pass the answer checks
  decoy       the files of its `decoy` folder (a plausible wrong fix), when the task has one: grading must fail

A task without a reference fails. Needs Godot (GODOT_BIN), as the grading runs the kit's tests.

-Parallel N grades N parts at once, the costliest first: each stage's check and each task's untouched copy, reference
and decoy, each in a child process of this script (-TaskOnly -Part) with its own XDG_DATA_HOME, XDG_CONFIG_HOME and
XDG_CACHE_HOME, so copies of one game never share Godot's user:// folder (saves) or its editor settings; HOME, and with
it the NuGet cache, stays shared. So do Godot's export templates, which the kit installs under XDG_DATA_HOME: each
child's folder links to this process's, installed once beforehand for every game a task exports. Linux only (elsewhere
Godot keeps user:// under other folders). A grading run of the kit is mostly one busy core, so a 4-core runner grades
about three parts in the time of one.

.EXAMPLE
pwsh tests/Test-GameProgramme.ps1
pwsh tests/Test-GameProgramme.ps1 -Genre arcade -Stage beta -Language csharp
pwsh tests/Test-GameProgramme.ps1 -Genre idle -Language csharp -Parallel 3
#>
[CmdletBinding(PositionalBinding = $false)]
param(
    [string]$SpecPath,
    [string[]]$Genre,
    [string[]]$Stage,
    [string[]]$Language,
    [string[]]$TaskId,
    [switch]$Json,
    # Parts graded at once (see the description); 1 grades the tasks in turn in this process.
    [ValidateRange(1, 8)][int]$Parallel = 1,
    # Set by -Parallel for its child processes: grade the selected tasks only, without the runner's dry run and the stage
    # checks, which the parent has done.
    [switch]$TaskOnly,
    # Set by -Parallel for its child processes, with -TaskOnly and one -TaskId: grade one part of that task (its untouched
    # copy, its reference or its decoy), or check its stage.
    [ValidateSet('stage', 'untouched', 'reference', 'decoy')][string]$Part
)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
if (-not $SpecPath) { $SpecPath = Join-Path $root 'benchmark/game-programme.json' }
$split = { param($List) @($List | ForEach-Object { $_ -split ',' } | ForEach-Object Trim | Where-Object { $_ }) }
$Genre = & $split $Genre; $Stage = & $split $Stage; $Language = & $split $Language; $TaskId = & $split $TaskId

# The runner's answer grader and the step prompts, taken from it so there is one of each.
$runnerAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'benchmark/Invoke-TokenBenchmark.ps1'), [ref]$null, [ref]$null)
foreach ($name in 'Write-BenchLog', 'Test-BenchmarkTerm', 'Remove-CertaintyLine', 'Test-BenchmarkAnswer') {
    $fn = $runnerAst.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name }, $true)
    . ([scriptblock]::Create($fn.Extent.Text))
}
. (Join-Path $root 'benchmark/GameProgramme.ps1')

if ($Parallel -gt 1 -and -not $IsLinux) { throw '-Parallel above 1 needs Linux: it keeps each task''s Godot user folder apart with XDG_DATA_HOME' }
if (-not $env:GODOT_BIN -or -not (Test-Path -LiteralPath $env:GODOT_BIN -PathType Leaf)) { throw 'Set GODOT_BIN to a .NET (mono) Godot (hyperdot.ps1 setup does): the grading runs the kit''s tests, each game on its own Godot' }
$spec = Read-JsonFile $SpecPath
if (-not $spec.Contains('programme')) { throw "$SpecPath is not a staged programme" }

# The runner checks every task before it spends anything (a required term that the prompt already holds passes by
# echoing the question): a programme it would refuse fails here, before any grading. Its widest tier selects them all.
$widest = @($spec.programme.tiers.Keys | Where-Object { $spec.programme.tiers[$_].cells -eq '*' } | Select-Object -Last 1)
if ($widest.Count -and -not $TaskOnly) {
    $dry = @('-NoProfile', '-File', (Join-Path $root 'benchmark/Invoke-TokenBenchmark.ps1'), '-SpecPath', $SpecPath, '-Tier', $widest[0], '-Repeat', '1', '-DryRun')
    foreach ($pair in @(@('-Genre', $Genre), @('-Stage', $Stage), @('-Language', $Language))) { if ($pair[1]) { $dry += @($pair[0], ($pair[1] -join ',')) } }
    $dryOut = & (Get-Process -Id $PID).Path @dry 2>&1
    if ($LASTEXITCODE -ne 0) { throw "The runner refuses this programme:`n$(($dryOut | Out-String).Trim())" }
    Write-Host "ok     the runner accepts the programme (a dry run of its $($widest[0]) tier)"
}

# Grades a fresh workspace of the task after laying $Overlay over it; returns the reasons it fails (-FirstReason: the first
# only, where a copy must merely fail).
function Test-Variant($TaskSpec, [string]$Overlay, [switch]$FirstReason) {
    $game = New-GameWorkspace $spec $TaskSpec $root
    try {
        # A background gc in the game once broke the copies made of it (run 44): the workspace must start none.
        $gc = @(& git -C $game.Dir config --get gc.auto) + @(& git -C $game.Dir config --get maintenance.auto)
        if (($gc -join ',') -ne '0,false') { throw "The game workspace lets git start a background gc or maintenance (gc.auto, maintenance.auto: $($gc -join ', '))" }
        if ($Overlay) { Copy-FolderOver $Overlay $game.Dir @('answer.md') }
        return @(Test-GameResult $TaskSpec $game -FirstReason:$FirstReason)
    } finally { Remove-GameWorkspace $game.Dir }
}

# The parts of a task's check, each a copy of the game graded on its own: the untouched one, the reference, the decoy.
function Get-TaskParts($t) { @('untouched', 'reference') + @(if ($t.game.Contains('decoy')) { 'decoy' }) }

# The problems one part finds, in the words the task's line reports.
function Get-PartProblems($t, [string]$Part) {
    $problems = [System.Collections.Generic.List[string]]::new()
    $answerOnly = $t.expected.Contains('mustInclude') -or $t.expected.Contains('mustAdd')
    if ($Part -eq 'untouched') {
        $untouched = @(Test-Variant $t '' -FirstReason)
        if (-not $answerOnly -and $untouched.Count -eq 0) { $problems.Add('the untouched game passes: the task does not catch its defect') }
    } elseif ($Part -eq 'reference') {
        if (-not $t.game.Contains('reference')) { $problems.Add('no reference solution') }
        else {
            $reference = @(Test-Variant $t $t.game.reference)
            if ($reference.Count) { $problems.Add("the reference fails: $($reference -join '; ')") }
            $answer = Join-Path $t.game.reference 'answer.md'
            if ($answerOnly -and -not (Test-Path -LiteralPath $answer)) { $problems.Add('the task is graded by its answer, and the reference has no answer.md') }
            if (Test-Path -LiteralPath $answer) {
                # The grader returns its reasons as one array (`, $list`): assigned straight, never wrapped in @().
                $why = Test-BenchmarkAnswer (Get-Content -LiteralPath $answer -Raw) $t.expected
                if ($why.Count) { $problems.Add("the reference answer fails: $($why -join '; ')") }
            }
        }
    } else {
        $decoy = @(Test-Variant $t $t.game.decoy -FirstReason)
        if ($decoy.Count -eq 0) { $problems.Add('the decoy passes: the grading accepts a wrong fix') }
    }
    return $problems.ToArray()
}

# About how many runs of the game's tests a part costs, so -Parallel starts the longest first: the suite, each kit command
# (export and doctor build the game) and each mutant (judged by new tests, which the untouched game does not have).
function Get-PartCost($t, [string]$Part) {
    if ($Part -eq 'reference' -and -not $t.game.Contains('reference')) { return 0 }
    $cost = 1 + @(if ($t.game.Contains('kit')) { $t.game.kit }).Count
    if ($Part -ne 'untouched') { $cost += @(if ($t.game.Contains('mutants')) { $t.game.mutants }).Count }
    return $cost
}

function Test-ProgrammeTask($t) {
    $problems = @(foreach ($part in Get-TaskParts $t) { Get-PartProblems $t $part })
    return [pscustomobject]@{ task = $t.id; ok = $problems.Count -eq 0; why = ($problems -join '; ') }
}

function Write-ProgrammeLine($Result) {
    Write-Host ("{0} {1}{2}" -f $(if ($Result.ok) { 'ok    ' } else { 'FAILED' }), $Result.task, $(if (-not $Result.ok) { ": $($Result.why)" }))
}

$results = [System.Collections.Generic.List[object]]::new()
try {
    $expanded = Expand-GameProgramme $spec $root '' $Genre $Stage $Language
    $tasks = @($expanded.Tasks | Where-Object { $t = $_; -not $TaskId -or @($TaskId | Where-Object { $t.id -like $_ }).Count })
    if ($tasks.Count -eq 0) {
        # A programme whose genres are not written yet has nothing to check; a selection that matches nothing is a mistake.
        if (-not ($Genre -or $Stage -or $Language -or $TaskId) -and @($expanded.Tasks).Count -eq 0) { Write-Host "No stage of $SpecPath is written yet: nothing to check"; exit 0 }
        throw 'No task selected'
    }
    foreach ($m in $expanded.Missing) { Write-Host "not written yet: $m" }
    $sources = @($tasks | ForEach-Object { $_.game.source } | Sort-Object -Unique)
    if ($Part) {
        # A child of -Parallel: one part of one task, or the check of its stage.
        if ($tasks.Count -ne 1) { throw "-Part grades one task; -TaskId selects $($tasks.Count)" }
        $t = $tasks[0]
        if ($Part -eq 'stage') {
            $check = Invoke-GameSuite $t.game.source @() "$($t.game.source)-results"
            $results.Add([pscustomobject]@{ task = "stage $(Split-Path $t.game.source -Leaf)"; ok = $check.Ok; why = ($check.Failed -join ', ') })
        } else {
            $problems = @(Get-PartProblems $t $Part)
            $results.Add([pscustomobject]@{ task = $t.id; ok = $problems.Count -eq 0; why = ($problems -join '; ') })
        }
    } elseif ($Parallel -gt 1) {
        # Every stage check and every part of every task in a child process of this script, $Parallel at a time and the
        # costliest first, so no long part starts last; each child has Godot's user, config and cache folders of its own.
        # The results come back as the child's -Json, and each task's line joins its parts' problems in their order.
        $pwshPath = (Get-Process -Id $PID).Path
        $work = Join-Path ([System.IO.Path]::GetTempPath()) "programme-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
        $childArgs = @('-NoProfile', '-NonInteractive', '-File', $PSCommandPath, '-SpecPath', $SpecPath, '-TaskOnly', '-Json')
        foreach ($pair in @(@('-Genre', $Genre), @('-Stage', $Stage), @('-Language', $Language))) { if ($pair[1]) { $childArgs += @($pair[0], ($pair[1] -join ',')) } }
        $units = [System.Collections.Generic.List[object]]::new()
        foreach ($source in $sources) {
            $first = @($tasks | Where-Object { $_.game.source -eq $source })[0]
            $units.Add([pscustomobject]@{ Id = $first.id; Part = 'stage'; Label = "stage $(Split-Path $source -Leaf)"; Cost = 1 })
        }
        foreach ($t in $tasks) {
            foreach ($p in Get-TaskParts $t) { $units.Add([pscustomobject]@{ Id = $t.id; Part = $p; Label = "$($t.id) $p"; Cost = (Get-PartCost $t $p) }) }
        }
        $order = @($units | Sort-Object -Property Cost -Descending -Stable)
        $slots = @(for ($i = 0; $i -lt $order.Count; $i++) {
            [pscustomobject]@{ Index = $i; Id = $order[$i].Id; Part = $order[$i].Part; Label = $order[$i].Label; Dir = (Join-Path $work "part$i") }
        })
        # Godot's export templates (about 1 GB) live under XDG_DATA_HOME too, and the kit installs them there for an export
        # that lacks them. They stay shared: each child's godot/export_templates links to this process's, installed here
        # once for every game whose task exports, so the children neither download them again nor race on one download.
        $dataHome = if ($env:XDG_DATA_HOME) { $env:XDG_DATA_HOME } else { Join-Path $HOME '.local/share' }
        $sharedTemplates = Join-Path $dataHome 'godot/export_templates'
        [void][System.IO.Directory]::CreateDirectory($sharedTemplates)
        $exporting = @(foreach ($t in $tasks) {
            if (@(foreach ($check in @(if ($t.game.Contains('kit')) { $t.game.kit })) { if ($check.command -eq 'export') { $check } }).Count) { Get-GameProjectDir $t.game $t.game.source }
        })
        foreach ($dir in @($exporting | Sort-Object -Unique)) {
            $setupOut = & $pwshPath -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') setup -Templates -Json -Project $dir 2>&1
            if ($LASTEXITCODE -ne 0) { throw "Installing the export templates for $dir failed:`n$(($setupOut | Out-String).Trim())" }
        }
        try {
            $runs = @($slots | ForEach-Object -ThrottleLimit $Parallel -Parallel {
                $slot = $_
                $start = [System.Diagnostics.ProcessStartInfo]::new($using:pwshPath)
                foreach ($argument in @($using:childArgs) + @('-TaskId', $slot.Id, '-Part', $slot.Part)) { $start.ArgumentList.Add($argument) }
                foreach ($name in 'XDG_DATA_HOME', 'XDG_CONFIG_HOME', 'XDG_CACHE_HOME') {
                    $folder = Join-Path $slot.Dir $name
                    [void][System.IO.Directory]::CreateDirectory($folder)
                    $start.Environment[$name] = $folder
                }
                $godotData = Join-Path $slot.Dir 'XDG_DATA_HOME/godot'
                [void][System.IO.Directory]::CreateDirectory($godotData)
                [void][System.IO.Directory]::CreateSymbolicLink((Join-Path $godotData 'export_templates'), $using:sharedTemplates)
                $start.UseShellExecute = $false; $start.RedirectStandardOutput = $true; $start.RedirectStandardError = $true
                $process = [System.Diagnostics.Process]::Start($start)
                $errors = $process.StandardError.ReadToEndAsync()
                $out = $process.StandardOutput.ReadToEnd()
                $process.WaitForExit()
                Write-Host "graded $($slot.Label) (exit $($process.ExitCode))"
                [pscustomobject]@{ Id = $slot.Id; Part = $slot.Part; Exit = $process.ExitCode; Out = $out; Err = $errors.Result }
            })
        } finally {
            Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
        }
        # What each child found, by task and part.
        $found = @{}
        foreach ($run in $runs) {
            # The child's -Json document is its last top-level object, from a line '{' to the next line '}'; its progress
            # comes before it and its summary line after.
            $lines = [string[]]@($run.Out -split '\r?\n')
            $at = [array]::LastIndexOf($lines, '{')
            $end = if ($at -ge 0) { [array]::IndexOf($lines, '}', $at) } else { -1 }
            $doc = $null
            if ($end -gt $at) { try { $doc = ($lines[$at..$end] -join "`n") | ConvertFrom-Json -AsHashtable } catch { $doc = $null } }
            $childResults = @(if ($doc -is [System.Collections.IDictionary] -and $doc.Contains('results')) { $doc.results })
            $found["$($run.Id) $($run.Part)"] = if ($childResults.Count -eq 1) {
                [pscustomobject]@{ task = [string]$childResults[0].task; ok = [bool]$childResults[0].ok; why = [string]$childResults[0].why }
            } else {
                $tail = (@($run.Err -split '\r?\n' | Where-Object { $_.Trim() }) | Select-Object -Last 5) -join ' | '
                [pscustomobject]@{ task = $run.Id; ok = $false; why = "its $($run.Part) grading gave no result (exit $($run.Exit)): $tail" }
            }
        }
        # A part whose child never started (its slot failed before) has no result: it fails, rather than drop out.
        $resultOf = { param($Id, $PartName, $Label)
            if ($found.ContainsKey("$Id $PartName")) { return $found["$Id $PartName"] }
            [pscustomobject]@{ task = $Label; ok = $false; why = "its $PartName grading did not run" }
        }
        foreach ($source in $sources) {
            $first = @($tasks | Where-Object { $_.game.source -eq $source })[0]
            $line = & $resultOf $first.id 'stage' "stage $(Split-Path $source -Leaf)"
            $results.Add($line); Write-ProgrammeLine $line
        }
        foreach ($t in $tasks) {
            $parts = @(foreach ($p in Get-TaskParts $t) { & $resultOf $t.id $p $t.id })
            $failedParts = @($parts | Where-Object { -not $_.ok })
            $line = [pscustomobject]@{ task = $t.id; ok = $failedParts.Count -eq 0; why = (@($failedParts | ForEach-Object why) -join '; ') }
            $results.Add($line); Write-ProgrammeLine $line
        }
    } else {
        # Every stage must be green on its own before its tasks plant anything.
        foreach ($source in @(if (-not $TaskOnly) { $sources })) {
            $check = Invoke-GameSuite $source @() "$source-results"
            $line = [pscustomobject]@{ task = "stage $(Split-Path $source -Leaf)"; ok = $check.Ok; why = ($check.Failed -join ', ') }
            $results.Add($line); Write-ProgrammeLine $line
        }
        foreach ($t in $tasks) { $line = Test-ProgrammeTask $t; $results.Add($line); Write-ProgrammeLine $line }
    }
} finally {
    Remove-StageFixtures
}
$failed = @($results | Where-Object { -not $_.ok })
if ($Json) { [ordered]@{ ok = $failed.Count -eq 0; results = $results.ToArray() } | ConvertTo-Json -Depth 4 }
if ($failed.Count) { Write-Host "$($failed.Count) of $($results.Count) check(s) failed: $(@($failed | ForEach-Object task) -join ', ')" -ForegroundColor Red; exit 1 }
Write-Host "All $($results.Count) programme checks passed"
exit 0
