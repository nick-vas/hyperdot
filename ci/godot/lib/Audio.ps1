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

# The order between kinds of sound in the mix (#356), until STYLE.md's Levels table sets it (#357): dialogue over music and
# ambience, UI over ambience (game-audio, section 5). Each pair: the louder kind, the quieter, by how many dB at least, in
# the windows where both play.
$script:MixOrder = @(
    @{ Louder = 'voice'; Quieter = 'music'; MinDb = 6 },
    @{ Louder = 'voice'; Quieter = 'ambience'; MinDb = 6 },
    @{ Louder = 'ui'; Quieter = 'ambience'; MinDb = 0 }
)
# A window counts as playing when the bus is within this of full scale.
$script:MixActiveDb = -60

# The scenes the recording played in, as tools/mix.gd saw them: scene ($null while there was none), asked (the one it was started with), ui (a Control root)
# and seconds.
function Get-MixScenes([string[]]$Lines) {
    @(foreach ($line in $Lines) {
            if ($line -notmatch '^@@mix scene (?<path>[^|]*)\|(?<asked>[01])\|(?<ui>[01])\|(?<frames>\d+)$') { continue }
            [ordered]@{ scene = $(if ($Matches['path']) { [uri]::UnescapeDataString($Matches['path']) }); asked = $Matches['asked'] -eq '1'; ui = $Matches['ui'] -eq '1'
                seconds = [math]::Round([int]$Matches['frames'] / 60.0, 2) }
        })
}

# The mix is only the game's when the game played: without -Scene, a recording that never left a screen of UI (a title, a menu)
# is that screen's; with one, a scene that sent the game elsewhere for most of the time. Advice, as a card game is all UI and
# a level may end: it never fails a run.
function Get-MixSceneWarning([object[]]$Scenes, [string]$Scene) {
    if (-not $Scenes) { return $null }
    $list = @($Scenes | ForEach-Object { "$(if ($_.scene) { $_.scene } else { 'no scene Godot knows of' }) ($($_.seconds) s)" }) -join ', '
    if (-not $Scene) {
        if (@($Scenes | Where-Object { -not $_.ui }).Count) { return $null }
        return [ordered]@{ file = $Scenes[0].scene; rule = 'mix-menu'; message = "the recording never left the UI: $list. If that is a menu, this is the menu's loudness, not the game's: pass -Scene with a level, or -GameArgs with the game's autoplay flag" }
    }
    $total = 0.0; $asked = 0.0
    foreach ($s in $Scenes) { $total += $s.seconds; if ($s.asked) { $asked += $s.seconds } }
    if ($asked -ge $total / 2) { return $null }
    return [ordered]@{ file = $Scene; rule = 'mix-scene'; message = "played for only $([math]::Round($asked, 2)) of $([math]::Round($total, 2)) s of the recording: $list. The loudness is mostly another scene's" }
}

# A game that quits by itself ends the recording there, and the mix is judged on what there was (#574). Advice: a bot's run may
# end by design. A twentieth short is the same figure for any use of it.
function Get-MixShortWarning([double]$Recorded, [double]$Asked) {
    if ($Recorded -ge 0.95 * $Asked) { return $null }
    return [ordered]@{ file = 'mix'; rule = 'mix-short'; message = "the game quit by itself: $Recorded of the $([math]::Round($Asked, 2)) s asked for were recorded, and the loudness is of those alone. A failed start-up check, or a scene that ends early? Pass a shorter -Seconds when the run ends by design" }
}

