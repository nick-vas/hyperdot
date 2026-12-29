#Requires -Version 7.6
<#
.SYNOPSIS
    Checks the scripts of ci/godot/templates/joins, and the faults docs/addons.md tells of, on the real add-ons: each pin of
    ci/godot/addons-smoke.json is downloaded, imported in an empty project of its own and used by its load script
    (tests/addon-smoke/<id>/). Prints one JSON document with -Json (schema hyperdot-addons-smoke-check/1, docs/json.md).
.DESCRIPTION
    IT RUNS OTHER PEOPLE'S CODE WITH YOUR RIGHTS, so only a person starts it: no workflow may. A tag that moved or a file that was
    replaced stops before anything of it runs. An error line that Godot prints during the import fails the add-on, as it stops
    the kit's own commands, unless the pin names it under importFaults. A known fault that no longer happens is reported, so that its
    row and its script can go. Every pin needs a row in docs/addons.md or a "why".
    -Id takes a comma list; without it, all. Needs GODOT_BIN (or -Godot), git, and for the C# ones .NET and a mono Godot.
#>
[CmdletBinding()]
param([string[]]$Id, [string]$Godot = $env:GODOT_BIN, [int]$TimeoutSec = 60, [switch]$Json,
    # For the self-test: other pins, load scripts and join scripts, and a folder with <id>.zip instead of a download.
    [string]$Pins, [string]$Cases, [string]$Joins, [string]$Source)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 3.0
$root = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../../..')).Path
foreach ($lib in 'Common', 'Setup') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
$script:QuietMode = [bool]$Json; $script:JsonMode = [bool]$Json
if (-not $Pins) { $Pins = Join-Path $root 'ci/godot/addons-smoke.json' }
if (-not $Cases) { $Cases = Join-Path $root 'tests/addon-smoke' }
if (-not $Joins) { $Joins = Join-Path $root 'ci/godot/templates/joins' }

function Get-PinValue($Entry, [string]$Name, $Otherwise = $null) {
    $property = $Entry.PSObject.Properties[$Name]
    if ($property) { return $property.Value }
    return $Otherwise
}

# The pinned files, checked before anything of them runs.
function Copy-PinnedAddon($Entry, [string]$Game, [string]$Temp) {
    $to = Join-Path $Temp 'src'
    $asset = Get-PinValue $Entry 'asset'
    if ($asset) {
        $zip = Join-Path $Temp 'addon.zip'
        if ($Source) { Copy-Item -LiteralPath (Join-Path $Source "$($Entry.id).zip") -Destination $zip }
        else {
            try { Invoke-WebRequest "https://github.com/$($Entry.repo)/releases/download/$($Entry.ref)/$asset" -OutFile $zip -TimeoutSec 120 }
            catch { throw "fetch: $asset of $($Entry.repo) $($Entry.ref): $($_.Exception.Message)" }
        }
        $sum = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($sum -ne $Entry.sha256) { throw "pin: $asset has SHA-256 $sum, not the pinned one" }
        Expand-Archive -LiteralPath $zip -DestinationPath $to
    }
    else {
        $said = @(& git -c advice.detachedHead=false clone -q --depth 1 --branch $Entry.ref "https://github.com/$($Entry.repo).git" $to 2>&1)
        if ($LASTEXITCODE) { throw "fetch: git clone of $($Entry.repo) $($Entry.ref) failed ($LASTEXITCODE): $($said -join ' ')" }
        $head = & git -C $to rev-parse HEAD
        if ($head -ne $Entry.commit) { throw "pin: $($Entry.ref) is now $head, not the pinned commit" }
    }
    $from = Join-Path $to $Entry.folder
    if (-not (Test-Path -LiteralPath $from)) { throw "pin: no $($Entry.folder) in $($Entry.ref)" }
    New-Item -ItemType Directory -Force (Split-Path (Join-Path $Game $Entry.folder)) | Out-Null
    Copy-Item -Recurse -LiteralPath $from -Destination (Join-Path $Game $Entry.folder)
}

function Copy-Join($Entry, [string]$To) {
    New-Item -ItemType Directory -Force $To | Out-Null
    foreach ($file in @(Get-PinValue $Entry 'joins' @())) { Copy-Item -LiteralPath (Join-Path $Joins $file) -Destination $To }
}

function Invoke-Dotnet([string]$What, [string[]]$Arguments, [string]$Temp) {
    $log = Join-Path $Temp 'dotnet.log'
    if ((Invoke-Logged 'dotnet' $Arguments $log -TimeoutSec 600) -ne 0) {
        $said = @(Get-Content -LiteralPath $log | Where-Object { $_ -match 'error|Failed |Assert' } | Select-Object -Unique -First 5)
        throw "${What}: $($said -join ' | ')"
    }
    return @(Get-Content -LiteralPath $log)
}

