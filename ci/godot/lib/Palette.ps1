# The palette check of `shot`: how much of each screenshot is drawn in colours outside the palette in docs/STYLE.md, to
# catch palette bloat. The pixels are read by tools/Palette.cs, compiled into this session (no Godot, no display, the
# same on Windows and Linux); the method and its numbers are in docs/art.md.

# The share of the picture an off-palette colour (with the colours within the tolerance of it) must cover to count, in
# percent: 0.1% is a 45x45 px patch at 1920x1080. Smaller ones are listed, but only as scattered pixels.
$script:PaletteMinColourPercent = 0.1

function Import-PaletteCheck {
    if (-not ('GodotCi.PaletteCheck' -as [type])) { Add-Type -Path (Join-Path $PSScriptRoot '../tools/Palette.cs') }
}

# Every #RRGGBB in the table rows under "## Palette" (templates/STYLE.md); several in one cell are a ramp. Returns source
# (the file, or $null), colours (upper-case, without duplicates) and problem ($null when the palette can be checked).
function Read-StylePalette([string]$Path) {
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) {
        return [ordered]@{ source = $null; colours = @(); problem = 'the project has no docs/STYLE.md (the look skill writes it, with a Palette table of #RRGGBB colours)' }
    }
    $colours = [System.Collections.Generic.List[string]]::new()
    $inPalette = $false; $found = $false
    foreach ($line in @(Get-Content -LiteralPath $Path)) {
        if ($line -match '^##\s+(?<heading>.+?)\s*$') {
            $inPalette = $Matches.heading -match '^Palette\b'
            if ($inPalette) { $found = $true }
            continue
        }
        if ($line -match '^#\s') { $inPalette = $false; continue }
        if (-not $inPalette -or $line -notmatch '^\s*\|') { continue }
        foreach ($match in [regex]::Matches($line, '(?<![0-9A-Za-z&])#(?<hex>[0-9A-Fa-f]{6})(?:[0-9A-Fa-f]{2})?(?![0-9A-Za-z])')) {
            $hex = '#' + $match.Groups['hex'].Value.ToUpperInvariant()
            if (-not $colours.Contains($hex)) { $colours.Add($hex) }
        }
    }
    $problem = if (-not $found) { "$Path has no '## Palette' section" }
        elseif ($colours.Count -eq 0) { "the Palette table in $Path has no #RRGGBB colours" }
        else { $null }
    return [ordered]@{ source = $Path; colours = @($colours); problem = $problem }
}

# The cells of one Markdown table row, trimmed; $null for a separator row (|---|:---:|).
function Split-StyleTableRow([string]$Line) {
    $cells = @($Line.Trim().Trim('|') -split '\|' | ForEach-Object { $_.Trim() })
    if (@($cells | Where-Object { $_ -notmatch '^:?-{2,}:?$' }).Count -eq 0) { return $null }
    return , $cells
}

# The rows of the table under "## <Heading>" in STYLE.md: a list of ordered dictionaries keyed by the header row's
# column names, each with its line number. Empty when the section or its table is missing.
function Read-StyleTable([string]$Path, [string]$Heading) {
    $rows = [System.Collections.Generic.List[object]]::new()
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return , $rows }
    $inSection = $false; $header = $null; $number = 0
    foreach ($line in @(Get-Content -LiteralPath $Path)) {
        $number++
        if ($line -match '^#{1,2}\s+(?<heading>.+?)\s*$') { $inSection = $Matches.heading -match "^$([regex]::Escape($Heading))\b"; $header = $null; continue }
        if (-not $inSection -or $line -notmatch '^\s*\|') { continue }
        $cells = Split-StyleTableRow $line
        if ($null -eq $cells) { continue }
        if ($null -eq $header) { $header = $cells; continue }
        $row = [ordered]@{ line = $number }
        for ($i = 0; $i -lt $header.Count; $i++) { $row[$header[$i]] = $(if ($i -lt $cells.Count) { $cells[$i] } else { '' }) }
        $rows.Add($row)
    }
    return , $rows
}