# Each bus as tools/mix.gd measured it: its level in the mix per window (its capture times its fader and every fader on
# its way to Master at that moment; muted is silent), its own fader per window, its kind and role, how much of the run it
# played and its median level while playing; the order between kinds where both play; and the players heard.
# Roles: master; return, a bus other buses send to that carries a reverb, delay or similar effect, or is named like one
# (FX, Reverb, Room, Echo, Return), whatever else its name says; source, a bus whose name says its kind of sound; other.
function Measure-MixBuses([string[]]$Lines, $Order = $script:MixOrder) {
    $windowMs = 100
    $raw = [System.Collections.Generic.List[object]]::new()
    $players = [System.Collections.Generic.List[object]]::new()
    $decode = { param([string]$Text) [uri]::UnescapeDataString($Text) }
    $numbers = { param([string]$Csv) @(foreach ($v in ($Csv -split ',')) { if ($v -eq '' -or $v -eq '-inf') { $null } else { ConvertFrom-FfmpegNumber $v } }) }
    foreach ($line in $Lines) {
        if ($line -match '^@@mix window (?<ms>\d+)') { $windowMs = [int]$Matches['ms'] }
        elseif ($line -match '^@@mix bus (?<rest>.*)$') {
            $parts = $Matches['rest'] -split '\|'
            if ($parts.Count -ne 9) { continue }
            $raw.Add([ordered]@{
                name = & $decode $parts[0]; volumeDb = $(if ($parts[1] -eq 'gone') { $null } else { ConvertFrom-FfmpegNumber $parts[1] }); gone = $parts[1] -eq 'gone'
                send = & $decode $parts[2]; effects = @($parts[3] -split ' ' | Where-Object { $_ }); receives = $parts[4] -eq '1'
                levels = & $numbers $parts[5]; faders = & $numbers $parts[6]; fallsBack = $parts[7] -eq '1'; fell = @($parts[8] -split ',')
            })
        } elseif ($line -match '^@@mix player (?<rest>.*)$') {
            $parts = $Matches['rest'] -split '\|'
            if ($parts.Count -ne 6) { continue }
            $players.Add([ordered]@{ node = & $decode $parts[0]; type = $parts[1]; bus = & $decode $parts[2]; streamClass = $parts[3]; streamPath = & $decode $parts[4]
                files = @($parts[5] -split ',' | Where-Object { $_ } | ForEach-Object { & $decode $_ }) })
        }
    }
    $buses = @(foreach ($bus in $raw) {
        $kind = $null
        if ($bus.name -ne 'Master') { foreach ($category in $script:AudioCategories.Keys) { if ($bus.name -match $script:AudioCategories[$category]) { $kind = $category; break } } }
        $wet = @($bus.effects | Where-Object { $_ -match 'Reverb|Delay|Chorus|Phaser|Flanger|Echo' }).Count -gt 0
        $role = if ($bus.name -eq 'Master') { 'master' }
            elseif ($bus.receives -and ($wet -or $bus.name -match '(?i)^fx$|reverb|room|echo|return')) { 'return' }
            elseif ($bus.name -match '(?i)reverb|return') { 'return' }
            elseif ($kind) { 'source' } else { 'other' }
        $active = @($bus.levels | Where-Object { $null -ne $_ -and $_ -ge $script:MixActiveDb })
        $playedFaders = @(for ($w = 0; $w -lt [math]::Min($bus.levels.Count, $bus.faders.Count); $w++) {
            if ($null -ne $bus.levels[$w] -and $bus.levels[$w] -ge $script:MixActiveDb -and $null -ne $bus.faders[$w]) { $bus.faders[$w] }
        })
        [ordered]@{
            name = $bus.name; category = $(if ($role -eq 'source') { $kind }); role = $role; volumeDb = $bus.volumeDb; gone = $bus.gone
            send = $(if ($bus.name -ne 'Master') { $bus.send }); sendFallsBack = $bus.fallsBack; effects = $bus.effects
            faderWhilePlayingDb = $(if ($playedFaders.Count) { [math]::Round((Get-Median $playedFaders), 2) })
            activePercent = $(if ($bus.levels.Count) { [math]::Round(100.0 * $active.Count / $bus.levels.Count, 1) } else { 0 })
            medianDb = $(if ($active.Count) { [math]::Round((Get-Median $active), 1) })
            levels = $bus.levels
        }
    })
    # A kind's level per window: the power of its source buses added up, leaving out a bus that sends into another bus of
    # the same kind (its sound is already in that one) in the windows where Godot did not send it to Master instead.
    $fell = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
    foreach ($bus in $raw) { $fell[$bus.name] = $bus.fell }
    $kindLevels = {
        param([string]$Kind)
        $members = @($buses | Where-Object { $_.role -eq 'source' -and $_.category -eq $Kind })
        $names = @($members | ForEach-Object { $_.name })
        $top = @($members | Where-Object { $names -notcontains $_.send -or $fell[$_.name] -contains '1' })
        if (-not $top.Count) { return $null }
        $length = [System.Linq.Enumerable]::Max([int[]]@($top | ForEach-Object { $_.levels.Count }))
        $levels = @(for ($w = 0; $w -lt $length; $w++) {
            $power = 0.0
            foreach ($b in $top) { if (($names -notcontains $b.send -or $fell[$b.name][$w] -eq '1') -and $w -lt $b.levels.Count -and $null -ne $b.levels[$w]) { $power += [math]::Pow(10, $b.levels[$w] / 10) } }
            if ($power -gt 0) { 10 * [math]::Log10($power) } else { $null }
        })
        return @{ Names = @($top | ForEach-Object { $_.name }); Levels = $levels }
    }
    $warnings = [System.Collections.Generic.List[object]]::new()
    $order = @(foreach ($pair in $Order) {
        $a = & $kindLevels $pair.Louder
        $b = & $kindLevels $pair.Quieter
        if (-not $a -or -not $b) { continue }
        $gaps = @(for ($w = 0; $w -lt [math]::Min($a.Levels.Count, $b.Levels.Count); $w++) {
            $x = $a.Levels[$w]; $y = $b.Levels[$w]
            if ($null -ne $x -and $null -ne $y -and $x -ge $script:MixActiveDb -and $y -ge $script:MixActiveDb) { $x - $y }
        })
        $gap = if ($gaps.Count) { [math]::Round((Get-Median $gaps), 1) } else { $null }
        $louder = $a.Names -join '+'; $quieter = $b.Names -join '+'
        if ($null -ne $gap -and $gap -lt $pair.MinDb) {
            $warnings.Add([ordered]@{ file = 'mix'; rule = 'mix-order'; message = "$louder ($($pair.Louder)) sits $gap dB over $quieter ($($pair.Quieter)) where both play ($($gaps.Count) windows of $windowMs ms), not the $($pair.MinDb) dB or more it should: duck $quieter under $louder or lower it" })
        }
        [ordered]@{ louder = $louder; louderKind = $pair.Louder; quieter = $quieter; quieterKind = $pair.Quieter; minDb = $pair.MinDb; windows = $gaps.Count; gapDb = $gap; holds = $(if ($null -ne $gap) { $gap -ge $pair.MinDb }) }
    })
    foreach ($bus in $buses) {
        if ($bus.sendFallsBack) {
            $target = $bus.send
            $say = if ($target -ceq $bus.name) { "to itself, so Godot sends it to Master: choose Master or a bus above it in the Audio panel" }
                elseif (@($buses | Where-Object { $_.name -ceq $target -and -not $_.gone }).Count) { "to $target, which does not come before it in the bus list, so Godot sends it to Master, past the effects and the fader of $($target): move $target above $($bus.name) in the Audio panel" }
                else { "to $target, and there is no such bus, so Godot sends it to Master: correct the name" }
            $warnings.Add([ordered]@{ file = 'mix'; rule = 'bus-send'; message = "bus $($bus.name) sends $say" })
        }
        # game-audio: the player-facing buses stay at 0 dB in the layout and carry only the player's setting.
        if ($bus.role -eq 'source' -and $null -ne $bus.faderWhilePlayingDb -and [math]::Abs($bus.faderWhilePlayingDb) -gt 0.01) {
            $warnings.Add([ordered]@{ file = 'mix'; rule = 'bus-not-zero'; message = "bus $($bus.name) played with its fader at $($bus.faderWhilePlayingDb) dB (median while it played): keep the player-facing buses at 0 dB for the volume settings and balance on sub-buses or players (game-audio)" })
        }
    }
    return @{ WindowMs = $windowMs; Buses = @($buses); Order = @($order); Players = @($players); Warnings = @($warnings) }
}

