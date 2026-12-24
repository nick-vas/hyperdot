# playtest: reads a folder of playtest sessions (the telemetry batches a game wrote or sent, game-playtest's events from
# templates/playtest-events.json) and reports, per level, counts and medians (level time, deaths, stalls) and a heat map
# per event type as a PNG, alone or over a level screenshot that playtest.json places in the world. No Godot: the PNGs are
# drawn by tools/Heatmap.cs, compiled into this session with Add-Type. The same folder always gives the same report.
# -Schema reads the game's own events instead (rooms, rounds, votes: anything with labels and numbers) and adds byEvent[]:
# per event its count, the share of each label value and the median of each number, alone and per label value. Levels
# and heat maps then come from the events that have a level label (and x, y numbers); the template's per-level figures
# (level time, deaths, stalls, items) from the events copied from the template unchanged.

# Events with a position, in the order their maps are drawn.
$script:PlaytestPlaced = @('stuck', 'death', 'revisit', 'solved_but_stayed', 'item_found', 'hint_requested')

# Sorted by ordinal comparison: the same order on every machine and in every culture.
function Get-OrdinalSorted([string[]]$Items) {
    if ($null -eq $Items -or $Items.Count -eq 0) { return @() }
    $copy = [string[]]$Items.Clone()
    [Array]::Sort($copy, [StringComparer]::Ordinal)
    return $copy
}

function Test-PlaytestNumber($Value) {
    return $Value -is [int] -or $Value -is [long] -or $Value -is [double] -or $Value -is [decimal] -or $Value -is [System.Numerics.BigInteger]
}

# An event schema: the template, or the game's own (-Schema). Checked here so that a broken file says what is wrong instead
# of every event failing to fit it. Returns the parsed schema (ordered: events in the file's order).
function Read-PlaytestSchema([string]$File) {
    try { $json = Get-Content -LiteralPath $File -Raw | ConvertFrom-Json -AsHashtable -DateKind String }
    catch { Stop-GodotCi "${File}: not valid JSON: $($_.Exception.Message -replace '\s+', ' ')" 'invalid-playtest-schema' }
    if ($json -isnot [System.Collections.IDictionary] -or -not $json.Contains('events') -or $json['events'] -isnot [System.Collections.IDictionary] -or $json['events'].Count -eq 0) {
        Stop-GodotCi "${File}: expected an object with events: event name -> { v, fields } (as templates/playtest-events.json)" 'invalid-playtest-schema'
    }
    $problems = [System.Collections.Generic.List[string]]::new()
    foreach ($name in @($json['events'].Keys)) {
        $d = $json['events'][$name]
        if ($name -cnotmatch '^[A-Za-z0-9_.-]{1,64}$') { $problems.Add("events.${name}: an event name is 1 to 64 letters, digits, _ . or -") }
        if ($d -isnot [System.Collections.IDictionary]) { $problems.Add("events.${name}: expected an object { v, fields }"); continue }
        foreach ($key in $d.Keys) { if ($key -cnotin 'v', 'fields' -and -not "$key".StartsWith('$')) { $problems.Add("events.${name}.${key}: unknown key (v, fields)") } }
        if (-not ($d['v'] -is [int] -or $d['v'] -is [long]) -or $d['v'] -lt 1) { $problems.Add("events.${name}.v must be a whole number from 1, the event's version") }
        if ($d['fields'] -isnot [System.Collections.IDictionary]) { $problems.Add("events.${name}.fields must be an object: field name -> { kind, ... }"); continue }
        foreach ($field in @($d['fields'].Keys)) {
            $k = $d['fields'][$field]
            $at = "events.${name}.fields.${field}"
            if ($k -isnot [System.Collections.IDictionary] -or $k['kind'] -cnotin 'label', 'number', 'integer', 'flag') { $problems.Add("${at}: expected { kind: label, number, integer or flag }"); continue }
            $allowedKeys = switch ($k['kind']) { 'label' { 'kind', 'allowed' } 'flag' { , 'kind' } default { 'kind', 'min', 'max' } }
            foreach ($key in $k.Keys) { if ($key -cnotin $allowedKeys -and -not "$key".StartsWith('$')) { $problems.Add("${at}.${key}: unknown key for a $($k['kind']) ($($allowedKeys -join ', '))") } }
            if ($k['kind'] -in 'number', 'integer') {
                if (-not (Test-PlaytestNumber $k['min']) -or -not (Test-PlaytestNumber $k['max']) -or [double]$k['min'] -gt [double]$k['max']) { $problems.Add("${at}: a $($k['kind']) needs min and max, numbers with min at most max") }
            }
            if ($k['kind'] -eq 'label' -and $k.Contains('allowed')) {
                $allowed = $k['allowed']
                if ($allowed -isnot [System.Collections.IList] -or $allowed.Count -eq 0 -or @($allowed | Where-Object { $_ -isnot [string] -or -not $_ }).Count) { $problems.Add("${at}.allowed must be a list of the label's values (strings)") }
            }
            if ($field -ceq 'level' -and $k['kind'] -ne 'label') { $problems.Add("${at}: level is the level's id, a label") }
        }
    }
    if ($problems.Count) { Stop-GodotCi "${File}: $($problems -join '; ')" 'invalid-playtest-schema' }
    return $json
}

# A definition as one string, to tell an event copied from the template unchanged from one that only shares its name.
function Get-PlaytestDefinitionKey($Definition) {
    $parts = foreach ($field in @(Get-OrdinalSorted @($Definition['fields'].Keys))) {
        $k = $Definition['fields'][$field]
        "${field}:$($k['kind']):$($k['min']):$($k['max']):$(if ($k.Contains('allowed')) { @($k['allowed']) -join '|' })"
    }
    return "v$($Definition['v']);$($parts -join ';')"
}

function Import-HeatmapType {
    if (-not ('GodotCi.Heatmap' -as [type])) { Add-Type -Path (Join-Path $PSScriptRoot '../tools/Heatmap.cs') }
}

