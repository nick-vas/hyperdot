# `audio`: loudness of the game's sound files and, with -Mix, of the game's own mix (recorded with Godot's Movie Maker), measured
# with ffmpeg's EBU R128 meter. Helpers here are shared with doctor's bus check.

$script:AudioExtensions = @('*.wav', '*.ogg', '*.mp3')

# The sound categories a player expects their own volume for (Xbox Accessibility Guideline 105), matched against bus names
# and against folder and file names.
$script:AudioCategories = [ordered]@{
    music    = '(?i)music|bgm|soundtrack|(^|[\\/_-])ost([\\/_.-]|$)'
    voice    = '(?i)voice|dialog|speech|narrat|(^|[\\/_-])vo([\\/_.-]|$)|barks?([\\/_.-]|$)'
    ambience = '(?i)ambien|atmos|environment'
    ui       = '(?i)(^|[\\/_-])ui([\\/_.-]|$)|interface|menu'
    sfx      = '(?i)sfx|effect|(^|[\\/_-])fx([\\/_.-]|$)'
}

function Get-AudioFiles([string]$ProjectDir) {
    return @(foreach ($pattern in $script:AudioExtensions) { Find-ProjectFiles -Root $ProjectDir -Filter $pattern })
}

# A file's category from its path relative to the project; anything unnamed is a sound effect.
function Get-AudioCategory([string]$RelativePath) {
    foreach ($category in $script:AudioCategories.Keys) {
        if ($category -ne 'sfx' -and $RelativePath -match $script:AudioCategories[$category]) { return $category }
    }
    return 'sfx'
}

# Bus names from the project's bus layout (Master included), or $null when the project has none. Godot saves only the buses
# after Master, as bus/<n>/name = &"Music".
function Get-AudioBusNames([string]$ProjectDir, [string]$ProjectGodot) {
    $setting = [regex]::Match($ProjectGodot, '(?m)^buses/default_bus_layout="(?<path>[^"]*)"')
    $resPath = if ($setting.Success) { $setting.Groups['path'].Value } else { 'res://default_bus_layout.tres' }
    if (-not $resPath) { return $null }
    $file = Join-Path $ProjectDir ($resPath -replace '^res://', '')
    if (-not (Test-Path -LiteralPath $file)) { return $null }
    $names = @([regex]::Matches((Get-Content -LiteralPath $file -Raw), '(?m)^bus/\d+/name = &?"(?<name>[^"]*)"') | ForEach-Object { $_.Groups['name'].Value })
    return @('Master') + $names
}

# Which categories have no bus of their own.
function Get-MissingAudioBuses([string[]]$BusNames) {
    return @(foreach ($category in $script:AudioCategories.Keys) {
        if (-not @($BusNames | Where-Object { $_ -match $script:AudioCategories[$category] })) { $category }
    })
}

# Shared with clip: $Why says what the command needs ffmpeg for.
function Assert-Ffmpeg([string]$Why = 'audio measures loudness') {
    if (-not (Get-Command ffmpeg -CommandType Application -ErrorAction SilentlyContinue)) {
        $how = if ($IsWindows) { 'winget install Gyan.FFmpeg' } elseif ($IsMacOS) { 'brew install ffmpeg' } else { 'sudo apt-get install ffmpeg' }
        Stop-GodotCi "$Why with ffmpeg, which is not installed. Install it ($how) and run again" 'no-ffmpeg'
    }
}

function ConvertTo-AudioNumber([string]$Text) {
    $value = 0.0
    if ([double]::TryParse($Text, [System.Globalization.NumberStyles]::Float, [cultureinfo]::InvariantCulture, [ref]$value) -and
        -not [double]::IsInfinity($value)) { return [math]::Round($value, 2) }
    return $null
}

# Integrated loudness (LUFS), true peak (dBTP) and loudness range (LU) of one file, with ffmpeg's loudnorm filter (EBU R128,
# ITU-R BS.1770). Returns $null when ffmpeg cannot read the file. Silence and very short sounds give no integrated value.
function Measure-Loudness([string]$File) {
    $output = @(& ffmpeg -hide_banner -nostats -i $File -af 'loudnorm=print_format=json' -f null - 2>&1 | ForEach-Object { "$_" })
    if ($LASTEXITCODE -ne 0) { return $null }
    $text = $output -join "`n"
    $start = $text.LastIndexOf('{'); $end = $text.LastIndexOf('}')
    if ($start -lt 0 -or $end -le $start) { return $null }
    $data = $text.Substring($start, $end - $start + 1) | ConvertFrom-Json
    $duration = [regex]::Match($text, 'Duration: (?<h>\d+):(?<m>\d+):(?<s>[\d.]+)')
    $seconds = if ($duration.Success) {
        [math]::Round([int]$duration.Groups['h'].Value * 3600 + [int]$duration.Groups['m'].Value * 60 +
            [double]::Parse($duration.Groups['s'].Value, [cultureinfo]::InvariantCulture), 2)
    } else { $null }
    $integrated = ConvertTo-AudioNumber $data.input_i
    # The meter gates out everything under -70 LUFS: a silent file reads -70 or below.
    if ($null -ne $integrated -and $integrated -le -70) { $integrated = $null }
    return [ordered]@{
        seconds = $seconds
        integratedLufs = $integrated
        truePeakDbtp = ConvertTo-AudioNumber $data.input_tp
        rangeLu = ConvertTo-AudioNumber $data.input_lra
    }
}