# For /listen (#358): a copy of the project with a sound set laid over it, files at the same project paths (a folder that
# mirrors res://), imported so the game plays them. The copy leaves out .git and every folder with a .gdignore (the kit,
# results, the sound sets themselves: Godot ignores them anyway) and keeps .godot, so the import only redoes what changed.
# Returns @{ Dir; Replaced; Added }; the caller removes Dir. Nothing is left behind when it fails.
function Copy-AudioProjectTree([string]$From, [string]$To) {
    New-Item -ItemType Directory -Force $To | Out-Null
    foreach ($item in @(Get-ChildItem -LiteralPath $From -Force)) {
        if ($item.PSIsContainer) {
            if ($item.Name -eq '.git' -or (Test-Path -LiteralPath (Join-Path $item.FullName '.gdignore'))) { continue }
            Copy-AudioProjectTree $item.FullName (Join-Path $To $item.Name)
        } else {
            [System.IO.File]::Copy($item.FullName, (Join-Path $To $item.Name), $true)
        }
    }
}

function New-AudioSoundSetCopy([string]$ProjectDir, [string]$SoundSet, [string]$LogFile) {
    if (-not (Test-Path -LiteralPath $SoundSet -PathType Container)) { Stop-GodotCi "-SoundSet $SoundSet is not a folder" 'invalid-arguments' }
    $set = (Resolve-Path -LiteralPath $SoundSet).Path
    $files = @(foreach ($pattern in $script:AudioExtensions) { Get-ChildItem -LiteralPath $set -Recurse -File -Filter $pattern })
    if (-not $files.Count) { Stop-GodotCi "-SoundSet $SoundSet holds no .wav, .ogg or .mp3 files" 'invalid-arguments' }
    $copy = Join-Path ([System.IO.Path]::GetTempPath()) "hyperdot-soundset-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
    $done = $false
    try {
        Copy-AudioProjectTree $ProjectDir $copy
        $replaced = [System.Collections.Generic.List[string]]::new(); $added = [System.Collections.Generic.List[string]]::new()
        foreach ($file in $files) {
            $relative = [System.IO.Path]::GetRelativePath($set, $file.FullName) -replace '\\', '/'
            $target = Join-Path $copy $relative
            if (Test-Path -LiteralPath $target) { $replaced.Add("res://$relative") } else { $added.Add("res://$relative") }
            New-Item -ItemType Directory -Force (Split-Path $target) | Out-Null
            Copy-Item -LiteralPath $file.FullName -Destination $target -Force
            # Godot reimports a file only when its time differs from the cache's; a copy keeps the set file's time, which
            # after a checkout can be the very second of the original's. A new time makes the import look.
            (Get-Item -LiteralPath $target -Force).LastWriteTimeUtc = [datetime]::UtcNow
        }
        if (-not $replaced.Count) { Stop-GodotCi "-SoundSet $SoundSet replaces none of the game's sound files: lay it out like the project (sfx/hit.wav for res://sfx/hit.wav)" 'invalid-arguments' }
        $import = Invoke-GodotRetried -ArgumentList @('--headless', '--path', $copy, '--import') -LogFile $LogFile -What 'the import of the sound set'
        if ($import.Code -ne 0) { Stop-GodotCi "Godot could not import the sound set (exit $($import.Code)); see $LogFile" 'audio-failed' }
        $done = $true
        return @{ Dir = $copy; Replaced = @($replaced); Added = @($added) }
    } finally {
        if (-not $done) { Remove-Item -LiteralPath $copy -Recurse -Force -ErrorAction SilentlyContinue }
    }
}

