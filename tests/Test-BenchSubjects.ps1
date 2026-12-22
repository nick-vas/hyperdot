#!/usr/bin/env pwsh
# Self-test of bench -Expect, which proves a benchmark measured its subject, on tests/bench-fixture/subjects.tscn (3D) and
# subjects_2d.tscn (2D). Each scene has members of a group in view and others that are there but not drawn (behind the
# camera, hidden, see-through, shadow-only, beyond their visibility range, on a layer the camera leaves out, off screen,
# under a parent faded to nothing, a holder whose only part is hidden, a light or notifier, a body's collision shape, a
# sprite without a texture, outside a clip_contents Control, beyond a zoomed Camera2D's view): only the members in view count. A monitor the game
# registers counts too, and one it never registered, or a group with no member, is named. A run that does not meet -Expect
# fails with bench-subject-missing before any limit; -Expect <group>=sweep takes each -Sweep run's value exactly, so a game
# that ignores the swept flag fails; -Resolution sets the headless window's size; malformed -Expect
# and -Rounds are refused. Headless (the frustum and screen are the project's size), and again with a window when there is
# a display. Needs Godot (GODOT_BIN, or the kit installs it).
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$fixture = Join-Path $PSScriptRoot 'bench-fixture'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
$temp = Join-Path ([IO.Path]::GetTempPath()) "bench-subjects-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
function Invoke-SubjectBench([string]$Scene, [string[]]$Arguments, [switch]$Window) {
    $results = Join-Path $temp ([guid]::NewGuid().ToString('N').Substring(0, 8))
    $mode = @(if ($Window) { '-Resolution', '320x180' } else { '-Headless' })
    $out = pwsh -NoProfile -NonInteractive -File $kit bench -Json -Quiet -Project $fixture -Results $results -Scene $Scene -Warmup 0.3 -Seconds 1 @mode @Arguments 2>$null
    return $(if ($out) { $out | ConvertFrom-Json } else { $null })
}
function Get-Subject($Doc, [string]$Name) { if (-not $Doc -or -not $Doc.PSObject.Properties['bench']) { return $null }; @($Doc.bench.subjects | Where-Object name -eq $Name) | Select-Object -First 1 }
function Show-Doc($Doc) { if ($Doc) { if ($Doc.ok) { $Doc.bench.subjects | ConvertTo-Json -Depth 5 -Compress } else { $Doc.error | ConvertTo-Json -Depth 5 -Compress } } }
function Show-Error($Doc) { if ($Doc -and $Doc.PSObject.Properties['error']) { $Doc.error | ConvertTo-Json -Depth 5 -Compress } }
function Get-Code($Doc) { if ($Doc -and $Doc.PSObject.Properties['error']) { $Doc.error.code } }
function Get-Message($Doc) { if ($Doc -and $Doc.PSObject.Properties['error']) { "$($Doc.error.message)" } else { '' } }