# Sample rate (Hz), channels, bit depth (0 when the codec has none, as in Ogg Vorbis and MP3) and length (s) of a file's first
# audio stream, with ffprobe. Returns $null when ffprobe cannot read it.
function Get-AudioFormat([string]$File) {
    $output = @(& ffprobe -v error -select_streams a:0 -show_entries 'stream=sample_rate,channels,bits_per_sample,bits_per_raw_sample:format=duration' -of json $File 2>$null)
    if ($LASTEXITCODE -ne 0) { return $null }
    $data = ($output -join "`n") | ConvertFrom-Json -AsHashtable
    $streams = @($data['streams'])
    if ($streams.Count -eq 0 -or -not $streams[0]) { return $null }
    $stream = $streams[0]
    $bits = 0
    foreach ($name in 'bits_per_sample', 'bits_per_raw_sample') {
        $value = 0
        if ($stream.ContainsKey($name) -and [int]::TryParse("$($stream[$name])", [ref]$value) -and $value -gt $bits) { $bits = $value }
    }
    $seconds = if ($data['format'] -and $data['format'].ContainsKey('duration')) { ConvertTo-AudioNumber "$($data['format']['duration'])" } else { $null }
    return [ordered]@{ sampleRate = [int]$stream['sample_rate']; channels = [int]$stream['channels']; bits = $bits; seconds = $seconds }
}

# A number from ffmpeg's log, unrounded; $null for -inf, inf, nan or text.
function ConvertFrom-FfmpegNumber([string]$Text) {
    $value = 0.0
    if ([double]::TryParse($Text, [System.Globalization.NumberStyles]::Float, [cultureinfo]::InvariantCulture, [ref]$value) -and
        -not [double]::IsInfinity($value) -and -not [double]::IsNaN($value)) { return $value }
    return $null
}

# How the project imports a sound: 'none', 'wrap' (a loop that jumps from its end back to its start: WAV edit/loop_mode 2
# Forward or 4 Backward from sample 0, Ogg and MP3 loop=true from offset 0) or 'other' (ping-pong, or a loop that starts
# later: its seam is not the file's two ends). WAV loop mode 0 reads the WAV's own loop points, not known here: 'none'.
function Get-AudioLoop([string]$File) {
    $import = "$File.import"
    if (-not (Test-Path -LiteralPath $import -PathType Leaf)) { return 'none' }
    $text = Get-Content -LiteralPath $import -Raw
    $value = { param([string]$Key) if ($text -match "(?m)^$([regex]::Escape($Key))=(?<v>\S+)") { $Matches['v'] } else { '' } }
    $mode = & $value 'edit/loop_mode'
    if ($mode -in '2', '3', '4') { return $(if ($mode -ne '3' -and (& $value 'edit/loop_begin') -in '', '0') { 'wrap' } else { 'other' }) }
    if ((& $value 'loop') -eq 'true') { return $(if ((& $value 'loop_offset') -in '', '0', '0.0') { 'wrap' } else { 'other' }) }
    return 'none'
}

# Whether this ffmpeg has aspectralstats (ffmpeg 5.1 and later; Ubuntu 22.04 ships 4.4). Without it tone is not measured.
function Test-AudioSpectralStats {
    if ($null -eq $script:AudioHasSpectralStats) {
        $filters = @(& ffmpeg -hide_banner -filters 2>$null)
        $script:AudioHasSpectralStats = [bool]@($filters | Where-Object { $_ -match '\baspectralstats\b' }).Count
    }
    return $script:AudioHasSpectralStats
}
$script:AudioHasSpectralStats = $null

