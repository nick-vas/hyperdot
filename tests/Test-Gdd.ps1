#!/usr/bin/env pwsh
# Self-test of the GDD feature grammar (Get-GddProblems): one "Priority:" line (must, should, could, won't) and one
# "Fun:" line per feature, the kinds comma-separated and alone on their line, or "Fun: none" at any priority. The
# deliberately broken tests/gdd-fixture/GDD.md must give exactly the problems listed below, each with its fix; doctor
# fails on them (doctor-problems) and status lists them as warnings, and lists must and should features with "Fun: none"
# as supportFeatures; the C# example's GDD and the shipped templates have none. Rejected ideas ("- yyyy-mm-dd, rejected:
# <idea>: <words>" under Changes or a jam's Cut list, and won't features) are listed as gdd.rejected; a malformed one only
# warns, in doctor and status. No Godot is needed.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$ci = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = @()
function Assert-True([bool]$Condition, [string]$Name) {
    if ($Condition) { Write-Host "ok     $Name" } else { Write-Host "FAIL   $Name"; $script:failures += $Name }
}
foreach ($lib in 'Common', 'Status') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }

# --- The rules, on the broken fixture ---
$fixture = Join-Path $PSScriptRoot 'gdd-fixture/GDD.md'
$gdd = Read-Gdd $fixture
$problems = @(Get-GddProblems $gdd)
function Find-Problem([string]$Feature, [string]$Pattern) { return @($problems | Where-Object { $_.problem -like "$Feature *" -and $_.problem -match $Pattern }) }
$expected = @(
    @('F2', "'challenge — the timer makes every second count' is not a kind of fun", 'Write "Fun: challenge" and put the rest on a line of its own', 13, 'an explanation after the kind on the Fun line names the kind to keep'),
    @('F3', 'carries on onto the next line', 'leave a blank line before any explanation', 20, 'a Fun line that carries on onto the next line is a problem'),
    @('F6', 'has no "Fun:" line', 'or "Fun: none" when it serves none', 32, "a won't feature with no Fun line is told to add the kinds or Fun: none"),
    @('F7', "'high' is not a priority", "Priority: won't", 36, 'an unknown priority lists the four'),
    @('F7', "'fun' is not a kind of fun", 'Use only these words', 37, 'an unknown kind lists the eight'),
    @('F7', '2 features have the id F7', 'renumber the later ones', 43, 'a duplicate feature id'),
    @('F7', 'has 2 "Fun:" lines', 'Merge them into one', 46, 'two Fun lines'),
    @('F7', '"Fun: none" is combined with other kinds', 'not both', 45, 'none with kinds'))
foreach ($case in $expected) {
    $found = @(Find-Problem $case[0] ([regex]::Escape($case[1])))
    Assert-True ($found.Count -eq 1 -and $found[0].fix.Contains($case[2]) -and $found[0].line -eq $case[3]) "$($case[4]) (line $($case[3])): $(if ($found.Count) { "$($found[0].problem) | $($found[0].fix) | line $($found[0].line)" } else { 'not reported' })"
}
Assert-True ($problems.Count -eq $expected.Count) "the fixture gives exactly $($expected.Count) problems, no more: $($problems.Count)"
Assert-True (@(Find-Problem 'F1' '.').Count -eq 0 -and @(Find-Problem 'F5' '.').Count -eq 0 -and @(Find-Problem 'F8' '.').Count -eq 0) "a valid must feature, a could with Fun: none and a won't (curly apostrophe) with Fun: none are clean"
Assert-True (@(Find-Problem 'F4' '.').Count -eq 0) 'a must feature with Fun: none is clean (credits, crash reports, cloud saves: work that serves no kind of fun)'
$support = @(Get-SupportFeatures $gdd)
Assert-True ($support.Count -eq 1 -and $support[0].id -eq 'F4' -and $support[0].priority -eq 'must' -and $support[0].title -eq 'Saving') "supportFeatures lists the must and should features with Fun: none, and not the could or won't ones: $(@($support | ForEach-Object { $_.id }) -join ', ')"
Assert-True (@(Find-Problem 'F3' "''").Count -eq 0) 'a trailing comma gives no empty kind'
$priorities = @($gdd.features | ForEach-Object { "$($_.id)=$($_.priority)" }) -join ' '
Assert-True ($priorities -match "F6=won't" -and $priorities -match "F8=won't") "won't is read whole, with a straight or curly apostrophe (not 'won'): $priorities"
$f2 = @($gdd.features | Where-Object { $_.id -eq 'F1' })[0]
Assert-True (($f2.fun -join ',') -eq 'challenge,sensation') 'a valid Fun line gives its kinds'

