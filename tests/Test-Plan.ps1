#!/usr/bin/env pwsh
# Self-test of the plan's gates on a fresh plan: slice.debt and prototype.trailer are automatic and turn true when
# docs/TECH-DEBT.md and docs/TRAILER.md exist (and `plan -Do done` refuses them), slice.budget is manual and names a real
# `bench` command, the trailer template asks what its gate says, and every gate id, template and hyperdot.ps1 flag that
# the plan or any skill quotes exists. The release timeline (plan.json "release") warns on fixed days when Steam's dates
# cannot be kept, and `plan -Json` reports it. The `tests` gate and doctor's test check
# count test frameworks only (not data tables or flows). A hand-broken plan.json fails `plan` with invalid-plan and is a
# warning in `status`. `init` never overwrites an existing test/test_example.gd, and pins its workflow at `@v1`; with
# -Plugin it writes docs/kit-notes.md once. concept.risks wants a non-empty docs/RISKS.md, the optional concept.budget
# does not hold its phase back, beta.placeholders reads assets.json and the Placeholders table of docs/TECH-DEBT.md, and
# `plan -Do reopen` opens a manual gate again. `plan -Do init -Profile jam` writes the jam plan, sized in days. `status`
# lists the GDD's first-session steps with the flows and stubs tagged GDD:S<n>. In production, a warning per missing
# step of the list of what must be made, `currentMilestone`, `unplanned` and `plan -Do link -Phase`. No Godot needed.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$ci = Join-Path $root 'ci/godot/hyperdot.ps1'
$templates = Join-Path $root 'ci/godot/templates'
$dir = Join-Path ([IO.Path]::GetTempPath()) "plan-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
function Invoke-PlanJson([string[]]$Arguments) {
    return pwsh -NoProfile -NonInteractive -File $ci plan -Json -Project $dir @Arguments 2>$null | ConvertFrom-Json
}

$template = Get-Content -LiteralPath (Join-Path $templates 'plan.json') -Raw | ConvertFrom-Json -Depth 10
$jamTemplate = Get-Content -LiteralPath (Join-Path $templates 'plan-jam.json') -Raw | ConvertFrom-Json -Depth 10
$gateIds = @(foreach ($phase in @($template.phases) + @($jamTemplate.phases)) { foreach ($gate in $phase.gates) { $gate.id } })
Assert-True (@($gateIds | Group-Object | Where-Object Count -gt 1).Count -eq 0) 'gate ids are unique across the full and jam templates'