# Everything audio measures in one file, from one ffmpeg run (#354): the decoded sound is split between
#   - loudnorm: integrated loudness, true peak and loudness range (EBU R128), as Measure-Loudness;
#   - 10 ms RMS windows of a mono 48 kHz copy (astats, reset every window): onsetMs (the first window within 10 dB of the
#     loudest), shortLevelDb (the loudest 50 ms, five windows' power averaged: a level for sounds too short for the 400 ms
#     loudness blocks), tailMs (from the loudest window to the last one within 60 dB of it), endDb and startDb (the last
#     and first window against the loudest);
#   - astats over the whole file: dcOffset (a fraction of full scale), noiseFloorDb, rmsDb;
#   - aspectralstats on 2048-sample frames: centroidHz, flatness and rolloffHz, the medians over frames within 20 dB of the
#     loudest frame;
#   - a 300 Hz high-pass: phoneLossDb, how much quieter the sound is without what phone speakers cannot play;
#   - for stereo files, the channels summed to mono: monoLossDb, how much quieter it is folded to mono.
# $Format is Get-AudioFormat's result (channels decide the mono branch). Returns $null when ffmpeg cannot read the file.
function Measure-AudioFile([string]$File, $Format) {
    $mono = 'aformat=sample_rates=48000:channel_layouts=mono'
    $chains = [System.Collections.Generic.List[object]]::new()
    $chains.Add(@('loudnorm=print_format=json'))
    $chains.Add(@($mono, 'asetnsamples=n=480:p=0', 'astats=metadata=1:reset=1:measure_perchannel=none:measure_overall=RMS_level', 'ametadata=mode=print:key=lavfi.astats.Overall.RMS_level', 'anullsink'))
    $chains.Add(@('aformat=sample_fmts=dbl', 'astats=measure_perchannel=none', 'anullsink'))
    # Without aspectralstats the chain only counts frames, so the chain numbers below stay the same.
    $chains.Add($(if (Test-AudioSpectralStats) { @($mono, 'asetnsamples=n=2048:p=0', 'aspectralstats=measure=centroid+flatness+rolloff:win_size=2048:overlap=0', 'astats=metadata=1:reset=1:measure_perchannel=none:measure_overall=RMS_level', 'ametadata=mode=print', 'anullsink') } else { @('anullsink') }))
    $chains.Add(@('highpass=f=300:poles=2', 'aformat=sample_fmts=dbl', 'astats=measure_perchannel=none:measure_overall=RMS_level', 'anullsink'))
    $stereo = $Format -and $Format.channels -eq 2
    if ($stereo) { $chains.Add(@('pan=mono|c0=0.5*c0+0.5*c1', 'aformat=sample_fmts=dbl', 'astats=measure_perchannel=none:measure_overall=RMS_level', 'anullsink')) }
    # ffmpeg names each filter Parsed_<name>_<n>, n counting the filters in the order they are written: asplit is 0.
    $labels = @(for ($i = 0; $i -lt $chains.Count; $i++) { "[s$i]" })
    $graph = "[0:a]asplit=$($chains.Count)$($labels -join '');"
    $index = 1
    $names = @{}
    for ($i = 0; $i -lt $chains.Count; $i++) {
        $filters = @($chains[$i])
        for ($j = 0; $j -lt $filters.Count; $j++) {
            $name = ($filters[$j] -split '=', 2)[0]
            $names["$i/$name"] = "Parsed_$($name)_$($index + $j)"
        }
        $index += $filters.Count
        $graph += "$($labels[$i])$($filters -join ',')$(if ($i -eq 0) { '[out]' });"
    }
    $output = @(& ffmpeg -hide_banner -nostats -i $File -filter_complex $graph.TrimEnd(';') -map '[out]' -f null - 2>&1 | ForEach-Object { "$_" })
    if ($LASTEXITCODE -ne 0) { return $null }

    # Lines by filter: "[Parsed_astats_7 @ 0x55...] RMS level dB: -22.2". loudnorm prints its JSON after its own tag.
    $byFilter = @{}
    $loudnormAt = -1
    for ($n = 0; $n -lt $output.Count; $n++) {
        if ($output[$n] -match '^\[(?<filter>Parsed_\w+?_\d+) @ [^\]]+\] ?(?<text>.*)$') {
            $filter = $Matches['filter']
            if (-not $byFilter.ContainsKey($filter)) { $byFilter[$filter] = [System.Collections.Generic.List[string]]::new() }
            $byFilter[$filter].Add($Matches['text'])
            if ($filter -eq $names['0/loudnorm']) { $loudnormAt = $n }
        }
    }
    $lines = { param([string]$Key) if ($byFilter.ContainsKey($names[$Key])) { @($byFilter[$names[$Key]]) } else { @() } }
    $summary = {
        param([string]$Key, [string]$Field)
        foreach ($line in & $lines $Key) { if ($line -match "^$([regex]::Escape($Field)): (?<v>\S+)") { return ConvertFrom-FfmpegNumber $Matches['v'] } }
        return $null
    }

    $result = [ordered]@{ seconds = $null; integratedLufs = $null; truePeakDbtp = $null; rangeLu = $null }
    if ($loudnormAt -ge 0) {
        $text = ($output[$loudnormAt..($output.Count - 1)]) -join "`n"
        $open = $text.IndexOf('{'); $close = $text.IndexOf('}', [math]::Max($open, 0))
        if ($open -ge 0 -and $close -gt $open) {
            $data = $text.Substring($open, $close - $open + 1) | ConvertFrom-Json
            $integrated = ConvertTo-AudioNumber $data.input_i
            if ($null -ne $integrated -and $integrated -le -70) { $integrated = $null }
            $result.integratedLufs = $integrated
            $result.truePeakDbtp = ConvertTo-AudioNumber $data.input_tp
            $result.rangeLu = ConvertTo-AudioNumber $data.input_lra
        }
    }
    $duration = [regex]::Match(($output -join "`n"), 'Duration: (?<h>\d+):(?<m>\d+):(?<s>[\d.]+)')
    if ($duration.Success) {
        $result.seconds = [math]::Round([int]$duration.Groups['h'].Value * 3600 + [int]$duration.Groups['m'].Value * 60 +
            [double]::Parse($duration.Groups['s'].Value, [cultureinfo]::InvariantCulture), 2)
    }

    # The 10 ms windows, in order; a silent window prints -inf and counts as silence.
    $levels = [System.Collections.Generic.List[double]]::new()
    foreach ($line in & $lines '1/ametadata') {
        if ($line -match 'RMS_level=(?<db>\S+)') {
            $db = ConvertFrom-FfmpegNumber $Matches['db']
            $levels.Add($(if ($null -eq $db) { [double]::NegativeInfinity } else { $db }))
        }
    }
    $onset = $null; $short = $null; $tail = $null; $endDb = $null; $startDb = $null; $steadyFloor = $null
    $loudest = if ($levels.Count) { [System.Linq.Enumerable]::Max($levels) } else { [double]::NegativeInfinity }
    if (-not [double]::IsInfinity($loudest)) {
        $peakAt = $levels.IndexOf($loudest)
        for ($i = 0; $i -lt $levels.Count; $i++) { if ($levels[$i] -ge $loudest - 10) { $onset = $i * 10; break } }
        $width = [math]::Min(5, $levels.Count)
        $best = [double]::NegativeInfinity
        for ($i = 0; $i + $width -le $levels.Count; $i++) {
            $power = 0.0
            for ($k = $i; $k -lt $i + $width; $k++) { if (-not [double]::IsInfinity($levels[$k])) { $power += [math]::Pow(10, $levels[$k] / 10) } }
            if ($power -gt 0) { $best = [math]::Max($best, 10 * [math]::Log10($power / $width)) }
        }
        if (-not [double]::IsInfinity($best)) { $short = [math]::Round($best, 1) }
        $last = $peakAt
        for ($i = $levels.Count - 1; $i -gt $peakAt; $i--) { if ($levels[$i] -ge $loudest - 60) { $last = $i; break } }
        $tail = ($last - $peakAt) * 10
        # Digital silence at an edge reads -120 dB against the loudest window.
        $edge = { param([double]$Db) if ([double]::IsInfinity($Db)) { -120.0 } else { [math]::Round([math]::Max($Db - $loudest, -120), 1) } }
        $endDb = & $edge $levels[$levels.Count - 1]
        $startDb = & $edge $levels[0]
        # A steady floor: the quietest fifth of the windows that are not digital silence, when they hold within 6 dB of each
        # other at least 20 dB under the loudest. Hiss or room tone under a decaying sound sits there; a fade keeps falling
        # (its quietest windows spread out) and a sustained sound has no windows that far down.
        $sounding = @($levels | Where-Object { -not [double]::IsInfinity($_) } | Sort-Object)
        $take = [int][math]::Floor($sounding.Count / 5)
        if ($take -ge 3) {
            $quiet = @($sounding[0..($take - 1)])
            if ($quiet[$quiet.Count - 1] - $quiet[0] -le 6 -and $quiet[$quiet.Count - 1] -le $loudest - 20) {
                $power = 0.0; foreach ($q in $quiet) { $power += [math]::Pow(10, $q / 10) }
                $steadyFloor = [math]::Round(10 * [math]::Log10($power / $quiet.Count), 1)
            }
        }
    }

    # Tone over the frames that carry the sound.
    $frames = [System.Collections.Generic.List[object]]::new()
    $frame = $null
    foreach ($line in & $lines '3/ametadata') {
        if ($line -match '^frame:') { $frame = @{}; $frames.Add($frame); continue }
        if ($null -ne $frame -and $line -match '^lavfi\.(aspectralstats\.1\.(?<key>centroid|flatness|rolloff)|astats\.Overall\.(?<key>RMS_level))=(?<v>\S+)') {
            $frame[$Matches['key']] = ConvertFrom-FfmpegNumber $Matches['v']
        }
    }
    $loud = @($frames | Where-Object { $null -ne $_['RMS_level'] } | ForEach-Object { $_['RMS_level'] })
    $tone = [ordered]@{ centroidHz = $null; flatness = $null; rolloffHz = $null }
    if ($loud.Count) {
        $floor = ([System.Linq.Enumerable]::Max([double[]]$loud)) - 20
        $active = @($frames | Where-Object { $null -ne $_['RMS_level'] -and $_['RMS_level'] -ge $floor })
        foreach ($key in 'centroid', 'flatness', 'rolloff') {
            $values = @($active | Where-Object { $null -ne $_[$key] } | ForEach-Object { [double]$_[$key] })
            if ($values.Count) {
                $median = Get-Median $values
                if ($key -eq 'flatness') { $tone['flatness'] = [math]::Round($median, 3) } else { $tone["$($key)Hz"] = [math]::Round($median) }
            }
        }
    }

    $rms = & $summary '2/astats' 'RMS level dB'
    $highpassed = & $summary '4/astats' 'RMS level dB'
    $dc = & $summary '2/astats' 'DC offset'
    $loss = { param($Before, $After) if ($null -ne $Before -and $null -ne $After) { [math]::Round($Before - $After, 1) } elseif ($null -ne $Before) { 99.0 } else { $null } }
    # The high-pass also removes a DC offset: take it out of the full level first, so DC does not count as bass.
    $acRms = $rms
    if ($null -ne $rms -and $null -ne $dc) {
        $power = [math]::Pow(10, $rms / 10) - $dc * $dc
        $acRms = if ($power -gt 0) { 10 * [math]::Log10($power) } else { $null }
    }
    return $result + [ordered]@{
        onsetMs = $onset
        shortLevelDb = $short
        tailMs = $tail
        startDb = $startDb
        endDb = $endDb
        dcOffset = $(if ($null -ne $dc) { [math]::Round($dc, 4) })
        noiseFloorDb = $steadyFloor
        rmsDb = $(if ($null -ne $rms) { [math]::Round($rms, 1) })
    } + $tone + [ordered]@{
        phoneLossDb = & $loss $acRms $highpassed
        monoLossDb = $(if ($stereo) { & $loss $rms (& $summary '5/astats' 'RMS level dB') })
    }
}