# The Palette table as rows (docs/art-checks.md section 2): group (the Group column; "default" without one or when the
# cell is empty), role, colours (each with its name: the word before it in the cell, the role for a single colour, or
# its position in a ramp) and use. Returns source, rows, groups (in table order) and problem, as Read-StylePalette.
function Read-StylePaletteRows([string]$Path) {
    $flat = Read-StylePalette $Path
    $result = [ordered]@{ source = $flat.source; rows = @(); groups = @(); problem = $flat.problem }
    if ($flat.problem) { return $result }
    $groups = [System.Collections.Generic.List[string]]::new()
    $result.rows = @(foreach ($row in (Read-StyleTable $Path 'Palette')) {
        $group = if ($row.Contains('Group') -and $row['Group']) { $row['Group'] } else { 'default' }
        $role = if ($row.Contains('Role')) { $row['Role'] } else { '' }
        # The Colour column (or Color), else every cell, as Read-StylePalette reads them.
        $colourCell = foreach ($key in 'Colour', 'Color', 'Colours', 'Colors') { if ($row.Contains($key)) { $row[$key]; break } }
        if ($null -eq $colourCell) { $colourCell = (@($row.Keys | Where-Object { $_ -ne 'line' } | ForEach-Object { $row[$_] }) -join ' ') }
        $found = @([regex]::Matches($colourCell, '(?:(?<name>[A-Za-z][A-Za-z0-9_-]*)\s+)?(?<![0-9A-Za-z&])#(?<hex>[0-9A-Fa-f]{6})(?:[0-9A-Fa-f]{2})?(?![0-9A-Za-z])'))
        if ($found.Count -eq 0) { continue }
        $index = 0
        $colours = @(foreach ($m in $found) {
            $index++
            $name = if ($m.Groups['name'].Success) { $m.Groups['name'].Value } elseif ($found.Count -eq 1 -and $role -and $role -ne 'ramp') { $role } else { "$index" }
            [ordered]@{ name = $name; hex = '#' + $m.Groups['hex'].Value.ToUpperInvariant() }
        })
        if (-not $groups.Contains($group)) { $groups.Add($group) }
        [ordered]@{ group = $group; role = $role; colours = $colours; use = $(if ($row.Contains('Use')) { $row['Use'] } else { '' }); line = $row.line }
    })
    $result.groups = @($groups)
    return $result
}

# The colours a picture of one group is checked against: the group's and UI's (docs/art-checks.md section 3). Without a
# group, UI and default. A table with no Group column is all default, so every colour counts, as before groups.
function Get-StylePaletteColours($Palette, [string]$Group) {
    $wanted = @('UI', $(if ($Group) { $Group } else { 'default' }))
    if (@($Palette.groups).Count -le 1 -and @($Palette.groups) -contains 'default') { $wanted += 'default' }
    $colours = [System.Collections.Generic.List[string]]::new()
    foreach ($row in $Palette.rows) {
        if ($row.group -notin $wanted) { continue }
        foreach ($c in $row.colours) { if (-not $colours.Contains($c.hex)) { $colours.Add($c.hex) } }
    }
    return @($colours)
}

# The palette group art.json maps a scene to (its "groups": scene glob -> group, the first glob that matches), or $null.
function Get-ArtSceneGroup([string]$ProjectDir, [string]$Scene) {
    $file = Join-Path $ProjectDir 'art.json'
    if (-not (Test-Path -LiteralPath $file)) { return $null }
    try { $art = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json -AsHashtable }
    catch { Stop-GodotCi "art.json is not valid JSON: $($_.Exception.Message)" 'invalid-arguments' }
    if ($art -isnot [System.Collections.IDictionary] -or -not $art.Contains('groups')) { return $null }
    if ($art['groups'] -isnot [System.Collections.IDictionary]) { Stop-GodotCi 'art.json: "groups" maps scene globs to palette groups, as an object' 'invalid-arguments' }
    $path = ("$Scene" -replace '^res://', '' -replace '\\', '/').TrimStart('/')
    foreach ($glob in $art['groups'].Keys) {
        if ($path -match (ConvertTo-AssetPathRegex "$glob")) { return "$($art['groups'][$glob])" }
    }
    return $null
}

