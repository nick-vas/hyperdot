# The `art` runner (docs/art-checks.md): a static read of the project's scenes and resources against docs/STYLE.md, switched
# on by art.json next to project.godot. Without Godot, like the architecture runner. It checks:
#   palette   colours in Themes, theme_override_colors, ColorRect colours and StyleBoxFlat fills against the palette group of
#             each scene that uses them (art.json "groups"; a resource counts against every scene that loads it, the
#             project Theme against all), within art.json "tolerance" (CIEDE2000, default 3), RGB only
#   override  theme colours and fonts set on a node instead of in the shared Theme
#   font      fonts (FontFile resources, the project's custom font) that are not in STYLE.md's Type table
#   lineup    every scene or model of a "lineup": true class instanced in the game's lineup scene (art.json "lineup")
# Findings are warnings until the art lock: once plan.json's beta.artlock gate is done (or, without a plan, art.json says
# "strict": true) they fail the run. Every scan skips addons/ and tests/. Besides findings.json it writes
# art-inventory.json: every colour the scenes and resources set, with the files and lines that set it.

$script:ArtKeys = 'style', 'tolerance', 'groups', 'classes', 'lineup', 'reference', 'checks', 'exceptions', 'strict'
$script:ArtChecks = 'colours', 'fonts', 'lineup', 'imports', 'sources', 'environment', 'budgets'
$script:ArtClassRules = 'glob', 'lineup', 'grid', 'palette', 'import', 'texelDensity', 'maxTriangles'
$script:ArtRules = [ordered]@{
    'palette'  = 'A colour set in a Theme, a node override, a ColorRect or a StyleBoxFlat that is not in the palette group of the scenes using it (look)'
    'override' = 'A theme colour or font set on one node; put it in the shared Theme, as a type variation if it differs, so every screen changes together (look)'
    'font'     = 'A font that is not in the Type table of docs/STYLE.md, or a font the table names that does not exist (typography)'
    'lineup'   = 'A character or prop scene (art.json classes with "lineup": true) not instanced in the lineup scene, so it was never judged beside the others (look)'
}
$script:ArtScanExclude = '^(tests?|addons)/|/(tests?)/'

