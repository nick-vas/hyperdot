#Requires -Version 7.6
<#
.SYNOPSIS
    Rewrites ci/godot/godot-names.txt, the names the palette command keeps the classes it writes clear of, from a Godot:
    every engine class, singleton and built-in type (tools/names.gd, run headless), and the C# API's static classes (read
    from the .NET build's GodotSharp.dll). Names already in the file stay, so a game on an older Godot is covered too.

.DESCRIPTION
    -Godot is the binary (default GODOT_BIN). A standard build has no GodotSharp.dll: the C# names already in the file
    stay, and the result says they were not read. The weekly canary runs this with the new Godot after a Godot update.
    Prints one JSON document with -Json: godot (version), added (names new to the file), csharp (whether GodotSharp.dll
    was read), changed.

.EXAMPLE
    pwsh ci/godot/tools/Update-GodotNames.ps1 -Godot ~/.hyperdot/4.8-stable-mono/.../Godot_v4.8-stable_mono_linux.x86_64
#>
[CmdletBinding()]
param(
    [string]$Root = (Join-Path $PSScriptRoot '../../..'),
    [string]$Godot = $env:GODOT_BIN,
    [switch]$Json
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 3.0
$Root = (Resolve-Path -LiteralPath $Root).Path
if (-not $Godot -or -not (Test-Path -LiteralPath $Godot)) { throw "Update-GodotNames.ps1: no Godot at '$Godot' (pass -Godot or set GODOT_BIN)" }
$Godot = (Resolve-Path -LiteralPath $Godot).Path
$file = Join-Path $Root 'ci/godot/godot-names.txt'

$versionText = "$(@(& $Godot --version 2>$null) | Select-Object -Last 1)".Trim()
$v = [regex]::Match($versionText, '^(?<a>\d+)\.(?<b>\d+)(?:\.(?<c>\d+))?')
if (-not $v.Success) { throw "Update-GodotNames.ps1: '$Godot --version' printed '$versionText'" }
$version = "$($v.Groups['a'].Value).$($v.Groups['b'].Value).$(if ($v.Groups['c'].Success) { $v.Groups['c'].Value } else { '0' })"

# Engine names, from the running engine in an empty project.
$project = Join-Path ([System.IO.Path]::GetTempPath()) "godot-names-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
New-Item -ItemType Directory $project | Out-Null
try {
    [System.IO.File]::WriteAllText((Join-Path $project 'project.godot'), "config_version=5`n`n[application]`n`nconfig/name=`"godot-names`"`n")
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'names.gd') -Destination $project
    $out = @(& $Godot --headless --path $project -s res://names.gd 2>$null | ForEach-Object { "$_".Trim() })
} finally {
    Remove-Item -LiteralPath $project -Recurse -Force -ErrorAction SilentlyContinue
}
$start = [array]::IndexOf($out, 'NAMES-START'); $end = [array]::IndexOf($out, 'NAMES-END')
if ($start -lt 0 -or $end -le $start + 1) { throw "Update-GodotNames.ps1: tools/names.gd printed no names on Godot $version`n$($out -join "`n")" }
$found = @($out[($start + 1)..($end - 1)] | Where-Object { $_ -match '^\w+$' })

# The C# API's static classes (GD, Mathf, Colors, ...), from the assembly's metadata: nothing is loaded or run.
# A dll that cannot be read loses the C# names only: the engine's are kept, and the result says why.
$dll = Join-Path (Split-Path $Godot) 'GodotSharp/Api/Release/GodotSharp.dll'
$csharp = $false
$csharpNote = 'no GodotSharp.dll (a standard build), so the C# names were not read'
if (Test-Path -LiteralPath $dll -PathType Leaf) {
    $stream = $null; $pe = $null
    try {
        $stream = [System.IO.File]::OpenRead($dll)
        $pe = [System.Reflection.PortableExecutable.PEReader]::new($stream)
        $md = [System.Reflection.Metadata.PEReaderExtensions]::GetMetadataReader($pe)
        $static = [System.Reflection.TypeAttributes]::Abstract -bor [System.Reflection.TypeAttributes]::Sealed
        $statics = @(foreach ($handle in $md.TypeDefinitions) {
                $type = $md.GetTypeDefinition($handle)
                $public = ($type.Attributes -band [System.Reflection.TypeAttributes]::VisibilityMask) -eq [System.Reflection.TypeAttributes]::Public
                if ($public -and $type.GetDeclaringType().IsNil -and $md.GetString($type.Namespace) -eq 'Godot' -and ($type.Attributes -band $static) -eq $static) {
                    $md.GetString($type.Name)
                }
            })
        if ($statics.Count -gt 0) { $found += $statics; $csharp = $true; $csharpNote = $null }
        else { $csharpNote = "$dll has no static class in the Godot namespace, so no C# names were read" }
    } catch {
        $csharpNote = "$dll could not be read ($($_.Exception.Message)), so the C# names were not read"
    } finally {
        if ($pe) { $pe.Dispose() }
        if ($stream) { $stream.Dispose() }
    }
}

$old = @([System.IO.File]::ReadAllLines($file) | Where-Object { $_ -and -not $_.StartsWith('#') } | ForEach-Object { $_.Trim() })
# Names differ by case only as different names (Sort-Object -Unique would merge them).
$known = [System.Collections.Generic.HashSet[string]]::new([string[]]$old, [System.StringComparer]::Ordinal)
$added = [System.Collections.Generic.List[string]]::new()
foreach ($name in $found) { if ($known.Add($name)) { $added.Add($name) } }
$added.Sort([System.StringComparer]::Ordinal)
$all = [System.Collections.Generic.List[string]]::new($known)
$all.Sort([System.StringComparer]::Ordinal)
# The header names the newest Godot read: an older one adds what it alone had, without claiming the file is its.
$headerVersion = $version
$was = [regex]::Match([System.IO.File]::ReadAllText($file), "^# Godot (?<v>\d+\.\d+\.\d+)'s")
if ($was.Success -and [version]$was.Groups['v'].Value -gt [version]$version) { $headerVersion = $was.Groups['v'].Value }
$text = "# Godot $headerVersion's class, built-in type and singleton names (ClassDB.get_class_list), and the C# API's static classes: the`n" +
"# palette command keeps the classes it writes clear of them. Names older Godots had stay. One name per line. Written by`n" +
"# ci/godot/tools/Update-GodotNames.ps1.`n" + (($all -join "`n") + "`n")
$before = [System.IO.File]::ReadAllText($file)
$changed = $text -cne $before
if ($changed) { [System.IO.File]::WriteAllText($file, $text) }

$result = [ordered]@{ godot = $version; added = @($added); csharp = $csharp; csharpNote = $csharpNote; changed = $changed }
if ($Json) { $result | ConvertTo-Json -Depth 3 }
else {
    Write-Host "Godot ${version}: $($added.Count) new name(s)$(if ($added) { ': ' + ($added -join ', ') })$(if ($csharpNote) { "; $csharpNote" })"
}