# The Grading table (docs/art-checks.md section 2): one row per setting a check compares, by group. Allowed is parsed
# into kind (range, oneOf, flag, colour, or group with the palette group in palette) and its values. Returns rows and problems (each with its line).
function Read-StyleGrading([string]$Path) {
    $result = [ordered]@{ rows = @(); problems = @() }
    $problems = [System.Collections.Generic.List[string]]::new()
    $result.rows = @(foreach ($row in (Read-StyleTable $Path 'Grading')) {
        $setting = if ($row.Contains('Setting')) { $row['Setting'] } else { '' }
        $allowed = if ($row.Contains('Allowed')) { $row['Allowed'] } else { '' }
        if (-not $setting -and -not $allowed) { continue }
        $where = "Grading table line $($row.line)"
        if ($setting -notmatch '^[A-Z][A-Za-z0-9]*\.[a-z_][a-z0-9_]*$' -and $setting -notmatch '^Shader:[A-Za-z0-9_.-]+\.[A-Za-z_][A-Za-z0-9_]*$') {
            $problems.Add("${where}: '$setting' is not <Godot class>.<property> or Shader:<shader file>.<uniform>"); continue
        }
        $rule = $null
        $number = '-?[0-9]+(?:\.[0-9]+)?'
        if ($allowed -match "^(?<a>$number)\s+to\s+(?<b>$number)$") {
            $a = [double]::Parse($Matches.a, [cultureinfo]::InvariantCulture); $b = [double]::Parse($Matches.b, [cultureinfo]::InvariantCulture)
            if ($a -gt $b) { $problems.Add("${where}: '$allowed' runs from high to low"); continue }
            $rule = [ordered]@{ kind = 'range'; min = $a; max = $b }
        } elseif ($allowed -match '^one of\s+(?<v>.+)$') {
            $rule = [ordered]@{ kind = 'oneOf'; values = @($Matches.v -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
        } elseif ($allowed -in 'on', 'off') {
            $rule = [ordered]@{ kind = 'flag'; value = ($allowed -eq 'on') }
        } elseif ($allowed -match '^#(?<hex>[0-9A-Fa-f]{6})$') {
            $rule = [ordered]@{ kind = 'colour'; value = '#' + $Matches.hex.ToUpperInvariant() }
        } elseif ($allowed -match '^group\s+(?<g>.+)$') {
            $rule = [ordered]@{ kind = 'group'; palette = $Matches.g.Trim() }
        } else {
            $problems.Add("${where}: '$allowed' is not 'a to b', 'one of x, y', 'on', 'off', '#RRGGBB' or 'group <name>'"); continue
        }
        $rule['group'] = $(if ($row.Contains('Group') -and $row['Group']) { $row['Group'] } else { 'default' })
        $rule['setting'] = $setting
        $rule['line'] = $row.line
        $rule
    })
    $result.problems = @($problems)
    return $result
}

# One screenshot against the palette: the shares on the palette, in blends of two palette colours, off it (colours that
# cover at least $script:PaletteMinColourPercent each) and scattered (smaller ones), the largest off-palette colours, and
# <name>.palette.png with the counted pixels in magenta when there are any.
function Measure-ShotPalette([string]$File, [string[]]$Colours, [double]$Tolerance, [string]$MarkFile, $Image) {
    Import-PaletteCheck
    $palette = [int[]]@($Colours | ForEach-Object { [Convert]::ToInt32($_.Substring(1), 16) })
    # The picture pass in shot hands the decoded picture over, so it is read once.
    $image = if ($Image) { $Image } else { [GodotCi.PngImage]::Read($File) }
    $result = [GodotCi.PaletteCheck]::Analyze($image, $palette, $Tolerance, $script:PaletteMinColourPercent, 5, $MarkFile)
    return [ordered]@{
        offPalettePercent = $result.OffPalettePercent
        scatteredPercent = $result.ScatteredPercent
        blendPercent = $result.BlendPercent
        onPalettePercent = $result.OnPalettePercent
        offPaletteColours = $result.OffPaletteColourCount
        distinctColours = $result.DistinctColours
        colours = @(foreach ($colour in $result.Colours) {
            [ordered]@{ hex = $colour.Hex; percent = $colour.Percent; counted = $colour.Counted; nearest = $colour.Nearest; deltaE = $colour.DeltaE }
        })
        image = $result.Image
    }
}
