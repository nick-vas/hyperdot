#!/usr/bin/env pwsh
# Self-test of the data runner on tests/data-fixture (one of each problem) and its clean sub-project. Runs without Godot.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
foreach ($lib in 'Common', 'Report', 'Status', 'Localization', 'Data') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
$fixture = Join-Path $PSScriptRoot 'data-fixture'
$failures = @()

$cases = @{}; $warned = @{}
foreach ($case in Get-DataCases $fixture) {
    $cases[$case.Name] = $case.Failure
    $warned[$case.Name] = @(if ($case.Contains('Warnings')) { foreach ($w in $case['Warnings']) { $w['message'] } })
}
$expect = @{
    'data.json'     = @("table 'quests': data/quests.json does not exist",
                        "table 'quotes': kind 'barks' is unknown (the kinds are responses and softlock)",
                        "table 'recipes' field 'requires' refers to table 'itemz', which data.json does not list; did you mean 'items'?",
                        "table 'recipes' field 'requires' is acyclic, which needs a ref to its own table ('recipes')",
                        "table 'quests' field 'reward' refers to table 'loot', which data.json does not list")
    # A table with no "fields" still gets its ids checked, and a pattern that is not a regular expression is a problem
    # with data.json (once, naming the table and field), not a crash.
    'table nofields' = @("'a' appears twice")
    # A tech tree: names close to a real id are suggested, and prerequisites that wait on each other are cycles.
    'table techs'   = @("'forge' requires names 'minning', which is not in techs; did you mean 'mining'?",
                        'steam -> physics -> optics -> steam is a cycle: none of them can come first',
                        'alchemy -> alchemy is a cycle: none of them can come first')
    'table items'   = @("'potion' price is -5, below the minimum 0", "'sword' appears twice", "'sword' rarity is 'epic', not one of: common, rare",
                        "'shield' has 'prise', which data.json does not list (a typo of 'price'?)", "'shield' has no price")
    'table enemies' = @("res://data/enemies.csv is imported as a translation (Godot's default for .csv), so the exported game cannot read it: in the Import dock choose Import As > Keep File, and commit its .import", "'bat' hp is 0, below the minimum 1", "'bat' speed is not a number: 'fast'", "'ghost' drops names 'amulet', which is not in items")
    'table levels'  = @("'cave' enemies names 'dragon', which is not in enemies", "'cave' boss is not true or false: 'yes'")
    # Totals per group (Mists of Pandaria: a zone's quests stopped 10% short of the next level): from another table, or a number.
    'table zonequests' = @("zone 'steppes': xp adds up to 900, short of xpToNext 1000 (90%)", "zone 'steppes': gold adds up to 20, short of 100 (20%)",
                           "totals atLeast 'zone.xpToNext' is neither a number nor table.field; did you mean 'zones'?",
                           "totals names exp, which the table does not list; did you mean 'xp'?")
    # Proper nouns one or two letters off a canonical name (Belrysa in a comic, Belysra in the game).
    'names'         = @("dialogue/act1.json:2 'Belrysa' is close to 'Belysra' (add it to allow if it is a different word)",
                        "dialogue/act1.json:4 'Starbreze' is close to 'Starbreeze' (add it to allow if it is a different word)")
    # Puzzle levels (game-design section 6): one solution sentence and a purpose each, puzzle or action, never both.
    'table puzzles' = @("'back-in' has no solution", "'open-field' has no solution",
                        "'slow-lockstep' purpose is 'filler', not one of: teach, reinforce, moment, breather",
                        "'two-switches' solution 'Try each switch. Then walk back up to see if the gate opened.' does not match ^(?!.*[.!?]\s+\S)\s*\S.*$",
                        "'timed-gap' kind is 'both', not one of: puzzle, action")
    # ResponseSystem rows (Valve's dialogue rules): criteria syntax with the column, follow-ups to nobody, missing voice
    # files, rules that tie for ever, criteria that contradict each other, and the columns' own shapes.
    'table barks'   = @("'coach_hurt' criteria column 8: '<' needs a number, not 'lots'",
                        "'nick_plan' then names concept 'AnswerPlna', which no rule has; did you mean 'AnswerPlan'?",
                        "'nick_ask_rochelle' then sends 'AnswerPlan' to 'rochelle', but no 'AnswerPlan' rule is for 'rochelle' or for anyone",
                        "'coach_witch' line 2 voice voice/coach_witch_2.ogg does not exist",
                        "'zombie_b' has the same who, concept and criteria as 'zombie_a': the two tie and one is drawn at random each time, so make them one rule with all the lines",
                        "'hurt_and_fine' can never match: its criteria on 'health' (health<10, health>20) contradict each other",
                        "'bad_columns' has no lines",
                        "'bad_columns' then needs a concept",
                        "'bad_columns' remember 'mood' value is neither a number, true, false nor a name: 'very grumpy'")
    # A voiced table needs a file for every line; a follow-up and a fact may come from another responses table.
    'table radio'   = @("'radio_check' line 1 has no voice file")
    # Soft-lock levels as data (Example.Core's SoftLockCheck, searched the same way): the counterexample, then names and
    # counts that do not fit, with the near name, and a level without goals.
    'table levels_lock' = @("'vault' Soft-lock after 2 step(s): pick up key in Hall; use key on closet door, go Hall -> Closet. Stuck in Closet, holding nothing: 2 of 5 reachable states cannot reach the goal.",
                            "'typos' item 'ammo' has 'colour' (an item has name, max, canBeLost and start)",
                            "'typos' pickup 1 names area 'Hal', which areas do not list; did you mean 'Hall'?",
                            "'typos' passage 1 uses names item 'kye', which items do not list; did you mean 'key'?",
                            "'typos' passage 2 useCount: item key: 2 is outside 1 to its max 1",
                            "'typos' passage 3 has 'need' (it has from, to, name, oneWay, needs, needsCount, uses, useCount); did you mean 'needs'?",
                            "'nowhere' has no goals")
    # Every currency has a sink (EconomySim's WithoutSink): one with only sources, and one in the currencies table no flow moves.
    'table flows'   = @("currency 'gems' has no sink: daily_gems, quest_gems pay it in and nothing takes it out, so it only piles up",
                        "currency 'tokens' has no sink (and no source): no row of flows moves it")
    # Per-locale lines: a missing text, a locale the table does not list, and voice files missing or not there.
    'table intercom' = @("'intercom_hello' line 1 'de' voice voice/de/hallo.ogg does not exist",
                          "'intercom_bye' line 1 has locale 'fre', which the table's locales do not list; did you mean 'fr'?",
                          "'intercom_bye' line 1 has no 'fr' voice file",
                          "'intercom_bye' line 1 has no 'de' text")
}
foreach ($name in $expect.Keys) {
    $got = if ($cases.ContainsKey($name)) { "$($cases[$name])" -split "`n" } else { @() }
    foreach ($line in $expect[$name]) { if ($got -notcontains $line) { $failures += "$name should report: $line`n  got: $($got -join ' | ')" } }
}
if ($cases['table items'] -match "'sword' price|'shield' rarity") { $failures += "valid values were reported: $($cases['table items'])" }
if ($cases['table enemies'] -match 'slime') { $failures += "slime is valid: $($cases['table enemies'])" }
if ($cases['table levels'] -match 'forest') { $failures += "forest is valid: $($cases['table levels'])" }
if (@("$($cases['table techs'])" -split "`n").Count -ne 3) { $failures += "techs should report three problems (engines only waits on a cycle; mining and smelting are fine): $($cases['table techs'])" }
if ($cases['table recipes']) { $failures += "a misconfigured acyclic field should be reported once, in data.json: $($cases['table recipes'])" }
if ($cases['table enemies'] -match 'did you mean') { $failures += "'amulet' is near no item: $($cases['table enemies'])" }
if ("$($cases['data.json'])" -notmatch "(?m)^table 'badregex' field 'code' has a pattern that is not a valid regular expression: \[a- \(.+\)$") { $failures += "a bad pattern should be a data.json problem: $($cases['data.json'])" }
if ($cases['table badregex']) { $failures += "a bad pattern is reported once, in data.json: $($cases['table badregex'])" }
$enum = Test-DataValue 'comon' @{ enum = @('common', 'rare') } $false
if ($enum -ne "is 'comon', not one of: common, rare; did you mean 'common'?") { $failures += "an enum typo should be suggested: $enum" }
# Case matters: the game compares the strings exactly, so "Rare" is not "rare", and a lowercase pattern refuses "Sword".
$enumCase = Test-DataValue 'Rare' @{ enum = @('common', 'rare') } $false
if ($enumCase -notmatch "^is 'Rare', not one of: common, rare") { $failures += "an enum value in the wrong case should fail: '$enumCase'" }
$patternCase = Test-DataValue 'Sword' @{ type = 'string'; pattern = '^[a-z_]+$' } $false
if ($patternCase -ne "'Sword' does not match ^[a-z_]+$") { $failures += "a pattern should match case-sensitively: '$patternCase'" }
foreach ($pair in @(@('jmup', 'jump', 1), @('kitten', 'sitting', 3), @('ca', 'abc', 3), @('', 'abc', 3), @('JUMP', 'jump', 0))) {
    $d = Get-EditDistance $pair[0] $pair[1]
    if ($d -ne $pair[2]) { $failures += "Get-EditDistance '$($pair[0])' '$($pair[1])' is $d, not $($pair[2]) (Example.Core's Suggest.Distance agrees with $($pair[2]))" }
}
if (Get-ClosestName 'fly' @('die')) { $failures += "'fly' should suggest nothing for 'die'" }
# A long chain of prerequisites closed into one cycle: found, without recursion, and shortened in the message.
$chain = [ordered]@{}
for ($i = 0; $i -lt 2000; $i++) { $chain["t$i"] = [System.Collections.Generic.List[string]]@("t$($i + 1)") }
$chain['t2000'] = [System.Collections.Generic.List[string]]@('t0')
$long = @(Find-DataCycles $chain)
if ($long.Count -ne 1 -or $long[0] -ne 't0 -> t1 -> t2 -> t3 -> t4 -> t5 -> ... (2001 rows) -> t0') { $failures += "a 2001-row cycle: $($long -join ' | ')" }
$chain['t2000'] = [System.Collections.Generic.List[string]]::new()
if (@(Find-DataCycles $chain).Count) { $failures += 'a chain without a cycle was reported' }
if ($cases['table puzzles'] -match 'three-flippers') { $failures += "three-flippers is valid: $($cases['table puzzles'])" }
if ($cases['table zonequests'] -match "'jade'|'peak'") { $failures += "jade reaches its total and peak needs none: $($cases['table zonequests'])" }
if (@("$($cases['table zonequests'])" -split "`n").Count -ne 4) { $failures += "zonequests should report four problems: $($cases['table zonequests'])" }
if ($cases['names'] -match "'Belysa'|'TYRAEL'|'There'") { $failures += "an allowed word, a name in capitals or an ordinary word was reported: $($cases['names'])" }
if (@("$($cases['table barks'])" -split "`n").Count -ne 9) { $failures += "barks should report nine problems: $($cases['table barks'])" }
if (@("$($cases['table radio'])" -split "`n").Count -ne 1) { $failures += "radio should report one problem (its follow-up and fact come from barks): $($cases['table radio'])" }
$wantWarnings = @("fact 'gag_cooldow' is read by 'gag', but no rule remembers it and the table's facts do not list it; did you mean 'gag_cooldown'?")
if (($warned['table barks'] -join ' | ') -ne ($wantWarnings -join ' | ')) { $failures += "barks should warn only: $($wantWarnings -join ' | ')`n  got: $($warned['table barks'] -join ' | ')" }
if (@($warned['table radio']).Count) { $failures += "radio reads seen_witch, which barks remembers: $($warned['table radio'] -join ' | ')" }
if (@("$($cases['table levels_lock'])" -split "`n").Count -ne 7) { $failures += "levels_lock should report seven problems (the chamber's delivery tube makes it safe): $($cases['table levels_lock'])" }
if (@("$($cases['table flows'])" -split "`n").Count -ne 2) { $failures += "flows should report two problems (gold has repairs as its sink): $($cases['table flows'])" }
if (@("$($cases['table intercom'])" -split "`n").Count -ne 4) { $failures += "intercom should report four problems: $($cases['table intercom'])" }
$localeShape = Test-DataValue @{ text = 'Hm.'; locales = @{ fr = 42 } } @{ type = 'line' } $false
if ($localeShape -ne "'fr' is neither text nor { text, voice }") { $failures += "a locale that is neither text nor { text, voice } should fail: '$localeShape'" }
$economyConfig = @(Test-DataEconomy 'flows' @{ id = 'id'; fields = @{ currency = @{}; rate = @{} }; economy = @{ currency = 'currency'; rate = 'perHur' } } @{ flows = @() } @{})
if (($economyConfig -join '') -ne "economy names perHur, which the table does not list") { $failures += "an economy naming an unlisted field should say so: $($economyConfig -join ' | ')" }

