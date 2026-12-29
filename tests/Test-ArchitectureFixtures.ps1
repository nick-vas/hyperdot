#Requires -Version 7.6
# Self-test for the architecture runner's rules: each fixture project must trigger its rule, the clean project must trigger
# none, a rule set to "error" must fail its JUnit case, and an architecture.json setting the runner cannot use is refused.
# Runs without Godot.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 3.0
$root = Split-Path $PSScriptRoot
foreach ($lib in 'Common', 'Report', 'Status', 'Architecture') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
$fixtures = Join-Path $PSScriptRoot 'architecture-fixtures'
$expected = Get-Content -LiteralPath (Join-Path $fixtures 'expected.json') -Raw | ConvertFrom-Json -AsHashtable

$failed = 0
foreach ($fixture in $expected.Keys) {
    $dir = Join-Path $fixtures $fixture
    $findings = @(Get-ArchitectureFindings $dir (Get-ArchitectureConfig $dir))
    $rules = @($findings | ForEach-Object Rule | Sort-Object -Unique)
    if ($rules -contains $expected[$fixture]) { Write-Host "caught   $fixture -> $($expected[$fixture])" }
    else { Write-Host "MISSED   $fixture should trigger $($expected[$fixture]) (got: $($rules -join ', '))" -ForegroundColor Red; $failed++ }
    $others = @($rules | Where-Object { $_ -ne $expected[$fixture] })
    if ($others) { Write-Host "EXTRA    $fixture also triggered $($others -join ', ')" -ForegroundColor Red; $failed++ }
    # A fixture that mixes flagged and clean code lists the exact lines its rule must report, and no others.
    $linesFile = Join-Path $dir 'expected-lines.json'
    if (Test-Path -LiteralPath $linesFile) {
        $want = @(Get-Content -LiteralPath $linesFile -Raw | ConvertFrom-Json | Sort-Object)
        $got = @($findings | Where-Object Rule -eq $expected[$fixture] | ForEach-Object { "$($_.File):$($_.Line)" } | Sort-Object)
        $diff = @(Compare-Object $want $got)
        if ($diff.Count -gt 0) {
            Write-Host "LINES    $fixture missed: $(@($diff | Where-Object SideIndicator -eq '<=' | ForEach-Object InputObject) -join ', '); flagged clean code: $(@($diff | Where-Object SideIndicator -eq '=>' | ForEach-Object InputObject) -join ', ')" -ForegroundColor Red
            $failed++
        } else { Write-Host "lines    $fixture exactly $($want.Count) line(s)" }
    }
}

# What to do differs by kind of call, so the message has to be the right one.
$sim = Join-Path $fixtures 'nondeterministic-sim'
$simFindings = @(Get-ArchitectureFindings $sim (Get-ArchitectureConfig $sim) | Where-Object Rule -eq 'nondeterministic-sim')
foreach ($case in @(
        @{ Code = '\.rotated\('; Want = "rotated() uses sine or arctangent, which come from each OS's C library" }, @{ Code = '\.Rotated\('; Want = "Rotated() uses sine or arctangent, which come from each OS's C library" }
        @{ Code = 'create_timer\('; Want = 'create_timer() runs on the frame clock' }, @{ Code = 'CreateTimer\('; Want = 'CreateTimer() runs on the frame clock' }
        @{ Code = 'Task\.Delay\('; Want = 'Task.Delay() runs on the wall clock' }, @{ Code = 'deck\.shuffle\('; Want = 'draws from the global, unseeded generator' }
        @{ Code = 'deck\.Shuffle\('; Want = 'draws from the global, unseeded generator' }, @{ Code = '\srandomize\('; Want = 'seeds the generator from the clock' }
        @{ Code = 'GD\.Randomize\('; Want = 'seeds the generator from the clock' }, @{ Code = 'Guid\.NewGuid'; Want = 'is new on every machine and run' }
        @{ Code = 'date_dict_from_system'; Want = 'reads the clock' }, @{ Code = 'DateTimeOffset'; Want = 'reads the clock' }
        @{ Code = 'Thread\.new'; Want = 'threads finish in another order' }, @{ Code = 'Task\.Run'; Want = 'threads finish in another order' }
        @{ Code = '= get_instance_id\('; Want = 'an id the simulation hands out' })) {
    $hit = @($simFindings | Where-Object { @(Get-Content -LiteralPath (Join-Path $sim ($_.File -replace '^res://', '')))[$_.Line - 1] -cmatch $case.Code })[0]
    if ($hit -and "$($hit.Message)".Contains($case.Want)) { Write-Host "message  $($case.Code): $($case.Want)" }
    else { Write-Host "MESSAGE  $($case.Code) should say '$($case.Want)', got: $(if ($hit) { $hit | ConvertTo-Json -Depth 3 -Compress })" -ForegroundColor Red; $failed++ }
}

