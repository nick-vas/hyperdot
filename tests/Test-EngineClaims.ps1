#!/usr/bin/env pwsh
# The facts about Godot that the kit's skills, docs and doctor state, checked on the Godot the kit runs (#447). Each claim
# names the files that quote it and the text they quote: when the canary tries a new Godot and a fact changed, this fails
# with the files to update; when a file stops quoting it, this fails too, so a claim nobody states is dropped here.
# tests/engine-claims/claims.gd reads the engine (headless, no project of its own beyond an empty one).
# Facts checked elsewhere are not repeated: the occlusion-culling default (tests/Test-Geometry.ps1), the class and setting
# names the typography, XR and shader pages quote (Test-Typography, Test-Xr, Test-SkillShaders). Facts read from the
# engine's source, not run here, say so where they are stated: the Android SDK defaults and the editor-settings file name
# (mobile-web), buttons tracking a touch index, `Sync` being deprecated (animation).
# Needs Godot (GODOT_BIN, or the kit installs it); no display. -QuotesOnly checks only that every claim is still quoted
# where it is listed (no Godot): the lint job runs that, as a docs-only change does not run the init job. -Json prints one
# document instead (godot, ok, claims[] with says, holds and files, unquoted[]), for the canary's report on a new Godot.
param([switch]$QuotesOnly, [switch]$Json)
Set-StrictMode -Version 3.0
# With -Json a failure is a document too (error: why), so the canary can say why the claims were not checked.
trap {
    if ($Json) { [ordered]@{ godot = $null; ok = $false; error = "$($_.Exception.Message)"; claims = @(); unquoted = @() } | ConvertTo-Json -Depth 4; exit 1 }
    break
}
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if (-not $Condition) { $failures.Add($What) }
    if ($Json) { return }
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red }
}
# In -Json mode nothing but the document reaches stdout (in a child pwsh, Write-Host does).
function Write-Line([string]$Text) { if (-not $Json) { Write-Host $Text } }
$unquoted = [System.Collections.Generic.List[string]]::new()
$results = [System.Collections.Generic.List[object]]::new()

