# Production content (#370, docs/plan.md): how much the first release needs, how much exists, what the slice measured it
# costs, and the milestones that build the rest.
#   The GDD's "## Content" table: Kind | How many the first release needs | Where | Priority | Built
#     Where: a glob of the files one unit is (levels/*.tscn), counted in the project; Built: a number, for what the kit
#     cannot count; Priority: must (default), should or could.
#   docs/MILESTONES.md in the template's format (its first line is the marker below): "## M<n> <name> - yyyy-mm-dd" sections
#     with "- <kind>: <count>" lines and one "Test:" line. A file without the marker is the game's own and is checked for
#     existence only, as before.
# Costs are in calendar days of the phase clocks: they answer "does it fit the timebox", not "how much effort".

$script:MilestonesMarker = '<!-- hyperdot milestones -->'
$script:ContentMinUnits = 3
$script:ContentFiles = @{}

# The project's files as paths relative to it with /, walked once per run: Find-ProjectFiles skips what is not the game's
# (.godot, .git, folders with a .gdignore), and add-ons and Godot's .import/.uid sidecars are not content either.
function Get-ContentFiles($Info) {
    $key = "$($Info.ProjectDir)"
    if (-not $script:ContentFiles.ContainsKey($key)) {
        $root = (Resolve-Path -LiteralPath $key).Path
        $script:ContentFiles[$key] = @(Find-ProjectFiles -Root $root -Filter '*' | ForEach-Object {
                [System.IO.Path]::GetRelativePath($root, $_.FullName) -replace '\\', '/' } |
            Where-Object { $_ -notmatch '^addons/' -and $_ -notmatch '\.(import|uid)$' })
    }
    return $script:ContentFiles[$key]
}

# Where docs/MILESTONES.md is: next to the project, as the GDD (Get-GddPath), or at the repository root, or by the plan.
function Get-MilestonesPath($Info) {
    $bases = [System.Collections.Generic.List[string]]::new()
    $bases.Add($Info.ProjectDir)
    $root = Get-GitRoot $Info.ProjectDir
    if ($root -and -not (Test-Path -LiteralPath (Join-Path $root '.gdignore'))) { $bases.Add($root) }
    $bases.Add((Split-Path (Split-Path (Get-PlanPath $Info))))
    foreach ($base in $bases) { $candidate = Join-Path $base 'docs/MILESTONES.md'; if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate } }
    return $null
}

function ConvertTo-ContentCount([string]$Text) {
    $value = 0
    if ($Text -and [int]::TryParse(($Text.Trim() -replace '^~', ''), [System.Globalization.NumberStyles]::Integer, [cultureinfo]::InvariantCulture, [ref]$value) -and $value -ge 0) { return $value }
    return $null
}

# The Content table's rows, with what the kit can count. Returns @{ Rows; Problems }.
function Read-GddContent($Info) {
    $rows = [System.Collections.Generic.List[object]]::new()
    $problems = [System.Collections.Generic.List[string]]::new()
    $path = Get-GddPath $Info
    if (-not $path) { return @{ Path = $null; Rows = @(); Problems = @() } }
    $table = Read-StyleTable $path 'Content'
    foreach ($row in $table) {
        $cell = { param([string]$Prefix) foreach ($key in $row.Keys) { if ("$key" -like "$Prefix*") { return "$($row[$key])".Trim() } }; return '' }
        $kind = & $cell 'Kind'
        if (-not $kind) { continue }
        $plannedText = & $cell 'How many'
        $planned = ConvertTo-ContentCount $plannedText
        if ($null -eq $planned) { $problems.Add("GDD line $($row.line): '$plannedText' is not a number of $kind"); continue }
        $priority = (& $cell 'Priority').ToLowerInvariant()
        if (-not $priority) { $priority = 'must' }
        if ($priority -notin 'must', 'should', 'could') { $problems.Add("GDD line $($row.line): priority '$priority' of $kind is must, should or could"); $priority = 'must' }
        $where = (& $cell 'Where').Trim('`')
        $builtCell = & $cell 'Built'
        $built = $null; $source = $null
        if ($where) {
            $pattern = ConvertTo-AssetPathRegex $where
            $built = @(Get-ContentFiles $Info | Where-Object { $_ -match $pattern }).Count
            $source = "files matching $where"
        } elseif ($builtCell) {
            $built = ConvertTo-ContentCount $builtCell
            if ($null -eq $built) { $problems.Add("GDD line $($row.line): Built '$builtCell' of $kind is not a number") } else { $source = 'the Built column' }
        }
        $rows.Add([ordered]@{ kind = $kind; planned = $planned; built = $built; priority = $priority; where = $(if ($where) { $where }); source = $source; line = $row.line })
    }
    return @{ Path = $path; Rows = @($rows); Problems = @($problems) }
}

