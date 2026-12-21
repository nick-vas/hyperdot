# The palette check of `shot`: how much of each screenshot is drawn in colours outside the palette in docs/STYLE.md, to
# catch palette bloat. The pixels are read by tools/Palette.cs, compiled into this session (no Godot, no display, the
# same on Windows and Linux); the method and its numbers are in docs/art.md.

# The share of the picture an off-palette colour (with the colours within the tolerance of it) must cover to count, in
# percent: 0.1% is a 45x45 px patch at 1920x1080. Smaller ones are listed, but only as scattered pixels.
$script:PaletteMinColourPercent = 0.1

function Import-PaletteCheck {
    if (-not ('GodotCi.PaletteCheck' -as [type])) { Add-Type -Path (Join-Path $PSScriptRoot '../tools/Palette.cs') }
    # A PowerShell session that compiled an older Palette.cs keeps it: types cannot be loaded twice.
    if (-not ('GodotCi.SpriteCheck' -as [type]) -or -not ('GodotCi.PictureValues' -as [type]) -or -not ('GodotCi.PictureDiff' -as [type]) -or -not ('GodotCi.TextureStats' -as [type]) -or -not ('GodotCi.Silhouettes' -as [type]) -or -not ('GodotCi.OptionSheet' -as [type])) { throw 'This PowerShell session has an older ci/godot/tools/Palette.cs loaded (from before the kit was updated); start a new pwsh and run the command again' }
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
        $rule['allowed'] = $allowed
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

# The values a Grading row names, in one picture's look (shot.gd's <name>.look.json): Values, a list of @{ where; value }, and
# Missing, true when an object of that class is there but has no such value (a misspelt or unrecorded property); $null when
# shot does not record that kind of setting. Environment.<p>, CameraAttributes(Practical|Physical).<p>, a light class
# (Light3D and Light2D take every light of their family), CanvasModulate.<p>, and Shader:<file name>.<uniform> for a shader on
# a Control covering the screen.
function Get-LookSettingValues($Look, [string]$Setting) {
    $result = [pscustomobject]@{ Values = [System.Collections.Generic.List[object]]::new(); Missing = $false }
    $add = {
        param($Where, $Bag, [string]$Name)
        if ($Bag -and $Bag.PSObject.Properties[$Name]) { $result.Values.Add([pscustomobject]@{ where = $Where; value = $Bag.$Name }) } else { $result.Missing = $true }
    }
    if ($Setting -match '^Shader:(?<shader>.+)\.(?<uniform>[^.]+)$') {
        foreach ($shader in @($Look.shaders)) { if ($shader.shader -eq $Matches.shader) { & $add "$($shader.path) ($($shader.file))" $shader.uniforms $Matches.uniform } }
        return $result
    }
    $class, $property = $Setting -split '\.', 2
    switch -Regex ($class) {
        '^Environment$' { if ($Look.environment) { & $add $Look.environment.source $Look.environment.values $property } }
        '^CameraAttributes(Practical|Physical)?$' {
            if ($Look.cameraAttributes -and ($class -eq 'CameraAttributes' -or $class -eq $Look.cameraAttributes.class)) { & $add $Look.cameraAttributes.class $Look.cameraAttributes.values $property }
        }
        '^(Light3D|Light2D|DirectionalLight3D|OmniLight3D|SpotLight3D|AreaLight3D|DirectionalLight2D|PointLight2D)$' {
            foreach ($light in @($Look.lights)) {
                $family = ($class -eq 'Light3D' -and $light.class -like '*3D') -or ($class -eq 'Light2D' -and $light.class -like '*2D')
                if ($family -or $light.class -eq $class) { & $add "$($light.path) ($($light.class))" $light.values $property }
            }
        }
        '^CanvasModulate$' { foreach ($m in @($Look.canvasModulate)) { & $add $m.path $m.values $property } }
        # Global illumination and reflection probes (#407, #408), the sky and the project's settings; a look recorded before them has none.
        '^(LightmapGI|VoxelGI|ReflectionProbe)$' {
            if (-not $Look.PSObject.Properties['gi']) { return $null }
            foreach ($node in @($Look.gi)) { if ($node.class -eq $class) { & $add "$($node.path) ($($node.class))" $node.values $property } }
        }
        # FogVolume nodes (#411): each one's values with its FogMaterial's, and count, how many the picture has.
        '^FogVolume$' {
            if (-not $Look.PSObject.Properties['fogVolumes']) { return $null }
            if ($property -eq 'count') { & $add 'FogVolume nodes' ([pscustomobject]@{ count = @($Look.fogVolumes).Count }) 'count' }
            else { foreach ($node in @($Look.fogVolumes)) { & $add "$($node.path) (FogVolume)" $node.values $property } }
        }
        '^(Physical|Panorama|Procedural)?SkyMaterial$' {
            if (-not $Look.PSObject.Properties['sky']) { return $null }
            if ($Look.sky -and ($class -eq 'SkyMaterial' -or $class -eq $Look.sky.class)) { & $add $Look.sky.class $Look.sky.values $property }
        }
        '^Project$' {
            if (-not $Look.PSObject.Properties['project'] -or -not $Look.project) { return $null }
            # A look recorded before a setting was added (#408) does not have it: unrecorded, not a failed row.
            if (-not $Look.project.values.PSObject.Properties[$property]) { return $null }
            & $add 'project.godot' $Look.project.values $property
        }
        default { return $null }
    }
    return $result
}

# Whether one recorded value is allowed by a Grading rule (Read-StyleGrading): numbers in range, a name in the list, a flag,
# a colour within the tolerance (CIEDE2000) of the one given or of a colour of the palette group named.
function Test-LookValue($Rule, $Value, $StyleRows, [double]$Tolerance) {
    switch ($Rule.kind) {
        'range' { return ($Value -is [double] -or $Value -is [long] -or $Value -is [int] -or $Value -is [decimal]) -and [double]$Value -ge $Rule.min - 1e-6 -and [double]$Value -le $Rule.max + 1e-6 }
        'oneOf' {
            # Numbers as numbers (1.0 is one of 1, 2), names without case (filmic, Filmic).
            $number = 0.0
            $numeric = ($Value -is [double] -or $Value -is [long] -or $Value -is [int])
            return @($Rule.values | Where-Object {
                if ($numeric -and [double]::TryParse($_, [System.Globalization.NumberStyles]::Float, [cultureinfo]::InvariantCulture, [ref]$number)) { [math]::Abs($number - [double]$Value) -lt 1e-6 }
                else { $_ -eq "$Value" }
            }).Count -gt 0
        }
        'flag' { return $Value -is [bool] -and $Value -eq $Rule.value }
        { $_ -in 'colour', 'group' } {
            # #RRGGBBAA (a translucent colour) is compared by its RGB.
            if ("$Value" -notmatch '^#[0-9A-Fa-f]{6}([0-9A-Fa-f]{2})?$') { return $false }
            $targets = if ($Rule.kind -eq 'colour') { @($Rule.value) } else {
                @($StyleRows.rows | Where-Object { $_.group -eq $Rule.palette } | ForEach-Object { $_.colours } | ForEach-Object { $_.hex }) }
            Import-PaletteCheck
            $seen = [GodotCi.ColorMath]::FromRgb([Convert]::ToInt32("$Value".Substring(1), 16))
            foreach ($hex in $targets) {
                if ([GodotCi.ColorMath]::DeltaE2000($seen, [GodotCi.ColorMath]::FromRgb([Convert]::ToInt32($hex.Substring(1), 16))) -le $Tolerance) { return $true }
            }
            return $false
        }
    }
    return $false
}

# The Grading rows that apply to a picture of palette group $Group: that group's rows, and the default rows for the settings
# the group does not set itself.
function Get-GradingRowsFor($Grading, [string]$Group) {
    $own = @($Grading.rows | Where-Object { $Group -and $_.group -eq $Group })
    $ownSettings = @($own | ForEach-Object { $_.setting })
    return @($own) + @($Grading.rows | Where-Object { $_.group -eq 'default' -and $_.setting -notin $ownSettings })
}

# Each picture's look against the Grading table: checks[] per shot (setting, allowed, line, values with where they came
# from, ok), the settings shot does not record, and problems: a value outside its row, and a setting whose set of values
# differs between scenes of one palette group (an area is meant to look one way; two lights of one colour and one light of
# it are the same). $Shots carry file, scene, locale, look (the parsed look.json) and group; give the project's own
# locale only, as the look does not change with the language.
function Compare-ShotLook([object[]]$Shots, $Grading, $StyleRows, [double]$Tolerance) {
    $problems = [System.Collections.Generic.List[string]]::new()
    $unrecorded = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $perShot = @(foreach ($shot in $Shots) {
        $checks = @(foreach ($rule in (Get-GradingRowsFor $Grading $shot.group)) {
            $lookup = Get-LookSettingValues $shot.look $rule.setting
            if ($null -eq $lookup) { [void]$unrecorded.Add($rule.setting); continue }
            $found = @($lookup.Values)
            if ($lookup.Missing -and $found.Count -eq 0) { [void]$unrecorded.Add($rule.setting) }
            $bad = @($found | Where-Object { -not (Test-LookValue $rule $_.value $StyleRows $Tolerance) })
            foreach ($b in $bad) {
                $problems.Add("$(Split-Path $shot.file -Leaf): $($rule.setting) is $($b.value) ($($b.where)); the Grading table allows $($rule.allowed) (line $($rule.line))")
            }
            [ordered]@{ setting = $rule.setting; allowed = $rule.allowed; line = $rule.line; values = @($found | ForEach-Object { [ordered]@{ where = $_.where; value = $_.value } })
                ok = ($found.Count -gt 0 -and $bad.Count -eq 0) }
        })
        [pscustomobject]@{ Shot = $shot; Checks = $checks }
    })
    # One area, one look: the same setting with different values in two scenes of a group (the project's own locale only).
    $byGroup = @($perShot | Where-Object { $_.Shot.group } | Group-Object { $_.Shot.group })
    foreach ($g in $byGroup) {
        $scenes = @($g.Group | Group-Object { $_.Shot.scene } | ForEach-Object { $_.Group[0] })
        if ($scenes.Count -lt 2) { continue }
        foreach ($setting in @($scenes | ForEach-Object { $_.Checks } | ForEach-Object { $_.setting } | Sort-Object -Unique)) {
            $seen = @(foreach ($s in $scenes) {
                foreach ($c in @($s.Checks | Where-Object { $_.setting -eq $setting })) {
                    [pscustomobject]@{ scene = $s.Shot.scene; value = (@($c.values | ForEach-Object { "$($_.value)" } | Sort-Object -Unique) -join ', ') }
                }
            })
            if (@($seen | Where-Object { $_.value } | ForEach-Object value | Sort-Object -Unique).Count -gt 1) {
                $problems.Add("$setting differs between scenes of $($g.Name): $(@($seen | ForEach-Object { "$($_.scene) $($_.value)" }) -join '; ')")
            }
        }
    }
    return [pscustomobject]@{ Shots = $perShot; Problems = @($problems); Unrecorded = @($unrecorded | Sort-Object) }
}


# The palette command (#332, docs/art-checks.md section 8): from STYLE.md's Palette table, one .gpl (GIMP's format, which
# Aseprite also opens) and one .hex (Lospec's) per group, a GDScript `class_name Palette` script and, in a C# project, a C#
# Palette class, each with one nested class per group and one constant per colour (Palette.Area1.Dark). A file is
# rewritten only when the table changed it; a file edited since the kit wrote it is reported and left alone. What the kit
# wrote is remembered in .palette-files.json next to them.
function ConvertTo-PaletteIdentifier([string]$Text, [string]$Fallback) {
    $words = @([regex]::Matches($Text, '[\p{L}\p{N}]+') | ForEach-Object { $_.Value })
    $name = (@($words | ForEach-Object { $_.Substring(0, 1).ToUpperInvariant() + $_.Substring(1) }) -join '')
    if (-not $name) { $name = $Fallback }
    if ($name -match '^\d') { $name = "$Fallback$name" }
    return $name
}

# CONSTANT_CASE, as GDScript names constants: no class or built-in type is written that way.
function ConvertTo-PaletteConstant([string]$Text, [string]$Fallback) {
    $words = @([regex]::Matches($Text, '[\p{L}\p{N}]+') | ForEach-Object { $_.Value.ToUpperInvariant() })
    $name = $words -join '_'
    if (-not $name) { $name = $Fallback.ToUpperInvariant() }
    if ($name -match '^\d') { $name = "$($Fallback.ToUpperInvariant())_$name" }
    return $name
}

# The names a generated class must not take: Godot's classes, built-in types and singletons (ci/godot/godot-names.txt), and
# the game's own global classes (class_name in GDScript, class names in C#).
function Get-PaletteReservedNames([string]$ProjectDir) {
    $reserved = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($line in [System.IO.File]::ReadLines((Join-Path $PSScriptRoot '../godot-names.txt'))) { if ($line -and -not $line.StartsWith('#')) { [void]$reserved.Add($line.Trim()) } }
    foreach ($file in @(Find-ProjectFiles -Root $ProjectDir -Filter '*.gd') + @(Find-ProjectFiles -Root $ProjectDir -Filter '*.cs')) {
        $first = [System.IO.File]::ReadLines($file.FullName) | Select-Object -First 1
        if ("$first" -match 'Generated by hyperdot palette') { continue }
        $pattern = if ($file.Extension -eq '.cs') { '\b(class|struct|enum|interface)\s+(?<n>\w+)' } else { '(?m)^class_name\s+(?<n>\w+)' }
        foreach ($m in [regex]::Matches([System.IO.File]::ReadAllText($file.FullName), $pattern)) { [void]$reserved.Add($m.Groups['n'].Value) }
    }
    return , $reserved
}

function Get-PaletteFileContents($Rows, [string]$Source, [bool]$IsCSharp, $Reserved) {
    $inv = [cultureinfo]::InvariantCulture
    $files = [ordered]@{}
    $groups = [ordered]@{}
    foreach ($row in $Rows.rows) {
        if (-not $groups.Contains($row.group)) { $groups[$row.group] = [System.Collections.Generic.List[object]]::new() }
        $isRamp = $row.role -match '^ramp$'
        foreach ($colour in $row.colours) {
            # A colour by its role; a shade of a ramp by its own name (Dark), or with its role when the row has one (Stone Dark),
            # and a numbered shade with its role (Ramp 1).
            $label = if ($row.colours.Count -le 1) { $row.role }
                elseif ($colour.name -match '^\d+$') { "$($row.role) $($colour.name)" }
                elseif ($isRamp) { $colour.name } else { "$($row.role) $($colour.name)" }
            $groups[$row.group].Add([pscustomobject]@{ Label = $label; Hex = $colour.hex })
        }
    }
    $header = "Generated by hyperdot palette from $Source; edit the Palette table there, not this file."
    $gd = [System.Text.StringBuilder]::new()
    [void]$gd.AppendLine("# $header").AppendLine('class_name Palette').AppendLine('extends RefCounted')
    $cs = [System.Text.StringBuilder]::new()
    [void]$cs.AppendLine("// $header").AppendLine('using Godot;').AppendLine().AppendLine('public static class Palette').AppendLine('{')
    $classes = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $slugs = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $unique = {
        param([string]$Name, $Taken, [string]$Suffix)
        # Taken: a word suffix first (BackgroundColour), else a number (Name2, NAME_2, slug-2, BackgroundColour3).
        $candidate = $Name; $k = 1
        while ($Taken.Contains($candidate)) {
            $k++
            $candidate = if ($k -eq 2 -and $Suffix -match '^[A-Za-z]') { "$Name$Suffix" } else { "$Name$Suffix$k" }
        }
        [void]$Taken.Add($candidate)
        $candidate
    }
    $firstClass = $true
    foreach ($group in $groups.Keys) {
        $slug = (($group.ToLowerInvariant() -replace '[^\p{L}\p{N}]+', '-').Trim('-'))
        if (-not $slug) { $slug = 'palette' }
        $slug = & $unique $slug $slugs '-'
        # A class clear of Godot's names, the game's classes and the other groups' (Sky becomes SkyColours).
        $class = ConvertTo-PaletteIdentifier $group 'Group'
        if ($Reserved.Contains($class)) { $class = "$($class)Colours" }
        $class = & $unique $class $classes '_'
        $constants = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($builtin in 'PI', 'TAU', 'INF', 'NAN') { [void]$constants.Add($builtin) }
        $members = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        [void]$members.Add($class)
        $gpl = [System.Text.StringBuilder]::new()
        [void]$gpl.AppendLine('GIMP Palette').AppendLine("Name: $group").AppendLine('Columns: 0').AppendLine("# $header")
        $hex = [System.Text.StringBuilder]::new()
        [void]$gd.AppendLine().AppendLine().AppendLine("class $class`:")
        if (-not $firstClass) { [void]$cs.AppendLine() }
        $firstClass = $false
        [void]$cs.AppendLine("    public static class $class").AppendLine('    {')
        foreach ($e in $groups[$group]) {
            $rgb = [Convert]::ToInt32($e.Hex.Substring(1), 16)
            $r = ($rgb -shr 16) -band 255; $g = ($rgb -shr 8) -band 255; $b = $rgb -band 255
            [void]$gpl.AppendLine(('{0,3} {1,3} {2,3}' -f $r, $g, $b) + "`t$($e.Label)")
            [void]$hex.AppendLine($e.Hex.Substring(1).ToLowerInvariant())
            $f = { param([int]$c) ([math]::Round($c / 255.0, 4)).ToString('0.0###', $inv) }
            $constant = & $unique (ConvertTo-PaletteConstant $e.Label 'Colour') $constants '_'
            # A C# member may not share its class's name (Background in Background becomes BackgroundColour).
            $member = & $unique (ConvertTo-PaletteIdentifier $e.Label 'Colour') $members 'Colour'
            [void]$gd.AppendLine("`tconst $constant := Color($(& $f $r), $(& $f $g), $(& $f $b))  # $($e.Hex)")
            [void]$cs.AppendLine("        public static readonly Color $member = new Color($(& $f $r)f, $(& $f $g)f, $(& $f $b)f); // $($e.Hex)")
        }
        [void]$cs.AppendLine('    }')
        $files["$slug.gpl"] = $gpl.ToString()
        $files["$slug.hex"] = $hex.ToString()
    }
    [void]$cs.AppendLine('}')
    $files['palette.gd'] = $gd.ToString()
    if ($IsCSharp) { $files['Palette.cs'] = $cs.ToString() }
    return $files
}

function Invoke-PaletteCommand($Info, [string]$OutputDir) {
    $styleGuide = Get-StyleGuidePath $Info
    $flat = Read-StylePalette $styleGuide
    if ($flat.problem) { Stop-GodotCi "palette writes the Palette table of docs/STYLE.md, but $($flat.problem)" 'no-palette' }
    $rows = Read-StylePaletteRows $styleGuide
    $source = [System.IO.Path]::GetRelativePath($Info.ProjectDir, $styleGuide) -replace '\\', '/'
    New-Item -ItemType Directory -Force $OutputDir | Out-Null
    $manifestPath = Join-Path $OutputDir '.palette-files.json'
    $manifest = @{}
    if (Test-Path -LiteralPath $manifestPath) {
        try { $read = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json -AsHashtable; if ($read -is [System.Collections.IDictionary]) { $manifest = $read } } catch { $manifest = @{} }
    }
    $hash = { param([string]$Text) [System.Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes($Text))) }
    $results = [System.Collections.Generic.List[object]]::new()
    $newManifest = [ordered]@{}
    $contents = Get-PaletteFileContents $rows $source ([bool]$Info.IsCSharp) (Get-PaletteReservedNames $Info.ProjectDir)
    foreach ($name in $contents.Keys) {
        $path = Join-Path $OutputDir $name
        $text = $contents[$name] -replace "`r`n", "`n"
        $status = 'written'
        if (Test-Path -LiteralPath $path) {
            $current = [System.IO.File]::ReadAllText($path) -replace "`r`n", "`n"
            if ($current -eq $text) { $status = 'unchanged' }
            elseif (-not $manifest.ContainsKey($name) -or (& $hash $current) -ne $manifest[$name]) { $status = 'edited' }
        }
        if ($status -eq 'written') { [System.IO.File]::WriteAllText($path, $text, [System.Text.UTF8Encoding]::new($false)) }
        $newManifest[$name] = if ($status -eq 'edited') { $manifest[$name] } else { & $hash $text }
        $results.Add([ordered]@{ file = $path; status = $status })
        $verb = switch ($status) { 'written' { 'Wrote' } 'unchanged' { 'Unchanged' } default { 'Left alone (it differs from what the kit last wrote there: edited by hand, or not the kit''s; move it away to have it written)' } }
        Write-CiLog "$verb`: $path"
    }
    # Files of a group that left the table: removed when they are as the kit wrote them, else left and reported.
    foreach ($name in @($manifest.Keys | Where-Object { -not $contents.Contains($_) })) {
        $path = Join-Path $OutputDir $name
        if (-not (Test-Path -LiteralPath $path)) { continue }
        $current = [System.IO.File]::ReadAllText($path) -replace "`r`n", "`n"
        if ((& $hash $current) -eq $manifest[$name]) {
            Remove-Item -LiteralPath $path
            $results.Add([ordered]@{ file = $path; status = 'removed' })
            Write-CiLog "Removed (its group left the Palette table): $path"
        } else {
            $newManifest[$name] = $manifest[$name]
            $results.Add([ordered]@{ file = $path; status = 'edited' })
            Write-CiLog "Left alone (its group left the Palette table, but the file was edited since the kit wrote it): $path"
        }
    }
    ConvertTo-Json -InputObject $newManifest -Depth 3 | Set-Content -LiteralPath $manifestPath -Encoding utf8
    Set-JsonField palette ([ordered]@{ source = $styleGuide; output = $OutputDir; groups = @($rows.groups); files = @($results) })
    $edited = @($results | Where-Object { $_.status -eq 'edited' })
    if ($edited.Count) { Write-CiLog "WARN: $($edited.Count) file(s) were edited by hand and not overwritten" }
}