# Each claim: what it says, a check on the facts, and where it is quoted (path, text on one line of it). A check needs
# the fact to be there: a setting the engine no longer knows is null, an action it no longer has does not exist, so a
# rename fails instead of passing as "off" or "no gamepad event".
function Test-Off($Value) { $Value -is [bool] -and -not $Value }
function Test-UiAction($Action) { $Action.exists -and [int]$Action.keys -gt 0 -and [int]$Action.pad -eq 0 }
function Get-ListedActions {
    $line = @(Get-Content -LiteralPath (Join-Path $root 'ci/godot/lib/Architecture.ps1') | Where-Object { $_.StartsWith('$script:BuiltinActions = ') })[0]
    return [regex]::Matches($line, "'(?<n>\w+)'") | ForEach-Object { $_.Groups['n'].Value }
}
$claims = @(
    @{ Says = 'physics interpolation is off by default'; Holds = { param($f, $log) Test-Off $f.'physics/common/physics_interpolation' }
        Quoted = @(@{ P = 'docs/profiling-and-builds.md'; T = '`physics/common/physics_interpolation`, the default on 4.7.2 and 4.8.0' }) }
    @{ Says = 'text-to-speech is off by default'; Holds = { param($f, $log) Test-Off $f.'audio/general/text_to_speech' }
        Quoted = @(@{ P = 'ci/godot/lib/Doctor.ps1'; T = 'with audio/general/text_to_speech off (the default on Godot 4.7.2 and 4.8.0)' }) }
    @{ Says = 'accessibility support defaults to 0 (Auto)'; Holds = { param($f, $log) $null -ne $f.'accessibility/general/accessibility_support' -and [int]$f.'accessibility/general/accessibility_support' -eq 0 }
        Quoted = @(@{ P = 'ci/godot/lib/Doctor.ps1'; T = 'accessibility/general/accessibility_support=2 (0 is Auto, the default,' }) }
    @{ Says = 'the keyboard is device 16 and the mouse 32, and a key event starts on 16'; Holds = { param($f, $log) [int]$f.device_id_keyboard -eq 16 -and [int]$f.device_id_mouse -eq 32 -and [int]$f.key_event_device -eq 16 }
        Quoted = @(@{ P = '.agents/skills/input/SKILL.md'; T = 'In 4.7 and 4.8 the keyboard is device 16' }, @{ P = '.agents/skills/input/SKILL.md'; T = 'InputEvent.DeviceIdKeyboard` (16) and mouse to `DeviceIdMouse` (32)' },
            @{ P = 'docs/input.md'; T = 'keyboard (16) and mouse (32) device ids' }) }
    @{ Says = 'ui_accept and ui_cancel have no gamepad event'; Holds = { param($f, $log) (Test-UiAction $f.ui_accept) -and (Test-UiAction $f.ui_cancel) }
        Quoted = @(@{ P = 'ci/godot/lib/Doctor.ps1'; T = 'Godot 4.7 and 4.8''s default ui_accept and ui_cancel have no gamepad button' },
            @{ P = 'docs/wcag-ui.md'; T = 'Godot 4.7 and 4.8''s default `ui_accept` and `ui_cancel` have no gamepad button' },
            @{ P = '.agents/skills/ui-accessibility/SKILL.md'; T = 'Godot 4.7 and 4.8''s default `ui_accept` and `ui_cancel` have no gamepad button' }) }
    @{ Says = 'no engine method reads the device''s thermal state'; Holds = { param($f, $log) @($f.thermal_methods).Count -eq 0 }
        Quoted = @(@{ P = '.agents/skills/mobile-web/SKILL.md'; T = 'Godot 4.7 and 4.8 have no thermal API' }) }
    @{ Says = 'a blend point added without a name warns'; Holds = { param($f, $log) $log -match 'add_blend_point: No name provided' }
        Quoted = @(@{ P = '.agents/skills/animation/SKILL.md'; T = '4.7 and 4.8 warn with' }) }
    # 2 MB over loopback: about 50 ms both ways on 4.8.0; on 4.7.2 three channels took 725 to 2100 ms against 45 to 200.
    @{ Says = 'ENet''s create_server takes a channel count as the channel limit, not the incoming bandwidth (fixed in 4.8; the enet-server-channels rule fires only before)'
        Holds = { param($f, $log) $no = [int]$f.enet_ms_no_channels; $three = [int]$f.enet_ms_three_channels; $no -gt 0 -and $three -gt 0 -and $three -le 3 * $no + 300 }
        Quoted = @(@{ P = '.agents/skills/multiplayer/SKILL.md'; T = '4.8.0 fixed it' }, @{ P = 'ci/godot/lib/Architecture.ps1'; T = '(4.8 fixed it)' }) }
    @{ Says = 'the command line has no option to write a translation template (POT)'; Holds = { param($f, $log, $help) $help -match '--headless' -and $help -notmatch '(?i)\bpot\b|translation[ _-]template' }
        Quoted = @(@{ P = '.agents/skills/localization/SKILL.md'; T = 'POT generation has no command line in 4.7 or 4.8' }) }
    @{ Says = 'a GDScript Node3D''s _enter_world/_exit_world are not called, and NOTIFICATION_ENTER_WORLD/EXIT_WORLD are'
        Holds = { param($f, $log) $null -ne $f.world_callback_calls -and [int]$f.world_callback_calls -eq 0 -and [int]$f.world_notification_calls -eq 2 }
        Quoted = @(@{ P = '.agents/skills/godot-pitfalls/SKILL.md'; T = '4.8 removed those Node3D callbacks (4.7.2 still calls them)' },
            @{ P = 'ci/godot/lib/Doctor.ps1'; T = 'Godot 4.8 removed these Node3D callbacks' }, @{ P = 'ci/godot/lib/Doctor.ps1'; T = 'NOTIFICATION_EXIT_WORLD), which works on 4.7 and 4.8' }) }
    @{ Says = 'the fullscreen shortcut is on by default, as the ui_toggle_fullscreen action with a key'
        Holds = { param($f, $log) $f.'display/window/size/enable_toggle_fullscreen_shortcut' -is [bool] -and $f.'display/window/size/enable_toggle_fullscreen_shortcut' -and $f.ui_toggle_fullscreen.exists -and [int]$f.ui_toggle_fullscreen.keys -gt 0 }
        Quoted = @(@{ P = '.agents/skills/godot-pitfalls/SKILL.md'; T = '4.8''s new `ui_toggle_fullscreen`, on by default' },
            @{ P = '.agents/skills/input/SKILL.md'; T = '4.8: Alt+Enter toggles fullscreen (action `ui_toggle_fullscreen`)' }) }
    @{ Says = 'the input actions Godot defines are the ones the unknown-input-action rule lists'
        Holds = { param($f, $log) @($f.builtin_actions).Count -gt 0 -and -not @(Compare-Object @($f.builtin_actions) @(Get-ListedActions)).Count }
        Quoted = @(@{ P = 'ci/godot/lib/Architecture.ps1'; T = 'The input actions Godot itself defines' }) }
)