# art.json, read and checked: Config (every key, with defaults) and Problems (messages; the runner fails on them, doctor
# warns). A missing file is an empty config.
function Read-ArtConfig([string]$ProjectDir) {
    $config = [ordered]@{ exists = $false; style = $null; tolerance = 3.0; groups = [ordered]@{}; classes = [ordered]@{}; lineup = $null
        reference = $null; checks = [ordered]@{}; exceptions = [ordered]@{}; strict = $false }
    $problems = [System.Collections.Generic.List[string]]::new()
    $file = Join-Path $ProjectDir 'art.json'
    if (-not (Test-Path -LiteralPath $file)) { return [pscustomobject]@{ Config = $config; Problems = @() } }
    $config.exists = $true
    try { $art = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json -AsHashtable }
    catch { return [pscustomobject]@{ Config = $config; Problems = @("art.json is not valid JSON: $($_.Exception.Message)") } }
    if ($null -eq $art) { return [pscustomobject]@{ Config = $config; Problems = @() } }
    if ($art -isnot [System.Collections.IDictionary]) { return [pscustomobject]@{ Config = $config; Problems = @('art.json must be a JSON object ({} turns on the checks STYLE.md allows)') } }
    foreach ($key in $art.Keys) {
        if ($key -cnotin $script:ArtKeys) {
            $near = Get-ClosestName $key $script:ArtKeys
            $problems.Add("art.json: unknown key '$key'$(if ($near) { " (did you mean '$near'?)" }); keys: $($script:ArtKeys -join ', ')")
        }
    }
    if ($art.Contains('style')) {
        if ($art['style'] -cne 'pixel') { $problems.Add("art.json: ""style"" is ""pixel"" or left out, not '$($art['style'])'") } else { $config.style = 'pixel' }
    }
    if ($art.Contains('tolerance')) {
        $t = $art['tolerance']
        if (($t -is [int] -or $t -is [long] -or $t -is [double]) -and $t -ge 0.5 -and $t -le 50) { $config.tolerance = [double]$t }
        else { $problems.Add("art.json: ""tolerance"" is a CIEDE2000 distance from 0.5 to 50, not '$t'") }
    }
    if ($art.Contains('strict')) {
        if ($art['strict'] -is [bool]) { $config.strict = $art['strict'] } else { $problems.Add('art.json: "strict" is true or false') }
    }
    foreach ($name in 'groups', 'checks', 'exceptions', 'classes') {
        if ($art.Contains($name) -and $art[$name] -isnot [System.Collections.IDictionary]) { $problems.Add("art.json: ""$name"" must be an object") }
    }
    if ($art['groups'] -is [System.Collections.IDictionary]) {
        foreach ($glob in $art['groups'].Keys) {
            if ($art['groups'][$glob] -isnot [string] -or -not $art['groups'][$glob]) { $problems.Add("art.json: the group of '$glob' must be a palette group name"); continue }
            $config.groups[(ConvertTo-ArtPath $glob)] = $art['groups'][$glob]
        }
    }
    if ($art['checks'] -is [System.Collections.IDictionary]) {
        foreach ($check in $art['checks'].Keys) {
            if ($check -cnotin $script:ArtChecks) { $problems.Add("art.json: unknown check '$check' in ""checks"" (checks: $($script:ArtChecks -join ', '))"); continue }
            if ($art['checks'][$check] -isnot [bool]) { $problems.Add("art.json: checks.$check is true or false"); continue }
            $config.checks[$check] = $art['checks'][$check]
        }
    }
    if ($art['exceptions'] -is [System.Collections.IDictionary]) {
        foreach ($rule in $art['exceptions'].Keys) {
            $globs = @($art['exceptions'][$rule])
            if (@($globs | Where-Object { $_ -isnot [string] }).Count) { $problems.Add("art.json: exceptions.$rule is a list of globs"); continue }
            $config.exceptions[$rule] = @($globs | ForEach-Object { ConvertTo-ArtPath $_ })
        }
    }
    if ($art['classes'] -is [System.Collections.IDictionary]) {
        foreach ($name in $art['classes'].Keys) {
            $class = $art['classes'][$name]
            if ($class -isnot [System.Collections.IDictionary] -or $class['glob'] -isnot [string] -or -not $class['glob']) { $problems.Add("art.json: class '$name' needs a ""glob"" (a string)"); continue }
            $unknown = @($class.Keys | Where-Object { $_ -cnotin $script:ArtClassRules })
            if ($unknown.Count) { $problems.Add("art.json: class '$name' has unknown rule(s) $($unknown -join ', ') (rules: $($script:ArtClassRules -join ', '))") }
            if ($class.Contains('lineup') -and $class['lineup'] -isnot [bool]) { $problems.Add("art.json: classes.$name.lineup is true or false") }
            $entry = [ordered]@{ glob = (ConvertTo-ArtPath $class['glob']) }
            foreach ($rule in $class.Keys) { if ($rule -ne 'glob') { $entry[$rule] = $class[$rule] } }
            $config.classes[$name] = $entry
        }
    }
    if ($art.Contains('lineup')) {
        if ($art['lineup'] -isnot [string] -or -not $art['lineup']) { $problems.Add('art.json: "lineup" is the path of the lineup scene') } else { $config.lineup = ConvertTo-ArtPath $art['lineup'] }
    }
    if ($art.Contains('reference')) {
        $ref = $art['reference']
        if ($ref -isnot [System.Collections.IDictionary] -or $ref['scene'] -isnot [string]) { $problems.Add('art.json: "reference" is { "scene": "<path>", "height": <metres> }') } else { $config.reference = $ref }
    }
    return [pscustomobject]@{ Config = $config; Problems = @($problems) }
}

# A path or glob from art.json as the scans compare it: relative to the project, forward slashes, no res://.
function ConvertTo-ArtPath([string]$Path) {
    return ("$Path" -replace '^res://', '' -replace '\\', '/').TrimStart('/')
}

function Test-ArtPathMatch([string]$Path, [string[]]$Globs) {
    foreach ($glob in $Globs) { if ($Path -match (ConvertTo-AssetPathRegex $glob)) { return $true } }
    return $false
}