# The ENet channel bug is 4.7 and older: the same call is caught there and left alone on 4.8.
$enet = Join-Path $fixtures 'enet-server-channels'
foreach ($case in @(@{ Version = '4.7.2'; Want = 1 }, @{ Version = '4.6.3'; Want = 1 }, @{ Version = '4.8.0'; Want = 0 }, @{ Version = '4.9-beta1'; Want = 0 })) {
    $hits = @(Get-ArchitectureFindings $enet (Get-ArchitectureConfig $enet) $case.Version | Where-Object Rule -eq 'enet-server-channels')
    if ($hits.Count -ne $case.Want) { Write-Host "VERSION  enet-server-channels on Godot $($case.Version): $($hits.Count) finding(s), expected $($case.Want)" -ForegroundColor Red; $failed++ }
    else { Write-Host "version  enet-server-channels on Godot $($case.Version): $($case.Want) finding(s)" }
}

$clean = Join-Path $fixtures 'clean'
$noise = @(Get-ArchitectureFindings $clean (Get-ArchitectureConfig $clean))
if ($noise.Count -gt 0) { Write-Host "NOISE    clean fixture: $(($noise | ForEach-Object { "$($_.Rule) $($_.File):$($_.Line)" }) -join '; ')" -ForegroundColor Red; $failed++ }
else { Write-Host 'clean    no findings' }

# Code that looks like a fault and is none, found in review: only the lines that say BAD count, with either line ending.
$alike = Join-Path ([System.IO.Path]::GetTempPath()) "arch-alike-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
Copy-Item -Recurse (Join-Path $fixtures 'lookalikes') $alike
foreach ($end in "`n", "`r`n") {
    $want = @(foreach ($file in Get-ChildItem -LiteralPath $alike -File) {
        $lines = @(Get-Content -LiteralPath $file.FullName)
        [System.IO.File]::WriteAllText($file.FullName, ($lines -join $end) + $end)
        for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -cmatch 'BAD') { "res://$($file.Name):$($i + 1)" } }
    })
    $got = @(Get-ArchitectureFindings $alike (Get-ArchitectureConfig $alike) | ForEach-Object { "$($_.File):$($_.Line)" })
    $diff = @(Compare-Object $want $got | ForEach-Object { "$($_.SideIndicator) $($_.InputObject)" })
    if ($diff.Count) { Write-Host "ALIKE    $(if ($end.Length -eq 2) { 'CRLF' } else { 'LF' }): $($diff -join ', ')" -ForegroundColor Red; $failed++ }
    else { Write-Host "alike    $(if ($end.Length -eq 2) { 'CRLF' } else { 'LF' }): exactly $($want.Count) line(s)" }
}
Remove-Item -LiteralPath $alike -Recurse -Force

# Severity: the same finding fails its case when the project sets the rule to error.
$strict = Join-Path ([System.IO.Path]::GetTempPath()) "arch-strict-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
Copy-Item -Recurse (Join-Path $fixtures 'parent-path') $strict
'{ "rules": { "parent-path": "error" } }' | Set-Content (Join-Path $strict 'architecture.json')
$results = Join-Path $strict 'results'; New-Item -ItemType Directory $results | Out-Null
[void](Invoke-ArchitectureRunner $strict $results)
[xml]$junit = Get-Content -LiteralPath (Join-Path $results 'architecture.junit.xml') -Raw
$failedCases = @($junit.SelectNodes('//testcase[failure]') | ForEach-Object { $_.GetAttribute('name') })
if (($failedCases -join ',') -ne 'parent-path') { Write-Host "SEVERITY expected only parent-path to fail, got: $($failedCases -join ', ')" -ForegroundColor Red; $failed++ }
else { Write-Host 'severity error fails the case' }

