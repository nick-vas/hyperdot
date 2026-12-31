#!/usr/bin/env pwsh
# Self-test of `audio` and doctor's bus check on tests/audio-fixture. The sounds are generated here with ffmpeg at known
# loudness, so nothing binary is committed. -Mix also records the game's mix (needs Godot and a display).
param([switch]$Mix)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$ci = Join-Path $root 'ci/godot/hyperdot.ps1'
$game = Join-Path ([System.IO.Path]::GetTempPath()) "audio-fixture-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
Copy-Item -Recurse (Join-Path $PSScriptRoot 'audio-fixture') $game
$failures = @()

# Pink noise normalised to a loudness, or a tone at a peak level, as mono 44.1 kHz WAV.
function New-Sound([string]$Path, [double]$Seconds, [string]$Filter, [string]$Source = 'anoisesrc=color=pink:seed=7', [int]$Channels = 1) {
    New-Item -ItemType Directory -Force (Split-Path (Join-Path $game $Path)) | Out-Null
    & ffmpeg -hide_banner -loglevel error -y -f lavfi -i "$($Source):duration=$Seconds" -af $Filter -ar 44100 -ac $Channels (Join-Path $game $Path)
    if ($LASTEXITCODE) { throw "ffmpeg could not make $Path" }
}
New-Sound 'music/theme.wav' 8 'loudnorm=I=-27:TP=-6:LRA=7,volume=0dB'
foreach ($n in 1..3) { New-Sound "voice/line$n.wav" 3 'loudnorm=I=-24:TP=-6:LRA=7' "anoisesrc=color=pink:seed=$n" }
New-Sound 'voice/shout.wav' 3 'loudnorm=I=-14:TP=-2:LRA=7' 'anoisesrc=color=pink:seed=9'
# ffmpeg's sine is at -18 dBFS; +17.5 dB puts its peak at about -0.5 dBFS.
New-Sound 'sfx/hit.wav' 0.5 'volume=17.5dB' 'sine=frequency=1000:sample_rate=44100'
# Onset: a click that starts on its hit and decays, a jump that fades in over 150 ms, a UI sound after 100 ms of silence.
New-Sound 'ui/click.wav' 0.2 'afade=t=out:d=0.2,volume=-12dB'
New-Sound 'sfx/jump_fade.wav' 0.5 'afade=t=in:d=0.15,volume=-12dB'
New-Sound 'ui/confirm_late.wav' 0.4 'adelay=100' 'sine=frequency=1000:sample_rate=44100'
# Hygiene (#354): five footsteps of which one is brighter; hits of which one has baked reverb, one hiss, one a DC offset;
# a bass-only rumble; a stereo bed whose channels cancel in mono; a loop that fades out but starts at full level.
foreach ($n in 1..3) { New-Sound "sfx/steps/step$n.wav" 0.15 'afade=t=out:d=0.15:curve=exp,volume=-12dB' "anoisesrc=color=pink:seed=$(20 + $n)" }
# A linear fade (Audacity's default) keeps falling to the end: no steady floor, so not hiss.
New-Sound 'sfx/steps/step4.wav' 0.15 'afade=t=out:d=0.15,volume=-19dB' 'anoisesrc=color=pink:seed=24'
New-Sound 'sfx/steps/step5.wav' 0.15 'highpass=f=3000:poles=2,afade=t=out:d=0.15:curve=exp,volume=-2dB' 'anoisesrc=color=pink:seed=25'
foreach ($n in 1..4) { New-Sound "sfx/hits/hit$n.wav" 0.4 'afade=t=out:d=0.4:curve=exp,volume=-12dB' "anoisesrc=color=pink:seed=$(30 + $n)" }
New-Sound 'sfx/hits/hit5.wav' 0.4 'afade=t=out:d=0.4:curve=exp,volume=-12dB,apad=pad_dur=2,aecho=0.8:0.8:180|370|560|750|940:0.7|0.6|0.5|0.4|0.3' 'anoisesrc=color=pink:seed=35'
New-Sound 'sfx/hits/hit6.wav' 0.4 'afade=t=out:d=0.4:curve=exp,volume=-12dB,aeval=val(0)+0.006*(random(1)*2-1):c=same' 'anoisesrc=color=pink:seed=36'
New-Sound 'sfx/hits/hit7.wav' 0.4 'afade=t=out:d=0.4:curve=exp,volume=-12dB,aeval=val(0)+0.1:c=same' 'anoisesrc=color=pink:seed=37'
New-Sound 'sfx/rumble/rumble.wav' 0.4 'afade=t=out:d=0.4,volume=10dB' 'sine=frequency=60:sample_rate=44100'
New-Sound 'ambience/wide.wav' 2 'pan=stereo|c0=c0|c1=-1*c0,volume=-12dB' 'anoisesrc=color=pink:seed=40' -Channels 2
New-Sound 'ambience/rain_loop.wav' 2 'afade=t=out:st=1.4:d=0.6,volume=-12dB' 'anoisesrc=color=pink:seed=41'
Set-Content -LiteralPath (Join-Path $game 'ambience/rain_loop.wav.import') -Value @('[remap]', '', 'importer="wav"', 'type="AudioStreamWAV"', '', '[params]', '', 'edit/loop_mode=2')
# A music loop that starts on its beat and decays into the wrap is how music loops are made: no seam warning. Pitched UI
# blips are a set, not takes of one sound: not brighter or duller than each other.
New-Sound 'music/drums_loop.wav' 2 'afade=t=out:d=2:curve=exp,volume=-6dB' 'anoisesrc=color=pink:seed=42'
Set-Content -LiteralPath (Join-Path $game 'music/drums_loop.wav.import') -Value @('[params]', '', 'edit/loop_mode=2')
foreach ($blip in @(@('back', 700), @('cancel', 900), @('confirm', 1200), @('select', 1600))) { New-Sound "ui/blips/$($blip[0]).wav" 0.08 'afade=t=out:d=0.08,volume=-12dB' "sine=frequency=$($blip[1]):sample_rate=44100" }

