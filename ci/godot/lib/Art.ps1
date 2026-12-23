# The `art` runner (docs/art-checks.md): a static read of the project's scenes and resources against docs/STYLE.md, switched
# on by art.json next to project.godot. Without Godot, like the architecture runner. It checks:
#   palette   colours in Themes, theme_override_colors, ColorRect colours and StyleBoxFlat fills against the palette group of
#             each scene that uses them (art.json "groups"; a resource counts against every scene that loads it, the
#             project Theme against all), within art.json "tolerance" (CIEDE2000, default 3), RGB only
#   override  theme colours, fonts and StyleBoxes set on a node instead of in the shared Theme
#   font      fonts (FontFile resources, the project's custom font) that are not in STYLE.md's Type table
#   shape     StyleBoxes against STYLE.md's Shapes table: those in files, and with Godot (tools/styles.gd) the ones each
#             Control of a UI scene draws, Godot's default theme's included
#   icons     the icons of a class with "icons": true used in scenes, Themes and code against STYLE.md's Icons table
#   lineup    every scene or model of a "lineup": true class instanced in the game's lineup scene (art.json "lineup")
#   material  StandardMaterial3D and ORMMaterial3D textures: feature flags, normal maps and their imports, mipmaps, metallic
#   albedo    the albedo of those materials against real surfaces (sRGB luminance 30-240, metals 160 and up)
#   (and import, filter, source, wholeScale, environment, budget, density and scale: docs/art-checks.md)
# Findings are warnings until the art lock: once plan.json's beta.artlock gate is done (or, without a plan, art.json says
# "strict": true) they fail the run. Every scan skips addons/ and tests/. Besides findings.json it writes
# art-inventory.json: every colour the scenes and resources set, with the files and lines that set it.

$script:ArtKeys = 'style', 'tolerance', 'groups', 'classes', 'lineup', 'reference', 'checks', 'exceptions', 'strict', 'foreground'
$script:ArtChecks = 'colours', 'fonts', 'lineup', 'imports', 'sources', 'environment', 'budgets', 'materials', 'albedo', 'shapes', 'icons', 'textures'
$script:ArtClassRules = 'glob', 'lineup', 'grid', 'palette', 'import', 'texelDensity', 'maxTriangles', 'height', 'icons'
$script:ArtRules = [ordered]@{
    'palette'  = 'A colour set in a Theme, a node override, a ColorRect or a StyleBoxFlat that is not in the palette group of the scenes using it (look)'
    'override' = 'A theme colour, font or StyleBox set on one node; put it in the shared Theme, as a type variation if it differs, so every screen changes together (look)'
    'font'     = 'A font that is not in the Type table of docs/STYLE.md, or a font the table names that does not exist (typography)'
    'import'   = 'A texture imported against its class''s "import" rules in art.json (mipmaps, compress, detect3d, maxSize), or new imports defaulting against the pixel-art rules (asset-pipeline)'
    'filter'   = 'A node drawing a texture of a class with an "import" "filter" rule, with another texture filter (its own, a parent''s, or the project default) (asset-pipeline)'
    'source'   = 'A source image (PNG) of a class with "palette" or "grid": opaque pixels off its palette group, a size not a multiple of the grid, semi-transparent pixels in a pixel-art style, or a file that cannot be read (asset-pipeline)'
    'wholeScale' = 'A Sprite2D, AnimatedSprite2D or TileMapLayer scaled by a fraction in a pixel-art game, so its pixels end up uneven sizes (asset-pipeline)'
    'environment' = 'A grading value written in a scene or resource outside its Grading row of docs/STYLE.md, a value differing between levels of one palette group, or a level that embeds its own Environment when the Grading table sets Environment values (look)'
    'budget'   = 'A 3D scene or model of a class with "maxTriangles" over its triangle budget (performance)'
    'density'  = 'A 3D scene or model of a class with "texelDensity" whose textured surfaces fall outside its range of texture pixels per metre, so it looks sharper or blurrier than its neighbours (asset-pipeline)'
    'scale'    = 'A 3D scene or model of a class with "height" outside its range once scaled by the reference object, or a reference object whose measured height is not the one art.json gives (an import scale is off)'
    'material' = 'A StandardMaterial3D or ORMMaterial3D with a texture whose feature is off, a normal map imported or used as colour (or a colour image as a normal map), a texture sampled with mipmaps but imported without them, or a metallic value between metal and not (materials)'
    'albedo'   = 'A StandardMaterial3D or ORMMaterial3D whose albedo (colour, or texture times colour) is darker or brighter than any real opaque surface: under 30 or over 240 sRGB luminance for a non-metal, under 160 for a metal (materials)'
    'shape'    = 'A StyleBox outside its row of the Shapes table in docs/STYLE.md: another kind of box, or a corner radius, border, shadow, anti-aliasing or texture the row does not allow, set in a file or left to Godot''s default theme (look)'
    'icons'    = 'An icon (art.json classes with "icons": true) used in a scene, Theme or script but not in the Icons table of docs/STYLE.md, one icon listed under two meanings, one meaning in two rows, or a listed icon or region that does not exist (look)'
    'lineup'   = 'A character or prop scene (art.json classes with "lineup": true) not instanced in the lineup scene, so it was never judged beside the others (look)'
}
# The rules each "checks" name of art.json turns off (override goes with colours, fonts and shapes together).
$script:ArtCheckRules = [ordered]@{
    colours = @('palette'); fonts = @('font'); shapes = @('shape'); icons = @('icons'); imports = @('import', 'filter'); environment = @('environment')
    budgets = @('budget', 'density', 'scale'); sources = @('source', 'wholeScale'); materials = @('material'); albedo = @('albedo'); lineup = @('lineup')
}
$script:ArtGradingSections = '^(Environment|CameraAttributes(Practical|Physical)?|ShaderMaterial|WorldEnvironment|Camera3D|CanvasModulate|(Directional|Omni|Spot|Area)Light3D|(Directional|Point)Light2D|LightmapGI|VoxelGI|ReflectionProbe|Sky|(Physical|Panorama|Procedural)SkyMaterial|FogVolume|FogMaterial)$'
$script:ArtScanExclude = '^(tests?|addons)/|/(tests?)/'
# BaseMaterial3D's texture slots (Godot 4.8) and the flag that must be on for each to be drawn ($null: always drawn).
$script:ArtMaterialSlots = [ordered]@{
    albedo_texture = $null; orm_texture = $null; metallic_texture = $null; roughness_texture = $null; normal_texture = 'normal_enabled'
    emission_texture = 'emission_enabled'; rim_texture = 'rim_enabled'; clearcoat_texture = 'clearcoat_enabled'; anisotropy_flowmap = 'anisotropy_enabled'
    ao_texture = 'ao_enabled'; heightmap_texture = 'heightmap_enabled'; subsurf_scatter_texture = 'subsurf_scatter_enabled'
    subsurf_scatter_transmittance_texture = 'subsurf_scatter_transmittance_enabled'; backlight_texture = 'backlight_enabled'
    refraction_texture = 'refraction_enabled'; bent_normal_texture = 'bent_normal_enabled'; detail_mask = 'detail_enabled'
    detail_albedo = 'detail_enabled'; detail_normal = 'detail_enabled'
}
$script:ArtNormalSlots = 'normal_texture', 'detail_normal', 'bent_normal_texture'
$script:ArtColourSlots = 'albedo_texture', 'detail_albedo', 'emission_texture'
# Poly Haven and ambientCG names end in a resolution (rock_nor_gl_1k, Rock_Color_2K).
# Seconds a run spends decoding images the texture inventory has not cached yet (Get-ArtTextureInventory).
$script:ArtTextureBudgetSeconds = 10
$script:ArtNormalName ='(?i)[_\-.](n|nrm|nor|norm|normal|normals|normalmap)([_\-.]?(gl|dx|opengl|directx))?([_\-.]\d+k)?$'
$script:ArtColourName = '(?i)[_\-.](albedo|basecolou?r|base_colou?r|diffuse|diff|col|colou?r)([_\-.]\d+k)?$'