function Get-Median([double[]]$Values) {
    $sorted = @($Values | Sort-Object)
    $middle = [int][math]::Floor($sorted.Count / 2)
    if ($sorted.Count % 2) { return $sorted[$middle] }
    return ($sorted[$middle - 1] + $sorted[$middle]) / 2
}

# A file's family name: its name without the take number or letter at the end (step3 -> step, hit_b -> hit, jump-7-v2 ->
# jump-7, Door Open 02 -> door open).
function Get-AudioFamilyStem([string]$File) {
    $stem = [System.IO.Path]::GetFileNameWithoutExtension($File).ToLowerInvariant()
    $stem = $stem -replace '[ _.-]?(v|take|var)?\d+$', '' -replace '[ _-][a-z]$', ''
    return $stem
}

# Hygiene limits (#354); docs/audio.md says where each comes from.
$script:AudioMaxDcOffset = 0.03
$script:AudioMaxEndDb = -20
$script:AudioMaxSeamDb = 10
$script:AudioMaxPhoneLossDb = 15
$script:AudioMaxMonoLossDb = 6
$script:AudioMinTailExcessMs = 250
$script:AudioMaxNoiseFloorExcessDb = 15
$script:AudioMaxCentroidRatio = 1.3
$script:AudioMaxShortLevelSpreadDb = 6

