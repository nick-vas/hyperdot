#!/usr/bin/env pwsh
# Self-test of the font the text checks look at (tools/text_fonts.gd), on tests/text-fonts-fixture (#476): the textsize runner
# and shot -Locale read a Label's LabelSettings, a RichTextLabel's styles and BBCode fonts, a LineEdit's and an OptionButton's
# font, and a SpinBox's inner field, not only the theme's font for the control. Needs Godot and a display.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}

$work = Join-Path ([IO.Path]::GetTempPath()) "text-fonts-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
Copy-Item -Recurse -LiteralPath (Join-Path $PSScriptRoot 'text-fonts-fixture') -Destination $work
try {
    $doc = pwsh -NoProfile -NonInteractive -File $kit test -Json -Project $work -Runners textsize -Results (Join-Path $work 'results') 2>$null | ConvertFrom-Json
    $runner = @($doc.runnerResults | Where-Object runner -eq 'textsize')[0]
    $details = @(foreach ($f in $runner.failures) { $f.details }) -join "`n"
    foreach ($line in 'TinySettings font size 6 is 6.00 px', 'RichTiny font size 7 is 7.00 px', 'Amount font size 5 is 5.00 px') {
        Assert-True ($details.Contains($line)) "textsize fails $line"
    }
    Assert-True ("$details $(@($runner.warnings | ForEach-Object { $_.message }))" -notmatch 'BigSettings|RichSized') "textsize passes text drawn larger than its theme's size: $details"

    # What the kit reads out of BBCode is what this Godot lays out (4.8 changed which size bold text has). The import is done above.
    if (-not $env:GODOT_BIN -or -not (Test-Path -LiteralPath $env:GODOT_BIN)) {
        $null = & pwsh -NoProfile -NonInteractive -File $kit setup -Json -Quiet -Project (Join-Path $root 'examples/gdscript') 2>$null
        $env:GODOT_BIN = @(Get-ChildItem -LiteralPath $(if ($env:GODOT_TOOLS_DIR) { $env:GODOT_TOOLS_DIR } else { Join-Path $HOME '.hyperdot' }) -Recurse -File |
            Where-Object { $_.Name -match '^Godot_v[\d.]+-stable(_mono)?_(linux\.x86_64|linux\.arm64|win64\.exe)$' } | Sort-Object { $_.Name -match '_mono' } |
            Select-Object -First 1 | ForEach-Object FullName) | Select-Object -First 1
    }
    $probe = @(& $env:GODOT_BIN --headless --path $work -s (Join-Path $work 'probe.gd') -- "--tool=$(Join-Path $root 'ci/godot/tools/text_fonts.gd')" 2>$null | Where-Object { $_ -match '^@@probe' })
    Assert-True ($probe.Count -eq 1 -and $probe[0] -match '^@@probe done \d+') "rich text is read as Godot draws it: $($probe -join '; ')"

    $doc = pwsh -NoProfile -NonInteractive -File $kit shot -Json -Project $work -Resolution 1280x800 -Frames 5 -Locale fr -Pseudo -Output (Join-Path $work 'shots') 2>$null | ConvertFrom-Json
    $shot = @($doc.shots | Where-Object locale -eq 'fr')
    Assert-True ($shot.Count -eq 1 -and $doc.error.code -eq 'shot-text') "shot -Locale fails with shot-text: $($doc.error.message)"
    $found = @(foreach ($t in @($shot.text)) { "$($t.node)|$($t.problem)|$($t.detail)" })
    foreach ($expected in 'WideSettings|cut off|needs * has 150: "Settings"', 'GlyphSettings|missing glyphs|* in "Départ"', 'RichGlyph|missing glyphs|* in "Départ"',
        'RichBold|missing glyphs|"W" in "7 W"', 'RichFont|missing glyphs|"K" in "7 K"', 'RichCut|cut off|needs * px of height, has 30: *',
        'Field|missing glyphs|"Ada" in "Ada"', 'Placeholder|cut off|needs *', 'Choice|missing glyphs|* in "Easy"',
        'CodeMissing|missing glyphs|"始" in "Old 始"', 'BadChar|missing glyphs|*始*', 'Items|missing glyphs|* in "TITLE"') {
        Assert-True (@($found | Where-Object { $_ -like $expected }).Count -eq 1) "shot -Locale finds $expected"
    }
    Assert-True ($found.Count -eq 12) "and nothing else, such as text that scrolls, that is drawn in another font or that code replaced: $($found -join '; ')"
    $pseudo = @(foreach ($s in @($doc.shots | Where-Object locale -eq 'pseudo')) { foreach ($t in @($s.text)) { "$($t.node)|$($t.problem)" } })
    Assert-True ($pseudo -contains 'RichCut|cut off' -and $pseudo -contains 'Field|missing glyphs' -and -not ($pseudo -match '^(TinySettings|BigSettings|RichSized|RichFine|RichScrolls|Keyed|Names|Wrapped)\|')) "-Pseudo does not blame a font for the accents it makes up, nor a label for tags it breaks: $($pseudo -join '; ')"
} finally { Remove-Item -LiteralPath $work -Recurse -Force }

if ($failures.Count) { throw "$($failures.Count) text font check(s) failed" }
Write-Host 'text font self-test passed'
# The last kit run failed on purpose; GitHub's pwsh wrapper would exit with its code.
exit 0
