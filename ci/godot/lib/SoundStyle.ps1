# The game's own sound rules (#357, docs/sound-checks.md), read by `audio`: what a person decides lives in docs/STYLE.md,
# where to look and how strictly in sound.json next to project.godot.
#   STYLE.md  "## Sound": "- Pillars: ..." and "- Is never: ..." lines (reported, not checked)
#             "## Sound levels" table: Kind | Level | Short | Tolerance | Over
#               Level: the house level in LUFS of the kind's files of 1 s or more; Short: in dBFS of the loudest 50 ms, for
#               shorter files; Tolerance: dB either way (default 3); Over: the kinds it sits over in the mix and by how
#               much, "music 6, ambience 6" (replaces the kit's default order)
#             "## Sound families" table: Family | Files | Golden | Takes | Pitch | Volume
#               Files: globs, comma-separated; Golden: the finished, mastered take the others are held to; Takes: at least
#               this many files; Pitch, Volume: the most a randomizer of the family may vary them (x, dB)
#             "## Music cues" table: Cue | BPM | Beats | Bar | Key
#               the cue's file and the tempo its import must carry (Key is reported, not checked)
#   sound.json { "categories": { "<glob>": "<kind>" }, "kinds": { "<kind>": { "sampleRate": n, "channels": n,
#               "maxSeconds": n } }, "familySpreadDb": 1.5, "checks": { "<rule>": false }, "exceptions": { "<rule>": [globs] },
#               "strict": false }
# Every audio warning has a rule; "checks" turns one off, "exceptions" lets files keep one. Warnings become failures
# ('audio-style') once plan.json's beta.audiolock gate is done, or, without a plan, with "strict": true; so do the cells
# and keys that cannot be read (each turns its check off). repeat-no-randomizer, loop-not-marked, mix-menu,
# mix-scene and mix-short stay warnings.

$script:SoundConfigKeys = 'categories', 'kinds', 'familySpreadDb', 'checks', 'exceptions', 'strict'
$script:SoundKinds = 'music', 'voice', 'ambience', 'ui', 'sfx'
# Every rule an audio warning can carry, for sound.json's checks and exceptions.
$script:SoundRules = 'true-peak', 'late-onset', 'loudness-spread', 'dc-offset', 'cut-end', 'loop-seam', 'phone-speakers', 'mono-fold',
    'baked-reverb', 'noise-floor', 'tone', 'take-level', 'import-normalize', 'positional-stereo', 'loop-not-marked', 'interactive-timing',
    'randomizer-few', 'randomizer-spread', 'repeat-no-randomizer', 'mix-order', 'mix-menu', 'mix-scene', 'mix-short', 'bus-not-zero', 'bus-send', 'format', 'house-level', 'family-takes',
    'family-spread', 'family-golden', 'music-cue'
# Findings the kit cannot be sure of, since a game may do in code what the static scan cannot see (pick takes itself,
# restart a track), or be all UI, or move on or end by design: they stay warnings after the audio lock.
$script:SoundAdvisoryRules = 'repeat-no-randomizer', 'loop-not-marked', 'mix-menu', 'mix-scene', 'mix-short'

