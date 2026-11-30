# Where each sound is used, and the import settings that go with that use (#355, docs/audio.md). A static read of the
# project's scenes and resources (.tscn, .tres outside addons/ and tests/), run by `audio`:
#   players       AudioStreamPlayer, AudioStreamPlayer2D and AudioStreamPlayer3D nodes: scene, node, type, bus, the stream
#                 they play and the sound files under it
#   containers    AudioStreamRandomizer (streams, random_pitch, random_volume_offset_db), AudioStreamPlaylist and
#                 AudioStreamSynchronized (streams), AudioStreamInteractive (clips and transitions), as sub-resources or
#                 .tres files, followed through to the sound files they hold
# Players, streams and randomizers made in code are not seen. After the audio lock (#357) the findings fail the run like
# audio's others, except repeat-no-randomizer and loop-not-marked, which code the scan cannot see may answer.
# The checks (warnings, each with a rule name):
#   import-normalize     a WAV imported with edit/normalize: every file brought to the same peak, the loudness order lost
#   positional-stereo    a stereo file played by a 2D or 3D player without force/mono (Godot pans a mono source; a stereo
#                        one keeps its own image and only gets quieter with distance)
#   loop-not-marked      an ambience file that is not imported as a loop, or a music file over 20 s that is neither a loop
#                        nor in a playlist or an interactive stream (it stops, unless the game restarts it)
#   interactive-timing   a clip that a NextBeat or NextBar transition leaves from, without bpm and beat_count (WAV has none:
#                        such a transition switches at once)
#   randomizer-few       a randomizer with fewer than $script:SoundMinVariations streams
#   randomizer-spread    random_pitch over $script:SoundMaxRandomPitch or random_volume_offset_db over $script:SoundMaxRandomVolumeDb
#   repeat-no-randomizer a player of a sound that repeats (its node or file named like a footstep, hit, impact, pickup, coin,
#                        jump, land, shot or swing) that plays one file, not a randomizer
$script:SoundPlayerTypes = 'AudioStreamPlayer', 'AudioStreamPlayer2D', 'AudioStreamPlayer3D'
$script:SoundContainerTypes = 'AudioStreamRandomizer', 'AudioStreamPlaylist', 'AudioStreamSynchronized', 'AudioStreamInteractive'
$script:SoundMinVariations = 3
$script:SoundMaxRandomPitch = 1.2
$script:SoundMaxRandomVolumeDb = 6
$script:SoundMinUnloopedMusicSeconds = 20
# Whole words of a node or file name (split at non-letters and camelCase): Noise is not "hit", island_theme not "land".
$script:SoundRepeatWords = 'footstep', 'footsteps', 'step', 'steps', 'hit', 'hits', 'impact', 'pickup', 'coin', 'jump', 'land', 'landing', 'shot', 'shoot', 'swing', 'punch', 'slash'
function Test-SoundRepeatName([string]$Text) {
    $words = @(($Text -creplace '([a-z])([A-Z])', '$1 $2') -split '[^A-Za-z]+' | Where-Object { $_ } | ForEach-Object { $_.ToLowerInvariant() })
    return [bool]@($words | Where-Object { $script:SoundRepeatWords -contains $_ }).Count
}

