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
    'import'   = 'A texture imported against its class''s "import" rules in art.json (mipmaps, compress, detect3d, maxSize), or new imports defaulting against the pixel-art rules (asset-pipeline)'
    'filter'   = 'A node drawing a texture of a class with an "import" "filter" rule, with another texture filter (its own, a parent''s, or the project default) (asset-pipeline)'
    'source'   = 'A source image (PNG) of a class with "palette" or "grid": opaque pixels off its palette group, a size not a multiple of the grid, semi-transparent pixels in a pixel-art style, or a file that cannot be read (asset-pipeline)'
    'wholeScale' = 'A Sprite2D, AnimatedSprite2D or TileMapLayer scaled by a fraction in a pixel-art game, so its pixels end up uneven sizes (asset-pipeline)'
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
            if ($class.Contains('import')) { foreach ($p in @(Test-ArtImportRules $name $class['import'])) { $problems.Add($p) } }
            if ($class.Contains('palette') -and -not ($class['palette'] -is [bool] -or ($class['palette'] -is [string] -and $class['palette']))) { $problems.Add("art.json: classes.$name.palette is true (the image's own group, by art.json ""groups"") or a palette group's name") }
            if ($class.Contains('grid') -and -not (($class['grid'] -is [int] -or $class['grid'] -is [long]) -and $class['grid'] -ge 1)) { $problems.Add("art.json: classes.$name.grid is a whole number of pixels") }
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

# A class's "import" rules, checked: mipmaps and detect3d true or false, compress one or more of the modes, maxSize a
# whole number of pixels, filter nearest or linear.
function Test-ArtImportRules([string]$Name, $Import) {
    if ($Import -isnot [System.Collections.IDictionary]) { return @("art.json: classes.$Name.import is an object of rules") }
    $problems = [System.Collections.Generic.List[string]]::new()
    foreach ($key in $Import.Keys) {
        $value = $Import[$key]
        switch -CaseSensitive ($key) {
            # null switches a rule off for this class (one "style": "pixel" would give it).
            { $null -eq $value -and $_ -in 'mipmaps', 'detect3d', 'compress', 'maxSize', 'filter' } { break }
            'detect3d' { if ($value -ne $false) { $problems.Add("art.json: classes.$Name.import.detect3d is false (a texture used in 3D is not switched to VRAM compression) or null") } }
            'mipmaps' { if ($value -isnot [bool]) { $problems.Add("art.json: classes.$Name.import.mipmaps is true or false") } }
            'compress' { if (@($value | Where-Object { "$_" -cnotin $script:TextureCompressModes }).Count -or @($value).Count -eq 0) { $problems.Add("art.json: classes.$Name.import.compress is one or a list of $($script:TextureCompressModes -join ', ')") } }
            'maxSize' { if (-not ($value -is [int] -or $value -is [long]) -or $value -lt 1) { $problems.Add("art.json: classes.$Name.import.maxSize is a whole number of pixels") } }
            'filter' { if ($value -cnotin 'nearest', 'linear') { $problems.Add("art.json: classes.$Name.import.filter is nearest or linear") } }
            default { $problems.Add("art.json: classes.$Name.import has an unknown rule '$key' (rules: mipmaps, compress, detect3d, maxSize, filter)") }
        }
    }
    return @($problems)
}

