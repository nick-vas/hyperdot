#!/usr/bin/env pwsh
# Self-test of `init -SceneMerge` (Add-SceneMergeDriver in ci/godot/lib/Init.ps1, ci/godot/templates/scene-merge.sh): the lines in
# .gitattributes, the driver in the clone's git settings, and what git does with it. The gdmerge here is a fake that this test writes,
# so nothing is downloaded: its "merge" writes what GDMERGE_FAKE says and exits 0, or dies when it says "crash"; its "check" fails on
# a file that says "broken". Without Godot.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = [System.Collections.Generic.List[string]]::new()
$temp = Join-Path ([IO.Path]::GetTempPath()) "scene-merge-$PID"
$repo = Join-Path $temp 'game'
$bin = Join-Path $temp 'bin'
$path = $env:PATH
function Invoke-TestGit([string]$Dir, [Parameter(ValueFromRemainingArguments)][string[]]$GitArgs) {
    $out = & git -C $Dir -c user.name=ci -c user.email=ci@example.com -c commit.gpgsign=false @GitArgs 2>&1
    return [pscustomobject]@{ Code = $LASTEXITCODE; Text = ($out | Out-String) }
}
function Invoke-SceneMergeInit([string]$Dir) {
    return (& pwsh -NoProfile -NonInteractive -File $kit init -SceneMerge -Project $Dir -Json 2>$null | Out-String | ConvertFrom-Json)
}
# Two branches merged: both change the same line of level.tscn, and different ends of calm.tscn, which git can merge itself.
function Merge-Branches([string]$Dir, [string]$Fake) {
    $env:GDMERGE_FAKE = $Fake
    $null = Invoke-TestGit $Dir checkout -q -B merged one
    $merge = Invoke-TestGit $Dir merge --no-edit two
    $text = Get-Content -LiteralPath (Join-Path $Dir 'level.tscn') -Raw
    $calm = Get-Content -LiteralPath (Join-Path $Dir 'calm.tscn') -Raw
    $null = Invoke-TestGit $Dir merge --abort
    return [pscustomobject]@{ Code = $merge.Code; File = $text; Calm = $calm }
}
try {
    New-Item -ItemType Directory -Force $repo, $bin | Out-Null
    Set-Content -LiteralPath (Join-Path $repo 'project.godot') -Value "config_version=5`n`n[application]`n`nconfig/name=`"m`"`nconfig/features=PackedStringArray(`"4.8`")"
    $scene = Join-Path $repo 'level.tscn'
    $calmScene = Join-Path $repo 'calm.tscn'
    Set-Content -LiteralPath $scene -Value 'base'
    Set-Content -LiteralPath $calmScene -Value (1..9)
    $null = Invoke-TestGit $temp init -q -b main $repo
    foreach ($step in @(@('add', '-A'), @('commit', '-qm', 'base'))) { $null = Invoke-TestGit $repo @step }
    foreach ($branch in 'one', 'two') {
        $null = Invoke-TestGit $repo checkout -q -b $branch main
        Set-Content -LiteralPath $scene -Value $branch
        Set-Content -LiteralPath $calmScene -Value $(if ($branch -eq 'one') { @('one') + (2..9) } else { @(1..8) + 'two' })
        $null = Invoke-TestGit $repo commit -qam $branch
    }

    # 1. Without the program: refused, and nothing is set.
    $env:PATH = (@($path -split [IO.Path]::PathSeparator | Where-Object { -not (Get-ChildItem -LiteralPath $_ -Filter 'gdmerge*' -File -ErrorAction SilentlyContinue) }) -join [IO.Path]::PathSeparator)
    $plain = $env:PATH
    $r = Invoke-SceneMergeInit $repo
    if ($r.ok -or $r.error.code -ne 'gdmerge-not-found') { $failures.Add("without gdmerge: expected gdmerge-not-found, got $($r | ConvertTo-Json -Depth 5 -Compress)") }
    if (Test-Path -LiteralPath (Join-Path $repo '.gitattributes')) { $failures.Add('without gdmerge .gitattributes was written') }

    # 2. With it: both places are written. git runs the file without an extension in its own sh; PowerShell on Windows finds the .cmd.
    [IO.File]::WriteAllText((Join-Path $bin 'gdmerge'), "#!/bin/sh`nif [ `"`$1`" = merge ]; then [ `"`$GDMERGE_FAKE`" = crash ] && kill -SEGV `$`$; printf '%b\n' `"`$GDMERGE_FAKE`" > `"`$3`"; exit 0; fi`n! grep -q broken `"`$2`"`n")
    if ($IsWindows) { Set-Content -LiteralPath (Join-Path $bin 'gdmerge.cmd') -Value '@exit /b 0' } else { chmod +x (Join-Path $bin 'gdmerge') }
    $env:PATH = $bin + [IO.Path]::PathSeparator + $plain
    [IO.File]::WriteAllText((Join-Path $repo '.gitattributes'), '*.png binary')     # no line end: the new lines must not join it
    $r = Invoke-SceneMergeInit $repo
    if (-not $r.ok) { $failures.Add("init -SceneMerge failed: $($r.error.message)") }
    $attributes = [IO.File]::ReadAllText((Join-Path $repo '.gitattributes'))
    if ($attributes -cne "*.png binary`n*.tscn merge=gdmerge`n*.tres merge=gdmerge`n") { $failures.Add(".gitattributes is not as expected: $attributes") }
    $driver = [IO.File]::ReadAllText((Join-Path $repo '.git/hyperdot-scene-merge.sh'))
    if ($driver.Contains("`r") -or (Invoke-TestGit $repo config --local merge.gdmerge.driver).Text -notmatch 'hyperdot-scene-merge\.sh') { $failures.Add('the driver is not set, or has line ends sh cannot read') }

    # 3. Again: nothing changes. A rule for another tool stays.
    $r = Invoke-SceneMergeInit $repo
    if (@($r.steps | Where-Object { $_.status -ne 'skipped' }).Count -or [IO.File]::ReadAllText((Join-Path $repo '.gitattributes')) -cne $attributes) { $failures.Add("a second run changed something: $($r.steps | ConvertTo-Json -Depth 5 -Compress)") }
    [IO.File]::WriteAllText((Join-Path $repo '.gitattributes'), "*.tscn merge=other`n*.tres merge=gdmerge`n")
    $null = Invoke-SceneMergeInit $repo
    if ([IO.File]::ReadAllText((Join-Path $repo '.gitattributes')) -cne "*.tscn merge=other`n*.tres merge=gdmerge`n") { $failures.Add('a rule for another merge tool was changed') }
    [IO.File]::WriteAllText((Join-Path $repo '.gitattributes'), $attributes)
    foreach ($step in @(@('add', '-A'), @('commit', '-qm', 'init'), @('checkout', '-q', 'one'), @('checkout', 'two', '--', '.gitattributes'), @('commit', '-qm', 'rule'))) { $null = Invoke-TestGit $repo @step }

    # 4. git merges what it can (calm.tscn); gdmerge gets the rest, and what it leaves broken is a conflict; so is a crash, which git
    # would otherwise take for a driver that does not work (exit 2). Without the program git's text merge runs.
    $good = Merge-Branches $repo 'merged by node'
    if ($good.Code -ne 0 -or $good.File -notmatch 'merged by node' -or $good.Calm -notmatch '(?s)^one.*two\s*$') { $failures.Add("a good merge: exit $($good.Code), $($good.File), $($good.Calm)") }
    $order = Merge-Branches $repo '[node name="Root" type="Node"]\n[node name="B" type="Node" parent="A"]\n[node name="A" type="Node" parent="."]'
    if ($order.Code -ne 1) { $failures.Add("a node before its parent should be a conflict: exit $($order.Code), $($order.File)") }
    $right = Merge-Branches $repo '[node name="Root" type="Node"]\n[node name="A" type="Node" parent="."]\n[node name="B" type="Node" parent="A"]'
    if ($right.Code -ne 0) { $failures.Add("a node after its parent is fine: exit $($right.Code), $($right.File)") }
    $bad = Merge-Branches $repo 'broken'
    if ($bad.Code -ne 1 -or $bad.File -notmatch 'broken') { $failures.Add("a result that fails gdmerge check should be a conflict: exit $($bad.Code), $($bad.File)") }
    $crash = Merge-Branches $repo 'crash'
    if ($crash.Code -ne 1) { $failures.Add("a gdmerge that crashes should be a conflict: exit $($crash.Code), $($crash.File)") }
    $env:PATH = $plain
    $text = Merge-Branches $repo 'broken'
    if ($text.Code -eq 0 -or $text.File -notmatch '<<<<<<<') { $failures.Add("without gdmerge git's text merge should leave markers: exit $($text.Code), $($text.File)") }
    $env:PATH = $bin + [IO.Path]::PathSeparator + $plain

    # 5. A worktree has the driver; a clone has only the rule.
    $tree = Join-Path $temp 'tree'
    $null = Invoke-TestGit $repo worktree add -q $tree one
    if ((Invoke-TestGit $tree config merge.gdmerge.driver).Code -ne 0) { $failures.Add('a worktree does not see the driver') }
    $clone = Join-Path $temp 'clone'
    $null = Invoke-TestGit $temp clone -q $repo $clone
    if ((Invoke-TestGit $clone config merge.gdmerge.driver).Code -eq 0) { $failures.Add('a clone should not have the driver') }
    # 6. doctor: fine here, a warning in the clone and without the program, and a hint only where there are several working copies.
    $say = { param([string]$Dir) @((& pwsh -NoProfile -NonInteractive -File $kit doctor -Project $Dir -Json 2>$null | Out-String | ConvertFrom-Json).checks | Where-Object { $_.message -match 'gdmerge' } | ForEach-Object { "$($_.status) $($_.message)" }) -join '; ' }
    $null = Invoke-TestGit $repo checkout -q one
    $said = & $say $repo
    if ($said -notmatch '^OK [^;]*$') { $failures.Add("doctor should find the merge driver in order: $said") }
    $said = & $say $clone
    if ($said -notmatch '^WARN [^;]*this clone[^;]*$') { $failures.Add("doctor should warn in a clone without the driver: $said") }
    $env:PATH = $plain
    $said = & $say $repo
    if ($said -notmatch '^WARN [^;]*not on PATH[^;]*$') { $failures.Add("doctor should warn without gdmerge: $said") }
    $null = Invoke-TestGit $repo checkout -q main
    [IO.File]::Delete((Join-Path $repo '.gitattributes'))
    $said = & $say $repo
    if ($said -notmatch '^INFO [^;]*2 working copies[^;]*$') { $failures.Add("doctor should mention gdmerge where there are two working copies: $said") }
    $null = Invoke-TestGit $repo worktree remove --force $tree
    $said = & $say $repo
    if ($said) { $failures.Add("doctor should say nothing about gdmerge with one working copy: $said") }

} finally {
    $env:PATH = $path
    Remove-Item Env:GDMERGE_FAKE -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}
if ($failures.Count) { $failures | ForEach-Object { Write-Host "FAIL $_" -ForegroundColor Red }; exit 1 }
Write-Host 'init -SceneMerge writes the rule and the driver once; git merges what it can and gdmerge the rest; a broken result and a crash are conflicts; without the program git merges as text; doctor says what is missing'
exit 0