# One soft-lock search: the levels Example.Core's SoftLockTests also loads with SoftLockTable and runs with SoftLockCheck.
$softlockFile = Join-Path $root 'examples/csharp/tests/Example.Core.Tests/softlock-examples.json'
$softlocks = @(Get-Content -LiteralPath $softlockFile -Raw | ConvertFrom-Json -AsHashtable)
if ($softlocks.Count -lt 8) { $failures += "softlock-examples.json has $($softlocks.Count) cases" }
foreach ($example in $softlocks) {
    $level = $example['level']
    $read = Read-SoftLockLevel $level
    if ($read.Problems.Count) { $failures += "soft-lock level '$($level['id'])' does not read: $($read.Problems -join ' | ')"; continue }
    $max = if ($level.Contains('maxStates')) { [int]$level['maxStates'] } else { 100000 }
    $every = $level.Contains('everyItemCanBeLost') -and $level['everyItemCanBeLost'] -eq $true
    $got = try { (Invoke-SoftLockSearch $read.Level $max $every).Text } catch { "error: $($_.Exception.Message)" }
    $want = if ($example.Contains('error')) { "error: $($example['error'])" } else { $example['result'] }
    if ($got -cne $want) { $failures += "soft-lock level '$($level['id'])': C# says '$want', the data runner '$got'" }
}

