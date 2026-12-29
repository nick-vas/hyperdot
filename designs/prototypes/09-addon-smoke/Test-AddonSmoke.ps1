#Requires -Version 7.6
<#
.SYNOPSIS
    Installs each pinned add-on of ci/godot/addons-smoke.json into an empty project of its own, imports it and runs its load script
    (tests/addon-smoke/<id>.gd). Prints one JSON document (schema hyperdot-addons-smoke-check/1).
.DESCRIPTION
    Runs third-party code: only when a person starts it (-Id, a comma list), or in a job without a token.
    An error line that Godot prints during the import fails the add-on, as it stops the kit's own commands, unless the pin
    names it under importFaults. Every pin needs a row in docs/addons.md or a "why".
#>
[CmdletBinding()]
param([string]$Root = (Join-Path $PSScriptRoot '../../..'), [string[]]$Id, [string]$Godot = $env:GODOT_BIN, [string]$Source, [int]$TimeoutSec = 60, [switch]$Json)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 3.0
$Root = (Resolve-Path -LiteralPath $Root).Path
foreach ($lib in 'Common', 'Setup') { . (Join-Path $Root "ci/godot/lib/$lib.ps1") }
$script:QuietMode = [bool]$Json
# `pwsh <file> -Id a,b` passes one string.
$Id = @($Id | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$doc = Get-Content -LiteralPath (Join-Path $Root 'ci/godot/addons-smoke.json') -Raw | ConvertFrom-Json

# The pinned files, checked before anything of them runs: a tag that moved or an asset that was replaced stops here.
function Copy-PinnedAddon($Entry, [string]$Game, [string]$Temp) {
    $has = { param($name) $null -ne $Entry.PSObject.Properties[$name] }
    if (& $has 'asset') {
        $zip = Join-Path $Temp 'addon.zip'
        if ($Source) { Copy-Item -LiteralPath (Join-Path $Source "$($Entry.id).zip") $zip }
        else { Invoke-WebRequest "https://github.com/$($Entry.repo)/releases/download/$($Entry.ref)/$($Entry.asset)" -OutFile $zip }
        $sum = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($sum -ne $Entry.sha256) { throw "pin: $($Entry.asset) has SHA-256 $sum, not the pinned one" }
        Expand-Archive -LiteralPath $zip -DestinationPath (Join-Path $Temp 'src')
    }
    else {
        $null = & git -c advice.detachedHead=false clone -q --depth 1 --branch $Entry.ref "https://github.com/$($Entry.repo).git" (Join-Path $Temp 'src') 2>&1
        if ($LASTEXITCODE) { throw "fetch: git clone of $($Entry.repo) $($Entry.ref) failed ($LASTEXITCODE)" }
        $head = & git -C (Join-Path $Temp 'src') rev-parse HEAD
        if ($head -ne $Entry.commit) { throw "pin: $($Entry.ref) is now $head, not the pinned commit" }
    }
    $from = Join-Path $Temp "src/$($Entry.folder)"
    if (-not (Test-Path -LiteralPath $from)) { throw "pin: no $($Entry.folder) in $($Entry.ref)" }
    New-Item -ItemType Directory -Force (Split-Path (Join-Path $Game $Entry.folder)) | Out-Null
    Copy-Item -Recurse -LiteralPath $from (Join-Path $Game $Entry.folder)
}

function Test-Addon($Entry) {
    $temp = Join-Path ([IO.Path]::GetTempPath()) "addon-smoke-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
    $game = Join-Path $temp 'game'
    New-Item -ItemType Directory -Force $game | Out-Null
    $r = [ordered]@{ id = $Entry.id; ref = $Entry.ref; ok = $false; stage = 'fetch'; importRetries = 0; importFaults = @(); importErrors = @(); checks = @(); newFaults = @(); fixedFaults = @(); message = '' }
    try {
        Copy-PinnedAddon $Entry $game $temp
        $autoloads = @(if ($Entry.PSObject.Properties['autoloads']) { foreach ($a in $Entry.autoloads.PSObject.Properties) { "$($a.Name)=`"*res://$($Entry.folder)/$($a.Value)`"" } })
        Set-Content -LiteralPath (Join-Path $game 'project.godot') (@('config_version=5', '', '[application]', 'config/name="smoke"') + $(if ($autoloads) { @('', '[autoload]') + $autoloads }))
        if ($Entry.PSObject.Properties['plugin']) { Add-Content -LiteralPath (Join-Path $game 'project.godot') "`n[editor_plugins]`nenabled=PackedStringArray(`"res://$($Entry.folder)/$($Entry.plugin)`")" }
        Copy-Item -LiteralPath (Join-Path $Root "tests/addon-smoke/$($Entry.id).gd") (Join-Path $game 'smoke.gd')
        Set-Content -LiteralPath (Join-Path $game 'smoke.tscn') "[gd_scene load_steps=2 format=3]`n[ext_resource type=`"Script`" path=`"res://smoke.gd`" id=`"1`"]`n[node name=`"Smoke`" type=`"Node`"]`nscript = ExtResource(`"1`")"
        $r.stage = 'import'
        # Native add-ons abort the first import of a clean project on 4.8 (exit 134) and pass the second.
        $import = Invoke-GodotRetried -FilePath $Godot -ArgumentList '--headless', '--path', $game, '--import' -LogFile (Join-Path $temp 'import.log') -What "the import of $($Entry.id)"
        $r.importRetries = $import.Retries
        if ($import.Code) { throw "import: Godot exited with $($import.Code)" }
        # The lines the kit's own commands stop on (Assert-GodotLogClean), each matched to a fault the pin names.
        $named = @(if ($Entry.PSObject.Properties['importFaults']) { $Entry.importFaults.PSObject.Properties })
        $importErrors = @(Get-GodotLogErrors (Join-Path $temp 'import.log') | ForEach-Object { $_.Trim() } | Select-Object -Unique)
        $r.importFaults = @($named | Where-Object { $importErrors -match $_.Value } | ForEach-Object Name)
        $r.importErrors = @($importErrors | Where-Object { $line = $_; -not @($named | Where-Object { $line -match $_.Value }) } | Select-Object -First 5)
        if ($r.importErrors) { throw "import: Godot printed errors: $($r.importErrors -join ' | ')" }
        $r.stage = 'run'
        $log = Join-Path $temp 'run.log'
        $code = Invoke-Logged $Godot @('--headless', '--path', $game, 'res://smoke.tscn') $log -DoneLine '[smoke] done' -TimeoutSec $TimeoutSec
        $lines = @(Get-Content -LiteralPath $log)
        $r.checks = @($lines -match '^\[smoke\] ok ' -replace '^\[smoke\] ok ')
        $failed = @($lines -match '^\[smoke\] fail ' -replace '^\[smoke\] fail ')
        $faults = @($lines -match '^\[smoke\] fault ' -replace '^\[smoke\] fault ')
        $errors = @($lines -match '^(SCRIPT ERROR|ERROR): ' | Select-Object -Unique -First 5)
        if ($lines -notcontains '[smoke] done') { throw "run: never finished (exit $code)$(if ($errors) { ': ' + ($errors -join ' | ') })" }
        $r.newFaults = @($faults | Where-Object { $_ -notin $Entry.knownFaults })
        $r.fixedFaults = @($Entry.knownFaults | Where-Object { $_ -notin $faults }) + @($named | ForEach-Object Name | Where-Object { $_ -notin $r.importFaults })
        if ($failed -or $r.newFaults) { throw "run: $(@($failed + $r.newFaults) -join '; ')" }
        if (-not $r.checks) { throw 'run: the load script checked nothing' }
        $r.ok = $true; $r.stage = 'done'
        $r.message = if ($r.fixedFaults) { "no longer happens, so correct the pin and its text in docs/addons.md: $($r.fixedFaults -join ', ')" } else { "$($r.checks.Count) check(s)" }
    }
    catch { $r.message = "$($_.Exception.Message)" }
    finally { if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Recurse -Force } }
    return $r
}

$entries = @($doc.addons | Where-Object { -not $Id -or $_.id -in $Id })
$unknown = @($Id | Where-Object { $_ -and $_ -notin $doc.addons.id })
if ($unknown) { throw "No add-on '$($unknown -join "', '")' in addons-smoke.json" }
$page = Get-Content -LiteralPath (Join-Path $Root 'docs/addons.md') -Raw
$loose = @($doc.addons | Where-Object { $page -notmatch "https?://[^)\s]*/$([regex]::Escape($_.repo))\)" -and -not $_.PSObject.Properties['why'] } | ForEach-Object id)
if ($loose) { throw "No row in docs/addons.md and no `"why`" in addons-smoke.json: $($loose -join ', ')" }
$results = @(foreach ($e in $entries) { Test-Addon $e })
$out = [ordered]@{ schema = 'hyperdot-addons-smoke-check/1'; godot = "$(& $Godot --version)"; ok = -not @($results | Where-Object { -not $_.ok }); addons = $results }
if ($Json) { $out | ConvertTo-Json -Depth 6 } else { foreach ($r in $results) { Write-Host "$(if ($r.ok) { 'ok    ' } else { 'FAILED' }) $($r.id) $($r.ref): $($r.message)" } }
exit $(if ($out.ok) { 0 } else { 1 })