# playtest.json (optional, in the project folder): the grid cell, and per level its plane, cell, the world rectangle
# shown and a screenshot of it. Returns @{ Cell; Levels (ordered: id -> @{ Plane; Cell; Bounds; Image }) }.
function Read-PlaytestConfig([string]$ProjectDir) {
    # Level ids are labels: Cave and cave are two levels, each with its own settings.
    $config = @{ Cell = 0.0; Levels = [System.Collections.Specialized.OrderedDictionary]::new([StringComparer]::Ordinal) }
    $file = Join-Path $ProjectDir 'playtest.json'
    if (-not (Test-Path -LiteralPath $file)) { return $config }
    try { $json = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json -AsHashtable }
    catch { Stop-GodotCi "${file}: not valid JSON: $($_.Exception.Message)" 'invalid-playtest-config' }
    if ($json -isnot [System.Collections.IDictionary]) { Stop-GodotCi "${file}: expected an object" 'invalid-playtest-config' }
    $problems = [System.Collections.Generic.List[string]]::new()
    foreach ($key in $json.Keys) { if ($key -cnotin 'cell', 'levels' -and -not "$key".StartsWith('$')) { $problems.Add("${key}: unknown setting (cell, levels)") } }
    if ($json.Contains('cell')) {
        if (-not (Test-PlaytestNumber $json['cell']) -or [double]$json['cell'] -le 0) { $problems.Add('cell must be a number above 0') } else { $config.Cell = [double]$json['cell'] }
    }
    $levels = if ($json.Contains('levels')) { $json['levels'] } else { @{} }
    if ($levels -isnot [System.Collections.IDictionary]) { $problems.Add('levels must be an object: level id -> settings'); $levels = @{} }
    foreach ($id in @(Get-OrdinalSorted @($levels.Keys))) {
        $l = $levels[$id]
        if ($l -isnot [System.Collections.IDictionary]) { $problems.Add("levels.${id}: expected an object"); continue }
        $level = @{ Plane = $null; Cell = 0.0; Bounds = $null; Image = $null }
        foreach ($key in $l.Keys) { if ($key -cnotin 'plane', 'cell', 'bounds', 'image') { $problems.Add("levels.${id}.${key}: unknown setting (plane, cell, bounds, image)") } }
        if ($l.Contains('plane')) {
            if ($l['plane'] -notin 'xy', 'xz') { $problems.Add("levels.${id}.plane must be xy (2D, or 3D seen from the front) or xz (3D from above)") } else { $level.Plane = $l['plane'] }
        }
        if ($l.Contains('cell')) {
            if (-not (Test-PlaytestNumber $l['cell']) -or [double]$l['cell'] -le 0) { $problems.Add("levels.${id}.cell must be a number above 0") } else { $level.Cell = [double]$l['cell'] }
        }
        if ($l.Contains('bounds')) {
            $b = @($l['bounds'])
            if ($b.Count -ne 4 -or @($b | Where-Object { -not (Test-PlaytestNumber $_) }).Count -or [double]$b[2] -le [double]$b[0] -or [double]$b[3] -le [double]$b[1]) {
                $problems.Add("levels.${id}.bounds must be [minU, minV, maxU, maxV] with max above min (u = x; v = y, or z on the xz plane)")
            } else { $level.Bounds = @($b | ForEach-Object { [double]$_ }) }
        }
        if ($l.Contains('image')) {
            $image = Join-Path $ProjectDir ("$($l['image'])" -replace '^res://', '')
            if (-not $l.Contains('bounds')) { $problems.Add("levels.${id}.image needs bounds: the world rectangle the picture shows") }
            elseif (-not (Test-Path -LiteralPath $image -PathType Leaf)) { $problems.Add("levels.${id}.image: $image does not exist") }
            else { $level.Image = (Resolve-Path -LiteralPath $image).Path }
        }
        $config.Levels[$id] = $level
    }
    if ($problems.Count) { Stop-GodotCi "${file}: $($problems -join '; ')" 'invalid-playtest-config' }
    return $config
}

# Every batch in the folder's .json (one batch, or an array of them) and .jsonl (one per line) files, in path order.
# Returns @{ Batches = list of @{ File; Batch }; Skipped = list of @{ file; reason }; Files }.
function Read-PlaytestBatches([string]$Dir) {
    $result = @{ Batches = [System.Collections.Generic.List[object]]::new(); Skipped = [System.Collections.Generic.List[object]]::new(); Files = 0 }
    $byPath = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
    foreach ($f in @(Get-ChildItem -LiteralPath $Dir -Recurse -File | Where-Object { $_.Extension -in '.json', '.jsonl' })) {
        $byPath[[System.IO.Path]::GetRelativePath($Dir, $f.FullName) -replace '\\', '/'] = $f
    }
    foreach ($relative in @(Get-OrdinalSorted @($byPath.Keys))) {
        $f = $byPath[$relative]
        $result.Files++
        $texts = if ($f.Extension -eq '.jsonl') { @(Get-Content -LiteralPath $f.FullName | Where-Object { $_.Trim() }) } else { @(Get-Content -LiteralPath $f.FullName -Raw) }
        # A crash or a full disk can leave a file with nothing in it.
        if (-not @($texts | Where-Object { "$_".Trim() }).Count) { $result.Skipped.Add([ordered]@{ file = $relative; reason = 'empty' }); continue }
        $line = 0
        foreach ($text in $texts) {
            $line++
            $where = if ($f.Extension -eq '.jsonl') { "${relative}:$line" } else { $relative }
            try { $parsed = $text | ConvertFrom-Json -AsHashtable -NoEnumerate -DateKind String }   # a session or build named by its time is text
            catch { $result.Skipped.Add([ordered]@{ file = $where; reason = "not valid JSON: $($_.Exception.Message -replace '\s+', ' ')" }); continue }
            # A log line that is one event with its session ({session, build, event, v, seq, t, fields}) is a batch of one.
            if ($parsed -is [System.Collections.IDictionary] -and -not $parsed.Contains('events') -and $parsed.Contains('event') -and $parsed['session'] -is [string]) {
                $one = [ordered]@{}
                foreach ($key in $parsed.Keys) { if ($key -cnotin 'session', 'build') { $one[$key] = $parsed[$key] } }
                $parsed = @{ session = $parsed['session']; build = $parsed['build']; events = @(, $one) }
            }
            foreach ($batch in @(if ($parsed -is [System.Collections.IDictionary]) { , $parsed } else { $parsed })) {
                if ($batch -isnot [System.Collections.IDictionary] -or $batch['session'] -isnot [string] -or -not $batch['session'] -or -not $batch.Contains('events')) {
                    $result.Skipped.Add([ordered]@{ file = $where; reason = 'not a telemetry batch (session and events[])' }); continue
                }
                $result.Batches.Add(@{ File = $where; Batch = $batch })
            }
        }
    }
    return $result
}