# Whether the art checks are failures now: the plan's beta.artlock gate once it is done, art.json's "strict" without a plan.
# Returns Strict, Source (what decided it) and Note (a plan that could not be read, or a "strict" the plan overrides).
function Get-ArtStrictness($Info, $Config) {
    $planPath = Get-PlanPath $Info
    if (-not (Test-Path -LiteralPath $planPath)) {
        return [pscustomobject]@{ Strict = [bool]$Config.strict; Source = $(if ($Config.strict) { 'art.json "strict"' } else { 'no plan, and art.json is not strict' }); Note = $null }
    }
    $note = if ($Config.strict) { 'art.json "strict" is ignored: the project has a plan, and its beta.artlock gate decides' } else { $null }
    try { $plan = Get-Content -LiteralPath $planPath -Raw | ConvertFrom-Json -Depth 10 }
    catch { return [pscustomobject]@{ Strict = $false; Source = 'the plan could not be read'; Note = "$planPath is not valid JSON, so the art lock is taken as not done" } }
    foreach ($phase in @($plan.PSObject.Properties['phases'] ? $plan.phases : @())) {
        foreach ($gate in @($phase.PSObject.Properties['gates'] ? $phase.gates : @())) {
            if ($gate.PSObject.Properties['id'] -and $gate.id -eq 'beta.artlock') {
                $done = [bool]($gate.PSObject.Properties['done'] -and $gate.done -eq $true)
                return [pscustomobject]@{ Strict = $done; Source = $(if ($done) { 'the art lock (beta.artlock) is done' } else { 'the art lock (beta.artlock) is not done yet' }); Note = $note }
            }
        }
    }
    return [pscustomobject]@{ Strict = $false; Source = 'the plan has no beta.artlock gate'; Note = $note }
}

# One Color(r, g, b[, a]) as 0xRRGGBB rounded to 8 bits, or $null for a fully transparent colour (nothing is seen).
function ConvertFrom-GodotColor([string]$Text) {
    $m = [regex]::Match($Text, 'Color\(\s*(?<r>[-\d.eE+]+)\s*,\s*(?<g>[-\d.eE+]+)\s*,\s*(?<b>[-\d.eE+]+)\s*(,\s*(?<a>[-\d.eE+]+)\s*)?\)')
    if (-not $m.Success) { return $null }
    $inv = [cultureinfo]::InvariantCulture
    if ($m.Groups['a'].Success -and [double]::Parse($m.Groups['a'].Value, $inv) -le 0) { return $null }
    $rgb = 0
    foreach ($channel in 'r', 'g', 'b') {
        $v = [math]::Clamp([double]::Parse($m.Groups[$channel].Value, $inv), 0.0, 1.0)
        $rgb = ($rgb -shl 8) -bor [int][math]::Round($v * 255, [System.MidpointRounding]::AwayFromZero)
    }
    return $rgb
}

# Each scene and resource (.tscn, .tres) outside addons/ and tests/, read once: its ext_resources, the colours it sets,
# theme overrides on its nodes and the fonts it loads. A `color` on a node written without a type (a node of an instanced or
# inherited scene) counts when the node it overrides is a ColorRect, looked up in the scene it comes from.
function Read-ArtResourceFiles([string]$ProjectDir) {
    $files = [System.Collections.Generic.List[object]]::new()
    foreach ($filter in '*.tscn', '*.tres') {
        foreach ($file in @(Find-ProjectFiles -Root $ProjectDir -Filter $filter)) {
            $path = [System.IO.Path]::GetRelativePath($ProjectDir, $file.FullName) -replace '\\', '/'
            if ($path -match $script:ArtScanExclude) { continue }
            $files.Add((Read-ArtResourceFile $file.FullName $path))
        }
    }
    $byPath = @{}
    foreach ($entry in $files) { $byPath[$entry.Path] = $entry }
    foreach ($entry in $files) {
        foreach ($pending in $entry.Untyped) {
            if ((Get-ArtNodeType $byPath $entry $pending.NodePath 0) -eq 'ColorRect') { $entry.Colours.Add($pending) }
        }
    }
    return , $files
}

