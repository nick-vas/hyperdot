#!/usr/bin/env pwsh
# ci/godot/tools/Update-GodotNames.ps1 on the kit's Godot, in a copy: the names a Godot has come back when missing, a name
# the file had stays (an older Godot's), the header names the version, and a second run changes nothing. The checked-in
# file is current: the script adds nothing to it. Needs Godot (GODOT_BIN, or the kit installs it); no display.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$tool = Join-Path $root 'ci/godot/tools/Update-GodotNames.ps1'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
# The kit's Godot, its .NET build when there is one: GodotSharp.dll beside it has the C# names. A GODOT_BIN without it
# (CI sets the standard build) gives way to the .NET build of the same version, set up from the C# example if need be.
function Find-KitGodot([switch]$NetOnly) {
    $kit = [regex]::Match((Get-Content -LiteralPath (Join-Path $root 'ci/godot/lib/Detect.ps1') -Raw), "KitGodotVersion = '(?<v>[\d.]+)'").Groups['v'].Value -replace '\.0$', ''
    $dir = if ($env:GODOT_TOOLS_DIR) { $env:GODOT_TOOLS_DIR } else { Join-Path $HOME '.hyperdot' }
    if (-not (Test-Path -LiteralPath $dir)) { return $null }
    return @(Get-ChildItem -LiteralPath $dir -Recurse -File |
        Where-Object { $_.Name -match "^Godot_v$([regex]::Escape($kit))-stable(_mono)?_(linux\.x86_64|linux\.arm64|win64_console\.exe)$" -and (-not $NetOnly -or $_.Name -match '_mono') } |
        Sort-Object { $_.Name -notmatch '_mono' } | ForEach-Object FullName) | Select-Object -First 1
}
function Test-HasCSharp([string]$Godot) { $Godot -and (Test-Path -LiteralPath (Join-Path (Split-Path $Godot) 'GodotSharp/Api/Release/GodotSharp.dll')) }
$godot = $env:GODOT_BIN
if (-not $godot -or -not (Test-Path -LiteralPath $godot) -or -not (Test-HasCSharp $godot)) {
    $net = Find-KitGodot -NetOnly
    if (-not $net) {
        $null = & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') setup -Json -Quiet -Project (Join-Path $root 'examples/csharp/game') 2>$null
        $net = Find-KitGodot -NetOnly
    }
    if ($net) { $godot = $net }
    elseif (-not $godot -or -not (Test-Path -LiteralPath $godot)) { $godot = Find-KitGodot }
}
if (-not $godot) { throw 'Test-GodotNames: no Godot of the kit''s version found; set GODOT_BIN' }
$env:GODOT_BIN = $godot
$copy = Join-Path ([System.IO.Path]::GetTempPath()) "godot-names-test-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
New-Item -ItemType Directory (Join-Path $copy 'ci/godot') | Out-Null
try {
    $real = Join-Path $root 'ci/godot/godot-names.txt'
    $names = @([System.IO.File]::ReadAllLines($real) | Where-Object { $_ -and -not $_.StartsWith('#') })
    # Node, Vector2 and the C# Mathf gone (they must come back), and an old name only this file has (it must stay).
    $kept = @($names | Where-Object { $_ -cnotin 'Node', 'Vector2', 'Mathf' }) + 'OldGodotOnlyClass'
    [System.IO.File]::WriteAllText((Join-Path $copy 'ci/godot/godot-names.txt'), "# old header`n$($kept -join "`n")`n")
    $r = & pwsh -NoProfile -NonInteractive -File $tool -Root $copy -Godot $env:GODOT_BIN -Json | ConvertFrom-Json
    $text = [System.IO.File]::ReadAllText((Join-Path $copy 'ci/godot/godot-names.txt'))
    $lines = @($text -split "`n" | Where-Object { $_ -and -not $_.StartsWith('#') })
    Assert-True ('Node' -cin @($r.added) -and 'Vector2' -cin @($r.added)) "a class and a built-in type missing from the file come back: $(@($r.added) -join ', ')"
    Assert-True ('OldGodotOnlyClass' -cin $lines) 'a name the file had, which this Godot lacks, stays'
    Assert-True ($text.StartsWith("# Godot $($r.godot)'s class")) "the header names Godot $($r.godot)"
    $sorted = [System.Collections.Generic.List[string]]::new([string[]]$lines); $sorted.Sort([System.StringComparer]::Ordinal)
    Assert-True (($sorted -join ',') -ceq ($lines -join ',')) 'the names are in ordinal order, one per line'
    # In CI the .NET build is set up, so the C# names must be read; locally a standard build may stand in.
    if ($r.csharp) { Assert-True ('Mathf' -cin @($r.added)) 'a C# static class missing from the file comes back (GodotSharp.dll read)' }
    elseif ($env:CI) { Assert-True $false "the C# names were read: $($r.csharpNote)" }
    else { Write-Host "note   $($r.csharpNote)" }
    $again = & pwsh -NoProfile -NonInteractive -File $tool -Root $copy -Godot $env:GODOT_BIN -Json | ConvertFrom-Json
    Assert-True (-not $again.changed -and @($again.added).Count -eq 0) 'a second run changes nothing'
    # The checked-in file: nothing this Godot has is missing from it.
    $known = [System.Collections.Generic.HashSet[string]]::new([string[]]$names, [System.StringComparer]::Ordinal)
    $missing = @($lines | Where-Object { $_ -cne 'OldGodotOnlyClass' -and -not $known.Contains($_) })
    Assert-True ($missing.Count -eq 0) "ci/godot/godot-names.txt has every name of Godot $($r.godot)$(if ($missing) { "; run Update-GodotNames.ps1, missing: $($missing -join ', ')" })"
} finally {
    Remove-Item -LiteralPath $copy -Recurse -Force -ErrorAction SilentlyContinue
}
if ($failures.Count) { Write-Host "$($failures.Count) godot-names check(s) failed"; exit 1 }
Write-Host 'Update-GodotNames.ps1 restores missing names, keeps older ones, and the checked-in list is current'