# Why an event's fields do not fit the template's definition, or $null when they do. A label without allowed values (the
# level) takes any short id: playtest.json may list only the levels it has settings for, so others are reported, not dropped.
function Get-PlaytestEventProblem($Definition, $Fields) {
    if ($Fields -isnot [System.Collections.IDictionary]) { return 'no fields' }
    foreach ($key in $Fields.Keys) { if (-not $Definition['fields'].Contains($key)) { return "$key is not in the schema" } }
    foreach ($name in $Definition['fields'].Keys) {
        if (-not $Fields.Contains($name)) { return "$name is missing" }
        $kind = $Definition['fields'][$name]
        $value = $Fields[$name]
        $numeric = Test-PlaytestNumber $value
        $fits = switch ($kind['kind']) {
            'label' {
                $value -is [string] -and $(if ($kind.Contains('allowed')) { $value -cin @($kind['allowed']) } else { $value -cmatch '^[A-Za-z0-9_.-]{1,64}$' })
            }
            'number' { $numeric -and [double]::IsFinite([double]$value) -and [double]$value -ge $kind['min'] -and [double]$value -le $kind['max'] }
            'integer' { $numeric -and [double]$value -eq [Math]::Floor([double]$value) -and [double]$value -ge $kind['min'] -and [double]$value -le $kind['max'] }
            'flag' { $value -is [bool] }
            default { $false }
        }
        if (-not $fits) { return "$name = $value does not fit $($kind['kind'])$(if ($kind.Contains('min')) { " $($kind['min'])..$($kind['max'])" })" }
    }
    return $null
}

# The median of the values (the mean of the middle two for an even count), rounded to 2 places; $null for none.
function Get-PlaytestMedian([double[]]$Values) {
    if ($null -eq $Values -or $Values.Count -eq 0) { return $null }
    $sorted = [double[]]($Values | Sort-Object)
    $mid = [int][Math]::Floor($sorted.Count / 2)
    $m = if ($sorted.Count % 2) { $sorted[$mid] } else { ($sorted[$mid - 1] + $sorted[$mid]) / 2 }
    return [Math]::Round($m, 2)
}

# The heat maps an earlier run wrote to $ResultsDir, by the names its report lists. Stops on anything else in heatmaps, on a
# playtest.json that is no report, such as a game's own settings, and on a playtest.md without a report beside it (#551).
function Get-EarlierHeatmaps([string]$ResultsDir) {
    $names = @()
    $file = Join-Path $ResultsDir 'playtest.json'
    $foreign = @()
    $isReport = $false
    if (Test-Path -LiteralPath $file) {
        $report = try { Get-Content -LiteralPath $file -Raw | ConvertFrom-Json -AsHashtable -NoEnumerate } catch [System.ArgumentException], [System.IO.IOException], [System.UnauthorizedAccessException] { $null }
        if ($report -is [System.Collections.IDictionary] -and $report.Contains('sessionsDir') -and $report.Contains('heatmaps')) {
            $isReport = $true
            # The name only: the folder may have been moved, or written on another system.
            $names = @($report['heatmaps'] | Where-Object { $_ -is [System.Collections.IDictionary] -and $_['file'] } | ForEach-Object { ("$($_['file'])" -split '[\\/]')[-1] })
        } else { $foreign = @(Get-Item -LiteralPath $file -Force) }
    }
    $summary = Join-Path $ResultsDir 'playtest.md'
    if (-not $isReport -and (Test-Path -LiteralPath $summary)) { $foreign += Get-Item -LiteralPath $summary -Force }
    # A Godot that opened the project put an .import file beside each map.
    $names = @($names) + @($names | ForEach-Object { "$_.import" })
    $mapsDir = Join-Path $ResultsDir 'heatmaps'
    Assert-NoForeignItems @($foreign + @(Get-ForeignItems $mapsDir $names)) 'playtest' 'pass another -Results'
    return @($names | ForEach-Object { Join-Path $mapsDir $_ } | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })
}

