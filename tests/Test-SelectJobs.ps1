#!/usr/bin/env pwsh
# Self-test of .github/scripts/Select-Jobs.ps1, which decides what the Self-test workflow runs for a change. No Godot.
# The selection is run with the changed files given (-Files), and once through git against a temporary repository.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$script = Join-Path $root '.github/scripts/Select-Jobs.ps1'
$failures = [System.Collections.Generic.List[string]]::new()

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { $failures.Add($Message); Write-Host "FAIL $Message" -ForegroundColor Red } else { Write-Host "ok   $Message" }
}

function Get-Selection([string]$EventName = 'pull_request', [string[]]$Files = @(), [string]$Base = ('a' * 40), [string]$Where = $root, [switch]$NoFiles) {
    $arguments = @('-NoProfile', '-File', $script, '-EventName', $EventName, '-Base', $Base, '-Root', $Where, '-Json')
    if (-not $NoFiles) { $arguments += '-Files'; $arguments += $(if ($Files.Count) { $Files -join ',' } else { '' }) }
    $text = (& pwsh @arguments 2>&1) -join "`n"
    if ($LASTEXITCODE) { throw "Select-Jobs failed: $text" }
    return $text | ConvertFrom-Json
}
$gated = 'zero-config', 'csharp', 'explicit-runners', 'action', 'local-windows', 'init', 'measure', 'game-benchmark', 'field-test', 'web'
function Get-JobNames($Selection) { return @($gated | Where-Object { $Selection.$_ }) }
function Get-PairNames($Selection) { return @($Selection.pairs | ForEach-Object { "$($_.genre)/$($_.language)" }) }

$spec = Get-Content -Raw (Join-Path $root 'benchmark/game-programme.json') | ConvertFrom-Json
$written = @(foreach ($g in $spec.programme.genres) { foreach ($l in $g.languages) { if (Test-Path (Join-Path $root "benchmark/games/$($g.id)/$l")) { "$($g.id)/$l" } } })
Assert-True ($written.Count -ge 20) "the programme has its written pairs ($($written.Count))"

# The jobs. Documentation and unrelated files run lint alone (it always runs): no gated job, no pair.
foreach ($file in 'docs/ci.md', 'README.md', 'CHANGELOG.md', 'AGENTS.md', 'site/Build-Site.ps1', 'site/site.css', 'benchmark/PLAN.md', 'benchmark/games/arena/DESIGN.md', 'evals/scaffold-gdscript.sh', '.gitignore', 'tests/doctor-fixture/project.godot', 'tests/Get-CoverageMap.ps1', '.github/workflows/pages.yml', '.github/workflows/release.yml', '.github/workflows/release-pr.yml', '.github/scripts/Get-ChangelogSection.ps1', '.github/scripts/Test-MajorTagMove.ps1', '.github/scripts/Update-ReleasePr.ps1', '.github/scripts/Get-PendingRelease.ps1', 'tests/Test-ReleasePr.ps1', '.github/scripts/Show-JobTimes.ps1', 'tests/Test-JobTimes.ps1', '.github/scripts/Get-BenchmarkMinutes.ps1', 'tests/Test-ReleaseNotes.ps1') {
    $s = Get-Selection -Files $file
    Assert-True (@(Get-JobNames $s).Count -eq 0 -and @($s.pairs).Count -eq 0 -and -not $s.all) "$file runs lint alone ($(@(Get-JobNames $s) -join ', '))"
}
# docs/json.md is a table the error-code test reads; a skill, a subagent or a template ships to games.
$s = Get-Selection -Files 'docs/json.md'
Assert-True (((Get-JobNames $s) -join ',') -eq 'measure') "docs/json.md runs the error-code test's job ($((Get-JobNames $s) -join ', '))"
$s = Get-Selection -Files '.agents/skills/godot-testing/SKILL.md', 'agents/godot-verifier.md'
Assert-True (((Get-JobNames $s) -join ',') -eq 'init') "a skill and a subagent run init ($((Get-JobNames $s) -join ', '))"

