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
        @('{ "rule": { "parent-path": "error" } }', "^invalid-arguments: architecture\.json: unknown setting 'rule' \(settings: maxAutoloads, rules, simulation, colourOwner\)"),
        @('{ "Rules": { "parent-path": "error" } }', "unknown setting 'Rules'"),
        @('"rules"', '^invalid-arguments: architecture\.json must be an object'),
        @('{ "rules": ["parent-path"] }', '^invalid-arguments: architecture\.json: "rules" must be an object'),
        @('{ "rules": { "parent-path": true } }', "^invalid-arguments: architecture\.json: rule 'parent-path' must be warning, error or off"),
        @('{ "maxAutoloads": "many" }', '^invalid-arguments: architecture\.json: "maxAutoloads" must be a number, 0 or more, not "many"'),
        @('{ "maxAutoloads": null }', '"maxAutoloads" must be a number'),
        @('{ "simulation": ["res://"] }', '^invalid-arguments: architecture\.json: "simulation" has an entry that names no folder'),
        @('{ "simulation": null }', '"simulation" has an entry that names no folder'),
        @('{ "rules": { "parent-path": "error", "per-frame-alloc": "off" }, "maxAutoloads": 6, "simulation": ["sim", "src/Rules"], "colourOwner": ["style/colours.gd"] }', '^accepted$'),
        @('{ "simulation": "res://sim/", "colourOwner": [], "maxAutoloads": 0, "rules": {} }', '^accepted$'),
        @('{ "simulation": [] }', '^accepted$'), @('{ "simulation": ["*"] }', '^accepted$'), @('{}', '^accepted$'))) {
    $got = Get-ConfigRefusal $case[0]
    if ($got -notmatch $case[1]) { Write-Host "CONFIG   $($case[0]) -> $got, expected $($case[1])" -ForegroundColor Red; $failed++ }
    else { Write-Host "config   $($case[0]) -> $got" }
}
Remove-Item -Recurse -Force $strict

exit ($failed -gt 0 ? 1 : 0)