# Flags quoted after "hyperdot.ps1 <command>" in a gate's text must be parameters of the script.
$ast = [System.Management.Automation.Language.Parser]::ParseFile($ci, [ref]$null, [ref]$null)
$parameters = @($ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
foreach ($phase in @($template.phases) + @($jamTemplate.phases)) {
    foreach ($gate in $phase.gates) {
        foreach ($quote in [regex]::Matches($gate.text, 'hyperdot\.ps1 \w+(?<rest>[^:;,)]*)')) {
            foreach ($flag in [regex]::Matches($quote.Groups['rest'].Value, '(?<=\s)-(?<name>[A-Za-z]+)')) {
                Assert-True ($flag.Groups['name'].Value -in $parameters) "$($gate.id) quotes -$($flag.Groups['name'].Value), a hyperdot.ps1 parameter"
            }
        }
    }
}

# Gate ids any skill names exist in the template (plan.json is copied once, so a renamed gate would strand them).
foreach ($skillFile in @(Get-ChildItem -LiteralPath (Join-Path $root '.agents/skills') -Filter 'SKILL.md' -Recurse)) {
    $skill = Get-Content -LiteralPath $skillFile.FullName -Raw
    foreach ($quoted in [regex]::Matches($skill, '`(?<id>(concept|prototype|slice|production|beta|launch|post|jam)\.[a-z0-9]+)`')) {
        Assert-True ($quoted.Groups['id'].Value -in $gateIds) "$($skillFile.Directory.Name) names gate $($quoted.Groups['id'].Value), which plan.json has"
    }
}

# Templates the planning and store-page skills tell an agent to copy exist.
foreach ($skillName in 'game-plan', 'store-page') {
    $text = Get-Content -LiteralPath (Join-Path $root ".agents/skills/$skillName/SKILL.md") -Raw
    foreach ($quoted in [regex]::Matches($text, 'ci/godot/templates/(?<file>[A-Za-z0-9._-]+)')) {
        Assert-True (Test-Path -LiteralPath (Join-Path $templates $quoted.Groups['file'].Value)) "$skillName names templates/$($quoted.Groups['file'].Value), which exists"
    }
}
$planSkill = Get-Content -LiteralPath (Join-Path $root '.agents/skills/game-plan/SKILL.md') -Raw
Assert-True ($planSkill -match 'prototype\.trailer') 'game-plan explains prototype.trailer'

# The trailer template asks what the gate promises, in the talk's order: genre, then hook, content last; three standout
# moments; a feedback column for every mechanic.
$trailerPath = Join-Path $templates 'TRAILER.md'
$trailer = (Test-Path -LiteralPath $trailerPath) ? (Get-Content -LiteralPath $trailerPath -Raw) : ''
Assert-True ($trailer -ne '') 'templates/TRAILER.md exists'
$genre = $trailer.IndexOf('| Genre (first 5 seconds)'); $hook = $trailer.IndexOf('| Hook'); $content = $trailer.IndexOf('| Content (last')
Assert-True ($genre -ge 0 -and $hook -gt $genre -and $content -gt $hook) 'the trailer template orders genre (first 5 seconds), hook, then content'
$moments = [regex]::Match($trailer, '(?s)## Three standout moments\r?\n(?<body>.*?)(\r?\n## |\z)')
Assert-True ($moments.Success -and @([regex]::Matches($moments.Groups['body'].Value, '(?m)^[1-3]\.')).Count -eq 3) 'the trailer template has three standout moments to fill'
Assert-True ($trailer -match '(?m)^\| Mechanic \|.*\| On-screen feedback a viewer sees \|') 'the trailer template pairs each mechanic with its on-screen feedback'

# The release timeline (plan.json "release"), on fixed days: Steam's 21 days after the fee, 2 weeks of Coming Soon,
# 7 business days per review (the store page before the build), the date lock, and the Next Fest demo deadline.
foreach ($lib in 'Common', 'Detect', 'Report', 'Assets', 'Palette', 'WorkingTree', 'Status', 'Plan', 'Content') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
$fields = @($template.release.PSObject.Properties.Name)
Assert-True (@($script:ReleaseDateFields | Where-Object { $_ -notin $fields }).Count -eq 0 -and $fields -contains 'pressPreview') "the plan template has every release field: $($fields -join ', ')"
Assert-True ((Get-BusinessDayCount ([datetime]'2027-03-04') ([datetime]'2027-03-15')) -eq 7 -and (Get-BusinessDayBefore ([datetime]'2027-03-15') 7) -eq [datetime]'2027-03-04') 'business days skip the weekend'

$onTime = Get-ReleaseTimeline ([pscustomobject]@{ date = '2027-03-15'; steamFeePaid = '2027-01-04'; comingSoon = '2026-12-01'; storePageSubmitted = '2026-11-16'
        buildSubmitted = $null; nextFest = '2027-02-22'; demoSubmitted = '2027-01-25'; pressPreview = $false }) ([datetime]'2027-01-04')
$t = $onTime.timeline
Assert-True ($onTime.warnings.Count -eq 0) "a timeline that keeps every rule has no warnings: $($onTime.warnings -join ' | ')"
Assert-True ($t.date -eq '2027-03-15' -and $t.daysLeft -eq 70 -and $t.businessDaysLeft -eq 50 -and -not $t.dateLocked) "days and business days left: $($t | ConvertTo-Json -Depth 10 -Compress)"
Assert-True ($t.deadlines.steamFee -eq '2027-02-22' -and $t.deadlines.comingSoon -eq '2027-03-01' -and $t.deadlines.buildReview -eq '2027-03-04' -and
    $t.deadlines.storePageReview -eq '2026-11-20' -and $t.deadlines.dateLock -eq '2027-03-01' -and $t.deadlines.demoReview -eq '2027-02-01') "deadlines: $($t.deadlines | ConvertTo-Json -Depth 10 -Compress)"

$late = Get-ReleaseTimeline ([pscustomobject]@{ date = '2027-03-15'; steamFeePaid = '2027-03-01'; comingSoon = '2027-03-05'; storePageSubmitted = '2027-03-01'
        nextFest = '2027-02-22'; demoSubmitted = '2027-02-10' }) ([datetime]'2027-03-08')
foreach ($expected in @(
        @('app fee was paid on 2027-03-01, 14 days before release.*at least 21 days', 'a fee paid 14 days before release warns'),
        @('Coming Soon page goes live on 2027-03-05, 10 days before release.*at least 2 weeks', 'Coming Soon 10 days before release warns'),
        @('store page was submitted for review 4 business day\(s\) before its Coming Soon date', 'a store page submitted 4 business days ahead warns'),
        @('^5 business day\(s\) left before release and release\.buildSubmitted is not set', 'no build submitted with 5 business days left warns'),
        @('Next Fest demo was submitted on 2027-02-10, after the 2027-02-01 deadline \(3 weeks', 'a demo submitted after the 3-week deadline warns'))) {
    Assert-True (@($late.warnings | Where-Object { $_ -match $expected[0] }).Count -eq 1) $expected[1]
}
Assert-True ($late.warnings.Count -eq 5) "nothing else: $($late.warnings -join ' | ')"
Assert-True ($late.timeline.dateLocked -and @($late.notes | Where-Object { $_ -match 'is locked' }).Count -eq 1) 'a week before release the date is locked (a note, not a warning)'

$unset = Get-ReleaseTimeline ([pscustomobject]@{ date = '2027-03-15'; comingSoon = 'next week' }) ([datetime]'2027-03-08')
foreach ($expected in "release.comingSoon 'next week' is not a date", 'release.steamFeePaid is not set', 'release.comingSoon is not set', 'release.buildSubmitted is not set') {
    Assert-True (@($unset.warnings | Where-Object { $_.Contains($expected) }).Count -eq 1) "unset dates close to release warn: $expected"
}
Assert-True ($unset.warnings.Count -eq 4) "nothing else when dates are unset: $($unset.warnings -join ' | ')"

$order = Get-ReleaseTimeline ([pscustomobject]@{ date = '2027-06-01'; steamFeePaid = '2027-01-04'; comingSoon = '2027-02-01'; storePageSubmitted = '2027-05-03'
        buildSubmitted = '2027-04-01'; nextFest = '2027-06-14'; pressPreview = $true }) ([datetime]'2027-01-04')
Assert-True (@($order.warnings | Where-Object { $_ -match 'build was submitted for review before the store page' }).Count -eq 1) 'a build submitted before the store page warns'
Assert-True (@($order.warnings | Where-Object { $_ -match 'Next Fest \(2027-06-14\) is on or after release' }).Count -eq 1) 'a Next Fest after release warns'
Assert-True ($order.timeline.deadlines.demoReview -eq '2027-05-10') 'the press preview moves the demo deadline to 5 weeks before'
$none = Get-ReleaseTimeline ([pscustomobject]@{ date = $null }) ([datetime]'2027-01-04')
Assert-True ($null -eq $none.timeline -and $none.warnings.Count -eq 0) 'no release date, no timeline'

# The automatic gates `ci` and `preset` (Test-PlanGate on a made-up project): a workflow that uses the kit
# passes, one that only mentions godot.yml, or none, does not, and neither does a project with no export preset.
$gateDir = Join-Path ([IO.Path]::GetTempPath()) "plan-gate-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
try {
    New-Item -ItemType Directory -Force (Join-Path $gateDir 'plan') | Out-Null
    Set-Content -LiteralPath (Join-Path $gateDir 'plan/plan.json') -Value '{}'
    $gateInfo = [pscustomobject]@{ ProjectDir = $gateDir; Runners = @(); Presets = @() }
    $ciGate = [pscustomobject]@{ id = 'prototype.setup'; check = 'ci' }
    $workflowDir = Join-Path $gateDir '.github/workflows'
    New-Item -ItemType Directory -Force $workflowDir | Out-Null
    function Set-CiFile([string]$Path, [string]$Text) { Set-Content -LiteralPath (Join-Path $gateDir $Path) -Value $Text }
    Assert-True ((Test-PlanGate $ciGate $gateInfo) -eq $false) 'the ci gate is open with no workflow'
    Set-CiFile '.github/workflows/test.yml' "jobs:`n  t:`n    steps:`n      - run: echo godot.yml`n      - uses: actions/checkout@v4`n"
    Assert-True ((Test-PlanGate $ciGate $gateInfo) -eq $false) 'the ci gate stays open for a workflow that only mentions godot.yml'
    Set-CiFile '.github/workflows/other.yml' "jobs:`n  t:`n    uses: someone-else/repo/.github/workflows/godot.yml@v1`n"
    Assert-True ((Test-PlanGate $ciGate $gateInfo) -eq $false) 'the ci gate stays open for another repository''s godot.yml'
    Set-CiFile '.github/workflows/action.yml' "jobs:`n  t:`n    steps:`n      - uses: nick-vas/hyperdot/.github/actions/godot@v1`n"
    Assert-True ((Test-PlanGate $ciGate $gateInfo) -eq $true) 'the ci gate passes for a workflow using the kit''s composite action'
    Remove-Item -LiteralPath (Join-Path $workflowDir 'action.yml')
    Set-CiFile '.github/workflows/hyperdot.yml' "jobs:`n  t:`n    uses: nick-vas/hyperdot/.github/workflows/godot.yml@v1`n"
    Assert-True ((Test-PlanGate $ciGate $gateInfo) -eq $true) 'the ci gate passes for a workflow calling the kit''s reusable workflow'
    Remove-Item -LiteralPath $workflowDir -Recurse -Force
    $presetGate = [pscustomobject]@{ id = 'x.preset'; check = 'preset' }
    Assert-True ((Test-PlanGate $presetGate $gateInfo) -eq $false) 'the preset gate is open with no export preset'
    $gateInfo.Presets = @('Linux')
    Assert-True ((Test-PlanGate $presetGate $gateInfo) -eq $true) 'the preset gate passes with an export preset'
} finally {
    Remove-Item -LiteralPath $gateDir -Recurse -Force -ErrorAction SilentlyContinue
}

# The gates `tests` and `runner:<name>` (#483), on a run history written by hand in a git repository: a runner that exists
# proves nothing; the newest run on the game as it is now does.
$testDir = Join-Path ([IO.Path]::GetTempPath()) "plan-tests-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
try {
    New-Item -ItemType Directory -Force (Join-Path $testDir 'plan'), (Join-Path $testDir '.godot'), (Join-Path $testDir 'test') | Out-Null
    $testHistory = Join-Path $testDir '.godot/hyperdot-history.jsonl'
    Set-Content -LiteralPath (Join-Path $testDir '.gitignore') -Value '.godot/'
    Set-Content -LiteralPath (Join-Path $testDir 'project.godot') -Value "config_version=5`n`n[application]`n`nconfig/name=`"Gates`"`nconfig/features=PackedStringArray(`"4.8`")"
    Set-Content -LiteralPath (Join-Path $testDir 'main.gd') -Value 'extends Node'
    Set-Content -LiteralPath (Join-Path $testDir 'test/test_a.gd') -Value "extends GutTest`nfunc test_a():`n`tpass_test('')"
    Set-Content -LiteralPath (Join-Path $testDir 'playthrough.json') -Value '{ "expect": ["[Run] ending reached"] }'
    & git -C $testDir init -q
    $all = @('architecture', 'gut', 'playthrough', 'validate')
    $testInfo = [pscustomobject]@{ ProjectDir = $testDir; Runners = $all; Presets = @() }
    $suite = [pscustomobject]@{ id = 'beta.tests'; check = 'tests' }
    $bot = [pscustomobject]@{ id = 'production.playthrough'; check = 'runner:playthrough' }
    # One test line on the files as they are now; -Runners (not a full run), -Filter, -NoScope (it stopped before its runners).
    function Add-TestLine([string[]]$Failed = @(), [string[]]$Runners, [string]$Filter = '', [switch]$NoScope, $Coverage = $null, [string]$Code = '', [string[]]$Quarantined = @()) {
        $ok = $Failed.Count -eq 0 -and -not $Code
        $line = [ordered]@{ time = '2026-11-20T10:05:00Z'; started = '2026-11-20T10:00:00Z'; command = 'test'; ok = $ok
            code = $(if ($Code) { $Code } elseif ($ok) { '' } else { 'tests-failed' }); failedRunners = $Failed; tree = (Get-WorkingTreeId $testDir); coverage = $Coverage; quarantined = $Quarantined }
        if (-not $NoScope) {
            $line.scope = [ordered]@{ runners = @($Runners ? $Runners : $all); filter = $Filter }
            if (-not $Runners -and -not $Filter) { $line.scope.full = $true }
        }
        Add-Content -LiteralPath $testHistory -Value ($line | ConvertTo-Json -Compress -Depth 4)
    }
    function Assert-Gate($Gate, [bool]$Met, [string]$Detail, [string]$What) {
        $runner = $Gate.check -replace '^(tests|runner:)', ''
        $g = Get-TestRunGate $testInfo $runner (Get-GateMinCoverage $Gate)
        Assert-True ($g.met -eq $Met -and (Test-PlanGate $Gate $testInfo) -eq $Met -and $g.detail -match $Detail) "$($Gate.id), ${What}: $($g.met), $($g.detail)"
    }
    Assert-Gate $suite $false 'No full test run is recorded on this machine\. Run: .*test' 'a runner exists but never ran'
    Assert-Gate $bot $false 'No playthrough run is recorded.*test -Runners playthrough' 'a runner exists but never ran'
    Assert-True ((Test-PlanGate ([pscustomobject]@{ id = 'slice.tests'; check = 'tests-setup' }) $testInfo) -eq $true) 'tests-setup holds once a test framework is there'
    Add-TestLine -Failed 'gut'
    Assert-Gate $suite $false 'failed \(tests-failed: gut\), on 2026-11-20 10:00 UTC' 'a red suite'
    Assert-Gate $bot $true 'passed on the game as it is now' 'its own runner passed in that run'
    Add-TestLine
    Assert-Gate $suite $true 'passed on the game as it is now' 'a green full run'
    Add-TestLine -Failed 'playthrough' -Runners 'playthrough'
    Assert-Gate $bot $false 'The last playthrough run failed' 'the bot no longer gets there'
    Assert-Gate $suite $true 'passed' 'a run of one runner is not a full run'
    Add-TestLine -Runners 'playthrough' -Filter 'x'
    Assert-Gate $bot $false 'failed' 'a filtered run proves nothing'
    Add-TestLine -Runners 'playthrough'
    Assert-Gate $bot $true 'passed' '-Runners playthrough is enough'
    Add-TestLine -NoScope -Code 'build-failed'
    Assert-Gate $suite $false 'failed \(build-failed\)' 'a run that did not build'
    Assert-Gate $bot $false 'failed \(build-failed\)' 'a run that did not build'
    Add-TestLine
    Set-Content -LiteralPath (Join-Path $testDir 'notes.md') -Value 'a document'
    Assert-Gate $suite $true 'passed' 'a document written since'
    Set-Content -LiteralPath (Join-Path $testDir 'main.gd') -Value "extends Node`nvar speed = 1"
    Assert-Gate $suite $false 'changed since the last passing full test run, on .*\(res://main\.gd\)' 'a script edited since'
    Assert-Gate $bot $false 'changed since the last passing playthrough run' 'a script edited since'
    $testInfo.Runners = @('architecture', 'validate')
    Assert-Gate $suite $false 'No test framework is set up' 'no test framework'
    Assert-Gate $bot $false 'playthrough runner is not set up' 'no playthrough.json'

    # minCoverage: from the newest full run, or an earlier one on the same files; GUT measures none.
    $floor = [pscustomobject]@{ id = 'beta.tests'; check = 'tests'; minCoverage = 70 }
    $testInfo.Runners = $all
    Add-TestLine
    Assert-Gate $floor $false 'GUT measures no coverage' 'a floor GUT cannot measure'
    $all = @('architecture', 'godottest', 'validate')
    $testInfo.Runners = $all
    Add-TestLine
    Assert-Gate $floor $false 'measured no coverage.*test -MinCoverage 70' 'a passing run without -Coverage'
    Add-TestLine -Coverage 64.5
    Assert-Gate $floor $false 'Line coverage is 64\.5%, below the gate''s 70%' 'coverage below the floor'
    Add-TestLine -Coverage 71.2
    Set-Content -LiteralPath (Join-Path $testDir 'notes.md') -Value 'another document'
    Add-TestLine
    Assert-Gate $floor $true 'passed' 'a plain run after one that met the floor, on the same files'
    Set-Content -LiteralPath (Join-Path $testDir 'main.gd') -Value "extends Node`nvar speed = 2"
    Add-TestLine
    Assert-Gate $floor $false 'measured no coverage' 'the coverage of other files does not count'
    Add-Content -LiteralPath $testHistory -Value '{"time":"2026-11-21T10:00:00Z","command":"test","ok":false,"code":"x","scope":{"runners":["playthrough"],"filter":""}}'
    $testInfo.Runners = @($all) + 'playthrough'
    Assert-Gate $bot $false 'The last playthrough run failed' 'a failed line that does not name its runners'
    foreach ($bad in @(@('tests', 0), @('tests', 'high'), @('tests', 101), @('manual', 70))) {
        $said = @(Get-PlanProblems ([pscustomobject]@{ wipLimit = 2; phases = @([pscustomobject]@{ id = 'p'; gates = @([pscustomobject]@{ id = 'g'; check = $bad[0]; minCoverage = $bad[1] }) }) }))
        Assert-True ($said.Count -eq 1 -and $said[0] -match 'minCoverage goes with the check tests') "minCoverage $($bad[1]) on $($bad[0]) is a problem: $($said -join '; ')"
    }

    # The kit itself: closing a phase by a green run starts the next one's clock, after which an edit or a red run does not
    # send the plan back (a red one warns).
    $all = @('architecture', 'gut', 'playthrough', 'validate')
    $testPlan = Join-Path $testDir 'plan/plan.json'
    [ordered]@{ wipLimit = 2; tasks = @(); phases = @(
            [ordered]@{ id = 'beta'; name = 'Beta'; goal = 'g'; startedAt = '2026-11-01T00:00:00Z'; gates = @([ordered]@{ id = 'beta.tests'; text = 't'; check = 'tests' }) },
            [ordered]@{ id = 'launch'; name = 'Launch'; goal = 'g'; gates = @([ordered]@{ id = 'launch.go'; text = 't' }) }) } | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $testPlan
    $askPlan = { pwsh -NoProfile -NonInteractive -File $ci plan -Json -Project $testDir 2>$null | ConvertFrom-Json }
    $before = Get-Content -LiteralPath $testPlan -Raw
    Add-TestLine -Failed 'gut'
    $d = & $askPlan
    Assert-True ($d.currentPhase.id -eq 'beta' -and @($d.nextActions)[0].detail -match 'tests-failed: gut' -and (Get-Content -LiteralPath $testPlan -Raw) -ceq $before) "a red suite holds the phase, and plan writes nothing: $(@($d.nextActions)[0].detail)"
    Add-TestLine
    $d = & $askPlan
    $saved = Get-Content -LiteralPath $testPlan -Raw | ConvertFrom-Json
    Assert-True ($d.ok -and $d.currentPhase.id -eq 'launch' -and $saved.phases[1].PSObject.Properties['startedAt'] -and
        (Get-Content -LiteralPath (Join-Path $testDir 'plan/PLAN.md') -Raw) -match '\[x\] t _\(auto\)_') 'a green suite closes it and starts the next clock'
    Set-Content -LiteralPath (Join-Path $testDir 'main.gd') -Value "extends Node`nvar speed = 3"
    $d = & $askPlan
    Assert-True ($d.currentPhase.id -eq 'launch' -and @($d.warnings | Where-Object { $_ -match 'beta\.tests' }).Count -eq 0) 'an edit in the next phase neither reopens it nor warns'
    Add-TestLine -Failed 'gut'
    $d = & $askPlan
    Assert-True ($d.currentPhase.id -eq 'launch' -and @($d.warnings | Where-Object { $_ -match "Gate 'beta\.tests' \(Beta\) no longer holds" }).Count -eq 1) 'a red suite in the next phase is a warning'

    # Beta reopened by hand: its test gate counts again, and closing beta without a run is a warning.
    $kitPlan = { param([string[]]$More) pwsh -NoProfile -NonInteractive -File $ci plan -Json -Project $testDir @More 2>$null | ConvertFrom-Json }
    function Set-TestPlan([scriptblock]$Change) {
        $p = Get-Content -LiteralPath $testPlan -Raw | ConvertFrom-Json
        & $Change $p
        $p | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $testPlan
    }
    Set-TestPlan { param($p) $p.phases[0].gates = @($p.phases[0].gates) + [pscustomobject]@{ id = 'beta.play'; text = 't' } }
    $d = & $askPlan
    Assert-True ($d.currentPhase.id -eq 'beta' -and (@($d.nextActions | ForEach-Object id) -join ',') -eq 'beta.tests,beta.play') "a reopened phase asks for a run again: $(@($d.nextActions | ForEach-Object id) -join ',')"
    Set-TestPlan { param($p) $p.phases[0].gates = @($p.phases[0].gates) + [pscustomobject]@{ id = 'beta.more'; text = 't' } }
    $d = & $kitPlan @('-Do', 'done', '-Id', 'beta.more')
    Assert-True ($d.currentPhase.id -eq 'beta' -and @($d.warnings | Where-Object { $_ -match 'had no passing run' }).Count -eq 0) 'marking a gate that does not close the phase says nothing'
    $d = & $kitPlan @('-Do', 'done', '-Id', 'beta.play')
    Assert-True ($d.currentPhase.id -eq 'launch' -and @($d.warnings | Where-Object { $_ -match "Gate 'beta\.tests' had no passing run" }).Count -eq 1) "closing it without one warns: $($d.warnings -join ' | ')"

    # A plan from before, whose later clocks never started: falling back to a phase for want of a run does not start its clock.
    Set-TestPlan { param($p) $p.phases = @([pscustomobject]@{ id = 'concept'; name = 'Concept'; goal = 'g'; startedAt = '2026-10-01T00:00:00Z'; gates = @([pscustomobject]@{ id = 'c'; text = 't'; done = $true }) },
            [pscustomobject]@{ id = 'slice'; name = 'Slice'; goal = 'g'; gates = @([pscustomobject]@{ id = 'slice.tests'; text = 't'; check = 'tests' }) },
            [pscustomobject]@{ id = 'production'; name = 'Production'; goal = 'g'; startedAt = $null; gates = @([pscustomobject]@{ id = 'p'; text = 't' }) }) }
    $before = Get-Content -LiteralPath $testPlan -Raw
    $d = & $askPlan
    Assert-True ($d.currentPhase.id -eq 'slice' -and (Get-Content -LiteralPath $testPlan -Raw) -ceq $before -and @($d.warnings | Where-Object { $_ -match "'slice\.tests' now waits for a passing full run.*tests-setup" }).Count -eq 1) "an old plan: no false clock, and a hint at tests-setup: $($d.warnings -join ' | ')"
    Add-TestLine -Quarantined 'gut|test/test_a.gd.test_a'
    $d = & $askPlan
    $saved = Get-Content -LiteralPath $testPlan -Raw | ConvertFrom-Json
    Assert-True ($d.currentPhase.id -eq 'production' -and $saved.phases[2].startedAt -and -not $saved.phases[1].PSObject.Properties['startedAt']) 'after a green run production begins, its "startedAt": null filled in'
    Set-TestPlan { param($p) $p.phases[2].startedAt = $null }
    $testState = Get-PlanState (Read-Plan $testPlan) $testInfo
    Assert-True (@($testState.warnings | Where-Object { $_ -match "'slice\.tests' holds, but 1 failing test\(s\) are quarantined.*test_a" }).Count -eq 1) "a quarantined failure is a warning: $($testState.warnings -join ' | ')"
} finally {
    Remove-Item -LiteralPath $testDir -Recurse -Force -ErrorAction SilentlyContinue
}

# The export-run gate (#288), from made-up history lines: every preset this machine can launch (its own desktop
# platform and Web) passed its newest export -Run and was launched; skipped launches, partial runs, failures and lines
# from before the gate do not count; a project it cannot launch anything of leaves the gate to plan -Do done; a later
# phase that has begun keeps it met with a warning; trimming the history keeps the newest export -Run line.
$runDir = Join-Path ([IO.Path]::GetTempPath()) "plan-exportrun-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
try {
    New-Item -ItemType Directory -Force (Join-Path $runDir 'plan'), (Join-Path $runDir '.godot') | Out-Null
    $native = if ($IsWindows) { 'Windows Desktop' } else { 'Linux' }
    function Set-Presets([string[]]$Platforms) {
        $i = 0
        $text = @(foreach ($p in $Platforms) { "[preset.$i]`n`nname=""$($p -replace '[^A-Za-z]', '')""`nplatform=""$p""`nexport_path=""build/x""`n"; $i++ }) -join "`n"
        Set-Content -LiteralPath (Join-Path $runDir 'export_presets.cfg') -Value $text
    }
    $desk = $native -replace '[^A-Za-z]', ''
    function Set-History([object[]]$Lines) {
        Set-Content -LiteralPath (Join-Path $runDir '.godot/hyperdot-history.jsonl') -Value @($Lines | ForEach-Object { $_ | ConvertTo-Json -Compress -Depth 4 })
    }
    function New-Line([string]$Time, [bool]$Ok, $Presets, $Launched, $Run = $true, [string]$Code = '') {
        $line = [ordered]@{ time = $Time; command = 'export'; ok = $Ok; code = $Code; commit = 'abc1234' }
        if ($null -ne $Run) { $line.run = $Run; $line.presets = @($Presets); $line.launched = @($Launched) }
        return $line
    }
    $runInfo = [pscustomobject]@{ ProjectDir = $runDir; Runners = @(); Presets = @('x') }
    $runGate = [pscustomobject]@{ id = 'slice.export'; check = 'export-run' }
    Set-Presets @($native, 'Web', 'Android')
    Set-History @()
    $g = Get-ExportRunGate $runInfo
    Assert-True ($g.met -eq $false -and $g.detail -match "never launched here: $desk, Web" -and $g.detail -match "export -Run -Preset `"$desk,Web`"") "no export -Run yet: open, naming the presets to launch: $($g.detail)"
    Set-History @((New-Line '2026-11-18T10:00:00Z' $true @($desk, 'Web', 'Android') @($desk, 'Web')))
    $g = Get-ExportRunGate $runInfo
    Assert-True ($g.met -eq $true -and (Test-PlanGate $runGate $runInfo) -eq $true -and $g.detail -match '2026-11-18 10:00 UTC at abc1234') "every launchable preset passed (Android cannot launch here and does not count): $($g.detail)"
    Set-History @((New-Line '2026-11-18T10:00:00Z' $true @($desk, 'Web') @('Web')))
    Assert-True ((Get-ExportRunGate $runInfo).detail -match "'$desk' was not launched") 'an export -Run that skipped the launch proves nothing'
    Set-History @((New-Line '2026-11-18T10:00:00Z' $true @($desk) @($desk)))
    $g = Get-ExportRunGate $runInfo
    Assert-True ($g.met -eq $false -and $g.detail -match 'never launched here: Web') "the stricter rule: a run of one preset leaves the others open: $($g.detail)"
    Set-History @((New-Line '2026-11-18T10:00:00Z' $true @($desk, 'Web') @($desk, 'Web')), (New-Line '2026-11-19T09:30:00Z' $false @($desk) @() -Code 'export-failed'))
    $g = Get-ExportRunGate $runInfo
    Assert-True ($g.met -eq $false -and $g.detail -match "'$desk' failed \(export-failed\) on 2026-11-19 09:30 UTC") "a newer failed export -Run reopens it, with its time and code: $($g.detail)"
    Set-History @((New-Line '2026-11-18T10:00:00Z' $true @($desk, 'Web') @($desk, 'Web')), (New-Line '2026-11-19T09:30:00Z' $false @($desk) @() -Run $false -Code 'export-failed'))
    Assert-True ((Get-ExportRunGate $runInfo).met -eq $true) 'an export without -Run does not count either way'
    Set-History @((New-Line '2026-11-18T10:00:00Z' $true @() @() -Run $null))
    Assert-True ((Get-ExportRunGate $runInfo).met -eq $false) 'a history line from before export recorded -Run counts as no export -Run'
    Set-Presets @('Android', 'iOS')
    $g = Get-ExportRunGate $runInfo
    Assert-True ($null -eq $g.met -and $null -eq (Test-PlanGate $runGate $runInfo) -and $g.detail -match 'can launch none of the presets \(Android, iOS\)' -and $g.detail -match 'plan -Do done') "nothing launchable here: the gate is marked by hand: $($g.detail)"
    Remove-Item -LiteralPath (Join-Path $runDir 'export_presets.cfg')
    $g = Get-ExportRunGate $runInfo
    Assert-True ($g.met -eq $false -and $g.detail -match '^No export preset yet') "no preset at all: open, not marked by hand: $($g.detail)"
    Set-Presets @($native, 'Web')

    # The latch, and the warning for plans made before export-run.
    $plan = [pscustomobject]@{ wipLimit = 3; tasks = @(); phases = @(
            [pscustomobject]@{ id = 'slice'; name = 'Vertical slice'; goal = 'g'; gates = @([pscustomobject]@{ id = 'slice.export'; text = 't'; check = 'export-run' }) },
            [pscustomobject]@{ id = 'launch'; name = 'Launch'; goal = 'g'; gates = @([pscustomobject]@{ id = 'launch.gold'; text = 't'; check = 'preset' }, [pscustomobject]@{ id = 'launch.go'; text = 't' }) }) }
    Set-History @((New-Line '2026-11-18T10:00:00Z' $true @($desk, 'Web') @($desk, 'Web')), (New-Line '2026-11-19T09:30:00Z' $false @($desk) @() -Code 'export-failed'))
    $state = Get-PlanState $plan $runInfo
    $gate = @($state.phases[0].gates)[0]
    Assert-True ($gate.done -eq $false -and $state.current.id -eq 'slice' -and $gate.detail -match "'$desk' failed") 'before the next phase begins, a failed export -Run holds the phase'
    Assert-True (@($state.warnings | Where-Object { $_ -match "Gate 'launch.gold' checks only that an export preset exists" }).Count -eq 1) 'a kit gate still on check preset is a warning naming export-run'
    $plan.phases[1] | Add-Member -NotePropertyName startedAt -NotePropertyValue '2026-11-10T00:00:00Z'
    $state = Get-PlanState $plan $runInfo
    Assert-True (@($state.phases[0].gates)[0].done -eq $true -and $state.current.id -eq 'launch' -and @($state.warnings | Where-Object { $_ -match "Gate 'slice.export' \(Vertical slice\) no longer holds, but a later phase has begun" }).Count -eq 1) 'once a later phase has begun, the gate stays met and the failure is a warning'
    $known = @(Get-PlanProblems ([pscustomobject]@{ phases = @([pscustomobject]@{ id = 'p'; gates = @([pscustomobject]@{ id = 'g'; check = 'export-run' }) }); tasks = @() }))
    Assert-True (@($known | Where-Object { $_ -match 'unknown check' }).Count -eq 0) "export-run is a known check: $($known -join '; ')"

    # Trimming: over 2,500 lines the newest 2,000 stay, plus the newest export -Run line.
    $old = (New-Line '2026-01-01T00:00:00Z' $true @($desk, 'Web') @($desk, 'Web')) | ConvertTo-Json -Compress -Depth 4
    $filler = @(1..2600 | ForEach-Object { '{"time":"2026-11-01T00:00:00Z","command":"test","ok":true,"code":""}' })
    Set-Content -LiteralPath (Join-Path $runDir '.godot/hyperdot-history.jsonl') -Value (@($old) + $filler)
    Start-RunHistory 'doctor' $runDir
    Add-RunHistory $true ''
    $lines = @(Get-Content -LiteralPath (Join-Path $runDir '.godot/hyperdot-history.jsonl'))
    Assert-True ($lines.Count -eq 2001 -and $lines[0] -eq $old -and (Get-ExportRunGate $runInfo).met -eq $true) "trimming keeps the newest export -Run line: $($lines.Count) lines"
} finally {
    Remove-Item -LiteralPath $runDir -Recurse -Force -ErrorAction SilentlyContinue
}

# The style gate (docs/art-checks.md section 4): a palette, and a dated "style target:" line under Choices. The template's
# "yyyy-mm-dd" example, another Choice, a date that is not real or is in the future, and a line outside Choices do not count.
$styleDir = Join-Path ([IO.Path]::GetTempPath()) "plan-style-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
try {
    New-Item -ItemType Directory -Force (Join-Path $styleDir 'docs') | Out-Null
    Set-Content -LiteralPath (Join-Path $styleDir '.gdignore') -Value ''   # no repository root above the project
    $styleInfo = [pscustomobject]@{ ProjectDir = $styleDir; Runners = @(); Presets = @() }
    $styleMd = Join-Path $styleDir 'docs/STYLE.md'
    $today = [datetime]'2026-12-01'
    $g = Get-StyleGate $styleInfo $today
    Assert-True ($g.met -eq $false -and $g.detail -match 'does not exist yet' -and $g.detail -match 'style target') "no STYLE.md: open, saying what to write: $($g.detail)"
    $palette = "## Palette`n`n| Role | Colour |`n|---|---|`n| Ink | #000000 |`n`n"
    foreach ($case in @(
            @("## Choices`n`n- 2026-11-20, style target: B`n", $false, 'no docs/STYLE.md|Palette', 'no palette'),
            @("$palette## Choices`n`n- yyyy-mm-dd, style target: <direction and why>`n", $false, 'no dated', "the template's example"),
            @("$palette## Choices`n`n- 2026-11-20, hud: bigger numbers`n", $false, 'no dated', 'another Choice'),
            @("$palette## Choices`n`n- 2026-02-30, style target: B`n", $false, 'no dated', 'a date that does not exist'),
            @("$palette## Choices`n`n- 2026-12-24, style target: B`n", $false, 'no dated', 'a date in the future'),
            @("$palette## Notes`n`n- 2026-11-20, style target: B`n", $false, 'no dated', 'a line outside Choices'),
            @("$palette## Choices`n`n- 2026-11-29, hud: smaller`n- 2026-11-20, style target: direction B, warm rim light`n", $true, '^Style target chosen on 2026-11-20 \(docs/STYLE.md line 10\)$', 'a real pick under Choices'))) {
        Set-Content -LiteralPath $styleMd -Value $case[0] -NoNewline
        $g = Get-StyleGate $styleInfo $today
        Assert-True ($g.met -eq $case[1] -and $g.detail -match $case[2]) "style, $($case[3]): $($g.detail)"
    }
    $styleCheck = [pscustomobject]@{ id = 'slice.style'; check = 'style' }
    $knownStyle = @(Get-PlanProblems ([pscustomobject]@{ phases = @([pscustomobject]@{ id = 'p'; gates = @($styleCheck) }); tasks = @() }))
    Assert-True (@($knownStyle | Where-Object { $_ -match 'unknown check' }).Count -eq 0) 'style is a known check'
    $template = Get-Content -LiteralPath (Join-Path $root 'ci/godot/templates/plan.json') -Raw | ConvertFrom-Json
    $ids = @($template.phases | ForEach-Object { $_.gates } | ForEach-Object { "$($_.id)=$($_.check)" })
    Assert-True ($ids -contains 'slice.style=style' -and $ids -contains 'beta.artlock=manual') "the template has the style and art-lock gates: $(@($ids | Where-Object { $_ -match 'style|artlock' }) -join ', ')"
    $jam = Get-Content -LiteralPath (Join-Path $root 'ci/godot/templates/plan-jam.json') -Raw
    Assert-True ($jam -notmatch 'slice\.style|beta\.artlock') 'the jam plan has neither'
} finally {
    Remove-Item -LiteralPath $styleDir -Recurse -Force -ErrorAction SilentlyContinue
}

# The verdict gate (#289): only a line recording one verdict counts; the template's wording, a placeholder in parentheses,
# comments and code blocks do not. The file is looked up from the repository root, then the Godot project.
$verdictDir = Join-Path ([IO.Path]::GetTempPath()) "plan-verdict-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
try {
    New-Item -ItemType Directory -Force (Join-Path $verdictDir 'plan'), (Join-Path $verdictDir 'docs') | Out-Null
    $verdictInfo = [pscustomobject]@{ ProjectDir = $verdictDir; Runners = @(); Presets = @() }
    $decisions = Join-Path $verdictDir 'docs/DECISIONS.md'
    $verdictGate = [pscustomobject]@{ id = 'prototype.verdict'; check = 'verdict:docs/DECISIONS.md' }
    $v = Get-VerdictGate $verdictInfo 'docs/DECISIONS.md'
    Assert-True ($v.met -eq $false -and $v.detail -match 'does not exist yet' -and $v.detail -match 'Verdict: PROCEED') "no DECISIONS.md: open, saying what to write: $($v.detail)"
    foreach ($case in @(
            @("# Decisions`n`nThe loop tested well with five players.`n", $false, 'has no verdict line', 'evidence but no verdict line'),
            @("# Decisions`n`nEvidence: 5 of 6 players asked for another run.`n`nVerdict: (owner to write: PROCEED, PIVOT or KILL)`n", $false, 'line 5 is still a placeholder', "Slay the Brick's placeholder"),
            @("Verdict: PROCEED, PIVOT or KILL`n", $false, 'line 1 is still a placeholder', "the template's wording"),
            @("Verdict: PROCEED / PIVOT / KILL`n", $false, 'still a placeholder', 'a slash-separated list'),
            @("<!--`nVerdict: PROCEED`n-->`nVerdict: TBD`n", $false, 'line 4 is still a placeholder', 'a verdict inside a comment, with the line numbers kept'),
            @("``````text`nVerdict: KILL`n``````n", $false, 'has no verdict line', 'a verdict inside a code block'),
            @("# Decisions`n`nVerdict: PIVOT`n", $true, '^Verdict: PIVOT \(docs/DECISIONS.md line 3\)$', 'a plain verdict line'),
            @("**Verdict:** proceed`n", $true, '^Verdict: PROCEED', 'bold, lower case'),
            @("- Verdict: Kill - nobody played twice`n", $true, '^Verdict: KILL', 'a list item with a reason'),
            @("## Verdict: Proceed, though we may pivot the art`n", $true, '^Verdict: PROCEED', 'a heading whose reason names another word'),
            @("Verdict: (owner to write)`n`nVerdict: PROCEED`n", $true, 'line 3', 'a placeholder, then the real line'))) {
        Set-Content -LiteralPath $decisions -Value $case[0] -NoNewline
        $v = Get-VerdictGate $verdictInfo 'docs/DECISIONS.md'
        Assert-True ($v.met -eq $case[1] -and $v.detail -match $case[2]) "verdict, $($case[3]): $($v.detail)"
    }
    Assert-True ((Test-PlanGate $verdictGate $verdictInfo) -eq $true) 'Test-PlanGate answers the verdict check'
    $known = @(Get-PlanProblems ([pscustomobject]@{ phases = @([pscustomobject]@{ id = 'p'; gates = @($verdictGate) }); tasks = @() }))
    Assert-True (@($known | Where-Object { $_ -match 'unknown check' }).Count -eq 0) 'verdict:<path> is a known check'
    $plan = [pscustomobject]@{ wipLimit = 3; tasks = @(); phases = @(
            [pscustomobject]@{ id = 'prototype'; name = 'Prototype'; goal = 'g'; gates = @([pscustomobject]@{ id = 'prototype.verdict'; text = 't'; check = 'verdict:docs/DECISIONS.md' }) }) }
    Set-Content -LiteralPath $decisions -Value "Verdict: (owner to write: PROCEED, PIVOT or KILL)`n" -NoNewline
    $state = Get-PlanState $plan $verdictInfo
    $gate = @($state.phases[0].gates)[0]
    Assert-True ($gate.done -eq $false -and $gate.detail -match 'still a placeholder' -and $state.current.id -eq 'prototype') "the placeholder holds the prototype open, and the gate's detail says why: $($gate.detail)"
    $plan.phases[0].gates[0].check = 'file:docs/DECISIONS.md'
    $state = Get-PlanState $plan $verdictInfo
    Assert-True (@($state.warnings | Where-Object { $_ -match "Gate 'prototype.verdict' passes on any text in docs/DECISIONS.md" -and $_ -match 'verdict:docs/DECISIONS.md' }).Count -eq 1) 'a plan made before is warned to use verdict:docs/DECISIONS.md'
} finally {
    Remove-Item -LiteralPath $verdictDir -Recurse -Force -ErrorAction SilentlyContinue
}

try {
    New-Item -ItemType Directory -Force $dir | Out-Null
    Set-Content -LiteralPath (Join-Path $dir 'project.godot') -Value "config_version=5`n`n[application]`n`nconfig/name=""Plan Fixture""`n"
    pwsh -NoProfile -NonInteractive -File $ci plan -Do init -Project $dir 2>$null | Out-Null
    $planPath = Join-Path $dir 'plan/plan.json'
    Assert-True (Test-Path -LiteralPath $planPath) 'plan -Do init writes plan/plan.json'

    $fresh = Get-Content -LiteralPath $planPath -Raw

    # The concept phase: concept.risks wants a docs/RISKS.md with something in it (an empty file is not a risk log), and
    # the optional concept.budget does not hold the phase back.
    $d = Invoke-PlanJson @()
    $risks = @($d.nextActions) | Where-Object id -eq 'concept.risks'
    $budgetGate = @($d.nextActions) | Where-Object id -eq 'concept.budget'
    Assert-True ($d.ok -and $d.currentPhase.id -eq 'concept' -and $risks -and $risks.auto -and $risks.check -eq 'file:docs/RISKS.md' -and -not $risks.optional) 'concept.risks is open and checked automatically from docs/RISKS.md'
    Assert-True ($budgetGate -and $budgetGate.optional -eq $true -and $budgetGate.check -eq 'file:docs/BUDGET.md') 'concept.budget is optional and checked from docs/BUDGET.md'
    New-Item -ItemType Directory -Force (Join-Path $dir 'docs') | Out-Null
    Set-Content -LiteralPath (Join-Path $dir 'docs/RISKS.md') -Value "  `n"
    $d = Invoke-PlanJson @()
    Assert-True ($d.ok -and 'concept.risks' -in @($d.nextActions | ForEach-Object id)) 'an empty docs/RISKS.md leaves concept.risks open'
    Set-Content -LiteralPath (Join-Path $dir 'docs/RISKS.md') -Value "| Risk | Likelihood | Impact | Retired by |`n|---|---|---|---|`n| Netcode never built | high | high | prototype week 2 |"
    Set-Content -LiteralPath (Join-Path $dir 'docs/GDD.md') -Value "# Plan Fixture`n"
    foreach ($gate in 'concept.scope', 'concept.decisions', 'concept.market', 'concept.name', 'concept.kill') { Invoke-PlanJson @('-Do', 'done', '-Id', $gate) | Out-Null }
    $d = Invoke-PlanJson @()
    $concept = @($d.phases) | Where-Object id -eq 'concept'
    Assert-True ($d.ok -and $concept.complete -and $d.currentPhase.id -eq 'prototype') "with every other concept gate met, the open concept.budget does not hold the phase back: $(if ($d.ok) { $d.currentPhase.id } else { $d.error.message })"
    $refused = Invoke-PlanJson @('-Do', 'done', '-Id', 'concept.risks')
    Assert-True (-not $refused.ok -and $refused.error.code -eq 'auto-gate') 'plan -Do done refuses concept.risks (auto-gate)'
    Remove-Item -LiteralPath (Join-Path $dir 'docs') -Recurse -Force
    Set-Content -LiteralPath $planPath -Value $fresh -Encoding utf8

    # The prototype phase: concept dropped from this copy, so the prototype is the current phase.
    $plan = $fresh | ConvertFrom-Json -Depth 10
    $plan.phases = @($plan.phases | Where-Object id -eq 'prototype')
    $plan | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $planPath -Encoding utf8
    $d = Invoke-PlanJson @()
    $next = @($d.nextActions)
    $ids = @($next | ForEach-Object id)
    $trailerGate = $next | Where-Object id -eq 'prototype.trailer'
    Assert-True ($d.ok -and $d.currentPhase.id -eq 'prototype') 'the prototype is the current phase'
    Assert-True ($trailerGate -and $trailerGate.auto -and $trailerGate.check -eq 'file:docs/TRAILER.md') 'prototype.trailer is open and checked automatically from docs/TRAILER.md'
    Assert-True ($trailerGate -and $trailerGate.text -match 'genre' -and $trailerGate.text -match 'hook' -and
        $trailerGate.text -match 'standout moments' -and $trailerGate.text -match 'on-screen feedback') 'prototype.trailer names genre, hook, standout moments and on-screen feedback'
    Assert-True ($trailerGate -and [array]::IndexOf($ids, 'prototype.trailer') -lt [array]::IndexOf($ids, 'prototype.loop') -and
        [array]::IndexOf($ids, 'prototype.trailer') -lt [array]::IndexOf($ids, 'prototype.verdict')) 'the trailer is written before the loop is built and before the verdict'
    $refused = Invoke-PlanJson @('-Do', 'done', '-Id', 'prototype.trailer')
    Assert-True (-not $refused.ok -and $refused.error.code -eq 'auto-gate') 'plan -Do done refuses prototype.trailer (auto-gate)'
    New-Item -ItemType Directory -Force (Join-Path $dir 'docs') | Out-Null
    if ($trailer) { Set-Content -LiteralPath (Join-Path $dir 'docs/TRAILER.md') -Value $trailer.Replace('{{GAME}}', 'Plan Fixture') }
    $d = Invoke-PlanJson @()
    Assert-True ($d.ok -and 'prototype.trailer' -notin @($d.nextActions | ForEach-Object id)) 'prototype.trailer is done once docs/TRAILER.md exists'

    # Earlier phases are the user's to finish; dropping them from this copy makes the slice the current phase.
    $plan = $fresh | ConvertFrom-Json -Depth 10
    $plan.phases = @($plan.phases | Where-Object id -eq 'vertical-slice')
    $plan | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $planPath -Encoding utf8

    $d = Invoke-PlanJson @()
    $next = @($d.nextActions)
    $ids = @($next | ForEach-Object id)
    $debt = $next | Where-Object id -eq 'slice.debt'
    $budget = $next | Where-Object id -eq 'slice.budget'
    $verdict = $next | Where-Object id -eq 'slice.verdict'
    Assert-True ($d.ok -and $d.currentPhase.id -eq 'vertical-slice') 'the vertical slice is the current phase'
    Assert-True ($debt -and $debt.auto -and $debt.check -eq 'file:docs/TECH-DEBT.md') 'slice.debt is open and checked automatically from docs/TECH-DEBT.md'
    Assert-True ($budget -and -not $budget.auto -and $budget.text -match 'bench -Scene \S+.* -BudgetMs ' -and $budget.text -match 'level of detail') 'slice.budget is manual and names bench -Scene ... -BudgetMs at production density'
    Assert-True ($verdict -and $verdict.text -match 'tech demo' -and $verdict.text -match 'tech debt') 'slice.verdict weighs the experience and the tech debt'
    Assert-True ([array]::IndexOf($ids, 'slice.debt') -lt [array]::IndexOf($ids, 'slice.verdict') -and
        [array]::IndexOf($ids, 'slice.budget') -lt [array]::IndexOf($ids, 'slice.verdict')) 'the debt and budget gates come before the verdict'

    $refused = Invoke-PlanJson @('-Do', 'done', '-Id', 'slice.debt')
    Assert-True (-not $refused.ok -and $refused.error.code -eq 'auto-gate') 'plan -Do done refuses slice.debt (auto-gate)'

    New-Item -ItemType Directory -Force (Join-Path $dir 'docs') | Out-Null
    Copy-Item -LiteralPath (Join-Path $templates 'TECH-DEBT.md') (Join-Path $dir 'docs/TECH-DEBT.md')
    $doneBefore = @($d.phases)[0].gatesDone
    $d = Invoke-PlanJson @()
    Assert-True ($d.ok -and 'slice.debt' -notin @($d.nextActions | ForEach-Object id) -and @($d.phases)[0].gatesDone -eq $doneBefore + 1) 'slice.debt is done once docs/TECH-DEBT.md exists'

    $d = Invoke-PlanJson @('-Do', 'done', '-Id', 'slice.budget')
    Assert-True ($d.ok -and 'slice.budget' -notin @($d.nextActions | ForEach-Object id)) 'slice.budget is marked done by hand'

    # plan -Do reopen undoes done for a manual gate; an automatic gate, an unknown gate and a missing -Id are refused.
    $d = Invoke-PlanJson @('-Do', 'reopen', '-Id', 'slice.budget')
    Assert-True ($d.ok -and 'slice.budget' -in @($d.nextActions | ForEach-Object id)) 'plan -Do reopen opens slice.budget again'
    $gate = @((Get-Content -LiteralPath $planPath -Raw | ConvertFrom-Json).phases.gates | Where-Object id -eq 'slice.budget')[0]
    Assert-True (-not $gate.PSObject.Properties['done']) 'and plan.json no longer marks it done'
    $d = Invoke-PlanJson @('-Do', 'reopen', '-Id', 'slice.budget')
    Assert-True ($d.ok -and 'slice.budget' -in @($d.nextActions | ForEach-Object id)) 'reopening an open gate changes nothing'
    foreach ($case in @(@('slice.debt', 'auto-gate'), @('no.such.gate', 'unknown-gate'), @('', 'invalid-arguments'))) {
        $refused = Invoke-PlanJson @('-Do', 'reopen', '-Id', $case[0])
        Assert-True (-not $refused.ok -and $refused.error.code -eq $case[1]) "plan -Do reopen -Id '$($case[0])' fails with $($case[1]): $(if (-not $refused.ok) { $refused.error.code })"
    }
    $d = Invoke-PlanJson @('-Do', 'done', '-Id', 'slice.budget')
    Assert-True ($d.ok -and 'slice.budget' -notin @($d.nextActions | ForEach-Object id)) 'and it can be marked done again'

    # plan -Json reports the release timeline; five days out with no other date, the app fee is flagged and the date locked.
    Assert-True ($null -eq $d.release) 'a plan without a release date reports no release'
    $plan = Get-Content -LiteralPath $planPath -Raw | ConvertFrom-Json -Depth 10
    $plan.release.date = [datetime]::UtcNow.Date.AddDays(5).ToString('yyyy-MM-dd', [cultureinfo]::InvariantCulture)
    $plan | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $planPath -Encoding utf8
    $d = Invoke-PlanJson @()
    Assert-True ($d.ok -and $d.release.daysLeft -eq 5 -and $d.release.dateLocked -eq $true -and $d.release.deadlines.steamFee) "plan -Json reports the release: $($d.release | ConvertTo-Json -Depth 10 -Compress)"
    Assert-True (@($d.warnings | Where-Object { $_ -match 'release\.steamFeePaid is not set' }).Count -eq 1) "plan warns that the app fee is not recorded five days before release: $($d.warnings -join ' | ')"

    # The tests gate and doctor's test check count test frameworks only: data tables and flows are checks, not tests.
    Set-Content -LiteralPath (Join-Path $dir 'data.json') -Value '{}'
    Set-Content -LiteralPath (Join-Path $dir 'start.flow.json') -Value '{ "steps": [] }'
    $d = Invoke-PlanJson @()
    Assert-True ($d.ok -and 'slice.tests' -in @($d.nextActions | ForEach-Object id)) 'slice.tests stays open with only the data and flows runners'
    $doctor = pwsh -NoProfile -NonInteractive -File $ci doctor -Json -Project $dir 2>$null | ConvertFrom-Json
    Assert-True (@($doctor.checks | Where-Object { $_.status -eq 'WARN' -and $_.message -match '^No tests found' }).Count -eq 1) "doctor warns that there are no tests: $(@($doctor.checks | Where-Object { $_.message -match 'test' } | ForEach-Object message) -join ' | ')"
    Set-Content -LiteralPath (Join-Path $dir 'test_paddle.gd') -Value "extends GutTest`n`nfunc test_paddle():`n`tassert_true(true)`n"
    $d = Invoke-PlanJson @()
    Assert-True ($d.ok -and 'slice.tests' -notin @($d.nextActions | ForEach-Object id)) 'slice.tests is done once a GUT test exists'

    # beta.placeholders: open while nothing says what is left (no TECH-DEBT.md, no assets.json), while the Placeholders
    # table of docs/TECH-DEBT.md has a row, or while an assets.json entry is "placeholder": true.
    $plan = $fresh | ConvertFrom-Json -Depth 10
    $plan.phases = @($plan.phases | Where-Object id -eq 'alpha-beta')
    $plan | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $planPath -Encoding utf8
    Remove-Item -LiteralPath (Join-Path $dir 'docs/TECH-DEBT.md') -Force
    $placeholderOpen = { param($Doc) $Doc.ok -and 'beta.placeholders' -in @($Doc.nextActions | ForEach-Object id) }
    $d = Invoke-PlanJson @()
    $gate = @($d.nextActions) | Where-Object id -eq 'beta.placeholders'
    Assert-True ((& $placeholderOpen $d) -and $gate.auto -and $gate.check -eq 'placeholders') 'beta.placeholders is automatic and open with neither docs/TECH-DEBT.md nor assets.json'
    $debtText = (Get-Content -LiteralPath (Join-Path $templates 'TECH-DEBT.md') -Raw).Replace('{{GAME}}', 'Plan Fixture')
    Set-Content -LiteralPath (Join-Path $dir 'docs/TECH-DEBT.md') -Value $debtText
    $d = Invoke-PlanJson @()
    Assert-True ($d.ok -and -not (& $placeholderOpen $d)) 'the template TECH-DEBT.md, whose Placeholders table is empty, meets beta.placeholders'
    $withRow = $debtText.Replace("|---|---|---|---|`n| | | | |", "|---|---|---|---|`n| art/boss.png | the final boss sprite | me | M3 |").Replace("|---|---|---|---|`r`n| | | | |", "|---|---|---|---|`r`n| art/boss.png | the final boss sprite | me | M3 |")
    Set-Content -LiteralPath (Join-Path $dir 'docs/TECH-DEBT.md') -Value $withRow
    $d = Invoke-PlanJson @()
    Assert-True ($withRow -ne $debtText -and (& $placeholderOpen $d)) 'a row in the Placeholders table opens it'
    Set-Content -LiteralPath (Join-Path $dir 'docs/TECH-DEBT.md') -Value $debtText
    Set-Content -LiteralPath (Join-Path $dir 'assets.json') -Value '{ "assets": [ { "path": "art/boss.png", "source": "own", "licence": "proprietary", "placeholder": true } ] }'
    $d = Invoke-PlanJson @()
    Assert-True (& $placeholderOpen $d) 'an assets.json entry marked "placeholder": true opens it'
    Set-Content -LiteralPath (Join-Path $dir 'assets.json') -Value '{ "assets": [ { "path": "art/boss.png", "source": "own", "licence": "proprietary", "placeholder": false } ] }'
    $d = Invoke-PlanJson @()
    Assert-True ($d.ok -and -not (& $placeholderOpen $d)) 'with "placeholder": false it is met again'
} finally {
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
}

# plan -Do init -Profile jam: phases sized in days, with the jam's gates; a day over the timebox warns in days.
$jam = Join-Path ([IO.Path]::GetTempPath()) "plan-jam-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
try {
    New-Item -ItemType Directory -Force $jam | Out-Null
    Set-Content -LiteralPath (Join-Path $jam 'project.godot') -Value "config_version=5`n`n[application]`n`nconfig/name=""Jam""`n"
    $d = pwsh -NoProfile -NonInteractive -File $ci plan -Do init -Profile jam -Json -Project $jam 2>$null | ConvertFrom-Json
    $jamPath = Join-Path $jam 'plan/plan.json'
    $jamPlan = Get-Content -LiteralPath $jamPath -Raw | ConvertFrom-Json -Depth 10
    Assert-True ($d.ok -and $jamPlan.profile -eq 'jam' -and $jamPlan.game -eq 'Jam') 'plan -Do init -Profile jam writes a jam plan'
    $days = @($jamPlan.phases | ForEach-Object { if ($_.PSObject.Properties['timeboxDays']) { [double]$_.timeboxDays } })
    Assert-True ($days.Count -eq @($jamPlan.phases).Count -and @($jamPlan.phases | Where-Object { $_.PSObject.Properties['timeboxWeeks'] }).Count -eq 0) "every jam phase is sized in days: $($days -join ', ')"
    $sum = ($days | Select-Object -First 4 | Measure-Object -Sum).Sum
    Assert-True ($sum -ge 2 -and $sum -le 9) "the jam itself (all but the last phase) fits a 2- to 9-day jam: $sum days"
    $d = pwsh -NoProfile -NonInteractive -File $ci plan -Json -Project $jam 2>$null | ConvertFrom-Json
    $ids = @($d.nextActions | ForEach-Object id)
    Assert-True ($d.ok -and $d.currentPhase.id -eq 'jam-concept' -and $d.currentPhase.timeboxDays -eq 1 -and $null -ne $d.currentPhase.elapsedDays) "the jam starts in jam-concept, 1 day: $(if ($d.ok) { $d.currentPhase | ConvertTo-Json -Depth 10 -Compress } else { $d.error.message })"
    Assert-True ($ids.Count -gt 0 -and $ids[0] -eq 'jam.platform' -and 'jam.gdd' -in $ids) "'browser build?' comes first, then the jam GDD: $($ids -join ', ')"
    Assert-True ((Get-Content -LiteralPath (Join-Path $jam 'plan/PLAN.md') -Raw) -match '## Theme and core feel \(current, 1 day\)') 'PLAN.md sizes the phase in days'
    $jamPlan.phases[0].startedAt = [datetime]::UtcNow.AddDays(-2).ToString('o')
    $jamPlan | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $jamPath -Encoding utf8
    $d = pwsh -NoProfile -NonInteractive -File $ci plan -Json -Project $jam 2>$null | ConvertFrom-Json
    Assert-True ($d.ok -and @($d.warnings | Where-Object { $_ -match "is 2 days in, over its 1-day timebox" }).Count -eq 1) "two days into a one-day phase warns in days: $($d.warnings -join ' | ')"
    $d = pwsh -NoProfile -NonInteractive -File $ci plan -Do init -Json -Project $jam 2>$null | ConvertFrom-Json
    Assert-True ($d.ok -and (Get-Content -LiteralPath $jamPath -Raw | ConvertFrom-Json).profile -eq 'jam') 'init again leaves the jam plan as it is'
} finally {
    Remove-Item -LiteralPath $jam -Recurse -Force -ErrorAction SilentlyContinue
}

# A day-first culture (Greek here) must read the phase's start time back: it once failed with "String '10/23/2026
# 05:57:27' was not recognized as a valid DateTime" on every plan command after init.
$culture = Join-Path ([IO.Path]::GetTempPath()) "plan-culture-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
try {
    New-Item -ItemType Directory -Force $culture | Out-Null
    Set-Content -LiteralPath (Join-Path $culture 'project.godot') -Value "config_version=5`n`n[application]`n`nconfig/name=""Culture""`n"
    $command = "[cultureinfo]::CurrentCulture = 'el-GR'; & '$ci' plan -Do init -Project '$culture' *> `$null; & '$ci' plan -Do add -Title Task -Json -Project '$culture' 2>`$null"
    $added = pwsh -NoProfile -NonInteractive -Command $command | ConvertFrom-Json
    Assert-True ($added.ok) 'plan reads its start time back under a day-first culture (el-GR)'
    Assert-True ((ConvertTo-UtcTime ([datetime]::new(2026, 10, 23, 5, 57, 27, [DateTimeKind]::Utc))) -eq [datetime]::new(2026, 10, 23, 5, 57, 27, [DateTimeKind]::Utc) -and
        (ConvertTo-UtcTime '2026-10-23T05:57:27.0000000Z') -eq [datetime]::new(2026, 10, 23, 5, 57, 27, [DateTimeKind]::Utc)) 'ConvertTo-UtcTime keeps a UTC DateTime and reads an ISO string as the same instant'
} finally {
    Remove-Item -LiteralPath $culture -Recurse -Force -ErrorAction SilentlyContinue
}

# A hand-broken plan: plan fails with invalid-plan (not unexpected-error), and status, which never fails on what it finds,
# warns and reports plan as null.
$broken = Join-Path ([IO.Path]::GetTempPath()) "plan-broken-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
try {
    New-Item -ItemType Directory -Force $broken | Out-Null
    Set-Content -LiteralPath (Join-Path $broken 'project.godot') -Value "config_version=5`n`n[application]`n`nconfig/name=""Broken""`n"
    pwsh -NoProfile -NonInteractive -File $ci plan -Do init -Project $broken 2>$null | Out-Null
    $brokenPath = Join-Path $broken 'plan/plan.json'
    $good = Get-Content -LiteralPath $brokenPath -Raw
    $noWip = $good | ConvertFrom-Json -Depth 10
    $noWip.PSObject.Properties.Remove('wipLimit')
    $badCheck = $good | ConvertFrom-Json -Depth 10
    $badCheck.phases[0].gates[1] | Add-Member -NotePropertyName check -NotePropertyValue 'files:docs/x.md' -Force
    foreach ($case in @(@('no wipLimit', ($noWip | ConvertTo-Json -Depth 10), 'wipLimit'), @('an unknown check', ($badCheck | ConvertTo-Json -Depth 10), 'files:docs/x\.md'),
            @('broken JSON', '{ "phases": [', 'not valid JSON'))) {
        Set-Content -LiteralPath $brokenPath -Value $case[1] -Encoding utf8
        $d = pwsh -NoProfile -NonInteractive -File $ci plan -Json -Project $broken 2>$null | ConvertFrom-Json
        Assert-True (-not $d.ok -and $d.error.code -eq 'invalid-plan' -and $d.error.message -match $case[2]) "plan with $($case[0]) fails with invalid-plan: $($d.error.code) $($d.error.message)"
        $s = pwsh -NoProfile -NonInteractive -File $ci status -Json -Project $broken 2>$null | ConvertFrom-Json
        Assert-True ($s.ok -and $null -eq $s.plan -and @($s.warnings | Where-Object { $_ -match 'cannot be read' -and $_ -match $case[2] }).Count -eq 1) "status with $($case[0]) warns and reports no plan: $(if ($s.ok) { $s.warnings -join ' | ' } else { $s.error.message })"
    }

    # A plan.json with no "tasks" is a plan with none: plan, plan -Do add and status work, and add creates the list.
    $noTasks = $good | ConvertFrom-Json -Depth 10
    $noTasks.PSObject.Properties.Remove('tasks')
    Set-Content -LiteralPath $brokenPath -Value ($noTasks | ConvertTo-Json -Depth 10) -Encoding utf8
    $d = pwsh -NoProfile -NonInteractive -File $ci plan -Json -Project $broken 2>$null | ConvertFrom-Json
    Assert-True ($d.ok -and @($d.tasks).Count -eq 0) "plan with no tasks property works: $(if ($d.ok) { 'ok' } else { $d.error.message })"
    $s = pwsh -NoProfile -NonInteractive -File $ci status -Json -Project $broken 2>$null | ConvertFrom-Json
    Assert-True ($s.ok -and $null -ne $s.plan) "status with no tasks property reads the plan: $(if ($s.ok) { $s.warnings -join ' | ' } else { $s.error.message })"
    $d = pwsh -NoProfile -NonInteractive -File $ci plan -Do add -Title 'First task' -Json -Project $broken 2>$null | ConvertFrom-Json
    Assert-True ($d.ok) "plan -Do add on a plan with no tasks property works: $(if ($d.ok) { 'ok' } else { $d.error.message })"
    $after = Get-Content -LiteralPath $brokenPath -Raw | ConvertFrom-Json -Depth 10
    Assert-True (@($after.tasks).Count -eq 1 -and $after.tasks[0].title -eq 'First task') 'add created the tasks list'
} finally {
    Remove-Item -LiteralPath $broken -Recurse -Force -ErrorAction SilentlyContinue
}

# The plan names the game as its project does: "My Game" stays "My Game" (the file-name slug is My-Game), and a name with
# no ASCII letters is not emptied.
foreach ($gameName in 'My Game', 'ゲーム') {
    $named = Join-Path ([IO.Path]::GetTempPath()) "plan-name-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
    try {
        New-Item -ItemType Directory -Force $named | Out-Null
        Set-Content -LiteralPath (Join-Path $named 'project.godot') -Value "config_version=5`n`n[application]`n`nconfig/name=""$gameName""`n" -Encoding utf8
        pwsh -NoProfile -NonInteractive -File $ci plan -Do init -Project $named 2>$null | Out-Null
        $namedPlan = Get-Content -LiteralPath (Join-Path $named 'plan/plan.json') -Raw | ConvertFrom-Json -Depth 10
        $title = (Get-Content -LiteralPath (Join-Path $named 'plan/PLAN.md') -TotalCount 1)
        Assert-True ($namedPlan.game -eq $gameName -and $title -eq "# $gameName plan") "plan.game keeps the project's name '$gameName': '$($namedPlan.game)', $title"
    } finally {
        Remove-Item -LiteralPath $named -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# init sets up the project the plan's gates check: it adds a starter test, but never over a file the user already has
# (here a test of that name that extends GUT's script by path, so it is not found as a GutTest).
$starter = Join-Path ([IO.Path]::GetTempPath()) "plan-init-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
try {
    New-Item -ItemType Directory -Force (Join-Path $starter 'test') | Out-Null
    Set-Content -LiteralPath (Join-Path $starter 'project.godot') -Value "config_version=5`n`n[application]`n`nconfig/name=""Starter""`n"
    $mine = "extends ""res://addons/gut/test.gd""`n`nfunc test_mine():`n`tassert_true(true)`n"
    Set-Content -LiteralPath (Join-Path $starter 'test/test_example.gd') -Value $mine -NoNewline
    & git -C $starter init -q
    $d = pwsh -NoProfile -NonInteractive -File $ci init -Json -Project $starter 2>$null | ConvertFrom-Json
    Assert-True ((Get-Content -LiteralPath (Join-Path $starter 'test/test_example.gd') -Raw) -ceq $mine) 'init leaves an existing test/test_example.gd as it was'
    Assert-True (@($d.steps | Where-Object { $_.status -eq 'skipped' -and $_.message -match 'test_example\.gd exists' }).Count -eq 1) "init says it skipped it: $(@($d.steps | ForEach-Object message) -join ' | ')"
    # The workflow init writes calls the kit's moving v1 tag, not main, so a kit change reaches a game only with a release.
    $workflow = Get-Content -LiteralPath (Join-Path $starter '.github/workflows/hyperdot.yml') -Raw
    Assert-True ($workflow -match 'uses: nick-vas/hyperdot/\.github/workflows/godot\.yml@v1\s' -and $workflow -notmatch '@main') 'init pins the workflow at @v1'
    # Runs on pull requests and on pushes to main (the merge check, and the caches pull requests read), both without
    # document-only changes: a private repository pays for every run.
    $on = [regex]::Match($workflow, '(?ms)^on:\r?\n(?<body>.*?)^\S').Groups['body'].Value
    $triggers = @([regex]::Matches($on, '(?m)^  (?<name>[a-z_]+):') | ForEach-Object { $_.Groups['name'].Value })
    Assert-True (($triggers -join ',') -eq 'push,pull_request,workflow_dispatch') "the workflow runs on push, pull_request and workflow_dispatch: $($triggers -join ',')"
    Assert-True ($on -match '(?m)^  push:\r?\n    branches: \[main\]\r?\n    paths-ignore:') 'a push runs only on main, with paths-ignore'
    foreach ($ignored in "'docs/**'", "'plan/**'", "'**/*.md'", "'.gitignore'") {
        Assert-True ([regex]::Matches($on, "(?m)^      - $([regex]::Escape($ignored))\r?$").Count -eq 2) "push and pull_request both ignore $ignored"
    }
    # .env files (keys a game reads at run time) are ignored wherever they are, except the .env.example that names them.
    New-Item -ItemType Directory -Force (Join-Path $starter 'server') | Out-Null
    foreach ($name in '.env', 'server/.env.local', '.env.example') { Set-Content -LiteralPath (Join-Path $starter $name) 'KEY=' }
    $ignoredEnv = @(& git -C $starter check-ignore -- .env server/.env.local .env.example)
    Assert-True (($ignoredEnv -join ',') -eq '.env,server/.env.local') "init ignores .env and .env.* but not .env.example: $($ignoredEnv -join ',')"
    # A game in a folder of a larger repository: the entries go to the repository's .gitignore, so an .env beside the game is ignored too.
    $outer = Join-Path ([IO.Path]::GetTempPath()) "plan-init-outer-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
    try {
        New-Item -ItemType Directory -Force (Join-Path $outer 'game') | Out-Null
        Set-Content -LiteralPath (Join-Path $outer 'game/project.godot') -Value "config_version=5`n`n[application]`n`nconfig/name=""Outer""`n"
        & git -C $outer init -q
        pwsh -NoProfile -NonInteractive -File $ci init -Project (Join-Path $outer 'game') 2>$null | Out-Null
        Set-Content -LiteralPath (Join-Path $outer '.env') 'KEY='
        Assert-True (@(& git -C $outer check-ignore -- .env).Count -eq 1 -and (Get-Content -LiteralPath (Join-Path $outer 'game/.gitignore')) -notcontains '.env') 'init in a folder of a repository ignores .env files from the repository root'
    } finally { Remove-Item -LiteralPath $outer -Recurse -Force -ErrorAction SilentlyContinue }
    # With the agent files comes docs/kit-notes.md, where the agent notes each time the kit got in the way; never overwritten.
    pwsh -NoProfile -NonInteractive -File $ci init -Plugin -Project $starter 2>$null | Out-Null
    $notes = Join-Path $starter 'docs/kit-notes.md'
    Assert-True ((Test-Path -LiteralPath $notes) -and (Get-Content -LiteralPath $notes -Raw) -match '# Kit notes') 'init -Plugin writes docs/kit-notes.md'
    Add-Content -LiteralPath $notes -Value '2026-10-23 test: a note'
    $again = pwsh -NoProfile -NonInteractive -File $ci init -Plugin -Json -Project $starter 2>$null | ConvertFrom-Json
    Assert-True ((Get-Content -LiteralPath $notes -Raw) -match 'a note' -and @($again.steps | Where-Object { $_.message -match 'kit-notes\.md exists' }).Count -eq 1) 'a second init keeps the notes'
    # docs/kit-help.md is not written: the page would be a copy that goes stale; `help` and /kit write .godot/kit-help.md. A copy an older init left is named.
    $kitHelp = Join-Path $starter 'docs/kit-help.md'
    Assert-True (-not (Test-Path -LiteralPath $kitHelp)) 'init writes no docs/kit-help.md'
    Set-Content -LiteralPath $kitHelp -Value 'an older copy'
    $third = pwsh -NoProfile -NonInteractive -File $ci init -Plugin -Json -Project $starter 2>$null | ConvertFrom-Json
    Assert-True ((Get-Content -LiteralPath $kitHelp -Raw).Trim() -eq 'an older copy' -and @($third.steps | Where-Object { $_.message -match 'kit-help\.md is a copy' }).Count -eq 1) 'init names an old docs/kit-help.md and leaves it'
    # The skills come from the plugin, never from copies: -Agents (and the older -Plugin) enable it from GitHub, write no skill or subagent
    # into the game, and -PluginSource local registers this kit's folder instead.
    $kitFolder = (Split-Path (Split-Path (Split-Path $ci -Parent) -Parent) -Parent) -replace '\\', '/'
    $readSettings = { param($Game) Get-Content -LiteralPath (Join-Path $Game '.claude/settings.json') -Raw | ConvertFrom-Json -AsHashtable }
    $newGame = { param($Name) $g = Join-Path ([System.IO.Path]::GetTempPath()) "$Name-$PID"; New-Item -ItemType Directory -Force $g | Out-Null
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../examples/gdscript/project.godot'), (Join-Path $PSScriptRoot '../examples/gdscript/main.gd'), (Join-Path $PSScriptRoot '../examples/gdscript/main.tscn'), (Join-Path $PSScriptRoot '../examples/gdscript/score.gd') -Destination $g; $g }
    $agentsGame = & $newGame 'init-agents'
    try {
        $env:HYPERDOT_KIT_REPO = $null
        pwsh -NoProfile -NonInteractive -File $ci init -Agents -Project $agentsGame 2>$null | Out-Null
        $settings = & $readSettings $agentsGame
        $source = $settings.extraKnownMarketplaces['hyperdot'].source
        Assert-True ($source.source -eq 'github' -and $source.repo -eq 'nick-vas/hyperdot' -and $settings.enabledPlugins['hyperdot@hyperdot'] -eq $true) "init -Agents enables the plugin from GitHub: $($settings | ConvertTo-Json -Depth 6 -Compress)"
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $agentsGame '.claude/skills')) -and -not (Test-Path -LiteralPath (Join-Path $agentsGame '.agents/skills')) -and -not (Test-Path -LiteralPath (Join-Path $agentsGame '.claude/agents'))) 'init -Agents copies no skill or subagent'
        Assert-True ((Test-Path -LiteralPath (Join-Path $agentsGame 'AGENTS.md')) -and (Test-Path -LiteralPath (Join-Path $agentsGame 'docs/kit-notes.md'))) 'init -Agents still writes AGENTS.md and the kit notes'
        # The kit outside the game (issue 314): AGENTS.md runs it from HYPERDOT_KIT, names no path of this machine (it is shared),
        # and says how the variable is set in bash and in PowerShell; this machine's path goes to .claude/settings.local.json,
        # which git ignores, so Claude Code has the variable here.
        $agentsText = Get-Content -LiteralPath (Join-Path $agentsGame 'AGENTS.md') -Raw
        Assert-True ($agentsText.Contains('pwsh "$HYPERDOT_KIT/ci/godot/hyperdot.ps1" test -Json -Quiet') -and $agentsText.Contains('$env:HYPERDOT_KIT') -and -not $agentsText.Contains($kitFolder) -and -not $agentsText.Contains('{{')) "init -Agents with the kit outside the game writes `$HYPERDOT_KIT, not this machine's path: $($agentsText.Substring(0, [Math]::Min(600, $agentsText.Length)))"
        # AGENTS.md names the game's own Godot: the kit's for a game saved by it, 4.7.2 for one still saved by 4.7.
        $kitGodot = [regex]::Match((Get-Content -LiteralPath (Join-Path $root 'ci/godot/lib/Detect.ps1') -Raw), "KitGodotVersion = '(?<v>[\d.]+)'").Groups['v'].Value
        Assert-True ($agentsText.Contains("Godot $kitGodot game")) "AGENTS.md of a game saved by the kit's Godot names $kitGodot"
        $oldGame = & $newGame 'init-agents47'
        try {
            $projectFile = Join-Path $oldGame 'project.godot'
            $saved47 = [regex]::Replace((Get-Content -LiteralPath $projectFile -Raw), '(?m)^(config/features=PackedStringArray\(")\d+\.\d+', { param($m) "$($m.Groups[1].Value)4.7" })
            Set-Content -LiteralPath $projectFile -Value $saved47 -NoNewline
            pwsh -NoProfile -NonInteractive -File $ci init -Agents -Project $oldGame 2>$null | Out-Null
            $oldText = Get-Content -LiteralPath (Join-Path $oldGame 'AGENTS.md') -Raw
            Assert-True ($oldText.Contains('Godot 4.7.2 game') -and -not $oldText.Contains("Godot $kitGodot game")) "AGENTS.md of a game still saved by 4.7 names 4.7.2: $($oldText.Substring(0, [Math]::Min(200, $oldText.Length)))"
        } finally { Remove-Item -LiteralPath $oldGame -Recurse -Force -ErrorAction SilentlyContinue }
        $localSettings = Get-Content -LiteralPath (Join-Path $agentsGame '.claude/settings.local.json') -Raw | ConvertFrom-Json -AsHashtable
        Assert-True ($localSettings.env.HYPERDOT_KIT -eq $kitFolder) "init sets HYPERDOT_KIT in .claude/settings.local.json: $($localSettings | ConvertTo-Json -Compress -Depth 4)"
        Assert-True ((Get-Content -LiteralPath (Join-Path $agentsGame '.gitignore')) -contains '.claude/settings.local.json') 'init keeps .claude/settings.local.json out of git'
        # doctor: an INFO while the variable is unset or points elsewhere, OK when it points at a kit.
        $doctorKit = { param([string]$Value)
            $saved = $env:HYPERDOT_KIT; $env:HYPERDOT_KIT = $Value
            try { @((pwsh -NoProfile -NonInteractive -File $ci doctor -Json -Project $agentsGame 2>$null | Out-String | ConvertFrom-Json).checks | Where-Object { $_.message -match 'HYPERDOT_KIT' } | ForEach-Object { "$($_.status) $($_.message)" }) }
            finally { $env:HYPERDOT_KIT = $saved } }
        $unset = @(& $doctorKit '')
        Assert-True ($unset.Count -eq 1 -and $unset[0] -match '^INFO .*not set') "doctor says HYPERDOT_KIT is not set: $($unset -join ' | ')"
        $wrong = @(& $doctorKit (Join-Path $agentsGame 'nowhere'))
        Assert-True ($wrong.Count -eq 1 -and $wrong[0] -match '^INFO .*has no ci/godot/hyperdot.ps1') "doctor says HYPERDOT_KIT points at no kit: $($wrong -join ' | ')"
        $right = @(& $doctorKit $kitFolder)
        Assert-True ($right.Count -eq 1 -and $right[0] -match '^OK HYPERDOT_KIT points at the kit') "doctor says HYPERDOT_KIT points at the kit: $($right -join ' | ')"
        # The kit inside the game's repository (a submodule): a relative path, no HYPERDOT_KIT line and no local settings.
        $insideGame = & $newGame 'init-inside'
        New-Item -ItemType Directory -Force (Join-Path $insideGame 'tools/hyperdot') | Out-Null
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot '../ci') -Destination (Join-Path $insideGame 'tools/hyperdot') -Recurse
        pwsh -NoProfile -NonInteractive -File (Join-Path $insideGame 'tools/hyperdot/ci/godot/hyperdot.ps1') init -Agents -Project $insideGame 2>$null | Out-Null
        $insideText = Get-Content -LiteralPath (Join-Path $insideGame 'AGENTS.md') -Raw
        Assert-True ($insideText.Contains('pwsh tools/hyperdot/ci/godot/hyperdot.ps1 test -Json -Quiet') -and -not $insideText.Contains('HYPERDOT_KIT') -and -not $insideText.Contains('{{') -and -not (Test-Path -LiteralPath (Join-Path $insideGame '.claude/settings.local.json'))) "init -Agents with the kit inside the game writes its relative path: $($insideText.Substring(0, [Math]::Min(600, $insideText.Length)))"
        Remove-Item -LiteralPath $insideGame -Recurse -Force
        # A fork's repository, by environment.
        $forkGame = & $newGame 'init-fork'
        $env:HYPERDOT_KIT_REPO = 'someone/hyperdot-fork'
        pwsh -NoProfile -NonInteractive -File $ci init -Agents -Project $forkGame 2>$null | Out-Null
        $env:HYPERDOT_KIT_REPO = $null
        Assert-True ((& $readSettings $forkGame).extraKnownMarketplaces['hyperdot'].source.repo -eq 'someone/hyperdot-fork') 'HYPERDOT_KIT_REPO names the repository of a fork'
        Remove-Item -LiteralPath $forkGame -Recurse -Force
        # A game on the local folder keeps it unless -PluginSource says otherwise (then the old file is kept as .bak).
        $localGame = & $newGame 'init-local'
        pwsh -NoProfile -NonInteractive -File $ci init -Agents -PluginSource local -Project $localGame 2>$null | Out-Null
        $local = (& $readSettings $localGame).extraKnownMarketplaces['hyperdot'].source
        Assert-True ($local.source -eq 'directory' -and $local.path -eq $kitFolder) "-PluginSource local registers this kit's folder: $($local | ConvertTo-Json -Compress -Depth 4)"
        $kept = pwsh -NoProfile -NonInteractive -File $ci init -Agents -Json -Project $localGame 2>$null | ConvertFrom-Json
        Assert-True ((& $readSettings $localGame).extraKnownMarketplaces['hyperdot'].source.source -eq 'directory' -and @($kept.steps | Where-Object { $_.message -match 'already enables the hyperdot plugin \(from directory; -PluginSource github switches it\)' }).Count -eq 1) 'a game on the local folder keeps it without -PluginSource'
        pwsh -NoProfile -NonInteractive -File $ci init -Agents -PluginSource github -Project $localGame 2>$null | Out-Null
        Assert-True ((& $readSettings $localGame).extraKnownMarketplaces['hyperdot'].source.source -eq 'github' -and (Test-Path -LiteralPath (Join-Path $localGame '.claude/settings.json.bak'))) '-PluginSource github switches it and keeps a .bak'
        Remove-Item -LiteralPath $localGame -Recurse -Force
        # -CopySkills copies for a host without plugins, and never into a game that enables the plugin.
        $copyGame = & $newGame 'init-copy'
        pwsh -NoProfile -NonInteractive -File $ci init -Agents -CopySkills -Project $copyGame 2>$null | Out-Null
        Assert-True ((Test-Path -LiteralPath (Join-Path $copyGame '.claude/skills/game/SKILL.md')) -and (Test-Path -LiteralPath (Join-Path $copyGame '.agents/skills/game/SKILL.md')) -and (Test-Path -LiteralPath (Join-Path $copyGame '.claude/agents/godot-verifier.md')) -and -not (Test-Path -LiteralPath (Join-Path $copyGame '.claude/settings.json'))) 'init -Agents -CopySkills copies the skills and subagents and enables no plugin'
        # The copies name the kit by HYPERDOT_KIT too, never by this machine's path.
        $copied = @(Get-ChildItem -LiteralPath (Join-Path $copyGame '.claude') -Recurse -File -Filter '*.md' | Where-Object { (Get-Content -LiteralPath $_.FullName -Raw).Contains($kitFolder) } | ForEach-Object Name)
        $viaKit = (Get-Content -LiteralPath (Join-Path $copyGame '.claude/agents/godot-verifier.md') -Raw).Contains('$HYPERDOT_KIT/ci/godot/hyperdot.ps1')
        Assert-True ($copied.Count -eq 0 -and $viaKit) "-CopySkills copies name the kit by `$HYPERDOT_KIT (this machine's path in: $($copied -join ', '))"
        Remove-Item -LiteralPath $copyGame -Recurse -Force
        $refused = pwsh -NoProfile -NonInteractive -File $ci init -Agents -CopySkills -Json -Project $agentsGame 2>$null | ConvertFrom-Json
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $agentsGame '.claude/skills')) -and @($refused.steps | Where-Object { $_.message -match 'already enables the hyperdot plugin, which supplies them' }).Count -eq 1) '-CopySkills copies nothing into a game that enables the plugin'
        # The flags belong to init.
        $bad = pwsh -NoProfile -NonInteractive -File $ci doctor -CopySkills -Json -Project $agentsGame 2>$null | ConvertFrom-Json
        Assert-True ($bad.error.code -eq 'invalid-arguments') '-CopySkills with another command is refused'
    } finally {
        $env:HYPERDOT_KIT_REPO = $null
        Remove-Item -LiteralPath $agentsGame -Recurse -Force -ErrorAction SilentlyContinue
    }
} finally {
    Remove-Item -LiteralPath $starter -Recurse -Force -ErrorAction SilentlyContinue
}