# sound.json, checked. Returns @{ Config; Problems }.
function Read-SoundConfig([string]$ProjectDir) {
    $config = [ordered]@{ present = $false; categories = [ordered]@{}; kinds = [ordered]@{}; familySpreadDb = 1.5; checks = [ordered]@{}; exceptions = [ordered]@{}; strict = $false }
    $problems = [System.Collections.Generic.List[string]]::new()
    $path = Join-Path $ProjectDir 'sound.json'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return @{ Config = $config; Problems = @() } }
    $config.present = $true
    try { $json = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json -AsHashtable -Depth 20 }
    catch { return @{ Config = $config; Problems = @("sound.json is not valid JSON: $($_.Exception.Message)") } }
    if ($json -isnot [System.Collections.IDictionary]) { return @{ Config = $config; Problems = @('sound.json is a JSON object') } }
    foreach ($key in $json.Keys) { if ($key -notin $script:SoundConfigKeys) { $problems.Add("sound.json: unknown key ""$key"" (known: $($script:SoundConfigKeys -join ', '))") } }
    foreach ($name in 'categories', 'kinds', 'checks', 'exceptions') {
        if ($json.Contains($name) -and $json[$name] -isnot [System.Collections.IDictionary]) { $problems.Add("sound.json: ""$name"" is an object") }
    }
    if ($json['categories'] -is [System.Collections.IDictionary]) {
        foreach ($glob in $json['categories'].Keys) {
            $kind = "$($json['categories'][$glob])"
            if ($kind -in $script:SoundKinds) { $config.categories[($glob -replace '^res://', '')] = $kind }
            else { $problems.Add("sound.json: categories.$glob is one of $($script:SoundKinds -join ', '), not ""$kind""") }
        }
    }
    if ($json['kinds'] -is [System.Collections.IDictionary]) {
        foreach ($kind in $json['kinds'].Keys) {
            if ($kind -notin $script:SoundKinds) { $problems.Add("sound.json: kinds.$kind is not a kind ($($script:SoundKinds -join ', '))"); continue }
            $limits = $json['kinds'][$kind]
            if ($limits -isnot [System.Collections.IDictionary]) { $problems.Add("sound.json: kinds.$kind is an object"); continue }
            $rule = [ordered]@{}
            foreach ($field in $limits.Keys) {
                if ($field -notin 'sampleRate', 'channels', 'maxSeconds') { $problems.Add("sound.json: kinds.$kind.$field is not a limit (sampleRate, channels, maxSeconds)"); continue }
                $value = $limits[$field]
                if ($value -isnot [int] -and $value -isnot [long] -and $value -isnot [double] -or $value -le 0) { $problems.Add("sound.json: kinds.$kind.$field is a positive number"); continue }
                $rule[$field] = [double]$value
            }
            $config.kinds[$kind] = $rule
        }
    }
    if ($json.Contains('familySpreadDb')) {
        $value = $json['familySpreadDb']
        if (($value -is [int] -or $value -is [long] -or $value -is [double]) -and $value -gt 0) { $config.familySpreadDb = [double]$value }
        else { $problems.Add('sound.json: "familySpreadDb" is a positive number of dB') }
    }
    if ($json['checks'] -is [System.Collections.IDictionary]) {
        foreach ($rule in $json['checks'].Keys) {
            if ($rule -notin $script:SoundRules) { $problems.Add("sound.json: checks.$rule is not a rule audio reports (docs/sound-checks.md)"); continue }
            if ($json['checks'][$rule] -is [bool]) { $config.checks[$rule] = $json['checks'][$rule] } else { $problems.Add("sound.json: checks.$rule is true or false") }
        }
    }
    if ($json['exceptions'] -is [System.Collections.IDictionary]) {
        foreach ($rule in $json['exceptions'].Keys) {
            if ($rule -notin $script:SoundRules) { $problems.Add("sound.json: exceptions.$rule is not a rule audio reports (docs/sound-checks.md)"); continue }
            $globs = @($json['exceptions'][$rule])
            if (@($globs | Where-Object { $_ -isnot [string] }).Count) { $problems.Add("sound.json: exceptions.$rule is a list of globs"); continue }
            $config.exceptions[$rule] = @($globs | ForEach-Object { $_ -replace '^res://', '' })
        }
    }
    if ($json.Contains('strict')) {
        if ($json['strict'] -is [bool]) { $config.strict = $json['strict'] } else { $problems.Add('sound.json: "strict" is true or false') }
    }
    return @{ Config = $config; Problems = @($problems) }
}