# One scene or resource: its ext_resources (id to path), its audio sub-resources and its resource section, and its players.
function Read-SoundResourceFile([string]$FullName, [string]$Path) {
    $ext = @{}
    $subs = @{}
    $players = [System.Collections.Generic.List[object]]::new()
    $section = $null
    $lineNumber = 0
    foreach ($line in [System.IO.File]::ReadLines($FullName)) {
        $lineNumber++
        if ($line -match '^\[ext_resource [^\]]*\bpath="(?<path>[^"]+)"[^\]]*\bid="(?<id>[^"]+)"' -or
            $line -match '^\[ext_resource [^\]]*\bid="(?<id>[^"]+)"[^\]]*\bpath="(?<path>[^"]+)"') {
            $ext[$Matches['id']] = $Matches['path']
            $section = $null
            continue
        }
        if ($line -match '^\[(?<kind>sub_resource|resource|gd_resource|node)\b(?<attrs>[^\]]*)\]') {
            $attrs = $Matches['attrs']
            $kind = $Matches['kind']
            $type = if ($attrs -match '\btype="(?<t>[^"]+)"') { $Matches['t'] } else { $null }
            $section = $null
            switch ($kind) {
                'gd_resource' { $script:SoundFileType = $type }
                'resource' {
                    if ($script:SoundFileType -in $script:SoundContainerTypes) {
                        $section = @{ Kind = 'container'; Type = $script:SoundFileType; Key = ''; Props = [ordered]@{}; Line = $lineNumber }
                        $subs[''] = $section
                    }
                }
                'sub_resource' {
                    if ($type -in $script:SoundContainerTypes -and $attrs -match '\bid="(?<id>[^"]+)"') {
                        $section = @{ Kind = 'container'; Type = $type; Key = $Matches['id']; Props = [ordered]@{}; Line = $lineNumber }
                        $subs[$Matches['id']] = $section
                    }
                }
                'node' {
                    if ($type -in $script:SoundPlayerTypes) {
                        $name = if ($attrs -match '\bname="(?<n>[^"]+)"') { $Matches['n'] } else { '?' }
                        $parent = if ($attrs -match '\bparent="(?<p>[^"]*)"') { $Matches['p'] } else { $null }
                        $nodePath = if ($null -eq $parent) { $name } elseif ($parent -eq '.') { $name } else { "$parent/$name" }
                        $section = @{ Kind = 'player'; Type = $type; Node = $nodePath; Props = [ordered]@{}; Line = $lineNumber }
                        $players.Add($section)
                    }
                }
            }
            continue
        }
        if ($line -match '^\[') { $section = $null; continue }
        if ($null -ne $section -and $line -match '^(?<key>[A-Za-z_][\w/]*) = (?<value>.*)$') {
            $section.Props[$Matches['key']] = $Matches['value']
        } elseif ($null -ne $section -and $section.Props.Contains('_transitions') -and @($section.Props.Keys)[-1] -eq '_transitions') {
            # _transitions spans lines: keep them with the key.
            $section.Props['_transitions'] += "`n$line"
        }
    }
    $script:SoundFileType = $null
    return @{ Path = $Path; Ext = $ext; Subs = $subs; Players = @($players); Listed = $true }
}

# A reference (ExtResource("id"), SubResource("id")) in a file, resolved to the sound files under it. $Files is the table of
# read .tres files by res:// path, $Seen guards against cycles. Returns @{ Files; Containers } (containers met on the way).
function Resolve-SoundReference($File, [string]$Value, $Files, $Seen) {
    $result = @{ Files = [System.Collections.Generic.List[string]]::new(); Containers = [System.Collections.Generic.List[object]]::new() }
    if ($Value -match '^ExtResource\("(?<id>[^"]+)"\)') {
        $path = $File.Ext[$Matches['id']]
        if (-not $path) { return $result }
        if ($path -match '\.(tres|res)$') {
            if ($Files.ContainsKey($path) -and $Files[$path].Subs.ContainsKey('') -and -not $Seen.Contains("$path#")) {
                $null = $Seen.Add("$path#")
                $inner = Resolve-SoundContainer $Files[$path] '' $Files $Seen
                $result.Files.AddRange($inner.Files); $result.Containers.AddRange($inner.Containers)
            }
        } elseif ($path -match '(?i)\.(wav|ogg|mp3)$') {
            $result.Files.Add($path)
        }
    } elseif ($Value -match '^SubResource\("(?<id>[^"]+)"\)' -and $File.Subs.ContainsKey($Matches['id']) -and -not $Seen.Contains("$($File.Path)#$($Matches['id'])")) {
        $null = $Seen.Add("$($File.Path)#$($Matches['id'])")
        $inner = Resolve-SoundContainer $File $Matches['id'] $Files $Seen
        $result.Files.AddRange($inner.Files); $result.Containers.AddRange($inner.Containers)
    }
    return $result
}