# Every claim is still quoted where it says, so this list and the text cannot drift apart.
foreach ($claim in $claims) {
    foreach ($q in $claim.Quoted) {
        $text = [System.IO.File]::ReadAllText((Join-Path $root $q.P)) -replace '\s+', ' '
        Assert-True ($text.Contains($q.T)) "$($q.P) still quotes '$($q.T)' ($($claim.Says))"
        if (-not $text.Contains($q.T)) { $unquoted.Add("$($q.P) no longer quotes '$($q.T)' ($($claim.Says))") }
    }
}

if ($QuotesOnly) {
    if ($Json) { [ordered]@{ godot = $null; ok = ($failures.Count -eq 0); claims = @(); unquoted = @($unquoted) } | ConvertTo-Json -Depth 4; exit ($failures.Count -gt 0 ? 1 : 0) }
    if ($failures.Count) { Write-Host "$($failures.Count) engine claim(s) no longer quoted where listed"; exit 1 }
    Write-Host 'every engine claim is still quoted where it is listed'
    exit 0
}

$game = Join-Path ([System.IO.Path]::GetTempPath()) "engine-claims-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
New-Item -ItemType Directory $game | Out-Null
try {
    [System.IO.File]::WriteAllText((Join-Path $game 'project.godot'), "config_version=5`n`n[application]`n`nconfig/name=`"engine-claims`"`n")
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'engine-claims/claims.gd') -Destination $game
    if (-not $env:GODOT_BIN -or -not (Test-Path -LiteralPath $env:GODOT_BIN)) {
        $null = & pwsh -NoProfile -NonInteractive -File $kit setup -Json -Quiet -Project (Join-Path $root 'examples/gdscript') 2>$null
        # The kit's own Godot (Godot's tags drop a .0 patch: 4.8.0 is Godot_v4.8-stable), not another version the tools
        # folder also holds; on Windows the _console build, which writes to stdout.
        $kitTag = [regex]::Escape(([regex]::Match((Get-Content -LiteralPath (Join-Path $root 'ci/godot/lib/Detect.ps1') -Raw), "KitGodotVersion = '(?<v>[\d.]+)'").Groups['v'].Value -replace '\.0$', ''))
        $env:GODOT_BIN = @(Get-ChildItem -LiteralPath $(if ($env:GODOT_TOOLS_DIR) { $env:GODOT_TOOLS_DIR } else { Join-Path $HOME '.hyperdot' }) -Recurse -File |
            Where-Object { $_.Name -match "^Godot_v$kitTag-stable(_mono)?_(linux\.x86_64|linux\.arm64|win64_console\.exe)$" } | Sort-Object { $_.Name -match '_mono' } |
            Select-Object -First 1 | ForEach-Object FullName) | Select-Object -First 1
        if (-not $env:GODOT_BIN) { throw "Test-EngineClaims: no Godot $kitTag found after setup; set GODOT_BIN" }
    }
    $godot = $env:GODOT_BIN
    $out = @(& $godot --headless --quit-after 600 --path $game -s res://claims.gd 2>&1 | ForEach-Object { "$_" })  # bounded: an error after its await would leave Godot running
    $log = $out -join "`n"
    $line = @($out | Where-Object { $_.StartsWith('CLAIMS:') }) | Select-Object -First 1
    if (-not $line) { throw "claims.gd printed no facts:`n$log" }
    $facts = $line.Substring(7) | ConvertFrom-Json
    $help = (@(& $godot --headless --help 2>&1 | ForEach-Object { "$_" })) -join "`n"
    Write-Line "Godot $($facts.version)"
    foreach ($claim in $claims) {
        $where = ($claim.Quoted | ForEach-Object { $_.P } | Sort-Object -Unique) -join ', '
        $holds = [bool](& $claim.Holds $facts $log $help)
        $results.Add([ordered]@{ says = $claim.Says; holds = $holds; files = @($claim.Quoted | ForEach-Object { $_.P } | Sort-Object -Unique) })
        Assert-True $holds "on Godot $($facts.version), $($claim.Says)$(if (-not $holds) { ": no longer true, re-check and update $where" })"
    }
} finally {
    Remove-Item -LiteralPath $game -Recurse -Force -ErrorAction SilentlyContinue
}

if ($Json) {
    [ordered]@{ godot = "$($facts.version)"; ok = ($failures.Count -eq 0); claims = @($results); unquoted = @($unquoted) } | ConvertTo-Json -Depth 4
    exit ($failures.Count -gt 0 ? 1 : 0)
}
if ($failures.Count) { Write-Host "$($failures.Count) engine claim check(s) failed"; exit 1 }
Write-Host 'every engine fact the kit states holds on this Godot, and each is still quoted where it is listed'