function Invoke-Playtest {
    param($Info, [string]$SessionsDir, [double]$Cell = 0, [string]$ResultsDir, [string]$SchemaFile)
    if (-not (Test-Path -LiteralPath $SessionsDir -PathType Container)) {
        Stop-GodotCi "No sessions folder at ${SessionsDir}: put the session files the playtest builds wrote there, or pass -Sessions" 'no-playtest-sessions'
    }
    $SessionsDir = (Resolve-Path -LiteralPath $SessionsDir).Path
    $templateFile = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../templates/playtest-events.json'))
    $template = Read-PlaytestSchema $templateFile
    $schemaName = 'templates/playtest-events.json'
    if ($SchemaFile) {
        $found = @($SchemaFile, (Join-Path $Info.ProjectDir ($SchemaFile -replace '^res://', ''))) | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
        if (-not $found) { Stop-GodotCi "-Schema ${SchemaFile}: no such file (here or in the project folder)" 'invalid-arguments' }
        $SchemaFile = (Resolve-Path -LiteralPath $found).Path
        $schema = Read-PlaytestSchema $SchemaFile
        $schemaName = $SchemaFile
    } else { $schema = $template }
    # The template's per-level figures read these events' fields by name: only an event copied from it unchanged has them.
    $standard = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($name in $schema['events'].Keys) {
        if ($template['events'].Contains($name) -and (Get-PlaytestDefinitionKey $schema['events'][$name]) -ceq (Get-PlaytestDefinitionKey $template['events'][$name])) { [void]$standard.Add($name) }
    }
    # Events drawn on heat maps: the template's, in its order; with -Schema, every event with a level and x, y numbers.
    $placed = if ($SchemaFile) {
        @(foreach ($name in $schema['events'].Keys) {
            $fields = $schema['events'][$name]['fields']
            if ($fields.Contains('level') -and @('x', 'y' | Where-Object { $fields.Contains($_) -and $fields[$_]['kind'] -in 'number', 'integer' }).Count -eq 2 -and
                (-not $fields.Contains('z') -or $fields['z']['kind'] -in 'number', 'integer')) { $name }
        })
    } else { $script:PlaytestPlaced }
    # byEvent (with -Schema): per event its sessions, label values, flags and numbers, and the numbers per label value.
    $byEvent = [ordered]@{}
    if ($SchemaFile) {
        foreach ($name in $schema['events'].Keys) {
            $byEvent[$name] = @{ Count = 0; Sessions = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
                Labels = @{}; Flags = @{}; Numbers = @{}; Groups = @{} }
        }
    }
    $config = Read-PlaytestConfig $Info.ProjectDir
    $known = @($config.Levels.Keys)
    $read = Read-PlaytestBatches $SessionsDir
    if ($read.Batches.Count -eq 0) {
        $first = if ($read.Skipped.Count) { ": $($read.Skipped[0].file) is $($read.Skipped[0].reason)" } else { '' }
        Stop-GodotCi "No telemetry batches in $SessionsDir ($($read.Files) .json/.jsonl files, $($read.Skipped.Count) skipped)$first" 'no-playtest-sessions'
    }

    $seen = [System.Collections.Generic.HashSet[string]]::new()
    $seenInvalid = [System.Collections.Generic.HashSet[string]]::new()
    $sessions = [System.Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal)
    $builds = [System.Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal)
    $invalid = [System.Collections.Generic.List[object]]::new()
    $invalidCount = 0; $duplicates = 0; $other = 0; $counted = 0
    $reasons = [System.Collections.Generic.Dictionary[string, int]]::new([StringComparer]::Ordinal)      # why events did not fit
    $otherNames = [System.Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal)
    # Level ids are labels: Hub and hub are two levels.
    $levels = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
    foreach ($entry in $read.Batches) {
        $batch = $entry.Batch
        $session = $batch['session']
        [void]$sessions.Add($session)
        if ($batch['build'] -is [string]) { [void]$builds.Add($batch['build']) }
        foreach ($e in @($batch['events'] | Where-Object { $null -ne $_ })) {
            $name = if ($e -is [System.Collections.IDictionary]) { $e['event'] } else { $null }
            if (-not $name -or -not $schema['events'].Contains($name)) {
                $other++
                if ($name -is [string] -and $otherNames.Count -lt 20) { [void]$otherNames.Add($name) }
                continue
            }
            $definition = $schema['events'][$name]
            $problem = if ($e['v'] -ne $definition['v']) { "version $($e['v']); this report reads version $($definition['v'])" } else { Get-PlaytestEventProblem $definition $e['fields'] }
            if ($problem) {
                # Sent twice counts once here too, apart from the valid ones: a bad event must not hide a good one of its seq.
                if ($null -ne $e['seq'] -and -not $seenInvalid.Add("$session|$($e['seq'])")) { $duplicates++; continue }
                $invalidCount++
                # Counted without the value, which differs from event to event; invalid[] has it.
                $reason = "${name}: $($problem -replace '(?s)^(\S+) = .* does not fit ', '$1 does not fit ')"
                $reasons[$reason] = 1 + $(if ($reasons.ContainsKey($reason)) { $reasons[$reason] } else { 0 })
                if ($invalid.Count -lt 20) { $invalid.Add([ordered]@{ file = $entry.File; session = $session; event = $name; seq = $e['seq']; reason = $problem }) }
                continue
            }
            # A batch sent twice (no answer, then a retry) must not count twice: seq is unique within a session.
            if ($null -ne $e['seq'] -and -not $seen.Add("$session|$($e['seq'])")) { $duplicates++; continue }
            $counted++
            $f = $e['fields']
            if ($SchemaFile) { Add-PlaytestEventTally $byEvent[$name] $definition $f $session }
            # Levels and heat maps are per level: an event without one is counted in byEvent alone.
            if (-not $definition['fields'].Contains('level')) { continue }
            $id = $f['level']
            if (-not $levels.ContainsKey($id)) {
                $levels[$id] = @{
                    Sessions = [System.Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal)
                    Deaths = @{}; Stuck = @{}; Times = [System.Collections.Generic.List[double]]::new(); Results = [ordered]@{ finished = 0; quit = 0; failed = 0 }
                    StuckSeconds = [System.Collections.Generic.List[double]]::new(); StayedSeconds = [System.Collections.Generic.List[double]]::new()
                    Items = [System.Collections.Generic.SortedDictionary[long, object]]::new()
                    Counts = @{}; Points = @{}
                }
            }
            $l = $levels[$id]
            [void]$l.Sessions.Add($session)
            $l.Counts[$name] = 1 + $(if ($l.Counts.Contains($name)) { $l.Counts[$name] } else { 0 })
            switch ($(if ($standard.Contains($name)) { $name } else { '' })) {
                'level_time' { $l.Times.Add([double]$f['seconds']); $l.Results[$f['result']]++ }
                'death' { $l.Deaths[$session] = 1 + $(if ($l.Deaths.Contains($session)) { $l.Deaths[$session] } else { 0 }) }
                'stuck' { $l.Stuck[$session] = 1 + $(if ($l.Stuck.Contains($session)) { $l.Stuck[$session] } else { 0 }); $l.StuckSeconds.Add([double]$f['seconds']) }
                'solved_but_stayed' { $l.StayedSeconds.Add([double]$f['seconds']) }
                'item_found' {
                    $item = [long]$f['item']
                    if (-not $l.Items.ContainsKey($item)) { $l.Items[$item] = [System.Collections.Generic.HashSet[string]]::new() }
                    [void]$l.Items[$item].Add($session)
                }
            }
            if ($name -cin $placed) {
                if (-not $l.Points.Contains($name)) { $l.Points[$name] = [System.Collections.Generic.List[double[]]]::new() }
                $l.Points[$name].Add([double[]]@([double]$f['x'], [double]$f['y'], $(if ($f.Contains('z')) { [double]$f['z'] } else { 0.0 })))
            }
        }
    }
    foreach ($s in $read.Skipped) { Write-CiLog "Skipped $($s.file): $($s.reason)" }
    $common = @($reasons.GetEnumerator() | Sort-Object -Property @{ Expression = 'Value'; Descending = $true }, Key | Select-Object -First 1)
    $why = if ($common.Count) { "most often $($common[0].Key) ($($common[0].Value) of $invalidCount)" } else { '' }
    # Nothing counted is not a playtest without stalls or deaths: the report would show empty levels and pass.
    if ($counted -eq 0) {
        Set-JsonField playtest ([ordered]@{ sessionsDir = $SessionsDir; files = $read.Files; batches = $read.Batches.Count; sessions = $sessions.Count; builds = @($builds); events = 0
            otherEvents = $other; invalidEvents = $invalidCount; invalid = @($invalid); skipped = @($read.Skipped) })
        $found = @(
            if ($invalidCount) { "$invalidCount did not fit $schemaName, $why" }
            if ($other) { "$other are not in it$(if ($otherNames.Count) { " ($(@($otherNames | Select-Object -First 5) -join ', '))" }): pass the game's own schema with -Schema" }
        )
        Stop-GodotCi "None of the events in $SessionsDir could be counted, so there is no report: $(if ($found.Count) { $found -join '; ' } else { "its $($read.Batches.Count) batch(es) hold no events" })" 'no-playtest-events'
    }
    $warnings = [System.Collections.Generic.List[string]]::new()
    if ($invalidCount) {
        $share = if ($invalidCount -gt $counted) { ', more than half: the figures describe only the rest' } else { '' }
        $warnings.Add("$invalidCount of $($invalidCount + $counted) playtest events did not fit $schemaName and were left out$share; $why")
        Write-CiLog "WARNING: $($warnings[0]) (playtest.invalid)"
    }
    # A tester whose file was cut short is missing from every figure below: said in the report, not only in the log.
    if ($read.Skipped.Count) {
        $names = @($read.Skipped | ForEach-Object { $_.file } | Select-Object -Unique)
        $more = if ($names.Count -gt 5) { " and $($names.Count - 5) more" } else { '' }
        $unread = "$($read.Skipped.Count) session file(s), line(s) or batch(es) could not be read and were left out, so testers or parts of their sessions may be missing: $(@($names | Select-Object -First 5) -join ', ')$more"
        $warnings.Add($unread)
        Write-CiLog "WARNING: $unread (playtest.skipped has the reasons)"
    }

    Import-HeatmapType
    $ResultsDir = [System.IO.Path]::GetFullPath($ResultsDir)
    $mapsDir = Join-Path $ResultsDir 'heatmaps'
    $earlierMaps = @(Get-EarlierHeatmaps $ResultsDir)
    Add-OutputGdignore $ResultsDir $Info.ProjectDir
    # The maps by file, written once every level is through and the report lists them: a run that stops before leaves the earlier
    # results whole, and one that is stopped later leaves no map the next run would not know as the kit's.
    $pictures = [ordered]@{}
    # File names taken so far, ignoring case as Windows and macOS do: level ids that differ only in case (Cave, cave) or
    # that make the same safe name (a b, a-b) would otherwise overwrite each other's maps.
    $mapStems = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $order = @(@($known | Where-Object { $levels.ContainsKey($_) }) + @(Get-OrdinalSorted @($levels.Keys | Where-Object { $_ -cnotin $known })))
    $levelResults = [System.Collections.Generic.List[object]]::new()
    $maps = [System.Collections.Generic.List[object]]::new()
    foreach ($id in $order) {
        $l = $levels[$id]
        $inLevel = @($l.Sessions)
        $deathsPer = [double[]]@($inLevel | ForEach-Object { if ($l.Deaths.Contains($_)) { $l.Deaths[$_] } else { 0 } })
        $stuckPer = [double[]]@($inLevel | ForEach-Object { if ($l.Stuck.Contains($_)) { $l.Stuck[$_] } else { 0 } })
        $countOf = { param($n) if ($l.Counts.Contains($n)) { $l.Counts[$n] } else { 0 } }
        $levelResults.Add([ordered]@{
            level = $id
            sessions = $inLevel.Count
            levelTime = [ordered]@{
                count = $l.Times.Count; median = Get-PlaytestMedian $l.Times.ToArray()
                min = if ($l.Times.Count) { [Math]::Round(($l.Times | Measure-Object -Minimum).Minimum, 2) } else { $null }
                max = if ($l.Times.Count) { [Math]::Round(($l.Times | Measure-Object -Maximum).Maximum, 2) } else { $null }
                finished = $l.Results['finished']; quit = $l.Results['quit']; failed = $l.Results['failed']
            }
            deaths = [ordered]@{ total = (& $countOf 'death'); medianPerSession = Get-PlaytestMedian $deathsPer; maxPerSession = [int]($deathsPer | Measure-Object -Maximum).Maximum }
            stuck = [ordered]@{
                total = (& $countOf 'stuck'); sessions = $l.Stuck.Count; medianPerSession = Get-PlaytestMedian $stuckPer
                medianSeconds = Get-PlaytestMedian $l.StuckSeconds.ToArray()
                maxSeconds = if ($l.StuckSeconds.Count) { [Math]::Round(($l.StuckSeconds | Measure-Object -Maximum).Maximum, 2) } else { $null }
            }
            revisits = (& $countOf 'revisit')
            solvedButStayed = [ordered]@{ total = (& $countOf 'solved_but_stayed'); medianSeconds = Get-PlaytestMedian $l.StayedSeconds.ToArray() }
            hints = (& $countOf 'hint_requested')
            items = @(foreach ($item in $l.Items.Keys) {
                [ordered]@{ item = $item; sessions = $l.Items[$item].Count; share = [Math]::Round($l.Items[$item].Count / [double]$inLevel.Count, 3) }
            })
        })

        # The grid: every map of a level shares it, so they can be laid over each other.
        $all = [System.Collections.Generic.List[double[]]]::new()
        foreach ($points in $l.Points.Values) { $all.AddRange($points) }
        if ($all.Count -eq 0) { continue }
        $lc = if ($config.Levels.Contains($id)) { $config.Levels[$id] } else { @{ Plane = $null; Cell = 0.0; Bounds = $null; Image = $null } }
        $plane = if ($lc.Plane) { $lc.Plane } elseif (@($all | Where-Object { $_[2] -ne 0 }).Count) { 'xz' } else { 'xy' }
        $vi = if ($plane -eq 'xz') { 2 } else { 1 }
        $size = if ($Cell -gt 0) { $Cell } elseif ($lc.Cell -gt 0) { $lc.Cell } elseif ($config.Cell -gt 0) { $config.Cell } elseif ($plane -eq 'xz') { 2.0 } else { 64.0 }
        if ($lc.Bounds) {
            $u0 = $lc.Bounds[0]; $v0 = $lc.Bounds[1]; $maxU = $lc.Bounds[2]; $maxV = $lc.Bounds[3]
            $cols = [Math]::Ceiling(($maxU - $u0) / $size); $rows = [Math]::Ceiling(($maxV - $v0) / $size)
        } else {
            $c0 = [Math]::Floor((($all | ForEach-Object { $_[0] }) | Measure-Object -Minimum).Minimum / $size)
            $c1 = [Math]::Floor((($all | ForEach-Object { $_[0] }) | Measure-Object -Maximum).Maximum / $size)
            $r0 = [Math]::Floor((($all | ForEach-Object { $_[$vi] }) | Measure-Object -Minimum).Minimum / $size)
            $r1 = [Math]::Floor((($all | ForEach-Object { $_[$vi] }) | Measure-Object -Maximum).Maximum / $size)
            $cols = $c1 - $c0 + 1; $rows = $r1 - $r0 + 1
            $u0 = $c0 * $size; $v0 = $r0 * $size
        }
        # cols and rows are doubles until here: a tiny cell would overflow an [int] before this check could refuse it.
        if ($cols -gt 2048 -or $rows -gt 2048 -or $cols * $rows -gt 1048576) {
            Stop-GodotCi ("Level ${id}: a grid of $($cols.ToString('0', [cultureinfo]::InvariantCulture)) x $($rows.ToString('0', [cultureinfo]::InvariantCulture)) cells of $size is too large; set a larger cell (-HotspotCell, or cell in " +
                'playtest.json) or the bounds the level fills') 'invalid-playtest-config'
        }
        $cols = [int]$cols; $rows = [int]$rows
        $background = $null; $width = 0; $height = 0
        if ($lc.Image) {
            try { $background = [GodotCi.Png]::Decode([System.IO.File]::ReadAllBytes($lc.Image), [ref]$width, [ref]$height) }
            catch {
                $why = $_.Exception
                while ($why.InnerException) { $why = $why.InnerException }
                Stop-GodotCi "Level ${id}: cannot read $($lc.Image): $($why.Message)" 'invalid-playtest-config'
            }
        } else {
            $scale = [int][Math]::Max(1, [Math]::Min(16, [Math]::Floor(1024 / [Math]::Max($cols, $rows))))
            $width = $cols * $scale; $height = $rows * $scale
        }
        $stem = ConvertTo-SafeName $id
        if (-not $stem) { $stem = 'level' }
        $baseStem = $stem
        for ($n = 2; -not $mapStems.Add($stem); $n++) { $stem = "$baseStem-$n" }
        $missed = [System.Collections.Generic.List[string]]::new()   # events whose every place is outside the bounds
        foreach ($name in $placed) {
            if (-not $l.Points.Contains($name)) { continue }
            $counts = [int[]]::new($cols * $rows)
            $outside = 0
            foreach ($p in $l.Points[$name]) {
                $col = [int][Math]::Floor(($p[0] - $u0) / $size); $row = [int][Math]::Floor(($p[$vi] - $v0) / $size)
                if ($lc.Bounds) {
                    # The grid is whole cells, so it can reach past the bounds.
                    if ($p[0] -gt $maxU -or $p[$vi] -gt $maxV) { $outside++; continue }
                } else {
                    # The grid was made to hold every place; a cell such as 0.1 can round one at its edge to just outside.
                    $col = [Math]::Clamp($col, 0, $cols - 1); $row = [Math]::Clamp($row, 0, $rows - 1)
                }
                if ($col -lt 0 -or $col -ge $cols -or $row -lt 0 -or $row -ge $rows) { $outside++; continue }
                $counts[$row * $cols + $col]++
            }
            if ($lc.Bounds -and $outside -eq $l.Points[$name].Count) { $missed.Add("$name ($outside)") }
            $hot = @(for ($k = 0; $k -lt $counts.Length; $k++) { if ($counts[$k] -gt 0) { [pscustomobject]@{ Index = $k; Count = $counts[$k] } } }) |
                Sort-Object @{ Expression = 'Count'; Descending = $true }, @{ Expression = 'Index'; Descending = $false } | Select-Object -First 5
            # A screenshot shows exactly the bounds; without one the picture shows the whole grid, a square per cell.
            $view = if ($lc.Image) { $lc.Bounds } else { @($u0, $v0, ($u0 + $cols * $size), ($v0 + $rows * $size)) }
            $rgba = [GodotCi.Heatmap]::Render($counts, $cols, $rows, $u0, $v0, $size, $view[0], $view[1], $view[2], $view[3], $width, $height, $background, 0.65)
            $file = Join-Path $mapsDir "$stem.$name.png"
            $pictures[$file] = [GodotCi.Png]::Encode($rgba, $width, $height)
            $maps.Add([ordered]@{
                level = $id; event = $name; file = $file; width = $width; height = $height; background = $lc.Image
                plane = $plane; cell = $size; origin = @($u0, $v0); cols = $cols; rows = $rows
                count = $l.Points[$name].Count; outside = $outside; maxCount = [int]($counts | Measure-Object -Maximum).Maximum
                hotCells = @(foreach ($h in $hot) {
                    $col = $h.Index % $cols; $row = [int][Math]::Floor($h.Index / $cols)
                    [ordered]@{ col = $col; row = $row; count = $h.Count
                        from = @(($u0 + $col * $size), ($v0 + $row * $size)); to = @(($u0 + ($col + 1) * $size), ($v0 + ($row + 1) * $size)) }
                })
            })
        }
        if ($missed.Count) {
            $limits = @($lc.Bounds | ForEach-Object { $_.ToString([cultureinfo]::InvariantCulture) }) -join ', '
            $empty = "Level ${id}: every place of $($missed -join ', ') is outside its bounds in playtest.json ([$limits] on the $plane plane), so the heat map is empty; check bounds and plane"
            $warnings.Add($empty)
            Write-CiLog "WARNING: $empty"
        }
    }

    $unknown = @(if ($known.Count) { $order | Where-Object { $_ -cnotin $known } })
    if ($unknown.Count) { Write-CiLog "Levels not in playtest.json: $($unknown -join ', ') (a typo, or a level to add)" }
    $report = [ordered]@{
        sessionsDir = $SessionsDir; resultsDir = $ResultsDir; files = $read.Files; batches = $read.Batches.Count
        sessions = $sessions.Count; builds = @($builds); events = $counted; otherEvents = $other; duplicates = $duplicates
        invalidEvents = $invalidCount; invalid = @($invalid); skipped = @($read.Skipped); warnings = @($warnings); unknownLevels = $unknown
        levels = @($levelResults); heatmaps = @($maps)
    }
    if ($SchemaFile) {
        $report.schema = $SchemaFile
        $report.byEvent = @(foreach ($name in $byEvent.Keys) { ConvertTo-PlaytestEventSummary $name $schema['events'][$name] $byEvent[$name] })
    }
    $report.report = Join-Path $ResultsDir 'playtest.json'
    $report.summary = Join-Path $ResultsDir 'playtest.md'
    foreach ($map in $earlierMaps) { Remove-Item -LiteralPath $map -Force }
    New-Item -ItemType Directory -Force $mapsDir | Out-Null
    $report | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $report.report -Encoding utf8
    foreach ($map in $pictures.Keys) { [System.IO.File]::WriteAllBytes($map, $pictures[$map]) }
    Write-PlaytestSummary $report
    foreach ($lr in $levelResults) {
        Write-CiLog ("{0}: {1} session(s), level time median {2} s, deaths median {3} per session, {4} stall(s) in {5} session(s)" -f
            $lr.level, $lr.sessions, $(if ($null -ne $lr.levelTime.median) { $lr.levelTime.median } else { '-' }), $lr.deaths.medianPerSession, $lr.stuck.total, $lr.stuck.sessions)
    }
    if ($SchemaFile) {
        foreach ($be in $report.byEvent) { Write-CiLog "$($be.event): $($be.count) in $($be.sessions) session(s)" }
    }
    Write-CiLog "$($maps.Count) heat map(s) in $mapsDir; report in $($report.summary)"
    Set-JsonField playtest $report
}