function Read-ArtResourceFile([string]$FullName, [string]$Path) {
    $entry = [pscustomobject]@{ Path = $Path; Scene = $Path.EndsWith('.tscn'); Uid = $null; Refs = [System.Collections.Generic.List[string]]::new()
        Colours = [System.Collections.Generic.List[object]]::new(); Overrides = [System.Collections.Generic.List[object]]::new()
        Fonts = [System.Collections.Generic.List[object]]::new(); Untyped = [System.Collections.Generic.List[object]]::new()
        NodeTypes = @{}; Instances = @{}; Base = $null }
    $ids = @{}
    $sectionType = ''; $resourceType = ''; $node = ''; $nodePath = $null; $number = 0
    foreach ($line in [System.IO.File]::ReadLines($FullName)) {
        $number++
        if ($line.StartsWith('[')) {
            $node = ''; $nodePath = $null
            $type = [regex]::Match($line, '\btype="(?<t>[^"]+)"')
            $sectionType = if ($type.Success) { $type.Groups['t'].Value } else { '' }
            if ($line.StartsWith('[gd_resource') -or $line.StartsWith('[gd_scene')) {
                $resourceType = $sectionType
                $uid = [regex]::Match($line, '\buid="(?<u>uid://[^"]+)"')
                if ($uid.Success) { $entry.Uid = $uid.Groups['u'].Value }
            }
            elseif ($line.StartsWith('[resource]')) { $sectionType = $resourceType }
            elseif ($line.StartsWith('[node ')) {
                $node = [regex]::Match($line, '\bname="(?<n>[^"]+)"').Groups['n'].Value
                $parent = [regex]::Match($line, '\bparent="(?<p>[^"]*)"')
                $nodePath = if (-not $parent.Success) { '.' } elseif ($parent.Groups['p'].Value -eq '.') { $node } else { "$($parent.Groups['p'].Value)/$node" }
                if ($type.Success) { $entry.NodeTypes[$nodePath] = $sectionType }
                $instance = [regex]::Match($line, '\binstance=ExtResource\("(?<id>[^"]+)"\)')
                if ($instance.Success -and $ids.ContainsKey($instance.Groups['id'].Value)) {
                    $entry.Instances[$nodePath] = $ids[$instance.Groups['id'].Value]
                    if ($nodePath -eq '.') { $entry.Base = $ids[$instance.Groups['id'].Value] }
                }
            }
            elseif ($line.StartsWith('[ext_resource ')) {
                $target = [regex]::Match($line, '\bpath="(?<p>[^"]+)"')
                if ($target.Success) {
                    $refPath = ConvertTo-ArtPath $target.Groups['p'].Value
                    $entry.Refs.Add($refPath)
                    $id = [regex]::Match($line, '\bid="(?<id>[^"]+)"')
                    if ($id.Success) { $ids[$id.Groups['id'].Value] = $refPath }
                    if ($sectionType -eq 'FontFile') { $entry.Fonts.Add([pscustomobject]@{ Font = $refPath; Line = $number }) }
                }
            }
            continue
        }
        $eq = $line.IndexOf(' = ')
        if ($eq -lt 1) { continue }
        $property = $line.Substring(0, $eq)
        $value = $line.Substring($eq + 3)
        if ($property -like 'theme_override_colors/*' -or $property -like 'theme_override_fonts/*') {
            $entry.Overrides.Add([pscustomobject]@{ Node = $node; Property = $property; Line = $number })
        }
        if (-not $value.StartsWith('Color(')) { continue }
        $rgb = ConvertFrom-GodotColor $value
        if ($null -eq $rgb) { continue }
        $colour = [pscustomobject]@{ Rgb = $rgb; Property = $property; Node = $node; Line = $number; NodePath = $nodePath }
        if ($property -match '^\w+/colors/\w+$' -or $property -like 'theme_override_colors/*' -or
            ($sectionType -eq 'ColorRect' -and $property -eq 'color') -or ($sectionType -eq 'StyleBoxFlat' -and $property -in 'bg_color', 'border_color')) {
            $entry.Colours.Add($colour)
        } elseif ($null -ne $nodePath -and -not $sectionType -and $property -eq 'color') {
            $entry.Untyped.Add($colour)
        }
    }
    return $entry
}