# A setting the runner would ignore is refused, with the file and the setting in the message (#530); documented forms are not.
function Get-ConfigRefusal([string]$Json) {
    Set-Content -LiteralPath (Join-Path $strict 'architecture.json') -Value $Json
    $script:CatchStops = $true
    try { [void](Get-ArchitectureConfig $strict); return 'accepted' }
    catch { return "$($_.Exception.Data['HyperdotCode']): $($_.Exception.Message)" }
    finally { $script:CatchStops = $false }
}
foreach ($case in @(
        @('{ "rule": { "parent-path": "error" } }', "^invalid-arguments: architecture\.json: unknown setting 'rule' \(settings: maxAutoloads, rules, simulation, colourOwner, maxFunctionLines\)"),
        @('{ "Rules": { "parent-path": "error" } }', "unknown setting 'Rules'"),
        @('"rules"', '^invalid-arguments: architecture\.json must be an object'),
        @('{ "rules": ["parent-path"] }', '^invalid-arguments: architecture\.json: "rules" must be an object'),
        @('{ "rules": { "parent-path": true } }', "^invalid-arguments: architecture\.json: rule 'parent-path' must be warning, error or off"),
        @('{ "maxAutoloads": "many" }', '^invalid-arguments: architecture\.json: "maxAutoloads" must be a number, 0 or more, not "many"'),
        @('{ "maxAutoloads": null }', '"maxAutoloads" must be a number'),
        @('{ "maxFunctionLines": null }', '^invalid-arguments: architecture\.json: "maxFunctionLines" must be a number, 0 or more, not null'),
        @('{ "simulation": ["res://"] }', '^invalid-arguments: architecture\.json: "simulation" has an entry that names no folder'),
        @('{ "simulation": null }', '"simulation" has an entry that names no folder'),
        @('{ "rules": { "parent-path": "error", "per-frame-alloc": "off" }, "maxAutoloads": 6, "simulation": ["sim", "src/Rules"], "colourOwner": ["style/colours.gd"] }', '^accepted$'),
        @('{ "simulation": "res://sim/", "colourOwner": [], "maxAutoloads": 0, "rules": {} }', '^accepted$'),
        @('{ "simulation": ["./"] }', '"simulation" has an entry that names no folder'),
        @('{ "rules": { "_note": "x" } }', "unknown rule '_note'"), @('{ "_note": "x" }', "unknown setting '_note'"),
        @('{ "$comment": "x", "rules": { "$why": "old code", "parent-path": "off" } }', '^accepted$'),
        @('{ "simulation": [] }', '^accepted$'), @('{ "simulation": ["*"] }', '^accepted$'), @('{}', '^accepted$'))) {
    $got = Get-ConfigRefusal $case[0]
    if ($got -notmatch $case[1]) { Write-Host "CONFIG   $($case[0]) -> $got, expected $($case[1])" -ForegroundColor Red; $failed++ }
    else { Write-Host "config   $($case[0]) -> $got" }
}
# A simulation entry that matches no script is a warning, also when the rule is an error; "./" in front of a folder is fine.
[void](New-Item -ItemType Directory (Join-Path $strict 'sim') -Force)
Set-Content -LiteralPath (Join-Path $strict 'sim/dice.gd') -Value "extends Node`nfunc roll() -> int:`n`treturn randi()"
foreach ($case in @(
        @('{ "simulation": ["./sim"], "rules": { "nondeterministic-sim": "error" } }', 'error res://sim/dice.gd', 'nondeterministic-sim'),
        @('{ "simulation": ["sim", "smi"] }', 'warning architecture.json; warning res://sim/dice.gd', ''),
        @('{ "simulation": ["smi"], "rules": { "nondeterministic-sim": "error" } }', 'warning architecture.json', ''),
        @('{ "simulation": ["smi"], "rules": { "nondeterministic-sim": "off" } }', '', ''),
        @('{ "simulation": ["*"] }', 'warning res://sim/dice.gd', ''))) {
    Set-Content -LiteralPath (Join-Path $strict 'architecture.json') -Value $case[0]
    [void](Invoke-ArchitectureRunner $strict $results)
    $found = @(Get-Content -LiteralPath (Join-Path $results 'findings.json') -Raw | ConvertFrom-Json | Where-Object rule -eq 'nondeterministic-sim' | ForEach-Object { "$($_.severity) $($_.file)" }) -join '; '
    [xml]$junit = Get-Content -LiteralPath (Join-Path $results 'architecture.junit.xml') -Raw
    $failedCases = @($junit.SelectNodes('//testcase[failure]') | ForEach-Object { $_.GetAttribute('name') } | Where-Object { $_ -eq 'nondeterministic-sim' }) -join ','
    if ($found -ne $case[1] -or $failedCases -ne $case[2]) { Write-Host "SIMULATION $($case[0]) -> '$found', failed '$failedCases'; expected '$($case[1])', failed '$($case[2])'" -ForegroundColor Red; $failed++ }
    else { Write-Host "simulation $($case[0]) -> '$found', failed '$failedCases'" }
}
Remove-Item -Recurse -Force $strict

exit ($failed -gt 0 ? 1 : 0)