# --- Rejected ideas ---
$lines = @($gdd.rejectedLines)
Assert-True ($lines.Count -eq 5 -and $lines[0].idea -eq 'A crafting system' -and $lines[0].date -eq '2026-03-14' -and $lines[0].words -eq '"No crafting, ever. The game is about the run."' -and $lines[0].line -eq 54 -and $lines[1].idea -eq 'Online leaderboards' -and $lines[1].line -eq 56) "the dated rejected lines under Changes are read with their idea, date, words and line (a - or * bullet): $(@($lines | ForEach-Object { "$($_.line) $($_.idea)" }) -join ' | ')"
Assert-True ($lines[2].idea -eq 'Weather cycles' -and $lines[2].date -eq '2026-03-22' -and $lines[2].words -eq '"maybe never"' -and $lines[2].line -eq 64) "a bold date, a space before the comma, a capital R and a trailing comment still read: $($lines[2].date) '$($lines[2].idea)' '$($lines[2].words)'"
Assert-True ($lines[3].idea -eq 'Daily challenges' -and $lines[3].line -eq 70 -and $lines[4].idea -eq 'Mounts' -and $lines[4].line -eq 72) "a heading or an open comment inside a code fence does not hide the lines after it, the fenced example is not read, and the text after a closing --> is: $(@($lines | ForEach-Object { "$($_.line) $($_.idea)" }) -join ' | ')"
$all = @(Get-GddRejected $gdd)
Assert-True ($all.Count -eq 7 -and (@($all | ForEach-Object { if ($_.feature) { $_.feature } else { $_.idea } }) -join ',') -eq "A crafting system,Online leaderboards,Weather cycles,Daily challenges,Mounts,F6,F8") "gdd.rejected holds the rejected lines, then the won't features: $(@($all | ForEach-Object { "$($_.idea) [$($_.feature)]" }) -join ', ')"
$bad = @(Get-GddRejectionProblems $gdd)
Assert-True ($bad.Count -eq 2 -and $bad[0].line -eq 57 -and $bad[0].problem -match 'not a rejected idea in the form' -and $bad[1].line -eq 58 -and $bad[1].problem -match "'2026-13-40' is not a date" -and @($bad | Where-Object { $_.fix -notmatch 'yyyy-mm-dd, rejected: <the idea>: <the owner''s words>' }).Count -eq 0) "a malformed rejected line and an impossible date are each named with the form to write, and nothing else is (an ordinary change, one that says the playtesters rejected something, prose, a comment, Out of scope): $(@($bad | ForEach-Object { "$($_.line) $($_.problem)" }) -join ' | ')"
$jam = Join-Path ([System.IO.Path]::GetTempPath()) "gdd-jam-$([guid]::NewGuid().ToString('n').Substring(0, 8)).md"
Set-Content -LiteralPath $jam "# Jam`n`n## Cut list`n`n1. Boss rush`n2. Level editor (rejected: too big)`n3. 2026-06-04, rejected: Night mode: after the jam`n`n- 2026-06-02, rejected: Online co-op: too much for seven days`n`n## Days`n`n- 2026-06-03, rejected: not under Cut list or Changes`n"
$jamGdd = Read-Gdd $jam
Remove-Item -LiteralPath $jam
Assert-True ((@($jamGdd.rejectedLines | ForEach-Object idea) -join ',') -eq 'Night mode,Online co-op' -and @($jamGdd.rejectedMalformed).Count -eq 0) "a jam GDD's Cut list holds rejected lines too (numbered or bulleted), an ordinary cut item that says rejected is not one, and another section's are not read: $(@($jamGdd.rejectedLines | ForEach-Object idea) -join ',') / $(@($jamGdd.rejectedMalformed | ForEach-Object text) -join ' | ')"