function Invoke-Audio {
    param($Info, [double]$TargetLufs, [double]$MaxOnsetMs = 20, [switch]$Mix, [double]$Seconds, [string]$Scene, [string[]]$GameArgs, [string]$ResultsDir)
    $toleranceLu = 2.0; $truePeakMax = -1.0
    Assert-Ffmpeg
    New-Item -ItemType Directory -Force $ResultsDir | Out-Null
    $project = $Info.ProjectDir
    $warnings = [System.Collections.Generic.List[object]]::new()

    # --- Files ------------------------------------------------------------------------------------
    # Placeholders (assets.json "placeholder": true, which sfx writes) are measured but left out of the hygiene warnings:
    # they are known stand-ins, to be replaced, not judged.
    $placeholderPatterns = @(Read-AssetManifestEntries $project | Where-Object { $_['placeholder'] -eq $true -and $_['path'] } | ForEach-Object { ConvertTo-AssetPathRegex "$($_['path'])" })
    $assets = @(foreach ($file in Get-AudioFiles $project) {
        $relative = ConvertTo-ResPath $project $file.FullName
        $format = Get-AudioFormat $file.FullName
        $measured = Measure-AudioFile $file.FullName $format
        if (-not $measured) { Stop-GodotCi "ffmpeg cannot read $relative" 'audio-failed' }
        [ordered]@{ file = $relative; category = Get-AudioCategory ($relative -replace '^res://', '') } + $measured + [ordered]@{
            sampleRate = $(if ($format) { $format.sampleRate }); channels = $(if ($format) { $format.channels }); bits = $(if ($format) { $format.bits })
            loop = Get-AudioLoop $file.FullName
            placeholder = [bool]@($placeholderPatterns | Where-Object { ($relative -replace '^res://', '') -match $_ }).Count
        }
    })
    foreach ($asset in $assets) {
        if ($null -ne $asset.truePeakDbtp -and $asset.truePeakDbtp -gt $truePeakMax) {
            $warnings.Add([ordered]@{ file = $asset.file; message = "peaks at $($asset.truePeakDbtp) dBTP, over ${truePeakMax}: played at full volume it can clip" })
        }
        # A sound for the player's own action should start on its hit (Joonas Turner's GDC talk, docs/gdc/game-feel-with-sound.md).
        if ($asset.category -in 'sfx', 'ui' -and $null -ne $asset.onsetMs -and $asset.onsetMs -gt $MaxOnsetMs) {
            $warnings.Add([ordered]@{ file = $asset.file; message = "starts $($asset.onsetMs) ms late, over $MaxOnsetMs ms (leading silence or a slow fade-in): the player hears the action after the press" })
        }
    }
    # Hygiene (#354): what gives away a file from another pack, a baked room, a cut or a sound only headphones carry.
    $judged = @($assets | Where-Object { -not $_.placeholder })
    foreach ($asset in $judged) {
        $action = $asset.category -in 'sfx', 'ui'
        if ($null -ne $asset.dcOffset -and [math]::Abs($asset.dcOffset) -gt $script:AudioMaxDcOffset) {
            $warnings.Add([ordered]@{ file = $asset.file; message = "has a DC offset of $($asset.dcOffset) (over $($script:AudioMaxDcOffset) of full scale): it wastes headroom and clicks where it starts and stops; remove it with a high-pass" })
        }
        if ($action -and $asset.loop -eq 'none' -and $null -ne $asset.endDb -and $asset.endDb -gt $script:AudioMaxEndDb -and $null -ne $asset.seconds -and $asset.seconds -ge 0.05) {
            $warnings.Add([ordered]@{ file = $asset.file; message = "ends only $([math]::Abs($asset.endDb)) dB under its loudest (cut off, not faded): it clicks when it stops" })
        }
        # A bed that wraps should meet itself at the same level; music loops start on a beat and decay into it, so only ambience.
        if ($asset.category -eq 'ambience' -and $asset.loop -eq 'wrap' -and $null -ne $asset.startDb -and $null -ne $asset.endDb -and [math]::Abs($asset.startDb - $asset.endDb) -gt $script:AudioMaxSeamDb) {
            $warnings.Add([ordered]@{ file = $asset.file; message = "loops, and its level jumps $([math]::Round([math]::Abs($asset.startDb - $asset.endDb), 1)) dB where it wraps (end $($asset.endDb) dB, start $($asset.startDb) dB against its loudest): the seam is audible" })
        }
        if ($asset.category -in 'sfx', 'ui', 'voice' -and $null -ne $asset.phoneLossDb -and $asset.phoneLossDb -gt $script:AudioMaxPhoneLossDb) {
            $warnings.Add([ordered]@{ file = $asset.file; message = "loses $($asset.phoneLossDb) dB without its content under 300 Hz, which phone and laptop speakers cannot play: on them it is nearly gone; give it midrange" })
        }
        if ($null -ne $asset.monoLossDb -and $asset.monoLossDb -gt $script:AudioMaxMonoLossDb) {
            $warnings.Add([ordered]@{ file = $asset.file; message = "loses $($asset.monoLossDb) dB when its channels are summed to mono (they cancel): on a mono phone speaker or a mono mix it thins out or vanishes" })
        }
    }
    # Families: three or more files of one category in one folder whose names differ only by a take number or letter
    # (step1..step5, hit_a..hit_c, jump-7-v1..v3); the one far from the others' median stands out. A folder or a category is
    # too mixed for this: different tracks, a pitched set of UI blips or seven sfx presets are meant to differ.
    foreach ($group in @($judged | Group-Object { "$($_.category)|$(Split-Path ($_.file -replace '^res://', '') -Parent)|$(Get-AudioFamilyStem $_.file)" } | Where-Object Count -ge 3)) {
        $members = @($group.Group)
        $folder = Split-Path ($members[0].file -replace '^res://', '') -Parent
        $where = "the other $($members.Count - 1) '$(Get-AudioFamilyStem $members[0].file)' takes in $(if ($folder) { $folder } else { 'the project folder' })"
        $medianOf = { param([string]$Key) $values = @($members | Where-Object { $null -ne $_[$Key] } | ForEach-Object { [double]$_[$Key] }); if ($values.Count -ge 3) { Get-Median $values } }
        $tailMedian = & $medianOf 'tailMs'
        # A take with no steady floor (it fades to silence, or keeps falling) counts as -120 dBFS.
        $floors = @($members | ForEach-Object { if ($null -ne $_['noiseFloorDb']) { [double]$_['noiseFloorDb'] } else { -120.0 } })
        $floorMedian = Get-Median $floors
        $centroidMedian = & $medianOf 'centroidHz'
        $levelMedian = & $medianOf 'shortLevelDb'
        foreach ($asset in $members) {
            if ($asset.category -in 'sfx', 'ui' -and $null -ne $tailMedian -and $null -ne $asset.tailMs -and $asset.tailMs -gt 2 * $tailMedian -and $asset.tailMs - $tailMedian -gt $script:AudioMinTailExcessMs) {
                $warnings.Add([ordered]@{ file = $asset.file; message = "rings on for $($asset.tailMs) ms after its peak, against a median of $tailMedian ms for $($where): reverb baked into the file? Keep files dry and let the room's bus add it" })
            }
            if ($null -ne $floorMedian -and $null -ne $asset.noiseFloorDb -and $asset.noiseFloorDb -gt -70 -and $asset.noiseFloorDb - $floorMedian -gt $script:AudioMaxNoiseFloorExcessDb) {
                $warnings.Add([ordered]@{ file = $asset.file; message = "has a noise floor of $($asset.noiseFloorDb) dBFS, $([math]::Round($asset.noiseFloorDb - $floorMedian, 1)) dB above $($where) (hiss or room tone from another source)" })
            }
            if ($asset.category -in 'sfx', 'ui' -and $null -ne $centroidMedian -and $null -ne $asset.centroidHz -and $centroidMedian -gt 0) {
                $ratio = $asset.centroidHz / $centroidMedian
                if ($ratio -gt $script:AudioMaxCentroidRatio -or $ratio -lt 1 / $script:AudioMaxCentroidRatio) {
                    $warnings.Add([ordered]@{ file = $asset.file; message = "is $(if ($ratio -gt 1) { 'brighter' } else { 'duller' }) than $($where) (spectral centroid $($asset.centroidHz) Hz, median $([math]::Round($centroidMedian)) Hz)" })
                }
            }
            if ($asset.category -in 'sfx', 'ui' -and $null -ne $levelMedian -and $null -ne $asset.shortLevelDb -and [math]::Abs($asset.shortLevelDb - $levelMedian) -gt $script:AudioMaxShortLevelSpreadDb) {
                $offset = [math]::Round($asset.shortLevelDb - $levelMedian, 1)
                $warnings.Add([ordered]@{ file = $asset.file; message = "is $([math]::Abs($offset)) dB $(if ($offset -gt 0) { 'louder' } else { 'quieter' }) at its loudest 50 ms than $($where) (median $([math]::Round($levelMedian, 1)) dBFS)" })
            }
        }
    }
    # Lines of dialogue, and music tracks, should sit at one level, so the player never reaches for the volume between them.
    foreach ($category in 'voice', 'music') {
        $measured = @($assets | Where-Object { $_.category -eq $category -and $null -ne $_.integratedLufs -and $_.seconds -ge 1 })
        if ($measured.Count -lt 3) { continue }
        $median = Get-Median @($measured | ForEach-Object { $_.integratedLufs })
        foreach ($asset in $measured) {
            $offset = [math]::Round($asset.integratedLufs - $median, 1)
            if ([math]::Abs($offset) -gt 3) {
                $warnings.Add([ordered]@{ file = $asset.file; message = "$([math]::Abs($offset)) LU $(if ($offset -gt 0) { 'louder' } else { 'quieter' }) than the other $category files (median $median LUFS)" })
            }
        }
    }
    # Where each sound is used, and the import settings that go with that use (#355, lib/SoundUsage.ps1).
    $usage = Get-SoundUsage $project $assets
    foreach ($warning in $usage.Warnings) { $warnings.Add($warning) }
    $usageFile = Join-Path $ResultsDir 'sound-usage.json'
    $usage.Map | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $usageFile -Encoding utf8
    Export-InvariantCsv @($assets | ForEach-Object { [pscustomobject]$_ }) (Join-Path $ResultsDir 'loudness.csv')

    # --- The game's own mix -----------------------------------------------------------------------
    $mixResult = $null
    if ($Mix) {
        Assert-Display 'audio -Mix'
        $frames = [int][math]::Ceiling($Seconds * 60)
        $movie = Join-Path $ResultsDir 'mix.avi'
        $wav = Join-Path $ResultsDir 'mix.wav'
        # Rendering is not measured: the OpenGL driver needs the least from a virtual display. Movie Maker plays at a fixed
        # 60 fps and records exactly what the game sends to Master, buses and effects included.
        $engine = @('--path', $project, '--rendering-driver', 'opengl3', '--write-movie', $movie, '--fixed-fps', '60', '--quit-after', "$frames") +
            $(if ($Scene) { $Scene }) + $(if ($GameArgs) { @('--') + $GameArgs })
        $log = Join-Path $ResultsDir 'mix.log'
        Start-LogGroup "Record the game's mix for $Seconds s"
        $code = Invoke-Logged $env:GODOT_BIN $engine $log
        Stop-LogGroup
        if ($code -ne 0 -or -not (Test-Path -LiteralPath $movie)) { Stop-GodotCi "Godot exited with $code while recording the mix; see $log" 'audio-failed' }
        & ffmpeg -hide_banner -loglevel error -y -i $movie -vn -c:a pcm_s16le $wav 2>&1 | ForEach-Object { Write-RunLog "$_" }
        if ($LASTEXITCODE -ne 0) { Stop-GodotCi "ffmpeg could not take the sound out of $movie" 'audio-failed' }
        Remove-Item -LiteralPath $movie
        $mixResult = [ordered]@{ file = $wav; scene = $(if ($Scene) { $Scene } else { 'main scene' }); gameArgs = @($GameArgs) } + (Measure-Loudness $wav)
    }

    $result = [ordered]@{
        targetLufs = $TargetLufs; toleranceLu = $toleranceLu; truePeakMaxDbtp = $truePeakMax; onsetMaxMs = $MaxOnsetMs
        files = $assets; warnings = @($warnings); mix = $mixResult; csv = Join-Path $ResultsDir 'loudness.csv'
        usage = [ordered]@{ file = $usageFile; players = @($usage.Map.players).Count; containers = @($usage.Map.containers).Count }
    }
    $result | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $ResultsDir 'audio.json') -Encoding utf8
    Set-JsonField audio $result

    $byCategory = @($assets | Group-Object { $_.category } | ForEach-Object { "$($_.Count) $($_.Name)" })
    Write-CiLog "$($assets.Count) sound file(s)$(if ($byCategory) { ": $($byCategory -join ', ')" }); loudness.csv in $ResultsDir"
    foreach ($warning in $warnings) { Write-CiLog "  $($warning.file): $($warning.message)" }
    if (-not $mixResult) { return }

    Write-CiLog "Mix: $($mixResult.integratedLufs) LUFS integrated, $($mixResult.truePeakDbtp) dBTP true peak, $($mixResult.rangeLu) LU range over $($mixResult.seconds) s (target $TargetLufs +/- $toleranceLu LUFS, peak at most $truePeakMax dBTP)"
    # After the numbers are reported: errors the game printed while it was recorded still fail the run.
    Assert-GodotLogClean $log 'The mix recording'
    if ($null -eq $mixResult.integratedLufs) {
        Stop-GodotCi "The recorded mix is silent: nothing played in $Seconds s. Start the sound the player hears (-Scene, or -GameArgs '--autoplay')" 'audio-silent'
    }
    if ($null -ne $mixResult.truePeakDbtp -and $mixResult.truePeakDbtp -gt $truePeakMax) {
        Stop-GodotCi "The mix peaks at $($mixResult.truePeakDbtp) dBTP, over $truePeakMax dBTP: it clips on some players' hardware. Lower the loud buses or put a limiter on Master" 'audio-clipping'
    }
    if ([math]::Abs($mixResult.integratedLufs - $TargetLufs) -gt $toleranceLu) {
        $way = if ($mixResult.integratedLufs -gt $TargetLufs) { 'loud' } else { 'quiet' }
        Stop-GodotCi "The mix is too ${way}: $($mixResult.integratedLufs) LUFS, target $TargetLufs +/- $toleranceLu. Change the bus volumes, not the files" 'audio-off-target'
    }
}