# The type of a node written without one: the root of the scene it instances, or the same node in the scene it inherits.
function Get-ArtNodeType($ByPath, $Entry, [string]$NodePath, [int]$Depth) {
    if ($Depth -gt 8 -or $null -eq $Entry) { return $null }
    if ($Entry.NodeTypes.ContainsKey($NodePath)) { return $Entry.NodeTypes[$NodePath] }
    if ($Entry.Instances.ContainsKey($NodePath) -and $NodePath -ne '.') { return Get-ArtNodeType $ByPath $ByPath[$Entry.Instances[$NodePath]] '.' ($Depth + 1) }
    if ($Entry.Base) { return Get-ArtNodeType $ByPath $ByPath[$Entry.Base] $NodePath ($Depth + 1) }
    return $null
}

# uid:// to project path, for the project settings that may name a file by uid: scenes and resources from their headers,
# imported files (fonts, images) from their .import files.
function Get-ArtUidMap([string]$ProjectDir, $Files) {
    $map = @{}
    foreach ($file in $Files) { if ($file.Uid) { $map[$file.Uid] = $file.Path } }
    foreach ($import in @(Find-ProjectFiles -Root $ProjectDir -Filter '*.import')) {
        foreach ($line in [System.IO.File]::ReadLines($import.FullName)) {
            if ($line -match '^uid="(?<u>uid://[^"]+)"') {
                $map[$Matches.u] = ([System.IO.Path]::GetRelativePath($ProjectDir, $import.FullName) -replace '\\', '/') -replace '\.import$', ''
                break
            }
        }
    }
    return $map
}