# The shared core runs every job, but the field test only for the workflow and its scripts. (The workflow has no readable base
# here, so nothing is known about which of its jobs changed; the cases with one are below, through git.)
foreach ($file in '.github/workflows/self-test.yml', '.github/actions/apt/action.yml', '.github/scripts/Select-Jobs.ps1', '.github/scripts/job-patterns.json', 'ci/godot/hyperdot.ps1', 'ci/godot/lib/Common.ps1', 'ci/godot/lib/Runners.ps1', 'ci/godot/lib/Setup.ps1', 'ci/godot/tools/validate.gd', 'examples/csharp/game/Main.cs') {
    $s = Get-Selection -Files $file
    $names = @(Get-JobNames $s)
    $every = if ($file -match '^\.github/(workflows/self-test\.yml|scripts/)') { $gated } else { @($gated | Where-Object { $_ -ne 'field-test' }) }
    Assert-True (@($every | Where-Object { $_ -notin $names }).Count -eq 0 -and ($file -match '^\.github/(workflows/self-test\.yml|scripts/)' -or 'field-test' -notin $names)) "$file runs every job$(if ($every.Count -lt $gated.Count) { ' but the field test' })"
}
# What a job exercises runs that job and not a heavy one that does not.
$cases = @(
    @{ File = 'ci/godot/lib/Measure.ps1'; Runs = 'measure', 'web', 'init'; Not = @() }
    @{ File = 'ci/godot/tools/bench.gd'; Runs = 'measure', 'web', 'init'; Not = 'field-test', 'game-benchmark' }
    @{ File = 'ci/godot/lib/Web.ps1'; Runs = 'web'; Not = 'measure', 'field-test', 'game-benchmark' }
    @{ File = 'ci/godot/lib/Audio.ps1'; Runs = 'measure', 'game-benchmark'; Not = 'web', 'field-test' }
    @{ File = 'ci/godot/lib/BuildSize.ps1'; Runs = 'web'; Not = 'measure', 'game-benchmark', 'field-test' }
    @{ File = 'ci/godot/lib/Addons.ps1'; Runs = 'game-benchmark'; Not = 'measure', 'web', 'field-test' }
    @{ File = 'ci/godot/lib/Sfx.ps1'; Runs = 'init', 'zero-config'; Not = 'measure', 'web', 'field-test', 'game-benchmark' }
    @{ File = 'ci/godot/lib/Doctor.ps1'; Runs = 'game-benchmark'; Not = 'field-test' }
    @{ File = 'ci/godot/lib/Common.ps1'; Runs = $gated | Where-Object { $_ -ne 'field-test' }; Not = 'field-test' }
    @{ File = 'benchmark/FieldTest.ps1'; Runs = 'field-test', 'game-benchmark'; Not = 'measure', 'web', 'init', 'csharp', 'local-windows' }
    @{ File = 'benchmark/Isolation.ps1'; Runs = 'game-benchmark'; Not = 'measure', 'web', 'init' }
    @{ File = 'benchmark/games/arena/gdscript/main.gd'; Runs = @(); Not = $gated }
    @{ File = 'tests/Test-Web.ps1'; Runs = 'web'; Not = 'measure', 'init', 'field-test' }
    @{ File = 'tests/web-fixture/project.godot'; Runs = 'web'; Not = 'init', 'field-test', 'game-benchmark' }
    @{ File = 'tests/Test-ProcessTimeout.ps1'; Runs = 'local-windows'; Not = 'measure', 'web', 'field-test' }
    @{ File = 'tests/Test-Flows.ps1'; Runs = 'measure'; Not = 'local-windows', 'web', 'field-test' }
    @{ File = 'tests/Test-GameProgramme.ps1'; Runs = 'game-benchmark'; Not = 'measure', 'web', 'init' }
    @{ File = 'tests/Test-FieldTest.ps1'; Runs = 'field-test'; Not = 'game-benchmark', 'measure', 'web' }
    @{ File = 'hooks/stop-gate.ps1'; Runs = 'init'; Not = 'measure', 'web', 'field-test' }
    @{ File = 'hooks/edit-check.ps1'; Runs = 'init', 'measure'; Not = 'web', 'field-test' }
    @{ File = "tests/unnamed-$([guid]::NewGuid().ToString('N')).json"; Runs = $gated; Not = @() }
)
foreach ($case in $cases) {
    $names = @(Get-JobNames (Get-Selection -Files $case.File))
    $missing = @($case.Runs | Where-Object { $_ -notin $names }); $extra = @($case.Not | Where-Object { $_ -in $names })
    Assert-True ($missing.Count -eq 0 -and $extra.Count -eq 0) "$($case.File) runs $($case.Runs -join ', ') and not $($case.Not -join ', ') (ran: $($names -join ', '))"
}
# Several files: the union.
$names = @(Get-JobNames (Get-Selection -Files 'ci/godot/lib/Web.ps1', 'benchmark/FieldTest.ps1', 'docs/ci.md'))
$want = @('web', 'field-test', 'game-benchmark', 'zero-config', 'csharp', 'explicit-runners', 'action', 'local-windows', 'init') | Sort-Object
Assert-True ((($names | Sort-Object) -join ',') -eq ($want -join ',') ) "the jobs of several files add up ($($names -join ', '))"

