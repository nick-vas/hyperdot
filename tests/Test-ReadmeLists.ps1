#!/usr/bin/env pwsh
# README.md lists what the repository holds: the number of skills and each skill once, every optional runner's file, every
# command in a table row, every page of docs/ in the documentation list, and both plugin descriptions name each subagent.
# Each check is also run on a README with that entry taken out, so a check that stopped looking fails here. No Godot needed.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$failures = @()
function Assert-True([bool]$Condition, [string]$Name) {
    if ($Condition) { Write-Host "ok     $Name" } else { Write-Host "FAIL   $Name"; $script:failures += $Name }
}
foreach ($lib in 'Common', 'Context', 'Help') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }

# The text under "## <heading>", up to the next heading of that level.
function Get-Section([string]$Text, [string]$Heading) {
    $match = [regex]::Match($Text, "(?ms)^## $([regex]::Escape($Heading))\r?\n(.*?)(?=^## |\z)")
    return $match.Success ? $match.Groups[1].Value : ''
}
function Get-Codes([string]$Text) { return @([regex]::Matches($Text, '`([^`]+)`') | ForEach-Object { $_.Groups[1].Value }) }

$subjects = Get-HelpSubjects
# The runners Get-GodotRunners turns on when their .json file is in the project folder.
$detect = [System.IO.File]::ReadAllText((Join-Path $root 'ci/godot/lib/Detect.ps1'))
$runnerFiles = @([regex]::Matches($detect, "Join-Path \`$ProjectDir '([a-z]+\.json)'\)\) \{ \`$selected \+= '") | ForEach-Object { $_.Groups[1].Value })
# Counted a second way: the runners -Runners accepts whose own name is a .json file the kit's code opens in the project folder,
# but for the two that run without it: architecture (always) and l10n (when there are translations).
$valid = @([regex]::Match($detect, '\$valid = ([^\r\n]+)').Groups[1].Value -split ',' | ForEach-Object { $_.Trim().Trim("'") } | Where-Object { $_ })
$libText = @(Get-ChildItem -LiteralPath (Join-Path $root 'ci/godot/lib') -File -Filter '*.ps1' | ForEach-Object { [System.IO.File]::ReadAllText($_.FullName) }) -join "`n"
$expected = @($valid | Where-Object { $_ -notin 'architecture', 'l10n' -and $libText -match "Join-Path \S+ '$_\.json'" } | ForEach-Object { "$_.json" })
Assert-True ($valid.Count -gt 0 -and (@($expected | Sort-Object) -join ',') -ceq (@($runnerFiles | Sort-Object) -join ',')) "every optional runner is found in Detect.ps1: $($runnerFiles -join ', ')$(if ($expected.Count -ne $runnerFiles.Count) { ", expected $($expected -join ', ')" })"
$pages = @(Get-ChildItem -LiteralPath (Join-Path $root 'docs') -File -Filter '*.md' | ForEach-Object { "docs/$($_.Name)" })
Assert-True ($subjects.skill.Count -gt 0 -and $subjects.command.Count -gt 0 -and $subjects.subagent.Count -gt 0 -and $runnerFiles.Count -gt 0 -and $pages.Count -gt 0) "the repository's own lists are read: $($subjects.skill.Count) skills, $($subjects.command.Count) commands, $($subjects.subagent.Count) subagents, $($runnerFiles.Count) optional runners, $($pages.Count) pages"