# A NuGet package joins Example.Core: its tests run in a copy that has the package. NuGet never replaces a published version.
function Test-Package($Entry, $Result, [string]$Temp) {
    $core = Join-Path $Temp 'src/Example.Core'; $tests = Join-Path $Temp 'tests/Example.Core.Tests'
    $from = Join-Path $root 'examples/csharp'
    foreach ($file in @(Get-ChildItem -LiteralPath $from -Recurse -File)) {
        $path = [System.IO.Path]::GetRelativePath($from, $file.FullName)
        if ($path -match '(^|[\\/])(bin|obj|\.godot|test-results)[\\/]') { continue }
        New-Item -ItemType Directory -Force (Split-Path (Join-Path $Temp $path)) | Out-Null
        Copy-Item -LiteralPath $file.FullName -Destination (Join-Path $Temp $path)
    }
    $Result.stage = 'fetch'
    $null = Invoke-Dotnet 'fetch' @('add', $core, 'package', $Entry.package, '--version', $Entry.ref) $Temp
    Copy-Join $Entry (Join-Path $core 'Joins')
    foreach ($file in @(Get-ChildItem -LiteralPath (Join-Path $Cases $Entry.id) -File)) { Copy-Item -LiteralPath $file.FullName -Destination $tests }
    $Result.stage = 'run'
    $filter = @(Get-ChildItem -LiteralPath (Join-Path $Cases $Entry.id) -File -Filter '*Tests.cs' | ForEach-Object { "FullyQualifiedName~$($_.BaseName)" }) -join '|'
    $said = Invoke-Dotnet 'run' @('test', $tests, '--filter', $filter) $Temp
    $passed = @($said | Select-String -Pattern 'Passed:\s+(\d+)' | ForEach-Object { [int]$_.Matches[0].Groups[1].Value }) | Select-Object -Last 1
    if ($passed) { $Result.checks = @("$passed tests of $($Entry.package) $($Entry.ref) pass") }
}

function Test-Project($Entry, $Result, [string]$Temp) {
    $game = Join-Path $Temp 'game'
    New-Item -ItemType Directory -Force $game | Out-Null
    Copy-PinnedAddon $Entry $game $Temp
    foreach ($file in @(Get-ChildItem -LiteralPath (Join-Path $Cases $Entry.id) -File)) { Copy-Item -LiteralPath $file.FullName -Destination $game }
    Copy-Item -LiteralPath (Join-Path $root 'tests/addon-smoke/smoke_base.gd') -Destination $game
    Copy-Join $Entry (Join-Path $game 'joins')
    $project = Join-Path $game 'project.godot'
    if (-not (Test-Path -LiteralPath $project)) {
        $lines = @('config_version=5', '', '[application]', "config/name=`"addon-smoke-$($Entry.id)`"")
        $autoloads = Get-PinValue $Entry 'autoloads'
        if ($autoloads) { $lines += '', '[autoload]'; $lines += @($autoloads.PSObject.Properties | ForEach-Object { "$($_.Name)=`"*res://$($Entry.folder)/$($_.Value)`"" }) }
        $plugin = Get-PinValue $Entry 'plugin'
        if ($plugin) { $lines += '', '[editor_plugins]', "enabled=PackedStringArray(`"res://$($Entry.folder)/$plugin`")" }
        Set-Content -LiteralPath $project -Value $lines
    }
    Set-Content -LiteralPath (Join-Path $game 'smoke.tscn') -Value "[gd_scene load_steps=2 format=3]`n[ext_resource type=`"Script`" path=`"res://smoke.gd`" id=`"1`"]`n[node name=`"Smoke`" type=`"Node`"]`nscript = ExtResource(`"1`")"

    $Result.stage = 'import'
    $csproj = @(Get-ChildItem -LiteralPath $game -File -Filter '*.csproj')
    if ($csproj.Count) { $null = Invoke-Dotnet 'import: the build failed' @('build', $csproj[0].FullName) $Temp }
    # Native add-ons can abort the first import of a clean project on 4.8 (exit 134) and pass the second.
    $log = Join-Path $Temp 'import.log'
    $import = Invoke-GodotRetried -FilePath $Godot -ArgumentList '--headless', '--path', $game, '--import' -LogFile $log -What "the import of $($Entry.id)"
    $Result.importRetries = $import.Retries
    if ($import.Code) { throw "import: Godot exited with $($import.Code)" }
    # The lines the kit's own commands stop on, each matched to a fault the pin names.
    $faults = Get-PinValue $Entry 'importFaults'
    $named = @(if ($faults) { $faults.PSObject.Properties })
    $said = @(Get-GodotLogErrors $log | ForEach-Object { "$_".Trim() } | Select-Object -Unique)
    $Result.importFaults = @($named | Where-Object { $pattern = $_.Value; @($said | Where-Object { $_ -match $pattern }).Count } | ForEach-Object Name)
    $Result.importErrors = @($said | Where-Object { $line = $_; -not @($named | Where-Object { $line -match $_.Value }).Count } | Select-Object -First 5)
    if ($Result.importErrors.Count) { throw "import: Godot printed errors: $($Result.importErrors -join ' | ')" }

    $Result.stage = 'run'
    $log = Join-Path $Temp 'run.log'
    $arguments = @('--headless', '--path', $game, 'res://smoke.tscn'); $own = @(Get-PinValue $Entry 'arguments' @())
    if ($own.Count) { $arguments += @('--') + $own }
    $code = Invoke-Logged $Godot $arguments $log -DoneLine '^\[smoke\] done$' -TimeoutSec $TimeoutSec
    $lines = @(Get-Content -LiteralPath $log)
    $Result.checks = @(@($lines -match '^\[smoke\] ok ') -replace '^\[smoke\] ok ')
    $failed = @(@($lines -match '^\[smoke\] fail ') -replace '^\[smoke\] fail ')
    $happened = @(@($lines -match '^\[smoke\] fault ') -replace '^\[smoke\] fault ')
    $errors = @($lines -match '^(SCRIPT ERROR|ERROR): ' | Select-Object -Unique)
    if ($lines -notcontains '[smoke] done') { throw "run: never finished (exit $code)$(if ($errors.Count) { ': ' + (@($errors | Select-Object -First 5) -join ' | ') })" }
    $known = @(Get-PinValue $Entry 'knownFaults' @())
    $Result.newFaults = @($happened | Where-Object { $_ -notin $known })
    $Result.fixedFaults = @($known | Where-Object { $_ -notin $happened }) + @($named | ForEach-Object Name | Where-Object { $_ -notin $Result.importFaults })
    if ($failed.Count -or $Result.newFaults.Count) { throw "run: $(@($failed + $Result.newFaults) -join '; ')" }
    # A script error or a C# exception ends the check it is in and nothing else, so the checks after it would be missing without a word.
    # "runErrors" in the pin is a regex for one that depends on the machine and stops no check.
    $allowed = Get-PinValue $Entry 'runErrors'
    $thrown = @($errors -match '^SCRIPT ERROR: |^ERROR: .*Exception\b' | Where-Object { -not $allowed -or $_ -notmatch $allowed })
    if ($thrown.Count) { throw "run: $(@($thrown | Select-Object -First 5) -join ' | ')" }
    if ($code) { throw "run: every check ran, then Godot $(if ($script:LastLoggedRun.StoppedAfterDone) { 'did not exit' } else { "exited with $code" })" }
    # Other errors may be what a check wanted to see, so they are only told.
    $Result.runErrors = @($errors | Select-Object -First 5)
}