# A class's import rules in effect: the pixel-art rules (and Nearest filtering) with "style": "pixel", then its own "import".
# $null when it has neither.
function Get-ArtImportRules($Config, [string]$Class) {
    $own = $Config.classes[$Class].Contains('import') ? $Config.classes[$Class]['import'] : $null
    if (-not $own -and $Config.style -ne 'pixel') { return $null }
    $rules = [ordered]@{}
    if ($Config.style -eq 'pixel') { foreach ($k in $script:PixelArtImportRules.Keys) { $rules[$k] = $script:PixelArtImportRules[$k] }; $rules['filter'] = 'nearest' }
    if ($own) { foreach ($k in $own.Keys) { if ($null -eq $own[$k]) { $rules.Remove($k) } else { $rules[$k] = $own[$k] } } }
    return $rules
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
        NodeTypes = @{}; Instances = @{}; Base = $null; Filters = @{}; TopLevel = @{}; ViewportFilters = @{}; SubRefs = @{}
        Textures = [System.Collections.Generic.List[object]]::new(); Scales = [System.Collections.Generic.List[object]]::new() }
    $ids = @{}
    $sectionType = ''; $resourceType = ''; $node = ''; $nodePath = $null; $number = 0; $subId = $null
    foreach ($line in [System.IO.File]::ReadLines($FullName)) {
        $number++
        if ($line.StartsWith('[')) {
            $node = ''; $nodePath = $null; $subId = $null
            $type = [regex]::Match($line, '\btype="(?<t>[^"]+)"')
            $sectionType = if ($type.Success) { $type.Groups['t'].Value } else { '' }
            if ($line.StartsWith('[gd_resource') -or $line.StartsWith('[gd_scene')) {
                $resourceType = $sectionType
                $uid = [regex]::Match($line, '\buid="(?<u>uid://[^"]+)"')
                if ($uid.Success) { $entry.Uid = $uid.Groups['u'].Value }
            }
            elseif ($line.StartsWith('[resource]')) { $sectionType = $resourceType }
            elseif ($line.StartsWith('[sub_resource ')) {
                $subId = [regex]::Match($line, '\bid="(?<id>[^"]+)"').Groups['id'].Value
                $entry.SubRefs[$subId] = [System.Collections.Generic.List[string]]::new()
            }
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
        # What a sub_resource loads (an AtlasTexture's atlas, a SpriteFrames' frames, a TileSet's sources), for the textures
        # a node draws through it: 'ext:<path>' and 'sub:<id>'.
        if ($subId) {
            foreach ($m in [regex]::Matches($value, '(?<kind>Ext|Sub)Resource\("(?<id>[^"]+)"\)')) {
                if ($m.Groups['kind'].Value -eq 'Sub') { $entry.SubRefs[$subId].Add("sub:$($m.Groups['id'].Value)") }
                elseif ($ids.ContainsKey($m.Groups['id'].Value)) { $entry.SubRefs[$subId].Add("ext:$($ids[$m.Groups['id'].Value])") }
            }
        }
        if ($null -ne $nodePath) {
            if ($property -eq 'texture_filter' -and $value -match '^\d+$') { $entry.Filters[$nodePath] = [int]$value }
            if ($property -eq 'top_level' -and $value -eq 'true') { $entry.TopLevel[$nodePath] = $true }
            if ($property -eq 'scale' -and $value -match '^Vector2\((?<x>[-\d.eE+]+), (?<y>[-\d.eE+]+)\)$') {
                $entry.Scales.Add([pscustomobject]@{ Node = $node; NodePath = $nodePath; X = [double]::Parse($Matches.x, [cultureinfo]::InvariantCulture); Y = [double]::Parse($Matches.y, [cultureinfo]::InvariantCulture); Line = $number })
            }
            if ($property -eq 'canvas_item_default_texture_filter' -and $value -match '^\d+$') { $entry.ViewportFilters[$nodePath] = [int]$value }
            # The properties a node draws a texture through: Sprite2D, TextureRect and NinePatchRect texture, TextureButton
            # and TextureProgressBar texture_*, AnimatedSprite2D sprite_frames, TileMapLayer tile_set.
            if ($property -match '^(texture|texture_(normal|pressed|hover|disabled|focused|under|over|progress)|sprite_frames|tile_set)$') {
                $m = [regex]::Match($value, '^(?<kind>Ext|Sub)Resource\("(?<id>[^"]+)"\)$')
                $ref = if (-not $m.Success) { $null } elseif ($m.Groups['kind'].Value -eq 'Sub') { "sub:$($m.Groups['id'].Value)" } elseif ($ids.ContainsKey($m.Groups['id'].Value)) { "ext:$($ids[$m.Groups['id'].Value])" } else { $null }
                if ($ref) { $entry.Textures.Add([pscustomobject]@{ Node = $node; NodePath = $nodePath; Ref = $ref; Property = $property; Line = $number }) }
            }
        }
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

    if (& $checkOn 'imports') { foreach ($f in @(Get-ArtImportFindings $projectDir $Config $files $projectGodot)) { & $add $f.Rule $f.File $f.Line $f.Message } }
    if (& $checkOn 'sources') { foreach ($f in @(Get-ArtSourceFindings $projectDir $Config $files $styleGuide)) { & $add $f.Rule $f.File $f.Line $f.Message } }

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

# The images a node's texture property reaches: an image itself, or through a resource file or a sub_resource (a SpriteFrames,
# a TileSet and its atlas sources, an AtlasTexture), to a few levels.
function Resolve-ArtTextureImages($ByPath, $File, [string]$Ref, [int]$Depth) {
    if ($Depth -gt 6 -or $null -eq $File) { return @() }
    if ($Ref.StartsWith('sub:')) {
        $id = $Ref.Substring(4)
        if (-not $File.SubRefs.ContainsKey($id)) { return @() }
        return @(foreach ($inner in $File.SubRefs[$id]) { Resolve-ArtTextureImages $ByPath $File $inner ($Depth + 1) })
    }
    $path = $Ref.Substring(4)
    if ($path -match '\.(png|webp|jpe?g|svg|tga|bmp)$') { return @($path) }
    if (-not $ByPath.ContainsKey($path)) { return @() }
    $resource = $ByPath[$path]
    return @(foreach ($inner in $resource.Refs) { Resolve-ArtTextureImages $ByPath $resource "ext:$inner" ($Depth + 1) })
}

# The texture filter a node draws with, as Godot works it out, and where it comes from: its own texture_filter, else its
# parent's, up through CanvasItems only (a CanvasLayer, a plain Node or top_level ends the chain at the viewport's default:
# a SubViewport's canvas_item_default_texture_filter, else the project's), across the scenes that instance this one (each
# gives its own answer) and the scene an inherited scene is based on. Sprite3D and AnimatedSprite3D use their own numbers
# (0 nearest, 1 linear, 2 nearest with mipmaps, 3 linear with mipmaps, the default) and inherit nothing.
function Get-ArtFilterSources($Context, $File, [string]$NodePath, [int]$Depth) {
    $canvasName = { param([int]$Value) if ($Value -in 1, 3, 5) { 'nearest' } else { 'linear' } }
    $viewportName = { param([int]$Value) if ($Value -in 0, 3) { 'nearest' } else { 'linear' } }
    $type = Get-ArtNodeType $Context.ByPath $File $NodePath 0
    if ($type -match '3D$') {
        $value = if ($File.Filters.ContainsKey($NodePath)) { $File.Filters[$NodePath] } else { 3 }
        return @([pscustomobject]@{ Name = $(if ($value -in 0, 2) { 'nearest' } else { 'linear' }); From = "$type texture_filter $value" })
    }
    $viewportDefault = {
        param($At)
        $up = $At
        while ($up -ne '.') {
            $cut = $up.LastIndexOf('/'); $up = if ($cut -lt 0) { '.' } else { $up.Substring(0, $cut) }
            if ((Get-ArtNodeType $Context.ByPath $File $up 0) -eq 'SubViewport') {
                $v = if ($File.ViewportFilters.ContainsKey($up)) { $File.ViewportFilters[$up] } else { 1 }
                return [pscustomobject]@{ Name = (& $viewportName $v); From = "the SubViewport $up" }
            }
        }
        [pscustomobject]@{ Name = $Context.ProjectName; From = 'the project default (rendering/textures/canvas_textures/default_texture_filter)' }
    }
    $base = if ($File.Base -and $Context.ByPath.ContainsKey($File.Base)) { $Context.ByPath[$File.Base] } else { $null }
    $node = $NodePath
    while ($true) {
        $nodeType = Get-ArtNodeType $Context.ByPath $File $node 0
        if ($node -ne $NodePath -and $nodeType -match '^(Node|CanvasLayer|ParallaxBackground|SubViewport|Viewport|Window)$|3D$') { return @(& $viewportDefault $node) }
        if ($File.Filters.ContainsKey($node) -and $File.Filters[$node] -ne 0) {
            return @([pscustomobject]@{ Name = (& $canvasName $File.Filters[$node]); From = "texture_filter on $(if ($node -eq '.') { "the root of res://$($File.Path)" } else { "$node in res://$($File.Path)" })" })
        }
        if ($base -and $base.Filters.ContainsKey($node) -and $base.Filters[$node] -ne 0) {
            return @([pscustomobject]@{ Name = (& $canvasName $base.Filters[$node]); From = "texture_filter on $node in res://$($base.Path)" })
        }
        if ($File.TopLevel.ContainsKey($node)) { return @(& $viewportDefault $node) }
        if ($node -eq '.') {
            if ($Depth -lt 6 -and $Context.InstancedBy.ContainsKey($File.Path)) {
                return @(foreach ($parent in $Context.InstancedBy[$File.Path]) { Get-ArtFilterSources $Context $parent.File $parent.NodePath ($Depth + 1) })
            }
            return @(& $viewportDefault $node)
        }
        $cut = $node.LastIndexOf('/')
        $node = if ($cut -lt 0) { '.' } else { $node.Substring(0, $cut) }
    }
}

# The import rules of each class (#331): the .import files of its images, the texture filter of the nodes that draw them, and,
# with "style": "pixel", the defaults new imports get ([importer_defaults] in project.godot). Rule, File, Line, Message each.
function Get-ArtImportFindings([string]$ProjectDir, $Config, $Files, [string]$ProjectGodot) {
    $found = [System.Collections.Generic.List[object]]::new()
    $classes = @($Config.classes.Keys | Where-Object { $null -ne (Get-ArtImportRules $Config $_) })
    if ($classes.Count -eq 0) { return @() }
    # One walk of the project for every image format Godot imports as a texture.
    $extensions = [System.Collections.Generic.HashSet[string]]::new([string[]]@('.png', '.webp', '.jpg', '.jpeg', '.svg', '.tga', '.bmp'), [StringComparer]::OrdinalIgnoreCase)
    $images = @(foreach ($file in @(Find-ProjectFiles -Root $ProjectDir -Filter '*')) {
        if (-not $extensions.Contains($file.Extension)) { continue }
        $path = [System.IO.Path]::GetRelativePath($ProjectDir, $file.FullName) -replace '\\', '/'
        if ($path -notmatch $script:ArtScanExclude) { $path }
    })
    $classOf = @{}
    foreach ($class in $classes) {
        $rules = Get-ArtImportRules $Config $class
        $regex = [regex]::new((ConvertTo-AssetPathRegex $Config.classes[$class].glob), 'IgnoreCase')
        $mine = @($images | Where-Object { $regex.IsMatch($_) -and -not $classOf.ContainsKey($_) })
        foreach ($image in $mine) { $classOf[$image] = $class }
        foreach ($p in (Get-TextureImportProblems $ProjectDir $mine $rules)) {
            $found.Add([pscustomobject]@{ Rule = 'import'; File = $p.file; Line = 0; Message = "class $class`: $($p.message) (re-import with the class's settings, or set them in an import preset)" })
        }
    }
    # Filtering is not an import setting in Godot 4: each node that draws a texture of a class with a filter rule, with the
    # filter it inherits (Get-ArtFilterSources).
    $byPath = @{}
    foreach ($file in $Files) { $byPath[$file.Path] = $file }
    $instancedBy = @{}
    foreach ($file in $Files) {
        foreach ($at in $file.Instances.Keys) {
            if ($at -eq '.') { continue }
            $child = $file.Instances[$at]
            if (-not $instancedBy.ContainsKey($child)) { $instancedBy[$child] = [System.Collections.Generic.List[object]]::new() }
            $instancedBy[$child].Add([pscustomobject]@{ File = $file; NodePath = $at })
        }
    }
    $projectFilter = if ($ProjectGodot -match '(?m)^textures/canvas_textures/default_texture_filter=(?<f>\d+)') { [int]$Matches.f } else { 1 }
    $context = [pscustomobject]@{ ByPath = $byPath; InstancedBy = $instancedBy; ProjectName = $(if ($projectFilter -in 0, 3) { 'nearest' } else { 'linear' }) }
    foreach ($file in $Files) {
        foreach ($t in $file.Textures) {
            $wanted = [ordered]@{}
            foreach ($image in @(Resolve-ArtTextureImages $byPath $file $t.Ref 0)) {
                if (-not $classOf.ContainsKey($image)) { continue }
                $want = (Get-ArtImportRules $Config $classOf[$image])['filter']
                if ($want -and -not $wanted.Contains($want)) { $wanted[$want] = "res://$image (class $($classOf[$image]))" }
            }
            if ($wanted.Count -eq 0) { continue }
            foreach ($source in @(Get-ArtFilterSources $context $file $t.NodePath 0)) {
                foreach ($want in $wanted.Keys) {
                    if ($source.Name -eq $want) { continue }
                    $found.Add([pscustomobject]@{ Rule = 'filter'; File = $file.Path; Line = $t.Line; Message = "$($t.Node) draws $($wanted[$want]) through $($t.Property) with $($source.Name) filtering from $($source.From); the class wants $want" })
                }
            }
        }
    }
    # New imports: Godot's defaults (lossless, no mipmaps, Detect 3D to VRAM) changed by [importer_defaults] texture={...}.
    if ($Config.style -eq 'pixel') {
        $defaults = @{ 'compress/mode' = '0'; 'mipmaps/generate' = 'false'; 'detect_3d/compress_to' = '1' }
        $block = [regex]::Match($ProjectGodot, '(?ms)^\[importer_defaults\].*?^texture=\{(?<d>.*?)^\}')
        if ($block.Success) { foreach ($m in [regex]::Matches($block.Groups['d'].Value, '"(?<k>[^"]+)":\s*(?<v>[^,\r\n]+)')) { $defaults[$m.Groups['k'].Value] = $m.Groups['v'].Value.Trim() } }
        $wrong = @()
        if ($defaults['mipmaps/generate'] -ne 'false') { $wrong += 'mipmaps/generate' }
        if ($defaults['compress/mode'] -notin '0', '3') { $wrong += "compress/mode $($defaults['compress/mode'])" }
        if ($defaults['detect_3d/compress_to'] -ne '0') { $wrong += 'detect_3d/compress_to (Godot''s default turns a texture used in 3D into VRAM compression)' }
        if ($wrong.Count) {
            $found.Add([pscustomobject]@{ Rule = 'import'; File = 'project.godot'; Line = 0; Message = "new texture imports default to $($wrong -join ', '): set the Texture importer's defaults (Import dock > Preset > Set as Default for Texture) to the pixel-art settings" })
        }
    }
    return @($found)
}

# Source images (#335) of the classes with "palette" or "grid": each PNG decoded (Palette.cs SpriteCheck, with its alpha and
# tRNS), its opaque pixels against its palette group, its size against the grid, and in a pixel-art style its semi-transparent
# pixels; in a pixel-art style also every Sprite2D, AnimatedSprite2D and TileMapLayer scaled by a fraction. Each image's
# result is cached in .godot/hyperdot-art-cache.json by its size, modification time and the palette it was checked against.
function Get-ArtSourceFindings([string]$ProjectDir, $Config, $Files, [string]$StyleGuide) {
    $found = [System.Collections.Generic.List[object]]::new()
    $pixel = $Config.style -eq 'pixel'
    if ($pixel) {
        $byPath = @{}
        foreach ($file in $Files) { $byPath[$file.Path] = $file }
        foreach ($file in $Files) {
            foreach ($sc in $file.Scales) {
                $type = Get-ArtNodeType $byPath $file $sc.NodePath 0
                if ($type -notin 'Sprite2D', 'AnimatedSprite2D', 'TileMapLayer') { continue }
                if ($sc.X -eq [math]::Round($sc.X) -and $sc.Y -eq [math]::Round($sc.Y)) { continue }
                $found.Add([pscustomobject]@{ Rule = 'wholeScale'; File = $file.Path; Line = $sc.Line; Message = "$($sc.Node) ($type) is scaled by ($($sc.X.ToString([cultureinfo]::InvariantCulture)), $($sc.Y.ToString([cultureinfo]::InvariantCulture))), not whole numbers; list the path under exceptions.wholeScale if it is deliberate (a tween, parallax)" })
            }
        }
    }
    $classes = @($Config.classes.Keys | Where-Object {
        ($Config.classes[$_].Contains('palette') -and $Config.classes[$_]['palette'] -ne $false) -or $Config.classes[$_].Contains('grid') })
    if ($classes.Count -eq 0) { return @($found) }
    $rows = Read-StylePaletteRows $StyleGuide
    $all = @((Read-StylePalette $StyleGuide).colours)
    $pngs = @(foreach ($file in @(Find-ProjectFiles -Root $ProjectDir -Filter '*.png')) {
        $path = [System.IO.Path]::GetRelativePath($ProjectDir, $file.FullName) -replace '\\', '/'
        if ($path -notmatch $script:ArtScanExclude) { [pscustomobject]@{ Path = $path; Info = $file } }
    })
    Import-PaletteCheck
    # The decoder is part of the key: a fixed Palette.cs re-reads every image once.
    $decoder = (Get-FileHash -LiteralPath (Join-Path $PSScriptRoot '../tools/Palette.cs') -Algorithm SHA256).Hash.Substring(0, 12)
    $cacheFile = Join-Path $ProjectDir '.godot/hyperdot-art-cache.json'
    $cache = @{}
    if (Test-Path -LiteralPath $cacheFile) {
        try {
            $read = Get-Content -LiteralPath $cacheFile -Raw | ConvertFrom-Json -AsHashtable
            if ($read -is [System.Collections.IDictionary] -and $read['version'] -eq 1 -and $read['files'] -is [System.Collections.IDictionary]) { $cache = $read['files'] }
        } catch { $cache = @{} }
    }
    $fresh = @{}
    $done = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($class in $classes) {
        $rules = $Config.classes[$class]
        $regex = [regex]::new((ConvertTo-AssetPathRegex $rules.glob), 'IgnoreCase')
        $named = if ($rules.Contains('palette') -and $rules['palette'] -is [string]) { $rules['palette'] } else { $null }
        if ($named -and $named -cnotin @($rows.groups)) {
            $found.Add([pscustomobject]@{ Rule = 'source'; File = 'art.json'; Line = 0; Message = "class $class names the palette group '$named', which the Palette table in docs/STYLE.md does not have (groups: $(@($rows.groups) -join ', '))" })
            continue
        }
        foreach ($png in $pngs) {
            if (-not $regex.IsMatch($png.Path) -or -not $done.Add($png.Path)) { continue }
            # The palette: a named group (with UI); with true, the image's own group by art.json "groups" when a glob there
            # matches its path, else every colour of the table (sprites live apart from the scenes the groups map).
            $colours = @(if (-not $rules.Contains('palette') -or $rules['palette'] -eq $false) { }
                elseif ($named) { Get-StylePaletteColours $rows $named }
                else {
                    $group = $null
                    foreach ($glob in $Config.groups.Keys) { if ($png.Path -match (ConvertTo-AssetPathRegex $glob)) { $group = $Config.groups[$glob]; break } }
                    if ($group) { Get-StylePaletteColours $rows $group } else { $all }
                })
            $key = "$decoder|$($png.Info.Length)|$($png.Info.LastWriteTimeUtc.Ticks)|$($Config.tolerance)|$($colours -join ',')"
            $result = $null
            $hit = $cache.ContainsKey($png.Path) ? $cache[$png.Path] : $null
            if ($hit -is [System.Collections.IDictionary] -and $hit['key'] -eq $key -and $hit['result'] -is [System.Collections.IDictionary]) { $result = $hit['result'] }
            else {
                try {
                    $check = [GodotCi.SpriteCheck]::Analyze([GodotCi.PngImage]::Read($png.Info.FullName), [int[]]@($colours | ForEach-Object { [Convert]::ToInt32($_.Substring(1), 16) }), $Config.tolerance, 3)
                    $result = @{ width = $check.Width; height = $check.Height; translucent = $check.Translucent; opaque = $check.Opaque; offPixels = $check.OffPalettePixels
                        colours = @($check.Colours | ForEach-Object { @{ hex = $_.Hex; pixels = $_.Pixels; nearest = $_.Nearest; deltaE = $_.DeltaE } }) }
                } catch {
                    # A fault in the file (not a PNG, cut short, interlaced) is the file's and is kept; anything else (a file
                    # locked while saved, a missing type) is reported this time only.
                    $inner = $_.Exception.GetBaseException()
                    $result = @{ error = ($inner.Message.Replace($png.Info.FullName, "res://$($png.Path)")); keep = ($inner -is [System.IO.InvalidDataException]) }
                }
            }
            if (-not $result.Contains('error') -or $result['keep']) { $fresh[$png.Path] = @{ key = $key; result = $result } }
            $add = { param([string]$Message) $found.Add([pscustomobject]@{ Rule = 'source'; File = $png.Path; Line = 0; Message = "class $class`: $Message" }) }
            if ($result.Contains('error')) { & $add "cannot be read: $($result['error'])"; continue }
            if ($colours.Count -and [int]$result['offPixels'] -gt 0) {
                $list = @($result['colours'] | ForEach-Object { "$($_['hex']) x$($_['pixels']) (nearest $($_['nearest']), dE00 $($_['deltaE']))" }) -join ', '
                & $add "$($result['offPixels']) of $($result['opaque']) opaque pixels are off the palette: $list"
            }
            if ($rules.Contains('grid')) {
                $grid = [int]$rules['grid']
                if ([int]$result['width'] % $grid -or [int]$result['height'] % $grid) { & $add "is $($result['width'])x$($result['height']), not a multiple of the $grid px grid" }
            }
            if ($pixel -and [int]$result['translucent'] -gt 0) { & $add "has $($result['translucent']) semi-transparent pixel(s) in a pixel-art style (stray soft edges)" }
        }
    }
    # Only the images checked now are kept, so a deleted or renamed file leaves the cache.
    try {
        New-Item -ItemType Directory -Force (Split-Path $cacheFile) | Out-Null
        ConvertTo-Json -InputObject ([ordered]@{ version = 1; files = $fresh }) -Depth 8 -Compress | Set-Content -LiteralPath $cacheFile -Encoding utf8
    } catch { Write-CiLog "art: the cache $cacheFile could not be written: $($_.Exception.Message)" }
    return @($found)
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