# art.json, read and checked: Config (every key, with defaults) and Problems (messages; the runner fails on them, doctor
# warns). A missing file is an empty config.
function Read-ArtConfig([string]$ProjectDir) {
    $config = [ordered]@{ exists = $false; style = $null; tolerance = 3.0; groups = [ordered]@{}; classes = [ordered]@{}; lineup = $null
        reference = $null; checks = [ordered]@{}; exceptions = [ordered]@{}; strict = $false; foreground = 'hyperdot_foreground' }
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
    if ($art.Contains('foreground')) {
        if ($art['foreground'] -is [string] -and $art['foreground'] -match '^[A-Za-z_][A-Za-z0-9_]*$') { $config.foreground = $art['foreground'] }
        else { $problems.Add('art.json: "foreground" is the name of the node group shot measures against its surround (default hyperdot_foreground)') }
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
            if ($rule -cnotin $script:ArtRules.Keys) {
                $near = Get-ClosestName $rule @($script:ArtRules.Keys)
                $problems.Add("art.json: unknown rule '$rule' in ""exceptions""$(if ($near) { " (did you mean '$near'?)" }); rules: $($script:ArtRules.Keys -join ', ')")
                continue
            }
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
            if ($class.Contains('icons') -and $class['icons'] -isnot [bool]) { $problems.Add("art.json: classes.$name.icons is true or false") }
            if ($class.Contains('import')) { foreach ($p in @(Test-ArtImportRules $name $class['import'])) { $problems.Add($p) } }
            if ($class.Contains('palette') -and -not ($class['palette'] -is [bool] -or ($class['palette'] -is [string] -and $class['palette']))) { $problems.Add("art.json: classes.$name.palette is true (the image's own group, by art.json ""groups"") or a palette group's name") }
            if ($class.Contains('grid') -and -not (($class['grid'] -is [int] -or $class['grid'] -is [long]) -and $class['grid'] -ge 1)) { $problems.Add("art.json: classes.$name.grid is a whole number of pixels") }
            foreach ($range in 'texelDensity', 'height') {
                if (-not $class.Contains($range)) { continue }
                $pair = @($class[$range])
                if ($pair.Count -ne 2 -or @($pair | Where-Object { -not ($_ -is [int] -or $_ -is [long] -or $_ -is [double]) }).Count -or $pair[0] -gt $pair[1] -or $pair[0] -lt 0) {
                    $problems.Add("art.json: classes.$name.$range is [low, high] $(if ($range -eq 'height') { 'in metres' } else { 'in texture pixels per metre' })")
                }
            }
            if ($class.Contains('maxTriangles') -and -not (($class['maxTriangles'] -is [int] -or $class['maxTriangles'] -is [long]) -and $class['maxTriangles'] -ge 1)) { $problems.Add("art.json: classes.$name.maxTriangles is a whole number") }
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
        $refHeight = if ($ref -is [System.Collections.IDictionary]) { $ref['height'] } else { $null }
        if ($ref -isnot [System.Collections.IDictionary] -or $ref['scene'] -isnot [string] -or -not ($refHeight -is [int] -or $refHeight -is [long] -or $refHeight -is [double]) -or $refHeight -le 0) {
            $problems.Add('art.json: "reference" is { "scene": "<path>", "height": <metres> }')
        } else { $config.reference = [ordered]@{ scene = (ConvertTo-ArtPath $ref['scene']); height = [double]$refHeight } }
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
        Textures = [System.Collections.Generic.List[object]]::new(); Scales = [System.Collections.Generic.List[object]]::new()
        Ids = @{}; Sections = [System.Collections.Generic.List[object]]::new(); Materials = [System.Collections.Generic.List[object]]::new()
        Boxes = [System.Collections.Generic.List[object]]::new(); StyleUses = [System.Collections.Generic.List[object]]::new(); BaseTypes = @{}
        Atlases = @{}; IconUses = [System.Collections.Generic.List[object]]::new(); Type = '' }
    $ids = $entry.Ids
    $sectionType = ''; $resourceType = ''; $node = ''; $nodePath = $null; $number = 0; $subId = $null; $section = $null
    foreach ($line in [System.IO.File]::ReadLines($FullName)) {
        $number++
        if ($line.StartsWith('[')) {
            $node = ''; $nodePath = $null; $subId = $null; $section = $null
            $type = [regex]::Match($line, '\btype="(?<t>[^"]+)"')
            $sectionType = if ($type.Success) { $type.Groups['t'].Value } else { '' }
            if ($line.StartsWith('[gd_resource') -or $line.StartsWith('[gd_scene')) {
                $resourceType = $sectionType
                $entry.Type = $sectionType
                $uid = [regex]::Match($line, '\buid="(?<u>uid://[^"]+)"')
                if ($uid.Success) { $entry.Uid = $uid.Groups['u'].Value }
            }
            elseif ($line.StartsWith('[resource]')) {
                $sectionType = $resourceType
                if ($sectionType -match $script:ArtGradingSections) {
                    $section = [pscustomobject]@{ Type = $sectionType; Id = '.'; NodePath = $null; Node = ''; Line = $number; Props = [ordered]@{} }
                    $entry.Sections.Add($section)
                } elseif ($sectionType -match '^(Standard|ORM)Material3D$') {
                    $section = [pscustomobject]@{ Type = $sectionType; Id = '.'; NodePath = $null; Node = ''; Line = $number; Props = [ordered]@{} }
                    $entry.Materials.Add($section)
                } elseif ($sectionType -match '^StyleBox|^AtlasTexture$') {
                    $section = [pscustomobject]@{ Type = $sectionType; Id = '.'; NodePath = $null; Node = ''; Line = $number; Props = [ordered]@{} }
                    if ($sectionType -eq 'AtlasTexture') { $entry.Atlases['.'] = $section } else { $entry.Boxes.Add($section) }
                }
            }
            elseif ($line.StartsWith('[sub_resource ')) {
                $subId = [regex]::Match($line, '\bid="(?<id>[^"]+)"').Groups['id'].Value
                $entry.SubRefs[$subId] = [System.Collections.Generic.List[string]]::new()
                if ($sectionType -match $script:ArtGradingSections) {
                    $section = [pscustomobject]@{ Type = $sectionType; Id = $subId; NodePath = $null; Node = ''; Line = $number; Props = [ordered]@{} }
                    $entry.Sections.Add($section)
                } elseif ($sectionType -match '^(Standard|ORM)Material3D$') {
                    $section = [pscustomobject]@{ Type = $sectionType; Id = $subId; NodePath = $null; Node = ''; Line = $number; Props = [ordered]@{} }
                    $entry.Materials.Add($section)
                } elseif ($sectionType -match '^StyleBox|^AtlasTexture$') {
                    # StyleBoxes for the shape check, AtlasTextures (an icon cut from a sheet) for the icon check.
                    $section = [pscustomobject]@{ Type = $sectionType; Id = $subId; NodePath = $null; Node = ''; Line = $number; Props = [ordered]@{} }
                    if ($sectionType -eq 'AtlasTexture') { $entry.Atlases[$subId] = $section } else { $entry.Boxes.Add($section) }
                }
            }
            elseif ($line.StartsWith('[node ')) {
                $node = [regex]::Match($line, '\bname="(?<n>[^"]+)"').Groups['n'].Value
                $parent = [regex]::Match($line, '\bparent="(?<p>[^"]*)"')
                $nodePath = if (-not $parent.Success) { '.' } elseif ($parent.Groups['p'].Value -eq '.') { $node } else { "$($parent.Groups['p'].Value)/$node" }
                # Every node: the grading check assembles scenes from their bases and instances, so an override written on a
                # node without a type (a light of an inherited scene) and a Control's material count too.
                $section = [pscustomobject]@{ Type = $sectionType; Id = $null; NodePath = $nodePath; Node = $node; Line = $number; Props = [ordered]@{} }
                $entry.Sections.Add($section)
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
        # The sections the grading check reads (Environment, camera attributes, shader materials, lights, CanvasModulate,
        # and the nodes that hold them), with their properties as written; every node's transform too, for a sun under a rig.
        if ($section -and ($null -eq $section.NodePath -or -not $section.Type -or $section.Type -match $script:ArtGradingSections -or
                $property -in 'visible', 'transform', 'top_level', 'material', 'anchors_preset', 'anchor_right', 'anchor_bottom', 'anchor_left', 'anchor_top')) {
            $section.Props[$property] = [pscustomobject]@{ Value = $value; Line = $number; File = $Path }
        }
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
        if ($property -like 'theme_override_colors/*' -or $property -like 'theme_override_fonts/*' -or $property -like 'theme_override_styles/*') {
            $entry.Overrides.Add([pscustomobject]@{ Node = $node; Property = $property; Line = $number })
        }
        # Where StyleBoxes and icons are used: a Theme's Type/styles/name and Type/icons/name (in a Theme file or one embedded
        # in a scene), a type variation's base type, and on a node theme_override_styles/name, an icon or a texture.
        $themed = [regex]::Match($property, '^(?<type>[A-Za-z_]\w*)/(?<kind>styles|icons|base_type)(/(?<name>\w+))?$')
        $resRef = [regex]::Match($value, '^(?<kind>Ext|Sub)Resource\("(?<id>[^"]+)"\)$')
        $refText = if (-not $resRef.Success) { $null } elseif ($resRef.Groups['kind'].Value -eq 'Sub') { "sub:$($resRef.Groups['id'].Value)" } elseif ($ids.ContainsKey($resRef.Groups['id'].Value)) { "ext:$($ids[$resRef.Groups['id'].Value])" } else { $null }
        if ($null -eq $nodePath -and $themed.Success) {
            switch ($themed.Groups['kind'].Value) {
                'base_type' { if ($value -match '^&?"(?<b>\w+)"$') { $entry.BaseTypes[$themed.Groups['type'].Value] = $Matches.b } }
                'styles' { if ($refText -and $themed.Groups['name'].Success) { $entry.StyleUses.Add([pscustomobject]@{ Type = $themed.Groups['type'].Value; Name = $themed.Groups['name'].Value; NodePath = $null; Ref = $refText; Line = $number }) } }
                'icons' { if ($refText) { $entry.IconUses.Add([pscustomobject]@{ Node = ''; Property = $property; Ref = $refText; Line = $number }) } }
            }
        } elseif ($null -ne $nodePath -and $refText) {
            if ($property -match '^theme_override_styles/(?<name>\w+)$') {
                $entry.StyleUses.Add([pscustomobject]@{ Type = $sectionType; Name = $Matches.name; NodePath = $nodePath; Ref = $refText; Line = $number })
            } elseif ($property -match '^(texture|icon|texture_\w+|theme_override_icons/\w+)$') {
                $entry.IconUses.Add([pscustomobject]@{ Node = $node; Property = $property; Ref = $refText; Line = $number })
            }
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

# Of the last Get-ArtFindings (#480): why each rule that judged nothing did not run, and what stopped one before it was done
# (Godot crashed, or ran out of frames), by rule. The runner reports the first as skipped cases and the second as failed ones.
$script:ArtSkips = [ordered]@{}
$script:ArtStops = [ordered]@{}
# Every file the material and albedo rules could not read, whole (the notes name the first 20 of each): art-unread.json.
$script:ArtUnread = [ordered]@{ materials = @(); pixels = @() }
function Format-ArtPaths([string[]]$Paths) { return (@($Paths | Select-Object -First 20 | ForEach-Object { "res://$_" }) -join ', ') + $(if ($Paths.Count -gt 20) { " and $($Paths.Count - 20) more (all in art-unread.json)" } else { '' }) }
function Add-ArtSkip([string[]]$Rules, [string]$Why) { foreach ($rule in $Rules) { if (-not $script:ArtSkips.Contains($rule)) { $script:ArtSkips[$rule] = $Why } } }

# The game's files that can hold a material the material and albedo checks do not read: models, whose materials the importer
# makes, and scenes and resources that are not text or have another extension.
function Get-ArtUnreadMaterialFiles([string]$ProjectDir) {
    $extensions = [System.Collections.Generic.HashSet[string]]::new([string[]]@('.glb', '.gltf', '.blend', '.fbx', '.dae', '.obj', '.scn', '.res', '.material'), [StringComparer]::OrdinalIgnoreCase)
    return @(foreach ($file in @(Find-ProjectFiles -Root $ProjectDir -Filter '*')) {
            if (-not $extensions.Contains($file.Extension)) { continue }
            $path = [System.IO.Path]::GetRelativePath($ProjectDir, $file.FullName) -replace '\\', '/'
            if ($path -notmatch $script:ArtScanExclude) { $path }
        })
}

# The checks: findings (rule, file, line, message), notes (what could not be checked, and why), and by rule what did not run
# (Skips) and what stopped before it was done (Stops).
function Get-ArtFindings($Info, $Config, [string]$ResultsDir = '') {
    $projectDir = $Info.ProjectDir
    $findings = [System.Collections.Generic.List[object]]::new()
    $notes = [System.Collections.Generic.List[string]]::new()
    $script:ArtSkips = [ordered]@{}
    $script:ArtStops = [ordered]@{}
    $script:ArtUnread = [ordered]@{ materials = @(); pixels = @() }
    $add = {
        param([string]$Rule, [string]$File, [int]$Line, [string]$Message)
        if ($Config.exceptions.Contains($Rule) -and (Test-ArtPathMatch $File @($Config.exceptions[$Rule]))) { return }
        $findings.Add([pscustomobject]@{ Rule = $Rule; File = "res://$File"; Line = $Line; Message = $Message })
    }
    $checkOn = { param([string]$Name) -not ($Config.checks.Contains($Name) -and $Config.checks[$Name] -eq $false) }
    foreach ($check in $script:ArtCheckRules.Keys) { if (-not (& $checkOn $check)) { Add-ArtSkip $script:ArtCheckRules[$check] "turned off in art.json (""checks"": { ""$check"": false })" } }
    if (@('colours', 'fonts', 'shapes' | Where-Object { & $checkOn $_ }).Count -eq 0) { Add-ArtSkip 'override' 'turned off in art.json with the checks colours, fonts and shapes' }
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
            Add-ArtSkip 'palette' $flat.problem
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
    # Theme colours set on a node go with the colour checks, theme fonts with the font checks, StyleBoxes with the shapes.
    foreach ($file in $files) {
        foreach ($o in $file.Overrides) {
            $kind = if ($o.Property -like 'theme_override_colors/*') { 'colours' } elseif ($o.Property -like 'theme_override_styles/*') { 'shapes' } else { 'fonts' }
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
        $noFonts = if (-not $styleGuide) { 'there is no docs/STYLE.md' }
            elseif ($typeRows.Count -eq 0) { 'docs/STYLE.md has no Type table (Role | Font | Weight | Size at 1080p | Line spacing | Use)' }
            elseif (-not $typeRows[0].Contains('Font')) { 'the Type table in docs/STYLE.md has no Font column' }
            elseif ($fonts.Count -eq 0) { 'the Type table in docs/STYLE.md names no font file (res://...) yet' }
        if ($noFonts) { $notes.Add("No font check: $noFonts"); Add-ArtSkip 'font' $noFonts }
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

    # Findings about a STYLE.md row point at the style guide as it is named, not as res://.
    $report = { param($f) if ($f.File -eq $styleName) { $findings.Add($f) } else { & $add $f.Rule $f.File $f.Line $f.Message } }
    if (& $checkOn 'shapes') { foreach ($f in @(Get-ArtShapeFindings $projectDir $files $styleGuide $styleName $ResultsDir $notes)) { & $report $f } }
    if (& $checkOn 'icons') { foreach ($f in @(Get-ArtIconFindings $projectDir $Config $files $styleGuide $styleName $notes)) { & $report $f } }
    if (& $checkOn 'imports') { foreach ($f in @(Get-ArtImportFindings $projectDir $Config $files $projectGodot)) { & $add $f.Rule $f.File $f.Line $f.Message } }
    if (& $checkOn 'environment') { foreach ($f in @(Get-ArtGradingFindings $projectDir $Config $files $styleGuide $groupOf $notes)) { & $add $f.Rule $f.File $f.Line $f.Message } }
    if (& $checkOn 'budgets') { foreach ($f in @(Get-ArtMeshFindings $projectDir $Config $ResultsDir $notes)) { & $add $f.Rule $f.File $f.Line $f.Message } }
    if (& $checkOn 'sources') { foreach ($f in @(Get-ArtSourceFindings $projectDir $Config $files $styleGuide $notes)) { & $add $f.Rule $f.File $f.Line $f.Message } }
    $stats = New-ArtTextureStats $projectDir $notes
    if ((& $checkOn 'materials') -or (& $checkOn 'albedo')) {
        $unread = @(Get-ArtUnreadMaterialFiles $projectDir)
        $script:ArtUnread['materials'] = $unread
        if ($unread.Count) { $notes.Add("Materials not read in $($unread.Count) file(s), so the material and albedo rules did not judge them (they read .tscn and .tres): $(Format-ArtPaths $unread)") }        foreach ($f in @(Get-ArtMaterialFindings $projectDir $Config $files (& $checkOn 'materials') (& $checkOn 'albedo') $notes $stats)) { & $add $f.Rule $f.File $f.Line $f.Message }
    }
    # The inventory informs; it judges nothing, so nothing in it may end the run.
    $textures = $null
    if (& $checkOn 'textures') {
        try { $textures = Get-ArtTextureInventory $projectDir $files (Read-StylePaletteRows $styleGuide) $stats }
        catch { $notes.Add("art-textures.json was not written: $($_.Exception.Message)") }
    }
    Save-ArtTextureStats $stats

    $lineupClasses = @($Config.classes.Keys | Where-Object { $Config.classes[$_].Contains('lineup') -and $Config.classes[$_]['lineup'] -eq $true })
    if ($lineupClasses.Count -eq 0) { Add-ArtSkip 'lineup' 'no class in art.json has "lineup": true' }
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
            if ($members.Count -eq 0) { Add-ArtSkip 'lineup' 'no scene or model is in a class with "lineup": true' }
            foreach ($path in $members.Keys) {
                if (-not $inLineup.Contains($path)) { & $add 'lineup' $path 0 "is in the class $($members[$path]) but not instanced in the lineup scene res://$($Config.lineup)" }
            }
        }
    }
    return [pscustomobject]@{ Findings = @($findings); Notes = @($notes); Inventory = @(Get-ArtColourInventory $files); Textures = $textures; Skips = $script:ArtSkips; Stops = $script:ArtStops; Unread = $script:ArtUnread }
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
    if ($classes.Count -eq 0) { Add-ArtSkip 'import', 'filter' 'no class in art.json has "import" rules'; return @() }
    if (@($classes | Where-Object { (Get-ArtImportRules $Config $_).Contains('filter') }).Count -eq 0) { Add-ArtSkip 'filter' 'no class in art.json has a "filter" rule in "import"' }
    # One walk of the project for every image format Godot imports as a texture.
    $extensions = [System.Collections.Generic.HashSet[string]]::new([string[]]@('.png', '.webp', '.jpg', '.jpeg', '.svg', '.tga', '.bmp'), [StringComparer]::OrdinalIgnoreCase)
    $images = @(foreach ($file in @(Find-ProjectFiles -Root $ProjectDir -Filter '*')) {
        if (-not $extensions.Contains($file.Extension)) { continue }
        $path = [System.IO.Path]::GetRelativePath($ProjectDir, $file.FullName) -replace '\\', '/'
        if ($path -notmatch $script:ArtScanExclude) { $path }
    })
    $classOf = @{}
    $ruled = $false; $filtered = $false
    foreach ($class in $classes) {
        $rules = Get-ArtImportRules $Config $class
        $regex = [regex]::new((ConvertTo-AssetPathRegex $Config.classes[$class].glob), 'IgnoreCase')
        $mine = @($images | Where-Object { $regex.IsMatch($_) -and -not $classOf.ContainsKey($_) })
        foreach ($image in $mine) { $classOf[$image] = $class }
        if ($mine.Count) { $ruled = $true; if ($rules.Contains('filter')) { $filtered = $true } }
        foreach ($p in (Get-TextureImportProblems $ProjectDir $mine $rules)) {
            $found.Add([pscustomobject]@{ Rule = 'import'; File = $p.file; Line = 0; Message = "class $class`: $($p.message) (re-import with the class's settings, or set them in an import preset)" })
        }
    }
    if (-not $ruled -and $Config.style -ne 'pixel') { Add-ArtSkip 'import' 'no image is in a class with "import" rules' }
    if (-not $filtered) { Add-ArtSkip 'filter' 'no image is in a class with a "filter" rule in "import"' }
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

# Materials (#409): every StandardMaterial3D and ORMMaterial3D written in a scene or resource (not ShaderMaterials, not the
# materials inside a .glb). The material rule: a texture in a slot whose feature flag is off (Godot draws nothing); a normal
# map imported for VRAM as colour, or imported as a normal map but used as colour; a texture in a normal slot that does not
# decode to tangent-space normals, or a normal map in a colour slot (by name, or by its pixels for a PNG); a texture sampled
# with mipmap filtering but imported without mipmaps (Godot's Detect 3D only fires for a material edited in the editor);
# metallic between 0.1 and 0.9 without a texture. The albedo rule: albedo outside the range of real opaque surfaces
# (physicallybased.info): sRGB luminance 30-240 for a non-metal, 160 and up for a metal. PNG results are cached in
# .godot/hyperdot-material-cache.json.
function Get-ArtMaterialFindings([string]$ProjectDir, $Config, $Files, [bool]$Materials, [bool]$Albedo, $Notes, $Stats) {
    $found = [System.Collections.Generic.List[object]]::new()
    $inv = [cultureinfo]::InvariantCulture
    $add = { param([string]$Rule, [string]$File, [int]$Line, [string]$Message) $found.Add([pscustomobject]@{ Rule = $Rule; File = $File; Line = $Line; Message = $Message }) }
    $all = @(foreach ($file in $Files) { if ($file.Path -notmatch $script:ArtScanExclude) { foreach ($m in $file.Materials) { [pscustomobject]@{ File = $file; Section = $m } } } })
    if ($all.Count -eq 0) { Add-ArtSkip 'material', 'albedo' 'no .tscn or .tres of the game has a StandardMaterial3D or ORMMaterial3D (materials in models and binary files are not read)'; return @() }
    $notPng = [System.Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal)
    $judged = 0
    $imageExt = '(?i)\.(png|webp|jpe?g|svg|tga|bmp|exr|hdr|ktx|dds)$'
    $classRegex = @(foreach ($class in $Config.classes.Keys) { [pscustomobject]@{ Class = $class; Regex = [regex]::new((ConvertTo-AssetPathRegex $Config.classes[$class].glob), 'IgnoreCase') } })
    $classOf = { param([string]$Path) foreach ($c in $classRegex) { if ($c.Regex.IsMatch($Path)) { return $c.Class } }; return $null }
    $imports = @{}
    $importOf = {
        param([string]$Path)
        if (-not $imports.ContainsKey($Path)) {
            $file = Join-Path $ProjectDir "$Path.import"
            $imports[$Path] = if (Test-Path -LiteralPath $file) { Read-TextureImport $file } else { $null }
        }
        $imports[$Path]
    }
    $number = { param($Prop, [double]$Default) if ($null -eq $Prop) { $Default } else { $v = 0.0; if ([double]::TryParse($Prop.Value, [System.Globalization.NumberStyles]::Float, $inv, [ref]$v)) { $v } else { $Default } } }
    $isTrue = { param($Props, [string]$Name) $Props.Contains($Name) -and $Props[$Name].Value -eq 'true' }
    $statsOf = { param([string]$Path, [double[]]$Tint, [bool]$Normal) if ($Path -notmatch '(?i)\.png$') { [void]$notPng.Add($Path) }; Get-ArtTextureStats $Stats $Path $Tint $Normal }
    $toLinear = { param([double]$c) $c = [math]::Min(1.0, [math]::Max(0.0, $c)); if ($c -le 0.04045) { $c / 12.92 } else { [math]::Pow(($c + 0.055) / 1.055, 2.4) } }
    $toSrgb255 = { param([double]$c) $c = [math]::Min(1.0, [math]::Max(0.0, $c)); [int][math]::Round(255 * $(if ($c -le 0.0031308) { $c * 12.92 } else { 1.055 * [math]::Pow($c, 1 / 2.4) - 0.055 })) }
    $importDone = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)

    foreach ($item in $all) {
        $file = $item.File; $mat = $item.Section; $props = $mat.Props
        $what = if ($mat.Id -eq '.') { $mat.Type } else { "$($mat.Type) $($mat.Id)" }
        $slots = [ordered]@{}
        foreach ($slot in $script:ArtMaterialSlots.Keys) {
            if (-not $props.Contains($slot)) { continue }
            $m = [regex]::Match($props[$slot].Value, '^ExtResource\("(?<id>[^"]+)"\)$')
            $path = if ($m.Success -and $file.Ids.ContainsKey($m.Groups['id'].Value)) { $file.Ids[$m.Groups['id'].Value] } else { $null }
            $slots[$slot] = [pscustomobject]@{ Path = $path; Line = $props[$slot].Line; Image = ($null -ne $path -and $path -match $imageExt) }
        }
        $suspectNormal = @{}
        if ($Materials) {
            # A texture whose feature is off is never sampled: the agent thinks it added a normal map, Godot draws a flat surface.
            foreach ($slot in $slots.Keys) {
                $flag = $script:ArtMaterialSlots[$slot]
                if ($flag -and -not (& $isTrue $props $flag)) {
                    & $add 'material' $file.Path $slots[$slot].Line "$what sets $slot but not $flag = true, so Godot never samples it"
                }
            }
            $filter = [int](& $number $(if ($props.Contains('texture_filter')) { $props['texture_filter'] } else { $null }) 3)
            foreach ($slot in $slots.Keys) {
                $t = $slots[$slot]
                if (-not $t.Image) { continue }
                $stem = [System.IO.Path]::GetFileNameWithoutExtension($t.Path)
                $isNormalSlot = $slot -in $script:ArtNormalSlots
                $params = & $importOf $t.Path
                if ($isNormalSlot -and $stem -match $script:ArtColourName) {
                    & $add 'material' $file.Path $t.Line "$what uses res://$($t.Path) as $slot, but its name says it is a colour (albedo) image, not a normal map"
                } elseif ($slot -in $script:ArtColourSlots -and $stem -match $script:ArtNormalName) {
                    & $add 'material' $file.Path $t.Line "$what uses res://$($t.Path) as $slot, but its name says it is a normal map"
                    $suspectNormal[$t.Path] = $true
                } elseif ($slot -in $script:ArtNormalSlots + $script:ArtColourSlots) {
                    $s = & $statsOf $t.Path @(1.0, 1.0, 1.0) $isNormalSlot
                    if ($s -and $isNormalSlot -and [double]$s['normalLike'] -lt 0.8) {
                        & $add 'material' $file.Path $t.Line "$what uses res://$($t.Path) as $slot, but only $([math]::Round(100 * [double]$s['normalLike']))% of its pixels decode to unit normals facing out (mean RGB $($s['r']), $($s['g']), $($s['b']); a tangent-space normal map is near 128, 128, 255): a colour image or a height map? A height map goes in heightmap_texture"
                    } elseif ($s -and -not $isNormalSlot -and [double]$s['normalLike'] -ge 0.95 -and [double]$s['b'] -ge 200 -and [math]::Abs([double]$s['r'] - 128) -le 24 -and [math]::Abs([double]$s['g'] - 128) -le 24) {
                        & $add 'material' $file.Path $t.Line "$what uses res://$($t.Path) as $slot, but its pixels are a tangent-space normal map (mean RGB $($s['r']), $($s['g']), $($s['b'])); it belongs in normal_texture"
                        $suspectNormal[$t.Path] = $true
                    }
                }
                # The import settings belong to the image: reported once, on the image, unless it is an add-on's or a test's.
                if ($null -eq $params -or $t.Path -match $script:ArtScanExclude) { continue }
                $mode = if ($params.ContainsKey('compress/mode') -and $params['compress/mode'] -match '^\d+$') { [int]$params['compress/mode'] } else { 0 }
                $normalFlag = $params.ContainsKey('compress/normal_map') ? $params['compress/normal_map'] : '0'
                if ($isNormalSlot -and $mode -in 2, 4 -and $normalFlag -ne '1' -and $importDone.Add("$($t.Path)|normal")) {
                    & $add 'material' $t.Path 0 "is a normal map ($slot of $what in res://$($file.Path)) compressed for VRAM as colour (compress/normal_map=$normalFlag): blocky, banded shading. Set Normal Map to Enable in the Import dock (compress/normal_map=1) and reimport; Detect only works when the editor sees the material change"
                }
                if ($slot -in $script:ArtColourSlots -and $normalFlag -eq '1' -and $importDone.Add("$($t.Path)|colour")) {
                    & $add 'material' $t.Path 0 "is imported as a normal map (compress/normal_map=1) but $what in res://$($file.Path) uses it as ${slot}: VRAM compression keeps only two channels"
                }
                $class = & $classOf $t.Path
                $rules = if ($class) { Get-ArtImportRules $Config $class } else { $null }
                $classSaysNo = $rules -and $rules.Contains('mipmaps') -and $rules['mipmaps'] -eq $false
                if ($filter -notin 0, 1 -and -not $classSaysNo -and $params.ContainsKey('mipmaps/generate') -and $params['mipmaps/generate'] -eq 'false' -and $importDone.Add("$($t.Path)|mipmaps")) {
                    & $add 'material' $t.Path 0 "has no mipmaps (mipmaps/generate=false) but $what in res://$($file.Path) samples it with mipmap filtering ($slot): it shimmers and aliases at a distance. Godot turns them on (Detect 3D) only when the editor sees the texture used in 3D, which a material written as text never triggers; set Mipmaps > Generate in the Import dock and reimport"
                }
            }
            $metallic = & $number $(if ($props.Contains('metallic')) { $props['metallic'] } else { $null }) 0
            if ($metallic -gt 0.1 -and $metallic -lt 0.9 -and -not $slots.Contains('metallic_texture') -and -not $slots.Contains('orm_texture')) {
                & $add 'material' $file.Path $props['metallic'].Line "$what has metallic = $($props['metallic'].Value): a surface is metal (1) or not (0); in-between values are for a metallic texture's blended pixels (rust on steel), and as a constant they look like neither"
            }
        }
        if (-not $Albedo) { continue }
        # Albedo: not for unshaded or glowing materials, vertex-coloured ones, translucent ones, or a mixed metallic texture.
        if ($props.Contains('shading_mode') -and $props['shading_mode'].Value -eq '0') { continue }
        if ((& $isTrue $props 'emission_enabled') -or (& $isTrue $props 'refraction_enabled') -or (& $isTrue $props 'vertex_color_use_as_albedo')) { continue }
        # A metallic or ORM texture is multiplied by metallic: with metallic 0 (the default) the surface is a non-metal, else
        # it may be either, pixel by pixel.
        $metallicScalar = & $number $(if ($props.Contains('metallic')) { $props['metallic'] } else { $null }) 0
        if (($slots.Contains('metallic_texture') -or $slots.Contains('orm_texture')) -and $metallicScalar -gt 0) { continue }
        $tint = @(1.0, 1.0, 1.0); $alpha = 1.0
        if ($props.Contains('albedo_color')) {
            $c = [regex]::Match($props['albedo_color'].Value, '^Color\((?<r>[-\d.eE+]+), (?<g>[-\d.eE+]+), (?<b>[-\d.eE+]+)(, (?<a>[-\d.eE+]+))?\)$')
            if (-not $c.Success) { continue }
            $tint = @((& $toLinear ([double]::Parse($c.Groups['r'].Value, $inv))), (& $toLinear ([double]::Parse($c.Groups['g'].Value, $inv))), (& $toLinear ([double]::Parse($c.Groups['b'].Value, $inv))))
            if ($c.Groups['a'].Success) { $alpha = [double]::Parse($c.Groups['a'].Value, $inv) }
        }
        if ($alpha -lt 0.9) { continue }
        $metal = $metallicScalar -ge 0.5
        $luma = $null; $source = $null; $line = $mat.Line
        if ($slots.Contains('albedo_texture')) {
            $t = $slots['albedo_texture']
            if (-not $t.Image -or $suspectNormal.ContainsKey("$($t.Path)")) { continue }
            $s = & $statsOf $t.Path $tint $false
            if (-not $s) { continue }
            $luma = [int]$s['luma']; $source = "res://$($t.Path)$(if ($props.Contains('albedo_color')) { " times albedo_color $($props['albedo_color'].Value)" })"; $line = $t.Line
        } elseif ($props.Contains('albedo_color')) {
            $luma = & $toSrgb255 (0.2126 * $tint[0] + 0.7152 * $tint[1] + 0.0722 * $tint[2])
            $source = "albedo_color $($props['albedo_color'].Value)"; $line = $props['albedo_color'].Line
        } else { continue }
        $judged++
        if ($metal -and $luma -lt 160) {
            & $add 'albedo' $file.Path $line "$what is a metal (metallic >= 0.5) with an albedo of sRGB luminance $luma ($source): real metals reflect 160 (silicon) to 253 (silver); a dark metal is a darker reflection, not a darker albedo"
        } elseif (-not $metal -and ($luma -lt 30 -or $luma -gt 240)) {
            & $add 'albedo' $file.Path $line "$what has an albedo of sRGB luminance $luma ($source): real opaque surfaces run from about 39 (charcoal) to 239 (whiteboard), so it $(if ($luma -lt 30) { 'goes black and loses its shading' } else { 'glows under bright light and clips' }); keep it within 30-240"
        }
    }
    if ($Albedo -and $judged -eq 0) { Add-ArtSkip 'albedo' 'no material has an albedo this rule can judge (a colour, or a PNG texture, on an opaque lit surface)' }
    $script:ArtUnread['pixels'] = @($notPng)
    if ($notPng.Count) { $Notes.Add("Pixels not read in $($notPng.Count) texture(s) that are not PNG, so their albedo and what kind of map they are were not judged: $(Format-ArtPaths @($notPng))") }
    return @($found)
}

# Texture statistics (Palette.cs TextureStats: size, median luminance times a tint, mean colour, how normal-map-like) of
# the PNGs the material check and the texture inventory read, cached in .godot/hyperdot-material-cache.json by the
# decoder, the file's size and time, and the tint. Paths are compared by case, as Godot's are. Decoding is the time spent
# reading images that were not in the cache.
function New-ArtTextureStats([string]$ProjectDir, $Notes) {
    $cacheFile = Join-Path $ProjectDir '.godot/hyperdot-material-cache.json'
    $cache = @{}
    if (Test-Path -LiteralPath $cacheFile) {
        try {
            $read = Get-Content -LiteralPath $cacheFile -Raw | ConvertFrom-Json -AsHashtable
            if ($read -is [System.Collections.IDictionary] -and $read['version'] -eq 1 -and $read['files'] -is [System.Collections.IDictionary]) { $cache = $read['files'] }
        } catch { $cache = @{} }
    }
    return [pscustomobject]@{
        ProjectDir = $ProjectDir; File = $cacheFile; Cache = $cache; Fresh = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal); Notes = $Notes
        Decoding = [System.Diagnostics.Stopwatch]::new()
        Decoder = (Get-FileHash -LiteralPath (Join-Path $PSScriptRoot '../tools/Palette.cs') -Algorithm SHA256).Hash.Substring(0, 12)
        Unreadable = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    }
}

# One PNG's statistics (a dictionary: width, height, samples, luma, r, g, b, normalLike), or $null for another format, a
# missing file, an image that cannot be decoded (noted once) or one with no opaque pixel. With -CachedOnly, an image not
# in the cache is not decoded: the result is @{ pending = $true }. With -Raw, an image that cannot be read gives
# @{ error = <why> } and one with no opaque pixel its statistics (samples 0), instead of $null.
function Get-ArtTextureStats($Stats, [string]$Path, [double[]]$Tint, [bool]$Normal, [switch]$CachedOnly, [switch]$Raw) {
    if ($Path -notmatch '(?i)\.png$') { return $null }
    $full = Join-Path $Stats.ProjectDir $Path
    if (-not (Test-Path -LiteralPath $full)) { return $null }
    $info = Get-Item -LiteralPath $full
    $inv = [cultureinfo]::InvariantCulture
    $tintKey = ($Tint | ForEach-Object { $_.ToString('0.####', $inv) }) -join ','
    $slot = "$Path|$tintKey|$(if ($Normal) { 'n' } else { 'c' })"
    $key = "$($Stats.Decoder)|$($info.Length)|$($info.LastWriteTimeUtc.Ticks)"
    $hit = $Stats.Fresh.ContainsKey($slot) ? $Stats.Fresh[$slot] : ($Stats.Cache.ContainsKey($slot) ? $Stats.Cache[$slot] : $null)
    # An entry from before the size was kept is measured again.
    if ($hit -is [System.Collections.IDictionary] -and $hit['key'] -eq $key -and $hit['result'] -is [System.Collections.IDictionary] -and
        ($hit['result'].Contains('width') -or $hit['result'].Contains('error'))) { $result = $hit['result'] }
    elseif ($CachedOnly) { return @{ pending = $true } }
    else {
        Import-PaletteCheck
        $Stats.Decoding.Start()
        try {
            $s = [GodotCi.TextureStats]::Measure([GodotCi.PngImage]::Read($info.FullName), $Tint[0], $Tint[1], $Tint[2], $Normal)
            $result = @{ width = $s.Width; height = $s.Height; samples = $s.Samples; luma = $s.MedianLuma; r = $s.MeanR; g = $s.MeanG; b = $s.MeanB; normalLike = $s.NormalLike }
        } catch {
            $why = $_.Exception.GetBaseException().Message.Replace($info.FullName, "res://$Path")
            # Locked or not allowed: another run may read it, so it is not cached.
            if ($_.Exception.GetBaseException() -isnot [System.IO.InvalidDataException]) {
                if (-not $Raw) { return $null }
                if ($Stats.Unreadable.Add($Path)) { $Stats.Notes.Add("res://$Path cannot be read ($why); its colours were not measured") }
                return @{ error = $why }
            }
            $result = @{ error = $why }
        } finally { $Stats.Decoding.Stop() }
    }
    $Stats.Fresh[$slot] = @{ key = $key; result = $result }
    # An image that cannot be decoded (interlaced, cut short) or has no opaque pixel says nothing about its colours.
    if ($result.Contains('error')) {
        if ($Stats.Unreadable.Add($Path)) { $Stats.Notes.Add("res://$Path cannot be read ($($result['error'])); its colours and normals were not measured") }
        if ($Raw) { return $result }
        return $null
    }
    if ([int]$result['samples'] -eq 0 -and -not $Raw) { return $null }
    return $result
}

# The textures and materials the project has (#459), for the step that looks at what exists before making something new
# (look's options.md, asset-pipeline): the images, and the StandardMaterial3Ds and ORMMaterial3Ds written as text in the
# game's scenes and resources and in an asset pack's resources. Each has its size (PNGs), median sRGB luminance (0-255) and
# mean colour, the palette colour nearest that mean with the groups it belongs to (not for a normal map), the materials that
# use an image and in which slot, and the image's assets.json entry. unread lists the files that may hold more materials but
# are not parsed: binary resources, models and a pack's scenes. Not listed: tests/, docs/ (reference pictures are not the game's to use) and
# code add-ons. Written as art/art-textures.json (docs/art-checks.md section 6).
function Get-ArtTextureInventory([string]$ProjectDir, $Files, $Palette, $Stats) {
    Import-PaletteCheck
    $inv = [cultureinfo]::InvariantCulture
    $paletteColours = [ordered]@{}
    if (-not $Palette.problem) {
        foreach ($row in $Palette.rows) {
            foreach ($c in $row.colours) {
                if (-not $paletteColours.Contains($c.hex)) {
                    $paletteColours[$c.hex] = [pscustomobject]@{ Hex = $c.hex; Name = $c.name; Groups = [System.Collections.Generic.List[string]]::new()
                        Lab = [GodotCi.ColorMath]::FromRgb([Convert]::ToInt32($c.hex.Substring(1), 16)) }
                }
                if (-not $paletteColours[$c.hex].Groups.Contains($row.group)) { $paletteColours[$c.hex].Groups.Add($row.group) }
            }
        }
    }
    $nearestOf = {
        param([int]$Rgb)
        if ($paletteColours.Count -eq 0) { return $null }
        $lab = [GodotCi.ColorMath]::FromRgb($Rgb)
        $best = $null; $bestDistance = [double]::MaxValue
        foreach ($p in $paletteColours.Values) {
            $d = [GodotCi.ColorMath]::DeltaE2000($lab, $p.Lab)
            if ($d -lt $bestDistance) { $best = $p; $bestDistance = $d }
        }
        [ordered]@{ hex = $best.Hex; name = $best.Name; groups = @($best.Groups); deltaE = [math]::Round($bestDistance, 1) }
    }
    $toByte = { param([double]$c) [int][math]::Round(255 * [GodotCi.ColorMath]::ToSrgb([math]::Min(1.0, [math]::Max(0.0, $c)))) }
    $rgbOf = { param([double]$R, [double]$G, [double]$B) ([int][math]::Round($R) -shl 16) -bor ([int][math]::Round($G) -shl 8) -bor [int][math]::Round($B) }
    # The first assets.json entry with a path, source and licence that matches a file is its entry.
    $manifest = @(foreach ($entry in @(Read-AssetManifestEntries $ProjectDir)) {
        if ($entry['path'] -and $entry['licence'] -and $entry['source']) { [pscustomobject]@{ Regex = [regex]::new((ConvertTo-AssetPathRegex "$($entry['path'])")); Entry = $entry } }
    })
    # New images are decoded for a limited time per run: a big texture library on a fresh checkout would otherwise slow every
    # test run. Past the budget an image is listed with pending: true. Only decoding counts, so every run gets further.
    $before = $Stats.Decoding.Elapsed.TotalSeconds
    $statsOf = { param([string]$Path, [double[]]$Tint) Get-ArtTextureStats $Stats $Path $Tint $false -Raw -CachedOnly:(($Stats.Decoding.Elapsed.TotalSeconds - $before) -ge $script:ArtTextureBudgetSeconds) }
    $isMeasured = { param($S) $S -and $S.Contains('luma') -and [int]$S['samples'] -gt 0 }
    $licenceOf = {
        param([string]$Path)
        foreach ($rule in $manifest) {
            if ($rule.Regex.IsMatch($Path)) {
                $e = $rule.Entry
                return [ordered]@{ licence = "$($e['licence'])"; source = "$($e['source'])"; author = $(if ($e['author']) { "$($e['author'])" } else { $null }); entry = "$($e['path'])" }
            }
        }
        $null
    }

    # The materials, and which images they use in which slot.
    $usedBy = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
    $materials = [System.Collections.Generic.List[object]]::new()
    # Not tests or docs, and not a code add-on (a folder under addons/ with a plugin.cfg: GUT's icons are not the game's art);
    # an asset pack unpacked under addons/ is listed. Project walks never enter addons/, so each pack is walked on its own.
    $addons = Join-Path $ProjectDir 'addons'
    $packs = @(if (Test-Path -LiteralPath $addons) {
        foreach ($dir in Get-ChildItem -LiteralPath $addons -Directory) {
            if (-not $dir.Name.StartsWith('.') -and -not [System.IO.File]::Exists((Join-Path $dir.FullName '.gdignore')) -and
                -not [System.IO.File]::Exists((Join-Path $dir.FullName 'plugin.cfg'))) { $dir.FullName }
        }
    })
    $skip = { param([string]$Path) $Path -match '^(tests?|docs)/|/(tests?)/' }
    $find = {
        param([string[]]$Roots, [string[]]$Filters)
        $paths = [System.Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal)
        foreach ($root in $Roots) {
            foreach ($filter in $Filters) {
                foreach ($f in @(Find-ProjectFiles -Root $root -Filter $filter)) {
                    $path = [System.IO.Path]::GetRelativePath($ProjectDir, $f.FullName) -replace '\\', '/'
                    if (-not (& $skip $path)) { $null = $paths.Add($path) }
                }
            }
        }
        @($paths)
    }
    # What the art checks do not read: a pack's resources, and .material files. Only a text file that names a material type is
    # parsed, and a pack's scene with materials inside is only named, which keeps a pack of thousands of files cheap.
    $unread = [System.Collections.Generic.List[string]]::new()
    $more = @(foreach ($path in @(& $find @($ProjectDir) @('*.material')) + @(& $find $packs @('*.tres', '*.material', '*.tscn'))) {
        $full = Join-Path $ProjectDir $path
        try {
            $text = [System.IO.File]::ReadAllText($full)
            if ($text.StartsWith('RSRC', [StringComparison]::Ordinal) -or $text.StartsWith('RSCC', [StringComparison]::Ordinal)) { $unread.Add("res://$path") }
            elseif ($text.Contains('"StandardMaterial3D"') -or $text.Contains('"ORMMaterial3D"')) {
                if ($path.EndsWith('.tscn', [StringComparison]::OrdinalIgnoreCase)) { $unread.Add("res://$path") } else { Read-ArtResourceFile $full $path }
            }
        } catch { $Stats.Notes.Add("res://$path cannot be read ($($_.Exception.GetBaseException().Message)); its materials are not in art-textures.json") }
    })
    foreach ($path in @(& $find (@($ProjectDir) + $packs) @('*.res', '*.scn', '*.glb', '*.gltf', '*.blend', '*.fbx'))) { $unread.Add("res://$path") }
    $number = '-?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?'
    $waiting = 0
    foreach ($file in @($Files) + $more) {
        if (& $skip $file.Path) { continue }
        foreach ($mat in $file.Materials) {
            $props = $mat.Props
            $where = if ($mat.Id -eq '.') { "res://$($file.Path)" } else { "res://$($file.Path)::$($mat.Id)" }
            $albedoTexture = $null
            foreach ($slot in $script:ArtMaterialSlots.Keys) {
                if (-not $props.Contains($slot)) { continue }
                $m = [regex]::Match($props[$slot].Value, '^ExtResource\("(?<id>[^"]+)"\)$')
                if (-not $m.Success -or -not $file.Ids.ContainsKey($m.Groups['id'].Value)) { continue }
                $image = $file.Ids[$m.Groups['id'].Value]
                if (-not $usedBy.ContainsKey($image)) { $usedBy[$image] = [System.Collections.Generic.List[object]]::new() }
                $usedBy[$image].Add([ordered]@{ material = $where; slot = $slot })
                if ($slot -eq 'albedo_texture') { $albedoTexture = $image }
            }
            $tint = @(1.0, 1.0, 1.0); $colourHex = $null
            if ($props.Contains('albedo_color')) {
                $c = [regex]::Match($props['albedo_color'].Value, "^Color\((?<r>$number), (?<g>$number), (?<b>$number)[,)]")
                if ($c.Success) {
                    $srgb = @(foreach ($k in 'r', 'g', 'b') { [math]::Min(1.0, [math]::Max(0.0, [double]::Parse($c.Groups[$k].Value, $inv))) })
                    $tint = @(foreach ($v in $srgb) { [GodotCi.ColorMath]::ToLinear($v) })
                    $colourHex = [GodotCi.ColorMath]::Hex((& $rgbOf (255 * $srgb[0]) (255 * $srgb[1]) (255 * $srgb[2])))
                }
            }
            # What the surface shows: the albedo texture times albedo_color, or albedo_color alone. A texture that is not a file
            # (a NoiseTexture2D, a gradient) or a colour that cannot be read leaves it unknown.
            $luma = $null; $mean = $null; $later = $false
            if ($albedoTexture) {
                $s = & $statsOf $albedoTexture $tint
                if ($s -and $s.Contains('pending')) { $later = $true; $waiting++ }
                if ((& $isMeasured $s) -and ($colourHex -or -not $props.Contains('albedo_color'))) {
                    $luma = [int]$s['luma']
                    $mean = & $rgbOf (& $toByte ([GodotCi.ColorMath]::ToLinear([double]$s['r'] / 255) * $tint[0])) (& $toByte ([GodotCi.ColorMath]::ToLinear([double]$s['g'] / 255) * $tint[1])) (& $toByte ([GodotCi.ColorMath]::ToLinear([double]$s['b'] / 255) * $tint[2]))
                }
            } elseif ($colourHex -and -not $props.Contains('albedo_texture')) {
                $luma = & $toByte (0.2126 * $tint[0] + 0.7152 * $tint[1] + 0.0722 * $tint[2])
                $mean = [Convert]::ToInt32($colourHex.Substring(1), 16)
            }
            $materials.Add([ordered]@{
                path = $where; kind = 'material'; type = $mat.Type; line = $mat.Line; measured = $null -ne $luma; pending = $later
                albedoTexture = $(if ($albedoTexture) { "res://$albedoTexture" } else { $null }); albedoColor = $colourHex
                luma = $luma; mean = $(if ($null -ne $mean) { [GodotCi.ColorMath]::Hex($mean) } else { $null })
                nearest = $(if ($null -ne $mean) { & $nearestOf $mean } else { $null })
                licence = $(if ($albedoTexture) { & $licenceOf $albedoTexture } else { & $licenceOf $file.Path })
            })
        }
    }

    $imagePatterns = @($script:AssetPatterns | Where-Object { $_ -match '^\*\.(png|jpe?g|webp|svg|tga|bmp|exr|hdr|ktx2?)$' })
    $images = @(& $find (@($ProjectDir) + $packs) $imagePatterns)
    # The images materials use are measured first; then the rest, until the time budget.
    $measured = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
    foreach ($path in @(@($images | Where-Object { $usedBy.ContainsKey($_) }) + @($images | Where-Object { -not $usedBy.ContainsKey($_) }))) {
        $measured[$path] = & $statsOf $path @(1.0, 1.0, 1.0)
    }
    $pending = 0
    $textures = @(foreach ($path in $images) {
        $uses = @(if ($usedBy.ContainsKey($path)) { $usedBy[$path] })
        $s = $measured[$path]
        $later = [bool]($s -and $s.Contains('pending'))
        if ($later) { $pending++ }
        $sized = $s -and $s.Contains('width')
        $known = [bool](& $isMeasured $s)
        # By its slots; without a use, by its name, unless its pixels say otherwise (button_normal.png is a button);
        # one with no blue is a two-channel normal map.
        $normalOnly = if ($uses.Count) { @($uses | Where-Object { $_.slot -notin $script:ArtNormalSlots }).Count -eq 0 }
            else { [System.IO.Path]::GetFileNameWithoutExtension($path) -match $script:ArtNormalName -and (-not $known -or [double]$s['normalLike'] -ge 0.8 -or [double]$s['b'] -lt 8) }
        $mean = if ($known) { & $rgbOf ([double]$s['r']) ([double]$s['g']) ([double]$s['b']) } else { $null }
        [ordered]@{
            path = "res://$path"; kind = 'texture'; measured = $known; pending = $later
            width = $(if ($sized) { [int]$s['width'] } else { $null }); height = $(if ($sized) { [int]$s['height'] } else { $null })
            luma = $(if ($known) { [int]$s['luma'] } else { $null }); mean = $(if ($null -ne $mean) { [GodotCi.ColorMath]::Hex($mean) } else { $null })
            normalMap = [bool]$normalOnly
            nearest = $(if ($null -ne $mean -and -not $normalOnly) { & $nearestOf $mean } else { $null })
            usedBy = @($uses); licence = & $licenceOf $path
        }
    })
    if ($pending -or $waiting) {
        $Stats.Notes.Add("art-textures.json: $pending of $($images.Count) image(s) and $waiting of $($materials.Count) material(s) not measured yet (pending: true): a run decodes new images for $($script:ArtTextureBudgetSeconds) s and caches them, so the next run goes on")
    }
    return [ordered]@{ textures = @($textures); materials = @($materials | Sort-Object { $_.path }); unread = @($unread) }
}

function Save-ArtTextureStats($Stats) {
    if ($Stats.Fresh.Count -eq 0 -and $Stats.Cache.Count -eq 0) { return }
    # Entries this run did not read stay while their file exists (a run with a check turned off keeps the others' work), but
    # not a tint no material gave an image this run did read: changing a colour would leave one behind every time.
    $files = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
    $readPaths = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($slot in $Stats.Fresh.Keys) { $null = $readPaths.Add(($slot -replace '\|[^|]*\|[nc]$')) }
    foreach ($slot in $Stats.Cache.Keys) {
        if ($Stats.Fresh.ContainsKey($slot)) { continue }
        $path = $slot -replace '\|[^|]*\|[nc]$'
        if ($readPaths.Contains($path) -and $slot -notmatch '\|1,1,1\|[nc]$') { continue }
        if (Test-Path -LiteralPath (Join-Path $Stats.ProjectDir $path)) { $files[$slot] = $Stats.Cache[$slot] }
    }
    foreach ($slot in $Stats.Fresh.Keys) { $files[$slot] = $Stats.Fresh[$slot] }
    try {
        New-Item -ItemType Directory -Force (Split-Path $Stats.File) | Out-Null
        ConvertTo-Json -InputObject ([ordered]@{ version = 1; files = $files }) -Depth 8 -Compress | Set-Content -LiteralPath $Stats.File -Encoding utf8
    } catch { $Stats.Notes.Add("The texture cache could not be written: $($_.Exception.Message)") }
}

# Source images (#335) of the classes with "palette" or "grid": each PNG decoded (Palette.cs SpriteCheck, with its alpha and
# tRNS), its opaque pixels against its palette group, its size against the grid, and in a pixel-art style its semi-transparent
# pixels; in a pixel-art style also every Sprite2D, AnimatedSprite2D and TileMapLayer scaled by a fraction. Each image's
# result is cached in .godot/hyperdot-art-cache.json by its size, modification time and the palette it was checked against.
function Get-ArtSourceFindings([string]$ProjectDir, $Config, $Files, [string]$StyleGuide, $Notes) {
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
    if (-not $pixel) { Add-ArtSkip 'wholeScale' 'art.json does not say "style": "pixel"' }
    if ($classes.Count -eq 0) { Add-ArtSkip 'source' 'no class in art.json has a "palette" or a "grid"'; return @($found) }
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
    $judged = 0   # images something was held against: a colour, the grid, the pixel-art style's hard edges, or being readable
    $noColours = [System.Collections.Generic.List[string]]::new()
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
            if ($rules.Contains('palette') -and $rules['palette'] -ne $false -and -not $colours.Count) { $noColours.Add($png.Path) }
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
            if ($result.Contains('error')) { $judged++; & $add "cannot be read: $($result['error'])"; continue }
            if ($colours.Count -or $rules.Contains('grid') -or $pixel) { $judged++ }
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
    if ($done.Count -eq 0) { Add-ArtSkip 'source' 'no PNG is in a class with a "palette" or a "grid"' }
    if ($noColours.Count) {
        $why = if (-not $StyleGuide) { 'there is no docs/STYLE.md' } elseif ($all.Count -eq 0) { 'docs/STYLE.md has no Palette table with colours' } else { 'their palette group has no colours in docs/STYLE.md' }
        $Notes.Add("The colours of $($noColours.Count) image(s) in a class with a ""palette"" were not checked, as ${why}: $(@($noColours | Select-Object -First 5) -join ', ')$(if ($noColours.Count -gt 5) { " and $($noColours.Count - 5) more" })")
        if ($judged -eq 0) { Add-ArtSkip 'source' "$why, so no image has colours to be compared with" }
    }
    # Only the images checked now are kept, so a deleted or renamed file leaves the cache.
    try {
        New-Item -ItemType Directory -Force (Split-Path $cacheFile) | Out-Null
        ConvertTo-Json -InputObject ([ordered]@{ version = 1; files = $fresh }) -Depth 8 -Compress | Set-Content -LiteralPath $cacheFile -Encoding utf8
    } catch { Write-CiLog "art: the cache $cacheFile could not be written: $($_.Exception.Message)" }
    return @($found)
}

# Godot's own defaults for the grading values a scene leaves out (Godot writes only what differs), and the names of the
# enums the Grading table writes by name (as shot.gd reports them: the property hint, lower case, with its note: 'pssm 4 splits (slow)').
$script:ArtGradingDefaults = @{
    Environment = @{ tonemap_mode = 'linear'; tonemap_exposure = 1.0; tonemap_white = 1.0; glow_enabled = $false; fog_enabled = $false; volumetric_fog_enabled = $false
        adjustment_enabled = $false; adjustment_brightness = 1.0; adjustment_contrast = 1.0; adjustment_saturation = 1.0; ssao_enabled = $false; ssil_enabled = $false
        sdfgi_enabled = $false; ssr_enabled = $false; background_mode = 'clear color'
        # Shadows, AO and reflections (#408).
        ssao_radius = 1.0; ssao_intensity = 2.0; ssao_power = 1.5; ssao_detail = 0.5; ssao_horizon = 0.06; ssao_sharpness = 0.98; ssao_light_affect = 0.0
        ssao_ao_channel_affect = 0.0; ssil_radius = 5.0; ssil_intensity = 1.0; ssr_max_steps = 64.0; ssr_fade_in = 0.15; ssr_fade_out = 2.0; ssr_depth_tolerance = 0.5
        # Tonemapping and glow (#414).
        tonemap_agx_white = 16.29; tonemap_agx_contrast = 1.25; glow_intensity = 0.3; glow_strength = 1.0; glow_bloom = 0.0; glow_blend_mode = 'screen'
        glow_hdr_threshold = 1.0; glow_hdr_scale = 2.0
        # Fog and volumetric fog (#411).
        fog_mode = 'exponential'; fog_light_color = '#848D9B'; fog_light_energy = 1.0; fog_sun_scatter = 0.0; fog_density = 0.01; fog_aerial_perspective = 0.0
        fog_sky_affect = 1.0; fog_height = 0.0; fog_height_density = 0.0; fog_depth_curve = 1.0; fog_depth_begin = 10.0; fog_depth_end = 100.0
        volumetric_fog_density = 0.05; volumetric_fog_albedo = '#FFFFFF'; volumetric_fog_emission = '#000000'; volumetric_fog_emission_energy = 1.0
        volumetric_fog_gi_inject = 1.0; volumetric_fog_anisotropy = 0.2; volumetric_fog_length = 64.0; volumetric_fog_detail_spread = 2.0
        volumetric_fog_ambient_inject = 0.0; volumetric_fog_sky_affect = 1.0; volumetric_fog_temporal_reprojection_enabled = $true
        volumetric_fog_temporal_reprojection_amount = 0.9 }
    Light3D = @{ light_color = '#FFFFFF'; light_energy = 1.0; shadow_enabled = $false; shadow_bias = 0.1; shadow_normal_bias = 2.0; shadow_blur = 1.0
        shadow_opacity = 1.0; shadow_contact_shadows_allow = $true; shadow_contact_shadows_blur = 1.0; light_volumetric_fog_energy = 1.0 }
    # A class's own defaults over its family's (#408): Godot gives spot and omni lights a smaller bias than the sun.
    DirectionalLight3D = @{ directional_shadow_mode = 'pssm 4 splits (slow)'; directional_shadow_max_distance = 100.0; directional_shadow_blend_splits = $false
        directional_shadow_fade_start = 0.8; directional_shadow_pancake_size = 20.0; directional_shadow_split_1 = 0.1; directional_shadow_split_2 = 0.2
        directional_shadow_split_3 = 0.5 }
    OmniLight3D = @{ shadow_normal_bias = 1.0; omni_shadow_mode = 'cube' }
    AreaLight3D = @{ shadow_normal_bias = 1.0 }
    SpotLight3D = @{ shadow_bias = 0.03; shadow_normal_bias = 1.0 }
    ReflectionProbe = @{ update_mode = 'once (fast)'; intensity = 1.0; interior = $false; box_projection = $false; enable_shadows = $false
        ambient_mode = 'environment'; ambient_color = '#000000'; ambient_color_energy = 1.0; max_distance = 0.0; blend_distance = 1.0
        mesh_lod_threshold = 1.0; cull_mask = 1048575.0; reflection_mask = 1048575.0 }
    Light2D = @{ color = '#FFFFFF'; energy = 1.0; shadow_enabled = $false }
    CanvasModulate = @{ color = '#FFFFFF' }
    CameraAttributes = @{ exposure_multiplier = 1.0; exposure_sensitivity = 100.0; auto_exposure_enabled = $false; auto_exposure_scale = 0.4; auto_exposure_speed = 0.5 }
    # The camera's depth of field and the physical camera (#414).
    CameraAttributesPractical = @{ dof_blur_far_enabled = $false; dof_blur_far_distance = 10.0; dof_blur_far_transition = 5.0; dof_blur_near_enabled = $false
        dof_blur_near_distance = 2.0; dof_blur_near_transition = 1.0; dof_blur_amount = 0.1; auto_exposure_min_sensitivity = 0.0; auto_exposure_max_sensitivity = 800.0 }
    CameraAttributesPhysical = @{ exposure_aperture = 16.0; exposure_shutter_speed = 100.0; frustum_focal_length = 35.0; frustum_focus_distance = 10.0
        frustum_near = 0.05; frustum_far = 4000.0; auto_exposure_min_exposure_value = -8.0; auto_exposure_max_exposure_value = 10.0 }
    LightmapGI = @{ quality = 'medium'; bounces = 3.0; interior = $false; directional = $false; environment_mode = 'scene'; texel_scale = 1.0; use_denoiser = $true }
    VoxelGI = @{ subdiv = '128' }
    SkyMaterial = @{ energy_multiplier = 1.0 }
    # The sky materials' own defaults and FogVolume with its FogMaterial (#411).
    PhysicalSkyMaterial = @{ rayleigh_coefficient = 2.0; rayleigh_color = '#4D6799'; mie_coefficient = 0.005; mie_eccentricity = 0.8; mie_color = '#B0BACF'
        turbidity = 10.0; sun_disk_scale = 1.0; ground_color = '#1A1209'; use_debanding = $true }
    ProceduralSkyMaterial = @{ sky_top_color = '#62748C'; sky_horizon_color = '#A5A7AB'; sky_curve = 0.15; sky_energy_multiplier = 1.0; sky_cover_modulate = '#FFFFFF'
        ground_bottom_color = '#332B22'; ground_horizon_color = '#A5A7AB'; ground_curve = 0.02; ground_energy_multiplier = 1.0; sun_angle_max = 30.0; sun_curve = 0.15
        use_debanding = $true }
    FogVolume = @{ shape = 'box (local)' }
    FogMaterial = @{ density = 1.0; albedo = '#FFFFFF'; emission = '#000000'; height_falloff = 0.0; edge_fade = 0.1 }
}
$script:ArtGradingEnums = @{
    'Environment.tonemap_mode' = @('linear', 'reinhard', 'filmic', 'aces', 'agx')
    'Environment.background_mode' = @('clear color', 'custom color', 'sky', 'canvas', 'keep', 'camera feed')
    'Environment.glow_blend_mode' = @('additive', 'screen', 'soft light', 'replace', 'mix')
    'Environment.fog_mode' = @('exponential', 'depth')
    'Environment.ambient_light_source' = @('background', 'disabled', 'color', 'sky')
    'Environment.reflected_light_source' = @('background', 'disabled', 'sky')
    'Environment.sdfgi_y_scale' = @('50% (compact)', '75% (balanced)', '100% (sparse)')
    'Light3D.light_bake_mode' = @('disabled', 'static', 'dynamic')
    'DirectionalLight3D.sky_mode' = @('light and sky', 'light only', 'sky only')
    'LightmapGI.quality' = @('low', 'medium', 'high', 'ultra')
    'LightmapGI.environment_mode' = @('disabled', 'scene', 'custom sky', 'custom color')
    'LightmapGI.shadowmask_mode' = @('none', 'replace', 'overlay')
    'LightmapGI.generate_probes_subdiv' = @('disabled', '4', '8', '16', '32')
    'VoxelGI.subdiv' = @('64', '128', '256', '512')
    'FogVolume.shape' = @('ellipsoid (local)', 'cone (local)', 'cylinder (local)', 'box (local)', 'world (global)')
    'DirectionalLight3D.directional_shadow_mode' = @('orthogonal (fast)', 'pssm 2 splits (average)', 'pssm 4 splits (slow)')
    'OmniLight3D.omni_shadow_mode' = @('dual paraboloid', 'cube')
    'Light2D.blend_mode' = @('add', 'subtract', 'mix')
    'Light2D.shadow_filter' = @('none (fast)', 'pcf5 (average)', 'pcf13 (slow)')
    'ReflectionProbe.update_mode' = @('once (fast)', 'always (slow)')
    'ReflectionProbe.ambient_mode' = @('disabled', 'environment', 'constant color')
    'Project.contact_shadow_length' = @('short (fast)', 'medium (average)', 'long (slow)')
    'Project.directional_soft_shadow_quality' = @('hard (fastest)', 'soft very low (faster)', 'soft low (fast)', 'soft medium (average)', 'soft high (slow)', 'soft ultra (slowest)')
    'Project.positional_soft_shadow_quality' = @('hard (fastest)', 'soft very low (faster)', 'soft low (fast)', 'soft medium (average)', 'soft high (slow)', 'soft ultra (slowest)')
    # Anti-aliasing and 3D scaling (#414), as Godot 4.8 names them (MSAA with a multiplication sign); scaling_3d_mode by
    # number, Nearest being 5.
    'Project.msaa_3d' = @('disabled (fastest)', "2$([char]0x00D7) (average)", "4$([char]0x00D7) (slow)", "8$([char]0x00D7) (slowest)")
    'Project.msaa_2d' = @('disabled (fastest)', "2$([char]0x00D7) (average)", "4$([char]0x00D7) (slow)", "8$([char]0x00D7) (slowest)")
    'Project.screen_space_aa' = @('disabled (fastest)', 'fxaa (fast)', 'smaa (average)')
    'Project.scaling_3d_mode' = @('bilinear (fastest)', 'fsr 1.0 (fast)', 'fsr 2.2 (slow)', 'metalfx (spatial - fast)', 'metalfx (temporal - slow)', 'nearest (fastest)')
}

# The project settings a look records under "project" (#407, #408), by the name a Grading row gives (Project.<name>): the
# key under [rendering] in project.godot and Godot's default. shot.gd's PROJECT_SETTINGS is the same list. A feature override
# (size.mobile) is not read: shot records what the desktop draws with.
$script:ArtProjectSettings = [ordered]@{
    use_physical_light_units = @{ Path = 'lights_and_shadows/use_physical_light_units'; Default = $false }
    contact_shadow = @{ Path = 'lights_and_shadows/contact_shadow/enabled'; Default = $false }
    contact_shadow_length = @{ Path = 'lights_and_shadows/contact_shadow/shadow_length'; Default = 'medium (average)' }
    directional_shadow_size = @{ Path = 'lights_and_shadows/directional_shadow/size'; Default = 4096.0 }
    directional_soft_shadow_quality = @{ Path = 'lights_and_shadows/directional_shadow/soft_shadow_filter_quality'; Default = 'soft low (fast)' }
    positional_shadow_atlas_size = @{ Path = 'lights_and_shadows/positional_shadow/atlas_size'; Default = 4096.0 }
    positional_soft_shadow_quality = @{ Path = 'lights_and_shadows/positional_shadow/soft_shadow_filter_quality'; Default = 'soft low (fast)' }
    specular_occlusion = @{ Path = 'reflections/specular_occlusion/enabled'; Default = $true }
    roughness_limiter = @{ Path = 'anti_aliasing/screen_space_roughness_limiter/enabled'; Default = $true }
    roughness_limiter_amount = @{ Path = 'anti_aliasing/screen_space_roughness_limiter/amount'; Default = 0.25 }
    roughness_limiter_limit = @{ Path = 'anti_aliasing/screen_space_roughness_limiter/limit'; Default = 0.18 }
    reflection_atlas_size = @{ Path = 'reflections/reflection_atlas/reflection_size'; Default = 256.0 }
    reflection_atlas_count = @{ Path = 'reflections/reflection_atlas/reflection_count'; Default = 64.0 }
    # Anti-aliasing and 3D scaling (#414). shot records the 3D view's own values (a settings menu may change them).
    msaa_3d = @{ Path = 'anti_aliasing/quality/msaa_3d'; Default = 'disabled (fastest)' }
    msaa_2d = @{ Path = 'anti_aliasing/quality/msaa_2d'; Default = 'disabled (fastest)' }
    screen_space_aa = @{ Path = 'anti_aliasing/quality/screen_space_aa'; Default = 'disabled (fastest)' }
    use_taa = @{ Path = 'anti_aliasing/quality/use_taa'; Default = $false }
    use_debanding = @{ Path = 'anti_aliasing/quality/use_debanding'; Default = $false }
    scaling_3d_mode = @{ Path = 'scaling_3d/mode'; Default = 'bilinear (fastest)' }
    scaling_3d_scale = @{ Path = 'scaling_3d/scale'; Default = 1.0 }
    fsr_sharpness = @{ Path = 'scaling_3d/fsr_sharpness'; Default = 0.2 }
}

# One value as written in a .tscn or .tres, as shot.gd writes it in a look: a flag, a number, a colour (#RRGGBB, or
# #RRGGBBAA when translucent), an enum by name; $null for what the grading check cannot compare (a resource, an array).
# $Settings: the names the enum may be listed under (DirectionalLight3D.directional_shadow_mode, Light3D.light_bake_mode).
function ConvertFrom-ArtGradingValue([string]$Text, [string[]]$Settings) {
    $inv = [cultureinfo]::InvariantCulture
    if ($Text -in 'true', 'false') { return $Text -eq 'true' }
    $number = 0.0
    if ([double]::TryParse($Text, [System.Globalization.NumberStyles]::Float, $inv, [ref]$number)) {
        foreach ($setting in $Settings) {
            if ($script:ArtGradingEnums.ContainsKey($setting) -and $number -eq [math]::Floor($number) -and $number -ge 0 -and $number -lt $script:ArtGradingEnums[$setting].Count) { return $script:ArtGradingEnums[$setting][[int]$number] }
        }
        return $number
    }
    $m = [regex]::Match($Text, '^Color\((?<r>[-\d.eE+]+), (?<g>[-\d.eE+]+), (?<b>[-\d.eE+]+)(, (?<a>[-\d.eE+]+))?\)$')
    if ($m.Success) {
        $hex = '#' + (@(@('r', 'g', 'b') | ForEach-Object { ([int][math]::Round([math]::Clamp([double]::Parse($m.Groups[$_].Value, $inv), 0.0, 1.0) * 255, [System.MidpointRounding]::AwayFromZero)).ToString('X2') }) -join '')
        if ($m.Groups['a'].Success) { $alpha = [double]::Parse($m.Groups['a'].Value, $inv); if ($alpha -lt 1) { $hex += ([int][math]::Round([math]::Clamp($alpha, 0.0, 1.0) * 255)).ToString('X2') } }
        return $hex
    }
    return $null
}

# A node's or resource's values with Godot's defaults under them, as a look's "values": an object of name = value, and
# beside it where each written value is (res://file:line). $File, the scene or resource the props are in: a texture it
# loads (an ExtResource) becomes its res:// path, as shot records a resource (the colour-correction LUT, #414).
function Get-ArtGradingValues($Props, [string]$Type, [string]$Family, $File = $null) {
    $values = [ordered]@{}
    foreach ($source in @($Family, $Type | Select-Object -Unique)) {
        if ($script:ArtGradingDefaults.ContainsKey($source)) { foreach ($k in $script:ArtGradingDefaults[$source].Keys) { $values[$k] = $script:ArtGradingDefaults[$source][$k] } }
    }
    foreach ($k in $Props.Keys) {
        $v = ConvertFrom-ArtGradingValue $Props[$k].Value @("$Type.$k", "$Family.$k")
        if ($null -eq $v -and $null -ne $File -and $Props[$k].Value -match '^ExtResource\("(?<id>[^"]+)"\)$' -and $File.Ids.ContainsKey($Matches.id)) { $v = "res://$($File.Ids[$Matches.id])" }
        if ($null -ne $v) { $values[$k] = $v }
    }
    return [pscustomobject]$values
}

# A DirectionalLight3D's elevation above the horizon and azimuth (0 toward -Z, 90 toward +X), in degrees, of the direction its
# light comes from (its basis Z), from the Transform3D a scene writes (row by row: the Z column is the 3rd, 6th and 9th
# number). With no transform anywhere the light points down -Z: elevation 0, azimuth 180.
# Parents whose transform does not reach a 3D child: Godot's global transform stops there.
$script:ArtNot3DParent = '^(Node|CanvasLayer|WorldEnvironment|Timer|AnimationPlayer|AnimationTree|AudioStreamPlayer|HTTPRequest|ResourcePreloader|SubViewport|Window|CanvasModulate)$|2D$|^(Control|Container|Panel|Label|Button|TextureRect|ColorRect)$|Container$'
# $Transforms: the light's own transform first, then each parent's, nearest first ('' for none: no turn).
function Get-ArtSunAngles([string[]]$Transforms) {
    $inv = [cultureinfo]::InvariantCulture
    $z = $null
    foreach ($transform in @($Transforms)) {
        $basis = if (-not $transform) { @(1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0) } else {
            $m = [regex]::Match($transform, '^Transform3D\((?<n>[^)]*)\)$')
            if (-not $m.Success) { return $null }
            $n = @($m.Groups['n'].Value -split ',' | ForEach-Object { [double]::Parse($_.Trim(), $inv) })
            if ($n.Count -ne 12) { return $null }
            # Godot writes the basis row by row.
            @($n[0..8])
        }
        # The light's Z column, then turned by each parent's basis.
        $z = if ($null -eq $z) { @($basis[2], $basis[5], $basis[8]) } else {
            @(($basis[0] * $z[0] + $basis[1] * $z[1] + $basis[2] * $z[2]), ($basis[3] * $z[0] + $basis[4] * $z[1] + $basis[5] * $z[2]), ($basis[6] * $z[0] + $basis[7] * $z[1] + $basis[8] * $z[2]))
        }
    }
    if ($null -eq $z) { $z = @(0.0, 0.0, 1.0) }
    $length = [math]::Sqrt($z[0] * $z[0] + $z[1] * $z[1] + $z[2] * $z[2])
    if ($length -lt 1e-9) { return $null }
    $elevation = [math]::Asin([math]::Clamp($z[1] / $length, -1.0, 1.0)) * 180 / [math]::PI
    $azimuth = [math]::Atan2($z[0], -$z[2]) * 180 / [math]::PI
    if ($azimuth -lt 0) { $azimuth += 360 }
    # Straight up or down the azimuth is noise: 0, as shot.gd gives it.
    if ([math]::Abs($elevation) -ge 89.99) { $azimuth = 0.0 }
    return [pscustomobject]@{ elevation = [math]::Round($elevation, 2); azimuth = [math]::Round($azimuth, 2) }
}

# The uniform defaults a .gdshader declares (uniform lowp float vignette : hint_range(0, 1) = 0.6;), numbers and flags
# only, with comments taken out first.
function Get-ShaderUniformDefaults([string]$Path) {
    $defaults = @{}
    if (-not (Test-Path -LiteralPath $Path)) { return $defaults }
    $code = [System.IO.File]::ReadAllText($Path) -replace '(?s)/\*.*?\*/', '' -replace '//[^\r\n]*', ''
    foreach ($m in [regex]::Matches($code, '(?m)^\s*uniform\s+((lowp|mediump|highp)\s+)?\w+\s+(?<n>\w+)\s*(:[^=;]*)?=\s*(?<v>[^;]+);')) {
        $v = ConvertFrom-ArtGradingValue $m.Groups['v'].Value.Trim() @()
        if ($null -ne $v) { $defaults[$m.Groups['n'].Value] = $v }
    }
    return $defaults
}

# A scene as Godot assembles it: the nodes of the scene it inherits, its own nodes over them (an override on a node written
# without a type merges into that node), and the nodes of the scenes it instances, under the instance's path. Each node:
# Type, Name, Props (each property with the file and line that write it). Keyed by node path.
function Get-ArtSceneNodes($ByPath, $File, [int]$Depth) {
    $nodes = [ordered]@{}
    if ($null -eq $File -or $Depth -gt 5) { return $nodes }
    if ($File.Base -and $ByPath.ContainsKey($File.Base)) {
        $base = Get-ArtSceneNodes $ByPath $ByPath[$File.Base] ($Depth + 1)
        foreach ($k in $base.Keys) { $nodes[$k] = $base[$k] }
    }
    foreach ($section in @($File.Sections | Where-Object { $null -ne $_.NodePath })) {
        $path = $section.NodePath
        if ($File.Instances.ContainsKey($path) -and $path -ne '.' -and $ByPath.ContainsKey($File.Instances[$path])) {
            $inner = Get-ArtSceneNodes $ByPath $ByPath[$File.Instances[$path]] ($Depth + 1)
            foreach ($k in $inner.Keys) { $nodes[$(if ($k -eq '.') { $path } else { "$path/$k" })] = $inner[$k] }
        }
        if (-not $nodes.Contains($path)) {
            $nodes[$path] = [pscustomobject]@{ Type = $section.Type; Name = $section.Node; Line = $section.Line; File = $File.Path; Props = [ordered]@{} }
        } else {
            $old = $nodes[$path]
            $nodes[$path] = [pscustomobject]@{ Type = $(if ($section.Type) { $section.Type } else { $old.Type }); Name = $old.Name; Line = $old.Line; File = $old.File; Props = [ordered]@{} }
            foreach ($k in $old.Props.Keys) { $nodes[$path].Props[$k] = $old.Props[$k] }
        }
        foreach ($k in $section.Props.Keys) { $nodes[$path].Props[$k] = $section.Props[$k] }
    }
    return $nodes
}

# The scene side of the Grading table (#330): for each scene, the look its files write (the Environment its WorldEnvironment
# or Camera3D loads, else for a 3D level the project default; camera attributes; visible lights and CanvasModulate; shader
# materials on Controls covering the screen), assembled through inherited and instanced scenes and with Godot's defaults
# for what is left out, against the Grading rows of its palette group, as shot compares the values that win. A value
# differing between levels (scenes that are not instanced by another, with an Environment) of one group is reported, and a
# level of a group with Environment rows that embeds its own Environment. Values set from code are not in the files:
# shot's look (#342) sees those.
function Get-ArtGradingFindings([string]$ProjectDir, $Config, $Files, [string]$StyleGuide, [scriptblock]$GroupOf, $Notes) {
    $grading = Read-StyleGrading $StyleGuide
    if (@($grading.rows).Count -eq 0) {
        $why = if (-not $StyleGuide) { 'there is no docs/STYLE.md' } elseif (@($grading.problems).Count) { "no Grading row of docs/STYLE.md can be read: $(@($grading.problems) -join '; ')" } else { 'docs/STYLE.md has no Grading rows' }
        $Notes.Add("No grading check: $why")
        Add-ArtSkip 'environment' $why
        return @()
    }
    $rows = Read-StylePaletteRows $StyleGuide
    $styleName = if ($StyleGuide) { [System.IO.Path]::GetRelativePath($ProjectDir, $StyleGuide) -replace '\\', '/' } else { 'docs/STYLE.md' }
    $byPath = @{}
    foreach ($file in $Files) { $byPath[$file.Path] = $file }
    $instanced = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($file in $Files) { foreach ($k in $file.Instances.Keys) { if ($k -ne '.') { [void]$instanced.Add($file.Instances[$k]) } } }
    $projectGodot = Get-Content -LiteralPath (Join-Path $ProjectDir 'project.godot') -Raw
    # The project's rendering settings a Grading row can hold (Project.<name>), with Godot's defaults under them and the line
    # that writes each (line 1 for a default).
    $projectValues = [ordered]@{}
    $projectLines = @{}
    $inRendering = $false
    $godotLines = @($projectGodot -split '\r?\n')
    $written = @{}
    for ($l = 0; $l -lt $godotLines.Count; $l++) {
        if ($godotLines[$l] -match '^\[(?<s>[^\]]+)\]') { $inRendering = $Matches.s -eq 'rendering'; continue }
        if ($inRendering -and $godotLines[$l] -match '^(?<k>[^=]+)=(?<v>.*)$') { $written[$Matches.k] = [pscustomobject]@{ Value = $Matches.v.Trim(); Line = $l + 1 } }
    }
    foreach ($name in $script:ArtProjectSettings.Keys) {
        $setting = $script:ArtProjectSettings[$name]
        $projectValues[$name] = $setting.Default
        $projectLines[$name] = 1
        if ($written.ContainsKey($setting.Path)) {
            $v = ConvertFrom-ArtGradingValue $written[$setting.Path].Value @("Project.$name")
            if ($null -ne $v) { $projectValues[$name] = $v; $projectLines[$name] = $written[$setting.Path].Line }
        }
    }
    $unitsOn = [bool]$projectValues['use_physical_light_units']
    $defaultEnvironment = if ($projectGodot -match '(?m)^environment/defaults/default_environment="(?<p>[^"]+)"') { ConvertTo-ArtPath $Matches.p } else { $null }
    # A resource a property names, from the file that writes the property: its section and where it is.
    $resolve = {
        param($Prop)
        $m = [regex]::Match($Prop.Value, '^(?<kind>Ext|Sub)Resource\("(?<id>[^"]+)"\)$')
        if (-not $m.Success -or -not $byPath.ContainsKey($Prop.File)) { return $null }
        $owner = $byPath[$Prop.File]
        if ($m.Groups['kind'].Value -eq 'Sub') {
            $sec = @($owner.Sections | Where-Object { $_.Id -eq $m.Groups['id'].Value })
            if ($sec.Count) { return [pscustomobject]@{ Section = $sec[0]; File = $owner; Embedded = $true } }
            return $null
        }
        if (-not $owner.Ids.ContainsKey($m.Groups['id'].Value)) { return $null }
        $target = $owner.Ids[$m.Groups['id'].Value]
        if (-not $byPath.ContainsKey($target)) { return $null }
        $sec = @($byPath[$target].Sections | Where-Object { $_.Id -eq '.' })
        if ($sec.Count) { return [pscustomobject]@{ Section = $sec[0]; File = $byPath[$target]; Embedded = $false } }
        return $null
    }
    $at = { param($FilePath, [int]$Line) "res://$FilePath`:$Line" }
    $found = [System.Collections.Generic.List[object]]::new()
    $shots = [System.Collections.Generic.List[object]]::new()
    foreach ($file in @($Files | Where-Object Scene)) {
        $nodes = Get-ArtSceneNodes $byPath $file 0
        $visible = @($nodes.Keys | Where-Object { -not ($nodes[$_].Props.Contains('visible') -and $nodes[$_].Props['visible'].Value -eq 'false') })
        $group = & $GroupOf $file.Path
        $isLevel = -not $instanced.Contains($file.Path)
        $look = [ordered]@{ environment = $null; cameraAttributes = $null; lights = @(); canvasModulate = @(); shaders = @() }
        $envSection = $null
        # Where each written value is, by the look's "where" and the property: the line that writes it, not the node's.
        $lines = @{}
        $remember = { param([string]$Where, $Props) foreach ($k in $Props.Keys) { $lines["$Where|$k"] = "$($Props[$k].File)|$($Props[$k].Line)" } }
        $holders = @($visible | Where-Object { $nodes[$_].Type -in 'Camera3D', 'WorldEnvironment' } | Sort-Object { $nodes[$_].Type -ne 'Camera3D' })
        $embeddedAt = $null
        foreach ($key in $holders) {
            $holder = $nodes[$key]
            if (-not $look.environment -and $holder.Props.Contains('environment')) {
                $env = & $resolve $holder.Props['environment']
                if ($env -and $env.Section.Type -eq 'Environment') {
                    $envSection = $env.Section
                    $look.environment = [pscustomobject]@{ source = "$(& $at $env.File.Path $env.Section.Line)$(if ($env.Embedded) { ' (embedded)' })"; values = (Get-ArtGradingValues $env.Section.Props 'Environment' 'Environment' $env.File) }
                    & $remember $look.environment.source $env.Section.Props
                    # Embedded in this level's own file; one embedded in a shared scene the levels instance is the shared place.
                    if ($env.Embedded -and $env.File.Path -eq $file.Path) { $embeddedAt = [pscustomobject]@{ Name = $holder.Name; File = $holder.Props['environment'].File; Line = $holder.Props['environment'].Line } }
                }
            }
            $attrKey = if ($holder.Type -eq 'Camera3D') { 'attributes' } else { 'camera_attributes' }
            if (-not $look.cameraAttributes -and $holder.Props.Contains($attrKey)) {
                $attr = & $resolve $holder.Props[$attrKey]
                if ($attr) {
                    $look.cameraAttributes = [pscustomobject]@{ class = $attr.Section.Type; values = (Get-ArtGradingValues $attr.Section.Props $attr.Section.Type 'CameraAttributes') }
                    & $remember $attr.Section.Type $attr.Section.Props
                }
            }
        }
        # A 3D level with no Environment of its own draws with the project default, as Godot does.
        $is3d = $nodes.Contains('.') -and ($nodes['.'].Type -match '3D$' -or @($nodes.Keys | Where-Object { $nodes[$_].Type -eq 'Camera3D' }).Count)
        if (-not $look.environment -and $isLevel -and $is3d -and $defaultEnvironment -and $byPath.ContainsKey($defaultEnvironment)) {
            $sec = @($byPath[$defaultEnvironment].Sections | Where-Object { $_.Id -eq '.' -and $_.Type -eq 'Environment' })
            if ($sec.Count) {
                $envSection = $sec[0]
                $look.environment = [pscustomobject]@{ source = "$(& $at $defaultEnvironment $sec[0].Line) (the project default)"; values = (Get-ArtGradingValues $sec[0].Props 'Environment' 'Environment' $byPath[$defaultEnvironment]) }
                & $remember $look.environment.source $sec[0].Props
            }
        }
        $look.lights = @(foreach ($key in @($visible | Where-Object { $nodes[$_].Type -match 'Light(2|3)D$' })) {
            $n = $nodes[$key]
            $path = "$(& $at $n.File $n.Line) $($n.Name)"
            & $remember "$path ($($n.Type))" $n.Props
            $values = Get-ArtGradingValues $n.Props $n.Type $(if ($n.Type -like '*3D') { 'Light3D' } else { 'Light2D' })
            # Physical-unit values (#407) count only with the units on, as Godot applies and shot records them: then the
            # temperature defaults to 6500 K; off, a written one does nothing and is left out.
            if ($n.Type -like '*3D') {
                foreach ($unitProperty in 'light_temperature', 'light_intensity_lux', 'light_intensity_lumens') {
                    if (-not $unitsOn -and $values.PSObject.Properties[$unitProperty]) { $values.PSObject.Properties.Remove($unitProperty) }
                }
                if ($unitsOn -and -not $values.PSObject.Properties['light_temperature']) { $values | Add-Member -NotePropertyName light_temperature -NotePropertyValue 6500.0 }
            }
            # The sun's elevation and azimuth (#407), as shot.gd records them from its global transform: the light's own
            # transform turned by each parent's, up to the scene's root (instanced scenes' overrides included).
            if ($n.Type -eq 'DirectionalLight3D') {
                $chain = [System.Collections.Generic.List[string]]::new()
                $setAt = $null
                $parts = @(if ($key -ne '.') { $key -split '/' })
                for ($p = $parts.Count; $p -ge 0; $p--) {
                    $ancestor = if ($p -eq 0) { '.' } else { $parts[0..($p - 1)] -join '/' }
                    if (-not $nodes.Contains($ancestor)) { continue }
                    # Godot's global transform stops at a parent that is not a Node3D (a plain Node as a folder): its own
                    # type is known only when the scene writes it, so an untyped override is taken as 3D.
                    if ($p -lt $parts.Count -and $nodes[$ancestor].Type -and $nodes[$ancestor].Type -match $script:ArtNot3DParent) { break }
                    $props = $nodes[$ancestor].Props
                    $chain.Add($(if ($props.Contains('transform')) { $props['transform'].Value } else { '' }))
                    if (-not $setAt -and $props.Contains('transform')) { $setAt = $props['transform'] }
                    # A top_level node ignores its parents' transforms.
                    if ($ancestor -eq '.' -or ($props.Contains('top_level') -and $props['top_level'].Value -eq 'true')) { break }
                }
                $angles = Get-ArtSunAngles @($chain)
                if ($angles) {
                    $values | Add-Member -NotePropertyName elevation -NotePropertyValue $angles.elevation; $values | Add-Member -NotePropertyName azimuth -NotePropertyValue $angles.azimuth
                    # Reported at the nearest transform that turns it.
                    if ($setAt) { foreach ($k in 'elevation', 'azimuth') { $lines["$path ($($n.Type))|$k"] = "$($setAt.File)|$($setAt.Line)" } }
                }
            }
            [pscustomobject]@{ class = $n.Type; path = $path; values = $values }
        })
        # GI nodes and reflection probes (#407, #408), the sky's material and the project's light units, as shot.gd records them.
        $look['gi'] = @(foreach ($key in @($visible | Where-Object { $nodes[$_].Type -in 'LightmapGI', 'VoxelGI', 'ReflectionProbe' })) {
            $n = $nodes[$key]
            $path = "$(& $at $n.File $n.Line) $($n.Name)"
            & $remember "$path ($($n.Type))" $n.Props
            [pscustomobject]@{ class = $n.Type; path = $path; values = (Get-ArtGradingValues $n.Props $n.Type $n.Type) }
        })
        $look['sky'] = $null
        if ($look.environment -and $envSection -and $envSection.Props.Contains('sky')) {
            $sky = & $resolve $envSection.Props['sky']
            if ($sky -and $sky.Section.Type -eq 'Sky' -and $sky.Section.Props.Contains('sky_material')) {
                $material = & $resolve $sky.Section.Props['sky_material']
                if ($material -and $material.Section.Type -match 'SkyMaterial$') {
                    $look['sky'] = [pscustomobject]@{ class = $material.Section.Type; values = (Get-ArtGradingValues $material.Section.Props $material.Section.Type 'SkyMaterial') }
                    & $remember $material.Section.Type $material.Section.Props
                }
            }
        }
        # FogVolume nodes (#411), each with its FogMaterial's values, as shot.gd records them; a Grading row's FogVolume.count is how many.
        $look['fogVolumes'] = @(foreach ($key in @($visible | Where-Object { $nodes[$_].Type -eq 'FogVolume' })) {
            $n = $nodes[$key]
            $path = "$(& $at $n.File $n.Line) $($n.Name)"
            & $remember "$path (FogVolume)" $n.Props
            $values = Get-ArtGradingValues $n.Props 'FogVolume' 'FogVolume'
            $material = if ($n.Props.Contains('material')) { & $resolve $n.Props['material'] } else { $null }
            if ($material -and $material.Section.Type -eq 'FogMaterial') {
                $fog = Get-ArtGradingValues $material.Section.Props 'FogMaterial' 'FogMaterial'
                foreach ($p in $fog.PSObject.Properties) { $values | Add-Member -NotePropertyName $p.Name -NotePropertyValue $p.Value -Force }
                & $remember "$path (FogVolume)" $material.Section.Props
            }
            [pscustomobject]@{ class = 'FogVolume'; path = $path; values = $values }
        })
        $look['project'] = [pscustomobject]@{ values = [pscustomobject]$projectValues }
        # Reported once, at project.godot, not at every scene.
        foreach ($name in $projectLines.Keys) { $lines["project.godot|$name"] = "project.godot|$($projectLines[$name])" }
        $look.canvasModulate = @(foreach ($key in @($visible | Where-Object { $nodes[$_].Type -eq 'CanvasModulate' })) {
            $n = $nodes[$key]
            $path = "$(& $at $n.File $n.Line) $($n.Name)"
            & $remember $path $n.Props
            [pscustomobject]@{ path = $path; values = (Get-ArtGradingValues $n.Props 'CanvasModulate' 'CanvasModulate') }
        })
        # Full-screen passes, as shot sees them: a ShaderMaterial on a Control anchored to the whole screen.
        $look.shaders = @(foreach ($key in $visible) {
            $n = $nodes[$key]
            if (-not $n.Props.Contains('material') -or $n.Type -match '(2|3)D$') { continue }
            $full = ($n.Props.Contains('anchors_preset') -and $n.Props['anchors_preset'].Value -eq '15') -or
                ($n.Props.Contains('anchor_right') -and $n.Props['anchor_right'].Value -eq '1.0' -and $n.Props.Contains('anchor_bottom') -and $n.Props['anchor_bottom'].Value -eq '1.0')
            if (-not $full) { continue }
            $mat = & $resolve $n.Props['material']
            if (-not $mat -or $mat.Section.Type -ne 'ShaderMaterial' -or -not $mat.Section.Props.Contains('shader')) { continue }
            $sm = [regex]::Match($mat.Section.Props['shader'].Value, '^ExtResource\("(?<id>[^"]+)"\)$')
            if (-not $sm.Success -or -not $mat.File.Ids.ContainsKey($sm.Groups['id'].Value)) { continue }
            $shaderPath = $mat.File.Ids[$sm.Groups['id'].Value]
            $uniforms = [ordered]@{}
            $defaults = Get-ShaderUniformDefaults (Join-Path $ProjectDir $shaderPath)
            foreach ($k in $defaults.Keys) { $uniforms[$k] = $defaults[$k] }
            foreach ($k in $mat.Section.Props.Keys) {
                if ($k -notlike 'shader_parameter/*') { continue }
                $v = ConvertFrom-ArtGradingValue $mat.Section.Props[$k].Value @()
                if ($null -ne $v) { $uniforms[$k.Substring(17)] = $v }
            }
            [pscustomobject]@{ shader = [System.IO.Path]::GetFileNameWithoutExtension($shaderPath); file = "res://$shaderPath"; path = "$(& $at $mat.File.Path $mat.Section.Line) on $($n.Name)"; uniforms = [pscustomobject]$uniforms }
        })
        if (-not $look.environment -and $look.lights.Count -eq 0 -and $look.canvasModulate.Count -eq 0 -and $look.shaders.Count -eq 0 -and $look.gi.Count -eq 0 -and $look.fogVolumes.Count -eq 0 -and -not $look.cameraAttributes) { continue }
        if ($embeddedAt -and $isLevel -and $group -and @(Get-GradingRowsFor $grading $group | Where-Object { $_.setting -like 'Environment.*' }).Count) {
            $found.Add([pscustomobject]@{ Rule = 'environment'; File = $embeddedAt.File; Line = $embeddedAt.Line; Message = "$($embeddedAt.Name) in the level res://$($file.Path) embeds its own Environment; save it as a .tres the levels of $group share (or use the project default), so one grade is edited in one place" })
        }
        $shots.Add([pscustomobject]@{ file = "res://$($file.Path)"; scene = "res://$($file.Path)"; locale = $null; look = [pscustomobject]$look; group = $group; Path = $file.Path; Level = ($isLevel -and $null -ne $look.environment); Lines = $lines })
    }
    if ($shots.Count -eq 0) {
        Add-ArtSkip 'environment' 'no scene has an Environment, a light, or anything else the Grading rows are about'
        return @($found)
    }
    # Values outside their row, at the file and line that write them (a value inherited from Godot's default, at the scene).
    $compared = Compare-ShotLook @($shots) $grading $rows $Config.tolerance
    $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $skipped = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $checked = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $compares = 0
    for ($i = 0; $i -lt $shots.Count; $i++) {
        foreach ($check in @($compared.Shots[$i].Checks)) {
            if (@($check.values).Count) { [void]$checked.Add($check.setting) }
            $rule = @($grading.rows | Where-Object { $_.setting -eq $check.setting -and $_.line -eq $check.line })[0]
            foreach ($v in @($check.values)) {
                # A number where the row lists names: an enum this check has no names for; shot -Json compares it by name.
                if ($rule.kind -eq 'oneOf' -and ($v.value -is [double]) -and @($rule.values | Where-Object { $_ -notmatch '^-?[\d.]+$' }).Count) { [void]$skipped.Add($check.setting); continue }
                $compares++
                if (Test-LookValue $rule $v.value $rows $Config.tolerance) { continue }
                $property = ($check.setting -split '\.')[-1]
                $written = $shots[$i].Lines["$($v.where)|$property"]
                $where = [regex]::Match("$($v.where)", '^res://(?<f>[^:]+):(?<l>\d+)')
                $file = if ($written) { $written.Split('|')[0] } elseif ($where.Success) { $where.Groups['f'].Value } else { $shots[$i].Path }
                $line = if ($written) { [int]$written.Split('|')[1] } elseif ($where.Success) { [int]$where.Groups['l'].Value } else { 0 }
                if (-not $seen.Add("$file|$line|$($check.setting)|$($check.line)")) { continue }
                $found.Add([pscustomobject]@{ Rule = 'environment'; File = $file; Line = $line; Message = "$($check.setting) is $($v.value) ($($v.where), in res://$($shots[$i].Path)); the Grading table allows $($check.allowed) ($styleName line $($check.line))" })
            }
        }
    }
    # One value per level of a group: props and shared scenes count where they are used, not as levels of their own.
    $levels = @($shots | Where-Object Level)
    if ($levels.Count -gt 1) {
        foreach ($problem in @((Compare-ShotLook $levels $grading $rows $Config.tolerance).Problems | Where-Object { $_ -match ' differs between scenes of ' })) {
            $setting = ($problem -split ' ')[0]
            $line = @($grading.rows | Where-Object { $_.setting -eq $setting })[0].line
            $found.Add([pscustomobject]@{ Rule = 'environment'; File = $styleName; Line = $line; Message = ($problem -replace ' differs between scenes of ', ' differs between levels of ') })
        }
    }
    if ($compares -eq 0) { Add-ArtSkip 'environment' 'no scene has a value that a Grading row is about' }
    $unchecked = @(@($grading.rows | ForEach-Object { $_.setting } | Sort-Object -Unique) | Where-Object { -not $checked.Contains($_) })
    if ($unchecked.Count) { $Notes.Add("Grading rows no scene file sets or defaults: $($unchecked -join ', ') (a class the scenes do not hold, or a value they leave to a default this check does not know; shot -Json compares the values in effect)") }
    if ($skipped.Count) { $Notes.Add("Grading rows compared by name that the scenes write as numbers this check cannot name: $(@($skipped) -join ', ') (shot -Json compares them by name)") }
    return @($found)
}

# 3D budgets, density and scale (#339): every scene or model (.tscn, .scn, .glb, .gltf, .blend, .fbx, .obj) of a class with
# maxTriangles, texelDensity or height, and the reference object, measured in Godot (tools/meshes.gd: triangles,
# materials, merged AABB height, texel density per textured surface). Heights are judged after scaling by the reference:
# a reference measured at 4 m that art.json says is 2.1 m tall means every height is read at 2.1 / 4. Needs GODOT_BIN
# (the test command sets Godot up); without it, a note. Measurements go to art-meshes.json in $ResultsDir.
function Get-ArtMeshFindings([string]$ProjectDir, $Config, [string]$ResultsDir, $Notes) {
    $classes = @($Config.classes.Keys | Where-Object { $c = $Config.classes[$_]; $c.Contains('maxTriangles') -or $c.Contains('texelDensity') -or $c.Contains('height') })
    $meshRules = [ordered]@{ budget = 'maxTriangles'; density = 'texelDensity'; scale = 'height' }
    foreach ($rule in $meshRules.Keys) {
        if ($rule -eq 'scale' -and $Config.reference) { continue }
        if (@($classes | Where-Object { $Config.classes[$_].Contains($meshRules[$rule]) }).Count -eq 0) { Add-ArtSkip $rule "no class in art.json has ""$($meshRules[$rule])""" }
    }
    if ($classes.Count -eq 0 -and -not $Config.reference) { return @() }
    $extensions = [System.Collections.Generic.HashSet[string]]::new([string[]]@('.tscn', '.scn', '.glb', '.gltf', '.blend', '.fbx', '.obj'), [StringComparer]::OrdinalIgnoreCase)
    $members = [ordered]@{}
    foreach ($file in @(Find-ProjectFiles -Root $ProjectDir -Filter '*')) {
        if (-not $extensions.Contains($file.Extension)) { continue }
        $path = [System.IO.Path]::GetRelativePath($ProjectDir, $file.FullName) -replace '\\', '/'
        if ($path -match $script:ArtScanExclude) { continue }
        foreach ($class in $classes) { if ($path -match (ConvertTo-AssetPathRegex $Config.classes[$class].glob)) { $members[$path] = $class; break } }
    }
    $paths = @($members.Keys)
    $found = [System.Collections.Generic.List[object]]::new()
    $reference = $null
    if ($Config.reference) {
        if (Test-Path -LiteralPath (Join-Path $ProjectDir $Config.reference.scene)) { $reference = $Config.reference.scene; if ($reference -notin $paths) { $paths += $reference } }
        else { $found.Add([pscustomobject]@{ Rule = 'scale'; File = 'art.json'; Line = 0; Message = "the reference object res://$($Config.reference.scene) does not exist, so heights are judged unscaled" }) }
    }
    foreach ($rule in $meshRules.Keys) {
        if ($rule -eq 'scale' -and $reference) { continue }
        if (@($members.Values | Where-Object { $Config.classes[$_].Contains($meshRules[$rule]) }).Count -eq 0) { Add-ArtSkip $rule "no scene or model is in a class with ""$($meshRules[$rule])""" }
    }
    if ($paths.Count -eq 0) { return @($found) }
    if (-not $env:GODOT_BIN -or -not (Test-Path -LiteralPath $env:GODOT_BIN)) {
        $Notes.Add('No 3D measurement: Godot is not set up here (the test command sets it up)')
        Add-ArtSkip @($meshRules.Keys) 'Godot is not set up here (the test command sets it up)'
        return @($found)
    }
    $dir = if ($ResultsDir) { $ResultsDir } else { [System.IO.Path]::GetTempPath() }
    $list = Join-Path $dir 'art-meshes.txt'
    Set-Content -LiteralPath $list -Value @($paths | ForEach-Object { "res://$_" }) -Encoding utf8
    $tool = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../tools/meshes.gd')).Path -replace '\\', '/'
    $log = Join-Path $dir 'art-meshes.log'
    # A frame limit as a backstop: each model takes a frame or two, and a script error must not leave Godot running.
    # After "@@mesh done" Godot gets a short grace to exit (#471).
    $code = Invoke-Logged $env:GODOT_BIN @('--headless', '--path', $ProjectDir, '--quit-after', "$([math]::Max(600, $paths.Count * 30))", '-s', $tool, '--', "--art-list=$list") $log -DoneLine '^@@mesh done$'
    $null = Get-LateExit $code 'the last model' 'the models it measured are kept'
    $measured = [ordered]@{}
    $failed = [ordered]@{}
    $inv = [cultureinfo]::InvariantCulture
    $done = $false
    foreach ($line in @(Get-Content -LiteralPath $log)) {
        if ($line -eq '@@mesh done') { $done = $true; continue }
        if ($line -match '^@@mesh error (?<p>res://[^|]+)\|(?<why>.+)$') {
            $failed[(ConvertTo-ArtPath $Matches.p)] = $Matches.why
        } elseif ($line -match '^@@mesh (?<p>res://[^|]+)\|(?<t>\d+)\|(?<m>\d+)\|(?<h>[-\d.]+)\|(?<dmin>[-\d.]+)\|(?<dmax>[-\d.]+)$') {
            $measured[(ConvertTo-ArtPath $Matches.p)] = [ordered]@{ triangles = [int]$Matches.t; materials = [int]$Matches.m; height = [double]::Parse($Matches.h, $inv)
                densityMin = [double]::Parse($Matches.dmin, $inv); densityMax = [double]::Parse($Matches.dmax, $inv) }
        }
    }
    # A run that ended early judged only some of the models: every rule it measures for fails, before the art lock too (#480).
    if (-not $done) {
        $why = "Godot stopped after measuring $($measured.Count) of $($paths.Count) model(s) (exit $code; see $log)"
        $Notes.Add("3D measurement: $why")
        foreach ($rule in $meshRules.Keys) { if (-not $script:ArtSkips.Contains($rule)) { $script:ArtStops[$rule] = $why } }
    }
    # Each model is measured, or says why not: the rule it was listed for (a class with only a height rule gets scale).
    $ruleOf = {
        param([string]$Path)
        if ($Path -eq $reference -and -not $members.Contains($Path)) { return @('scale') }
        $rules = $Config.classes[$members[$Path]]
        foreach ($rule in $meshRules.Keys) { if ($rules.Contains($meshRules[$rule])) { $rule } }
    }
    foreach ($path in $paths) {
        if ($measured.Contains($path)) { continue }
        $why = if ($failed.Contains($path)) { $failed[$path] } else { "Godot ended before it (exit $code; see $log)" }
        foreach ($rule in @(& $ruleOf $path)) { $found.Add([pscustomobject]@{ Rule = $rule; File = $path; Line = 0; Message = "could not be measured: $why" }) }
    }
    if ($done -and @($members.Keys | Where-Object { $measured.Contains($_) -and $Config.classes[$members[$_]].Contains('texelDensity') -and $measured[$_].densityMin -ge 0 }).Count -eq 0) {
        Add-ArtSkip 'density' 'no model of a class with "texelDensity" has a texture to measure'
    }
    $factor = 1.0
    if ($reference) {
        $refMeasured = if ($measured.Contains($reference)) { $measured[$reference].height } else { 0 }
        if ($refMeasured -gt 0) {
            $factor = $Config.reference.height / $refMeasured
            # Off by more than 10% of the height art.json gives.
            if ([math]::Abs($refMeasured / $Config.reference.height - 1) -gt 0.1) {
                $found.Add([pscustomobject]@{ Rule = 'scale'; File = $reference; Line = 0; Message = "the reference object measures $([math]::Round($refMeasured, 2)) m, art.json says $($Config.reference.height) m: the scene units are off by x$([math]::Round(1 / $factor, 2)) (check the import scale); heights are judged at that ratio" })
            }
        } elseif ($measured.Contains($reference)) {
            $found.Add([pscustomobject]@{ Rule = 'scale'; File = $reference; Line = 0; Message = 'the reference object has no mesh to measure, so heights are judged unscaled' })
        }
    }
    foreach ($path in $members.Keys) {
        if (-not $measured.Contains($path)) { continue }
        $m = $measured[$path]; $class = $members[$path]; $rules = $Config.classes[$class]
        if ($rules.Contains('maxTriangles') -and $m.triangles -gt [long]$rules['maxTriangles']) {
            $found.Add([pscustomobject]@{ Rule = 'budget'; File = $path; Line = 0; Message = "class $class`: $($m.triangles) triangles, over the budget of $($rules['maxTriangles']) ($($m.materials) material(s))" })
        }
        if ($rules.Contains('texelDensity') -and $m.densityMin -ge 0) {
            $low = [double]@($rules['texelDensity'])[0]; $high = [double]@($rules['texelDensity'])[1]
            if ($m.densityMin -lt $low -or $m.densityMax -gt $high) {
                $found.Add([pscustomobject]@{ Rule = 'density'; File = $path; Line = 0; Message = "class $class`: texel density $([math]::Round($m.densityMin, 1)) to $([math]::Round($m.densityMax, 1)) px/m, outside $low to $high" })
            }
        }
        if ($rules.Contains('height') -and $m.height -lt 0) {
            $found.Add([pscustomobject]@{ Rule = 'scale'; File = $path; Line = 0; Message = "class $class`: no mesh to measure (MeshInstance3D, MultiMeshInstance3D or a root CSG shape)" })
        } elseif ($rules.Contains('height')) {
            $low = [double]@($rules['height'])[0]; $high = [double]@($rules['height'])[1]
            $metres = $m.height * $factor
            if ($metres -lt $low -or $metres -gt $high) {
                $found.Add([pscustomobject]@{ Rule = 'scale'; File = $path; Line = 0; Message = "class $class`: $([math]::Round($metres, 2)) m tall$(if ($factor -ne 1) { " (measured $([math]::Round($m.height, 2)), scaled by the reference)" }), outside $low to $high m" })
            }
        }
    }
    if ($ResultsDir) { ConvertTo-Json -InputObject $measured -Depth 4 | Set-Content -LiteralPath (Join-Path $ResultsDir 'art-meshes.json') -Encoding utf8 }
    return @($found)
}

# --- Shapes and icons (#423) ------------------------------------------------------------------------------------------

# A Shapes cell as [low, high] in pixels: "2", "2 px" or "0 to 4"; $null when empty, a message when it cannot be read.
function ConvertFrom-ArtShapeRange([string]$Cell) {
    $text = ($Cell -replace '`', '').Trim()
    if (-not $text) { return $null }
    $inv = [cultureinfo]::InvariantCulture
    if ($text -match '^(?<a>\d+(\.\d+)?)\s*(px)?$') { $a = [double]::Parse($Matches.a, $inv); return , @($a, $a) }
    if ($text -match '^(?<a>\d+(\.\d+)?)\s*(px)?\s+to\s+(?<b>\d+(\.\d+)?)\s*(px)?$') {
        $a = [double]::Parse($Matches.a, $inv); $b = [double]::Parse($Matches.b, $inv)
        if ($a -le $b) { return , @($a, $b) }
    }
    return "'$Cell' is a number of pixels or 'a to b'"
}

function Format-ArtNumber([double]$Value) { return ([math]::Round($Value, 2)).ToString([cultureinfo]::InvariantCulture) }

# The Shapes table (docs/art-checks.md section 2): one row per Style (Control class and style name as the theme names them:
# Button/normal, Button for all of a class's styles, */panel, or *), with the allowed Box kinds, Corner radius, Border and
# Shadow in pixels, Anti-aliasing and, for StyleBoxTexture, Textures. An empty cell is not judged. Returns Rows and
# Problems (line, message).
function Read-ArtShapeRows([string]$StyleGuide) {
    $rows = [System.Collections.Generic.List[object]]::new()
    $problems = [System.Collections.Generic.List[object]]::new()
    foreach ($row in (Read-StyleTable $StyleGuide 'Shapes')) {
        $cell = { param([string[]]$Names) foreach ($n in $Names) { if ($row.Contains($n)) { return "$($row[$n])".Trim() } }; return '' }
        $target = (& $cell 'Style', 'Styles', 'Control') -replace '`', ''
        if (-not $target) { continue }
        $m = [regex]::Match($target, '^(?<c>\*|[A-Za-z_]\w*)(/(?<n>\*|\w+))?$')
        if (-not $m.Success) { $problems.Add([pscustomobject]@{ Line = $row.line; Message = "the Shapes row '$target' names a style as Class/name (Button/normal), Class, */name or *" }); continue }
        $class = $m.Groups['c'].Value
        $style = if ($m.Groups['n'].Success) { $m.Groups['n'].Value } else { '*' }
        $entry = [pscustomobject]@{ Target = $target; Class = $class; Style = $style; Rank = $(if ($class -ne '*') { 2 } else { 0 }) + $(if ($style -ne '*') { 1 } else { 0 })
            Kinds = @(); Radius = $null; Border = $null; Shadow = $null; AA = $null; Textures = @(); Line = $row.line; Allows = '' }
        $box = & $cell 'Box', 'Kind'
        $entry.Kinds = @([regex]::Matches($box, 'StyleBox\w*') | ForEach-Object Value)
        if ($box -and $entry.Kinds.Count -eq 0) { $problems.Add([pscustomobject]@{ Line = $row.line; Message = "the Shapes row $target`: Box is StyleBoxFlat, StyleBoxTexture or StyleBoxEmpty, not '$box'" }) }
        $bad = $false
        foreach ($pair in @(@('Radius', 'Corner radius'), @('Border', 'Border'), @('Shadow', 'Shadow'))) {
            $range = ConvertFrom-ArtShapeRange (& $cell $pair[1])
            if ($range -is [string]) { $problems.Add([pscustomobject]@{ Line = $row.line; Message = "the Shapes row $target`: $($pair[1]) $range" }); $bad = $true }
            else { $entry.($pair[0]) = $range }
        }
        $aa = & $cell 'Anti-aliasing', 'Antialiasing', 'AA'
        if ($aa -match '^(on|yes|true)$') { $entry.AA = $true }
        elseif ($aa -match '^(off|no|false)$') { $entry.AA = $false }
        elseif ($aa) { $problems.Add([pscustomobject]@{ Line = $row.line; Message = "the Shapes row $target`: Anti-aliasing is on or off, not '$aa'" }); $bad = $true }
        $entry.Textures = @([regex]::Matches((& $cell 'Textures', 'Texture'), 'res://[^\s,`|]+') | ForEach-Object { ConvertTo-ArtPath $_.Value })
        if ($bad) { continue }
        $range = { param($r) if ($r[0] -eq $r[1]) { Format-ArtNumber $r[0] } else { "$(Format-ArtNumber $r[0]) to $(Format-ArtNumber $r[1])" } }
        $entry.Allows = @(
            if ($entry.Kinds.Count) { $entry.Kinds -join ' or ' }
            if ($entry.Radius) { "corner radius $(& $range $entry.Radius)" }
            if ($entry.Border) { "border $(& $range $entry.Border)" }
            if ($entry.Shadow) { "shadow $(& $range $entry.Shadow)" }
            if ($null -ne $entry.AA) { "anti-aliasing $(if ($entry.AA) { 'on' } else { 'off' })" }
            if ($entry.Textures.Count) { "textures $(@($entry.Textures | ForEach-Object { "res://$_" }) -join ', ')" }
        ) -join ', '
        $rows.Add($entry)
    }
    return [pscustomobject]@{ Rows = @($rows); Problems = @($problems) }
}

# A StyleBox section's values as Godot draws them, with Godot's defaults where unwritten: corners and borders (4 each, in
# pixels), the shadow (0 when its colour is transparent), anti-aliasing, skew, and a StyleBoxTexture's texture (an
# AtlasTexture as its sheet).
function Get-ArtBoxValues($File, $Box) {
    $inv = [cultureinfo]::InvariantCulture
    $num = {
        param([string]$Key)
        $v = 0.0
        if ($Box.Props.Contains($Key) -and [double]::TryParse($Box.Props[$Key].Value, [System.Globalization.NumberStyles]::Float, $inv, [ref]$v)) { return $v }
        return 0.0
    }
    $shadow = & $num 'shadow_size'
    if ($Box.Props.Contains('shadow_color') -and $null -eq (ConvertFrom-GodotColor $Box.Props['shadow_color'].Value)) { $shadow = 0.0 }
    $skewed = $Box.Props.Contains('skew') -and $Box.Props['skew'].Value -match '^Vector2\((?<x>[-\d.eE+]+), (?<y>[-\d.eE+]+)\)$' -and
        ([math]::Abs([double]::Parse($Matches.x, $inv)) -gt 1e-5 -or [math]::Abs([double]::Parse($Matches.y, $inv)) -gt 1e-5)
    $texture = ''
    if ($Box.Props.Contains('texture') -and $Box.Props['texture'].Value -match '^(?<kind>Ext|Sub)Resource\("(?<id>[^"]+)"\)$') {
        if ($Matches.kind -eq 'Ext' -and $File.Ids.ContainsKey($Matches.id)) { $texture = $File.Ids[$Matches.id] }
        elseif ($Matches.kind -eq 'Sub' -and $File.Atlases.ContainsKey($Matches.id)) {
            $atlas = Get-ArtAtlasKey $File $File.Atlases[$Matches.id]
            if ($atlas) { $texture = $atlas.Image }
        }
    }
    return [pscustomobject]@{ Kind = $Box.Type
        Radius = @(foreach ($c in 'top_left', 'top_right', 'bottom_right', 'bottom_left') { & $num "corner_radius_$c" })
        Border = @(foreach ($s in 'left', 'top', 'right', 'bottom') { & $num "border_width_$s" })
        Shadow = $shadow; AA = -not ($Box.Props.Contains('anti_aliasing') -and $Box.Props['anti_aliasing'].Value -eq 'false'); Skewed = $skewed; Texture = $texture }
}

# The most specific Shapes row for one use of a box (Types: its theme type variation, then its class and parent classes,
# as Godot looks a style up; Name: the style), or $null. A row naming an earlier type beats one naming a later one (a
# variation over its base, Button over BaseButton), as the earlier type's entries win in a Theme; then a row with the style
# name beats one without.
function Select-ArtShapeRow($Rows, $Use) {
    $best = $null; $bestScore = -1
    $types = @($Use.Types)
    foreach ($row in $Rows) {
        if (-not ($row.Style -eq '*' -or $row.Style -ceq $Use.Name)) { continue }
        $classScore = 0
        if ($row.Class -ne '*') {
            $index = [array]::IndexOf([string[]]$types, $row.Class)
            if ($index -lt 0) { continue }
            $classScore = $types.Count - $index
        }
        $score = 2 * $classScore + $(if ($row.Style -ne '*') { 1 } else { 0 })
        if ($score -gt $bestScore) { $best = $row; $bestScore = $score }
    }
    return $best
}

# What a box does that its row does not allow, as phrases ("corner radius 3", "anti-aliasing on"). StyleBoxEmpty draws
# nothing and StyleBoxLine is a separator's line, so neither is judged. Anti-aliasing counts only where Godot applies it,
# on a box with a rounded corner or a skew.
function Get-ArtShapeViolations($Values, $Row) {
    if ($Values.Kind -in 'StyleBoxEmpty', 'StyleBoxLine') { return @() }
    $out = [System.Collections.Generic.List[string]]::new()
    if ($Row.Kinds.Count -and $Values.Kind -cnotin $Row.Kinds) { $out.Add("a $($Values.Kind)") }
    $outside = { param($Range, [double[]]$Values) $Range -and @($Values | Where-Object { $_ -lt $Range[0] -or $_ -gt $Range[1] }).Count -gt 0 }
    $list = { param([double[]]$Values) @($Values | Sort-Object -Unique | ForEach-Object { Format-ArtNumber $_ }) -join '/' }
    if ($Values.Kind -eq 'StyleBoxFlat') {
        if (& $outside $Row.Radius $Values.Radius) { $out.Add("corner radius $(& $list $Values.Radius)") }
        if (& $outside $Row.Border $Values.Border) { $out.Add("border $(& $list $Values.Border)") }
        if (& $outside $Row.Shadow @($Values.Shadow)) { $out.Add("shadow $(Format-ArtNumber $Values.Shadow)") }
        $drawn = @($Values.Radius | Where-Object { $_ -gt 0 }).Count -gt 0 -or $Values.Skewed
        if ($null -ne $Row.AA -and $drawn -and $Values.AA -ne $Row.AA) { $out.Add("anti-aliasing $(if ($Values.AA) { 'on' } else { 'off' })") }
    }
    if ($Values.Kind -eq 'StyleBoxTexture' -and $Row.Textures.Count -and -not ($Values.Texture -and (Test-ArtPathMatch $Values.Texture $Row.Textures))) {
        $out.Add($(if ($Values.Texture) { "the texture res://$($Values.Texture)" } else { 'no texture' }))
    }
    return @($out)
}

# The StyleBoxes each Control of the project's UI scenes draws with, resolved by Godot (tools/styles.gd): the node's
# override, a parent's or the project Theme, or Godot's default theme. $null when Godot is not set up.
function Invoke-ArtStyleTool([string]$ProjectDir, [string[]]$Scenes, [string]$ResultsDir, $Notes) {
    if (-not $env:GODOT_BIN -or -not (Test-Path -LiteralPath $env:GODOT_BIN)) { return $null }
    $dir = if ($ResultsDir) { $ResultsDir } else { [System.IO.Path]::GetTempPath() }
    $list = Join-Path $dir 'art-styles.txt'
    Set-Content -LiteralPath $list -Value @($Scenes | ForEach-Object { "res://$_" }) -Encoding utf8
    $tool = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../tools/styles.gd')).Path -replace '\\', '/'
    $log = Join-Path $dir 'art-styles.log'
    # After "@@style done" Godot gets a short grace to exit (#471).
    $code = Invoke-Logged $env:GODOT_BIN @('--headless', '--path', $ProjectDir, '--quit-after', "$([math]::Max(600, $Scenes.Count * 30))", '-s', $tool, '--', "--art-list=$list") $log -DoneLine '^@@style done$'
    $null = Get-LateExit $code 'the last scene' 'the shapes it measured are kept'
    $inv = [cultureinfo]::InvariantCulture
    $records = [System.Collections.Generic.List[object]]::new()
    $done = $false
    foreach ($line in @(Get-Content -LiteralPath $log)) {
        if ($line -match '^@@style error (?<p>res://[^|]+)\|(?<why>.+)$') { $Notes.Add("Shapes: $($Matches.p) was not measured: $($Matches.why)"); continue }
        if ($line -eq '@@style done') { $done = $true; continue }
        if (-not $line.StartsWith('@@style ')) { continue }
        $f = $line.Substring(8).Split('|', 13)
        if ($f.Count -lt 13) { continue }
        $numbers = { param([string]$Text) @($Text.Split(',') | ForEach-Object { [double]::Parse($_, $inv) }) }
        $records.Add([pscustomobject]@{ Scene = (ConvertTo-ArtPath $f[0]); Class = $f[1]; Types = @($f[2].Split(',', [System.StringSplitOptions]::RemoveEmptyEntries)); Name = $f[3]; Source = $f[5]; NodePath = $f[12]
            Values = [pscustomobject]@{ Kind = $f[4]; Radius = (& $numbers $f[6]); Border = (& $numbers $f[7]); Shadow = [double]::Parse($f[8], $inv)
                AA = $f[9] -eq '1'; Skewed = $f[10] -eq '1'; Texture = $(if ($f[11]) { ConvertTo-ArtPath $f[11] } else { '' }) } })
    }
    if (-not $done) {
        $why = "Godot stopped before measuring every scene (exit $code; see $log)"
        $Notes.Add("Shapes: $why")
        $script:ArtStops['shape'] = $why
    }
    return , $records
}

# The shape check: each StyleBox in a scene, a Theme or its own file, and each one Godot's default theme or code gives a
# Control of a UI scene, against the most specific Shapes row for every way it is used.
function Get-ArtShapeFindings([string]$ProjectDir, $Files, [string]$StyleGuide, [string]$StyleName, [string]$ResultsDir, $Notes) {
    $found = [System.Collections.Generic.List[object]]::new()
    if (-not $StyleGuide) { $Notes.Add('No shape check: there is no docs/STYLE.md'); Add-ArtSkip 'shape' 'there is no docs/STYLE.md'; return @() }
    $read = Read-ArtShapeRows $StyleGuide
    foreach ($p in $read.Problems) { $found.Add([pscustomobject]@{ Rule = 'shape'; File = $StyleName; Line = $p.Line; Message = $p.Message }) }
    if ($read.Rows.Count -eq 0) {
        if ($read.Problems.Count -eq 0) {
            $Notes.Add('No shape check: docs/STYLE.md has no Shapes rows (Style | Box | Corner radius | Border | Shadow | Anti-aliasing | Textures | Why)')
            Add-ArtSkip 'shape' 'docs/STYLE.md has no Shapes rows'
        }
        return @($found)
    }
    $byPath = @{}
    foreach ($file in $Files) { $byPath[$file.Path] = $file }
    $boxes = [ordered]@{}
    $newBox = { param([string]$File, [int]$Line, $Values, [string]$Source) [pscustomobject]@{ File = $File; Line = $Line; Values = $Values; Source = $Source; Uses = [System.Collections.Generic.List[object]]::new(); Labels = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal); Scenes = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal) } }
    $addUse = {
        param($Box, [string[]]$Types, [string]$Name)
        $types = @($Types | Where-Object { $_ } | Select-Object -Unique)
        $label = "$(if ($types.Count) { $types[0] } else { '?' })/$Name"
        if ($Box.Labels.Add($label)) { $Box.Uses.Add([pscustomobject]@{ Types = $types; Name = $Name; Label = $label }) }
    }
    foreach ($file in $Files) {
        foreach ($box in $file.Boxes) {
            $key = if ($box.Id -eq '.') { $file.Path } else { "$($file.Path)::$($box.Id)" }
            $boxes[$key] = & $newBox $file.Path $box.Line (Get-ArtBoxValues $file $box) 'file'
        }
    }
    foreach ($file in $Files) {
        foreach ($use in $file.StyleUses) {
            $key = if ($use.Ref.StartsWith('sub:')) { "$($file.Path)::$($use.Ref.Substring(4))" } else { $use.Ref.Substring(4) }
            if (-not $boxes.Contains($key)) { continue }
            if ($null -eq $use.NodePath) {
                $base = if ($file.BaseTypes.ContainsKey($use.Type)) { $file.BaseTypes[$use.Type] } else { $null }
                & $addUse $boxes[$key] @($use.Type, $base) $use.Name
            } else {
                $type = if ($use.Type) { $use.Type } else { Get-ArtNodeType $byPath $file $use.NodePath 0 }
                & $addUse $boxes[$key] @($type) $use.Name
            }
        }
    }
    $scenes = @($Files | Where-Object Scene | ForEach-Object Path)
    $records = if ($scenes.Count) { Invoke-ArtStyleTool $ProjectDir $scenes $ResultsDir $Notes } else { @() }
    if ($null -eq $records) {
        $Notes.Add('Shapes judged from the files only: Godot is not set up here, so the boxes Godot''s default theme draws were not judged (the test command sets it up)')
        $records = @()
    }
    foreach ($r in $records) {
        if ($r.Source.StartsWith('res://')) {
            $key = ConvertTo-ArtPath $r.Source
            # A box from an add-on's or a test's Theme is theirs, like the rest of the files the scans skip.
            if ($key -match $script:ArtScanExclude) { continue }
            if (-not $boxes.Contains($key)) { $boxes[$key] = & $newBox ($key -replace '::.*$', '') 0 $r.Values 'file' }
        } else {
            $v = $r.Values
            $key = "$($r.Source)|$($r.Types -join ',')|$($v.Kind)|$($v.Radius -join ',')|$($v.Border -join ',')|$($v.Shadow)|$($v.AA)|$($v.Skewed)|$($v.Texture)"
            if (-not $boxes.Contains($key)) {
                $line = 0
                if ($byPath.ContainsKey($r.Scene)) { foreach ($s in $byPath[$r.Scene].Sections) { if ($s.NodePath -eq $r.NodePath) { $line = $s.Line; break } } }
                $boxes[$key] = & $newBox $r.Scene $line $v $r.Source
            }
            [void]$boxes[$key].Scenes.Add($r.Scene)
        }
        & $addUse $boxes[$key] $r.Types $r.Name
    }
    # Boxes of Godot's default theme or of code are reported once per scene, class, row and problem, whichever styles.
    $merged = [ordered]@{}
    $boxesJudged = $false
    foreach ($key in $boxes.Keys) {
        $box = $boxes[$key]
        $uses = if ($box.Uses.Count) { @($box.Uses) } else { @([pscustomobject]@{ Types = @(); Name = ''; Label = '' }) }
        $byRow = [ordered]@{}
        foreach ($use in $uses) {
            $row = Select-ArtShapeRow $read.Rows $use
            if ($null -eq $row) { continue }
            $boxesJudged = $true
            if (-not $byRow.Contains("$($row.Line)")) { $byRow["$($row.Line)"] = [pscustomobject]@{ Row = $row; Labels = [System.Collections.Generic.List[string]]::new() } }
            if ($use.Label) { $byRow["$($row.Line)"].Labels.Add($use.Label) }
        }
        foreach ($entry in $byRow.Values) {
            $wrong = @(Get-ArtShapeViolations $box.Values $entry.Row)
            if ($wrong.Count -eq 0) { continue }
            $rule = "the Shapes row $($entry.Row.Target) allows $($entry.Row.Allows) ($StyleName line $($entry.Row.Line))"
            if ($box.Source -eq 'file') {
                $labels = @($entry.Labels) -join ', '
                $found.Add([pscustomobject]@{ Rule = 'shape'; File = $box.File; Line = $box.Line; Message = "$($box.Values.Kind) $(if ($labels) { "used as $labels" } else { 'used by no scene or Theme found' }): $($wrong -join ', '); $rule" })
                continue
            }
            $mergeKey = "$($box.Source)|$($box.File)|$($box.Line)|$(@($entry.Labels | ForEach-Object { $_ -replace '/.*$', '' } | Sort-Object -Unique) -join ',')|$($entry.Row.Line)|$($wrong -join ', ')"
            if (-not $merged.Contains($mergeKey)) {
                $merged[$mergeKey] = [pscustomobject]@{ Box = $box; Wrong = $wrong; Rule = $rule; Labels = [System.Collections.Generic.List[string]]::new()
                    Scenes = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal) }
            }
            foreach ($l in $entry.Labels) { if (-not $merged[$mergeKey].Labels.Contains($l)) { $merged[$mergeKey].Labels.Add($l) } }
            $merged[$mergeKey].Scenes.UnionWith($box.Scenes)
        }
    }
    if (-not $boxesJudged) { Add-ArtSkip 'shape' 'no StyleBox of the game was measured that a Shapes row covers' }
    foreach ($m in $merged.Values) {
        # Button/hover, pressed, disabled: the styles of one class after its name.
        $parts = [ordered]@{}
        foreach ($l in $m.Labels) {
            $type = $l -replace '/.*$', ''
            if (-not $parts.Contains($type)) { $parts[$type] = [System.Collections.Generic.List[string]]::new() }
            $parts[$type].Add(($l -replace '^[^/]*/', ''))
        }
        $labels = @(foreach ($type in $parts.Keys) { "$type/$($parts[$type] -join ', ')" }) -join '; '
        $one = $m.Labels.Count -eq 1
        $message = if ($m.Box.Source -eq 'default') {
            "$labels $(if ($one) { 'comes' } else { 'come' }) from Godot's default theme, as no Theme sets $(if ($one) { 'it' } else { 'them' }): $($m.Wrong -join ', '); $($m.Rule). Set $(if ($one) { 'it' } else { 'them' }) in the project Theme (gui/theme/custom)$(if ($m.Scenes.Count -gt 1) { "; also in $($m.Scenes.Count - 1) other scene(s)" })"
        } else { "$labels $(if ($one) { 'is a StyleBox' } else { 'are StyleBoxes' }) made in code: $($m.Wrong -join ', '); $($m.Rule)" }
        $found.Add([pscustomobject]@{ Rule = 'shape'; File = $m.Box.File; Line = $m.Box.Line; Message = $message })
    }
    return @($found)
}

# An AtlasTexture section as its sheet (Image), region (x,y,w,h in whole pixels, or '' for the whole sheet) and Key
# ("path#x,y,w,h"); $null without an atlas from a file.
function Get-ArtAtlasKey($File, $Section) {
    if (-not $Section.Props.Contains('atlas') -or $Section.Props['atlas'].Value -notmatch '^ExtResource\("(?<id>[^"]+)"\)$' -or -not $File.Ids.ContainsKey($Matches.id)) { return $null }
    $image = $File.Ids[$Matches.id]
    $region = ''
    if ($Section.Props.Contains('region') -and $Section.Props['region'].Value -match '^Rect2\((?<r>[^)]*)\)$') {
        $parts = @($Matches.r.Split(',') | ForEach-Object { [int][math]::Round([double]::Parse($_.Trim(), [cultureinfo]::InvariantCulture)) })
        if ($parts.Count -eq 4 -and ($parts[2] -gt 0 -or $parts[3] -gt 0)) { $region = $parts -join ',' }
    }
    return [pscustomobject]@{ Image = $image; Region = $region; Key = $(if ($region) { "$image#$region" } else { $image }) }
}

function Format-ArtIconKey([string]$Key) {
    $at = $Key.IndexOf('#')
    if ($at -lt 0) { return "res://$Key" }
    return "res://$($Key.Substring(0, $at)) [$($Key.Substring($at + 1) -replace ',', ', ')]"
}

# The icon check: the Icons table (Meaning | Icon | Use) gives each meaning its icons (files, AtlasTexture .tres files, or a
# sheet with a region: res://ui/icons.png [16, 0, 16, 16]); every icon of a class with "icons": true that a scene, Theme or
# script uses must be in it, once.
function Get-ArtIconFindings([string]$ProjectDir, $Config, $Files, [string]$StyleGuide, [string]$StyleName, $Notes) {
    $found = [System.Collections.Generic.List[object]]::new()
    if (-not $StyleGuide) { $Notes.Add('No icon check: there is no docs/STYLE.md'); Add-ArtSkip 'icons' 'there is no docs/STYLE.md'; return @() }
    $rows = Read-StyleTable $StyleGuide 'Icons'
    $iconColumn = if ($rows.Count) { foreach ($n in 'Icon', 'Icons', 'File', 'Files') { if ($rows[0].Contains($n)) { $n; break } } } else { $null }
    if ($rows.Count -eq 0 -or -not $rows[0].Contains('Meaning') -or -not $iconColumn) {
        $Notes.Add('No icon check: docs/STYLE.md has no Icons rows (Meaning | Icon | Use)')
        Add-ArtSkip 'icons' 'docs/STYLE.md has no Icons rows (Meaning | Icon | Use)'
        return @()
    }
    $byPath = @{}
    foreach ($file in $Files) { $byPath[$file.Path] = $file }
    # A path's keys: itself and, for an AtlasTexture .tres, its sheet and region.
    $keysOf = {
        param([string]$Path)
        $keys = @($Path)
        if ($byPath.ContainsKey($Path) -and $byPath[$Path].Atlases.ContainsKey('.')) {
            $atlas = Get-ArtAtlasKey $byPath[$Path] $byPath[$Path].Atlases['.']
            if ($atlas) { $keys += $atlas.Key }
        }
        , $keys
    }
    $checkRegion = {
        param([string]$Image, [string]$Region, [int]$Line, [string]$What)
        $full = Join-Path $ProjectDir $Image
        if (-not $Region -or -not (Test-Path -LiteralPath $full)) { return }
        $size = Get-PngSize $full
        if ($null -eq $size) { return }
        $r = @($Region.Split(',') | ForEach-Object { [int]$_ })
        if ($r[0] -lt 0 -or $r[1] -lt 0 -or $r[0] + $r[2] -gt $size.Width -or $r[1] + $r[3] -gt $size.Height) {
            $found.Add([pscustomobject]@{ Rule = 'icons'; File = $StyleName; Line = $Line; Message = "$What [$($Region -replace ',', ', ')] lies outside res://$Image ($($size.Width)x$($size.Height))" })
        }
    }
    $listed = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $keyRows = @{}
    $meaningRows = [ordered]@{}
    foreach ($row in $rows) {
        $meaning = ("$($row['Meaning'])" -replace '`', '').Trim()
        $entries = @([regex]::Matches("$($row[$iconColumn])", 'res://[^\s,|`\[\]]+(\s*\[\s*(?<x>\d+)\s*,\s*(?<y>\d+)\s*,\s*(?<w>\d+)\s*,\s*(?<h>\d+)\s*\])?'))
        if (-not $meaning -or $entries.Count -eq 0) { continue }
        $low = $meaning.ToLowerInvariant()
        if (-not $meaningRows.Contains($low)) { $meaningRows[$low] = [System.Collections.Generic.List[object]]::new() }
        $meaningRows[$low].Add($row)
        $rowKeys = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($e in $entries) {
            $path = ConvertTo-ArtPath ($e.Value -replace '\s*\[.*$', '')
            if (-not (Test-Path -LiteralPath (Join-Path $ProjectDir $path))) {
                $found.Add([pscustomobject]@{ Rule = 'icons'; File = $StyleName; Line = $row.line; Message = "the Icons table names res://$path for '$meaning', which does not exist" })
            }
            if ($e.Groups['x'].Success) {
                $region = "$($e.Groups['x'].Value),$($e.Groups['y'].Value),$($e.Groups['w'].Value),$($e.Groups['h'].Value)"
                [void]$rowKeys.Add("$path#$region")
                & $checkRegion $path $region $row.line "the region of '$meaning'"
            } else {
                foreach ($k in (& $keysOf $path)) { [void]$rowKeys.Add($k) }
                if ($byPath.ContainsKey($path) -and $byPath[$path].Atlases.ContainsKey('.')) {
                    $atlas = Get-ArtAtlasKey $byPath[$path] $byPath[$path].Atlases['.']
                    if ($atlas) { & $checkRegion $atlas.Image $atlas.Region $row.line "the region of res://$path ('$meaning')" }
                }
            }
        }
        foreach ($k in $rowKeys) {
            [void]$listed.Add($k)
            if (-not $keyRows.ContainsKey($k)) { $keyRows[$k] = [System.Collections.Generic.List[object]]::new() }
            $keyRows[$k].Add([pscustomobject]@{ Meaning = $meaning; Line = $row.line })
        }
    }
    $pairs = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($k in @($keyRows.Keys | Sort-Object)) {
        $seen = @($keyRows[$k])
        for ($i = 1; $i -lt $seen.Count; $i++) {
            $first = $seen[0]
            if ($seen[$i].Meaning -eq $first.Meaning -or -not $pairs.Add("$($first.Line)-$($seen[$i].Line)")) { continue }
            $found.Add([pscustomobject]@{ Rule = 'icons'; File = $StyleName; Line = $seen[$i].Line; Message = "$(Format-ArtIconKey $k) is the icon of both '$($first.Meaning)' (line $($first.Line)) and '$($seen[$i].Meaning)': one icon, one meaning" })
        }
    }
    foreach ($low in $meaningRows.Keys) {
        $same = @($meaningRows[$low])
        for ($i = 1; $i -lt $same.Count; $i++) {
            $found.Add([pscustomobject]@{ Rule = 'icons'; File = $StyleName; Line = $same[$i].line; Message = "'$("$($same[$i]['Meaning'])".Trim())' already has a row (line $($same[0].line)): put one meaning's icons (sizes, states) in one row, so it is one meaning with variants" })
        }
    }
    $classes = @($Config.classes.Keys | Where-Object { $Config.classes[$_].Contains('icons') -and $Config.classes[$_]['icons'] -eq $true })
    if ($classes.Count -eq 0) {
        $Notes.Add('No unlisted-icon check: no art.json class has "icons": true, so the check does not know which images are icons')
        return @($found)
    }
    $classOf = {
        param([string]$Path)
        foreach ($c in $classes) { if (Test-ArtPathMatch $Path @($Config.classes[$c].glob)) { return $c } }
        return $null
    }
    foreach ($file in $Files) {
        foreach ($use in $file.IconUses) {
            $keys = @(); $image = $null
            if ($use.Ref.StartsWith('ext:')) {
                $path = $use.Ref.Substring(4)
                $keys = & $keysOf $path
                $image = $path
                if ($keys.Count -gt 1) { $image = ($keys[1] -replace '#.*$', '') }
                $class = (& $classOf $path) ?? (& $classOf $image)
            } elseif ($file.Atlases.ContainsKey($use.Ref.Substring(4))) {
                $atlas = Get-ArtAtlasKey $file $file.Atlases[$use.Ref.Substring(4)]
                if (-not $atlas) { continue }
                $keys = @($atlas.Key)
                $class = & $classOf $atlas.Image
            } else { continue }
            if (-not $class -or @($keys | Where-Object { $listed.Contains($_) }).Count) { continue }
            $who = if ($use.Node) { "$($use.Node) $($use.Property)" } else { "the Theme's $($use.Property)" }
            $found.Add([pscustomobject]@{ Rule = 'icons'; File = $file.Path; Line = $use.Line; Message = "$who draws $(Format-ArtIconKey $keys[-1]), an icon (class $class) the Icons table does not list" })
        }
    }
    # Icons set from code are found by their path literals, as the colour check finds Color(...).
    foreach ($filter in '*.gd', '*.cs') {
        foreach ($source in @(Find-ProjectFiles -Root $ProjectDir -Filter $filter)) {
            $path = [System.IO.Path]::GetRelativePath($ProjectDir, $source.FullName) -replace '\\', '/'
            if ($path -match $script:ArtScanExclude) { continue }
            $number = 0
            foreach ($line in [System.IO.File]::ReadLines($source.FullName)) {
                $number++
                # A file's path, in double or single quotes; a folder ("res://ui/icons/", joined to a name later) or a
                # format string ("res://ui/icons/%s.png", $"res://ui/icons/{name}.png") is not one.
                foreach ($m in [regex]::Matches($line, '(?<q>["''])res://(?<p>[^"''%{}$]+\.\w+)\k<q>')) {
                    $target = ConvertTo-ArtPath $m.Groups['p'].Value
                    $class = & $classOf $target
                    if (-not $class) { continue }
                    $keys = & $keysOf $target
                    if (@($keys | Where-Object { $listed.Contains($_) }).Count) { continue }
                    $found.Add([pscustomobject]@{ Rule = 'icons'; File = $path; Line = $number; Message = "loads res://$target, an icon (class $class) the Icons table does not list" })
                }
            }
        }
    }
    return @($found)
}

# Runner: one JUnit case per rule (failed only after the art lock, for a rule that found something), findings.json and
# art-inventory.json.
function Invoke-ArtRunner($Info, [string]$ResultsDir) {
    $read = Read-ArtConfig $Info.ProjectDir
    if ($read.Problems.Count) { Stop-GodotCi "$($read.Problems -join '; ') (docs/art-checks.md section 3)" 'invalid-arguments' }
    $config = $read.Config
    $strictness = Get-ArtStrictness $Info $config
    $result = Get-ArtFindings $Info $config $ResultsDir
    $severity = if ($strictness.Strict) { 'error' } else { 'warning' }
    $findings = @($result.Findings)
    $cases = @(foreach ($rule in $script:ArtRules.Keys) {
        $hits = @($findings | Where-Object Rule -eq $rule)
        # A rule that did not run is skipped with why, not passed; one that Godot stopped in the middle of fails, strict or not (#480).
        $stopped = if ($result.Stops.Contains($rule)) { "$($result.Stops[$rule])`n" } else { '' }
        $failure = $stopped + $(if ($strictness.Strict -and $hits.Count) { (@($hits | ForEach-Object { "$($_.File)$(if ($_.Line) { ":$($_.Line)" }) $($_.Message)" }) -join "`n") } else { '' })
        @{ Name = $rule; Failure = $failure.Trim(); Skipped = $(if ($hits.Count -eq 0 -and $result.Skips.Contains($rule)) { $result.Skips[$rule] } else { '' }) }
    })
    Write-JUnitCases (Join-Path $ResultsDir 'art.junit.xml') 'art' $cases
    ConvertTo-Json -InputObject @($findings | ForEach-Object { [ordered]@{ rule = $_.Rule; severity = $severity; file = $_.File; line = $_.Line; message = $_.Message } }) -Depth 4 |
        Set-Content -LiteralPath (Join-Path $ResultsDir 'findings.json') -Encoding utf8
    ConvertTo-Json -InputObject @($result.Inventory) -Depth 4 | Set-Content -LiteralPath (Join-Path $ResultsDir 'art-inventory.json') -Encoding utf8
    Write-CiLog "art: $($findings.Count) finding(s), $(if ($strictness.Strict) { 'failures' } else { 'warnings' }): $($strictness.Source); $(@($result.Inventory).Count) colour(s) in the inventory (art-inventory.json)"
    if ($result.Textures) {
        ConvertTo-Json -InputObject $result.Textures -Depth 6 | Set-Content -LiteralPath (Join-Path $ResultsDir 'art-textures.json') -Encoding utf8
        Write-CiLog "art: $(@($result.Textures.textures).Count) texture(s) and $(@($result.Textures.materials).Count) material(s) in art-textures.json"
    }
    $notes = @($result.Notes) + @($strictness.Note | Where-Object { $_ })
    ConvertTo-Json -InputObject $notes -Depth 2 | Set-Content -LiteralPath (Join-Path $ResultsDir 'art-notes.json') -Encoding utf8
    ConvertTo-Json -InputObject $result.Unread -Depth 3 | Set-Content -LiteralPath (Join-Path $ResultsDir 'art-unread.json') -Encoding utf8
    foreach ($note in $notes) { Write-CiLog "art: $note" }
    foreach ($f in $findings | Select-Object -First 20) {
        Write-CiLog "art $severity [$($f.Rule)] $($f.File)$(if ($f.Line) { ":$($f.Line)" }) $($f.Message)"
    }
    return 0
}