try {
    $modes = @($false) + $(if ($IsWindows -or $env:DISPLAY -or $env:WAYLAND_DISPLAY) { @($true) } else { Write-Host 'no display: the window runs are skipped'; @() })
    foreach ($window in $modes) {
        $how = if ($window) { 'with a window' } else { 'headless' }
        # 2 wigs in view out of 8 in the group; 1 of the crowd's 2 members drawn through its child; the game's own count.
        $d = Invoke-SubjectBench 'res://subjects.tscn' @('-Expect', 'wig=2,crowd=1@100,monitor:fixture/wigs=2') -Window:$window
        Assert-True ($d -and $d.ok) "${how}: the 3D subjects are met: $(Show-Doc $d)"
        $wig = Get-Subject $d 'wig'; $crowd = Get-Subject $d 'crowd'; $monitor = Get-Subject $d 'monitor:fixture/wigs'
        Assert-True ($wig -and $wig.kind -eq 'group' -and $wig.count.max -eq 2 -and $wig.members.max -eq 8 -and $wig.ok -and $wig.metPercent -eq 100 -and $wig.requiredPercent -eq 95 -and $wig.samples -ge 5) "${how}: only the wigs in view count: $($wig | ConvertTo-Json -Depth 3 -Compress)"
        Assert-True ($crowd -and $crowd.count.max -eq 1 -and $crowd.members.max -eq 4 -and $crowd.requiredPercent -eq 100) "${how}: a member counts through its child mesh, not through a hidden one, a light, a notifier or an empty MultiMesh: $($crowd | ConvertTo-Json -Depth 3 -Compress)"
        Assert-True ($monitor -and $monitor.kind -eq 'monitor' -and $monitor.registered -and $monitor.count.avg -eq 2) "${how}: a game monitor is read: $($monitor | ConvertTo-Json -Depth 3 -Compress)"
        Assert-True ($d -and $d.bench.subjectSampling.samples -ge 5 -and $d.bench.subjectSampling.intervalMs -eq 100) "${how}: subjectSampling: $(if ($d) { $d.bench.subjectSampling | ConvertTo-Json -Depth 3 -Compress })"

        # 3 drawn out of 11: a card in the canvas, one on a CanvasLayer, a triangle reaching in from off screen.
        $d = Invoke-SubjectBench 'res://subjects_2d.tscn' @('-Expect', 'card=3') -Window:$window
        $card = if ($d -and $d.ok) { Get-Subject $d 'card' } else { $null }
        Assert-True ($card -and $card.count.max -eq 3 -and $card.members.max -eq 11) "${how}: only what is drawn on screen counts: $(Show-Doc $d)"
        # Through a Camera2D: zoomed far from the origin with a following layer, anchored top-left, held by its limits, in a
        # room smaller than the window, offset past a limit, with a layer that follows it at half scale, jumping every
        # frame, and a minimap SubViewport on a HUD layer.
        foreach ($case in @(@('', 5, 8), @('--top-left', 3, 5), @('--at-limit', 3, 4), @('--small-room', 2, 3), @('--offset', 3, 5), @('--parallax', 2, 4), @('--teleport', 1, 1), @('--minimap', 1, 1))) {
            $extra = @(if ($case[0]) { '-GameArgs', $case[0] })
            $d = Invoke-SubjectBench 'res://subjects_camera_2d.tscn' (@('-Expect', "card=$($case[1])") + $extra) -Window:$window
            $card = if ($d -and $d.ok) { Get-Subject $d 'card' } else { $null }
            Assert-True ($card -and $card.count.max -eq $case[1] -and $card.members.max -eq $case[2]) "${how}: a Camera2D's view $($case[0]) is counted where the player's window has it: $(Show-Doc $d)"
        }
    }

    # Headless, -Resolution is the window: 100 px wide leaves out the card on the CanvasLayer at x=100.
    $d = Invoke-SubjectBench 'res://subjects_2d.tscn' @('-Expect', 'card=2', '-Resolution', '100x180')
    $card = if ($d -and $d.ok) { Get-Subject $d 'card' } else { $null }
    Assert-True ($card -and $card.count.max -eq 2) "headless -Resolution sets the screen: $(Show-Doc $d)"

    # Not met: each subject is named with what was found, and the code comes before the budget's.
    $d = Invoke-SubjectBench 'res://subjects.tscn' @('-Expect', 'wig=3,monitor:fixture/nope=1,ghost=1', '-BudgetMs', '0.001')
    $m = Get-Message $d
    Assert-True ($d -and (Get-Code $d) -eq 'bench-subject-missing') "a subject not met fails before the budget: $(Show-Doc $d)"
    Assert-True ($m -match 'wig: at least 3 in 0% of \d+ samples \(needs 95%\); drawn min 2, avg 2, max 2 of up to 8' -and $m -match 'monitor:fixture/nope is not registered' -and $m -match "no node is in group 'ghost'") "the message names each subject: $m"
    # The wigs leave a third of the way in: in view for part of the run only. Met in a small share, not in 95%.
    $d = Invoke-SubjectBench 'res://subjects.tscn' @('-Expect', 'wig=2@10', '-GameArgs', '--hide-after=0.6')
    $wig = if ($d -and $d.ok) { Get-Subject $d 'wig' } else { $null }
    Assert-True ($wig -and $wig.count.min -eq 0 -and $wig.count.max -eq 2 -and $wig.metPercent -gt 10 -and $wig.metPercent -lt 90) "a subject that leaves counts for the share it was there: $(Show-Doc $d)"
    $d = Invoke-SubjectBench 'res://subjects.tscn' @('-Expect', 'wig=2', '-GameArgs', '--hide-after=0.6')
    Assert-True ($d -and (Get-Code $d) -eq 'bench-subject-missing' -and (Get-Message $d) -match 'needs 95%') "...and fails the default share: $(Show-Doc $d)"

    # -Expect <group>=sweep: each run expects its own value; a sweep whose subject is short fails like any failed run.
    $d = Invoke-SubjectBench 'res://subjects.tscn' @('-Sweep', 'wigs=1,3', '-Expect', 'wig=sweep')
    Assert-True ($d -and $d.ok -and @($d.sweep.rows | Where-Object ok).Count -eq 2) "-Expect wig=sweep follows each value: $(Show-Error $d)"
    $d = Invoke-SubjectBench 'res://subjects.tscn' @('-Sweep', 'wigs=0,2', '-Expect', 'wig=sweep')
    Assert-True ($d -and $d.ok) "-Expect wig=sweep with 0 expects none drawn: $(Show-Error $d)"
    # The game reads --wigs, not --hair: it draws 2 whatever the sweep says, which the run asking for 0 catches.
    $d = Invoke-SubjectBench 'res://subjects.tscn' @('-Sweep', 'hair=0,2', '-Expect', 'wig=sweep')
    $rows = if ($d -and $d.PSObject.Properties['sweep']) { @($d.sweep.rows) } else { @() }
    Assert-True ((Get-Code $d) -eq 'bench-sweep-failed' -and $rows.Count -eq 2 -and $rows[0].code -eq 'bench-subject-missing' -and $rows[0].message -match 'wig: exactly 0' -and $rows[1].ok) "a game that ignores the swept flag fails: $(Show-Error $d)"
    $d = Invoke-SubjectBench 'res://subjects.tscn' @('-Sweep', 'wigs=1,3', '-Expect', 'wig=2')
    $rows = if ($d -and $d.PSObject.Properties['sweep']) { @($d.sweep.rows) } else { @() }
    Assert-True ($d -and (Get-Code $d) -eq 'bench-sweep-failed' -and $rows.Count -eq 2 -and -not $rows[0].ok -and $rows[0].code -eq 'bench-subject-missing' -and $rows[1].ok) "a sweep value whose subject is short fails the sweep: $(Show-Error $d)"

    # Refused before any setup.
    foreach ($bad in @(',', 'wig', 'wig=', '=2', 'wig=0', 'wig=x', 'wig=2@0', 'wig=2@101', 'wig=2,wig=3', 'monitor:=2', 'wig=sweep')) {
        $d = Invoke-SubjectBench 'res://subjects.tscn' @('-Expect', $bad)
        Assert-True ($d -and (Get-Code $d) -eq 'invalid-arguments') "-Expect '$bad' is refused: $(Show-Error $d)"
    }
    $d = Invoke-SubjectBench 'res://subjects.tscn' @('-Sweep', 'wigs=one,two', '-Expect', 'wig=sweep')
    Assert-True ($d -and (Get-Code $d) -eq 'invalid-arguments' -and (Get-Message $d) -match 'whole numbers') "-Expect <group>=sweep needs whole-number values: $(Show-Error $d)"
    $out = pwsh -NoProfile -NonInteractive -File $kit shot -Json -Project $fixture -Expect 'wig=2' 2>$null
    $d = if ($out) { $out | ConvertFrom-Json } else { $null }
    Assert-True ($d -and (Get-Code $d) -eq 'invalid-arguments' -and (Get-Message $d) -match 'is for bench') "a node group on shot -Expect is refused: $(Show-Error $d)"
} finally {
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures.Count) { throw "$($failures.Count) bench subject check(s) failed" }
Write-Host 'bench subjects self-test passed'
# Some runs above failed on purpose; GitHub's pwsh wrapper would exit with their code.
exit 0