# A path from a project setting (res:// or uid://) as the scans compare it, or $null.
function Resolve-ArtSettingPath([string]$ProjectGodot, [string]$Key, $UidMap) {
    if ($ProjectGodot -notmatch "(?m)^$([regex]::Escape($Key))=`"(?<p>[^`"]+)`"") { return $null }
    $value = $Matches.p
    if ($value.StartsWith('uid://')) { return $(if ($UidMap.ContainsKey($value)) { $UidMap[$value] } else { $value }) }
    return ConvertTo-ArtPath $value
}

# The scenes that load each resource, directly or through other resources (a StyleBox in a Theme in a scene). The project
# Theme (gui/theme/custom) is used by every scene. A scene instanced in another counts on its own: a widget's Theme is
# judged by the widget scene's group, and a resource loaded only from code (preload) by UI and default.
function Get-ArtResourceUsers($Files, [string]$ProjectTheme) {
    $loadedBy = @{}
    foreach ($file in $Files) {
        foreach ($ref in $file.Refs) {
            if (-not $loadedBy.ContainsKey($ref)) { $loadedBy[$ref] = [System.Collections.Generic.List[string]]::new() }
            $loadedBy[$ref].Add($file.Path)
        }
    }
    $scenes = @($Files | Where-Object Scene | ForEach-Object Path)
    $users = @{}
    foreach ($file in $Files) {
        if ($file.Scene) { continue }
        $found = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        $queue = [System.Collections.Generic.Queue[string]]::new()
        $queue.Enqueue($file.Path)
        while ($queue.Count -gt 0) {
            $current = $queue.Dequeue()
            if (-not $seen.Add($current)) { continue }
            if ($current -eq $ProjectTheme) { foreach ($scene in $scenes) { [void]$found.Add($scene) } }
            if (-not $loadedBy.ContainsKey($current)) { continue }
            foreach ($by in $loadedBy[$current]) {
                if ($by.EndsWith('.tscn')) { [void]$found.Add($by) } else { $queue.Enqueue($by) }
            }
        }
        $users[$file.Path] = @($found)
    }
    return $users
}

# Every colour the scanned files set: hex, how often, and where (file:line), most used first.
function Get-ArtColourInventory($Files) {
    $byHex = [ordered]@{}
    foreach ($file in $Files) {
        foreach ($colour in $file.Colours) {
            $hex = '#' + $colour.Rgb.ToString('X6')
            if (-not $byHex.Contains($hex)) { $byHex[$hex] = [System.Collections.Generic.List[string]]::new() }
            $byHex[$hex].Add("res://$($file.Path):$($colour.Line)")
        }
    }
    return @($byHex.Keys | Sort-Object { - $byHex[$_].Count }, { $_ } | ForEach-Object {
        [ordered]@{ hex = $_; count = $byHex[$_].Count; setIn = @($byHex[$_] | Select-Object -First 20) } })
}

# Where an off-palette colour from a screenshot is set: the inventory's file:line entries of every colour within the
# tolerance of it (a colour seen on screen is the one set, unless lit, blended or graded on the way).
function Find-ArtColourSource($Inventory, [string]$Hex, [double]$Tolerance) {
    Import-PaletteCheck
    $seen = [GodotCi.ColorMath]::FromRgb([Convert]::ToInt32($Hex.Substring(1), 16))
    $found = @(foreach ($entry in $Inventory) {
        $set = [GodotCi.ColorMath]::FromRgb([Convert]::ToInt32($entry.hex.Substring(1), 16))
        if ([GodotCi.ColorMath]::DeltaE2000($seen, $set) -le $Tolerance) { $entry.setIn }
    })
    return @($found | Select-Object -First 10)
}

# The checks: findings (rule, file, line, message) and notes (what could not be checked, and why).
function Get-ArtFindings($Info, $Config) {
    $projectDir = $Info.ProjectDir
    $findings = [System.Collections.Generic.List[object]]::new()
    $notes = [System.Collections.Generic.List[string]]::new()
    $add = {
        param([string]$Rule, [string]$File, [int]$Line, [string]$Message)
        if ($Config.exceptions.Contains($Rule) -and (Test-ArtPathMatch $File @($Config.exceptions[$Rule]))) { return }
        $findings.Add([pscustomobject]@{ Rule = $Rule; File = "res://$File"; Line = $Line; Message = $Message })
    }
    $checkOn = { param([string]$Name) -not ($Config.checks.Contains($Name) -and $Config.checks[$Name] -eq $false) }
    $styleGuide = Get-StyleGuidePath $Info
    $projectGodot = Get-Content -LiteralPath (Join-Path $projectDir 'project.godot') -Raw
    $files = Read-ArtResourceFiles $projectDir
    $uids = Get-ArtUidMap $projectDir $files
    # Where Type-table findings point: the style guide's own path, relative to the project or the repository.
    $styleName = if ($styleGuide) { ([System.IO.Path]::GetRelativePath($projectDir, $styleGuide) -replace '\\', '/') } else { 'docs/STYLE.md' }
    # Each scene's palette group once, with the globs compiled once: a project Theme is used by every scene.
    $globs = @(foreach ($glob in $Config.groups.Keys) { [pscustomobject]@{ Regex = [regex]::new((ConvertTo-AssetPathRegex $glob), 'IgnoreCase'); Group = $Config.groups[$glob] } })
    $sceneGroups = @{}
    $groupOf = {
        param([string]$Path)
        if (-not $sceneGroups.ContainsKey($Path)) {
            $sceneGroups[$Path] = $null
            foreach ($g in $globs) { if ($g.Regex.IsMatch($Path)) { $sceneGroups[$Path] = $g.Group; break } }
        }
        $sceneGroups[$Path]
    }

    if (& $checkOn 'colours') {
        $rows = Read-StylePaletteRows $styleGuide
        $flat = Read-StylePalette $styleGuide
        if ($flat.problem) {
            $notes.Add("No palette check: $($flat.problem)")
        } else {
            Import-PaletteCheck
            $users = Get-ArtResourceUsers $files (Resolve-ArtSettingPath $projectGodot 'theme/custom' $uids)
            $labs = @{}
            $lab = { param([int]$Rgb) if (-not $labs.ContainsKey($Rgb)) { $labs[$Rgb] = [GodotCi.ColorMath]::FromRgb($Rgb) }; $labs[$Rgb] }
            foreach ($file in $files) {
                if ($file.Colours.Count -eq 0) { continue }
                # The groups whose colours this file may use: its own (a scene), or those of every scene that loads it.
                $groups = @(if ($file.Scene) { & $groupOf $file.Path }
                    else { @($users[$file.Path] | ForEach-Object { "$(& $groupOf $_)" } | Sort-Object -Unique) })   # '' is no group: UI and default
                if ($groups.Count -eq 0) { $groups = @($null) }
                $allowed = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                foreach ($group in $groups) { foreach ($hex in @(Get-StylePaletteColours $rows "$group")) { [void]$allowed.Add($hex) } }
                $allowedRgb = @($allowed | ForEach-Object { [Convert]::ToInt32($_.Substring(1), 16) })
                $named = @($groups | ForEach-Object { if ($_) { $_ } else { 'UI and default' } } | Sort-Object -Unique) -join ', '
                foreach ($colour in $file.Colours) {
                    $best = $null; $bestDistance = [double]::MaxValue
                    foreach ($candidate in $allowedRgb) {
                        $d = [GodotCi.ColorMath]::DeltaE2000((& $lab $colour.Rgb), (& $lab $candidate))
                        if ($d -lt $bestDistance) { $bestDistance = $d; $best = $candidate }
                    }
                    if ($bestDistance -le $Config.tolerance) { continue }
                    $where = if ($colour.Node) { "$($colour.Node) " } else { '' }
                    $nearest = if ($null -ne $best) { " (nearest #$($best.ToString('X6')), dE00 $([math]::Round($bestDistance, 1)))" } else { '' }
                    & $add 'palette' $file.Path $colour.Line "$where$($colour.Property) = #$($colour.Rgb.ToString('X6')) is not in the palette ($named)$nearest"
                }
            }
        }
    }
    # Theme colours set on a node go with the colour checks, theme fonts set on a node with the font checks.
    foreach ($file in $files) {
        foreach ($o in $file.Overrides) {
            $kind = if ($o.Property -like 'theme_override_colors/*') { 'colours' } else { 'fonts' }
            if (& $checkOn $kind) { & $add 'override' $file.Path $o.Line "$($o.Node) sets $($o.Property) on the node" }
        }
    }

    if (& $checkOn 'fonts') {
        $typeRows = Read-StyleTable $styleGuide 'Type'
        $fonts = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($row in $typeRows) {
            $cell = if ($row.Contains('Font')) { "$($row['Font'])" } else { '' }
            foreach ($m in [regex]::Matches($cell, 'res://[^\s|)`,]+')) {
                $font = ConvertTo-ArtPath $m.Value
                [void]$fonts.Add($font)
                if (-not (Test-Path -LiteralPath (Join-Path $projectDir $font))) {
                    $findings.Add([pscustomobject]@{ Rule = 'font'; File = $styleName; Line = $row.line; Message = "the Type table names $($m.Value), which does not exist" })
                }
            }
        }
        if (-not $styleGuide) { $notes.Add('No font check: there is no docs/STYLE.md') }
        elseif ($typeRows.Count -eq 0) { $notes.Add('No font check: docs/STYLE.md has no Type table (Role | Font | Weight | Size at 1080p | Line spacing | Use)') }
        elseif (-not $typeRows[0].Contains('Font')) { $notes.Add('No font check: the Type table in docs/STYLE.md has no Font column') }
        elseif ($fonts.Count -eq 0) { $notes.Add('No font check: the Type table in docs/STYLE.md names no font file (res://...) yet') }
        else {
            $listed = @($fonts | Sort-Object | ForEach-Object { "res://$_" }) -join ', '
            foreach ($file in $files) {
                foreach ($f in $file.Fonts) {
                    if (-not $fonts.Contains($f.Font)) { & $add 'font' $file.Path $f.Line "loads the font res://$($f.Font), which the Type table does not list ($listed)" }
                }
            }
            $customFont = Resolve-ArtSettingPath $projectGodot 'theme/custom_font' $uids
            if ($customFont -and -not $fonts.Contains($customFont)) {
                & $add 'font' 'project.godot' 0 "the project's custom font $(if ($customFont.StartsWith('uid://')) { $customFont } else { "res://$customFont" }) is not in the Type table ($listed)"
            }
        }
    }

    $lineupClasses = @($Config.classes.Keys | Where-Object { $Config.classes[$_].Contains('lineup') -and $Config.classes[$_]['lineup'] -eq $true })
    if ((& $checkOn 'lineup') -and $lineupClasses.Count) {
        if (-not $Config.lineup) {
            $findings.Add([pscustomobject]@{ Rule = 'lineup'; File = 'art.json'; Line = 0; Message = "classes $($lineupClasses -join ', ') are marked for the lineup, but art.json names no lineup scene (""lineup"")" })
        } elseif (-not (Test-Path -LiteralPath (Join-Path $projectDir $Config.lineup))) {
            $findings.Add([pscustomobject]@{ Rule = 'lineup'; File = 'art.json'; Line = 0; Message = "the lineup scene res://$($Config.lineup) does not exist" })
        } else {
            # In the lineup: what it instances, and what those scenes load (a .glb wrapped in its own scene).
            $inLineup = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
            $byPath = @{}
            foreach ($file in $files) { $byPath[$file.Path] = $file }
            $lineupRefs = if ($byPath.ContainsKey($Config.lineup)) { @($byPath[$Config.lineup].Refs) } else { @() }
            foreach ($ref in $lineupRefs) {
                [void]$inLineup.Add($ref)
                if ($byPath.ContainsKey($ref)) { foreach ($inner in $byPath[$ref].Refs) { [void]$inLineup.Add($inner) } }
            }
            $members = [ordered]@{}
            $classRegex = @{}
            foreach ($class in $lineupClasses) { $classRegex[$class] = ConvertTo-AssetPathRegex $Config.classes[$class].glob }
            foreach ($filter in '*.tscn', '*.scn', '*.glb', '*.gltf', '*.blend') {
                foreach ($file in @(Find-ProjectFiles -Root $projectDir -Filter $filter)) {
                    $path = [System.IO.Path]::GetRelativePath($projectDir, $file.FullName) -replace '\\', '/'
                    if ($path -match $script:ArtScanExclude -or $path -eq $Config.lineup) { continue }
                    foreach ($class in $lineupClasses) {
                        if ($path -match $classRegex[$class]) { $members[$path] = $class; break }
                    }
                }
            }
            foreach ($path in $members.Keys) {
                if (-not $inLineup.Contains($path)) { & $add 'lineup' $path 0 "is in the class $($members[$path]) but not instanced in the lineup scene res://$($Config.lineup)" }
            }
        }
    }
    return [pscustomobject]@{ Findings = @($findings); Notes = @($notes); Inventory = @(Get-ArtColourInventory $files) }
}

# Runner: one JUnit case per rule (failed only after the art lock, for a rule that found something), findings.json and
# art-inventory.json.
function Invoke-ArtRunner($Info, [string]$ResultsDir) {
    $read = Read-ArtConfig $Info.ProjectDir
    if ($read.Problems.Count) { Stop-GodotCi "$($read.Problems -join '; ') (docs/art-checks.md section 3)" 'invalid-arguments' }
    $config = $read.Config
    $strictness = Get-ArtStrictness $Info $config
    $result = Get-ArtFindings $Info $config
    $severity = if ($strictness.Strict) { 'error' } else { 'warning' }
    $findings = @($result.Findings)
    $cases = @(foreach ($rule in $script:ArtRules.Keys) {
        $hits = @($findings | Where-Object Rule -eq $rule)
        $failure = if ($strictness.Strict -and $hits.Count) { (@($hits | ForEach-Object { "$($_.File)$(if ($_.Line) { ":$($_.Line)" }) $($_.Message)" }) -join "`n") } else { '' }
        @{ Name = $rule; Failure = $failure }
    })
    Write-JUnitCases (Join-Path $ResultsDir 'art.junit.xml') 'art' $cases
    ConvertTo-Json -InputObject @($findings | ForEach-Object { [ordered]@{ rule = $_.Rule; severity = $severity; file = $_.File; line = $_.Line; message = $_.Message } }) -Depth 4 |
        Set-Content -LiteralPath (Join-Path $ResultsDir 'findings.json') -Encoding utf8
    ConvertTo-Json -InputObject @($result.Inventory) -Depth 4 | Set-Content -LiteralPath (Join-Path $ResultsDir 'art-inventory.json') -Encoding utf8
    Write-CiLog "art: $($findings.Count) finding(s), $(if ($strictness.Strict) { 'failures' } else { 'warnings' }): $($strictness.Source); $(@($result.Inventory).Count) colour(s) in the inventory (art-inventory.json)"
    foreach ($note in @($result.Notes) + @($strictness.Note | Where-Object { $_ })) { Write-CiLog "art: $note" }
    foreach ($f in $findings | Select-Object -First 20) {
        Write-CiLog "art $severity [$($f.Rule)] $($f.File)$(if ($f.Line) { ":$($f.Line)" }) $($f.Message)"
    }
    return 0
}