# One criteria grammar: the cases Example.Core's ResponseTableTests also runs against CriteriaSyntax.Parse in C#.
$examplesFile = Join-Path $root 'examples/csharp/tests/Example.Core.Tests/criteria-examples.json'
$examples = @(Get-Content -LiteralPath $examplesFile -Raw | ConvertFrom-Json -AsHashtable)
if ($examples.Count -lt 30) { $failures += "criteria-examples.json has $($examples.Count) cases" }
foreach ($example in $examples) {
    $parsed = Read-ResponseCriteria $example['text']
    if ($example.Contains('error')) {
        if ($parsed.Error -cne $example['error']) { $failures += "criteria '$($example['text'])': C# says '$($example['error'])', the data runner '$($parsed.Error)'" }
        continue
    }
    $want = @(foreach ($c in @($example['criteria'])) {
        $number = if ($c.Contains('number')) { ([double]$c['number']).ToString([cultureinfo]::InvariantCulture) } else { '' }
        "$($c['key'])|$($c['op'])|$number|$(if ($c.Contains('name')) { $c['name'] })"
    }) -join ' ; '
    $got = @(foreach ($c in @($parsed.Criteria)) {
        $number = if ($null -ne $c.Number) { ([double]$c.Number).ToString([cultureinfo]::InvariantCulture) } else { '' }
        "$($c.Key)|$($c.Op)|$number|$($c.Name)"
    }) -join ' ; '
    if ($parsed.Error -or $got -cne $want) { $failures += "criteria '$($example['text'])': C# says '$want', the data runner '$got' $($parsed.Error)" }
}