# Sound usage (#355): a level with players and an interactive music stream, and a normalised voice line.
Set-Content -LiteralPath (Join-Path $game 'usage.tscn') -Value @(
    '[gd_scene format=3]', '',
    '[ext_resource type="AudioStream" path="res://sfx/steps/step1.wav" id="1_a"]',
    '[ext_resource type="AudioStream" path="res://sfx/steps/step2.wav" id="2_b"]',
    '[ext_resource type="AudioStream" path="res://sfx/steps/step3.wav" id="3_c"]',
    '[ext_resource type="AudioStream" path="res://ambience/wide.wav" id="4_d"]',
    '[ext_resource type="AudioStreamInteractive" path="res://music/score.tres" id="5_e"]',
    '[ext_resource type="AudioStream" path="res://ui/click.wav" id="6_f"]',
    '[ext_resource type="AudioStreamRandomizer" path="res://addons/pack/steps.tres" id="7_g"]', '',
    '[sub_resource type="AudioStreamRandomizer" id="AudioStreamRandomizer_few"]', 'random_pitch = 1.5', 'streams_count = 2',
    'stream_0/stream = ExtResource("1_a")', 'stream_1/stream = ExtResource("2_b")', '',
    '[sub_resource type="AudioStreamRandomizer" id="AudioStreamRandomizer_good"]', 'random_pitch = 1.1', 'streams_count = 3',
    'stream_0/stream = ExtResource("1_a")', 'stream_1/stream = ExtResource("2_b")', 'stream_2/stream = ExtResource("3_c")', '',
    '[node name="Level" type="Node2D"]', '',
    '[node name="Footstep" type="AudioStreamPlayer2D" parent="."]', 'stream = ExtResource("1_a")', 'bus = &"SFX"', '',
    '[node name="Wind" type="AudioStreamPlayer3D" parent="."]', 'stream = ExtResource("4_d")', '',
    '[node name="Few" type="AudioStreamPlayer" parent="."]', 'stream = SubResource("AudioStreamRandomizer_few")', '',
    '[node name="Steps" type="AudioStreamPlayer2D" parent="."]', 'stream = SubResource("AudioStreamRandomizer_good")', '',
    '[node name="Door" type="AudioStreamPlayer2D" parent="."]', 'stream = ExtResource("6_f")', '',
    '[node name="Music" type="AudioStreamPlayer" parent="."]', 'stream = ExtResource("5_e")', 'bus = &"Music"', '',
    '[node name="Island" type="AudioStreamPlayer2D" parent="."]', 'stream = ExtResource("6_f")', '',
    '[node name="Footsteps" type="AudioStreamPlayer3D" parent="Island"]', 'stream = ExtResource("7_g")')
New-Item -ItemType Directory -Force (Join-Path $game 'addons/pack') | Out-Null
Set-Content -LiteralPath (Join-Path $game 'addons/pack/steps.tres') -Value @('[gd_resource type="AudioStreamRandomizer" format=3]', '',
    '[ext_resource type="AudioStream" path="res://sfx/steps/step1.wav" id="1"]', '[ext_resource type="AudioStream" path="res://sfx/steps/step2.wav" id="2"]',
    '[ext_resource type="AudioStream" path="res://sfx/steps/step3.wav" id="3"]', '', '[resource]', 'streams_count = 3',
    'stream_0/stream = ExtResource("1")', 'stream_1/stream = ExtResource("2")', 'stream_2/stream = ExtResource("3")')
Set-Content -LiteralPath (Join-Path $game 'music/score.tres') -Value @(
    '[gd_resource type="AudioStreamInteractive" format=3]', '',
    '[ext_resource type="AudioStream" path="res://music/theme.wav" id="1_x"]',
    '[ext_resource type="AudioStream" path="res://music/drums_loop.wav" id="2_y"]', '',
    '[resource]', 'clip_count = 3', 'clip_0/name = &"calm"', 'clip_0/stream = ExtResource("2_y")', 'clip_1/name = &"unset"', 'clip_2/name = &"fight"',
    'clip_2/stream = ExtResource("1_x")', '_transitions = {', 'Vector2i(-1, 0): {', '"fade_beats": 1.0,', '"fade_mode": 3,', '"from_time": 0,', '"to_time": 1', '},',
    'Vector2i(2, 0): {', '"fade_beats": 1.0,', '"fade_mode": 3,', '"from_time": 2,', '"to_time": 1', '}', '}')
Set-Content -LiteralPath (Join-Path $game 'sfx/jump_fade.wav.import') -Value @('[params]', '', 'edit/normalize=true', 'edit/loop_mode=0')

function Invoke-Kit([string[]]$Arguments) {
    $out = & pwsh -NoProfile -NonInteractive -File $ci @Arguments -Json -Project $game 2>$null
    return ($out -join "`n") | ConvertFrom-Json
}

