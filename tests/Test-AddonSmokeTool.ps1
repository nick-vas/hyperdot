#!/usr/bin/env pwsh
# Self-test of ci/godot/tools/Invoke-AddonSmoke.ps1 with made-up add-ons: it downloads nothing and runs nobody else's code. One
# passes; a new fault, one that no longer happens, a script error, a script that never ends, one that checks nothing, a wrong
# SHA-256, an import error (named and not) and a pin without a row each say what is wrong. Then Read-BenchTrace.ps1
# (ci/godot/templates/joins) on a made-up trace: it finds how much earlier the trace started and names what filled each hitch.
# Last, no workflow may run the real pins, and each names files that exist. Needs Godot (GODOT_BIN, or the kit installs it).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$tool = Join-Path $root 'ci/godot/tools/Invoke-AddonSmoke.ps1'
$joins = Join-Path $root 'ci/godot/templates/joins'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
$work = Join-Path ([IO.Path]::GetTempPath()) "smoketool-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
$zips = Join-Path $work 'zips'; $cases = Join-Path $work 'cases'; $pins = Join-Path $work 'pins.json'
New-Item -ItemType Directory -Force $zips, $cases | Out-Null
$script:list = [System.Collections.Generic.List[object]]::new()

# A made-up add-on: its one script, what the load script does, and what differs in the pin.
function Add-Case([string]$Id, [string]$Body, [hashtable]$Pin = @{}) {
    $folder = Join-Path $work "src-$Id/addons/$Id"
    New-Item -ItemType Directory -Force $folder, (Join-Path $cases $Id) | Out-Null
    Set-Content -LiteralPath (Join-Path $folder 'addon.gd') -Value "extends RefCounted`n`n`nfunc two() -> int:`n`treturn 2"
    if ($Pin['plugin']) {
        Set-Content -LiteralPath (Join-Path $folder 'plugin.cfg') -Value "[plugin]`nname=`"Loud`"`ndescription=`"`"`nauthor=`"`"`nversion=`"1`"`nscript=`"plugin.gd`""
        Set-Content -LiteralPath (Join-Path $folder 'plugin.gd') -Value "@tool`nextends EditorPlugin`n`n`nfunc _enter_tree() -> void:`n`tpush_error(`"loud while it imports`")"
    }
    $zip = Join-Path $zips "$Id.zip"
    Compress-Archive -LiteralPath (Join-Path $work "src-$Id/addons") -DestinationPath $zip -Force
    Set-Content -LiteralPath (Join-Path $cases "$Id/smoke.gd") -Value "extends `"res://smoke_base.gd`"`n`n`nfunc run() -> void:`n`tvar two: int = load(`"res://addons/$Id/addon.gd`").new().two()`n$Body"
    $entry = [ordered]@{ id = $Id; repo = "nobody/$Id"; ref = '1.0'; asset = 'a.zip'; sha256 = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant(); folder = "addons/$Id"; knownFaults = @(); why = 'made up' }
    foreach ($key in $Pin.Keys) { $entry[$key] = $Pin[$key] }
    $script:list.Add($entry)
}
function Invoke-Tool([string]$Ids, [int]$TimeoutSec = 30) {
    ConvertTo-Json -Depth 6 -InputObject ([ordered]@{ schema = 'hyperdot-addons-smoke/1'; addons = @($script:list) }) | Set-Content -LiteralPath $pins
    $arguments = @('-Json', '-Pins', $pins, '-Cases', $cases, '-Source', $zips, '-TimeoutSec', "$TimeoutSec") + $(if ($Ids) { @('-Id', $Ids) } else { @() })
    $said = @(& pwsh -NoProfile -NonInteractive -File $tool @arguments 2>&1); $code = $LASTEXITCODE
    $text = @($said | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }) -join "`n"
    [pscustomobject]@{ Code = $code; Doc = $(if ($text.StartsWith('{')) { $text | ConvertFrom-Json } else { $null }); Said = $said -join "`n" }
}

