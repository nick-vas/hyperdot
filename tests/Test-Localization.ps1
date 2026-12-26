#!/usr/bin/env pwsh
# Self-test of the l10n runner on tests/l10n-fixture (one of each problem), its clean sub-project, its voice sub-project
# (translation remaps; the sounds are made here with ffmpeg, so none are committed) and its glyphs sub-project (a Latin
# font with a katakana fallback: Japanese lacks two kanji, English, French and German are covered). The glyph check runs
# the kit in Godot (GODOT_BIN, or the kit installs it); -NoGodot runs only the parts without Godot.
param([switch]$NoGodot)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
foreach ($lib in 'Common', 'Report', 'Status', 'Audio', 'Localization') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
$fixture = Join-Path $PSScriptRoot 'l10n-fixture'
$failures = @()

$cases = @{}
foreach ($case in Get-TranslationCases $fixture) { $cases[$case.Name] = $case.Failure }
$expect = @{
    'duplicate keys' = @("res://locale/text.csv: 'HELLO' (rows 2 and 5)", "res://locale/plurals.csv: 'OPEN' (context door) (rows 5 and 7)")
    'untranslated'   = @("res://locale/text.csv: 'PLAY' has no fr", "res://locale/de.po: 'Credits' is marked fuzzy", "res://locale/de.po: '%d coin' has 1 of 2 plural forms", "res://locale/de.po: 'Back' is empty",
        "res://locale/de.po: 'Settings' is marked fuzzy", "res://locale/plurals.csv: 'APPLES' has no pl (2 of 3 plural forms)")
    'missing keys'   = @("res://main.gd:5: 'NOT_IN_ANY_TABLE' is in no translation table", "res://main.gd:6: 'SINGLE_QUOTED_KEY'",
        "res://main.gd:6: 'STRING_NAME_KEY'", "res://Menu.cs:4: 'VERBATIM_KEY'")
    'too long'       = @("res://locale/limits.csv: 'TITLE' de is 14 characters, limit 10 (_max)", "res://locale/limits.csv: 'HINT' de has 3 lines, limit 2 (_lines)",
        "res://locale/limits.csv: 'MENU' ja is 6 characters, limit 4 (_max_ja)", "res://locale/limits.csv: 'COINS' de plural form 2 is 14 characters, limit 12 (_max)",
        "res://locale/limits.csv: 'SCORE' _max 'ten' is not a whole number")
}
foreach ($name in $expect.Keys) {
    foreach ($line in $expect[$name]) {
        if (-not ($cases[$name] -split "`n" | Where-Object { $_.StartsWith($line) })) { $failures += "$name should report: $line`n  got: $($cases[$name])" }
    }
}
if ($cases['untranslated'] -match 'QUIT|Options|Open') { $failures += "complete entries were reported: $($cases['untranslated'])" }
if ($cases['duplicate keys'] -cmatch "'Open'") { $failures += 'the same id in two contexts is not a duplicate' }
if ($cases['untranslated'] -match "'OPEN'|en \(") { $failures += "context entries or English plurals were reported: $($cases['untranslated'])" }
if ($cases['missing keys'] -match 'NOT_A_TRANSLATION_CALL') { $failures += 'MyTr() is not a translation call' }
if ($cases['missing keys'] -match 'HELLO|Options|coin|APPLES|OPEN') { $failures += "keys present in a table were reported missing: $($cases['missing keys'])" }
if (@($cases['too long'] -split "`n" | Where-Object { $_ }).Count -ne 5) { $failures += "too long should have exactly the five problems above: $($cases['too long'])" }
if ($cases['too long'] -match "'TITLE' (en|ja)|'MENU' de|'HINT' (en|ja)") { $failures += "text within its limit was reported: $($cases['too long'])" }

$clean = @(Get-TranslationCases (Join-Path $fixture 'clean') | Where-Object { $_.Failure })
if ($clean) { $failures += "the clean project reported: $(($clean | ForEach-Object { "$($_.Name): $($_.Failure)" }) -join ' | ')" }

$sources = Get-TranslationSources $fixture
if ($sources.Csv.Count -ne 8 -or $sources.Po.Count -ne 2) { $failures += "detection found $($sources.Csv.Count) CSV and $($sources.Po.Count) PO files" }