# Files: categories from folders, the clipping effect, and the one voice line far from the others.
$d = Invoke-Kit @('audio', '-Results', (Join-Path $game 'audio-results'))
if (-not $d.ok) { $failures += "audio failed: $($d.error.message)" }
else {
    $categories = (@($d.audio.files | Where-Object { $_.file -notmatch '/(steps|hits|rumble|blips)/|ambience/|drums_loop' } | ForEach-Object { "$($_.file)=$($_.category)" }) | Sort-Object) -join ' '
    if ($categories -ne 'res://music/theme.wav=music res://sfx/hit.wav=sfx res://sfx/jump_fade.wav=sfx res://ui/click.wav=ui res://ui/confirm_late.wav=ui res://voice/line1.wav=voice res://voice/line2.wav=voice res://voice/line3.wav=voice res://voice/shout.wav=voice') {
        $failures += "categories: $categories"
    }
    $warned = @($d.audio.warnings | ForEach-Object { "$($_.file): $($_.message)" })
    if (-not ($warned -match '^res://sfx/hit\.wav: peaks at')) { $failures += "no clipping warning for hit.wav: $($warned -join ' | ')" }
    if (-not ($warned -match '^res://voice/shout\.wav: [\d.]+ LU louder')) { $failures += "no loudness warning for shout.wav: $($warned -join ' | ')" }
    if ($warned -match 'line\d') { $failures += "a consistent voice line was flagged: $($warned -join ' | ')" }
    $line = @($d.audio.files | Where-Object file -eq 'res://voice/line1.wav')[0]
    if ([math]::Abs($line.integratedLufs + 24) -gt 1) { $failures += "line1 measured $($line.integratedLufs) LUFS, generated at -24" }
    # Onset: the late and the faded action sounds are warned about; the ones that start on their hit are not.
    $onset = @{}
    foreach ($file in $d.audio.files) {
        $property = $file.PSObject.Properties['onsetMs']
        $onset[$file.file -replace '^res://'] = if ($property) { $property.Value } else { 'missing' }
    }
    $onsets = (@($onset.Keys | Sort-Object | ForEach-Object { "$_=$($onset[$_])" })) -join ' '
    foreach ($late in 'sfx/jump_fade', 'ui/confirm_late') {
        if (-not ($warned -match "^res://$late\.wav: starts \d+ ms late")) { $failures += "no onset warning for $late.wav: $onsets" }
    }
    if ($warned -match '(hit|click)\.wav: starts') { $failures += "a sound that starts on its hit was flagged: $($warned -join ' | ')" }
    if ($onset['sfx/hit.wav'] -ne 0 -or $onset['ui/click.wav'] -ne 0) { $failures += "hit.wav and click.wav start at once, measured: $onsets" }
    if ($onset['ui/confirm_late.wav'] -ne 100) { $failures += "confirm_late.wav starts after 100 ms of silence, measured: $onsets" }
    $fade = $onset['sfx/jump_fade.wav']
    if ($fade -isnot [ValueType] -or $fade -lt 30 -or $fade -gt 100) { $failures += "jump_fade.wav fades in over 150 ms, measured: $onsets" }
    if (-not $d.audio.PSObject.Properties['onsetMaxMs'] -or $d.audio.onsetMaxMs -ne 20) { $failures += 'audio.onsetMaxMs should be 20' }

    # Hygiene (#354): each odd file is named, and only by its own problem.
    $expected = [ordered]@{
        'sfx/steps/step5.wav' = "is brighter than the other 4 'step' takes in sfx/steps"
        'sfx/hits/hit5.wav' = 'rings on for \d+ ms after its peak'
        'sfx/hits/hit6.wav' = 'has a noise floor of'
        'sfx/hits/hit7.wav' = 'has a DC offset of 0\.1'
        'sfx/rumble/rumble.wav' = 'loses [\d.]+ dB without its content under 300 Hz'
        'ambience/wide.wav' = 'loses [\d.]+ dB when its channels are summed to mono'
        'ambience/rain_loop.wav' = 'loops, and its level jumps'
        'sfx/hit.wav' = 'ends only [\d.]+ dB under its loudest'
    }
    foreach ($file in $expected.Keys) {
        if (-not ($warned -match "^res://$([regex]::Escape($file)): $($expected[$file])")) { $failures += "no '$($expected[$file])' warning for $($file): $(@($warned -match [regex]::Escape($file)) -join ' | ')" }
    }
    foreach ($clean in 'sfx/steps/step[1-4]', 'sfx/hits/hit[1-4]', 'ui/click', 'ui/blips/\w+', 'music/drums_loop') {
        $noisy = @($warned -match "^res://$($clean)\.wav: ")
        if ($noisy) { $failures += "a clean sound was flagged: $($noisy -join ' | ')" }
    }
    $wide = @($d.audio.files | Where-Object file -eq 'res://ambience/wide.wav')[0]
    $step = @($d.audio.files | Where-Object file -eq 'res://sfx/steps/step1.wav')[0]
    if ($wide.channels -ne 2 -or $wide.sampleRate -ne 44100 -or $wide.bits -ne 16 -or $null -ne $step.monoLossDb -or $null -eq $step.shortLevelDb -or $null -eq $step.centroidHz) {
        $failures += "format, shortLevelDb, centroidHz and monoLossDb (stereo only): $($wide | ConvertTo-Json -Depth 4 -Compress) / $($step | ConvertTo-Json -Depth 4 -Compress)"
    }
    # Sound usage (#355): each rule once, on the file or resource it is about; the good randomizer and the Door are clean.
    $usageRules = 'import-normalize', 'positional-stereo', 'loop-not-marked', 'interactive-timing', 'randomizer-few', 'randomizer-spread', 'repeat-no-randomizer'
    $rules = @($d.audio.warnings | Where-Object { $_.rule -in $usageRules } | ForEach-Object { "$($_.rule) $($_.file -replace '^res://')" }) | Sort-Object
    $want = @('import-normalize sfx/jump_fade.wav', 'interactive-timing music/theme.wav', 'loop-not-marked ambience/wide.wav', 'positional-stereo ambience/wide.wav',
        'randomizer-few usage.tscn', 'randomizer-spread usage.tscn', 'repeat-no-randomizer usage.tscn', 'repeat-no-randomizer loud.tscn') | Sort-Object
    if (($rules -join ' | ') -ne ($want -join ' | ')) { $failures += "sound usage rules: got $($rules -join ' | ')" }
    if (@($d.audio.warnings | Where-Object { $_.message -match 'Door|Island|Footsteps|AudioStreamRandomizer_good|addons/' }).Count) { $failures += "the good randomizer, the Door, the Island (not a 'land') or an add-on's randomizer was flagged: $(@($d.audio.warnings.message) -match 'Door|Island|Footsteps|_good|addons/' -join ' | ')" }
    if (-not @($d.audio.warnings | Where-Object { $_.message -match '^is clip 2 of res://music/score\.tres' }).Count) { $failures += 'the clip after an empty one should be named clip 2' }
    $map = Get-Content -LiteralPath $d.audio.usage.file -Raw | ConvertFrom-Json
    $wind = @($map.players | Where-Object node -eq 'Wind')
    $music = @($map.players | Where-Object node -eq 'Music')
    if (@($map.players | Where-Object scene -eq 'res://usage.tscn').Count -ne 8 -or $wind.Count -ne 1 -or -not $wind[0].positional -or $music.Count -ne 1 -or $music[0].stream -ne 'AudioStreamInteractive' -or (@($music[0].files) -join ',') -ne 'res://music/drums_loop.wav,res://music/theme.wav') {
        $failures += "sound-usage.json: $($d.audio.usage | ConvertTo-Json -Depth 4 -Compress) / $($music | ConvertTo-Json -Depth 4 -Compress)"
    }
    $csv = @(Import-Csv -LiteralPath (Join-Path $game 'audio-results/loudness.csv'))
    if ($csv.Count -eq 0 -or -not ($csv[0].PSObject.Properties.Name -contains 'tailMs' -and $csv[0].PSObject.Properties.Name -contains 'centroidHz')) { $failures += "loudness.csv should have the new columns: $($csv[0].PSObject.Properties.Name -join ',')" }
}

# Without -Results the results go to audio-results, and the run log with them (it once went to test-results).
$work = "$game-cwd"
New-Item -ItemType Directory -Force $work | Out-Null
Push-Location $work
try { $d = Invoke-Kit @('audio') } finally { Pop-Location }
$expectedLog = Join-Path $work 'audio-results/hyperdot.log'
if (-not $d.ok) { $failures += "audio without -Results failed: $($d.error.message)" }
elseif ($d.log -ne $expectedLog -or -not (Test-Path -LiteralPath $expectedLog) -or (Test-Path -LiteralPath (Join-Path $work 'test-results'))) {
    $failures += "the run log should be $expectedLog, next to audio's results, and test-results should not be made; log is $($d.log)"
}

