#!/usr/bin/env pwsh
# Self-test of the credits generator on tests/credits-fixture (one of each case: a CC BY credit, a CC BY 3.0 credit without
# its title, MIT from the standard text, OFL from the asset's own licence file, CC0 thanks, commissioned work assigned to the
# studio, commissioned work under a credit licence, MPL-2.0 with its source URL, and four errors), then the `credits` command end to end on its
# clean sub-project, which reads the engine's notices from Godot (needs Godot). A file of the same name that the kit did not
# write stops the command before anything is written (#539); its own files, also those from before the mark, are updated.
# Asset files with no entry in assets.json are named as warnings (#538).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
foreach ($lib in 'Common', 'Credits') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
$fixture = Join-Path $PSScriptRoot 'credits-fixture'
$out = Join-Path ([IO.Path]::GetTempPath()) "credits-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}

try {
    $r = New-GameCredits -ManifestPath (Join-Path $fixture 'assets.json') -OutDir $out -GameName 'Credits Fixture' `
        -LicenceTextDir (Join-Path $root 'ci/godot/templates/licences') -EngineNoticesJson (Join-Path $fixture 'engine-notices.json')
    $errors = @($r.errors | ForEach-Object { "$($_.code) $($_.path)" })
    $warnings = @($r.warnings | ForEach-Object { "$($_.code) $($_.path)" })
    Assert-True ($errors -contains 'credit-author-missing art/no_author.png') 'CC BY without an author is an error'
    Assert-True ($errors -contains 'licence-blocked music/theme.ogg') 'a non-commercial licence is an error'
    Assert-True ($errors -contains 'copyright-missing shaders/water.gdshader') 'MIT without a copyright line is an error'
    Assert-True ($errors -contains 'source-offer-missing addons/rust_ai/**') 'MPL-2.0 whose source is not a URL is an error'
    Assert-True ($errors.Count -eq 4) "only those four errors: $($errors -join ' | ')"
    Assert-True ($warnings -contains 'mpl-modified addons/rust_ai/**') 'modified MPL-2.0 files warn that the changes are MPL-2.0 too'
    Assert-True (-not ($errors -match 'rust_physics') -and -not ($warnings -match 'rust_physics')) 'MPL-2.0 with a source URL and no copyright line is fine'
    Assert-True ($warnings -contains 'credit-title-missing art/castle/**') 'CC BY 3.0 without a title warns'
    Assert-True (-not ($warnings -match 'art/boss')) 'commissioned work under its agreement is not warned about as a bought asset'
    Assert-True (-not $r.ok) 'errors make the result not ok'

    $md = Get-Content -LiteralPath (Join-Path $out 'CREDITS.md') -Raw
    Assert-True ($md -match '"Knight Sprite" by Jane Doe \(https://opengameart\.org/content/knight\), licensed under CC BY 4\.0') 'a CC BY credit names title, author, source and licence'
    Assert-True ($md -match 'Ann Lee .*; modified: recoloured') 'a modified work says so'
    Assert-True ($md -match 'Rain by Kenney \(CC0 1\.0\)') 'CC0 works get a thank-you line'
    Assert-True ($md -notmatch 'art/player') 'the game''s own work is not credited as third-party'
    Assert-True ($md -notmatch 'art/boss|Ivy Ng') 'commissioned work assigned to the studio is not credited as third-party'
    Assert-True ($md -match '"Last Light" by Max Mo, licensed under CC BY 4\.0') 'commissioned work under a credit licence gets its credit, with no source URL asked for'

    $notices = Get-Content -LiteralPath (Join-Path $out 'THIRD-PARTY-NOTICES.txt') -Raw
    Assert-True ($notices -match 'Copyright \(c\) 2021 Sam Roe' -and $notices -match 'Permission is hereby granted') 'MIT notices carry the copyright line and the licence text'
    Assert-True ($notices -notmatch '<year>|<copyright holders>') 'no template placeholders are left'
    Assert-True ($notices -match 'The source code of these files is available at https://github\.com/example/rust-physics under the MPL 2\.0 licence' -and $notices -match 'Mozilla Public License Version 2\.0') 'MPL-2.0 notices say where the source is and carry the licence text'
    Assert-True ($notices -match 'Sample Sans Project Authors' -and $notices -match 'SIL Open Font License') 'the font ships its own licence file'
    Assert-True ($notices -match 'Godot Engine 4\.7\.2' -and $notices -match 'The FreeType Project' -and $notices -match 'based in part on the work of the FreeType Team') 'the engine''s notices and its components'' licences are included'

    $json = Get-Content -LiteralPath (Join-Path $out 'credits.json') -Raw | ConvertFrom-Json
    Assert-True ($json.schema -eq 'game-credits/1' -and @($json.sections | Where-Object id -eq 'attribution').entries.Count -ge 2) 'credits.json has the attribution section for the in-game screen'

    # End to end: the command reads Godot's own notices from the engine.
    $clean = Join-Path $fixture 'clean'
    $cleanOut = Join-Path $out 'clean'
    $d = pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') credits -Json -Project $clean -Output $cleanOut 2>$null | ConvertFrom-Json
    Assert-True ($d.ok -and $d.credits.credits -eq 1 -and $d.credits.notices -ge 2) "credits on a clean manifest passes: $($d | ConvertTo-Json -Depth 4 -Compress)"
    $engine = Get-Content -LiteralPath (Join-Path $cleanOut 'THIRD-PARTY-NOTICES.txt') -Raw
    Assert-True ($engine -match 'Godot Engine contributors' -and $engine -match 'FreeType') 'the command includes the engine''s real notices'
    $bad = pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') credits -Json -Project $fixture -Output (Join-Path $out 'bad') 2>$null | ConvertFrom-Json
    Assert-True (-not $bad.ok -and $bad.error.code -eq 'credits-invalid' -and @($bad.credits.errors).Count -eq 4) 'the command fails with credits-invalid and lists the problems'

    # A file nobody listed is the usual way a credit goes missing: a warning names each (#538), in a game that otherwise passes.
    $game = Join-Path $out 'unlisted'
    Copy-Item -Recurse -LiteralPath $clean -Destination $game
    function Invoke-GameCredits { return pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') credits -Json -Project $game 2>$null | ConvertFrom-Json -AsHashtable }
    function Get-UnlistedPaths($Doc) { return @($Doc['credits']['warnings'] | Where-Object { $_['code'] -eq 'asset-not-listed' } | ForEach-Object { $_['path'] }) }
    foreach ($file in 'art/a.png', 'fonts/f.ttf', 'art/own/b.png', 'raw/c.png', 'addons/kit/icon.png') { $null = New-Item -ItemType File -Force -Path (Join-Path $game $file) }
    $null = New-Item -ItemType File -Path (Join-Path $game 'raw/.gdignore')
    Set-Content -LiteralPath (Join-Path $game 'assets.json') -Value '{ "assets": [ { "path": "art/own/**", "source": "own", "licence": "own" } ] }'
    $d = Invoke-GameCredits
    Assert-True ($d['ok'] -and $d['credits']['unlisted'] -eq 2 -and (@(Get-UnlistedPaths $d) -join ' ') -ceq 'art/a.png fonts/f.ttf') "a picture and a font with no entry are named, and only those: $($d['credits'] | ConvertTo-Json -Depth 4 -Compress)"
    Set-Content -LiteralPath (Join-Path $game 'assets.json') -Value '{ "assets": [ { "path": "**", "source": "own", "licence": "own" } ] }'
    $d = Invoke-GameCredits
    Assert-True ($d['ok'] -and $d['credits']['unlisted'] -eq 0 -and @(Get-UnlistedPaths $d).Count -eq 0) 'no warning when every file has an entry'
    foreach ($i in 1..60) { $null = New-Item -ItemType File -Force -Path (Join-Path $game "art/many/$i.png") }
    Set-Content -LiteralPath (Join-Path $game 'assets.json') -Value '{ "assets": [] }'
    $d = Invoke-GameCredits
    Assert-True ($d['ok'] -and $d['credits']['unlisted'] -eq 63 -and @(Get-UnlistedPaths $d).Count -eq 50) 'an empty assets.json: 50 files are named, all 63 are counted'

    # A file someone wrote by hand is never replaced (#539): credits-not-generated names it, and none of the three is written.
    function Invoke-CleanCredits([string]$Folder) {
        $doc = pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') credits -Json -Project $clean -Output $Folder 2>$null | ConvertFrom-Json -AsHashtable
        $problem = if ($doc['error']) { $doc['error'] } else { @{} }
        return [pscustomobject]@{ Ok = [bool]$doc['ok']; Code = "$($problem['code'])"; Message = "$($problem['message'])" }
    }
    $names = 'CREDITS.md', 'credits.json', 'THIRD-PARTY-NOTICES.txt'
    $byHand = [ordered]@{ 'CREDITS.md' = "# My game: credits`n`nThanks to Ana for the music."; 'credits.json' = '{ "team": ["Ana"] }'; 'THIRD-PARTY-NOTICES.txt' = 'Notices I collected' }
    foreach ($name in $byHand.Keys) {
        $handOut = Join-Path $out "hand-$name"
        New-Item -ItemType Directory -Force -Path $handOut | Out-Null
        Set-Content -LiteralPath (Join-Path $handOut $name) -Value $byHand[$name]
        $d = Invoke-CleanCredits $handOut
        Assert-True (-not $d.Ok -and $d.Code -eq 'credits-not-generated' -and $d.Message.Contains($name)) "a hand-written $name stops credits, named: $($d.Code) $($d.Message)"
        Assert-True ($d.Message.Contains('-Output') -eq ($name -ne 'THIRD-PARTY-NOTICES.txt')) "-Output is offered for $name only when export does not ship that file"
        Assert-True ((Get-Content -LiteralPath (Join-Path $handOut $name) -Raw).Trim() -eq $byHand[$name]) "the hand-written $name is left as it was"
        Assert-True (@(Get-ChildItem -LiteralPath $handOut -File).Count -eq 1) "nothing is written beside the hand-written $name"
    }

    # The kit's own files are updated: with the mark, without it (written before #539), with Windows line ends, and when empty.
    Assert-True ((Get-Content -LiteralPath (Join-Path $cleanOut 'CREDITS.md') -TotalCount 1) -match 'Generated by hyperdot credits') 'CREDITS.md says that it is generated'
    $fresh = Get-Content -LiteralPath (Join-Path $cleanOut 'CREDITS.md') -Raw
    $old = $fresh -replace '(?s)^<!--.*?-->\r?\n', ''
    $own = [ordered]@{ 'marked' = ($fresh -replace '(?m)^- .*$', '- Old Work by Someone'); 'from before the mark' = $old; 'from before the mark, with CRLF' = ($old -replace '\r?\n', "`r`n"); 'empty' = '' }
    foreach ($kind in $own.Keys) {
        foreach ($name in $names) { Copy-Item -LiteralPath (Join-Path $cleanOut $name) -Destination (Join-Path $out $name) -Force }
        Set-Content -LiteralPath (Join-Path $out 'CREDITS.md') -Value $own[$kind] -NoNewline
        $d = Invoke-CleanCredits $out
        Assert-True ($d.Ok -and (Get-Content -LiteralPath (Join-Path $out 'CREDITS.md') -Raw) -eq $fresh) "a generated CREDITS.md ($kind) is updated: $($d.Code) $($d.Message)"
    }
    # One from before the mark is the kit's only when it says exactly what the credits.json beside it says.
    $edits = [ordered]@{ 'a paragraph' = $old + "`nThanks to Ana for the music."; 'a list line' = $old -replace '## Engine', "- Music by Ana`n`n## Engine" }
    foreach ($kind in $edits.Keys) {
        foreach ($name in $names) { Copy-Item -LiteralPath (Join-Path $cleanOut $name) -Destination (Join-Path $out $name) -Force }
        Set-Content -LiteralPath (Join-Path $out 'CREDITS.md') -Value $edits[$kind] -NoNewline
        $d = Invoke-CleanCredits $out
        Assert-True (-not $d.Ok -and $d.Code -eq 'credits-not-generated' -and (Get-Content -LiteralPath (Join-Path $out 'CREDITS.md') -Raw) -eq $edits[$kind]) "an older generated CREDITS.md with $kind added by hand is kept"
    }
    $lines = Join-Path $out 'lines'
    New-Item -ItemType Directory -Force -Path $lines | Out-Null
    Set-Content -LiteralPath (Join-Path $lines 'assets.json') -Value '{ "assets": [ { "path": "a.png", "title": "Knight", "author": "Jane Doe", "source": "https://example.org/a", "licence": "CC-BY-4.0", "modified": "recoloured\nresized" } ] }'
    $null = New-GameCredits -ManifestPath (Join-Path $lines 'assets.json') -OutDir $lines
    $page = Join-Path $lines 'CREDITS.md'
    Set-Content -LiteralPath $page -Value ((Get-Content -LiteralPath $page -Raw) -replace '(?s)^<!--.*?-->\r?\n', '') -NoNewline
    Assert-True ((Get-Content -LiteralPath $page) -contains 'resized' -and (Test-GeneratedCredits $page)) 'an older generated CREDITS.md with a credit over two lines is known as the kit''s'

    # A Godot that fails is an error, not a quiet success: engine-notices-failed, and an earlier complete notices file stays.
    $failBin = Join-Path $out $(if ($IsWindows) { 'fail-godot.cmd' } else { 'fail-godot.sh' })
    Set-Content -LiteralPath $failBin -Value $(if ($IsWindows) { "@exit /b 1" } else { "#!/bin/sh`nexit 1" }) -Encoding ascii
    if (-not $IsWindows) { chmod +x $failBin }
    $keepOut = Join-Path $out 'keep'
    New-Item -ItemType Directory -Force -Path $keepOut | Out-Null
    Set-Content -LiteralPath (Join-Path $keepOut 'THIRD-PARTY-NOTICES.txt') -Value 'earlier complete notices'
    $savedBin = $env:GODOT_BIN; $savedInstalled = $env:HYPERDOT_INSTALLED
    try {
        $env:GODOT_BIN = $failBin; $env:HYPERDOT_INSTALLED = $null
        $failed = pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') credits -Json -Project $clean -Output $keepOut 2>$null | ConvertFrom-Json
    } finally { $env:GODOT_BIN = $savedBin; $env:HYPERDOT_INSTALLED = $savedInstalled }
    Assert-True (-not $failed.ok -and $failed.error.code -eq 'engine-notices-failed') "a failing Godot gives engine-notices-failed: $($failed | ConvertTo-Json -Depth 3 -Compress)"
    Assert-True ((Get-Content -LiteralPath (Join-Path $keepOut 'THIRD-PARTY-NOTICES.txt') -Raw).Trim() -eq 'earlier complete notices') 'a failed engine read leaves the earlier notices file alone'
} finally {
    Remove-Item -LiteralPath $out -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures.Count) { throw "$($failures.Count) credits check(s) failed" }
Write-Host 'credits self-test passed'
# The last kit run failed on purpose; GitHub's pwsh wrapper would exit with its code.
exit 0