# The levels table quoted in game-design is the one tested here.
function ConvertTo-RuleText($Rule) { (@($Rule.Keys) | Sort-Object | ForEach-Object { "$_=$(ConvertTo-Json -Depth 10 $Rule[$_] -Compress)" }) -join ' ' }
$skill = Get-Content -LiteralPath (Join-Path $root '.agents/skills/game-design/SKILL.md') -Raw
$block = [regex]::Match($skill, '(?s)```json\s*(\{.*?"solution".*?)```')
$fixtureFields = (Get-Content -LiteralPath (Join-Path $fixture 'data.json') -Raw | ConvertFrom-Json -AsHashtable)['tables']['puzzles']['fields']
if (-not $block.Success) { $failures += 'game-design quotes no levels table' }
else {
    $skillFields = ($block.Groups[1].Value | ConvertFrom-Json -AsHashtable)['tables']['levels']['fields']
    foreach ($field in @($fixtureFields.Keys) + @($skillFields.Keys) | Sort-Object -Unique) {
        $want = if ($fixtureFields.Contains($field)) { ConvertTo-RuleText $fixtureFields[$field] } else { 'nothing' }
        $have = if ($skillFields.Contains($field)) { ConvertTo-RuleText $skillFields[$field] } else { 'nothing' }
        if ($want -ne $have) { $failures += "game-design's levels field '$field' is $have, the tested one $want" }
    }
}

$cleanCases = @(Get-DataCases (Join-Path $fixture 'clean'))
$clean = @($cleanCases | Where-Object { $_.Failure })
if ($clean) { $failures += "the clean project reported: $(($clean | ForEach-Object { "$($_.Name): $($_.Failure)" }) -join ' | ')" }
$cleanWarnings = @(foreach ($case in $cleanCases) { if ($case.Contains('Warnings')) { foreach ($w in $case['Warnings']) { $w['message'] } } })
if ($cleanWarnings) { $failures += "the clean project warned: $($cleanWarnings -join ' | ')" }
foreach ($table in 'talk', 'greet', 'levels', 'flows') {
    if (-not ($cleanCases | Where-Object { $_.Name -eq "table $table" })) { $failures += "the clean project's table $table was not checked" }
}
# The C# example's own dialogue table (loaded by ResponseTable in its C# tests) is green too.
$breakout = @(Get-DataCases (Join-Path $root 'examples/csharp/game') | Where-Object { $_.Failure -or ($_.Contains('Warnings') -and @($_['Warnings']).Count) })
if ($breakout) { $failures += "examples/csharp/game/data.json reported: $(($breakout | ForEach-Object { "$($_.Name): $($_.Failure) $(if ($_.Contains('Warnings')) { @($_['Warnings'] | ForEach-Object { $_['message'] }) -join ' | ' })" }) -join ' | ')" }