# Placeholders (assets.json "placeholder": true, as sfx writes) are measured but not judged by the hygiene checks.
Set-Content -LiteralPath (Join-Path $game 'assets.json') -Value '{ "assets": [ { "path": "sfx/rumble/**", "source": "own", "licence": "own", "placeholder": true } ] }'
$d = Invoke-Kit @('audio', '-Results', (Join-Path $game 'audio-placeholder'))
$rumble = @(if ($d -and $d.PSObject.Properties['audio']) { $d.audio.files | Where-Object file -eq 'res://sfx/rumble/rumble.wav' })
if (-not $d.ok -or $rumble.Count -ne 1 -or -not $rumble[0].placeholder -or @($d.audio.warnings | Where-Object file -eq 'res://sfx/rumble/rumble.wav').Count) {
    $failures += "a placeholder should be measured and not warned about: $($rumble | ConvertTo-Json -Depth 3 -Compress)"
}
Remove-Item -LiteralPath (Join-Path $game 'assets.json')

# The game's own rules (#357): STYLE.md's sound tables and sound.json.
New-Item -ItemType Directory -Force (Join-Path $game 'docs') | Out-Null
Set-Content -LiteralPath (Join-Path $game 'docs/STYLE.md') -Value @('# Style', '', '## Sound', '', '- Pillars: dry, wooden, small', '- Is never: metallic, epic', '',
    '## Sound levels', '', '| Kind | Level | Short | Tolerance | Over |', '|---|---|---|---|---|', '| voice | -24 | | 2 | music 6 |', '| sfx | | -36 | 3 | |', '| ui | | -20 | 3 | ambience 1.2.3 |', '',
    '## Sound families', '', '| Family | Files | Golden | Takes | Pitch | Volume |', '|---|---|---|---|---|---|', '| steps | sfx/steps/step*.wav | sfx/steps/step1.wav | 6 | 1.3 | 3 |', '',
    '## Music cues', '', '| Cue | BPM | Beats | Bar | Key |', '|---|---|---|---|---|', '| music/theme.wav | 120 | 16 | 4 | C minor |')
Set-Content -LiteralPath (Join-Path $game 'sound.json') -Value '{ "categories": { "ambience/wide.wav": "music" }, "kinds": { "ui": { "maxSeconds": 0.3 } }, "checks": { "cut-end": false, "cut_end": false }, "exceptions": { "dc-offset": ["sfx/hits/hit7.wav"] } }'
$d = Invoke-Kit @('audio', '-Results', (Join-Path $game 'audio-style'))
$styled = @(if ($d -and $d.PSObject.Properties['audio']) { $d.audio.warnings | ForEach-Object { "$($_.rule) $($_.file -replace '^res://')" } })
$want = @('house-level voice/shout.wav', 'family-takes sfx/steps/step1.wav', 'family-golden sfx/steps/step5.wav', 'family-spread sfx/steps/step5.wav', 'music-cue music/theme.wav', 'format ui/confirm_late.wav', 'randomizer-few usage.tscn')
foreach ($w in $want) { if ($styled -notcontains $w) { $failures += "the style run should report '$w': $($styled -join ' | ')" } }
foreach ($gone in @('house-level voice/line1.wav', 'house-level sfx/steps/step1.wav', 'dc-offset sfx/hits/hit7.wav', 'take-level sfx/steps/step5.wav')) { if ($styled -contains $gone) { $failures += "the style run should not report '$gone'" } }
if (@($styled -match '^cut-end ').Count) { $failures += 'sound.json checks.cut-end false should turn the check off' }
$wide = @(if ($d -and $d.PSObject.Properties['audio']) { $d.audio.files | Where-Object file -eq 'res://ambience/wide.wav' })
$fewMessage = @(if ($d -and $d.PSObject.Properties['audio']) { $d.audio.warnings | Where-Object { $_.rule -eq 'randomizer-few' } | ForEach-Object message })
# Cells and keys that cannot be read are problems, not crashes: a malformed Over, a rule name with a typo.
if (-not (@($d.audio.style.problems) -match 'ambience 1\.2\.3') -or -not (@($d.audio.style.problems) -match 'checks\.cut_end')) { $failures += "style problems: $(@($d.audio.style.problems) -join ' | ')" }
if (-not $d.ok -or $wide.Count -ne 1 -or $wide[0].category -ne 'music' -or (@($d.audio.style.pillars) -join ',') -ne 'dry,wooden,small' -or $d.audio.style.families -ne 1 -or $d.audio.style.strict -or -not ($fewMessage -match 'the steps family')) {
    $failures += "style: $($d.audio.style | ConvertTo-Json -Depth 3 -Compress) wide=$($wide.category) few=$($fewMessage -join ' | ') $(if (-not $d.ok) { $d.error.message })"
}
# Strict without a plan fails with audio-style; with a plan, its beta.audiolock gate decides.
Set-Content -LiteralPath (Join-Path $game 'sound.json') -Value '{ "strict": true }'
$d = Invoke-Kit @('audio', '-Results', (Join-Path $game 'audio-strict'))
if ($d.ok -or $d.error.code -ne 'audio-style') { $failures += "sound.json strict should fail the run with audio-style: $($d | ConvertTo-Json -Depth 3 -Compress)" }
New-Item -ItemType Directory -Force (Join-Path $game 'plan') | Out-Null
Set-Content -LiteralPath (Join-Path $game 'plan/plan.json') -Value '{ "phases": [ { "id": "alpha-beta", "gates": [ { "id": "beta.audiolock", "text": "Audio lock", "check": "manual", "done": false } ] } ] }'
$d = Invoke-Kit @('audio', '-Results', (Join-Path $game 'audio-plan'))
if (-not $d.ok -or $d.audio.style.strict -or $d.audio.style.strictSource -notmatch 'not done') { $failures += "with the audio lock not done the run should pass: $($d.audio.style | ConvertTo-Json -Compress -Depth 3)" }
Set-Content -LiteralPath (Join-Path $game 'plan/plan.json') -Value '{ "phases": [ { "id": "alpha-beta", "gates": [ { "id": "beta.audiolock", "text": "Audio lock", "check": "manual", "done": true } ] } ] }'
Set-Content -LiteralPath (Join-Path $game 'sound.json') -Value '{ "strict": false }'
$d = Invoke-Kit @('audio', '-Results', (Join-Path $game 'audio-locked'))
if ($d.ok -or $d.error.code -ne 'audio-style') { $failures += "after the audio lock the warnings should fail the run: $($d | ConvertTo-Json -Depth 3 -Compress)" }
foreach ($leftover in 'docs', 'plan', 'sound.json') { Remove-Item -LiteralPath (Join-Path $game $leftover) -Recurse -Force }