# What a README gets wrong, one line each; empty when it matches the repository.
function Get-ReadmeProblems([string]$Text) {
    $problems = [System.Collections.Generic.List[string]]::new()
    $skillText = Get-Section $Text 'Skills'
    $count = [regex]::Match($skillText, '(?m)^(\d+) skills in ')
    if (-not $count.Success -or [int]$count.Groups[1].Value -ne $subjects.skill.Count) { $problems.Add("skill count: the README says '$($count.Groups[1].Value)', there are $($subjects.skill.Count)") }
    $bullets = @($skillText -split '\r?\n' | Where-Object { $_ -match '^- \*\*' }) -join "`n"
    $listed = @(Get-Codes $bullets)
    foreach ($skill in $subjects.skill) {
        $times = @($listed | Where-Object { $_ -ceq $skill }).Count
        if ($times -ne 1) { $problems.Add("skill ${skill}: listed $times times under ## Skills") }
    }
    foreach ($name in $listed) { if ($name -cnotin $subjects.skill) { $problems.Add("skill ${name}: listed, but not in .agents/skills") } }

    $paragraph = [regex]::Match($Text, '(?s)The optional runners switch on when their\s+file is in the project folder: (.*?)\. `-Runners`')
    $named = @(Get-Codes $paragraph.Groups[1].Value)
    foreach ($file in $runnerFiles) { if ($file -cnotin $named) { $problems.Add("optional runner ${file}: not in the list of optional runners") } }
    foreach ($file in $named) { if ($file -cnotin $runnerFiles) { $problems.Add("optional runner ${file}: listed, but no runner is turned on by it") } }

    # The Command cell (the second) of the capability tables, and of the core and advanced ones alike.
    $cells = @((Get-Section $Text 'What it gives an agent'), (Get-Section $Text 'Advanced')) -join "`n" -split '\r?\n' |
        Where-Object { $_ -match '^\| \*\*' } | ForEach-Object { ($_ -replace '\\\|', ' ' -split '\|')[2] }
    $commands = @(Get-Codes (@($cells) -join "`n") | ForEach-Object { ($_ -split '\s')[0] })
    foreach ($command in $subjects.command) { if ($command -cnotin $commands) { $problems.Add("command ${command}: in no table's Command column") } }

    $links = @([regex]::Matches((Get-Section $Text 'Documentation'), '\]\((docs/[^)#]+\.md)') | ForEach-Object { $_.Groups[1].Value })
    foreach ($page in $pages) { if ($page -cnotin $links) { $problems.Add("page ${page}: not in the documentation list") } }
    return $problems.ToArray()
}

$readme = [System.IO.File]::ReadAllText((Join-Path $root 'README.md'))
$found = @(Get-ReadmeProblems $readme)
Assert-True ($found.Count -eq 0) "README.md lists what the repository holds$(if ($found) { ":`n         $($found -join "`n         ")" })"

# Each kind of mistake is seen.
$mistakes = [ordered]@{
    'skill count'                = @("$($subjects.skill.Count) skills in ", '7 skills in ')
    'skill world'                = @('`procgen`, `world`,', '`procgen`,')
    'skill gone-skill'           = @('`procgen`, `world`,', '`procgen`, `world`, `gone-skill`,')
    'optional runner art.json'   = @(', `art.json`. `-Runners`', '. `-Runners`')
    'command palette'            = @('| `palette` |', '| palettes |')
    'page docs/art-checks.md'    = @('- [docs/art-checks.md](docs/art-checks.md)', '- docs/art-checks.md')
}
foreach ($kind in $mistakes.Keys) {
    $old, $new = $mistakes[$kind]
    Assert-True ($readme.Contains($old)) "the README has the text this check breaks: $old"
    $seen = @(Get-ReadmeProblems ($readme.Replace($old, $new)))
    Assert-True (@($seen | Where-Object { $_.StartsWith($kind) }).Count -eq 1 -and $seen.Count -eq 1) "a README wrong in one place is reported for it alone, $kind$(if ($seen.Count -ne 1) { ": $($seen -join ' | ')" })"
}

# The two plugin descriptions, which the marketplace shows, name each subagent by its role (godot-verifier: "verifier").
$descriptions = [ordered]@{
    'plugin.json'      = (Get-Content -LiteralPath (Join-Path $root '.claude-plugin/plugin.json') -Raw | ConvertFrom-Json).description
    'marketplace.json' = (Get-Content -LiteralPath (Join-Path $root '.claude-plugin/marketplace.json') -Raw | ConvertFrom-Json).plugins[0].description
}
function Get-Unnamed([string]$Description) {
    return @($subjects.subagent | Where-Object { $Description -notmatch "\b$([regex]::Escape(($_ -replace '^godot-', '')))\b" })
}
Assert-True (@(Get-Unnamed 'skills, a verifier subagent and a Stop hook').Count -eq $subjects.subagent.Count - 1) 'a description that names one subagent is reported for the others'
foreach ($file in $descriptions.Keys) {
    $unnamed = @(Get-Unnamed $descriptions[$file])
    Assert-True ($unnamed.Count -eq 0) "$file's description names each subagent$(if ($unnamed) { ": not $($unnamed -join ', ')" })"
}

if ($failures.Count) { throw "$($failures.Count) README list check(s) failed" }
Write-Host 'README lists self-test passed'
exit 0
