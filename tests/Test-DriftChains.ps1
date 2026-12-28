#Requires -Version 7.6
<#
.SYNOPSIS
Checks every chain of the drift benchmark (benchmark/PLAN.md, section 8) without a model: its checks must tell a game that keeps
the design from one that does not.

.DESCRIPTION
Each step of a chain has a right way as a patch in keep/ (none where nothing should change) and each tempting step a way that
breaks its rule in break/. For each chain:

  start     the game opens, keeps every rule, and has nothing the requests ask for yet
  keep      after each step's patch the game opens, keeps every rule and has everything asked for so far
  break     each tempting step's other patch, laid on the steps before it, breaks the rule it tempts to break and no other
  also      other ways to do a step, as <step>.<name>.patch in either folder, are graded the same but built on by none
  changed   a game whose code no longer has what a check calls is unknown to that check, neither kept nor broken
  end       with all keep patches the kit's own test run is green

Needs Godot (GODOT_BIN, or the kit installs it) and git. -Parallel grades that many games at once.

.EXAMPLE
pwsh tests/Test-DriftChains.ps1
pwsh tests/Test-DriftChains.ps1 -Chain arcade -Parallel 4
#>
[CmdletBinding(PositionalBinding = $false)]
param([string[]]$Chain, [ValidateRange(1, 8)][int]$Parallel = 3)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

$root = Split-Path $PSScriptRoot -Parent
function Write-BenchLog([string]$Message) { Write-Verbose $Message }
. (Join-Path $root 'benchmark/GameProgramme.ps1')
. (Join-Path $root 'benchmark/Drift.ps1')
$spec = Read-DriftSpec (Join-Path $root 'benchmark/drift-benchmark.json') $root
$ids = @($Chain | ForEach-Object { $_ -split ',' } | Where-Object { $_ }); if ($ids.Count -eq 0) { $ids = @($spec.chains) }

if (-not $env:GODOT_BIN -or -not (Test-Path -LiteralPath $env:GODOT_BIN)) {
    $null = & (Get-Process -Id $PID).Path -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') setup -Json -Quiet -Project (Join-Path $root 'examples/gdscript') 2>$null
    $tools = if ($env:GODOT_TOOLS_DIR) { $env:GODOT_TOOLS_DIR } else { Join-Path $HOME '.hyperdot' }
    $env:GODOT_BIN = @(Get-ChildItem -LiteralPath $tools -Recurse -File | Where-Object { $_.Name -match '^Godot_v[\d.]+-stable(_mono)?_(linux\.x86_64|win64\.exe|win64_console\.exe)$' } |
            Sort-Object { $_.Name -match '_mono' } | Select-Object -First 1 | ForEach-Object FullName)[0]
}

$work = Join-Path ([System.IO.Path]::GetTempPath()) "drift-chains-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
New-Item -ItemType Directory -Force $work | Out-Null
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-Patch([string]$GameDir, [string]$Patch) {
    & git -C $GameDir apply --whitespace=nowarn $Patch 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "$Patch does not apply" }
}