# The screens of one run against the others of their palette group (#338): areas are meant to look different, so screens
# are compared only within a group (with no groups, the run is one). For each group of three screens or more, the one
# furthest from the group's median in value and chroma (median and spread, p75 - p25, of each, summed in L* and C* units)
# is named with how it differs. Data for the verifier, never a gate. $Shots: scene, file, values, group.
function Compare-ShotValues([object[]]$Shots) {
    $median = { param([double[]]$Values) $sorted = @($Values | Sort-Object); if ($sorted.Count -eq 0) { 0 } elseif ($sorted.Count % 2) { $sorted[[int][math]::Floor($sorted.Count / 2)] } else { ($sorted[$sorted.Count / 2 - 1] + $sorted[$sorted.Count / 2]) / 2 } }
    $groups = @(foreach ($g in @($Shots | Group-Object -CaseSensitive { if ($_.group) { $_.group } else { '' } })) {
        $screens = @($g.Group | Group-Object -CaseSensitive scene | ForEach-Object { $_.Group[0] })
        $name = if ($g.Name) { $g.Name } else { $null }
        if ($screens.Count -lt 3) { [ordered]@{ group = $name; screens = $screens.Count; furthest = $null }; continue }
        $stat = {
            param($Shot)
            [ordered]@{ lightness = [double]$Shot.values.lightness.median; lightnessSpread = [double]$Shot.values.lightness.p75 - [double]$Shot.values.lightness.p25
                chroma = [double]$Shot.values.chroma.median; chromaSpread = [double]$Shot.values.chroma.p75 - [double]$Shot.values.chroma.p25 }
        }
        $all = @($screens | ForEach-Object { & $stat $_ })
        $centre = [ordered]@{}
        foreach ($k in 'lightness', 'lightnessSpread', 'chroma', 'chromaSpread') { $centre[$k] = & $median ([double[]]@($all | ForEach-Object { $_[$k] })) }
        $best = $null; $bestScore = 0.0
        for ($i = 0; $i -lt $screens.Count; $i++) {
            $score = 0.0
            foreach ($k in $centre.Keys) { $score += [math]::Abs($all[$i][$k] - $centre[$k]) }
            if ($score -gt $bestScore) { $bestScore = $score; $best = $i }
        }
        # Screens that all agree name none.
        if ($null -eq $best) { [ordered]@{ group = $name; screens = $screens.Count; furthest = $null }; continue }
        $differences = [ordered]@{}
        foreach ($k in $centre.Keys) { $differences[$k] = [ordered]@{ screen = $all[$best][$k]; group = $centre[$k] } }
        [ordered]@{ group = $name; screens = $screens.Count; furthest = [ordered]@{ scene = $screens[$best].scene; file = $screens[$best].file; score = [math]::Round($bestScore, 1); differences = $differences } }
    })
    return [ordered]@{ groups = @($groups) }
}