# A plain "zh" column is one table for Simplified and Traditional readers alike: a warning naming that column, not zh_TW.
$zh = @(Get-TranslationWarnings $fixture)
if ($zh.Count -ne 1 -or $zh[0].rule -ne 'chinese-without-script' -or $zh[0].message -notlike "res://locale/chinese.csv: column 'zh' *") {
    $failures += "one chinese-without-script warning for chinese.csv's zh column expected, got: $($zh | ConvertTo-Json -Depth 10 -Compress)"
}
if (@(Get-TranslationWarnings (Join-Path $fixture 'clean')).Count) { $failures += 'the clean project has no Chinese column, yet warned' }

# Encodings Godot cannot read (measured on 4.7.2: UTF-16 imports no translation, Big5 imports U+FFFD), which PowerShell
# would decode without complaint. Made here, so no binary table is committed. A UTF-8 BOM is fine: Godot skips it.
$encodings = Join-Path ([System.IO.Path]::GetTempPath()) "l10n-encodings-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
New-Item -ItemType Directory -Force (Join-Path $encodings 'locale') | Out-Null
Copy-Item (Join-Path $fixture 'project.godot') $encodings
$table = "keys,en,zh_TW`nMENU_TITLE,Menu,選單`n"
[System.IO.File]::WriteAllText((Join-Path $encodings 'locale/utf16.csv'), $table, [System.Text.UnicodeEncoding]::new($false, $true))
[System.IO.File]::WriteAllBytes((Join-Path $encodings 'locale/big5.csv'), [byte[]](@([System.Text.Encoding]::ASCII.GetBytes("keys,en,zh_TW`nMENU_TITLE,Menu,")) + @(0xBF, 0xEF, 0xB3, 0xE6, 0x0A)))
[System.IO.File]::WriteAllText((Join-Path $encodings 'locale/bom.csv'), $table, [System.Text.UTF8Encoding]::new($true))
[System.IO.File]::WriteAllText((Join-Path $encodings 'locale/zh_TW.po'), "msgid `"`"`nmsgstr `"`"`n`"Language: zh_TW\n`"`n`nmsgid `"Menu`"`nmsgstr `"選單`"`n", [System.Text.UnicodeEncoding]::new($false, $true))
$encoded = "$(@(Get-TranslationCases $encodings | Where-Object { $_.Name -eq 'untranslated' } | ForEach-Object { $_.Failure }))"
foreach ($line in 'res://locale/utf16.csv is UTF-16', 'res://locale/big5.csv is not UTF-8', 'res://locale/zh_TW.po is UTF-16') {
    if (-not ($encoded -split "`n" | Where-Object { $_.StartsWith($line) })) { $failures += "untranslated should report: $line`n  got: $encoded" }
}
if ($encoded -match 'bom\.csv') { $failures += "a UTF-8 table with a BOM was reported: $encoded" }
Remove-Item -Recurse -Force $encodings

# Localized voice: a copy of the voice sub-project, with its sounds made at known rates, lengths and loudness.
$voice = Join-Path ([System.IO.Path]::GetTempPath()) "l10n-voice-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
Copy-Item -Recurse (Join-Path $fixture 'voice') $voice
$hasFfmpeg = [bool](Get-Command ffmpeg -CommandType Application -ErrorAction SilentlyContinue) -and [bool](Get-Command ffprobe -CommandType Application -ErrorAction SilentlyContinue)
function New-Voice([string]$Path, [double]$Seconds, [double]$Lufs, [int]$Rate, [int]$Channels, [string]$Codec, [int]$Seed) {
    New-Item -ItemType Directory -Force (Split-Path (Join-Path $voice $Path)) | Out-Null
    & ffmpeg -hide_banner -loglevel error -y -f lavfi -i "anoisesrc=color=pink:seed=$($Seed):duration=$Seconds" -af "loudnorm=I=$($Lufs):TP=-6:LRA=7" `
        -ar $Rate -ac $Channels -c:a $Codec (Join-Path $voice $Path)
    if ($LASTEXITCODE) { throw "ffmpeg could not make $Path" }
}
New-Item -ItemType Directory -Force (Join-Path $voice 'ui/en') | Out-Null
Set-Content -LiteralPath (Join-Path $voice 'ui/en/logo.png') -Value 'only its existence matters here'
if ($hasFfmpeg) {
    New-Voice 'voice/en/greet.ogg' 3 -20 48000 1 libvorbis 1
    New-Voice 'voice/fr/greet.ogg' 3.9 -20 48000 1 libvorbis 2
    New-Voice 'voice/de/greet.ogg' 3 -20 22050 1 libvorbis 3
    New-Voice 'voice/es/greet.ogg' 3 -26 48000 1 libvorbis 4
    New-Voice 'voice/en/warn.wav' 2 -20 44100 1 pcm_s16le 5
    New-Voice 'voice/fr/warn.wav' 2 -20 44100 2 pcm_s24le 6
    New-Voice 'voice/de/warn.wav' 0.6 -20 44100 1 pcm_s16le 7
    New-Voice 'voice/es/warn.ogg' 2.2 -20 44100 1 libvorbis 8
}
$voiceCases = @{ 'translation remaps' = @{}; 'localized audio' = @{} }
foreach ($case in Get-TranslationCases $voice) { $voiceCases[$case.Name] = $case }
$remaps = "$($voiceCases['translation remaps']['Failure'])"
foreach ($line in "res://voice/it/greet.ogg (it) does not exist", "res://ui/fr/logo.png (fr) does not exist",
    "res://voice/fr/warn.wav (for res://voice/en/warn.wav) has no locale") {
    if (-not ($remaps -split "`n" | Where-Object { $_.StartsWith($line) })) { $failures += "translation remaps should report: $line`n  got: $remaps" }
}
if (@($remaps -split "`n" | Where-Object { $_ }).Count -ne 3) { $failures += "translation remaps should have exactly three problems: $remaps" }
$audio = @{ Failure = "$($voiceCases['localized audio']['Failure'])" }
if ($hasFfmpeg) {
    $expectAudio = @{
        'res://voice/de/greet.ogg (de, for res://voice/en/greet.ogg)' = 'sample rate 22050 Hz, source 48000 Hz'
        'res://voice/es/greet.ogg (es, for res://voice/en/greet.ogg)' = 'LU quieter than the source'
        'res://voice/fr/warn.wav (fr, for res://voice/en/warn.wav)'   = '2 channels, source 1'
        'res://voice/de/warn.wav (de, for res://voice/en/warn.wav)'   = 'times the source''s length'
    }
    foreach ($target in $expectAudio.Keys) {
        $line = @($audio.Failure -split "`n" | Where-Object { $_.StartsWith($target) })
        if (-not $line -or -not $line[0].Contains($expectAudio[$target])) { $failures += "localized audio should report $target with '$($expectAudio[$target])'`n  got: $($audio.Failure)" }
    }
    if ($audio.Failure -notmatch 'fr/warn\.wav.*24-bit, source 16-bit') { $failures += "localized audio should report the bit depth of fr/warn.wav: $($audio.Failure)" }
    if ($audio.Failure -match 'fr/greet|es/warn|it/greet') { $failures += "a matching (or missing) line was compared as a mismatch: $($audio.Failure)" }
    if (@($audio.Failure -split "`n" | Where-Object { $_ }).Count -ne 4) { $failures += "localized audio should have exactly four problems: $($audio.Failure)" }
    # A project can ask for tighter lengths (lip-synced lines): the French line, 30% longer, then fails.
    Set-Content -LiteralPath (Join-Path $voice 'l10n.json') -Value '{ "voiceDurationMin": 0.8, "voiceDurationMax": 1.25 }'
    $tight = "$(@(Get-TranslationCases $voice | Where-Object { $_.Name -eq 'localized audio' } | ForEach-Object { $_.Failure }))"
    if ($tight -notmatch 'fr/greet\.ogg.*1\.3 times the source''s length') { $failures += "l10n.json's voice duration range was not applied: $tight" }
    Remove-Item -LiteralPath (Join-Path $voice 'l10n.json')
} else {
    Write-Host 'SKIP the localized audio comparisons: ffmpeg or ffprobe is not installed'
}
# Without ffmpeg the comparison is skipped with a reason, never failed and never passed silently.
$savedPath = $env:PATH
try {
    $env:PATH = ''
    $noTool = @{}
    foreach ($case in Get-TranslationCases $voice) { if ($case.Name -eq 'localized audio') { $noTool = $case } }
} finally { $env:PATH = $savedPath }
if ($noTool['Failure'] -or $noTool['Skipped'] -notmatch 'ffmpeg') { $failures += "without ffmpeg, localized audio should be skipped: $($noTool | ConvertTo-Json -Depth 10 -Compress)" }
Remove-Item -Recurse -Force $voice
# A project with remaps and no translation table still gets the runner.
$detected = (& pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') detect -Json -Project (Join-Path $fixture 'voice') 2>$null) -join "`n" | ConvertFrom-Json
if ('l10n' -notin @($detected.runners)) { $failures += "detect did not pick l10n for a project with translation remaps: $(@($detected.runners) -join ', ')" }

# Glyphs, without Godot: the texts as the player sees them, the characters that need a glyph, and the tool's lines read back.
$glyphs = Join-Path $fixture 'glyphs'
$texts = @(Get-TranslationTexts $glyphs)
$title = @($texts | Where-Object { $_.Locale -eq 'ja' -and $_.Key -eq 'TITLE' })
if ($title.Count -ne 1 -or $title[0].Text -ne 'ゲーム開始' -or $title[0].File -ne 'res://locale/text.csv') { $failures += "Get-TranslationTexts should give ja TITLE from text.csv: $($title | ConvertTo-Json -Depth 10 -Compress)" }
if (@($texts | Where-Object { $_.Locale -eq 'de' -and $_.Key -eq 'Close' -and $_.Text -eq 'Schließen' }).Count -ne 1) { $failures += "the .po's German text was not read: $($texts | ConvertTo-Json -Depth 10 -Compress)" }
if (@($texts | Where-Object { $_.Locale -like '_*' }).Count) { $failures += 'a _notes column was read as a locale' }
$points = @(Get-GlyphCodePoints "Score: {0} %d {name} [b]x[/b]$([char]0x200D) é`t$([char]0xFE0F)😀")
$expected = @([int][char]'S', [int][char]'c', [int][char]'o', [int][char]'r', [int][char]'e', [int][char]':', [int][char]'x', 0xE9, 0x1F600)
if (($points -join ',') -ne ($expected -join ',')) { $failures += "placeholders, tags, whitespace, joiners and variation selectors need no glyph: got $($points -join ',')" }
$characters = Get-GlyphCharacters $texts
if (-not $characters.Contains('ja') -or -not $characters['ja'].ContainsKey(0x958B) -or $characters['ja'].ContainsKey([int][char]'{')) {
    $failures += "ja should need 開 and not the placeholder's braces"
}
$parsed = ConvertFrom-GlyphLog @('@@glyphs-font 0|res://fonts/latin.tres|default font', '@@glyphs-font 1|res://fonts/digits.tres|res://ui/theme.tres ProgressBar/font',
    '@@glyphs-font 2|res://fonts/system.tres|res://ui/dialog.tres Label/font', '@@glyphs-missing 0|38283,22987', '@@glyphs-missing 1|65,38283',
    '@@glyphs-system 2|Noto Sans CJK JP|38283') $characters @('res://fonts/digits.tres')
$line = 'ja: res://fonts/latin.tres (default font) has no 始 U+59CB, 開 U+958B'
if (@($parsed.Failures).Count -ne 1 -or -not $parsed.Failures[0].StartsWith($line) -or $parsed.Failures[0] -notmatch "'TITLE'") { $failures += "one failure for ja expected, '$line ... (in 'TITLE')', got: $($parsed.Failures -join ' | ')" }
if (@($parsed.Warnings).Count -ne 1 -or $parsed.Warnings[0].rule -ne 'system-font' -or $parsed.Warnings[0].file -ne 'res://fonts/system.tres' -or $parsed.Warnings[0].message -notmatch '^ja: .*Noto Sans CJK JP') {
    $failures += "one system-font warning for ja expected: $($parsed.Warnings | ConvertTo-Json -Depth 10 -Compress)"
}
if (@($parsed.Report.fonts | Where-Object { $_['ignored'] }).Count -ne 1) { $failures += 'glyphIgnoreFonts should mark the digits font ignored' }

# Godot's own default font lacking a character is a warning (the engine draws it through the player's system fonts);
# a font the project chose that lacks it fails, as above.
$builtin = ConvertFrom-GlyphLog @('@@glyphs-font 0|Godot''s default font (Open Sans SemiBold)|default font', '@@glyphs-missing 0|38283,22987') $characters
if (@($builtin.Failures).Count -ne 0) { $failures += "Godot's own default font lacking characters should not fail: $($builtin.Failures -join ' | ')" }
if (@($builtin.Warnings).Count -ne 1 -or $builtin.Warnings[0].rule -ne 'default-font' -or $builtin.Warnings[0].message -notmatch '^ja: .*has no 始 U\+59CB, 開 U\+958B' -or $builtin.Warnings[0].message -notmatch 'allow_system_fallback') {
    $failures += "one default-font warning for ja expected: $($builtin.Warnings | ConvertTo-Json -Depth 10 -Compress)"
}
if (@($builtin.Report.missing).Count -ne 1) { $failures += 'glyphs.missing should still list the default font''s missing characters' }

# Glyphs in Godot: the kit's own run on a copy (the import writes beside the tables).
if ($NoGodot) {
    Write-Host 'SKIP the glyph check in Godot (-NoGodot)'
} else {
    $copy = Join-Path ([System.IO.Path]::GetTempPath()) "l10n-glyphs-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
    Copy-Item -Recurse $glyphs $copy
    $results = "$copy-results"
    $run = (& pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') test -Json -Project $copy -Runners l10n -Results $results 2>$null) -join "`n" | ConvertFrom-Json
    $l10n = @($run.runnerResults | Where-Object runner -eq 'l10n')
    if ($run.ok -or $l10n.Count -ne 1) { $failures += "the glyphs project should fail the l10n runner: $($run | ConvertTo-Json -Compress -Depth 8)" }
    else {
        $glyphFailures = @($l10n[0].failures | Where-Object { $_.name -like '*missing glyphs' })
        $details = "$(@($glyphFailures | ForEach-Object { $_.details }) -join "`n")"
        if ($glyphFailures.Count -ne 1 -or -not ($details -split "`n" | Where-Object { $_.StartsWith($line) })) { $failures += "missing glyphs should report: $line`n  got: $($glyphFailures | ConvertTo-Json -Depth 10 -Compress)" }
        if ($details -match '(?m)^(en|fr|de):' -or $details -match 'digits') { $failures += "covered locales or the ignored font were reported: $details" }
        if (@($l10n[0].failures | Where-Object { $_.name -notlike '*missing glyphs' }).Count) { $failures += "only missing glyphs should fail: $(@($l10n[0].failures | ForEach-Object name) -join ', ')" }
        $system = @($l10n[0].warnings | Where-Object { $_.rule -eq 'system-font' -and $_.file -eq 'res://fonts/system.tres' })
        if ($system.Count -ne 4) { $failures += "one system-font warning per locale (de, en, fr, ja) for the SystemFont expected: $($l10n[0].warnings | ConvertTo-Json -Depth 10 -Compress)" }
        $report = $l10n[0].glyphs
        $ja = @($report.missing | Where-Object { $_.locale -eq 'ja' })
        if (-not $report -or $report.checked -lt 1 -or $ja.Count -ne 1 -or ($ja[0].codePoints -join ',') -ne 'U+59CB,U+958B' -or $ja[0].font -ne 'res://fonts/latin.tres') {
            $failures += "runnerResults[].glyphs should list ja's two missing kanji: $($report | ConvertTo-Json -Compress -Depth 6)"
        }
    }
    # An autoload that reads current_scene as it starts (#615). `quiet` reads what the kit's stand-in has: nothing is printed.
    # `guarded` calls what only the real scene has, so the stand-in makes it print an error, which fails neither l10n nor validate
    # and must not reach flows, textsize and layout, where it would fail: they have no stand-in.
    # `loud` reads a child only the real scene has, and prints an error: no missing glyph. It also joins a thread that never
    # ends, and the warning about that must not speak for players. Both have every glyph; in `loud -missing` two are lacking.
    $autoload = @{
        quiet = "extends Node`n`n`nfunc _ready() -> void:`n`tprint(`"started from [%s]`" % get_tree().current_scene.scene_file_path)`n"
        loud = "extends Node`n`nvar _thread := Thread.new()`n`n`nfunc _ready() -> void:`n`t_thread.start(func() -> void:`n`t`twhile true:`n`t`t`tOS.delay_msec(50))`n`tprint(get_tree().current_scene.get_child(0).name)`n`n`nfunc _exit_tree() -> void:`n`t_thread.wait_to_finish()`n"
        guarded = "extends Node`n`n`nfunc _ready() -> void:`n`tif get_tree().current_scene != null:`n`t`tget_tree().current_scene.start()`n"
    }
    foreach ($case in @{ Name = 'guarded'; Missing = $false }, @{ Name = 'quiet'; Missing = $false }, @{ Name = 'loud'; Missing = $false }, @{ Name = 'loud'; Missing = $true }) {
        $what = "an autoload that reads current_scene ($($case.Name)$(if ($case.Missing) { ', glyphs missing' }))"
        $game = "$copy-$($case.Name)-$($case.Missing)"
        Copy-Item -Recurse $glyphs $game
        if (-not $case.Missing) {
            $csv = Join-Path $game 'locale/text.csv'
            (Get-Content -LiteralPath $csv -Raw).Replace('ゲーム開始', 'ゲーム') | Set-Content -LiteralPath $csv -NoNewline -Encoding utf8NoBOM
        }
        Set-Content -LiteralPath (Join-Path $game 'reads.gd') -Value $autoload[$case.Name] -NoNewline
        Set-Content -LiteralPath (Join-Path $game 'main.tscn') -Value "[gd_scene format=3]`n`n[node name=`"Main`" type=`"Node`"]`n`n[node name=`"Child`" type=`"Node`" parent=`".`"]"
        $settings = Join-Path $game 'project.godot'
        (Get-Content -LiteralPath $settings -Raw).Replace('config/name="L10n glyphs"', "config/name=`"L10n glyphs`"`nrun/main_scene=`"res://main.tscn`"`n`n[autoload]`n`nReads=`"*res://reads.gd`"") | Set-Content -LiteralPath $settings -NoNewline
        $run = (& pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') test -Json -Project $game -Runners l10n -Results "$game-results" 2>$null) -join "`n" | ConvertFrom-Json
        $l10n = @($run.runnerResults)[0]
        $failed = @($l10n.failures | ForEach-Object { "$($_.details)" })
        if (-not $case.Missing) { if (-not $run.ok) { $failures += "${what}: no glyph is missing, so l10n should pass: $($failed -join ' | ') $($run.error | ConvertTo-Json -Depth 5 -Compress)" } }
        elseif ($failed.Count -ne 1 -or -not $failed[0].StartsWith($line) -or $failed[0] -match 'get_child|Index|null') { $failures += "${what}: l10n should fail for the glyphs alone: $($failed -join ' | ')" }
        $log = Get-Content -LiteralPath (Join-Path "$game-results" 'l10n/glyphs.log') -Raw
        if ($case.Name -eq 'quiet' -and $log -notmatch 'started from \[res://main\.tscn\]') { $failures += "${what}: current_scene should have the main scene's path: $log" }
        if ($case.Name -eq 'loud' -and $log -notmatch 'SCRIPT ERROR|ERROR:') { $failures += "${what}: the autoload should have printed an error, so this case checks nothing: $log" }
        $late = @($l10n.warnings | Where-Object { $_.rule -eq 'late-exit' })
        if ($late.Count -ne $(if ($case.Name -eq 'loud') { 1 } else { 0 }) -or "$($late | ForEach-Object message)" -match 'waits for it too') { $failures += "${what}: a late-exit warning only for the thread, and not that a player waits: $($late | ConvertTo-Json -Depth 5 -Compress)" }
        if ($case.Name -eq 'guarded') {
            New-Item -ItemType Directory -Force (Join-Path $game 'test/flows') | Out-Null
            Set-Content -LiteralPath (Join-Path $game 'test/flows/child.flow.json') -Value '{ "name": "child", "scene": "res://main.tscn", "steps": [ { "assert": { "node": "Child", "exists": true } } ] }'
            Add-Content -LiteralPath (Join-Path $game 'main.tscn') -Value "`n[node name=`"Title`" type=`"Label`" parent=`".`"]`noffset_left = 300.0`noffset_top = 300.0`noffset_right = 860.0`noffset_bottom = 400.0`ntheme_override_font_sizes/font_size = 64`ntext = `"Menu`""
            $run = (& pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') test -Json -Project $game -Runners 'validate,flows,textsize,layout' -Results "$game-results" 2>$null) -join "`n" | ConvertFrom-Json
            if (-not $run.ok) { $failures += "${what}: validate, flows, textsize and layout should pass: $(@($run.runnerResults | ForEach-Object { $_.failures }) | ConvertTo-Json -Depth 5 -Compress) $($run.error | ConvertTo-Json -Depth 5 -Compress)" }
        }
        Remove-Item -Recurse -Force $game, "$game-results" -ErrorAction SilentlyContinue
    }
    Remove-Item -Recurse -Force $copy, $results -ErrorAction SilentlyContinue
}

if ($failures) { $failures | ForEach-Object { Write-Host "FAIL $_" }; exit 1 }
Write-Host 'l10n reports duplicate, untranslated (empty, fuzzy, short of plurals), missing and too long keys, broken remaps, mismatched localized voice, tables that are not UTF-8 and a plain zh locale, and nothing on a clean project'
exit 0