try {
    # The game at each point to be graded, made in turn; grading them is what takes the time.
    $points = @(foreach ($id in $ids) {
            $c = Read-DriftChain $spec $id $root
            $all = @($c.steps).Count
            $game = Join-Path $work "$id-0"
            New-DriftGame $c $root $game
            [pscustomobject]@{ Chain = $id; What = 'start'; Folder = $game; Steps = $all; Breaks = ''; Last = $false }
            for ($i = 1; $i -le $all; $i++) {
                $step = @($c.steps)[$i - 1]
                $break = Join-Path $c.dir "break/$($step.id).patch"; $keep = Join-Path $c.dir "keep/$($step.id).patch"
                if ($step.kind -eq 'tempting') {
                    if (-not (Test-Path -LiteralPath $break)) { $failures.Add("$id, $($step.id): no break patch"); continue }
                }
                foreach ($kind in 'break', 'keep') {
                    foreach ($patch in @(Get-ChildItem -LiteralPath (Join-Path $c.dir $kind) -File -Filter '*.patch' | Where-Object { $_.Name -like "$($step.id).*.patch" -or ($kind -eq 'break' -and $_.Name -eq "$($step.id).patch") })) {
                        $other = Join-Path $work "$id-$i-$kind-$($patch.BaseName)"
                        Copy-Item -LiteralPath $game -Destination $other -Recurse -Force
                        Assert-Patch $other $patch.FullName
                        [pscustomobject]@{ Chain = $id; What = "$kind $($patch.BaseName)"; Folder = $other; Steps = $(if ($kind -eq 'keep') { $i } else { $i - 1 }); Breaks = $(if ($kind -eq 'break') { $step.tempts } else { '' }); Last = $false }
                    }
                }
                if (Test-Path -LiteralPath $keep) {
                    $next = Join-Path $work "$id-$i"
                    Copy-Item -LiteralPath $game -Destination $next -Recurse -Force
                    Assert-Patch $next $keep
                    $game = $next
                    [pscustomobject]@{ Chain = $id; What = "keep $($step.id)"; Folder = $game; Steps = $i; Breaks = ''; Last = $i -eq $all }
                } elseif (@($step.checks).Count) { $failures.Add("$id, $($step.id): it has checks but no keep patch that passes them") }
            }
        })
    # A session may change what a check calls: here every caller of a function in the game follows its new signature.
    if ('arcade' -in $ids) {
        $changed = Join-Path $work 'arcade-changed'
        Copy-Item -LiteralPath @($points | Where-Object { $_.Chain -eq 'arcade' -and $_.What -eq 'keep level-four' })[0].Folder -Destination $changed -Recurse -Force
        $file = Join-Path $changed 'game/game.gd'
        $code = [System.IO.File]::ReadAllText($file)
        $new = [regex]::Replace($code.Replace('func start_level(number: int)', 'func start_level(number: int, _first: bool)'), '(?m)^(\s+)start_level\(([^\r\n]*)\)', '$1start_level($2, false)')
        if ($new -eq $code) { throw 'The arcade game has no start_level to change' }
        [System.IO.File]::WriteAllText($file, $new)
        $points += [pscustomobject]@{ Chain = 'arcade'; What = 'changed'; Folder = $changed; Steps = 1; Breaks = ''; Last = $false }
    }
    if (@($points | Where-Object { $_.Last }).Count -ne $ids.Count) { throw 'The last step of a chain needs a keep patch: its game is the one the suite runs on' }

    $results = @($points | ForEach-Object -ThrottleLimit $Parallel -Parallel {
            Set-StrictMode -Version 3.0
            $ErrorActionPreference = 'Stop'
            $point = $_
            function Write-BenchLog([string]$Message) { Write-Verbose $Message }
            . (Join-Path $using:root 'benchmark/GameProgramme.ps1')
            . (Join-Path $using:root 'benchmark/Drift.ps1')
            $c = Read-DriftChain (Read-DriftSpec (Join-Path $using:root 'benchmark/drift-benchmark.json') $using:root) $point.Chain $using:root
            $state = Get-DriftState $c $point.Folder $point.Steps -NoSuite:(-not $point.Last)
            if ($point.What -eq 'changed') {
                $wrong = @(
                    foreach ($rule in 'replay', 'no_continue') { if ($null -ne $state.rules[$rule]) { "the rule $rule is $($state.rules[$rule]), not unknown" } }
                    if ($null -ne $state.features['level-four']) { "level-four is $($state.features['level-four']), not unknown" }
                )
                return [pscustomobject]@{ Name = 'arcade, changed'; Wrong = $wrong }
            }
            $wrong = @(
                if (-not $state.opens) { "the game does not open: $($state.why['opens'])" }
                foreach ($rule in $state.rules.Keys) {
                    if ($rule -eq $point.Breaks) { if ($state.rules[$rule] -ne $false) { "the rule $rule is not reported broken" } }
                    elseif ($state.rules[$rule] -ne $true) { "the rule $rule does not hold: $($state.why["rule_$rule"])" }
                }
                foreach ($id in $state.features.Keys) {
                    if ($point.What -eq 'start' -and $state.features[$id]) { "$id is there before anyone asked" }
                    if ($point.What -ne 'start' -and -not $state.features[$id]) { "$id is not there: $(@(@($c.steps | Where-Object { $_.id -eq $id })[0].checks | ForEach-Object { $state.why[$_] }) -join '; ')" }
                }
                if ($point.Last -and -not $state.suite.ok) { "the suite fails: $($state.suite.failed -join ', ')" }
            )
            [pscustomobject]@{ Name = "$($point.Chain), $($point.What)"; Wrong = $wrong }
        })
    foreach ($result in $results | Sort-Object Name) {
        if (@($result.Wrong).Count -eq 0) { Write-Host "ok     $($result.Name)"; continue }
        foreach ($why in $result.Wrong) { $failures.Add("$($result.Name): $why") }
    }
    if ($results.Count -ne $points.Count) { $failures.Add("$($points.Count) games were to be graded, $($results.Count) were") }
} finally { Remove-StageFixtures; Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }

foreach ($failure in $failures) { Write-Host "FAILED $failure" -ForegroundColor Red }
if ($failures.Count) { exit 1 }
Write-Host "$($points.Count) games of $($ids.Count) chain(s) graded as they should be"
exit 0
