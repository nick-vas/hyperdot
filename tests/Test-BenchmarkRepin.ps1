#!/usr/bin/env pwsh
# benchmark/Update-BenchmarkVersions.ps1 on a copy of the benchmark, without -Notices (no Godot): a dry run writes nothing;
# a move to Godot 4.99.0 and .NET 10 rewrites every game's config/features, Godot.NET.Sdk and prompt, drops an Android-only
# target framework with its comment, leaves recorded runs alone, lists the stale notices and a rewritten line that states a
# platform fact for a person, and adds a dated line to docs/token-benchmark.md; a second run finds nothing to do.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$failures = [System.Collections.Generic.List[string]]::new()
# One fingerprint for the whole copy: a run that must write nothing leaves it as it was.
function Get-TreePrint([string]$Dir) {
    $all = foreach ($file in @(Get-ChildItem -LiteralPath $Dir -Recurse -File | Sort-Object FullName)) { "$($file.FullName)=$((Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash)" }
    return ($all -join "`n").GetHashCode()
}
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}

$copy = Join-Path ([System.IO.Path]::GetTempPath()) "bench-repin-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
try {
    foreach ($part in 'benchmark', 'tests/game-benchmark', 'ci/godot/lib', 'docs') {
        $target = Join-Path $copy $part
        New-Item -ItemType Directory -Force (Split-Path $target) | Out-Null
        Copy-Item -LiteralPath (Join-Path $root $part) -Destination $target -Recurse
    }
    $tool = Join-Path $copy 'benchmark/Update-BenchmarkVersions.ps1'
    $kit = [regex]::Match((Get-Content -LiteralPath (Join-Path $root 'ci/godot/lib/Detect.ps1') -Raw), "KitGodotVersion = '(?<v>[\d.]+)'").Groups['v'].Value
    $kitMinor = ($kit -split '\.')[0..1] -join '.'

    $r = & pwsh -NoProfile -NonInteractive -File $tool -Root $copy -Json | ConvertFrom-Json
    Assert-True ($r.from -eq $kit -and @($r.changed).Count -eq 0) "on the kit's Godot ($kit) there is nothing to move"

    # An Android-only target framework and its comment, as the games had for Godot 4.7's template.
    $csproj = @(Get-ChildItem -LiteralPath (Join-Path $copy 'benchmark/games') -Recurse -File -Filter '*.csproj')[0]
    $text = [System.IO.File]::ReadAllText($csproj.FullName)
    $tfm = [regex]::Match($text, '(?m)^(?<i>[ \t]*)<TargetFramework>')
    [System.IO.File]::WriteAllText($csproj.FullName, $text.Insert($tfm.Index + $tfm.Length - '<TargetFramework>'.Length - $tfm.Groups['i'].Length,
        "$($tfm.Groups['i'].Value)<!-- The prebuilt Android template runs .NET 9. -->`n$($tfm.Groups['i'].Value)<TargetFramework Condition=`" '`$(GodotTargetPlatform)' == 'android' `">net9.0</TargetFramework>`n"))
    # A recorded run that names the kit's Godot as a prompt does: history, which must not move.
    $runs = Join-Path $copy 'benchmark/reference-runs'
    New-Item -ItemType Directory -Force $runs | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $runs 'planted.json'), "{ `"prompt`": `"A test in this Godot $kitMinor game fails. Godot $kit is at the path.`" }")
    $runsBefore = @(Get-ChildItem -LiteralPath $runs -Recurse -File | ForEach-Object { [System.IO.File]::ReadAllText($_.FullName) }) -join ''

    $print = Get-TreePrint $copy
    $dry = & pwsh -NoProfile -NonInteractive -File $tool -Root $copy -To 4.99.0 -DryRun -Json | ConvertFrom-Json
    Assert-True (@($dry.changed).Count -gt 20 -and (Get-TreePrint $copy) -eq $print) "a dry run lists $(@($dry.changed).Count) files and writes none"

    # A version whose digits are one of a programme's required terms ("Godot 4.20" and the term 20) is refused, and so
    # is -Notices without a Godot: both before anything is written.
    $out = & pwsh -NoProfile -NonInteractive -File $tool -Root $copy -To 4.20.0 -Json 2>&1
    Assert-True ($LASTEXITCODE -ne 0 -and ($out -join ' ') -match "requires '20'" -and (Get-TreePrint $copy) -eq $print) 'a move whose prompt would hold a required term (4.20) stops and writes nothing'
    $out = & pwsh -NoProfile -NonInteractive -File $tool -Root $copy -To 4.99.0 -Notices -Godot (Join-Path $copy 'no-such-godot') -Json 2>&1
    Assert-True ($LASTEXITCODE -ne 0 -and ($out -join ' ') -match 'needs Godot' -and (Get-TreePrint $copy) -eq $print) '-Notices without a Godot stops and writes nothing'

    $r = & pwsh -NoProfile -NonInteractive -File $tool -Root $copy -To 4.99.0 -Json | ConvertFrom-Json
    $moved = [System.IO.File]::ReadAllText($csproj.FullName)
    Assert-True ($moved.Contains('Godot.NET.Sdk/4.99.0') -and $moved -notmatch 'android' -and $moved -notmatch 'Android') "the csproj moves to 4.99.0 and loses its Android-only target and comment"
    $stale = @(foreach ($file in Get-ChildItem -LiteralPath (Join-Path $copy 'benchmark/games') -Recurse -File) {
            $t = [System.IO.File]::ReadAllText($file.FullName)
            if ($file.Name -eq 'project.godot' -and $t -match "config/features=PackedStringArray\(`"$([regex]::Escape($kitMinor))`"") { $file.FullName }
            if ($file.Extension -eq '.csproj' -and $t.Contains("Godot.NET.Sdk/$kit")) { $file.FullName }
            if ($file.Extension -eq '.json' -and $t -match "Godot $([regex]::Escape($kit))\b|Godot $([regex]::Escape($kitMinor))(?![\d.])") { $file.FullName }
        })
    Assert-True ($stale.Count -eq 0) "no game's project, csproj or stage still names $kitMinor$(if ($stale) { ': ' + (($stale | Select-Object -First 3) -join ', ') })"
    $prompts = [System.IO.File]::ReadAllText((Join-Path $copy 'benchmark/game-benchmark.json'))
    Assert-True ($prompts.Contains('Godot 4.99.0 is at the path') -and $prompts.Contains('Godot 4.99 ')) 'the prompts name 4.99.0 and 4.99'
    $drift = [System.IO.File]::ReadAllText((Join-Path $copy 'benchmark/drift-benchmark.json'))
    Assert-True ($drift.Contains('Godot 4.99.0 is at the path') -and -not $drift.Contains("Godot $kit")) 'the drift benchmark''s prompt moves too'
    $fixture = @(Get-ChildItem -LiteralPath (Join-Path $copy 'tests/game-benchmark') -Recurse -File -Filter '*.json' | Where-Object { [System.IO.File]::ReadAllText($_.FullName) -match 'Godot 4\.99' })
    Assert-True ($fixture.Count -gt 0 -and @(Get-ChildItem -LiteralPath (Join-Path $copy 'tests/game-benchmark') -Recurse -File -Filter '*.json' | Where-Object { [System.IO.File]::ReadAllText($_.FullName) -match "Godot $([regex]::Escape($kitMinor))(?![\d.])" }).Count -eq 0) "the benchmark's own test fixtures move too ($($fixture.Count) files)"
    $runsAfter = @(Get-ChildItem -LiteralPath $runs -Recurse -File | ForEach-Object { [System.IO.File]::ReadAllText($_.FullName) }) -join ''
    Assert-True ($runsAfter -ceq $runsBefore) 'recorded runs are left as they were'
    Assert-True (@($r.review | Where-Object { $_ -match 'THIRD-PARTY-NOTICES\.txt is from Godot' }).Count -gt 0) 'the notices are listed as stale without -Notices'
    Assert-True (@($r.review | Where-Object { $_ -match 'DESIGN\.md:\d+ .*Godot 4\.99 cannot export C# to the Web' }).Count -gt 0) 'a rewritten line that states a platform fact is listed for a person'
    Assert-True ([System.IO.File]::ReadAllText((Join-Path $copy 'docs/token-benchmark.md')) -match "moved from Godot $([regex]::Escape($kit)) and \.NET \d+ to 4\.99\.0 and \.NET \d+") 'docs/token-benchmark.md gains a dated line'
    $again = & pwsh -NoProfile -NonInteractive -File $tool -Root $copy -To 4.99.0 -Json | ConvertFrom-Json
    Assert-True ($again.from -eq '4.99.0' -and @($again.changed).Count -eq 0) 'a second run finds nothing to move'
} finally {
    Remove-Item -LiteralPath $copy -Recurse -Force -ErrorAction SilentlyContinue
}
if ($failures.Count) { Write-Host "$($failures.Count) benchmark repin check(s) failed"; exit 1 }
Write-Host 'Update-BenchmarkVersions.ps1 moves every game, prompt and pin together, and lists what a person must read'