# status reads the GDD's first session: each numbered step is S<n>; a GDD:S<n> tag in a flow or playthrough.json plays it,
# one in a *.stub.json only stubs it (and a stub never counts as a feature's test); steps with neither, and tags for a step
# the GDD lacks, are warnings once the GDD is confirmed.
$session = Join-Path ([IO.Path]::GetTempPath()) "plan-session-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
try {
    New-Item -ItemType Directory -Force (Join-Path $session 'docs'), (Join-Path $session 'test/flows') | Out-Null
    Set-Content -LiteralPath (Join-Path $session 'project.godot') -Value "config_version=5`n`n[application]`n`nconfig/name=""Session""`n"
    $gddText = (Get-Content -LiteralPath (Join-Path $templates 'GDD.md') -Raw).Replace('{{GAME}}', 'Session') -replace '(?s)<!-- Status: draft\..*?-->', ''
    $gddText = $gddText -replace '(?ms)^1\. The player starts the game and sees\.\.\.\r?\n2\. The player presses\.\.\.\r?\n3\.\r?\n',
        "1. The title screen shows Play and Quit.`n2. Play starts level 1 with the hero at the door.`n3. Reaching the exit shows the score.`n"
    Set-Content -LiteralPath (Join-Path $session 'docs/GDD.md') -Value $gddText
    Set-Content -LiteralPath (Join-Path $session 'test/flows/title.flow.json') -Value '{ "name": "GDD:S1 the title screen", "scene": "res://title.tscn", "steps": [] }'
    Set-Content -LiteralPath (Join-Path $session 'test/flows/first_session_s2.stub.json') -Value "{ `"name`": `"GDD:S2 GDD:F1 level 1 starts`",`n  `"scene`": `"res://title.tscn`", `"steps`": [] }"
    Set-Content -LiteralPath (Join-Path $session 'playthrough.stub.json') -Value '{ "covers": ["GDD:S2", "GDD:S7"], "expect": ["[Run] ending reached"] }'
    $s = pwsh -NoProfile -NonInteractive -File $ci status -Json -Project $session 2>$null | ConvertFrom-Json
    $steps = @($s.gdd.firstSession)
    Assert-True ($s.ok -and -not $s.gdd.draft -and ($steps.id -join ',') -eq 'S1,S2,S3' -and $steps[1].text -eq 'Play starts level 1 with the hero at the door.') "status lists the GDD's first-session steps: $(@($steps | ForEach-Object { "$($_.id)=$($_.text)" }) -join ' | ')"
    Assert-True (@($steps[0].tests).Count -eq 1 -and $steps[0].tests[0].file -eq 'test/flows/title.flow.json' -and @($steps[0].stubs).Count -eq 0) 'a flow tagged GDD:S1 plays step S1'
    Assert-True (@($steps[1].tests).Count -eq 0 -and (@($steps[1].stubs.file) -join ',') -eq 'playthrough.stub.json,test/flows/first_session_s2.stub.json') "S2 has only stubs: $(@($steps[1].stubs.file) -join ',')"
    $f1 = @($s.features | Where-Object id -eq 'F1')
    Assert-True ($f1.Count -eq 1 -and @($f1[0].taggedTests).Count -eq 0) 'a stub tagged GDD:F1 is not a test of F1'
    Assert-True (@($s.warnings | Where-Object { $_ -match '^First-session step\(s\) S3 have no flow' }).Count -eq 1) "a step with neither is a warning: $($s.warnings -join ' | ')"
    Assert-True (@($s.warnings | Where-Object { $_ -match 'GDD:S7 is tagged' }).Count -eq 1 -and @($s.warnings | Where-Object { $_ -match 'GDD:S\d is tagged in tests but not in the GDD' }).Count -eq 0) 'a tag for a step the GDD lacks is a warning of its own'
    # A draft GDD (the template as copied) lists the template's two example steps and warns about none of them.
    Set-Content -LiteralPath (Join-Path $session 'docs/GDD.md') -Value (Get-Content -LiteralPath (Join-Path $templates 'GDD.md') -Raw)
    $s = pwsh -NoProfile -NonInteractive -File $ci status -Json -Project $session 2>$null | ConvertFrom-Json
    Assert-True ($s.gdd.draft -and @($s.gdd.firstSession).Count -eq 2 -and @($s.warnings | Where-Object { $_ -match '^First-session' }).Count -eq 0) "a draft GDD's steps are listed without warnings: $(@($s.gdd.firstSession).Count)"
} finally {
    Remove-Item -LiteralPath $session -Recurse -Force -ErrorAction SilentlyContinue
}

# plan -Do move takes several ids in one call (each call starts the kit and reads the project): all move, or none does.
$multi = Join-Path ([IO.Path]::GetTempPath()) "plan-multi-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
try {
    New-Item -ItemType Directory -Force $multi | Out-Null
    Set-Content -LiteralPath (Join-Path $multi 'project.godot') -Value "config_version=5`n`n[application]`n`nconfig/name=`"Multi`"`n"
    pwsh -NoProfile -NonInteractive -File $ci plan -Do init -Project $multi *> $null
    $ids = @(foreach ($n in 1..4) { (pwsh -NoProfile -NonInteractive -File $ci plan -Do add -Title "Task $n" -Json -Project $multi 2>$null | ConvertFrom-Json).task.id })
    $d = pwsh -NoProfile -NonInteractive -File $ci plan -Do move -Id ($ids[0..2] -join ',') -Column done -Json -Project $multi 2>$null | ConvertFrom-Json
    Assert-True ($d.ok -and @($d.movedTasks).Count -eq 3 -and @($d.movedTasks | Where-Object column -ne 'done').Count -eq 0 -and $d.task.id -eq $ids[0]) "plan -Do move -Id t1,t2,t3 moves all three in one call: $(if ($d.ok) { 'ok' } else { $d.error.message })"
    Assert-True (@($d.tasks | Where-Object { $_.column -eq 'done' }).Count -eq 3 -and ($d.tasks | Where-Object id -eq $ids[3]).column -eq 'backlog') 'the fourth task stays where it was'
    $d = pwsh -NoProfile -NonInteractive -File $ci plan -Do move -Id "$($ids[3]),t999" -Column todo -Json -Project $multi 2>$null | ConvertFrom-Json
    $after = pwsh -NoProfile -NonInteractive -File $ci plan -Json -Project $multi 2>$null | ConvertFrom-Json
    Assert-True (-not $d.ok -and $d.error.code -eq 'unknown-task' -and ($after.tasks | Where-Object id -eq $ids[3]).column -eq 'backlog') 'an unknown id in the list refuses the whole move (unknown-task) and moves none'
    $limit = (Get-Content -LiteralPath (Join-Path $multi 'plan/plan.json') -Raw | ConvertFrom-Json).wipLimit
    $d = pwsh -NoProfile -NonInteractive -File $ci plan -Do move -Id ($ids -join ',') -Column doing -Json -Project $multi 2>$null | ConvertFrom-Json
    $after = pwsh -NoProfile -NonInteractive -File $ci plan -Json -Project $multi 2>$null | ConvertFrom-Json
    Assert-True ($ids.Count -gt $limit -and -not $d.ok -and $d.error.code -eq 'wip-limit' -and @($after.tasks | Where-Object { $_.column -eq 'doing' }).Count -eq 0) "more tasks than the work-in-progress limit ($limit) is refused as a whole (wip-limit)"
} finally {
    Remove-Item -LiteralPath $multi -Recurse -Force -ErrorAction SilentlyContinue
}

# Tasks linked to gates (#367): -Gate puts a task in its gate's phase and the gate waits for it; plan -Do done refuses while
# it is open (gate-tasks-open) unless -Override, which the plan records; an automatic gate is held too; -Phase files later
# work on purpose; open tasks of a completed phase and a long verify column are warnings.
$gated = Join-Path ([IO.Path]::GetTempPath()) "plan-gates-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
try {
    New-Item -ItemType Directory -Force $gated | Out-Null
    Set-Content -LiteralPath (Join-Path $gated 'project.godot') -Value "config_version=5`n`n[application]`n`nconfig/name=`"Gates`"`n"
    pwsh -NoProfile -NonInteractive -File $ci plan -Do init -Project $gated *> $null
    $kit = { param([string[]]$Arguments) pwsh -NoProfile -NonInteractive -File $ci plan @Arguments -Json -Project $gated 2>$null | ConvertFrom-Json }
    $feel = & $kit @('-Do', 'add', '-Title', 'Feel pass', '-Gate', 'slice.feel')
    Assert-True ($feel.ok -and $feel.task.gate -eq 'slice.feel' -and $feel.task.phase -eq 'vertical-slice' -and $feel.currentPhase.id -eq 'concept') "-Gate puts the task in its gate's phase, not the current one: $($feel.task | ConvertTo-Json -Compress -Depth 3)"
    $scope = & $kit @('-Do', 'add', '-Title', 'Scope list', '-Gate', 'concept.scope')
    $action = @($scope.nextActions | Where-Object id -eq 'concept.scope')
    Assert-True ($action.Count -eq 1 -and (@($action[0].openTasks) -join ',') -eq $scope.task.id -and (@($action[0].tasks) -join ',') -eq $scope.task.id) 'the gate lists its tasks and the open ones in nextActions'
    $refused = & $kit @('-Do', 'done', '-Id', 'concept.scope')
    Assert-True (-not $refused.ok -and $refused.error.code -eq 'gate-tasks-open' -and $refused.error.message -match [regex]::Escape($scope.task.id)) "plan -Do done refuses a gate with open tasks (gate-tasks-open): $($refused.error.code)"
    $null = & $kit @('-Do', 'move', '-Id', $scope.task.id, '-Column', 'done')
    $closed = & $kit @('-Do', 'done', '-Id', 'concept.scope')
    Assert-True ($closed.ok -and -not @($closed.nextActions | Where-Object id -eq 'concept.scope').Count) 'once its tasks are done the gate can be marked done'
    # An automatic gate: docs/RISKS.md meets concept.risks, but a linked open task holds it.
    New-Item -ItemType Directory -Force (Join-Path $gated 'docs') | Out-Null
    Set-Content -LiteralPath (Join-Path $gated 'docs/RISKS.md') -Value '- The jump may feel floaty'
    $risk = & $kit @('-Do', 'add', '-Title', 'Risk review', '-Gate', 'concept.risks')
    Assert-True (@($risk.nextActions | Where-Object { $_.id -eq 'concept.risks' -and @($_.openTasks).Count -eq 1 }).Count -eq 1) 'an automatic gate that is met waits for its open task'
    $null = & $kit @('-Do', 'move', '-Id', $risk.task.id, '-Column', 'done')
    Assert-True (-not @((& $kit @()).nextActions | Where-Object id -eq 'concept.risks').Count) 'and is met once the task is done'
    # -Override marks a manual gate done over open tasks and records them; reopen clears it.
    $name = & $kit @('-Do', 'add', '-Title', 'Name search', '-Gate', 'concept.name')
    $forced = & $kit @('-Do', 'done', '-Id', 'concept.name', '-Override')
    $saved = Get-Content -LiteralPath (Join-Path $gated 'plan/plan.json') -Raw | ConvertFrom-Json -Depth 20
    $gateRecord = @($saved.phases[0].gates | Where-Object id -eq 'concept.name')[0]
    Assert-True ($forced.ok -and -not @($forced.nextActions | Where-Object id -eq 'concept.name').Count -and (@($gateRecord.overriddenTasks) -join ',') -eq $name.task.id) "-Override marks it done and records the open tasks: $(if (-not $forced.ok) { $forced.error.message })"
    $null = & $kit @('-Do', 'reopen', '-Id', 'concept.name')
    $saved = Get-Content -LiteralPath (Join-Path $gated 'plan/plan.json') -Raw | ConvertFrom-Json -Depth 20
    Assert-True (-not @($saved.phases[0].gates | Where-Object { $_.id -eq 'concept.name' -and $_.PSObject.Properties['overriddenTasks'] }).Count) 'reopen clears the override'
    # -Phase, -Gate on link, and the refusals.
    $later = & $kit @('-Do', 'add', '-Title', 'Trailer storyboard', '-Phase', 'prototype')
    Assert-True ($later.ok -and $later.task.phase -eq 'prototype' -and -not $later.task.gate) '-Phase files a task in a later phase'
    $linkedTask = & $kit @('-Do', 'link', '-Id', $later.task.id, '-Gate', 'prototype.trailer')
    Assert-True ($linkedTask.ok -and $linkedTask.task.gate -eq 'prototype.trailer' -and $linkedTask.task.phase -eq 'prototype') 'plan -Do link -Gate ties an existing task to a gate'
    $mismatch = & $kit @('-Do', 'add', '-Title', 'x', '-Gate', 'slice.feel', '-Phase', 'concept')
    $unknownPhase = & $kit @('-Do', 'add', '-Title', 'x', '-Phase', 'nowhere')
    $unknownGate = & $kit @('-Do', 'add', '-Title', 'x', '-Gate', 'slice.nothing')
    $misplaced = & $kit @('-Do', 'move', '-Id', $later.task.id, '-Column', 'todo', '-Override')
    Assert-True ($mismatch.error.code -eq 'invalid-arguments' -and $unknownPhase.error.code -eq 'invalid-arguments' -and $unknownGate.error.code -eq 'unknown-gate' -and $misplaced.error.code -eq 'invalid-arguments') "a gate outside -Phase, an unknown phase or gate, and -Override off done are refused: $($mismatch.error.code) $($unknownPhase.error.code) $($unknownGate.error.code) $($misplaced.error.code)"
    # Warnings: a verify column over verifyLimit; open tasks of a completed phase (the concept's gates all met, its linked tasks done).
    $null = & $kit @('-Do', 'move', '-Id', $name.task.id, '-Column', 'done')
    $plan = Get-Content -LiteralPath (Join-Path $gated 'plan/plan.json') -Raw | ConvertFrom-Json -Depth 20
    $plan | Add-Member -NotePropertyName verifyLimit -NotePropertyValue 1 -Force
    foreach ($gate in $plan.phases[0].gates) { $gate | Add-Member -NotePropertyName check -NotePropertyValue 'manual' -Force; $gate | Add-Member -NotePropertyName done -NotePropertyValue $true -Force }
    $plan.phases[1] | Add-Member -NotePropertyName startedAt -NotePropertyValue ([datetime]::UtcNow.ToString('o')) -Force
    $plan | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath (Join-Path $gated 'plan/plan.json')
    $waiting = @(foreach ($n in 1..2) { (& $kit @('-Do', 'add', '-Title', "Waiting $n", '-Column', 'verify')).task.id })
    $leftover = & $kit @('-Do', 'add', '-Title', 'Left behind', '-Phase', 'concept')
    $now = & $kit @()
    Assert-True ($now.currentPhase.id -eq 'prototype' -and $waiting.Count -eq 2 -and @($now.warnings -match "2 tasks are in 'verify' but the limit is 1").Count -eq 1) "more tasks in verify than verifyLimit is a warning: $(@($now.warnings) -join ' | ')"
    Assert-True (@($now.warnings -match "is complete but 1 of its task\(s\) are still open: $([regex]::Escape($leftover.task.id))").Count -eq 1) 'an open task of a completed phase is a warning'
    $brought = & $kit @('-Do', 'link', '-Id', $leftover.task.id, '-Phase', 'prototype')
    Assert-True ($brought.ok -and @($brought.warnings -match 'is complete but').Count -eq 0 -and @($now.warnings -match 'plan -Do link -Id <task> -Phase prototype').Count -eq 1) "the warning names plan -Do link -Phase, and bringing the task into the current phase clears it: $(@($brought.warnings) -join ' | ')"
    # The prototype has begun: a task linked now to a gate of the finished concept, or one moved back out of done, does not
    # send the plan back a phase; it is a warning.
    $late = & $kit @('-Do', 'add', '-Title', 'Late pitch fix', '-Gate', 'concept.pitch')
    $null = & $kit @('-Do', 'move', '-Id', $scope.task.id, '-Column', 'todo')
    $back = & $kit @()
    Assert-True ($back.currentPhase.id -eq 'prototype' -and @($back.warnings -match "Gate 'concept.pitch' of the finished phase").Count -eq 1 -and @($back.warnings -match "Gate 'concept.scope' of the finished phase").Count -eq 1) "a finished phase stays finished; its gates' open tasks are warnings: $($back.currentPhase.id)"
    # An override covers the tasks that were open then, not a task linked after; -Gate none unlinks.
    $first = & $kit @('-Do', 'add', '-Title', 'Loop sketch', '-Gate', 'prototype.loop')
    $null = & $kit @('-Do', 'done', '-Id', 'prototype.loop', '-Override')
    $second = & $kit @('-Do', 'add', '-Title', 'Loop retest', '-Gate', 'prototype.loop')
    $held = @($second.nextActions | Where-Object id -eq 'prototype.loop')
    Assert-True ($held.Count -eq 1 -and (@($held[0].openTasks) -join ',') -eq "$($first.task.id),$($second.task.id)") 'a task linked after an override holds the gate again'
    $unlinked = & $kit @('-Do', 'link', '-Id', $second.task.id, '-Gate', 'none')
    Assert-True ($unlinked.ok -and -not $unlinked.task.gate -and -not @($unlinked.nextActions | Where-Object id -eq 'prototype.loop').Count) "-Gate none unlinks a task: $(if (-not $unlinked.ok) { $unlinked.error.message })"
    # status carries the gate of each task and the open tasks of each open gate.
    $stat = pwsh -NoProfile -NonInteractive -File $ci status -Json -Project $gated 2>$null | ConvertFrom-Json
    $statTask = @($stat.plan.tasks | Where-Object id -eq $first.task.id)
    Assert-True ($statTask.Count -eq 1 -and $statTask[0].gate -eq 'prototype.loop' -and @($stat.plan.openGates | Where-Object { $_.PSObject.Properties['openTasks'] }).Count -gt 0) 'status gives each task its gate and each open gate its open tasks'
    # A task linked to a gate plan.json no longer has is a warning.
    $plan = Get-Content -LiteralPath (Join-Path $gated 'plan/plan.json') -Raw | ConvertFrom-Json -Depth 20
    @($plan.tasks | Where-Object id -eq $late.task.id)[0].gate = 'concept.gone'
    $plan | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath (Join-Path $gated 'plan/plan.json')
    Assert-True (@((& $kit @()).warnings -match "linked to gate 'concept.gone'").Count -eq 1) 'a task linked to a gate that is gone is a warning'
} finally {
    Remove-Item -LiteralPath $gated -Recurse -Force -ErrorAction SilentlyContinue
}

# Production content (#370): the GDD's Content table (counted by glob or a Built number), docs/MILESTONES.md in the
# template's format (spacing, Test lines, the must counts covered) or the game's own (existence only), plan -Do size,
# plan -Do milestones (once per item), production.content held while must content is short, an overdue milestone, and
# task dates.
$content = Join-Path ([IO.Path]::GetTempPath()) "plan-content-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
try {
    New-Item -ItemType Directory -Force (Join-Path $content 'levels') | Out-Null
    Set-Content -LiteralPath (Join-Path $content 'project.godot') -Value "config_version=5`n`n[application]`n`nconfig/name=`"Content`"`n"
    pwsh -NoProfile -NonInteractive -File $ci plan -Do init -Project $content *> $null
    $kit = { param([string[]]$Arguments) pwsh -NoProfile -NonInteractive -File $ci plan @Arguments -Json -Project $content 2>$null | ConvertFrom-Json }
    $milestonesPath = Join-Path $content 'docs/MILESTONES.md'
    Assert-True ((Test-Path -LiteralPath $milestonesPath) -and (Get-Content -LiteralPath $milestonesPath -TotalCount 1) -eq '<!-- hyperdot milestones -->') 'plan -Do init writes docs/MILESTONES.md from the template'
    foreach ($n in 1, 2) { Set-Content -LiteralPath (Join-Path $content "levels/level$n.tscn") -Value '[gd_scene format=3]' }
    Set-Content -LiteralPath (Join-Path $content 'docs/GDD.md') -Value @('# Content game', '', '## Content', '',
        '| Kind (levels, enemies, items...) | How many the first release needs | Where | Priority | Built |', '|---|---|---|---|---|',
        '| levels | 4 | levels/*.tscn | | |', '| enemies | 6 | | should | 2 |', '| bosses | 1 | | must | |')
    $start = (Get-Date).Date.AddDays(7)
    $write = { param([string[]]$Sections) Set-Content -LiteralPath $milestonesPath -Value (@('<!-- hyperdot milestones -->', '# Milestones', '') + $Sections) }
    & $write @("## M1 Chapter one - $($start.ToString('yyyy-MM-dd'))", '- levels: 2', '- bosses: 1', 'Test: the bot reaches the chapter-one checkpoint', '',
        "## M2 Chapter two - $($start.AddDays(21).ToString('yyyy-MM-dd'))", '- levels: 2', '- enemies: 4', 'Test: a playtest of both chapters')
    $plan = Get-Content -LiteralPath (Join-Path $content 'plan/plan.json') -Raw | ConvertFrom-Json -Depth 20
    $info = [pscustomobject]@{ ProjectDir = $content; Runners = @(); Presets = @() }
    $gate = Get-MilestonesGate $info
    Assert-True ($gate.met -and -not $gate.detail) "milestones 3 weeks apart with Test lines that build the must counts meet production.milestones: $($gate.detail)"
    & $write @("## M1 Chapter one - $($start.ToString('yyyy-MM-dd'))", '- levels: 1', '', "## M2 Chapter two - $($start.AddDays(5).ToString('yyyy-MM-dd'))", '- levels: 1', 'Test: x')
    $gate = Get-MilestonesGate $info
    Assert-True (-not $gate.met -and $gate.detail -match 'M1 has no Test' -and $gate.detail -match '5 days' -and $gate.detail -match 'build 2 of the 4 levels' -and $gate.detail -match 'build 0 of the 1 bosses') "a missing Test line, milestones 5 days apart and must content not covered keep it open: $($gate.detail)"
    # Headings in other forms, ### inside a milestone, a note after a count; a ## M<n> heading without a date is reported.
    # Dates come out the same under a culture with another calendar.
    & $write @("## M1 - $($start.ToString('yyyy-MM-dd'))", '### Levels', '- levels: 2 (forest)', '- bosses: 1', 'Test: x', '',
        "## M2 Chapter two $($start.AddDays(21).ToString('yyyy-MM-dd'))", '- levels: 2', 'Test: y', '', '## M3 Chapter three', '- levels: 1')
    $culture = [cultureinfo]::CurrentCulture
    try { [cultureinfo]::CurrentCulture = [cultureinfo]::new('th-TH'); $read = Read-Milestones $info } finally { [cultureinfo]::CurrentCulture = $culture }
    Assert-True (@($read.Milestones).Count -eq 2 -and $read.Milestones[0].date -eq $start.ToString('yyyy-MM-dd', [cultureinfo]::InvariantCulture) -and $read.Milestones[1].name -eq 'Chapter two' -and @($read.Milestones[0].items).Count -eq 2 -and $read.Milestones[0].items[0].count -eq 2 -and @($read.Problems -match "M3 Chapter three' has no date").Count -eq 1) "milestone headings and items in other forms are read, dates in the invariant calendar, an undated heading reported: $(@($read.Milestones | ForEach-Object { "$($_.id)=$($_.date)" }) -join ' '); $(@($read.Problems) -join ' | ')"
    # Glob counts skip add-ons, Godot's sidecar files and folders with a .gdignore.
    New-Item -ItemType Directory -Force (Join-Path $content 'addons/kit/levels'), (Join-Path $content 'levels/old') | Out-Null
    Set-Content -LiteralPath (Join-Path $content 'addons/kit/levels/a.tscn') -Value 'x'
    Set-Content -LiteralPath (Join-Path $content 'levels/level1.tscn.uid') -Value 'x'
    Set-Content -LiteralPath (Join-Path $content 'levels/old/.gdignore') -Value ''
    Set-Content -LiteralPath (Join-Path $content 'levels/old/b.tscn') -Value 'x'
    $script:ContentFiles.Clear()
    $files = @(Get-ContentFiles $info)
    Assert-True ('levels/level1.tscn' -in $files -and @($files -match '^addons/|\.uid$|^levels/old/').Count -eq 0) "content files leave out add-ons, sidecars and .gdignore'd folders: $($files -join ', ')"
    Set-Content -LiteralPath $milestonesPath -Value @('# Our milestones', 'Alpha in March.')
    $gate = Get-MilestonesGate $info
    Assert-True ($gate.met -and $gate.detail -match "game's own format") "a file of the game's own format is checked for existence only: $($gate.detail)"
    # plan -Do size: 4 units (2 levels by glob, 2 enemies by the Built column) in 10 days of the slice; bosses uncounted.
    $plan.phases[2] | Add-Member -NotePropertyName startedAt -NotePropertyValue ((Get-Date).ToUniversalTime().AddDays(-10).ToString('o')) -Force
    $plan | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath (Join-Path $content 'plan/plan.json')
    $size = & $kit @('-Do', 'size')
    $kinds = @($size.sizing.kinds | ForEach-Object { "$($_.kind)=$($_.built)/$($_.planned)" }) -join ' '
    Assert-True ($size.ok -and $kinds -eq 'levels=2/4 enemies=2/6 bosses=/1' -and $size.sizing.unitsBuilt -eq 4 -and [math]::Abs($size.sizing.daysPerUnit - 2.5) -lt 0.2 -and -not $size.sizing.lowConfidence) "plan -Do size counts the content and the rate: $kinds, $($size.sizing.unitsBuilt) unit(s), $($size.sizing.daysPerUnit) days each"
    Assert-True ($size.sizing.must.units -eq 3 -and $size.sizing.must.daysLow -lt $size.sizing.must.daysHigh -and $size.sizing.must.fits -eq 'yes' -and $size.sizing.all.units -eq 7 -and @($size.sizing.notes -match 'bosses is not counted').Count -eq 1) "the must content left (3) and all of it (7) as day ranges against production's timebox, with what was not counted: $($size.sizing.must | ConvertTo-Json -Depth 4 -Compress)"
    $stat = pwsh -NoProfile -NonInteractive -File $ci status -Json -Project $content 2>$null | ConvertFrom-Json
    Assert-True ((@($stat.content | ForEach-Object { "$($_.kind)=$($_.built)/$($_.planned)" }) -join ' ') -eq 'levels=2/4 enemies=2/6 bosses=/1') "status reports the Content table, built against planned: $(@($stat.content | ForEach-Object kind) -join ',')"
    # plan -Do milestones: a task per item, linked to production.content; a second run adds nothing.
    & $write @("## M1 Chapter one - $((Get-Date).Date.AddDays(-3).ToString('yyyy-MM-dd'))", '- levels: 2', '- bosses: 1', 'Test: x', '',
        "## M2 Chapter two - $((Get-Date).Date.AddDays(18).ToString('yyyy-MM-dd'))", '- levels: 2', 'Test: y')
    $first = & $kit @('-Do', 'milestones')
    $second = & $kit @('-Do', 'milestones')
    $made = @($first.addedTasks)
    Assert-True ($first.ok -and $made.Count -eq 3 -and @($made | Where-Object { $_.gate -eq 'production.content' -and $_.milestone -and $_.phase -eq 'production' -and $_.addedAt }).Count -eq 3 -and @($second.addedTasks).Count -eq 0) "plan -Do milestones makes one task per item once: $(@($made | ForEach-Object title) -join ', ')"
    # A changed count updates its task in place; a removed task is not made again.
    & $write @("## M1 Chapter one - $((Get-Date).Date.AddDays(-3).ToString('yyyy-MM-dd'))", '- levels: 2', '- bosses: 1', 'Test: x', '',
        "## M2 Chapter two - $((Get-Date).Date.AddDays(18).ToString('yyyy-MM-dd'))", '- levels: 3', 'Test: y')
    $third = & $kit @('-Do', 'milestones')
    $bossTask = @($made | Where-Object contentKind -eq 'bosses')[0].id
    & $kit @('-Do', 'remove', '-Id', $bossTask) | Out-Null
    $fourth = & $kit @('-Do', 'milestones')
    Assert-True (@($third.addedTasks).Count -eq 0 -and @($third.updatedTasks).Count -eq 1 -and $third.updatedTasks[0].title -eq 'M2: levels x3' -and @($fourth.addedTasks).Count -eq 0 -and @($fourth.tasks | Where-Object contentKind -eq 'bosses').Count -eq 0) "a changed count updates its task, a removed one stays removed: updated $(@($third.updatedTasks | ForEach-Object title) -join ', '); added after remove $(@($fourth.addedTasks).Count)"
    $made = @($made | Where-Object id -ne $bossTask)
    # M1 is past its date with open tasks: a warning that names it.
    $now = & $kit @()
    Assert-True (@($now.warnings -match 'Milestone M1 \(Chapter one\) was due').Count -eq 1) "an overdue milestone with open tasks is a warning: $(@($now.warnings) -join ' | ')"
    # Task dates: done sets doneAt, leaving done clears it.
    $moved = & $kit @('-Do', 'move', '-Id', $made[0].id, '-Column', 'done')
    $back = & $kit @('-Do', 'move', '-Id', $made[0].id, '-Column', 'todo')
    Assert-True ($moved.task.doneAt -and -not $back.task.doneAt) 'moving to done records doneAt; moving out clears it'
    # production.content: with every earlier gate met, must content short of its count holds it open, with the counts.
    $plan = Get-Content -LiteralPath (Join-Path $content 'plan/plan.json') -Raw | ConvertFrom-Json -Depth 20
    foreach ($phase in $plan.phases[0..2]) { foreach ($g in $phase.gates) { $g | Add-Member -NotePropertyName check -NotePropertyValue 'manual' -Force; $g | Add-Member -NotePropertyName done -NotePropertyValue $true -Force } }
    foreach ($task in $plan.tasks) { $task.column = 'done' }
    $plan | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath (Join-Path $content 'plan/plan.json')
    $held = @((& $kit @()).nextActions | Where-Object id -eq 'production.content')
    Assert-True ($held.Count -eq 1 -and $held[0].detail -match 'Must content not all built yet: 2 of 4 levels') "production.content waits for the must content: $(if ($held.Count) { $held[0].detail })"
} finally {
    Remove-Item -LiteralPath $content -Recurse -Force -ErrorAction SilentlyContinue
}

# Production without a list of what must be made: a warning per missing step (the Content table, the milestones file,
# dated milestones, milestone lines without a task, naming them), none before production, no GDD, unreadable rows named
# once, a game's own milestones format asked for the Content table only; the milestone being built, and open tasks tied
# to no feature, gate or milestone (unplanned) unless filed in a later phase (plan -Do link -Phase), in plan and status.
$prod = Join-Path ([IO.Path]::GetTempPath()) "plan-prod-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
try {
    New-Item -ItemType Directory -Force (Join-Path $prod 'levels') | Out-Null
    Set-Content -LiteralPath (Join-Path $prod 'project.godot') -Value "config_version=5`n`n[application]`n`nconfig/name=`"Prod`"`n"
    pwsh -NoProfile -NonInteractive -File $ci plan -Do init -Project $prod *> $null
    $kit = { param([string[]]$Arguments) pwsh -NoProfile -NonInteractive -File $ci plan @Arguments -Json -Project $prod 2>$null | ConvertFrom-Json }
    $planPath = Join-Path $prod 'plan/plan.json'
    $milestonesPath = Join-Path $prod 'docs/MILESTONES.md'
    $gddHead = @('# Prod game', '', '## Features', '', '### F1 Jump', '', 'Priority: must', 'Fun: challenge', '', 'Done when:', '- the player jumps', '',
        '## Content', '', '| Kind (levels, enemies, items...) | How many the first release needs | Where | Priority | Built |', '|---|---|---|---|---|')
    $writeGdd = { param([string]$Row) Set-Content -LiteralPath (Join-Path $prod 'docs/GDD.md') -Value ($gddHead + @($Row)) }
    & $writeGdd '| | | | | |'
    $now = & $kit @()
    Assert-True ($now.currentPhase.id -eq 'concept' -and @($now.warnings -match 'Production has begun|without a task').Count -eq 0) "before production an empty Content table is no warning: $(@($now.warnings) -join ' | ')"
    $plan = Get-Content -LiteralPath $planPath -Raw | ConvertFrom-Json -Depth 20
    foreach ($phase in $plan.phases[0..2]) { foreach ($g in $phase.gates) { $g | Add-Member -NotePropertyName check -NotePropertyValue 'manual' -Force; $g | Add-Member -NotePropertyName done -NotePropertyValue $true -Force } }
    $plan | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $planPath
    $idea = & $kit @('-Do', 'add', '-Title', 'Grappling hook idea')
    & $kit @('-Do', 'add', '-Title', 'F1 - coyote time', '-Feature', 'F1') | Out-Null
    & $kit @('-Do', 'add', '-Title', 'Balance run', '-Gate', 'production.balance') | Out-Null
    $old = & $kit @('-Do', 'add', '-Title', 'Old idea, done')
    & $kit @('-Do', 'move', '-Id', $old.task.id, '-Column', 'done') | Out-Null
    $now = & $kit @()
    Assert-True ($now.currentPhase.id -eq 'production' -and @($now.warnings -match "Content table is empty").Count -eq 1 -and @($now.warnings -match 'Content table is empty.*run plan -Do milestones').Count -eq 1) "production with an empty Content table is a warning: $(@($now.warnings) -join ' | ')"
    Assert-True (@($now.unplanned).Count -eq 1 -and $now.unplanned[0] -eq $idea.task.id -and $null -eq $now.currentMilestone) "only an open task tied to no feature, gate or milestone is unplanned (not a feature's, a gate's or a done one): $(@($now.unplanned) -join ', ')"
    $kept = & $kit @('-Do', 'link', '-Id', $idea.task.id, '-Phase', 'post-launch')
    $now = & $kit @()
    $back = & $kit @('-Do', 'link', '-Id', $idea.task.id, '-Phase', 'production')
    $noPhase = & $kit @('-Do', 'link', '-Id', $idea.task.id, '-Phase', 'nowhere')
    $clash = & $kit @('-Do', 'link', '-Id', $idea.task.id, '-Gate', 'production.balance', '-Phase', 'concept')
    Assert-True ($kept.ok -and $kept.task.phase -eq 'post-launch' -and @($now.unplanned).Count -eq 0 -and $back.ok -and @($back.unplanned).Count -eq 1) "plan -Do link -Phase files a task in a later phase, which is then not unplanned: $(@($now.unplanned) -join ',') / $(@($back.unplanned) -join ',')"
    Assert-True ($noPhase.error.code -eq 'invalid-arguments' -and $clash.error.code -eq 'invalid-arguments') "link -Phase refuses an unknown phase and one the gate is not in: $($noPhase.error.code) $($clash.error.code)"
    # The phase is stored as the plan spells it; a gate's task keeps the gate's phase unless unlinked in the same call.
    $cased = & $kit @('-Do', 'add', '-Title', 'Cased', '-Phase', 'Post-Launch')
    $balance = @((& $kit @()).tasks | Where-Object { $_.gate -eq 'production.balance' })[0].id
    $gated = & $kit @('-Do', 'link', '-Id', $balance, '-Phase', 'post-launch')
    $freed = & $kit @('-Do', 'link', '-Id', $balance, '-Gate', 'none', '-Phase', 'post-launch')
    Assert-True ($cased.task.phase -eq 'post-launch' -and $cased.task.id -notin @($cased.unplanned) -and $gated.error.code -eq 'invalid-arguments' -and $gated.error.message -match 'evidence for gate production.balance' -and $freed.ok -and $freed.task.phase -eq 'post-launch' -and -not $freed.task.gate) "-Phase stores the plan's id, and a gate's task moves only once unlinked: $($cased.task.phase) / $($gated.error.message) / $($freed.task.phase)"
    foreach ($gone in $cased.task.id, $balance) { & $kit @('-Do', 'remove', '-Id', $gone) | Out-Null }
    & $writeGdd '| levels | 4-6 | levels/*.tscn | | |'
    $now = & $kit @()
    $stat = pwsh -NoProfile -NonInteractive -File $ci status -Json -Project $prod 2>$null | ConvertFrom-Json
    Assert-True (@($now.warnings -match 'Content table is empty|MILESTONES').Count -eq 0 -and @($now.warnings -match "'4-6' is not a number of levels").Count -eq 1 -and @($stat.warnings -match "'4-6' is not a number of levels").Count -eq 1) "Content rows that cannot be read are named in plan and once in status, not called empty: $(@($now.warnings) -join ' | ')"
    & $writeGdd '| levels | 4 | levels/*.tscn | | |'
    $now = & $kit @()
    Assert-True (@($now.warnings -match 'Content table is empty').Count -eq 0 -and @($now.warnings -match 'MILESTONES.md has no dated milestone').Count -eq 1) "with content but only the template's milestones, the warning moves on to them: $(@($now.warnings) -join ' | ')"
    Remove-Item -LiteralPath $milestonesPath
    $now = & $kit @()
    Assert-True (@($now.warnings -match 'there is no docs/MILESTONES.md').Count -eq 1) "no milestones file is a warning: $(@($now.warnings) -join ' | ')"
    $start = (Get-Date).Date.AddDays(14)
    $sections = @("## M2 Chapter two - $($start.AddDays(21).ToString('yyyy-MM-dd'))", '- levels: 2', 'Test: y', '',
        "## M1 Chapter one - $($start.ToString('yyyy-MM-dd'))", '- levels: 2', 'Test: x')
    Set-Content -LiteralPath $milestonesPath -Value (@('<!-- hyperdot milestones -->', '# Milestones', '') + $sections)
    $now = & $kit @()
    Assert-True (@($now.warnings -match 'Milestone line\(s\) without a task: M2 \(levels\); M1 \(levels\)').Count -eq 1) "dated milestones without tasks are a warning naming them: $(@($now.warnings) -join ' | ')"
    $made = & $kit @('-Do', 'milestones')
    $now = & $kit @()
    $m1 = @($made.addedTasks | Where-Object milestone -eq 'M1' | ForEach-Object id)
    $moveMilestone = & $kit @('-Do', 'link', '-Id', $m1[0], '-Phase', 'post-launch')
    Assert-True ($moveMilestone.error.code -eq 'invalid-arguments' -and $moveMilestone.error.message -match 'follows docs/MILESTONES.md') "a milestone's task is not moved with -Phase: $($moveMilestone.error.message)"
    Assert-True (@($now.warnings -match 'Production has begun|without a task').Count -eq 0 -and $now.currentMilestone.id -eq 'M1' -and (@($now.currentMilestone.openTasks) -join ',') -eq ($m1 -join ',') -and @($now.unplanned).Count -eq 1) "with milestone tasks there is no production warning and the earliest milestone with open tasks is current: $($now.currentMilestone | ConvertTo-Json -Depth 3 -Compress)"
    & $kit @('-Do', 'move', '-Id', ($m1 -join ','), '-Column', 'done') | Out-Null
    $stat = pwsh -NoProfile -NonInteractive -File $ci status -Json -Project $prod 2>$null | ConvertFrom-Json
    Assert-True ($stat.plan.currentMilestone.id -eq 'M2' -and @($stat.plan.unplanned).Count -eq 1 -and @($stat.plan.tasks | Where-Object { $_.milestone -eq 'M2' -and $_.contentKind -eq 'levels' }).Count -eq 1) "status reports the milestone being built (M2 once M1 is done), the unplanned tasks and each task's milestone: $($stat.plan.currentMilestone.id), $(@($stat.plan.unplanned) -join ',')"
    # A milestone added after the first plan -Do milestones is named; once its task is removed by hand, it is not.
    Set-Content -LiteralPath $milestonesPath -Value (@('<!-- hyperdot milestones -->', '# Milestones', '') + $sections + @('',
            "## M3 Chapter three - $($start.AddDays(42).ToString('yyyy-MM-dd'))", '- bosses: 1', 'Test: z'))
    $now = & $kit @()
    Assert-True (@($now.warnings -match 'without a task: M3 \(bosses\)\.').Count -eq 1) "a milestone added later is named: $(@($now.warnings) -join ' | ')"
    $m3 = @((& $kit @('-Do', 'milestones')).addedTasks)
    & $kit @('-Do', 'remove', '-Id', $m3[0].id) | Out-Null
    $now = & $kit @()
    Assert-True ($m3.Count -eq 1 -and @($now.warnings -match 'without a task').Count -eq 0) "a milestone line whose task was removed by hand is not asked for again: $(@($now.warnings) -join ' | ')"
    # A milestone number used twice (#390), also in other capitals: reported in plan, in the milestones gate and by
    # plan -Do milestones, which refuses and leaves the plan as it was; the skipped section makes no task and no "without
    # a task" line. The same kind twice in one milestone adds up. Other unreadable lines are warnings that do not hold
    # back the next step. An open milestone task whose line is gone (renumbered) is a warning naming it.
    $m2Before = @((& $kit @()).tasks | Where-Object { $_.milestone -eq 'M2' } | ForEach-Object { "$($_.id)=$($_.title)" }) -join ','
    Set-Content -LiteralPath $milestonesPath -Value (@('<!-- hyperdot milestones -->', '# Milestones', '') + $sections + @('',
            "## m2 Chapter two again - $($start.AddDays(42).ToString('yyyy-MM-dd'))", '- levels: 5', '- bosses: 1', 'Test: z'))
    $now = & $kit @()
    $refused = & $kit @('-Do', 'milestones')
    $after = & $kit @()
    $m2After = @($after.tasks | Where-Object { $_.milestone -eq 'M2' } | ForEach-Object { "$($_.id)=$($_.title)" }) -join ','
    $gateDetail = @($now.nextActions | Where-Object id -eq 'production.milestones' | ForEach-Object detail) -join ' '
    Assert-True (@($now.warnings -match 'm2 is already the milestone at line 4').Count -eq 1 -and $gateDetail -match 'is already the milestone' -and $refused.error.code -eq 'invalid-arguments' -and $refused.error.message -match 'uses M2 for more than one milestone' -and @($now.warnings -match 'without a task|bosses').Count -eq 0) "a reused milestone number (in other capitals too) is reported, its lines make no task, and plan -Do milestones refuses: $(@($now.warnings) -join ' | ') / $($refused.error.message)"
    Assert-True ($m2Before -eq $m2After -and $m2Before -match 'M2: levels x2$') "the refusal leaves the plan's tasks as they were: $m2Before -> $m2After"
    Set-Content -LiteralPath $milestonesPath -Value @('<!-- hyperdot milestones -->', '# Milestones', '',
        "## M2 Chapter two - $($start.AddDays(21).ToString('yyyy-MM-dd'))", '- levels: 1 (forest)', '- levels: 2 (caves)', '- enemies: 2', 'Test: y', '',
        "## M1 Chapter one - $($start.ToString('yyyy-MM-dd'))", '- levels: 2', 'Test: x', '', '## M5 Stretch - TBD', '- levels: 1')
    $now = & $kit @()
    Assert-True (@($now.warnings -match "M5 Stretch - TBD' has no date").Count -eq 1 -and @($now.warnings -match 'without a task: M2 \(enemies\)').Count -eq 1) "an undated heading is a warning that does not hide the lines without a task: $(@($now.warnings) -join ' | ')"
    $summed = & $kit @('-Do', 'milestones')
    $enemies = @($summed.addedTasks | Where-Object contentKind -eq 'enemies')
    Assert-True ($summed.ok -and $enemies.Count -eq 1 -and (@($summed.updatedTasks | ForEach-Object title) -join ',') -eq 'M2: levels x3') "the same kind twice in a milestone is one task with the counts added: $(@($summed.updatedTasks | ForEach-Object title) -join ',')"
    # Renumbered after the old merge: M2's enemies line moves to a new M4, so the M2 enemies task is left behind.
    Set-Content -LiteralPath $milestonesPath -Value @('<!-- hyperdot milestones -->', '# Milestones', '',
        "## M2 Chapter two - $($start.AddDays(21).ToString('yyyy-MM-dd'))", '- levels: 3', 'Test: y', '',
        "## M1 Chapter one - $($start.ToString('yyyy-MM-dd'))", '- levels: 2', 'Test: x', '',
        "## M4 Chapter four - $($start.AddDays(42).ToString('yyyy-MM-dd'))", '- enemies: 2', 'Test: z')
    $now = & $kit @()
    Assert-True (@($now.warnings -match "whose line docs/MILESTONES.md no longer has: $($enemies[0].id) \(M2: enemies\)").Count -eq 1) "an open milestone task whose line is gone is a warning naming it: $(@($now.warnings) -join ' | ')"
    & $kit @('-Do', 'remove', '-Id', $enemies[0].id) | Out-Null
    & $kit @('-Do', 'milestones') | Out-Null
    $now = & $kit @()
    Assert-True (@($now.warnings -match 'no longer has|without a task').Count -eq 0) "once it is removed and plan -Do milestones has run, nothing is left to report: $(@($now.warnings) -join ' | ')"
    # A game's own milestones format: asked for the Content table only, never told to run plan -Do milestones.
    Set-Content -LiteralPath $milestonesPath -Value @('# Our milestones', 'Alpha in March.')
    & $writeGdd '| | | | | |'
    $now = & $kit @()
    $empty = @($now.warnings -match 'Content table is empty')
    Assert-True ($empty.Count -eq 1 -and $empty[0] -notmatch 'plan -Do milestones' -and @($now.warnings -cmatch 'MILESTONES\.md|without a task').Count -eq 0) "a game's own milestones format is asked for the Content table only: $(@($now.warnings) -join ' | ')"
    Remove-Item -LiteralPath (Join-Path $prod 'docs/GDD.md')
    $now = & $kit @()
    Assert-True (@($now.warnings -match 'there is no docs/GDD.md').Count -eq 1 -and @($now.warnings -match 'Content table is empty').Count -eq 0) "production without a GDD asks for the GDD first: $(@($now.warnings) -join ' | ')"
} finally {
    Remove-Item -LiteralPath $prod -Recurse -Force -ErrorAction SilentlyContinue
}

# -TimeoutSec: a git or gh that hangs costs the limit, not the run. A fake git and gh that sleep stand in for an editor holding git and a hung GitHub call
# (a shell script, so not on Windows). status and a plain plan print what they gathered, with "partial" naming each step that was skipped and what it waited
# for; plan -Do sync stops with command-timeout and names the call; -TimeoutSec on another command is refused.
if (-not $IsWindows) {
    $slow = Join-Path ([IO.Path]::GetTempPath()) "plan-slow-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
    $hang = Join-Path ([IO.Path]::GetTempPath()) "plan-hang-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
    $savedPath = $env:PATH
    try {
        New-Item -ItemType Directory -Force $slow, $hang | Out-Null
        Set-Content -LiteralPath (Join-Path $hang 'project.godot') -Value "config_version=5`n`n[application]`n`nconfig/name=`"Hang`"`n"
        pwsh -NoProfile -NonInteractive -File $ci plan -Do init -Project $hang *> $null
        # Real git first, for the repository the project is in; then fakes that never answer.
        & git -C $hang init -q
        foreach ($name in 'git', 'gh') {
            Set-Content -LiteralPath (Join-Path $slow $name) -Value "#!/bin/sh`nexec sleep 60`n"
            & chmod +x (Join-Path $slow $name)
        }
        $env:PATH = "$slow$([IO.Path]::PathSeparator)$env:PATH"
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        $st = pwsh -NoProfile -NonInteractive -File $ci status -Json -TimeoutSec 3 -Project $hang 2>$null | ConvertFrom-Json
        $took = $clock.Elapsed.TotalSeconds
        Assert-True ($st.ok -and $st.partial -and $st.partial.reason -eq 'timeout' -and $st.partial.timeoutSec -eq 3 -and @($st.partial.skipped).Count -ge 1 -and @($st.partial.skipped | Where-Object waitingOn -like 'git *').Count -ge 1) "status with a git that never answers still returns, with partial naming what it waited for: $(@($st.partial.skipped | ForEach-Object { "$($_.step) <- $($_.waitingOn)" }) -join '; ')"
        Assert-True ($took -lt 40) "status with a 3 s limit returned in $([math]::Round($took, 1)) s, not after the fake git's 60 s"
        Assert-True ($null -ne $st.plan -and $null -ne $st.warnings) 'what was gathered without git (the plan, the warnings) is still in the result'
        $pl = pwsh -NoProfile -NonInteractive -File $ci plan -Json -TimeoutSec 3 -Project $hang 2>$null | ConvertFrom-Json
        Assert-True ($pl.ok -and $pl.partial -and $pl.partial.timeoutSec -eq 3) 'a plain plan reports the same partial result'
        $env:PATH = $savedPath
        $sy = pwsh -NoProfile -NonInteractive -File $ci status -Json -Project $hang 2>$null | ConvertFrom-Json
        Assert-True ($sy.ok -and $null -eq $sy.partial) 'without a hang there is no partial field value'
        $env:PATH = "$slow$([IO.Path]::PathSeparator)$env:PATH"
        $sync = pwsh -NoProfile -NonInteractive -File $ci plan -Do sync -Board 'someone/1' -TimeoutSec 3 -Json -Project $hang 2>$null | ConvertFrom-Json
        Assert-True (-not $sync.ok -and $sync.error.code -eq 'command-timeout' -and $sync.error.message -match 'gh project') "plan -Do sync with a gh that never answers stops with command-timeout naming the call: $($sync.error.message)"
    } finally {
        $env:PATH = $savedPath
        Remove-Item -LiteralPath $slow, $hang -Recurse -Force -ErrorAction SilentlyContinue
    }
    $other = pwsh -NoProfile -NonInteractive -File $ci doctor -Json -TimeoutSec 5 -Project $dir 2>$null | ConvertFrom-Json
    Assert-True (-not $other.ok -and $other.error.code -eq 'invalid-arguments' -and $other.error.message -match 'is for plan, status, not doctor') '-TimeoutSec on another command is refused (invalid-arguments)'
}

if ($failures.Count) { throw "$($failures.Count) plan check(s) failed" }
Write-Host 'plan self-test passed'
# One kit run failed on purpose (the refused gate); GitHub's pwsh wrapper would exit with its code.
exit 0