# A game that wants a slower attack raises the bound.
$d = Invoke-Kit @('audio', '-MaxOnsetMs', '200', '-Results', (Join-Path $game 'audio-slow'))
$slow = if ($d -and $d.PSObject.Properties['audio']) { $d.audio }
if (-not $slow -or -not $slow.PSObject.Properties['onsetMaxMs'] -or $slow.onsetMaxMs -ne 200 -or @($slow.warnings | Where-Object message -match 'ms late')) {
    $failures += "-MaxOnsetMs 200 should be accepted and silence the onset warnings: $($d | ConvertTo-Json -Depth 4 -Compress)"
}

# Run from the game's folder, the results land inside it: they get a .gdignore (Godot neither imports nor exports them),
# and a recording left there (a mix.wav) is not measured as one of the game's sounds, with or without that .gdignore.
Push-Location $game
try { $d = Invoke-Kit @('audio') } finally { Pop-Location }
$inside = Join-Path $game 'audio-results'
if (-not $d.ok -or -not (Test-Path -LiteralPath (Join-Path $inside '.gdignore'))) { $failures += "audio-results inside the game should get a .gdignore: $($d | ConvertTo-Json -Depth 3 -Compress)" }
Copy-Item -LiteralPath (Join-Path $game 'music/theme.wav') (Join-Path $inside 'mix.wav')
foreach ($marked in $true, $false) {
    if (-not $marked) { Remove-Item -LiteralPath (Join-Path $inside '.gdignore') -Force -ErrorAction SilentlyContinue }
    $d = Invoke-Kit @('audio', '-Results', (Join-Path $work 'audio-again'))
    $measured = @(if ($d -and $d.PSObject.Properties['audio']) { $d.audio.files | ForEach-Object file })
    if ($measured.Count -eq 0 -or ($measured -match 'audio-results')) { $failures += "the results folder's mix.wav was measured (.gdignore $marked): $($measured -join ', ')" }
}

# Under a decimal-comma culture loudness.csv still writes -24.1, not "-24,1", which another culture's tools would misread.
$deResults = Join-Path $game 'audio-de'
$null = & pwsh -NoProfile -NonInteractive -Command "[cultureinfo]::CurrentCulture = 'de-DE'; & '$ci' audio -Json -Project '$game' -Results '$deResults'" 2>$null
$deRow = @(Import-Csv -LiteralPath (Join-Path $deResults 'loudness.csv') | Where-Object file -eq 'res://voice/line1.wav')
if ($deRow.Count -ne 1 -or $deRow[0].integratedLufs -notmatch '^-\d+\.\d+$') { $failures += "loudness.csv under de-DE should write -24.1, got '$(if ($deRow.Count) { $deRow[0].integratedLufs })'" }

# Doctor: sound files, a bus layout without Ambience and UI buses.
$d = Invoke-Kit @('doctor')
$messages = @($d.checks | ForEach-Object message)
if (-not ($messages -match 'with no bus of their own: ambience, ui ')) { $failures += "doctor buses: $($messages -join ' | ')" }