# A value on the bound passes; one past it fails (the minimum has its own case in the fixture).
$rule = @{ type = 'int'; min = 0; max = 9999 }
if ($null -ne (Test-DataValue 9999 $rule $false)) { $failures += "a value equal to max should pass: '$(Test-DataValue 9999 $rule $false)'" }
if ((Test-DataValue 10000 $rule $false) -ne 'is 10000, above the maximum 9999') { $failures += "a value above max should fail: '$(Test-DataValue 10000 $rule $false)'" }
# JSON is read as written (#529): text that looks like a date stays text, a key written twice is reported, and a whole number
# with a decimal point is refused for an int as C#'s reader refuses it. Each case: the config, the table, what is reported.
$written = Join-Path ([System.IO.Path]::GetTempPath()) "hyperdot-data-$([guid]::NewGuid().ToString('N'))"
[void](New-Item -ItemType Directory -Path $written)
function Get-WrittenConfig([string]$Rule) { '{ "tables": { "t": { "file": "t.json", "id": "id", "fields": { "a": ' + $Rule + ' } } } }' }
$fraction = 'is written with a decimal point or an exponent, which C# does not read as an int: write'
$stamp = '2026-01-01T00:00:00+02:00'
$writtenCases = @(
    @((Get-WrittenConfig '{ "type": "string" }'), "[{ `"id`": `"x`", `"a`": `"$stamp`" }]", @()),
    @((Get-WrittenConfig '{ "type": "string", "pattern": "^2026-01-01T00:00:00\\+02:00$" }'), "[{ `"id`": `"x`", `"a`": `"$stamp`" }]", @()),
    @((Get-WrittenConfig "{ `"enum`": [`"$stamp`"] }"), "[{ `"id`": `"x`", `"a`": `"$stamp`" }]", @()),
    @((Get-WrittenConfig "{ `"enum`": [`"$stamp`"] }"), '[{ "id": "x", "a": "2026-01-01T00:00:00Z" }]', @("table t: 'x' a is '2026-01-01T00:00:00Z', not one of: $stamp; did you mean '$stamp'?")),
    @((Get-WrittenConfig '{ "type": "int" }'), "{ `"x`": { `"a`": 1 },`n`"x`": { `"a`": 2 },`n`"x`": { `"a`": 3 }, `"y`": { `"a`": 4 } }", @("table t: 'x' appears twice (again on line 2)")),
    @((Get-WrittenConfig '{ "type": "int" }'), "[{ `"id`": `"x`", `"a`": 1,`n`"a`": 2 }]", @('table t: [0].a is written twice (again on line 2), and only the last one is read')),
    @((Get-WrittenConfig '{ "type": "int" }'), '{ "x": { "a": 1, "a": 2 }, "y": { "a": 1 } }', @('table t: x.a is written twice (again on line 1), and only the last one is read')),
    # The same key in two objects is no repeat, and comments and a trailing comma are read as before.
    @((Get-WrittenConfig '{ "type": "int" }'), "[{ `"id`": `"x`", `"a`": 1 }, // first`n{ `"id`": `"y`", `"a`": 1 },]", @()),
    @((Get-WrittenConfig '{ "type": "int" }'), '[{ "id": "x", "a": 3.0 }, { "id": "y", "a": -1e3 }, { "id": "z", "a": 3.5 }, { "id": "big", "a": 1e15 }]',
        @("table t: 'x' a $fraction 3", "table t: 'y' a $fraction -1000", "table t: 'z' a is not a whole number: '3.5'", "table t: 'big' a $($fraction -replace ' write$') '1E+15'")),
    @((Get-WrittenConfig '{ "type": "number" }'), '[{ "id": "x", "a": 3.0 }]', @()),
    @((Get-WrittenConfig '{ "type": "int", "type": "string" }'), '[{ "id": "x", "a": "b" }]', @('data.json: tables.t.fields.a.type is written twice (again on line 1), and only the last one is read'))
)
try {
    foreach ($c in $writtenCases) {
        Set-Content -LiteralPath (Join-Path $written 'data.json') -Value $c[0]
        Set-Content -LiteralPath (Join-Path $written 't.json') -Value $c[1]
        $got = @(foreach ($case in Get-DataCases $written) { foreach ($line in @("$($case.Failure)" -split "`n" | Where-Object { $_ })) { "$($case.Name): $line" } })
        if (($got -join "`n") -cne (@($c[2]) -join "`n")) { $failures += "$($c[0]) with $($c[1]) should report: $(@($c[2]) -join ' | ')`n  got: $($got -join ' | ')" }
    }
}
finally { Remove-Item -LiteralPath $written -Recurse -Force }
# An item's start may equal its max and no more.
function New-SoftLockLevel($Start) { @{ id = 'edge'; areas = @('A', 'B'); goals = @('B'); items = @(@{ name = 'key'; max = 2; start = $Start }); pickups = @(); passages = @(@{ from = 'A'; to = 'B' }) } }
$atMax = Read-SoftLockLevel (New-SoftLockLevel 2)
if ($atMax.Problems.Count) { $failures += "start equal to max should read: $($atMax.Problems -join ' | ')" }
$pastMax = Read-SoftLockLevel (New-SoftLockLevel 3)
if (@($pastMax.Problems | Where-Object { $_ -eq "item 'key': start must be 0 to 2, not '3'" }).Count -ne 1) { $failures += "start past max should be refused: $($pastMax.Problems -join ' | ')" }
# A currency only a sink moves has no source to pile up: the economy rule reports it only when no row moves it at all.
$spec = @{ id = 'id'; fields = [ordered]@{ currency = @{ ref = 'currencies' }; rate = @{} }; economy = @{ currency = 'currency'; rate = 'rate' } }
$loaded = @{ flows = @(@{ id = 'fuel_burn'; currency = 'fuel'; rate = -5; '@line' = 1 }); currencies = @(@{ id = 'fuel' }, @{ id = 'dust' }) }
$got = @(Test-DataEconomy 'flows' $spec $loaded @{ currencies = @{ id = 'id' } })
if ($got.Count -ne 1 -or $got[0] -notlike "currency 'dust' has no sink*") { $failures += "only 'dust' (moved by no row) should be reported, not 'fuel' (a sink): $($got -join ' | ')" }