# docs/MILESTONES.md: @{ Path; Templated; Milestones; Problems }. Templated is false for a file without the marker.
function Read-Milestones($Info) {
    $path = Get-MilestonesPath $Info
    $result = @{ Path = $path; Templated = $false; Milestones = @(); Problems = @(); Duplicates = @() }
    if (-not $path) { return $result }
    $lines = @(Get-Content -LiteralPath $path)
    $result.Templated = @($lines | Where-Object { $_.Trim() -eq $script:MilestonesMarker }).Count -gt 0
    if (-not $result.Templated) { return $result }
    $milestones = [System.Collections.Generic.List[object]]::new()
    $problems = [System.Collections.Generic.List[string]]::new()
    $duplicates = [System.Collections.Generic.List[string]]::new()
    $current = $null
    $dash = '[-–—]'
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $line = $lines[$i]
        if ($line -match '^##(?!#)\s*(?<id>M\d+)\b(?<rest>.*)$') {
            # "## M1 Name - 2027-01-15", "## M1 - 2027-01-15", "## M1 2027-01-15" or "## M1 Name 2027-01-15".
            $id = $Matches.id; $rest = $Matches.rest.Trim(); $name = ''; $dateText = $null
            if ($rest -match "^(?<name>.*?)\s+$dash\s+(?<date>\S+)$") { $name = $Matches.name; $dateText = $Matches.date }
            elseif ($rest -match "^(?:$dash\s*)?(?<date>\S+)$") { $dateText = $Matches.date }
            elseif ($rest -match '^(?<name>.+?)\s+(?<date>\d{4}-\d{1,2}-\d{1,2})$') { $name = $Matches.name; $dateText = $Matches.date }
            $date = [datetime]::MinValue
            if (-not $dateText -or -not [datetime]::TryParseExact($dateText, [string[]]@('yyyy-MM-dd', 'yyyy-M-d'), [cultureinfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$date)) {
                $problems.Add("MILESTONES.md line $($i + 1): '$($line.Trim())' has no date: write it as ## $id <name> - yyyy-mm-dd"); $current = $null; continue
            }
            # An id used again (#390): tasks are keyed on milestone and kind, so two M1 sections would write over each
            # other's tasks. The first one counts; the later one is reported and its lines are skipped.
            $first = @($milestones | Where-Object { $_.id -eq $id })
            if ($first.Count) {
                $problems.Add("MILESTONES.md line $($i + 1): $id is already the milestone at line $($first[0].line): give each milestone its own number (the lines under it are not counted until then)")
                $duplicates.Add("$($first[0].id)"); $current = $null; continue
            }
            $current = [ordered]@{ id = $id; name = $name.Trim(); date = $date.ToString('yyyy-MM-dd', [cultureinfo]::InvariantCulture); items = [System.Collections.Generic.List[object]]::new(); test = $null; line = $i + 1 }
            $milestones.Add($current)
        } elseif ($line -match '^#{1,2}(?!#)') { $current = $null }    # another section ends the milestone; ### headings inside it do not
        elseif ($current -and $line -match '^\s*(?:[-*]\s+)?\**Test\**:\s*(?<test>.+?)\s*$') { $current.test = $Matches.test }
        elseif ($current -and $line -match '^\s*[-*]\s+(?<kind>[^:]+?)\s*:\s*(?<count>[^\s,;(]+)') {
            # "- levels: 4", or with a note after the count: "- levels: 4 (forest)".
            $count = ConvertTo-ContentCount $Matches.count
            if ($null -eq $count) { $problems.Add("MILESTONES.md line $($i + 1): '$($Matches.count)' is not a number of $($Matches.kind.Trim())") }
            else {
                # The same kind twice in one milestone ("- levels: 1 (forest)", "- levels: 2 (caves)") is one task: the counts add up.
                $kind = $Matches.kind.Trim()
                $same = @($current.items | Where-Object { $_.kind -eq $kind })
                if ($same.Count) { $same[0].count += $count } else { $current.items.Add([ordered]@{ kind = $kind; count = $count }) }
            }
        }
    }    $result.Milestones = @($milestones | ForEach-Object { $_.items = @($_.items); $_ })
    $result.Problems = @($problems)
    $result.Duplicates = @($duplicates | Select-Object -Unique)
    return $result
}

# The "milestones" gate check: docs/MILESTONES.md exists; in the template's format it also has milestones 2 to 6 weeks
# apart, each with a Test line, that together cover the Content table's "must" counts. Returns @{ met; detail }.
function Get-MilestonesGate($Info) {
    $read = Read-Milestones $Info
    if (-not $read.Path) { return @{ met = $false; detail = 'No docs/MILESTONES.md yet: plan -Do init writes one from the template' } }
    if (-not $read.Templated) { return @{ met = $true; detail = "$($read.Path) is the game's own format, so only its existence is checked (add the line $($script:MilestonesMarker) to have its contents checked)" } }
    $issues = [System.Collections.Generic.List[string]]::new()
    foreach ($problem in $read.Problems) { $issues.Add($problem) }
    $milestones = @($read.Milestones)
    if (-not $milestones.Count) { $issues.Add('no milestones yet ("## M1 <name> - yyyy-mm-dd" sections)') }
    for ($i = 0; $i -lt $milestones.Count; $i++) {
        if (-not $milestones[$i].test) { $issues.Add("$($milestones[$i].id) has no Test: line (what a person or a bot plays end to end)") }
        if ($i -gt 0) {
            $gap = ([datetime]$milestones[$i].date - [datetime]$milestones[$i - 1].date).TotalDays
            if ($gap -lt 14 -or $gap -gt 42) { $issues.Add("$($milestones[$i - 1].id) to $($milestones[$i].id) is $gap days; milestones are 2 to 6 weeks apart") }
        }
    }
    $content = Read-GddContent $Info
    foreach ($row in @($content.Rows | Where-Object { $_.priority -eq 'must' })) {
        $covered = 0
        foreach ($m in $milestones) { foreach ($item in $m.items) { if ($item.kind -eq $row.kind) { $covered += $item.count } } }
        if ($covered -lt $row.planned) { $issues.Add("the milestones build $covered of the $($row.planned) $($row.kind) the GDD's Content table needs") }
    }
    if ($issues.Count) { return @{ met = $false; detail = ($issues -join '; ') } }
    return @{ met = $true; detail = $null }
}