# Label values kept per field in byEvent; the rest are counted under distinct and other.
$script:PlaytestTopValues = 50

# Adds one valid event to its byEvent tally.
function Add-PlaytestEventTally($Tally, $Definition, $Fields, [string]$Session) {
    $Tally.Count++
    [void]$Tally.Sessions.Add($Session)
    $labels = @()
    foreach ($field in $Definition['fields'].Keys) {
        $kind = $Definition['fields'][$field]['kind']
        $value = $Fields[$field]
        if ($kind -eq 'label') {
            if (-not $Tally.Labels.Contains($field)) { $Tally.Labels[$field] = [System.Collections.Generic.Dictionary[string, int]]::new([StringComparer]::Ordinal) }
            $Tally.Labels[$field][$value] = 1 + $(if ($Tally.Labels[$field].ContainsKey($value)) { $Tally.Labels[$field][$value] } else { 0 })
            $labels += , @($field, $value)
        } elseif ($kind -eq 'flag') {
            $Tally.Flags[$field] = $(if ($Tally.Flags.Contains($field)) { $Tally.Flags[$field] } else { 0 }) + [int]$value
        } else {
            if (-not $Tally.Numbers.Contains($field)) { $Tally.Numbers[$field] = [System.Collections.Generic.List[double]]::new() }
            $Tally.Numbers[$field].Add([double]$value)
        }
    }
    foreach ($pair in $labels) {
        $key = "$($pair[0])`n$($pair[1])"
        if (-not $Tally.Groups.Contains($key)) { $Tally.Groups[$key] = @{} }
        foreach ($field in $Definition['fields'].Keys) {
            if ($Definition['fields'][$field]['kind'] -notin 'number', 'integer') { continue }
            if (-not $Tally.Groups[$key].Contains($field)) { $Tally.Groups[$key][$field] = [System.Collections.Generic.List[double]]::new() }
            $Tally.Groups[$key][$field].Add([double]$Fields[$field])
        }
    }
}