try {
    if (-not $env:GODOT_BIN -or -not (Test-Path -LiteralPath $env:GODOT_BIN)) {
        $null = & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') setup -Json -Quiet -Project (Join-Path $root 'examples/gdscript') 2>$null
        $env:GODOT_BIN = @(Get-ChildItem -LiteralPath $(if ($env:GODOT_TOOLS_DIR) { $env:GODOT_TOOLS_DIR } else { Join-Path $HOME '.hyperdot' }) -Recurse -File |
            Where-Object { $_.Name -match '^Godot_v[\d.]+-stable(_mono)?_(linux\.x86_64|linux\.arm64|win64_console\.exe)$' } | Sort-Object { $_.Name -match '_mono' } |
            Select-Object -First 1 | ForEach-Object FullName) | Select-Object -First 1
    }
    $good = "`tcheck(two == 2, `"two is %d`" % two)`n"
    Add-Case 'good' ($good + "`tfault(true, `"slow`")`n") @{ knownFaults = @('slow') }
    Add-Case 'newfault' ($good + "`tfault(true, `"broken-now`")`n")
    Add-Case 'fixed' $good @{ knownFaults = @('gone-by-now') }
    Add-Case 'wrong' "`tcheck(two == 3, `"two is three`")`n"
    Add-Case 'error' ($good + "`tvar nothing: Object = null`n`tnothing.call(`"x`")`n`tcheck(true, `"never reached`")`n")
    Add-Case 'endless' ($good + "`tawait get_tree().create_timer(600).timeout`n")
    Add-Case 'hidden' ($good + "`tfor i in 6:`n`t`tpush_error(`"noise %d`" % i)`n`tvar nothing: Object = null`n`tnothing.call(`"x`")`n")
    Add-Case 'crash' ($good + "`ttree_exiting.connect(func() -> void: OS.crash(`"on the way out`"))`n")
    Add-Case 'talks' ($good + "`tprint(`"loading scene done`")`n`tpush_error(`"wanted`")`n`tawait get_tree().create_timer(11).timeout`n")
    Add-Case 'empty' "`tprint(two)`n"
    Add-Case 'replaced' $good @{ sha256 = '0' * 64 }
    Add-Case 'import' $good @{ plugin = 'plugin.cfg' }
    $wanted = [ordered]@{
        good = @($true, 'done', '^1 check'); newfault = @($false, 'run', 'broken-now'); fixed = @($true, 'done', 'gone-by-now'); wrong = @($false, 'run', 'two is three')
        error = @($false, 'run', 'SCRIPT ERROR'); endless = @($false, 'run', 'never finished'); hidden = @($false, 'run', 'SCRIPT ERROR'); crash = @($false, 'run', 'every check ran, then Godot exited with'); talks = @($true, 'done', 'and Godot printed: ERROR: wanted')
        empty = @($false, 'run', 'nothing was checked')
        replaced = @($false, 'fetch', 'not the pinned one'); import = @($false, 'import', 'loud while it imports')
    }
    $all = Invoke-Tool '' 14
    Assert-True ($all.Code -eq 1 -and $all.Doc -and -not $all.Doc.ok -and @($all.Doc.addons).Count -eq $wanted.Count) "every made-up add-on is tried, exit code 1: $($all.Code)$(if (-not $all.Doc) { ", $($all.Said)" })"
    foreach ($id in $wanted.Keys) {
        $one = @($all.Doc.addons | Where-Object id -eq $id)[0]; $ok, $stage, $says = $wanted[$id]
        Assert-True ($one.ok -eq $ok -and $one.stage -eq $stage -and $one.message -match $says) "${id}: $($one.stage), $($one.message)"
    }
    $two = Invoke-Tool 'good, fixed'
    Assert-True ($two.Code -eq 0 -and $two.Doc.ok -and (@($two.Doc.addons.id) -join ',') -eq 'good,fixed') 'a comma list runs those, exit code 0'
    @($script:list | Where-Object { $_.id -eq 'import' })[0]['importFaults'] = @{ 'is-loud' = 'loud while it imports' }
    $named = Invoke-Tool 'import'
    Assert-True ($named.Doc.addons[0].ok -and @($named.Doc.addons[0].importFaults) -contains 'is-loud') "an import error the pin names lets it go on: $($named.Doc.addons[0].message)"
    Assert-True ((Invoke-Tool 'nobody').Said -match "No add-on 'nobody'") 'an unknown id stops'
    $script:list[0].Remove('why')
    Assert-True ((Invoke-Tool 'good').Said -match 'No row in docs/addons.md.*good') 'a pin without a row or a reason stops'

    # The real pins: their files exist, and only a person starts them.
    $real = @((Get-Content -LiteralPath (Join-Path $root 'ci/godot/addons-smoke.json') -Raw | ConvertFrom-Json).addons)
    $used = @($real | ForEach-Object { $_.joins })
    $scripts = @(Get-ChildItem -LiteralPath $joins -File | Where-Object { $_.Name -notin 'README.md', 'Read-BenchTrace.ps1' } | ForEach-Object Name)
    Assert-True (@(Compare-Object $used $scripts).Count -eq 0) "each script that needs an add-on has a pin that runs it: $($used -join ', ')"
    Assert-True (-not @($real | Where-Object { -not (Test-Path -LiteralPath (Join-Path $PSScriptRoot "addon-smoke/$($_.id)")) }).Count) 'each pin has its load script'
    $started = @(Get-ChildItem -LiteralPath (Join-Path $root '.github') -Recurse -File -Force | Select-String -Pattern 'Invoke-AddonSmoke\.ps1' | ForEach-Object Path)
    Assert-True ($started.Count -eq 0) "no workflow runs other people's code: $($started -join ', ')"

    # A trace that began 3.004 s before bench's first frame. Two hitches have a cause, one has none, one is not in the trace.
    $bench = Join-Path $work 'bench.json'
    Set-Content -LiteralPath $bench -Value '{ "hitches": [ { "t": 0.086, "ms": 58.49 }, { "t": 0.932, "ms": 55.06 }, { "t": 1.5, "ms": 60.0 }, { "t": 9.0, "ms": 70.0 } ] }'
    $stub = Join-Path $work 'trace_processor.ps1'
    Set-Content -LiteralPath $stub -Value @'
$sql = Get-Content -LiteralPath $args[4] -Raw
if ($sql -match "name = 'frame'") {
    'ts,dur,start,ms'
    foreach ($f in @(@(3.0315, 58.5), @(3.881, 55.0), @(4.444, 60.0))) { '{0},{1},{2},{3}' -f [long]($f[0] * 1e9), [long]($f[1] * 1e6), $f[0].ToString([cultureinfo]::InvariantCulture), $f[1].ToString([cultureinfo]::InvariantCulture) }
}
elseif ($sql -match 'ts >= 3031500000 ') { 'name,ms'; 'enemies,58.2'; 'path,0.1' }
elseif ($sql -match 'ts >= 3881000000 ') { 'name,ms'; 'loot,54.0' }
exit 0
'@
    $read = Join-Path $joins 'Read-BenchTrace.ps1'
    $said = @(& pwsh -NoProfile -NonInteractive -File $read -Bench $bench -Trace (Join-Path $work 'x.trace') -TraceProcessor $stub 2>&1 | ForEach-Object { "$_" })
    $want = @('3 of 4 hitches found in the trace, which started 3.004 s earlier', 't=0.086 s, 58.49 ms: enemies 58.2, path 0.1', 't=0.932 s, 55.06 ms: loot 54.0', 't=1.5 s, 60 ms: nothing the game marked', 't=9 s, 70 ms: not in the trace')
    Assert-True (($said -join "`n") -ceq ($want -join "`n")) "Read-BenchTrace.ps1 names what filled each hitch: $($said -join ' | ')"
    # The first hitch came before the trace: the others still find the offset. One alone could be any long frame.
    Set-Content -LiteralPath $bench -Value '{ "hitches": [ { "t": 0.02, "ms": 70.0 }, { "t": 0.086, "ms": 58.49 }, { "t": 0.932, "ms": 55.06 } ] }'
    $said = "$(& pwsh -NoProfile -NonInteractive -File $read -Bench $bench -Trace x -TraceProcessor $stub 2>&1)"
    Assert-True ($said -match '^2 of 3 hitches found in the trace, which started 3\.004 s earlier t=0\.02 s, 70 ms: not in the trace .*enemies 58\.2.*loot 54\.0') "a first hitch that is not in the trace does not move the others: $said"
    Set-Content -LiteralPath $bench -Value '{ "hitches": [ { "t": 0.932, "ms": 55.06 } ] }'
    Assert-True ("$(& pwsh -NoProfile -NonInteractive -File $read -Bench $bench -Trace x -TraceProcessor $stub 2>&1)" -match 'Another offset fits as well, so the causes are a guess') 'one hitch alone is called a guess'
    Set-Content -LiteralPath $bench -Value '{ "hitches": [] }'
    Assert-True ("$(& pwsh -NoProfile -NonInteractive -File $read -Bench $bench -Trace x -TraceProcessor $stub 2>&1)" -eq 'bench reported no hitches') 'and says when there were none'
} finally { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction Ignore }

if ($failures.Count) { Write-Host "`n$($failures.Count) add-on smoke tool check(s) failed" -ForegroundColor Red; exit 1 }
Write-Host "`nadd-on smoke tool: all checks passed"
# The checks above end with runs that fail on purpose; GitHub's pwsh wrapper would exit with their code.
exit 0