# What the slice (and production so far) measured one unit of content costs, and what the rest needs, as a range.
function Get-ContentSizing($Plan, $Info, [datetime]$Now = [datetime]::UtcNow) {
    $content = Read-GddContent $Info
    $rows = @($content.Rows)
    $counted = @($rows | Where-Object { $null -ne $_.built })
    $built = [int](($counted | ForEach-Object { $_.built } | Measure-Object -Sum).Sum)
    $slice = @($Plan.phases | Where-Object id -eq 'vertical-slice')
    $production = @($Plan.phases | Where-Object id -eq 'production')
    $start = if ($slice.Count -and $slice[0].PSObject.Properties['startedAt'] -and $slice[0].startedAt) { ConvertTo-UtcTime $slice[0].startedAt } else { $null }
    $days = if ($start) { [math]::Round(($Now - $start).TotalDays, 1) } else { $null }
    $timebox = if ($production.Count -and $production[0].PSObject.Properties['timeboxWeeks']) { [double]$production[0].timeboxWeeks * 7 } else { $null }
    $productionStart = if ($production.Count -and $production[0].PSObject.Properties['startedAt'] -and $production[0].startedAt) { ConvertTo-UtcTime $production[0].startedAt } else { $null }
    $left = if ($null -ne $timebox) { [math]::Round($timebox - $(if ($productionStart) { ($Now - $productionStart).TotalDays } else { 0 }), 1) } else { $null }
    $remaining = { param([string[]]$Tiers) [int](($rows | Where-Object { $_.priority -in $Tiers } | ForEach-Object { [math]::Max(0, $_.planned - $(if ($null -ne $_.built) { $_.built } else { 0 })) } | Measure-Object -Sum).Sum) }
    $perUnit = if ($built -gt 0 -and $null -ne $days -and $days -gt 0) { $days / $built } else { $null }
    $project = {
        param([int]$Units)
        if ($null -eq $perUnit) { return $null }
        # A range: a small sample, and a first unit that may carry the systems' cost, make one number look surer than it is.
        $low = [math]::Round($Units * $perUnit * 0.67, 1); $high = [math]::Round($Units * $perUnit * 1.5, 1)
        [ordered]@{ units = $Units; daysLow = $low; daysHigh = $high
            fits = $(if ($null -eq $left) { $null } elseif ($high -le $left) { 'yes' } elseif ($low -le $left) { 'maybe' } else { 'no' }) }
    }
    $notes = [System.Collections.Generic.List[string]]::new()
    if (-not $rows.Count) { $notes.Add("The GDD has no Content table rows: list each kind of content and how many the first release needs") }
    foreach ($row in @($rows | Where-Object { $null -eq $_.built })) { $notes.Add("$($row.kind) is not counted: give it a Where glob or a Built number in the Content table") }
    if (-not $start) { $notes.Add('The vertical slice has not started, so there is no time to measure yet') }
    elseif ($built -lt $script:ContentMinUnits) { $notes.Add("Only $built unit(s) built: fewer than $($script:ContentMinUnits), so the rate is a rough guess; measure again after the first milestone") }
    return [ordered]@{
        gdd = $content.Path; problems = @($content.Problems); kinds = @($rows)
        measuredFrom = $(if ($start) { $start.ToString('o') }); calendarDays = $days; unitsBuilt = $built
        daysPerUnit = $(if ($null -ne $perUnit) { [math]::Round($perUnit, 1) }); productionDaysLeft = $left
        must = & $project (& $remaining @('must')); all = & $project (& $remaining @('must', 'should', 'could'))
        lowConfidence = $built -lt $script:ContentMinUnits; notes = @($notes)
    }
}

# Must content short of its planned count, from the Content table: holds production.content open (counts never pass it).
function Get-ContentShortfall($Info) {
    $content = Read-GddContent $Info
    return @($content.Rows | Where-Object { $_.priority -eq 'must' -and $null -ne $_.built -and $_.built -lt $_.planned } |
        ForEach-Object { "$($_.built) of $($_.planned) $($_.kind)" })
}