# A container (sub-resource $Key of $File, or its resource section for ''): its streams resolved, and a record of it.
function Resolve-SoundContainer($File, [string]$Key, $Files, $Seen) {
    $section = $File.Subs[$Key]
    $result = @{ Files = [System.Collections.Generic.List[string]]::new(); Containers = [System.Collections.Generic.List[object]]::new() }
    $streams = [System.Collections.Generic.List[object]]::new()
    foreach ($prop in $section.Props.Keys) {
        # Randomizer and synchronized: stream_<n>/stream; playlist: stream_<n>; interactive: clip_<n>/stream.
        if ($prop -match '^(stream_(?<n>\d+)(/stream)?|clip_(?<n>\d+)/stream)$') {
            $inner = Resolve-SoundReference $File $section.Props[$prop] $Files $Seen
            $streams.Add(@{ Index = [int]$Matches['n']; Files = @($inner.Files) })
            $result.Files.AddRange($inner.Files); $result.Containers.AddRange($inner.Containers)
        }
    }
    $number = { param([string]$Name, [double]$Default) $v = 0.0; if ($section.Props.Contains($Name) -and [double]::TryParse($section.Props[$Name], [System.Globalization.NumberStyles]::Float, [cultureinfo]::InvariantCulture, [ref]$v)) { $v } else { $Default } }
    $record = [ordered]@{
        file = $File.Path; id = $(if ($Key) { $Key } else { $null }); line = $section.Line; type = $section.Type
        # By number: Godot leaves out clip_<n>/stream for a clip with no stream, so position n is clip n, empty when unset.
        streams = @(for ($n = 0; $n -le $(if ($streams.Count) { [System.Linq.Enumerable]::Max([int[]]@($streams | ForEach-Object { $_.Index })) } else { -1 }); $n++) {
            , @($streams | Where-Object { $_.Index -eq $n } | ForEach-Object { $_.Files } | ForEach-Object { $_ })
        })
    }
    if ($section.Type -eq 'AudioStreamRandomizer') {
        $record.randomPitch = & $number 'random_pitch' 1.0
        $record.randomVolumeOffsetDb = & $number 'random_volume_offset_db' 0.0
    }
    if ($section.Type -eq 'AudioStreamInteractive') {
        # _transitions = { Vector2i(from, to): { "from_time": 0 Immediate, 1 NextBeat, 2 NextBar, 3 End, ... } }; -1 is any clip.
        $text = if ($section.Props.Contains('_transitions')) { $section.Props['_transitions'] } else { '' }
        $record.transitions = @([regex]::Matches($text, 'Vector2i\((?<from>-?\d+),\s*(?<to>-?\d+)\):\s*\{(?<body>[^}]*)\}') | ForEach-Object {
            $fromTime = if ($_.Groups['body'].Value -match '"from_time":\s*(?<t>\d+)') { [int]$Matches['t'] } else { 0 }
            [ordered]@{ from = [int]$_.Groups['from'].Value; to = [int]$_.Groups['to'].Value; fromTime = @('immediate', 'next-beat', 'next-bar', 'end')[[math]::Min($fromTime, 3)] }
        })
    }
    $result.Containers.Add($record)
    return $result
}

# The import settings of a sound file that the checks read, from <file>.import; $null without one.
function Read-SoundImport([string]$ProjectDir, [string]$ResPath) {
    $import = Join-Path $ProjectDir (($ResPath -replace '^res://', '') + '.import')
    if (-not (Test-Path -LiteralPath $import -PathType Leaf)) { return $null }
    $values = @{}
    foreach ($line in [System.IO.File]::ReadLines($import)) {
        if ($line -match '^(?<key>[\w/]+)=(?<value>.*)$') { $values[$Matches['key']] = $Matches['value'].Trim('"') }
    }
    $flag = { param([string]$Key) $values.ContainsKey($Key) -and $values[$Key] -eq 'true' }
    $int = { param([string]$Key) $v = 0; if ($values.ContainsKey($Key) -and [int]::TryParse($values[$Key], [ref]$v)) { $v } else { 0 } }
    $number = { param([string]$Key) $v = 0.0; if ($values.ContainsKey($Key) -and [double]::TryParse($values[$Key], [System.Globalization.NumberStyles]::Float, [cultureinfo]::InvariantCulture, [ref]$v)) { $v } else { 0.0 } }
    return [ordered]@{
        normalize = & $flag 'edit/normalize'
        forceMono = & $flag 'force/mono'
        loop = ((& $int 'edit/loop_mode') -in 2, 3, 4) -or (& $flag 'loop')
        bpm = & $number 'bpm'
        beatCount = & $int 'beat_count'
        barBeats = & $int 'bar_beats'
    }
}

