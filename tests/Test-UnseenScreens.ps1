#!/usr/bin/env pwsh
# Self-test that textsize and layout do not pass a screen they could not see (#477), on tests/screens-fixture: a listed screen
# whose root is hidden fails by name, a level with only a hidden prompt, a scene with no text and a hidden autoload are warnings,
# the autoloads' own text and buttons are checked (unless "autoloads" is false), and text is measured at the UI scale an autoload
# applies. Needs Godot (GODOT_BIN, or the kit installs it).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
$temp = Join-Path ([IO.Path]::GetTempPath()) "unseen-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
$game = Join-Path $temp 'game'
New-Item -ItemType Directory -Force $temp | Out-Null
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'screens-fixture') -Destination $game -Recurse
function Invoke-Screens {
    $json = pwsh -NoProfile -NonInteractive -File $kit test -Json -Project $game -Runners 'textsize,layout' -Results (Join-Path $temp 'results') 2>$null | ConvertFrom-Json
    $found = @{ Doc = $json }
    foreach ($name in 'textsize', 'layout') {
        $runner = @(if ($json.PSObject.Properties['runnerResults']) { $json.runnerResults | Where-Object runner -eq $name })
        $found[$name] = @{
            Failures = @(if ($runner.Count) { $runner[0].failures | ForEach-Object { "$($_.name): $(@($_.details) -join ' ') $($_.message)" } })
            Warnings = @(if ($runner.Count) { $runner[0].warnings | ForEach-Object { "$($_.rule) $($_.file): $($_.message)" } })
        }
    }
    return $found
}
try {
    $r = Invoke-Screens
    foreach ($name in 'textsize', 'layout') {
        $f = $r[$name].Failures; $w = $r[$name].Warnings
        Assert-True (@($f | Where-Object { $_ -match 'res://pause\.tscn: .*nothing was checked: its 1 .* all hidden' }).Count -eq 1) "${name}: a listed screen whose root is hidden fails by name: $($f -join ' / ')"
        Assert-True (@($f | Where-Object { $_ -match "^$name\.(res://(level|empty)|autoload Console)" }).Count -eq 0 -and @($w | Where-Object { $_ -match '^screen-hidden res://level\.tscn' }).Count -eq 1 -and
            @($w | Where-Object { $_ -match '^screen-empty res://empty\.tscn' }).Count -eq 1 -and @($w | Where-Object { $_ -match '^screen-hidden autoload Console' }).Count -eq 1) "${name}: a level's hidden prompt, a scene with no text and a hidden autoload are warnings: $($w -join ' / ')"
    }
    $text = $r.textsize.Failures -join "`n"
    Assert-True ($text -match 'autoload Hud: subtitle Subtitle font size 40 is 20\.00 px at 1920x1080') "textsize measures the subtitle of an autoload, at the scale the game set: $text"
    Assert-True ($text -match 'menu\.tscn: Version font size 16 is 8\.00 px') 'and the text of a scene at that scale'
    Assert-True ([regex]::Matches($text.Split("`n")[0], 'subtitle Subtitle').Count -le 2) 'an autoload measured with four scenes is reported once'
    Assert-True (@($r.textsize.Warnings | Where-Object { $_ -match '^ui-scale-runtime .*scale factor 0\.5.*where the project has scale factor 1' }).Count -eq 1) "the changed scale is said once: $($r.textsize.Warnings -join ' / ')"
    Assert-True (($r.layout.Failures -join "`n") -match 'desktop autoload Hud Map: off-screen') "layout checks the button of an autoload: $($r.layout.Failures -join ' / ')"

    # Without the autoloads, their problems and warnings go; the scale they set stays.
    foreach ($name in 'textsize', 'layout') {
        $file = Join-Path $game "$name.json"
        $config = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json -AsHashtable
        $config.autoloads = $false
        $config.scenes = @('res://menu.tscn')
        $config | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $file
    }
    $r = Invoke-Screens
    $all = @($r.textsize.Failures) + @($r.textsize.Warnings) + @($r.layout.Failures) + @($r.layout.Warnings)
    Assert-True (@($all | Where-Object { $_ -match 'autoload ' }).Count -eq 0 -and ($r.textsize.Failures -join ' ') -match 'Version' -and $r.layout.Failures.Count -eq 0) "`"autoloads`": false leaves them out: $($all -join ' / ')"
    Set-Content -LiteralPath (Join-Path $game 'layout.json') -Value '{ "autoloads": "no" }'
    $r = Invoke-Screens
    Assert-True ($r.Doc.PSObject.Properties['error'] -and $r.Doc.error.code -eq 'invalid-arguments') "autoloads takes true or false: $(if ($r.Doc.PSObject.Properties['error']) { $r.Doc.error.message })"
} finally {
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}
if ($failures.Count) { throw "$($failures.Count) unseen screen check(s) failed" }
Write-Host 'unseen screens self-test passed'
# The kit runs failed on purpose; GitHub's pwsh wrapper would exit with the last one's code.
exit 0