# Whether a project path (without res://) matches one of the globs (* within a folder, ** across folders).
function Test-SoundGlob([string]$File, [string[]]$Globs) {
    $relative = $File -replace '^res://', ''
    foreach ($glob in $Globs) { if ($relative -match (ConvertTo-AssetPathRegex $glob)) { return $true } }
    return $false
}

# A number from a STYLE.md cell, or $null for an empty one; $Problems gets a line for anything else.
function ConvertFrom-StyleNumber([string]$Text, [string]$Where, $Problems) {
    $text = $Text.Trim() -replace '^x', '' -replace '\s*(dB|dBFS|LUFS|LU|bpm)$', ''
    if (-not $text) { return $null }
    $value = 0.0
    if ([double]::TryParse($text, [System.Globalization.NumberStyles]::Float, [cultureinfo]::InvariantCulture, [ref]$value)) { return $value }
    $Problems.Add("$($Where): ""$Text"" is not a number")
    return $null
}

# STYLE.md's sound sections. Returns @{ Source; Pillars; Never; Levels; Families; Cues; Problems }.
function Read-SoundStyle([string]$StylePath) {
    $problems = [System.Collections.Generic.List[string]]::new()
    $style = @{ Source = $StylePath; Pillars = @(); Never = @(); Levels = @(); Families = @(); Cues = @(); Problems = $problems }
    if (-not $StylePath -or -not (Test-Path -LiteralPath $StylePath -PathType Leaf)) { return $style }
    $inSound = $false
    foreach ($line in @(Get-Content -LiteralPath $StylePath)) {
        if ($line -match '^#{1,2}\s+(?<h>.+?)\s*$') { $inSound = $Matches['h'] -eq 'Sound'; continue }
        if (-not $inSound) { continue }
        # The template's placeholders (<three or four words ...>) are not pillars.
        if ($line -match '^\s*-\s*(Pillars|Is never):\s*<') { continue }
        if ($line -match '^\s*-\s*Pillars:\s*(?<v>.+)$') { $style.Pillars = @($Matches['v'] -split '[,;]' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
        elseif ($line -match '^\s*-\s*Is never:\s*(?<v>.+)$') { $style.Never = @($Matches['v'] -split '[,;]' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
    }
    $cell = { param($Row, [string]$Name) if ($Row.Contains($Name)) { "$($Row[$Name])".Trim() } else { '' } }
    # Read-StyleTable hands its list back whole (, $rows): assigned, it is the list of rows.
    $levelRows = Read-StyleTable $StylePath 'Sound levels'
    $familyRows = Read-StyleTable $StylePath 'Sound families'
    $cueRows = Read-StyleTable $StylePath 'Music cues'
    $style.Levels = @(foreach ($row in $levelRows) {
        $where = "STYLE.md line $($row.line)"
        $kind = (& $cell $row 'Kind').ToLowerInvariant()
        if ($kind -notin $script:SoundKinds) { $problems.Add("$($where): Kind ""$kind"" is one of $($script:SoundKinds -join ', ')"); continue }
        $over = @(foreach ($part in ((& $cell $row 'Over') -split ',') | Where-Object { $_.Trim() }) {
            if ($part.Trim() -match '^(?<kind>[A-Za-z]+)\s+(?<db>-?\d+(\.\d+)?)\s*(dB)?$' -and $Matches['kind'].ToLowerInvariant() -in $script:SoundKinds) {
                @{ Louder = $kind; Quieter = $Matches['kind'].ToLowerInvariant(); MinDb = [double]::Parse($Matches['db'], [cultureinfo]::InvariantCulture) }
            } else { $problems.Add("$($where): Over ""$($part.Trim())"" is a kind and dB, as ""music 6""") }
        })
        $tolerance = ConvertFrom-StyleNumber (& $cell $row 'Tolerance') $where $problems
        [ordered]@{ kind = $kind; line = $row.line; level = ConvertFrom-StyleNumber (& $cell $row 'Level') $where $problems
            short = ConvertFrom-StyleNumber (& $cell $row 'Short') $where $problems; tolerance = $(if ($null -ne $tolerance) { $tolerance } else { 3.0 }); over = $over }
    })
    $style.Families = @(foreach ($row in $familyRows) {
        $where = "STYLE.md line $($row.line)"
        $name = & $cell $row 'Family'
        $globs = @((& $cell $row 'Files') -split ',' | ForEach-Object { $_.Trim().Trim('`') -replace '^res://', '' } | Where-Object { $_ })
        if (-not $name -or -not $globs.Count) { $problems.Add("$($where): a family needs a name and Files (globs)"); continue }
        $takes = ConvertFrom-StyleNumber (& $cell $row 'Takes') $where $problems
        [ordered]@{ name = $name; line = $row.line; files = $globs; golden = ((& $cell $row 'Golden').Trim('`') -replace '^res://', '')
            takes = $(if ($null -ne $takes) { [int]$takes }); pitch = ConvertFrom-StyleNumber (& $cell $row 'Pitch') $where $problems
            volume = ConvertFrom-StyleNumber (& $cell $row 'Volume') $where $problems }
    })
    $style.Cues = @(foreach ($row in $cueRows) {
        $where = "STYLE.md line $($row.line)"
        $cue = (& $cell $row 'Cue').Trim('`') -replace '^res://', ''
        if (-not $cue) { $problems.Add("$($where): a cue needs its file"); continue }
        $bpm = ConvertFrom-StyleNumber (& $cell $row 'BPM') $where $problems
        $beats = ConvertFrom-StyleNumber (& $cell $row 'Beats') $where $problems
        $bar = ConvertFrom-StyleNumber (& $cell $row 'Bar') $where $problems
        [ordered]@{ file = $cue; line = $row.line; bpm = $bpm; beats = $(if ($null -ne $beats) { [int]$beats }); bar = $(if ($null -ne $bar) { [int]$bar }); key = & $cell $row 'Key' }
    })
    return $style
}

# The family a file belongs to (the first whose globs match), or $null.
function Get-SoundFamily([string]$File, $Families) {
    foreach ($family in $Families) { if (Test-SoundGlob $File $family.files) { return $family } }
    return $null
}

# A file's level for comparisons: integrated loudness for files of 1 s or more, else the loudest 50 ms.
function Get-SoundLevel($Asset, [bool]$Short) {
    if (-not $Short -and $null -ne $Asset.integratedLufs -and $null -ne $Asset.seconds -and $Asset.seconds -ge 1) { return [double]$Asset.integratedLufs }
    if ($null -ne $Asset.shortLevelDb) { return [double]$Asset.shortLevelDb }
    return $null
}

# The style checks on audio's files. Returns a list of warnings (file, rule, message).
function Test-SoundStyle([string]$ProjectDir, $Assets, $Style, $Config) {
    $warnings = [System.Collections.Generic.List[object]]::new()
    $add = { param([string]$Rule, [string]$File, [string]$Message) $warnings.Add([ordered]@{ file = $File; rule = $Rule; message = $Message }) }
    $judged = @($Assets | Where-Object { -not $_.placeholder })
    # Formats per kind (sound.json "kinds").
    foreach ($asset in $judged) {
        if (-not $Config.kinds.Contains($asset.category)) { continue }
        $limits = $Config.kinds[$asset.category]
        if ($limits.Contains('sampleRate') -and $null -ne $asset.sampleRate -and $asset.sampleRate -ne $limits.sampleRate) { & $add 'format' $asset.file "is $($asset.sampleRate) Hz; $($asset.category) files are $($limits.sampleRate) Hz (sound.json)" }
        if ($limits.Contains('channels') -and $null -ne $asset.channels -and $asset.channels -ne $limits.channels) { & $add 'format' $asset.file "has $($asset.channels) channel(s); $($asset.category) files have $($limits.channels) (sound.json)" }
        if ($limits.Contains('maxSeconds') -and $null -ne $asset.seconds -and $asset.seconds -gt $limits.maxSeconds) { & $add 'format' $asset.file "lasts $($asset.seconds) s; $($asset.category) files last at most $($limits.maxSeconds) s (sound.json)" }
    }
    # House levels per kind (STYLE.md "Sound levels").
    foreach ($level in $Style.Levels) {
        foreach ($asset in @($judged | Where-Object { $_.category -eq $level.kind })) {
            $long = $null -ne $asset.seconds -and $asset.seconds -ge 1 -and $null -ne $asset.integratedLufs
            $target = if ($long) { $level.level } else { $level.short }
            $value = if ($long) { $asset.integratedLufs } else { $asset.shortLevelDb }
            if ($null -eq $target -or $null -eq $value) { continue }
            $offset = [math]::Round($value - $target, 1)
            if ([math]::Abs($offset) -gt $level.tolerance) {
                & $add 'house-level' $asset.file "is $value $(if ($long) { 'LUFS' } else { 'dBFS at its loudest 50 ms' }), $([math]::Abs($offset)) dB $(if ($offset -gt 0) { 'over' } else { 'under' }) the $($level.kind) house level of $target (STYLE.md line $($level.line), within $($level.tolerance))"
            }
        }
    }
    # Families (STYLE.md "Sound families"): takes, spread, the golden take.
    foreach ($family in $Style.Families) {
        $members = @($Assets | Where-Object { (Get-SoundFamily $_.file $Style.Families) -eq $family })
        $where = "the $($family.name) family (STYLE.md line $($family.line))"
        if ($null -ne $family.takes -and $members.Count -lt $family.takes) {
            & $add 'family-takes' "res://$(if ($family.golden) { $family.golden } else { $family.files[0] })" "$where has $($members.Count) take(s), fewer than its $($family.takes)"
        }
        $short = @($members | Where-Object { $null -eq $_.seconds -or $_.seconds -lt 1 }).Count -gt 0
        $judgedMembers = @($members | Where-Object { -not $_.placeholder })
        $levels = @($judgedMembers | ForEach-Object { Get-SoundLevel $_ $short } | Where-Object { $null -ne $_ })
        if ($levels.Count -ge 2) {
            $median = Get-Median $levels
            foreach ($asset in $judgedMembers) {
                $value = Get-SoundLevel $asset $short
                if ($null -ne $value -and [math]::Abs($value - $median) -gt $Config.familySpreadDb) {
                    $offset = [math]::Round($value - $median, 1)
                    & $add 'family-spread' $asset.file "is $([math]::Abs($offset)) dB $(if ($offset -gt 0) { 'louder' } else { 'quieter' }) than the median of $where (within $($Config.familySpreadDb) dB, sound.json familySpreadDb)"
                }
            }
        }
        if ($family.golden) {
            $golden = @($Assets | Where-Object { ($_.file -replace '^res://', '') -eq $family.golden })
            if (-not $golden.Count) { & $add 'family-golden' "res://$($family.golden)" "is the golden take of $where, but there is no such sound file"; continue }
            $g = $golden[0]
            foreach ($asset in @($judgedMembers | Where-Object { $_.file -ne $g.file })) {
                if ($null -ne $g.centroidHz -and $null -ne $asset.centroidHz -and $g.centroidHz -gt 0) {
                    $ratio = $asset.centroidHz / $g.centroidHz
                    if ($ratio -gt $script:AudioMaxCentroidRatio -or $ratio -lt 1 / $script:AudioMaxCentroidRatio) {
                        & $add 'family-golden' $asset.file "is $(if ($ratio -gt 1) { 'brighter' } else { 'duller' }) than the golden take $($g.file) of $where (spectral centroid $($asset.centroidHz) Hz against $($g.centroidHz) Hz)"
                    }
                }
                if ($null -ne $g.tailMs -and $null -ne $asset.tailMs -and $asset.tailMs -gt 2 * $g.tailMs -and $asset.tailMs - $g.tailMs -gt $script:AudioMinTailExcessMs) {
                    & $add 'family-golden' $asset.file "rings on for $($asset.tailMs) ms, against $($g.tailMs) ms for the golden take $($g.file) of $($where): reverb baked into the file?"
                }
                $mine = Get-SoundLevel $asset $short; $theirs = Get-SoundLevel $g $short
                if ($null -ne $mine -and $null -ne $theirs -and [math]::Abs($mine - $theirs) -gt $Config.familySpreadDb) {
                    $offset = [math]::Round($mine - $theirs, 1)
                    & $add 'family-golden' $asset.file "is $([math]::Abs($offset)) dB $(if ($offset -gt 0) { 'louder' } else { 'quieter' }) than the golden take $($g.file) of $where"
                }
            }
        }
    }
    # Music cues (STYLE.md "Music cues"): the tempo the import must carry.
    foreach ($cue in $Style.Cues) {
        $file = "res://$($cue.file)"
        if (-not @($Assets | Where-Object file -eq $file).Count) { & $add 'music-cue' $file "is a music cue in STYLE.md line $($cue.line), but there is no such sound file"; continue }
        $import = Read-SoundImport $ProjectDir $file
        if ($file -match '(?i)\.wav$') { & $add 'music-cue' $file "is a music cue with a tempo (STYLE.md line $($cue.line)), but a WAV carries none: use Ogg"; continue }
        $wrong = @(
            if ($null -ne $cue.bpm -and (-not $import -or [math]::Abs($import.bpm - $cue.bpm) -gt 0.01)) { "bpm $(if ($import) { $import.bpm } else { 'unset' }), not $($cue.bpm)" }
            if ($null -ne $cue.beats -and (-not $import -or $import.beatCount -ne $cue.beats)) { "beat_count $(if ($import) { $import.beatCount } else { 'unset' }), not $($cue.beats)" }
            if ($null -ne $cue.bar -and (-not $import -or $import.barBeats -ne $cue.bar)) { "bar_beats $(if ($import) { $import.barBeats } else { 'unset' }), not $($cue.bar)" })
        if ($wrong.Count) { & $add 'music-cue' $file "is imported with $($wrong -join ', ') (STYLE.md line $($cue.line)): set them in the Import dock" }
    }
    return @($warnings)
}

# Whether audio's warnings are failures now: the plan's beta.audiolock gate once done, sound.json's "strict" without a plan.
function Get-SoundStrictness($Info, $Config) {
    $planPath = Get-PlanPath $Info
    if (-not (Test-Path -LiteralPath $planPath)) {
        return [pscustomobject]@{ Strict = [bool]$Config.strict; Source = $(if ($Config.strict) { 'sound.json "strict"' } else { 'no plan, and sound.json is not strict' }) }
    }
    try { $plan = Get-Content -LiteralPath $planPath -Raw | ConvertFrom-Json -Depth 10 }
    catch { return [pscustomobject]@{ Strict = $false; Source = 'the plan could not be read' } }
    foreach ($phase in @($plan.PSObject.Properties['phases'] ? $plan.phases : @())) {
        foreach ($gate in @($phase.PSObject.Properties['gates'] ? $phase.gates : @())) {
            if ($gate.PSObject.Properties['id'] -and $gate.id -eq 'beta.audiolock') {
                $done = [bool]($gate.PSObject.Properties['done'] -and $gate.done -eq $true)
                return [pscustomobject]@{ Strict = $done; Source = $(if ($done) { 'the audio lock (beta.audiolock) is done' } else { 'the audio lock (beta.audiolock) is not done yet' }) }
            }
        }
    }
    return [pscustomobject]@{ Strict = $false; Source = 'the plan has no beta.audiolock gate' }
}