function Get-PlaytestNumberSummary([double[]]$Values) {
    if ($null -eq $Values -or $Values.Count -eq 0) { return [ordered]@{ count = 0; median = $null; min = $null; max = $null } }
    $m = $Values | Measure-Object -Minimum -Maximum
    return [ordered]@{ count = $Values.Count; median = Get-PlaytestMedian $Values; min = [Math]::Round($m.Minimum, 2); max = [Math]::Round($m.Maximum, 2) }
}

# One byEvent[] entry. Label values: an allowed list in its order (with the values never seen), others by count then name,
# at most PlaytestTopValues of them. byLabel: each number's summary per label value, for the same values.
function ConvertTo-PlaytestEventSummary([string]$Name, $Definition, $Tally) {
    $labels = [ordered]@{}; $flags = [ordered]@{}; $numbers = [ordered]@{}; $byLabel = [ordered]@{}
    $numberFields = @($Definition['fields'].Keys | Where-Object { $Definition['fields'][$_]['kind'] -in 'number', 'integer' })
    foreach ($field in $Definition['fields'].Keys) {
        $kind = $Definition['fields'][$field]
        switch ($kind['kind']) {
            'label' {
                $seen = if ($Tally.Labels.Contains($field)) { $Tally.Labels[$field] } else { [System.Collections.Generic.Dictionary[string, int]]::new() }
                $values = if ($kind.Contains('allowed')) { @($kind['allowed']) } else {
                    # Names in ordinal order first, then a stable sort by count: the same order in every culture.
                    @(Get-OrdinalSorted @($seen.Keys) | Sort-Object -Stable -Descending { $seen[$_] })
                }
                $top = @($values | Select-Object -First $script:PlaytestTopValues)
                $shown = 0
                $entries = @(foreach ($v in $top) {
                    $n = if ($seen.ContainsKey($v)) { $seen[$v] } else { 0 }
                    $shown += $n
                    [ordered]@{ value = $v; count = $n; share = $(if ($Tally.Count) { [Math]::Round($n / [double]$Tally.Count, 3) } else { 0 }) }
                })
                $labels[$field] = [ordered]@{ distinct = $seen.Count; values = $entries; other = $Tally.Count - $shown }
                if ($numberFields.Count) {
                    $byLabel[$field] = @(foreach ($v in $top) {
                        $group = $Tally.Groups["$field`n$v"]
                        $per = [ordered]@{}
                        foreach ($nf in $numberFields) { $per[$nf] = Get-PlaytestNumberSummary $(if ($group -and $group.Contains($nf)) { $group[$nf].ToArray() } else { $null }) }
                        [ordered]@{ value = $v; numbers = $per }
                    })
                }
            }
            'flag' {
                $n = if ($Tally.Flags.Contains($field)) { $Tally.Flags[$field] } else { 0 }
                $flags[$field] = [ordered]@{ true = $n; share = $(if ($Tally.Count) { [Math]::Round($n / [double]$Tally.Count, 3) } else { 0 }) }
            }
            default { $numbers[$field] = Get-PlaytestNumberSummary $(if ($Tally.Numbers.Contains($field)) { $Tally.Numbers[$field].ToArray() } else { $null }) }
        }
    }
    return [ordered]@{ event = $Name; v = $Definition['v']; count = $Tally.Count; sessions = $Tally.Sessions.Count; labels = $labels; flags = $flags; numbers = $numbers; byLabel = $byLabel }
}