if ($Mix) {
    # The music alone, at its generated level, lands near -24 LUFS once Godot plays it centred on both channels.
    $results = Join-Path $game 'mix-ok'
    # Somebody's own mix.avi in the results folder is kept (#551).
    New-Item -ItemType Directory -Force $results | Out-Null
    Set-Content -LiteralPath (Join-Path $results 'mix.avi') -Value 'mine'
    $d = Invoke-Kit @('audio', '-Mix', '-Seconds', '6', '-Results', $results)
    if (-not (Test-Path -LiteralPath (Join-Path $results 'mix.avi')) -or (Get-Content -LiteralPath (Join-Path $results 'mix.avi') -Raw).Trim() -ne 'mine') { $failures += 'audio -Mix should keep a mix.avi it did not record' }
    if (@(Get-ChildItem -LiteralPath $results -Recurse -Force -Filter '*.avi').Count -ne 1) { $failures += 'audio -Mix should leave no recording of its own behind' }
    if (-not $d.ok) { $failures += "mix at target failed: $($d.error.code) $($d.error.message)" }
    elseif (-not (Test-Path $d.audio.mix.file) -or $d.audio.mix.seconds -lt 5.9) { $failures += "mix recording: $($d.audio.mix | ConvertTo-Json -Depth 10 -Compress)" }
    $d = Invoke-Kit @('audio', '-Mix', '-Seconds', '2', '-TargetLufs', '-12', '-Results', (Join-Path $game 'mix-loud'))
    if ($d.ok -or $d.error.code -ne 'audio-off-target') { $failures += "a -12 LUFS target should fail as off-target: $($d | ConvertTo-Json -Depth 4 -Compress)" }
    # sfx/hit.wav peaks at about -0.5 dBFS, over the -1 dBTP limit.
    $d = Invoke-Kit @('audio', '-Mix', '-Seconds', '2', '-Scene', 'res://loud.tscn', '-Results', (Join-Path $game 'mix-clip'))
    if ($d.ok -or $d.error.code -ne 'audio-clipping') { $failures += "a mix peaking over -1 dBTP should fail as clipping: $($d | ConvertTo-Json -Depth 4 -Compress)" }
    # A game that quits by itself (#574): judged on what was recorded, and said so. The whole recordings above and below have no such warning.
    Set-Content -LiteralPath (Join-Path $game 'quit.gd') -Value "extends Node`n`n`nfunc _ready() -> void:`n`tawait get_tree().create_timer(1.0).timeout`n`tget_tree().quit()"
    Set-Content -LiteralPath (Join-Path $game 'quit.tscn') -Value "[gd_scene format=3]`n`n[ext_resource type=`"Script`" path=`"res://quit.gd`" id=`"1`"]`n[ext_resource type=`"AudioStream`" path=`"res://music/theme.wav`" id=`"2`"]`n`n[node name=`"Quit`" type=`"Node`"]`nscript = ExtResource(`"1`")`n`n[node name=`"Theme`" type=`"AudioStreamPlayer`" parent=`".`"]`nstream = ExtResource(`"2`")`nautoplay = true"
    foreach ($case in @(@('6', 'mix-short'), @('1', ''))) {
        $d = Invoke-Kit @('audio', '-Mix', '-Seconds', $case[0], '-Scene', 'res://quit.tscn', '-Results', (Join-Path $game "mix-short-$($case[0])"))
        $short = @(if ($d -and $d.PSObject.Properties['audio']) { $d.audio.warnings | Where-Object { $_.PSObject.Properties['rule'] -and $_.rule -eq 'mix-short' } })
        if (-not $d.ok -or (@($short | ForEach-Object rule) -join ',') -ne $case[1] -or ($short.Count -and $short[0].message -notmatch 'of the 6 s asked for')) { $failures += "a game quitting after 1 s of $($case[0]) should warn with '$($case[1])': $($d.audio.mix.seconds) s, $($short | ConvertTo-Json -Depth 4 -Compress) $($d | Select-Object ok, error | ConvertTo-Json -Depth 4 -Compress)" }
    }
    # Which scene the mix is of (#472): a title screen recorded without -Scene, and a level that sends the game to it.
    $theme = '[ext_resource type="AudioStream" path="res://music/theme.wav" id="1"]'
    $player = '[node name="Theme" type="AudioStreamPlayer" parent="."]' + "`nstream = ExtResource(`"1`")`nautoplay = true`n"
    Set-Content -LiteralPath (Join-Path $game 'title.tscn') -Value "[gd_scene format=3]`n`n$theme`n`n[node name=`"Title`" type=`"Control`"]`n`n$player"
    Set-Content -LiteralPath (Join-Path $game 'hop.gd') -Value "extends Node`n`n`nfunc _ready() -> void:`n`tget_tree().change_scene_to_file.call_deferred(`"res://title.tscn`")"
    Set-Content -LiteralPath (Join-Path $game 'hop.tscn') -Value "[gd_scene format=3]`n`n[ext_resource type=`"Script`" path=`"res://hop.gd`" id=`"1`"]`n`n[node name=`"Hop`" type=`"Node`"]`nscript = ExtResource(`"1`")"
    Set-Content -LiteralPath (Join-Path $game 'swap.gd') -Value "extends Node`n`n`nfunc _ready() -> void:`n`tget_tree().root.add_child.call_deferred((load(`"res://title.tscn`") as PackedScene).instantiate())`n`tqueue_free()"
    Set-Content -LiteralPath (Join-Path $game 'swap.tscn') -Value "[gd_scene format=3]`n`n[ext_resource type=`"Script`" path=`"res://swap.gd`" id=`"1`"]`n`n[node name=`"Swap`" type=`"Node`"]`nscript = ExtResource(`"1`")"
    $mixProject = Join-Path $game 'project.godot'; $mixProjectText = Get-Content -LiteralPath $mixProject -Raw
    $mixProjectText -replace '(?m)^run/main_scene=.*$', 'run/main_scene="res://title.tscn"' | Set-Content -LiteralPath $mixProject -NoNewline
    foreach ($case in @(@('mix-menu', @()), @('', @('-Scene', 'res://title.tscn')), @('mix-scene', @('-Scene', 'res://hop.tscn')))) {
        $d = Invoke-Kit (@('audio', '-Mix', '-Seconds', '2', '-Results', (Join-Path $game "mix-where-$($case[0])")) + $case[1])
        $rules = @(if ($d -and $d.PSObject.Properties['audio']) { $d.audio.warnings | Where-Object { $_.PSObject.Properties['rule'] -and $_.rule -in 'mix-menu', 'mix-scene' } | ForEach-Object rule }) -join ','
        $where = @(if ($d -and $d.PSObject.Properties['audio']) { $d.audio.mix.scenes })
        if ($rules -ne $case[0] -or -not $where.Count -or $where[-1].scene -ne 'res://title.tscn' -or -not $where[-1].ui -or $where[-1].seconds -lt 1.5) { $failures += "audio -Mix $($case[1] -join ' ') should warn with '$($case[0])', not '$rules': $($where | ConvertTo-Json -Depth 3 -Compress)" }
    }
    # A scene swapped by hand leaves no current_scene: that time is not the asked scene's.
    $d = Invoke-Kit @('audio', '-Mix', '-Seconds', '2', '-Scene', 'res://swap.tscn', '-Results', (Join-Path $game 'mix-where-swap'))
    $where = @(if ($d -and $d.PSObject.Properties['audio']) { $d.audio.mix.scenes })
    if (-not $where.Count -or $null -ne $where[-1].scene -or $where[-1].seconds -lt 1.5 -or -not @($d.audio.warnings | Where-Object { $_.PSObject.Properties['rule'] -and $_.rule -eq 'mix-scene' }).Count) { $failures += "audio -Mix should warn with mix-scene when no scene is current: $($where | ConvertTo-Json -Depth 3 -Compress)" }
    Set-Content -LiteralPath $mixProject -Value $mixProjectText -NoNewline
    # Each bus measured inside the mix (#356): dialogue only about 3 dB over the music is a finding; with the music player
    # 12 dB down it holds, and the buses stay at 0 dB.
    # The scene's script checks that it starts as Godot starts it (current_scene set before _ready; an error fails the run)
    # and inserts a reverb return at run time, named FX, before the others (their indices shift) and has the SFX bus send to
    # it: a return, not a sound bus off 0 dB, measured by name.
    Set-Content -LiteralPath (Join-Path $game 'talk.gd') -Value @('extends Node', '', 'func _ready() -> void:',
        "`tif get_tree().current_scene != self:", "`t`tpush_error(`"current_scene is not the scene in _ready`")",
        "`tAudioServer.add_bus(1)", "`tvar fx := 1", "`tAudioServer.set_bus_name(fx, `"FX`")",
        "`tAudioServer.add_bus_effect(fx, AudioEffectReverb.new())", "`tAudioServer.set_bus_volume_db(fx, -6.0)", "`tAudioServer.set_bus_send(fx, `"Master`")",
        "`tAudioServer.set_bus_send(AudioServer.get_bus_index(`"SFX`"), `"FX`")", "`t`$Hit.play()")
    foreach ($case in @(@{ Name = 'talk'; MusicDb = 0 }, @{ Name = 'ducked'; MusicDb = -12 })) {
        Set-Content -LiteralPath (Join-Path $game "$($case.Name).tscn") -Value @('[gd_scene format=3]', '',
            '[ext_resource type="AudioStream" path="res://music/theme.wav" id="1"]', '[ext_resource type="AudioStream" path="res://voice/line2.wav" id="2"]',
            '[ext_resource type="Script" path="res://talk.gd" id="3"]', '[ext_resource type="AudioStream" path="res://ui/click.wav" id="4"]', '',
            '[node name="Talk" type="Node"]', 'script = ExtResource("3")', '', '[node name="Hit" type="AudioStreamPlayer" parent="."]', 'stream = ExtResource("4")', 'bus = &"SFX"', '',
            '[node name="Theme" type="AudioStreamPlayer" parent="."]', 'stream = ExtResource("1")', "volume_db = $($case.MusicDb).0", 'autoplay = true', 'bus = &"Music"', '',
            '[node name="Line" type="AudioStreamPlayer" parent="."]', 'stream = ExtResource("2")', 'autoplay = true', 'bus = &"Voice"')
    }
    $d = Invoke-Kit @('audio', '-Mix', '-Seconds', '2', '-Scene', 'res://talk.tscn', '-TargetLufs', '-20', '-Results', (Join-Path $game 'mix-talk'))
    $measuredMix = if ($d -and $d.PSObject.Properties['audio'] -and $d.audio.mix) { $d.audio.mix }
    $pair = @(if ($measuredMix) { $measuredMix.order | Where-Object { $_.louder -eq 'Voice' -and $_.quieter -eq 'Music' } })
    $voiceBus = @(if ($measuredMix) { $measuredMix.buses | Where-Object name -eq 'Voice' })
    if ($pair.Count -ne 1 -or $pair[0].holds -or $pair[0].windows -lt 10 -or [math]::Abs($pair[0].gapDb - 3) -gt 2 -or -not @($d.audio.warnings | Where-Object { $_.PSObject.Properties['rule'] -and $_.rule -eq 'mix-order' }).Count) {
        $failures += "voice about 3 dB over music should be a mix-order finding: $($pair | ConvertTo-Json -Depth 4 -Compress)"
    }
    $fx = @(if ($measuredMix) { $measuredMix.buses | Where-Object name -eq 'FX' })
    if (-not $d.ok -or $voiceBus.Count -ne 1 -or $voiceBus[0].category -ne 'voice' -or $voiceBus[0].role -ne 'source' -or $voiceBus[0].faderWhilePlayingDb -ne 0 -or $voiceBus[0].activePercent -lt 90 -or
        $fx.Count -ne 1 -or $fx[0].role -ne 'return' -or $fx[0].activePercent -le 0 -or @($d.audio.warnings | Where-Object { $_.PSObject.Properties['rule'] -and $_.rule -eq 'bus-not-zero' }).Count) {
        $failures += "the Voice bus and the FX return added at run time: $(@($voiceBus) + @($fx) | Select-Object name, category, role, faderWhilePlayingDb, activePercent, medianDb | ConvertTo-Json -Depth 4 -Compress) $(if (-not $d.ok) { $d.error.message })"
    }
    # A send to a later bus, or to a name no bus has, goes to Master (#669): the same mix as talk's, with the send named.
    # VoiceGroup is a voice bus as well: Voice's sound is not in it, and is still the one to compare.
    foreach ($case in @(@{ Name = 'late'; Send = 'VoiceGroup'; Why = 'does not come before it' }, @{ Name = 'lost'; Send = 'music'; Why = 'no such bus' })) {
        Set-Content -LiteralPath (Join-Path $game "$($case.Name).gd") -Value @('extends "res://talk.gd"', '', 'func _ready() -> void:', "`tsuper()",
            "`tAudioServer.add_bus()", "`tAudioServer.set_bus_name(AudioServer.bus_count - 1, `"VoiceGroup`")", "`tAudioServer.set_bus_volume_db(AudioServer.bus_count - 1, -30.0)",
            "`tAudioServer.set_bus_send(AudioServer.get_bus_index(`"Voice`"), `"$($case.Send)`")")
        Set-Content -LiteralPath (Join-Path $game "$($case.Name).tscn") -Value ((Get-Content -LiteralPath (Join-Path $game 'talk.tscn') -Raw).Replace('res://talk.gd', "res://$($case.Name).gd")) -NoNewline
        $d = Invoke-Kit @('audio', '-Mix', '-Seconds', '2', '-Scene', "res://$($case.Name).tscn", '-TargetLufs', '-20', '-Results', (Join-Path $game "mix-$($case.Name)"))
        $sent = if ($d -and $d.PSObject.Properties['audio'] -and $d.audio.mix) { $d.audio.mix }
        $found = @(if ($sent) { $d.audio.warnings | Where-Object { $_.PSObject.Properties['rule'] } })
        $voice = @(if ($sent) { $sent.buses | Where-Object name -eq 'Voice' })
        $over = @(if ($sent) { $sent.order | Where-Object { $_.louder -like '*Voice*' -and $_.quieter -eq 'Music' } })
        $named = @($found | Where-Object rule -eq 'bus-send')
        if ($voice.Count -ne 1 -or $voiceBus.Count -ne 1 -or $voice[0].activePercent -ne $voiceBus[0].activePercent -or $voice[0].medianDb -ne $voiceBus[0].medianDb -or -not $voice[0].sendFallsBack -or $voiceBus[0].sendFallsBack -or
            $over.Count -ne 1 -or $over[0].holds -or $over[0].gapDb -ne $pair[0].gapDb -or -not @($found | Where-Object rule -eq 'mix-order').Count -or
            $named.Count -ne 1 -or $named[0].message -cnotmatch "^bus Voice sends to $($case.Send), .*$($case.Why)") {
            $failures += "Voice sending to $($case.Send) should measure as it does sending to Master, and be named: $(@($voice) + @($over) + @($found) | Select-Object -ExcludeProperty levels | ConvertTo-Json -Depth 4 -Compress)"
        }
    }
    # A send that worked until its bus was removed: Voice counts beside VoiceGroup only from there, not twice before it.
    Set-Content -LiteralPath (Join-Path $game 'removed.gd') -Value @('extends "res://talk.gd"', '', 'func _ready() -> void:', "`tsuper()",
        "`tAudioServer.add_bus(1)", "`tAudioServer.set_bus_name(1, `"VoiceGroup`")", "`tAudioServer.set_bus_send(1, `"Master`")", "`tAudioServer.set_bus_send(AudioServer.get_bus_index(`"Voice`"), `"VoiceGroup`")",
        "`tawait get_tree().create_timer(1.6).timeout", "`tAudioServer.remove_bus(AudioServer.get_bus_index(`"VoiceGroup`"))")
    Set-Content -LiteralPath (Join-Path $game 'removed.tscn') -Value ((Get-Content -LiteralPath (Join-Path $game 'talk.tscn') -Raw).Replace('res://talk.gd', 'res://removed.gd')) -NoNewline
    $d = Invoke-Kit @('audio', '-Mix', '-Seconds', '2', '-Scene', 'res://removed.tscn', '-TargetLufs', '-20', '-Results', (Join-Path $game 'mix-removed'))
    $over = @(if ($d -and $d.PSObject.Properties['audio'] -and $d.audio.mix) { $d.audio.mix.order | Where-Object { $_.louder -like '*Voice*' -and $_.quieter -eq 'Music' } })
    if ($over.Count -ne 1 -or $over[0].windows -lt 18 -or [math]::Abs($over[0].gapDb - $pair[0].gapDb) -gt 0.5) { $failures += "a bus whose group is removed while it plays should be counted once: $($over | ConvertTo-Json -Depth 4 -Compress) against $($pair[0].gapDb) dB" }
    # The players heard are the static rows of talk.tscn, marked, not added again.
    $rows = @(if ($d -and $d.PSObject.Properties['audio']) { (Get-Content -LiteralPath $d.audio.usage.file -Raw | ConvertFrom-Json).players | Where-Object { $_.scene -eq 'res://talk.tscn' -or ($_.PSObject.Properties['heard'] -and $_.heard) } })
    $seen = @($rows | ForEach-Object { "$($_.node)>$(if ($_.PSObject.Properties['heardAs']) { $_.heardAs } else { '-' })" } | Sort-Object) -join ' '
    if ($seen -ne 'Hit>Talk/Hit Line>Talk/Line Theme>Talk/Theme') { $failures += "the players heard should mark talk.tscn's rows: $seen" }
    # /listen (#358): the same play again against the first is the same mix (the determinism check); with a sound set whose
    # voice line is 12 dB quieter it is a different one; each run leaves a copy at matched loudness.
    $d = Invoke-Kit @('audio', '-Mix', '-Seconds', '2', '-Scene', 'res://talk.tscn', '-TargetLufs', '-20', '-Baseline', (Join-Path $game 'mix-talk'), '-Results', (Join-Path $game 'mix-again'))
    $again = if ($d -and $d.PSObject.Properties['audio'] -and $d.audio.mix) { $d.audio.mix.baseline }
    if (-not $again -or -not $again.same -or $again.windows -lt 15 -or -not (Test-Path -LiteralPath $d.audio.mix.matched)) { $failures += "the same play should be the same mix: $($again | ConvertTo-Json -Depth 4 -Compress) $(if ($d -and -not $d.ok) { $d.error.message })" }
    $matchedLufs = if ($again -and $d.audio.mix.matched) { (& ffmpeg -hide_banner -nostats -i $d.audio.mix.matched -af ebur128 -f null - 2>&1 | Select-String 'I:\s+(-?[\d.]+) LUFS' | Select-Object -Last 1).Matches[0].Groups[1].Value }
    if (-not $matchedLufs -or [math]::Abs([double]::Parse($matchedLufs, [cultureinfo]::InvariantCulture) + 23) -gt 1) { $failures += "mix-matched.wav should be at -23 LUFS: $matchedLufs" }
    $set = Join-Path $game '../quieter-voice'
    New-Item -ItemType Directory -Force (Join-Path $set 'voice') | Out-Null
    & ffmpeg -hide_banner -loglevel error -y -i (Join-Path $game 'voice/line2.wav') -af 'volume=-12dB' (Join-Path $set 'voice/line2.wav')
    # The same time as the original, as after a checkout: Godot would skip the import and play the old line.
    (Get-Item -LiteralPath (Join-Path $set 'voice/line2.wav')).LastWriteTimeUtc = (Get-Item -LiteralPath (Join-Path $game 'voice/line2.wav')).LastWriteTimeUtc
    $d = Invoke-Kit @('audio', '-Mix', '-Seconds', '2', '-Scene', 'res://talk.tscn', '-TargetLufs', '-20', '-SoundSet', $set, '-Baseline', (Join-Path $game 'mix-talk'), '-Results', (Join-Path $game 'mix-set'))
    $setMix = if ($d -and $d.PSObject.Properties['audio'] -and $d.audio.mix) { $d.audio.mix }
    if (-not $setMix -or $setMix.baseline.same -or $setMix.baseline.changedPercent -lt 50 -or (@($setMix.soundSet.replaced) -join ',') -ne 'res://voice/line2.wav' -or @(Get-ChildItem ([System.IO.Path]::GetTempPath()) -Filter 'hyperdot-soundset-*' -Directory).Count) {
        $failures += "a sound set should change the mix and leave no copy behind: $(if ($setMix) { "$($setMix.soundSet | ConvertTo-Json -Depth 4 -Compress) $($setMix.baseline | ConvertTo-Json -Depth 4 -Compress)" }) $(if ($d -and -not $d.ok) { "$($d.error.code) $($d.error.message)" })"
    }
    Remove-Item -LiteralPath $set -Recurse -Force
    $d = Invoke-Kit @('audio', '-SoundSet', $game, '-Results', (Join-Path $game 'audio-no-mix'))
    if ($d.ok -or $d.error.code -ne 'invalid-arguments') { $failures += "-SoundSet without -Mix should be invalid-arguments: $($d.error.code)" }
    $d = Invoke-Kit @('audio', '-Mix', '-Seconds', '2', '-Scene', 'res://ducked.tscn', '-TargetLufs', '-20', '-Results', (Join-Path $game 'mix-ducked'))
    $pair = @(if ($d -and $d.PSObject.Properties['audio'] -and $d.audio.mix) { $d.audio.mix.order | Where-Object { $_.louder -eq 'Voice' } })
    if ($pair.Count -ne 1 -or -not $pair[0].holds -or @($d.audio.warnings | Where-Object { $_.PSObject.Properties['rule'] -and $_.rule -eq 'mix-order' }).Count) { $failures += "with the music 12 dB down the order should hold: $($pair | ConvertTo-Json -Depth 4 -Compress)" }
    $d = Invoke-Kit @('audio', '-Mix', '-Seconds', '2', '-Scene', 'res://silent.tscn', '-Results', (Join-Path $game 'mix-silent'))
    if ($d.ok -or $d.error.code -ne 'audio-silent') { $failures += "a silent scene should fail as silent: $($d | ConvertTo-Json -Depth 4 -Compress)" }
}

Remove-Item -Recurse -Force $game, $work
if ($failures) {
    foreach ($failure in $failures) { Write-Host "FAIL $failure" }
    exit 1
}
Write-Host "audio: categories, clipping, loudness outliers, late onsets and the hygiene findings (tail, hiss, DC, tone, cut ends, loop seams, phone speakers, mono) reported; the run log sits with the results; doctor names the missing buses$(if ($Mix) { '; the mix is recorded, measured and judged' })"
# The last kit run failed on purpose; GitHub's pwsh wrapper would exit with its code.
exit 0