# The map and its findings. $Assets are audio's files[] (file, category, channels, seconds). Returns @{ Map; Warnings }.
# $Families are STYLE.md's sound families (#357): a randomizer whose takes all belong to one family is held to its Takes,
# Pitch and Volume instead of the defaults.
function Get-SoundUsage([string]$ProjectDir, $Assets, $Families = @()) {
    $read = @{}
    foreach ($pattern in '*.tscn', '*.tres') {
        foreach ($item in Find-ProjectFiles -Root $ProjectDir -Filter $pattern) {
            $path = ConvertTo-ResPath $ProjectDir $item.FullName
            if ($path -match '^res://tests/') { continue }
            # An add-on's streams are followed when the game plays them, but its own scenes and resources are not listed.
            $read[$path] = Read-SoundResourceFile $item.FullName $path
            $read[$path].Listed = $path -notmatch '^res://addons/'
        }
    }
    $players = [System.Collections.Generic.List[object]]::new()
    $containers = [System.Collections.Generic.List[object]]::new()
    $playlisted = [System.Collections.Generic.HashSet[string]]::new()
    foreach ($file in @($read.Values | Where-Object { $_.Listed })) {
        foreach ($player in $file.Players) {
            $stream = if ($player.Props.Contains('stream')) { $player.Props['stream'] } else { $null }
            $resolved = if ($stream) { Resolve-SoundReference $file $stream $read ([System.Collections.Generic.HashSet[string]]::new()) } else { $null }
            $bus = if ($player.Props.Contains('bus') -and $player.Props['bus'] -match '"(?<b>[^"]*)"') { $Matches['b'] } else { 'Master' }
            # One file: an ExtResource to a .wav, .ogg or .mp3. A .tres or .res that is not a container read here (a saved
            # AudioStreamWAV, a binary randomizer) is unknown.
            $direct = $stream -and $stream -match '^ExtResource\("(?<id>[^"]+)"\)' -and "$($file.Ext[$Matches['id']])" -match '(?i)\.(wav|ogg|mp3)$'
            $players.Add([ordered]@{
                scene = $file.Path; node = $player.Node; line = $player.Line; type = $player.Type
                positional = $player.Type -ne 'AudioStreamPlayer'; bus = $bus
                stream = $(if (-not $stream) { $null } elseif ($direct) { 'file' } elseif ($resolved -and $resolved.Containers.Count) { $resolved.Containers[$resolved.Containers.Count - 1].type } else { 'unknown' })
                files = @($(if ($resolved) { $resolved.Files | Sort-Object -Unique }))
            })
        }
        foreach ($key in $file.Subs.Keys) {
            $record = (Resolve-SoundContainer $file $key $read ([System.Collections.Generic.HashSet[string]]::new())).Containers
            $own = $record[$record.Count - 1]
            $containers.Add($own)
            if ($own.type -in 'AudioStreamPlaylist', 'AudioStreamInteractive') { foreach ($s in $own.streams) { foreach ($f in $s) { $null = $playlisted.Add($f) } } }
        }
    }

    $warnings = [System.Collections.Generic.List[object]]::new()
    $add = { param([string]$Rule, [string]$File, [string]$Message) $warnings.Add([ordered]@{ file = $File; rule = $Rule; message = $Message }) }
    $assetByFile = @{}
    foreach ($asset in $Assets) { $assetByFile[$asset.file] = $asset }
    $imports = @{}
    foreach ($asset in $Assets) { $imports[$asset.file] = Read-SoundImport $ProjectDir $asset.file }

    foreach ($asset in $Assets) {
        $import = $imports[$asset.file]
        if ($import -and $import.normalize) {
            & $add 'import-normalize' $asset.file 'is imported with Normalize on (edit/normalize): every sound brought to the same peak, so the levels set between them are lost; turn it off and set levels on the files and buses'
        }
        $loop = $import -and $import.loop
        if (-not $loop -and $asset.category -eq 'ambience') {
            & $add 'loop-not-marked' $asset.file 'is ambience but not imported as a loop (Loop Mode for WAV, Loop for Ogg): it stops when it ends'
        } elseif (-not $loop -and $asset.category -eq 'music' -and $null -ne $asset.seconds -and $asset.seconds -gt $script:SoundMinUnloopedMusicSeconds -and -not $playlisted.Contains($asset.file)) {
            & $add 'loop-not-marked' $asset.file "is music over $($script:SoundMinUnloopedMusicSeconds) s, not imported as a loop and in no playlist or interactive stream: it stops when it ends unless the game restarts it"
        }
    }
    # Positional players of stereo files.
    $reported = [System.Collections.Generic.HashSet[string]]::new()
    foreach ($player in $players) {
        if (-not $player.positional) { continue }
        foreach ($f in $player.files) {
            $asset = $assetByFile[$f]
            $import = $imports[$f]
            if ($asset -and $asset.channels -eq 2 -and -not ($import -and $import.forceMono) -and $reported.Add($f)) {
                & $add 'positional-stereo' $f "is stereo and played in space by $($player.scene) $($player.node) ($($player.type)): Godot pans only a mono source; import it with Force Mono or save it mono"
            }
        }
    }
    foreach ($container in $containers) {
        $where = "$($container.file)$(if ($container.id) { " $($container.id)" }):$($container.line)"
        if ($container.type -eq 'AudioStreamRandomizer') {
            $count = @($container.streams).Count
            $takes = @($container.streams | ForEach-Object { $_ } | Where-Object { $_ })
            $owners = @($takes | ForEach-Object { $f = Get-SoundFamily $_ $Families; if ($f) { $f.name } else { '' } } | Sort-Object -Unique)
            $family = if ($takes.Count -and $owners.Count -eq 1 -and $owners[0]) { @($Families | Where-Object { $_.name -eq $owners[0] })[0] } else { $null }
            $minTakes = if ($family -and $null -ne $family.takes) { $family.takes } else { $script:SoundMinVariations }
            $maxPitch = if ($family -and $null -ne $family.pitch) { $family.pitch } else { $script:SoundMaxRandomPitch }
            $maxVolume = if ($family -and $null -ne $family.volume) { $family.volume } else { $script:SoundMaxRandomVolumeDb }
            $whose = if ($family) { " (the $($family.name) family, STYLE.md line $($family.line))" } else { '' }
            if ($count -lt $minTakes) {
                & $add 'randomizer-few' $container.file "$where is an AudioStreamRandomizer with $count stream(s): fewer than $($minTakes)$whose, the repeat is still heard"
            }
            if ($container.randomPitch -gt $maxPitch) {
                & $add 'randomizer-spread' $container.file "$where varies pitch up to x$($container.randomPitch), over x$($maxPitch)$($whose): the takes stop sounding like one sound"
            }
            if ($container.randomVolumeOffsetDb -gt $maxVolume) {
                & $add 'randomizer-spread' $container.file "$where varies volume by up to $($container.randomVolumeOffsetDb) dB, over $($maxVolume) dB$($whose): some plays drop out of the mix"
            }
        }
        if ($container.type -eq 'AudioStreamInteractive') {
            $timed = @($container.transitions | Where-Object { $_.fromTime -in 'next-beat', 'next-bar' })
            $streams = @($container.streams)
            $sources = @(foreach ($t in $timed) { if ($t.from -lt 0) { for ($n = 0; $n -lt $streams.Count; $n++) { $n } } else { $t.from } }) | Sort-Object -Unique
            foreach ($index in $sources) {
                if ($index -ge $streams.Count) { continue }
                foreach ($f in @($streams[$index])) {
                    $import = $imports[$f]
                    $why = if ($f -match '(?i)\.wav$') { 'a WAV carries no tempo' } elseif (-not $import) { 'it has no .import file yet' } elseif ($import.bpm -le 0 -or $import.beatCount -le 0) { "its import has bpm $($import.bpm) and beat_count $($import.beatCount)" } else { $null }
                    if ($why) {
                        & $add 'interactive-timing' $f "is clip $index of $where, which a NextBeat or NextBar transition leaves from, but $($why): the switch happens at once; use Ogg and set BPM, Beat Count and Bar Beats in the Import dock"
                    }
                }
            }
        }
    }
    foreach ($player in $players) {
        $names = "$($player.node) $(@($player.files | ForEach-Object { [System.IO.Path]::GetFileNameWithoutExtension($_) }) -join ' ')"
        if ($player.stream -eq 'file' -and (Test-SoundRepeatName $names)) {
            & $add 'repeat-no-randomizer' $player.scene "$($player.scene):$($player.line) $($player.node) plays one file ($(@($player.files) -join ', ')) for a sound that repeats: put the takes in an AudioStreamRandomizer (or ignore this if the game picks them in code)"
        }
    }

    $map = [ordered]@{
        note = 'Static: players, streams and randomizers made in code are not here.'
        players = @($players); containers = @($containers)
        files = @(foreach ($asset in $Assets) {
            $users = @($players | Where-Object { $_.files -contains $asset.file })
            [ordered]@{ file = $asset.file; players = $users.Count; positional = @($users | Where-Object positional).Count -gt 0; import = $imports[$asset.file] }
        })
    }
    return @{ Map = $map; Warnings = @($warnings) }
}