# playtest.md: the per-level table and the maps, for docs/playtests/<date>.md and for people.
function Write-PlaytestSummary($Report) {
    $show = { param($v) if ($null -eq $v) { '-' } else { "$v" } }
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add("# Playtest report")
    $lines.Add('')
    $lines.Add("$($Report.sessions) session(s), build(s) $(if ($Report.builds.Count) { $Report.builds -join ', ' } else { '-' }); $($Report.events) playtest events, $($Report.invalidEvents) invalid, $($Report.duplicates) duplicate(s).")
    foreach ($warning in $Report.warnings) { $lines.Add(''); $lines.Add("**Warning:** $warning.") }
    $lines.Add('')
    $lines.Add('| Level | Sessions | Level time median (s) | Finished / quit / failed | Deaths (median per session, max) | Stalls (sessions, median s, max s) | Revisits | Solved but stayed | Hints |')
    $lines.Add('|---|---|---|---|---|---|---|---|---|')
    foreach ($l in $Report.levels) {
        $lines.Add("| $($l.level) | $($l.sessions) | $(& $show $l.levelTime.median) | $($l.levelTime.finished) / $($l.levelTime.quit) / $($l.levelTime.failed) | $($l.deaths.total) ($(& $show $l.deaths.medianPerSession), $($l.deaths.maxPerSession)) | $($l.stuck.total) ($($l.stuck.sessions), $(& $show $l.stuck.medianSeconds), $(& $show $l.stuck.maxSeconds)) | $($l.revisits) | $($l.solvedButStayed.total) | $($l.hints) |")
    }
    foreach ($l in $Report.levels) {
        if (@($l.items).Count) {
            $lines.Add('')
            $lines.Add("Items found in $($l.level): $(@($l.items | ForEach-Object { "#$($_.item) $([Math]::Round($_.share * 100))%" }) -join ', ')")
        }
    }
    if ($Report.Contains('byEvent')) {
        $lines.Add('')
        $lines.Add("## Events ($([System.IO.Path]::GetFileName($Report.schema)))")
        $lines.Add('')
        $lines.Add('| Event | Count | Sessions | Labels | Numbers (median) |')
        $lines.Add('|---|---|---|---|---|')
        foreach ($be in $Report.byEvent) {
            $labelText = @(foreach ($field in $be.labels.Keys) {
                "${field}: " + (@($be.labels[$field].values | Select-Object -First 5 | ForEach-Object { "$($_.value) $([Math]::Round($_.share * 100))%" }) -join ', ')
            }) + @(foreach ($field in $be.flags.Keys) { "${field}: $([Math]::Round($be.flags[$field].share * 100))% true" })
            $numberText = @(foreach ($field in $be.numbers.Keys) { "${field} $(& $show $be.numbers[$field].median)" })
            $lines.Add("| $($be.event) | $($be.count) | $($be.sessions) | $(($labelText -join '; ') -replace '\|', '\|') | $($numberText -join ', ') |")
        }
    }
    if ($Report.heatmaps.Count) {
        $lines.Add('')
        $lines.Add('## Heat maps')
        foreach ($m in $Report.heatmaps) {
            $relative = [System.IO.Path]::GetRelativePath($Report.resultsDir, $m.file) -replace '\\', '/'
            $hot = @($m.hotCells | ForEach-Object { "($($_.from[0]), $($_.from[1])) x$($_.count)" }) -join ', '
            $lines.Add('')
            $lines.Add("$($m.level), $($m.event): $($m.count) event(s), hottest cells from $hot ($($m.plane), cell $($m.cell))")
            $lines.Add('')
            $lines.Add("![$($m.level) $($m.event)]($relative)")
        }
    }
    Set-Content -LiteralPath $Report.summary -Value $lines -Encoding utf8
}