function Test-Addon($Entry) {
    $temp = Join-Path ([System.IO.Path]::GetTempPath()) "addon-smoke-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
    New-Item -ItemType Directory -Force $temp | Out-Null
    $result = [ordered]@{ id = $Entry.id; ref = $Entry.ref; ok = $false; stage = 'fetch'; importRetries = 0; importFaults = @(); importErrors = @(); runErrors = @(); checks = @(); newFaults = @(); fixedFaults = @(); message = '' }
    try {
        if (Get-PinValue $Entry 'package') { Test-Package $Entry $result $temp } else { Test-Project $Entry $result $temp }
        if (-not $result.checks.Count) { throw 'run: nothing was checked' }
        $result.ok = $true; $result.stage = 'done'
        $result.message = if ($result.fixedFaults.Count) { "no longer happens, so correct the pin, docs/addons.md and the script: $($result.fixedFaults -join ', ')" } else { "$($result.checks.Count) check(s)$(if ($result.runErrors.Count) { ", and Godot printed: $($result.runErrors -join ' | ')" })" }
    }
    catch { $result.message = "$($_.Exception.Message)" }
    finally { if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Recurse -Force } }
    return $result
}

# `pwsh <file> -Id a,b` passes one string.
$wanted = @($Id | ForEach-Object { "$_" -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$addons = @((Get-Content -LiteralPath $Pins -Raw | ConvertFrom-Json).addons)
$unknown = @($wanted | Where-Object { $_ -notin $addons.id })
if ($unknown.Count) { throw "No add-on '$($unknown -join "', '")' among the pins: $($addons.id -join ', ')" }
if (-not $Godot -or -not (Test-Path -LiteralPath $Godot)) { throw 'Set GODOT_BIN, or pass -Godot, to the Godot to test with' }
$page = Get-Content -LiteralPath (Join-Path $root 'docs/addons.md') -Raw
$loose = @($addons | Where-Object { $page -notmatch "https?://[^)\s]*/$([regex]::Escape($_.repo))\)" -and -not (Get-PinValue $_ 'why') } | ForEach-Object id)
if ($loose.Count) { throw "No row in docs/addons.md and no `"why`" among the pins: $($loose -join ', ')" }

$results = @(foreach ($entry in @($addons | Where-Object { -not $wanted.Count -or $_.id -in $wanted })) {
        $one = Test-Addon $entry
        if (-not $Json) { Write-Host "$(if ($one.ok) { 'ok    ' } else { 'FAILED' }) $($one.id) $($one.ref): $($one.message)" }
        $one
    })
$out = [ordered]@{ schema = 'hyperdot-addons-smoke-check/1'; godot = "$(& $Godot --version)"; ok = -not @($results | Where-Object { -not $_.ok }).Count; addons = $results }
if ($Json) { ConvertTo-Json -InputObject $out -Depth 6 }
exit $(if ($out.ok) { 0 } else { 1 })