# --- The shipped GDDs are clean ---
foreach ($path in 'ci/godot/templates/GDD.md', 'ci/godot/templates/GDD-jam.md', 'examples/csharp/game/docs/GDD.md') {
    $read = Read-Gdd (Join-Path $root $path)
    $clean = @(Get-GddProblems $read) + @(Get-GddRejectionProblems $read)
    Assert-True ($clean.Count -eq 0) "$path follows the grammar: $(@($clean | ForEach-Object { $_.problem }) -join ' | ')"
}

# --- doctor fails on them, status lists them ---
$dir = Join-Path ([System.IO.Path]::GetTempPath()) "gdd-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
Copy-Item -LiteralPath (Join-Path $root 'examples/gdscript') -Destination $dir -Recurse
New-Item -ItemType Directory -Force (Join-Path $dir 'docs') | Out-Null
try {
    Copy-Item -LiteralPath $fixture (Join-Path $dir 'docs/GDD.md')
    $out = & pwsh -NoProfile -NonInteractive -File $ci doctor -Json -Project $dir 2>$null | Out-String
    $doc = $out | ConvertFrom-Json -Depth 20
    $gddChecks = @($doc.checks | Where-Object { $_.message -match 'GDD\.md line \d+:' -and $_.status -eq 'FAIL' })
    Assert-True ($LASTEXITCODE -ne 0 -and $doc.error.code -eq 'doctor-problems' -and $gddChecks.Count -eq $expected.Count -and @($gddChecks | Where-Object { -not $_.fix }).Count -eq 0) "doctor fails with doctor-problems, one FAIL with its fix per problem: $($gddChecks.Count) GDD checks"
    $rejectWarns = @($doc.checks | Where-Object { $_.message -match 'GDD\.md line (57|58):' })
    Assert-True ($rejectWarns.Count -eq 2 -and @($rejectWarns | Where-Object { $_.status -ne 'WARN' -or $_.fix -notmatch 'rejected:' }).Count -eq 0) "a malformed rejected line is a WARN with its fix, never a FAIL: $(@($rejectWarns | ForEach-Object { "$($_.status) $($_.message)" }) -join ' | ')"
    $out = & pwsh -NoProfile -NonInteractive -File $ci status -Json -Project $dir 2>$null | Out-String
    $status = $out | ConvertFrom-Json -Depth 20
    Assert-True ($status.ok -and @($status.gdd.problems).Count -eq $expected.Count -and @($status.warnings | Where-Object { $_ -match '^GDD line \d+: .* Fix: ' }).Count -eq ($expected.Count + 2)) 'status never fails on them, and lists each as a warning with its fix (the two malformed rejected lines too)'
    $listed = @($status.gdd.rejected)
    Assert-True ($listed.Count -eq 7 -and $listed[0].idea -eq 'A crafting system' -and $listed[0].date -eq '2026-03-14' -and $listed[0].words -match 'No crafting' -and $listed[5].feature -eq 'F6' -and $null -eq $listed[5].date) "status -Json reports gdd.rejected: the dated lines, then the won't features"
    $text = & pwsh -NoProfile -NonInteractive -File $ci status -Project $dir 2>&1 | Out-String
    Assert-True ($text -match 'Rejected: 7 idea\(s\), newest 2026-03-22: Weather cycles') "status names the count and the newest rejected idea: $(($text -split "`n" | Where-Object { $_ -match 'Rejected' }) -join ' ')"
    Assert-True (@($status.gdd.supportFeatures).Count -eq 1 -and @($status.gdd.supportFeatures)[0].id -eq 'F4') 'status -Json reports gdd.supportFeatures'
    Copy-Item -LiteralPath (Join-Path $root 'examples/csharp/game/docs/GDD.md') (Join-Path $dir 'docs/GDD.md') -Force
    $out = & pwsh -NoProfile -NonInteractive -File $ci doctor -Json -Project $dir 2>$null | Out-String
    $doc = $out | ConvertFrom-Json -Depth 20
    Assert-True (@($doc.checks | Where-Object { $_.message -match '^GDD: 5 feature\(s\), each with one Priority and one Fun line' -and $_.status -eq 'OK' }).Count -eq 1 -and @($doc.checks | Where-Object { $_.message -match 'GDD\.md line' }).Count -eq 0) 'a clean GDD is one OK line in doctor'
} finally { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }

if ($failures.Count) { Write-Host "`n$($failures.Count) failed"; exit 1 }
Write-Host "`nGDD grammar self-test passed"
exit 0