# A rule data.json misspells is a problem naming the table and the field, never a rule quietly dropped; a table without rows
# warns, and a data.json that lists no table fails. Each case: the config, the table's rows, and what must be reported.
$temp = Join-Path ([System.IO.Path]::GetTempPath()) "hyperdot-data-$([guid]::NewGuid().ToString('N'))"
[void](New-Item -ItemType Directory -Path $temp)
$fieldKeys = 'a field has type, min, max, enum, pattern, ref, list, optional and acyclic'
$types = 'the types are string, int, number, bool, criteria, line, followup and remember'
function Get-ConfigReport([string]$Config, [string]$Rows = '[]') {
    Set-Content -LiteralPath (Join-Path $temp 'data.json') -Value $Config
    Set-Content -LiteralPath (Join-Path $temp 't.json') -Value $Rows
    foreach ($case in Get-DataCases $temp) {
        foreach ($line in @("$($case.Failure)" -split "`n" | Where-Object { $_ })) { "$($case.Name): $line" }
        if ($case.Contains('Warnings')) { foreach ($w in $case['Warnings']) { "warning $($w['rule']) $($w['file']): $($w['message'])" } }
    }
}
function Get-FieldConfig([string]$Rule) { '{ "tables": { "t": { "file": "t.json", "id": "id", "fields": { "a": ' + $Rule + ' } } } }' }
$none = 'data.json: data.json lists no tables, so nothing is checked'
$noKey = "$none; data.json is the configuration of the kit's data runner, so a data file of the game's own needs another name"
$configCases = @(
    @((Get-FieldConfig '{ "typ": "int", "minimum": 0 }'), '[{ "id": "x", "a": -5 }]',
        @("data.json: table 't' field 'a' has 'typ' ($fieldKeys); did you mean 'type'?", "data.json: table 't' field 'a' has 'minimum' ($fieldKeys); did you mean 'min'?")),
    @((Get-FieldConfig '{ "enums": ["a"] }'), '[{ "id": "x", "a": "zzz" }]', @("data.json: table 't' field 'a' has 'enums' ($fieldKeys); did you mean 'enum'?")),
    # The keys are case-sensitive, as the runner reads them.
    @((Get-FieldConfig '{ "Enum": ["a"] }'), '[{ "id": "x", "a": "zzz" }]', @("data.json: table 't' field 'a' has 'Enum' ($fieldKeys); did you mean 'enum'?")),
    @((Get-FieldConfig '{ "type": "integer" }'), '[{ "id": "x", "a": "zz" }]', @("data.json: table 't' field 'a' has type 'integer' ($types); did you mean 'int'?")),
    @((Get-FieldConfig '{ "type": "float" }'), '[{ "id": "x", "a": "zz" }]', @("data.json: table 't' field 'a' has type 'float' ($types)")),
    @((Get-FieldConfig '{ "min": 5 }'), '[{ "id": "x", "a": "abc" }, { "id": "y", "a": 4 }, { "id": "z", "a": 5 }]',
        @("table t: 'x' a is not a number, which its min or max needs: 'abc'", "table t: 'y' a is 4, below the minimum 5")),
    @((Get-FieldConfig '{ "type": "string", "max": 5 }'), '[{ "id": "x", "a": "abcdefgh" }]', @("data.json: table 't' field 'a' has max, which needs type int or number, not 'string'")),
    @((Get-FieldConfig '{ "type": "int", "min": "low" }'), '[{ "id": "x", "a": 1 }]', @("data.json: table 't' field 'a' min is not a number: 'low'")),
    # Text is no true or false (#579): "false" was read as true, so a required field was optional.
    @((Get-FieldConfig '{ "optional": "false" }'), '[{ "id": "x" }]', @("data.json: table 't' field 'a' optional must be true or false without quotes, not `"false`"", "table t: 'x' has no a")),
    @((Get-FieldConfig '{ "optional": "true" }'), '[{ "id": "x" }]', @("data.json: table 't' field 'a' optional must be true or false without quotes, not `"true`"")),
    @((Get-FieldConfig '{ "optional": "on" }'), '[{ "id": "x" }]', @("data.json: table 't' field 'a' optional must be true or false without quotes, not `"on`"")),
    @((Get-FieldConfig '{ "optional": 0 }'), '[{ "id": "x", "a": 1 }]', @("data.json: table 't' field 'a' optional must be true or false without quotes, not 0")),
    @((Get-FieldConfig '{ "optional": null }'), '[{ "id": "x", "a": 1 }]', @("data.json: table 't' field 'a' optional must be true or false without quotes, not null")),
    @((Get-FieldConfig '{ "type": "int", "list": "false" }'), '[{ "id": "x", "a": 1 }]', @("data.json: table 't' field 'a' list must be true or false without quotes, not `"false`"")),
    @((Get-FieldConfig '{ "type": "int", "list": "true" }'), '[{ "id": "x", "a": [1, 2] }]', @("data.json: table 't' field 'a' list must be true or false without quotes, not `"true`"")),
    # An array on a field that is no list (#598): its members were checked one by one, so it passed.
    @((Get-FieldConfig '{ "type": "int" }'), '[{ "id": "x", "a": [1, 2] }, { "id": "y", "a": [1] }, { "id": "z", "a": 1 }]',
        @("table t: 'x' a is a list, which needs `"list`": true in data.json", "table t: 'y' a is a list, which needs `"list`": true in data.json")),
    @((Get-FieldConfig '{ "ref": "t" }'), '[{ "id": "x", "a": ["x", "x"] }]', @("table t: 'x' a is a list, which needs `"list`": true in data.json")),
    @((Get-FieldConfig '{ "enum": ["p", "q"], "list": false }'), '[{ "id": "x", "a": ["p", "q"] }]', @("table t: 'x' a is a list, which needs `"list`": true in data.json")),
    @((Get-FieldConfig '{ "type": "line" }'), '[{ "id": "x", "a": ["Hi", "Ho"] }]', @("table t: 'x' a is a list, which needs `"list`": true in data.json")),
    @((Get-FieldConfig '{ "type": "remember" }'), '[{ "id": "x", "a": [{ "fact": "met", "value": 1 }] }]', @("table t: 'x' a is a list, which needs `"list`": true in data.json")),
    @((Get-FieldConfig '{ "type": "remember", "list": true }'), '[{ "id": "x", "a": [{ "fact": "met", "value": 1 }, { "fact": "won" }] }]', @()),
    @((Get-FieldConfig '{ "ref": "t", "list": true }'), '[{ "id": "x", "a": ["x", "zz"] }]', @("table t: 'x' a names 'zz', which is not in t")),
    # No rule for the value: a position may be [3, 4].
    @((Get-FieldConfig '{}'), '[{ "id": "x", "a": [3, 4] }]', @()),
    @((Get-FieldConfig '{ "ref": "t", "acyclic": "false" }'), '[{ "id": "x", "a": "x" }]', @("data.json: table 't' field 'a' acyclic must be true or false without quotes, not `"false`"")),
    @((Get-FieldConfig '{ "optional": false, "list": false, "acyclic": false }'), '[{ "id": "x" }]', @("table t: 'x' has no a")),
    @((Get-FieldConfig '{ "optional": true }'), '[{ "id": "x" }]', @()),
    @((Get-FieldConfig '"int"'), '[{ "id": "x", "a": 1 }]', @("data.json: table 't' field 'a' is not an object of rules: 'int'")),
    @('{ "tables": { "t": { "file": "t.json", "id": "id", "field": { "a": {} } } } }', '[{ "id": "x" }]',
        @("data.json: table 't' has 'field' (a table has file, id, fields, extra, kind, facts, voiced, locales, totals and economy); did you mean 'fields'?")),
    @('{ "tables": { "t": { "id": "id" } } }', '[]', @("data.json: table 't' names no file")),
    @('{ "tables": { "t": "t.json" } }', '[]', @("data.json: table 't' is not an object: 't.json'")),
    @('{ "tables": { "t": { "file": "t.json", "id": "id", "fields": ["a"] } } }', '[{ "id": "x" }]', @("data.json: table 't' fields is not an object of fields")),
    @('{ "tables": { "t": { "file": "t.json", "id": "id", "fields": { "n": { "type": "int" }, "g": {} }, "totals": [{ "sum": "n", "by": "g", "atLeast": 1, "where": "g" }] } } }',
        '[{ "id": "x", "n": 1, "g": "g" }]', @("data.json: table 't' totals has 'where' (a total has sum, by and atLeast)")),
    @('{ "tables": { "t": { "file": "t.json", "id": "id", "fields": { "n": { "type": "int" }, "g": {} }, "economy": { "currency": "g", "rate": "n", "rates": "n" } } } }',
        '[{ "id": "x", "n": -1, "g": "g" }]', @("data.json: table 't' economy has 'rates' (economy has currency and rate); did you mean 'rate'?")),
    @('{ "tables": { "t": { "file": "t.json", "id": "id" } }, "names": { "table": "t", "files": [], "alow": [] } }', '[{ "id": "Belysra" }]',
        @("data.json: names has 'alow' (names has table, field, files and allow); did you mean 'allow'?", 'names: names: files lists nothing, so nothing is checked')),
    @('{}', '[]', @($noKey)), @('{ "tables": {} }', '[]', @($none)), @('{ "tables": null }', '[]', @($none)),
    @('{ "table": { "t": {} } }', '[]', @("data.json: data.json has 'table' (data.json has tables and names); did you mean 'tables'?", $noKey)),
    # A game's own file of that name.
    @('{ "version": 1 }', '[]', @("data.json: data.json has 'version' (data.json has tables and names)", $noKey)),
    @('{ "tables": { "$comment": "all" } }', '[]', @($none)),
    @('[]', '[]', @('data.json: data.json is not an object with tables')), @('', '[]', @('data.json: data.json is not an object with tables')),
    @('{ "tables": { "t": { "file": "t.json", "id": "id" } } }', '[]', @("warning table-empty t.json: table 't' has no rows, so nothing in it was checked")),
    @((Get-FieldConfig '{ "type": "int" }'), '{}', @("warning table-empty t.json: table 't' has no rows, so nothing in it was checked")),
    # A type in capitals has always been read as its lower-case name.
    @((Get-FieldConfig '{ "type": "Int", "min": 1 }'), '[{ "id": "x", "a": 1 }]', @()),
    # Comments among the tables and the fields; a field or table really named so has an object and is checked.
    @('{ "tables": { "$comment": "all", "t": { "file": "t.json", "id": "id", "fields": { "$comment": "gold", "a": { "type": "int" } } } } }', '[{ "id": "x", "a": 1 }]', @()),
    @('{ "tables": { "$t": { "file": "t.json", "id": "id", "fields": { "$a": { "type": "int" } } } } }', '[{ "id": "x", "$a": "z" }]', @("table `$t: 'x' `$a is not a whole number: 'z'")),
    # An empty array of fields is no fields.
    @('{ "tables": { "t": { "file": "t.json", "id": "id", "fields": [] } } }', '[{ "id": "x" }]', @()),
    # Valid: a comment key, every rule at once, and bounds without a type.
    @('{ "$schema": "x", "tables": { "t": { "$comment": "x", "file": "t.json", "id": "id", "fields": { "a": { "$comment": "x", "min": 1, "max": 3.5, "enum": [1, 2], "optional": true, "list": true } } } } }',
        '[{ "id": "x", "a": [1, 2] }]', @())
)
try {
    foreach ($c in $configCases) {
        $got = @(try { Get-ConfigReport $c[0] $c[1] } catch { "threw: $($_.Exception.Message)" })
        if (($got -join "`n") -cne (@($c[2]) -join "`n")) { $failures += "$($c[0]) should report: $(@($c[2]) -join ' | ')`n  got: $($got -join ' | ')" }
    }
}
finally { Remove-Item -LiteralPath $temp -Recurse -Force }
# A CSV cell is text: a number in it is compared with bounds that have no type, anything else is a problem.
if ((Test-DataValue '4' @{ min = 5 } $true) -ne 'is 4, below the minimum 5' -or $null -ne (Test-DataValue '5' @{ min = 5 } $true)) { $failures += 'a CSV number should be compared with min without a type' }

if ($failures) { $failures | ForEach-Object { Write-Host "FAIL $_" -ForegroundColor Red }; exit 1 }
Write-Host 'data reports duplicates, missing and unknown fields, types, ranges, enums and broken references (with the near name when there is one), prerequisite cycles, puzzle levels without one solution sentence or a purpose, dialogue rules (criteria syntax as in C#, follow-ups, voice files, ties, contradictions, facts never written, lines missing in a locale), soft-lock levels with the same counterexample as C#, currencies without a sink, unknown rules and types in data.json, no table or no rows, and nothing on a clean project'
exit 0