# Whatever the workflow runs in a skippable job selects that job when that test script alone changes, so a test added to a
# job cannot be left out of its filter.
$text = Get-Content -Raw (Join-Path $root '.github/workflows/self-test.yml')
$text = (($text -split "`n") | Where-Object { $_ -notmatch '^\s*#' }) -join "`n"
$jobs = [regex]::Split($text.Substring($text.IndexOf("`njobs:")), '(?m)^  (?=[a-z][a-z0-9-]*:\s*$)')
foreach ($block in $jobs) {
    $job = ($block -split ':', 2)[0]
    if ($job -notin $gated) { continue }
    foreach ($test in [regex]::Matches($block, 'tests/(Test-[\w-]+\.ps1)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique) {
        $names = @(Get-JobNames (Get-Selection -Files "tests/$test"))
        Assert-True ($job -in $names) "tests/$test, run by $job, selects it"
    }
}
$mac = @($jobs | Where-Object { $_ -match '\Alocal-macos:' })
Assert-True ($mac.Count -eq 1 -and $mac[0] -match "(?m)^    if: github\.event_name == 'schedule' \|\| github\.event_name == 'workflow_dispatch'\s*$") 'the job on a Mac runs nightly and by hand, never for a pull request or a push'
Assert-True (@($jobs | Where-Object { $_ -match '(?m)^    runs-on: .*macos' }).Count -eq 1) 'no other job waits for a Mac'
foreach ($job in $gated) { Assert-True ($text -match "(?m)^  $job`:\s*$") "the workflow has the job $job" }
$table = Get-Content -Raw (Join-Path $root '.github/scripts/job-patterns.json') | ConvertFrom-Json -AsHashtable
Assert-True ((@($table.Keys | Sort-Object) -join ',') -eq (@($gated | Sort-Object) -join ',')) "job-patterns.json has an entry for each skippable job and no other ($($table.Keys -join ', '))"

# Docs and unrelated files: no pair.
$s = Get-Selection -Files 'docs/ci.md', 'README.md', 'benchmark/games/arena/DESIGN.md'
Assert-True (@(Get-PairNames $s).Count -eq 0) 'prose changes run no pair of the matrix'

# The check's own code: a sample of three, one of them platformer in C# and one arena in GDScript.
foreach ($file in 'benchmark/GameProgramme.ps1', 'benchmark/game-programme.json', 'tests/Test-GameProgramme.ps1', 'benchmark/templates/csharp/Foo.cs') {
    $names = @(Get-PairNames (Get-Selection -Files $file))
    Assert-True ($names.Count -eq 3 -and 'platformer/csharp' -in $names -and 'arena/gdscript' -in $names) "$file runs the sample of three ($($names -join ', '))"
}

# A game folder: that pair, whatever else the change holds; a sample pair is not added twice.
$names = @(Get-PairNames (Get-Selection -Files 'benchmark/games/racing/csharp/Game.cs'))
Assert-True ($names.Count -eq 1 -and $names[0] -eq 'racing/csharp') "a game's folder runs its pair ($($names -join ', '))"
$names = @(Get-PairNames (Get-Selection -Files 'benchmark/games/racing/gdscript/main.gd', 'benchmark/games/arena/gdscript/main.gd', 'benchmark/GameProgramme.ps1'))
Assert-True ($names.Count -eq 4 -and 'racing/gdscript' -in $names) "a game and the check's code: the sample plus the changed pair ($($names -join ', '))"
$names = @(Get-PairNames (Get-Selection -Files 'benchmark/games/idle/shared.json'))
Assert-True ($names.Count -eq 2 -and 'idle/csharp' -in $names -and 'idle/gdscript' -in $names) "a genre's file outside both languages runs both its pairs ($($names -join ', '))"

# Everything: dispatch, schedule, no base, and a base that cannot be fetched.
foreach ($trigger in 'workflow_dispatch', 'schedule') {
    $s = Get-Selection -EventName $trigger -Files 'README.md'
    Assert-True ($s.full -and @(Get-PairNames $s).Count -eq $written.Count) "$trigger runs every pair"
}
$s = Get-Selection -Base ('0' * 40) -Files 'README.md'
Assert-True ($s.full -and @(Get-PairNames $s).Count -eq $written.Count) 'an all-zero base (a new branch) runs every pair'
$s = Get-Selection -Base '' -Files 'README.md'
Assert-True ($s.full) 'no base runs every pair'

# A push to main: every job, the sample and the changed games; every pair without a base.
$s = Get-Selection -EventName push -Files 'README.md'
$names = @(Get-PairNames $s)
Assert-True ($s.full -and $s.all -and $names.Count -eq 3 -and 'platformer/csharp' -in $names -and 'arena/gdscript' -in $names) "a push runs every job and the sample of three ($($names -join ', '))"
$names = @(Get-PairNames (Get-Selection -EventName push -Files 'benchmark/games/racing/csharp/Game.cs', 'benchmark/games/arena/gdscript/main.gd'))
Assert-True ($names.Count -eq 4 -and 'racing/csharp' -in $names) "a push adds the pair whose game changed ($($names -join ', '))"
foreach ($none in '', ('0' * 40)) {
    $s = Get-Selection -EventName push -Base $none -Files 'README.md'
    Assert-True ($s.full -and @(Get-PairNames $s).Count -eq $written.Count) "a push with no commit to compare with ('$none') runs every pair"
}

# What a push is compared with (Get-PushBase.ps1, on made-up runs, in a repository of its own whose origin is itself): the newest
# earlier commit of main with a green run, and nothing while the highest section of the changelog has no tag.
$pushBase = Join-Path $root '.github/scripts/Get-PushBase.ps1'
$release = Join-Path ([IO.Path]::GetTempPath()) "push-base-$PID"
function Get-Base([string]$Json, [long]$RunId = 100) { return "$(& $pushBase -Repository 'o/r' -RunId $RunId -RunsJson $Json -Root $release 2>$null)" }
function New-Runs([object[]]$Runs) {
    return ConvertTo-Json -Depth 5 @{ workflow_runs = @($Runs | ForEach-Object { @{ id = $_[0]; head_sha = $_[1]; event = $_[2]; head_branch = $_[3]; conclusion = $_[4] } }) }
}
try {
    New-Item -ItemType Directory $release | Out-Null
    git -C $release init -q
    git -C $release remote add origin $release
    Set-Content (Join-Path $release 'CHANGELOG.md') '# Changelog', '', '## 0.9.0 - 2026-12-01', '', '- one', '', '## 0.10.0 - 2026-12-05', '', '- two'
    git -C $release add -A
    git -C $release -c user.name=ci -c user.email=ci@example.com commit -qm base
    git -C $release tag v0.9.0
    $runs = @(@(10, 'older', 'push', 'main', 'success'), @(20, 'green', 'push', 'main', 'success'), @(30, 'stopped', 'push', 'main', 'cancelled'),
        @(40, 'red', 'push', 'main', 'failure'), @(50, 'fork', 'pull_request', 'main', 'success'), @(60, 'side', 'workflow_dispatch', 'feature/x', 'success'),
        @(100, 'self', 'push', 'main', 'success'), @(110, 'later', 'push', 'main', 'success'))
    $json = New-Runs $runs
    Assert-True ((Get-Base $json) -eq '') 'while the highest section (0.10.0, above 0.9.0) has no tag, a push has no base, so every pair runs'
    git -C $release tag v0.10.0
    Assert-True ((Get-Base $json) -eq 'green') "a push is compared with the newest earlier green commit of main, not a cancelled, red, later or pull request's run ($(Get-Base $json))"
    Assert-True ((Get-Base (New-Runs ($runs + , @(25, 'night', 'schedule', 'main', 'success')))) -eq 'night') 'a green nightly run counts too'
    Assert-True ((Get-Base $json 20) -eq 'older') 'a run that is run again is compared with what came before it'
    foreach ($bad in (New-Runs @(, $runs[2])), '{"workflow_runs":[]}', '<html></html>', '{"message":"no"}') {
        Assert-True ((Get-Base $bad) -eq '') "no base from $($bad -replace '\s+', ' ')"
    }
    git -C $release remote set-url origin (Join-Path $release 'gone')
    Assert-True ((Get-Base $json) -eq '' -and $LASTEXITCODE -eq 0) 'no base when origin does not answer, and the step goes on'
} finally { Remove-Item -LiteralPath $release -Recurse -Force -ErrorAction SilentlyContinue }

# Through git: the files come from the diff against the base; a base git cannot fetch means everything. A repository of
# its own whose origin is itself, so nothing leaves this machine.
$temp = Join-Path ([IO.Path]::GetTempPath()) "select-jobs-$PID"
try {
    New-Item -ItemType Directory $temp | Out-Null
    foreach ($file in 'benchmark/game-programme.json', '.github/workflows/self-test.yml', '.github/scripts/job-patterns.json') { New-Item -ItemType Directory -Force (Join-Path $temp (Split-Path $file)) | Out-Null; Copy-Item (Join-Path $root $file) (Join-Path $temp $file) }
    New-Item -ItemType Directory -Force (Join-Path $temp 'benchmark/games/arena/gdscript'), (Join-Path $temp 'benchmark/games/platformer/csharp') | Out-Null
    Set-Content (Join-Path $temp 'benchmark/games/arena/gdscript/main.gd') 'extends Node'
    Set-Content (Join-Path $temp 'benchmark/games/platformer/csharp/Game.cs') 'class A {}'
    git -C $temp init -q
    git -C $temp remote add origin $temp
    git -C $temp add -A
    git -C $temp -c user.name=ci -c user.email=ci@example.com commit -qm base
    $base = (git -C $temp rev-parse HEAD).Trim()
    Set-Content (Join-Path $temp 'benchmark/games/arena/gdscript/main.gd') 'extends Node2D'
    git -C $temp -c user.name=ci -c user.email=ci@example.com commit -qam change
    $names = @(Get-PairNames (Get-Selection -Base $base -Where $temp -NoFiles))
    Assert-True ($names.Count -eq 1 -and $names[0] -eq 'arena/gdscript') "git diff against the base finds the changed game ($($names -join ', '))"
    $s = Get-Selection -Base ('b' * 40) -Where $temp -NoFiles
    Assert-True ($s.full) 'a base git cannot fetch runs every pair'
    $s = Get-Selection -EventName push -Base ('b' * 40) -Where $temp -NoFiles
    Assert-True ($s.full -and @(Get-PairNames $s).Count -eq 2) 'nor does a push with such a base skip a pair'
    # As GitHub runs a `shell: pwsh` step: it ends with the last native program's exit code.
    $out = Join-Path $temp 'output.txt'
    pwsh -NoProfile -NonInteractive -Command "`$env:GITHUB_OUTPUT = '$out'; & '$script' -EventName push -Base $('b' * 40) -Root '$temp'; if (Test-Path variable:LASTEXITCODE) { exit `$LASTEXITCODE }" *> $null
    Assert-True ($LASTEXITCODE -eq 0 -and (Get-Content -Raw -LiteralPath $out) -match '(?m)^full=true') "the step passes with a base git cannot fetch (exit $LASTEXITCODE)"
    Remove-Item -LiteralPath $out

    # A rename out of a gated path lists the old path too (no rename detection), and git's quoting of a non-ASCII name
    # does not hide the file.
    $gitCommit = { param([string]$Message) git -C $temp add -A; git -C $temp -c user.name=ci -c user.email=ci@example.com commit -qm $Message }
    New-Item -ItemType Directory -Force (Join-Path $temp 'ci/godot/lib'), (Join-Path $temp 'docs'), (Join-Path $temp 'examples/gdscript/art') | Out-Null
    Set-Content (Join-Path $temp 'ci/godot/lib/Measure.ps1') '# measure'
    Set-Content -LiteralPath (Join-Path $temp 'examples/gdscript/art/café.png') 'one'
    Set-Content -LiteralPath (Join-Path $temp 'examples/gdscript/art/a b.png') 'one'
    & $gitCommit 'files' | Out-Null
    $base2 = (git -C $temp rev-parse HEAD).Trim()
    git -C $temp mv ci/godot/lib/Measure.ps1 docs/Measure.ps1
    & $gitCommit 'move' | Out-Null
    $s = Get-Selection -Base $base2 -Where $temp -NoFiles
    Assert-True ($s.measure -and -not $s.full) 'a file moved out of a gated path into docs/ still selects the job'
    git -C $temp reset -q --hard $base2
    Set-Content -LiteralPath (Join-Path $temp 'examples/gdscript/art/café.png') 'two'
    & $gitCommit 'cafe' | Out-Null
    $s = Get-Selection -Base $base2 -Where $temp -NoFiles
    Assert-True ($s.'zero-config' -and -not $s.full) 'a changed file with a non-ASCII name is selected'
    git -C $temp reset -q --hard $base2
    Set-Content -LiteralPath (Join-Path $temp 'examples/gdscript/art/a b.png') 'two'
    & $gitCommit 'space' | Out-Null
    $s = Get-Selection -Base $base2 -Where $temp -NoFiles
    Assert-True ($s.'zero-config' -and -not $s.full) 'a changed file with a space in its name is selected'

    # The workflow and the table of patterns are compared with the base by content (#519). Each case edits the real file.
    $flowPath = Join-Path $temp '.github/workflows/self-test.yml'
    $tablePath = Join-Path $temp '.github/scripts/job-patterns.json'
    $flow = [System.IO.File]::ReadAllText($flowPath)
    $table = [System.IO.File]::ReadAllText($tablePath)
    function Get-Edited([string]$Path, [string]$Text, [string]$Before = $base2) {
        git -C $temp reset -q --hard $Before
        if ([string]::Equals([System.IO.File]::ReadAllText($Path), $Text, 'Ordinal')) { throw "the edit of $Path changed nothing: this test must follow the file" }
        [System.IO.File]::WriteAllText($Path, $Text)
        & $gitCommit 'edit' | Out-Null
        return Get-Selection -Base $Before -Where $temp -NoFiles
    }
    # A line added at the end of a job's block (before the comments and blank lines that lead to the next job).
    function Add-ToJob([string]$Job, [string]$Line) {
        $block = [regex]::Match($flow, "(?ms)^  $Job`:\s*?\n.*?(?=^  [a-z][a-z0-9-]*:\s*?$|\z)").Value
        if (-not $block) { throw "the workflow has no job $Job" }
        $body = [regex]::Match($block, '(?s)\A.*\n(?= {4,}\S)[^\n]*\n').Value
        return $flow.Replace($block, $body + $Line + "`n" + $block.Substring($body.Length))
    }
    function Assert-Runs($Selection, [string[]]$Jobs, [int]$Pairs, [string]$What) {
        $ran = @(Get-JobNames $Selection)
        Assert-True (($ran -join ',') -eq ($Jobs -join ',') -and @($Selection.pairs).Count -eq $Pairs -and -not $Selection.full) "$What ($($ran -join ', '); $(@($Selection.pairs).Count) pairs)"
    }
    $step = "      - name: One more test`n        shell: pwsh`n        run: ./tests/Test-Web.ps1"
    # (This repository has two of the sample's three pairs: arena in GDScript and platformer in C#.)
    foreach ($job in $gated | Where-Object { $_ -notin 'zero-config', 'csharp', 'explicit-runners' }) { Assert-Runs (Get-Edited $flowPath (Add-ToJob $job $step)) @($job) 0 "a step added to $job runs $job alone" }
    foreach ($job in 'zero-config', 'csharp', 'explicit-runners') { Assert-Runs (Get-Edited $flowPath (Add-ToJob $job '      run-export: false')) @($job) 0 "an input added to $job runs $job alone" }
    foreach ($job in 'lint', 'plan', 'coverage', 'local-macos') { Assert-Runs (Get-Edited $flowPath (Add-ToJob $job $step)) @() 0 "a step added to $job, which no change selects, adds no other job" }
    Assert-Runs (Get-Edited $flowPath (Add-ToJob 'game-programme' $step)) @() 2 'a step added to game-programme runs the sample of pairs'
    Assert-Runs (Get-Edited $flowPath (Add-ToJob 'changes' $step)) $gated 2 'a step added to the changes job runs everything'
    Assert-Runs (Get-Edited $flowPath ([regex]::Replace($flow, '(?m)^env:\s*$', "env:`n  EXTRA: '1'", 'None'))) $gated 2 "a change to the workflow's env runs everything"
    Assert-Runs (Get-Edited $flowPath ($flow + "defaults:`n  run:`n    shell: bash`n")) $gated 2 'a key added after the jobs runs everything'
    Assert-Runs (Get-Edited $flowPath ($flow.TrimEnd() + "`n`n  brand-new:`n    runs-on: ubuntu-latest`n    steps:`n      - run: 'true'`n")) $gated 2 'a job this script does not know runs everything'
    Assert-Runs (Get-Edited $flowPath (Add-ToJob 'web' '    env: &shared')) $gated 2 'an anchor in a changed job, which other jobs may use, runs everything'
    Assert-Runs (Get-Edited $flowPath ($flow.Replace("`n  web:", "`n  # A note about the next job.`n  web:"))) @() 0 'a comment between two jobs runs nothing'
    Assert-Runs (Get-Edited $flowPath (Add-ToJob 'web' '    env: [&1 a]')) $gated 2 'so does an anchor in a list'
    foreach ($needs in 'needs: [changes, init]', "needs:`n      - changes`n      - init", "needs:`n    - changes`n    - init") {
        Assert-Runs (Get-Edited $flowPath ([regex]::Replace($flow, '(?m)(^  web:\s*?\n)    needs: changes$', "`$1    $needs"))) $gated 2 'a changed job that needs another skippable job, which would skip it, runs everything'
    }
    # Edits that keep the length, the case-folded text or the visible text, and lines a reader could take for layout.
    $web = 'run: ./tests/Test-Web.ps1'
    $scriptStep = "$step`n      - run: |`n          cat <<'X'`n          # one`n          X"
    $withScript = Add-ToJob 'web' $scriptStep
    foreach ($edit in @{ what = 'one letter for another'; from = $flow; to = $flow.Replace($web, 'run: ./tests/Test-Wob.ps1') }, @{ what = 'a letter in capitals'; from = $flow; to = $flow.Replace($web, 'run: ./tests/Test-WEB.ps1') },
        @{ what = 'a character nobody sees'; from = $flow; to = $flow.Replace($web, "$web$([char]0x200B)") }, @{ what = 'the indent of a line'; from = $withScript; to = $withScript.Replace('          # one', '            # one') },
        @{ what = 'a # line in a script'; from = $withScript; to = $withScript.Replace('# one', '# two') }, @{ what = 'a blank line in a script'; from = $withScript; to = $withScript.Replace("          # one`n", "          # one`n`n") }) {
        git -C $temp reset -q --hard $base2
        if ($edit.from -cne $flow) { [System.IO.File]::WriteAllText($flowPath, $edit.from); & $gitCommit 'from' | Out-Null }
        Assert-Runs (Get-Edited $flowPath $edit.to (git -C $temp rev-parse HEAD).Trim()) @('web') 0 "$($edit.what) changed in web runs web"
    }
    $block = [regex]::Match($flow, '(?ms)^  web:\s*?\n.*?(?=^  [a-z][a-z0-9-]*:\s*?$)').Value
    Assert-Runs (Get-Edited $flowPath ($flow.Replace($block, ''))) @() 0 'a job taken out runs nothing in its place'
    git -C $temp reset -q --hard $base2
    [System.IO.File]::WriteAllText($flowPath, $flow.Replace($block, '')); & $gitCommit 'without web' | Out-Null
    Assert-Runs (Get-Edited $flowPath $flow (git -C $temp rev-parse HEAD).Trim()) @('web') 0 'a job put in runs'
    git -C $temp reset -q --hard $base2
    git -C $temp rm -q .github/workflows/self-test.yml .github/scripts/job-patterns.json; & $gitCommit 'without either' | Out-Null
    $bare = (git -C $temp rev-parse HEAD).Trim()
    New-Item -ItemType Directory -Force (Split-Path $flowPath), (Split-Path $tablePath) | Out-Null   # git removed the empty folders
    [System.IO.File]::WriteAllText($flowPath, $flow); [System.IO.File]::WriteAllText($tablePath, $table); & $gitCommit 'both' | Out-Null
    Assert-Runs (Get-Selection -Base $bare -Where $temp -NoFiles) $gated 2 'a base without the workflow and the table runs everything'

    foreach ($job in $gated) {
        $edited = $table | ConvertFrom-Json -AsHashtable
        $edited[$job] = @($edited[$job]) + '^some/new/file$'
        Assert-Runs (Get-Edited $tablePath ($edited | ConvertTo-Json -Depth 4)) @($job) 0 "a pattern added for $job runs $job alone, whatever the order of the entries"
    }
    Assert-Runs (Get-Edited $tablePath $table.Replace('web-smoke', 'web-smoka')) @('web') 0 'a pattern changed for web, with the same length and number, runs web'
    $edited = $table | ConvertFrom-Json -AsHashtable
    $edited.Remove('web')
    git -C $temp reset -q --hard $base2
    [System.IO.File]::WriteAllText($tablePath, ($edited | ConvertTo-Json -Depth 4)); & $gitCommit 'no web entry' | Out-Null
    Assert-Runs (Get-Edited $tablePath $table (git -C $temp rev-parse HEAD).Trim()) @('web') 0 'an entry the base does not have runs its job'
    # As GitHub runs the step, with a base that has neither file: git's exit code must not become the step's.
    $out = "$temp-output.txt"
    pwsh -NoProfile -NonInteractive -Command "`$env:GITHUB_OUTPUT = '$out'; & '$script' -EventName pull_request -Base $bare -Root '$temp'; if (Test-Path variable:LASTEXITCODE) { exit `$LASTEXITCODE }" *> $null
    Assert-True ($LASTEXITCODE -eq 0 -and (Get-Content -Raw -LiteralPath $out) -match '(?m)^web=true') "the step passes when the base lacks the workflow and the table (exit $LASTEXITCODE)"
    Remove-Item -LiteralPath $out
    git -C $temp reset -q --hard $base2
    [System.IO.File]::WriteAllText($tablePath, 'not json'); & $gitCommit 'bad table' | Out-Null
    Assert-Runs (Get-Edited $tablePath $table (git -C $temp rev-parse HEAD).Trim()) $gated 0 'a base whose table cannot be read runs every job'
} finally { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue }

if ($failures.Count) { Write-Host "`n$($failures.Count) failed" -ForegroundColor Red; exit 1 }
Write-Host "`nAll passed"