# A copy of a recording at -23 LUFS and at most -1 dBTP, by loudnorm's two passes (the first measures, the second applies
# the measured values linearly): the louder of two versions wins a blind comparison whatever its quality.
function ConvertTo-AudioMatched([string]$File, [string]$Output) {
    $measured = @(& ffmpeg -hide_banner -nostats -i $File -af 'loudnorm=I=-23:TP=-1:LRA=11:print_format=json' -f null - 2>&1 | ForEach-Object { "$_" })
    if ($LASTEXITCODE -ne 0) { return $false }
    $text = $measured -join "`n"
    $data = $text.Substring($text.LastIndexOf('{'), $text.LastIndexOf('}') - $text.LastIndexOf('{') + 1) | ConvertFrom-Json
    if ("$($data.input_i)" -match 'inf') { return $false }
    $filter = "loudnorm=I=-23:TP=-1:LRA=11:measured_I=$($data.input_i):measured_TP=$($data.input_tp):measured_LRA=$($data.input_lra):measured_thresh=$($data.input_thresh):offset=$($data.target_offset):linear=true"
    & ffmpeg -hide_banner -loglevel error -y -i $File -af $filter -ar 48000 -c:a pcm_s16le $Output 2>&1 | ForEach-Object { Write-RunLog "$_" }
    return $LASTEXITCODE -eq 0
}

# The earlier run -Baseline names: its audio.json, read before anything is recorded, so a wrong path costs nothing.
function Read-AudioMixBaseline([string]$Baseline) {
    $path = if (Test-Path -LiteralPath $Baseline -PathType Container) { Join-Path $Baseline 'audio.json' } else { $Baseline }
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { Stop-GodotCi "-Baseline $Baseline has no audio.json: point it at an earlier audio -Mix run's results" 'invalid-arguments' }
    $before = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json -Depth 20
    $master = @(if ($before.PSObject.Properties['mix'] -and $before.mix -and $before.mix.PSObject.Properties['buses']) { $before.mix.buses | Where-Object { $_.name -eq 'Master' -and $_.PSObject.Properties['levels'] } })
    if (-not $master.Count) { Stop-GodotCi "$path has no mix measured by bus: run audio -Mix for it again" 'invalid-arguments' }
    return @{ File = $path; Levels = @($master[0].levels); WindowMs = $(if ($before.mix.PSObject.Properties['windowMs']) { $before.mix.windowMs }); Lufs = $(if ($before.mix.PSObject.Properties['integratedLufs']) { $before.mix.integratedLufs }) }
}

# This mix against the earlier one, window by window on Master: the same game, play and sounds give the same levels, so
# this is both the determinism check and how far a sound set moved the mix. A window silent in one run only counts 99.
function Compare-AudioMixBaseline($MixResult, $Before) {
    $now = @($MixResult.buses | Where-Object { $_.name -eq 'Master' })
    $a = @($Before.Levels); $b = @(if ($now.Count) { $now[0].levels })
    $diffs = @(for ($w = 0; $w -lt [math]::Min($a.Count, $b.Count); $w++) {
        if ($null -ne $a[$w] -and $null -ne $b[$w]) { [math]::Abs([double]$b[$w] - [double]$a[$w]) }
        elseif (($null -eq $a[$w]) -ne ($null -eq $b[$w])) { 99.0 }
    })
    $sorted = @($diffs | Sort-Object)
    $p95 = if ($sorted.Count) { $sorted[[math]::Min($sorted.Count - 1, [int][math]::Floor($sorted.Count * 0.95))] } else { $null }
    $sameWindows = $null -ne $Before.WindowMs -and $Before.WindowMs -eq $MixResult.windowMs -and $a.Count -eq $b.Count -and $now.Count -gt 0
    $changed = @($diffs | Where-Object { $_ -gt 1.0 }).Count
    return [ordered]@{
        file = $Before.File; windows = $diffs.Count; windowMs = $MixResult.windowMs; baselineWindowMs = $Before.WindowMs
        medianDiffDb = $(if ($sorted.Count) { [math]::Round((Get-Median $sorted), 2) }); p95DiffDb = $(if ($null -ne $p95) { [math]::Round($p95, 2) })
        maxDiffDb = $(if ($sorted.Count) { [math]::Round($sorted[-1], 2) })
        changedPercent = $(if ($diffs.Count) { [math]::Round(100.0 * $changed / $diffs.Count, 1) } else { 0 })
        loudnessDiffLu = $(if ($null -ne $MixResult.integratedLufs -and $null -ne $Before.Lufs) { [math]::Round($MixResult.integratedLufs - $Before.Lufs, 1) })
        # Two silent runs of the same length are the same too.
        same = $sameWindows -and ($null -eq $p95 -or $p95 -le 1.0)
    }
}

function Invoke-Audio {
    param($Info, [double]$TargetLufs, [double]$MaxOnsetMs = 20, [switch]$Mix, [double]$Seconds, [string]$Scene, [string[]]$GameArgs, [string]$ResultsDir,
        [string]$SoundSet, [string]$Baseline)
    if (($SoundSet -or $Baseline) -and -not $Mix) { Stop-GodotCi '-SoundSet and -Baseline go with audio -Mix: they are about the recorded mix' 'invalid-arguments' }
    $baselineRun = if ($Baseline) { Read-AudioMixBaseline $Baseline } else { $null }
    $toleranceLu = 2.0; $truePeakMax = -1.0
    Assert-Ffmpeg
    New-Item -ItemType Directory -Force $ResultsDir | Out-Null
    $project = $Info.ProjectDir
    $warnings = [System.Collections.Generic.List[object]]::new()
    # The game's own rules (#357): STYLE.md's sound sections and sound.json.
    $soundConfig = Read-SoundConfig $project
    $style = Read-SoundStyle (Get-StyleGuidePath $Info)
    $styleProblems = @($soundConfig.Problems) + @($style.Problems)
    foreach ($problem in $styleProblems) { Write-CiLog "WARN: $problem" }

    # --- Files ------------------------------------------------------------------------------------
    # Placeholders (assets.json "placeholder": true, which sfx writes) are measured but left out of the hygiene warnings:
    # they are known stand-ins, to be replaced, not judged.
    $placeholderPatterns = @(Read-AssetManifestEntries $project | Where-Object { $_['placeholder'] -eq $true -and $_['path'] } | ForEach-Object { ConvertTo-AssetPathRegex "$($_['path'])" })
    $assets = @(foreach ($file in Get-AudioFiles $project) {
        $relative = ConvertTo-ResPath $project $file.FullName
        $format = Get-AudioFormat $file.FullName
        $measured = Measure-AudioFile $file.FullName $format
        if (-not $measured) { Stop-GodotCi "ffmpeg cannot read $relative" 'audio-failed' }
        $kind = $null
        foreach ($glob in $soundConfig.Config.categories.Keys) { if (Test-SoundGlob $relative @($glob)) { $kind = $soundConfig.Config.categories[$glob]; break } }
        [ordered]@{ file = $relative; category = $(if ($kind) { $kind } else { Get-AudioCategory ($relative -replace '^res://', '') }) } + $measured + [ordered]@{
            sampleRate = $(if ($format) { $format.sampleRate }); channels = $(if ($format) { $format.channels }); bits = $(if ($format) { $format.bits })
            loop = Get-AudioLoop $file.FullName
            placeholder = [bool]@($placeholderPatterns | Where-Object { ($relative -replace '^res://', '') -match $_ }).Count
        }
    })
    foreach ($asset in $assets) {
        if ($null -ne $asset.truePeakDbtp -and $asset.truePeakDbtp -gt $truePeakMax) {
            $warnings.Add([ordered]@{ file = $asset.file; rule = 'true-peak'; message = "peaks at $($asset.truePeakDbtp) dBTP, over ${truePeakMax}: played at full volume it can clip" })
        }
        # A sound for the player's own action should start on its hit (Joonas Turner's GDC talk, docs/gdc/game-feel-with-sound.md).
        if ($asset.category -in 'sfx', 'ui' -and $null -ne $asset.onsetMs -and $asset.onsetMs -gt $MaxOnsetMs) {
            $warnings.Add([ordered]@{ file = $asset.file; rule = 'late-onset'; message = "starts $($asset.onsetMs) ms late, over $MaxOnsetMs ms (leading silence or a slow fade-in): the player hears the action after the press" })
        }
    }
    # Hygiene (#354): what gives away a file from another pack, a baked room, a cut or a sound only headphones carry.
    $judged = @($assets | Where-Object { -not $_.placeholder })
    foreach ($asset in $judged) {
        $action = $asset.category -in 'sfx', 'ui'
        if ($null -ne $asset.dcOffset -and [math]::Abs($asset.dcOffset) -gt $script:AudioMaxDcOffset) {
            $warnings.Add([ordered]@{ file = $asset.file; rule = 'dc-offset'; message = "has a DC offset of $($asset.dcOffset) (over $($script:AudioMaxDcOffset) of full scale): it wastes headroom and clicks where it starts and stops; remove it with a high-pass" })
        }
        if ($action -and $asset.loop -eq 'none' -and $null -ne $asset.endDb -and $asset.endDb -gt $script:AudioMaxEndDb -and $null -ne $asset.seconds -and $asset.seconds -ge 0.05) {
            $warnings.Add([ordered]@{ file = $asset.file; rule = 'cut-end'; message = "ends only $([math]::Abs($asset.endDb)) dB under its loudest (cut off, not faded): it clicks when it stops" })
        }
        # A bed that wraps should meet itself at the same level; music loops start on a beat and decay into it, so only ambience.
        if ($asset.category -eq 'ambience' -and $asset.loop -eq 'wrap' -and $null -ne $asset.startDb -and $null -ne $asset.endDb -and [math]::Abs($asset.startDb - $asset.endDb) -gt $script:AudioMaxSeamDb) {
            $warnings.Add([ordered]@{ file = $asset.file; rule = 'loop-seam'; message = "loops, and its level jumps $([math]::Round([math]::Abs($asset.startDb - $asset.endDb), 1)) dB where it wraps (end $($asset.endDb) dB, start $($asset.startDb) dB against its loudest): the seam is audible" })
        }
        if ($asset.category -in 'sfx', 'ui', 'voice' -and $null -ne $asset.phoneLossDb -and $asset.phoneLossDb -gt $script:AudioMaxPhoneLossDb) {
            $warnings.Add([ordered]@{ file = $asset.file; rule = 'phone-speakers'; message = "loses $($asset.phoneLossDb) dB without its content under 300 Hz, which phone and laptop speakers cannot play: on them it is nearly gone; give it midrange" })
        }
        if ($null -ne $asset.monoLossDb -and $asset.monoLossDb -gt $script:AudioMaxMonoLossDb) {
            $warnings.Add([ordered]@{ file = $asset.file; rule = 'mono-fold'; message = "loses $($asset.monoLossDb) dB when its channels are summed to mono (they cancel): on a mono phone speaker or a mono mix it thins out or vanishes" })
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
                $warnings.Add([ordered]@{ file = $asset.file; rule = 'baked-reverb'; message = "rings on for $($asset.tailMs) ms after its peak, against a median of $tailMedian ms for $($where): reverb baked into the file? Keep files dry and let the room's bus add it" })
            }
            if ($null -ne $floorMedian -and $null -ne $asset.noiseFloorDb -and $asset.noiseFloorDb -gt -70 -and $asset.noiseFloorDb - $floorMedian -gt $script:AudioMaxNoiseFloorExcessDb) {
                $warnings.Add([ordered]@{ file = $asset.file; rule = 'noise-floor'; message = "has a noise floor of $($asset.noiseFloorDb) dBFS, $([math]::Round($asset.noiseFloorDb - $floorMedian, 1)) dB above $($where) (hiss or room tone from another source)" })
            }
            if ($asset.category -in 'sfx', 'ui' -and $null -ne $centroidMedian -and $null -ne $asset.centroidHz -and $centroidMedian -gt 0) {
                $ratio = $asset.centroidHz / $centroidMedian
                if ($ratio -gt $script:AudioMaxCentroidRatio -or $ratio -lt 1 / $script:AudioMaxCentroidRatio) {
                    $warnings.Add([ordered]@{ file = $asset.file; rule = 'tone'; message = "is $(if ($ratio -gt 1) { 'brighter' } else { 'duller' }) than $($where) (spectral centroid $($asset.centroidHz) Hz, median $([math]::Round($centroidMedian)) Hz)" })
                }
            }
            if ($asset.category -in 'sfx', 'ui' -and $null -ne $levelMedian -and $null -ne $asset.shortLevelDb -and [math]::Abs($asset.shortLevelDb - $levelMedian) -gt $script:AudioMaxShortLevelSpreadDb) {
                $offset = [math]::Round($asset.shortLevelDb - $levelMedian, 1)
                $warnings.Add([ordered]@{ file = $asset.file; rule = 'take-level'; message = "is $([math]::Abs($offset)) dB $(if ($offset -gt 0) { 'louder' } else { 'quieter' }) at its loudest 50 ms than $($where) (median $([math]::Round($levelMedian, 1)) dBFS)" })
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
                $warnings.Add([ordered]@{ file = $asset.file; rule = 'loudness-spread'; message = "$([math]::Abs($offset)) LU $(if ($offset -gt 0) { 'louder' } else { 'quieter' }) than the other $category files (median $median LUFS)" })
            }
        }
    }
    # Where each sound is used, and the import settings that go with that use (#355, lib/SoundUsage.ps1).
    $usage = Get-SoundUsage $project $assets $style.Families
    foreach ($warning in $usage.Warnings) { $warnings.Add($warning) }
    $usageFile = Join-Path $ResultsDir 'sound-usage.json'
    $usage.Map | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $usageFile -Encoding utf8
    Export-InvariantCsv @($assets | ForEach-Object { [pscustomobject]$_ }) (Join-Path $ResultsDir 'loudness.csv')

    # --- The game's own mix -----------------------------------------------------------------------
    $mixResult = $null
    if ($Mix) {
        Assert-Display 'audio -Mix'
        $frames = [int][math]::Ceiling($Seconds * 60)
        $wav = Join-Path $ResultsDir 'mix.wav'
        # Rendering is not measured: the OpenGL driver needs the least from a virtual display. Movie Maker plays at a fixed
        # 60 fps and records exactly what the game sends to Master, buses and effects included.
        # tools/mix.gd starts the game and measures each bus on the way (#356); the game's own arguments follow its own.
        $tool = Get-GodotTool 'mix.gd' $project
        # The wrapper's settings go by environment, so the game's own arguments are what it gets.
        # With -SoundSet the game plays from a copy with the set laid over it (#358).
        $soundSetCopy = if ($SoundSet) { New-AudioSoundSetCopy $project $SoundSet (Join-Path $ResultsDir 'sound-set-import.log') } else { $null }
        $playDir = if ($soundSetCopy) { $soundSetCopy.Dir } else { $project }
        $recording = New-RecordingDir $ResultsDir
        try {
            $movie = Join-Path $recording 'mix.avi'
            # One frame more than measured: mix.gd reports as it starts, once every measured frame's sound is mixed, and quits (#471).
            $engine = @('--path', $playDir, '--rendering-driver', 'opengl3', '--write-movie', $movie, '--fixed-fps', '60', '--quit-after', "$($frames + 1)", '-s', $tool) +
                $(if ($GameArgs) { @('--') + $GameArgs })
            $env:HYPERDOT_MIX_SCENE = "$Scene"
            $log = Join-Path $ResultsDir 'mix.log'
            Start-LogGroup "Record the game's mix for $Seconds s$(if ($soundSetCopy) { " with the sound set $SoundSet" })"
            # After "@@mix done" Godot gets a short grace to exit, then it is stopped and the mix kept: ffmpeg reads a recording
            # Godot never closed (#471).
            try { $code = Invoke-Logged $env:GODOT_BIN $engine $log -DoneLine '^@@mix done$' -Environment @{ HYPERDOT_MIX_FRAMES = $frames } } finally {
                Remove-Item Env:HYPERDOT_MIX_SCENE -ErrorAction SilentlyContinue
                if ($soundSetCopy) { Remove-Item -LiteralPath $soundSetCopy.Dir -Recurse -Force -ErrorAction SilentlyContinue }
            }
            Stop-LogGroup
            $mixErrors = @(Select-String -LiteralPath $log -Pattern '^@@mix error (.*)$' | ForEach-Object { $_.Matches[0].Groups[1].Value })
            if ($mixErrors) { Stop-GodotCi "Could not record the mix: $($mixErrors -join '; ')" 'audio-failed' }
            $lateExit = Get-LateExit $code 'the mix' 'the mix is kept'
            Set-JsonField lateExit $lateExit
            if ((-not $lateExit -and $code -ne 0) -or -not (Test-Path -LiteralPath $movie)) { Stop-GodotCi "Godot exited with $code while recording the mix; see $log" 'audio-failed' }
            # The measured frames only (Godot recorded one more).
            & ffmpeg -hide_banner -loglevel error -y -i $movie -vn -t ($frames / 60).ToString('0.######', [cultureinfo]::InvariantCulture) -c:a pcm_s16le $wav 2>&1 | ForEach-Object { Write-RunLog "$_" }
            if ($LASTEXITCODE -ne 0) { Stop-GodotCi "ffmpeg could not take the sound out of the recording" 'audio-failed' }
        } finally { Remove-Item -LiteralPath $recording -Recurse -Force -ErrorAction SilentlyContinue }
        $mixResult = [ordered]@{ file = $wav; scene = $(if ($Scene) { $Scene } else { 'main scene' }); gameArgs = @($GameArgs) } + (Measure-Loudness $wav)
        # Which scenes that sound came from (#472).
        $played = @(Get-MixScenes @(Get-Content -LiteralPath $log))
        $mixResult.scenes = $played
        $sceneWarning = Get-MixSceneWarning $played $Scene
        if ($sceneWarning) { $warnings.Add($sceneWarning) }
        $shortWarning = Get-MixShortWarning $mixResult.seconds ($frames / 60)
        if ($shortWarning) { $warnings.Add($shortWarning) }
        $declared = @($style.Levels | ForEach-Object { $_.over } | ForEach-Object { $_ })
        $buses = Measure-MixBuses @(Get-Content -LiteralPath $log) $(if ($declared.Count) { $declared } else { $script:MixOrder })
        $mixResult.buses = $buses.Buses
        $mixResult.order = $buses.Order
        $mixResult.windowMs = $buses.WindowMs
        # For listening (#358): the recording at matched loudness, the sound set and how far this run is from a baseline.
        $matched = Join-Path $ResultsDir 'mix-matched.wav'
        $mixResult.matched = $(if ($null -ne $mixResult.integratedLufs -and (ConvertTo-AudioMatched $wav $matched)) { $matched })
        $mixResult.soundSet = $(if ($soundSetCopy) { [ordered]@{ folder = $SoundSet; replaced = @($soundSetCopy.Replaced); added = @($soundSetCopy.Added) } })
        $mixResult.baseline = $(if ($baselineRun) { Compare-AudioMixBaseline $mixResult $baselineRun })
        foreach ($warning in $buses.Warnings) { $warnings.Add($warning) }
        # The players heard join the usage map: a static row is marked heard (its node path is the heard one without the
        # scene root), others are added, players made in code included. A stereo file one of them played in space is a
        # finding the static scan could not make.
        foreach ($heard in $buses.Players) {
            $stream = if ($heard.streamClass -in $script:SoundContainerTypes) { $heard.streamClass } elseif ($heard.streamClass -match '^AudioStream(WAV|OggVorbis|MP3)$') { 'file' } elseif ($heard.streamClass) { 'unknown' } else { $null }
            $tail = ($heard.node -split '/', 2)[-1]
            $static = @($usage.Map.players | Where-Object { -not $_.Contains('heard') -and ($_.node -eq $heard.node -or $_.node -eq $tail) -and $_.bus -eq $heard.bus -and (@($_.files) -join ',') -eq (@($heard.files) -join ',') })
            if ($static.Count) { foreach ($row in $static) { $row.heardAs = $heard.node } ; continue }
            $usage.Map.players += , ([ordered]@{ scene = $null; node = $heard.node; line = $null; type = $heard.type; positional = $heard.type -ne 'AudioStreamPlayer'
                bus = $heard.bus; stream = $stream; files = @($heard.files); heard = $true })
            if ($heard.type -eq 'AudioStreamPlayer') { continue }
            foreach ($f in $heard.files) {
                $asset = @($assets | Where-Object file -eq $f)
                $import = Read-SoundImport $project $f
                if ($asset.Count -and $asset[0].channels -eq 2 -and -not ($import -and $import.forceMono) -and
                    -not @($warnings | Where-Object { $_.Contains('rule') -and $_['rule'] -eq 'positional-stereo' -and $_['file'] -eq $f }).Count) {
                    $warnings.Add([ordered]@{ file = $f; rule = 'positional-stereo'; message = "is stereo and was heard played in space by $($heard.node) ($($heard.type)) in the mix: Godot pans only a mono source; import it with Force Mono or save it mono" })
                }
            }
        }
        foreach ($entry in $usage.Map.files) {
            $users = @($usage.Map.players | Where-Object { @($_.files) -contains $entry.file })
            $entry.players = $users.Count
            $entry.positional = @($users | Where-Object { $_.positional }).Count -gt 0
        }
        $usage.Map.note = 'Static, and with -Mix the players heard while the game ran (heard: true; heardAs on a static row): players made in code that did not play are not here.'
        $usage.Map | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $usageFile -Encoding utf8
    }

    # The style checks, then what sound.json turns off or excepts. In a declared family the golden take and familySpreadDb
    # judge the level, so the kit's own take-level check stands down there.
    foreach ($warning in (Test-SoundStyle $project $assets $style $soundConfig.Config)) { $warnings.Add($warning) }
    $kept = @(foreach ($warning in $warnings) {
        $rule = if ($warning.Contains('rule')) { $warning['rule'] } else { '' }
        if ($soundConfig.Config.checks.Contains($rule) -and $soundConfig.Config.checks[$rule] -eq $false) { continue }
        if ($soundConfig.Config.exceptions.Contains($rule) -and (Test-SoundGlob $warning['file'] @($soundConfig.Config.exceptions[$rule]))) { continue }
        if ($rule -in 'take-level', 'tone' -and (Get-SoundFamily $warning['file'] $style.Families)) { continue }
        $warning
    })
    $warnings = [System.Collections.Generic.List[object]]::new()
    foreach ($warning in $kept) { $warnings.Add($warning) }
    $strictness = Get-SoundStrictness $Info $soundConfig.Config

    $result = [ordered]@{
        targetLufs = $TargetLufs; toleranceLu = $toleranceLu; truePeakMaxDbtp = $truePeakMax; onsetMaxMs = $MaxOnsetMs
        style = [ordered]@{ source = $style.Source; config = $soundConfig.Config.present; pillars = @($style.Pillars); never = @($style.Never)
            levels = @($style.Levels).Count; families = @($style.Families).Count; cues = @($style.Cues).Count; problems = @($styleProblems)
            strict = $strictness.Strict; strictSource = $strictness.Source }
        files = $assets; warnings = @($warnings); mix = $mixResult; csv = Join-Path $ResultsDir 'loudness.csv'
        usage = [ordered]@{ file = $usageFile; players = @($usage.Map.players).Count; containers = @($usage.Map.containers).Count }
    }
    $result | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $ResultsDir 'audio.json') -Encoding utf8
    Set-JsonField audio $result

    $byCategory = @($assets | Group-Object { $_.category } | ForEach-Object { "$($_.Count) $($_.Name)" })
    Write-CiLog "$($assets.Count) sound file(s)$(if ($byCategory) { ": $($byCategory -join ', ')" }); loudness.csv in $ResultsDir"
    foreach ($warning in $warnings) { Write-CiLog "  $($warning.file): $($warning.message)" }
    # After the audio lock the warnings fail the run (#357), but for the advisory rules, and so do entries that could not
    # be read (each turns a check off); the mix's own failures come first.
    $failOnWarnings = {
        $binding = @($warnings | Where-Object { $_['rule'] -notin $script:SoundAdvisoryRules })
        if ($strictness.Strict -and ($binding.Count -or $styleProblems.Count)) {
            Stop-GodotCi "$($binding.Count) sound warning(s) and $($styleProblems.Count) unreadable STYLE.md or sound.json entr$(if ($styleProblems.Count -eq 1) { 'y' } else { 'ies' }) after the audio lock ($($strictness.Source)): fix them, or keep a warning with sound.json ""exceptions""" 'audio-style'
        }
    }
    if (-not $mixResult) { & $failOnWarnings; return }

    if ($mixResult.soundSet -and @($mixResult.soundSet.added).Count) { Write-CiLog "WARN: the sound set adds files the game does not have, so nothing plays them: $(@($mixResult.soundSet.added) -join ', ')" }
    if ($mixResult.baseline) { Write-CiLog "Against $($mixResult.baseline.file): $($mixResult.baseline.windows) windows, median $($mixResult.baseline.medianDiffDb) dB apart, 95% within $($mixResult.baseline.p95DiffDb) dB; $($mixResult.baseline.changedPercent)% of windows more than 1 dB apart, at most $($mixResult.baseline.maxDiffDb) dB; $(if ($mixResult.baseline.same) { 'the same mix' } elseif ($mixResult.baseline.windowMs -ne $mixResult.baseline.baselineWindowMs -or $mixResult.baseline.windows -eq 0) { 'not comparable (other windows or lengths)' } else { 'a different mix' })" }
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
    & $failOnWarnings
}
