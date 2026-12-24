#!/usr/bin/env pwsh
# Self-test of `playtest`: reads tests/playtest-fixture's synthetic sessions (one session split over a .json and a .jsonl
# file, a batch sent twice, an event missing a field, another game event, a broken file, a level playtest.json does not
# list) and checks the counts, medians, hot cells and PNG heat maps, alone, over a level screenshot and for level ids that
# differ only in case; and, with -Schema, a game's own events in rooms/: byEvent's counts, shares and medians, and a broken
# schema. The PNGs are read here with .NET's zlib and a CRC of this file's own, not with the kit's decoder;
# the screenshot is written here with all five PNG row filters, as libpng (Godot's screenshots) uses them. No Godot, no
# network, about ten seconds.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
Add-Type -AssemblyName System.IO.Compression   # ZLibStream, for the screenshot written and the maps read here
$ci =Join-Path $root 'ci/godot/hyperdot.ps1'
$fixture = Join-Path $root 'tests/playtest-fixture'
$failures = [System.Collections.Generic.List[string]]::new()
$work = Join-Path ([System.IO.Path]::GetTempPath()) "playtest-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
New-Item -ItemType Directory -Force $work | Out-Null

function Invoke-PlaytestCommand([string]$Project, [string[]]$Arguments = @()) {
    $json = & pwsh -NoProfile -NonInteractive -File $ci playtest -Project $Project -Json @Arguments 2>$null
    return ($json | Out-String | ConvertFrom-Json)
}

$crcTable = [long[]]::new(256)
for ($n = 0; $n -lt 256; $n++) {
    $c = [long]$n
    for ($k = 0; $k -lt 8; $k++) { $c = if ($c -band 1) { 0xEDB88320L -bxor ($c -shr 1) } else { $c -shr 1 } }
    $crcTable[$n] = $c
}
function Get-TestCrc([byte[]]$Bytes, [int]$Offset, [int]$Count) {
    $c = 0xFFFFFFFFL
    for ($i = $Offset; $i -lt $Offset + $Count; $i++) { $c = $crcTable[($c -bxor $Bytes[$i]) -band 0xFF] -bxor ($c -shr 8) }
    return $c -bxor 0xFFFFFFFFL
}
function Read-TestUInt32([byte[]]$Bytes, [int]$At) {
    return ([long]$Bytes[$At] -shl 24) -bor ([long]$Bytes[$At + 1] -shl 16) -bor ([long]$Bytes[$At + 2] -shl 8) -bor [long]$Bytes[$At + 3]
}
function ConvertTo-TestUInt32([long]$Value) {
    return , [byte[]]@((($Value -shr 24) -band 0xFF), (($Value -shr 16) -band 0xFF), (($Value -shr 8) -band 0xFF), ($Value -band 0xFF))
}
function New-TestChunk([string]$Type, [byte[]]$Data) {
    $body = [byte[]]::new(4 + $Data.Length)
    [System.Text.Encoding]::ASCII.GetBytes($Type).CopyTo($body, 0)
    $Data.CopyTo($body, 4)
    $out = [System.IO.MemoryStream]::new()
    $out.Write((ConvertTo-TestUInt32 $Data.Length), 0, 4)
    $out.Write($body, 0, $body.Length)
    $out.Write((ConvertTo-TestUInt32 (Get-TestCrc $body 0 $body.Length)), 0, 4)
    return , $out.ToArray()
}

# A PNG as a game's screenshot: 8-bit RGB, each row with one of the five filters in turn. Pixel (x, y) is
# (x mod 256, 2y mod 256, (x + y) mod 256).
function Write-TestScreenshot([string]$Path, [int]$Width, [int]$Height) {
    $stride = $Width * 3
    $raw = [byte[]]::new($stride * $Height)
    for ($y = 0; $y -lt $Height; $y++) {
        for ($x = 0; $x -lt $Width; $x++) {
            $i = $y * $stride + $x * 3
            $raw[$i] = $x % 256; $raw[$i + 1] = (2 * $y) % 256; $raw[$i + 2] = ($x + $y) % 256
        }
    }
    $filtered = [byte[]]::new(($stride + 1) * $Height)
    for ($y = 0; $y -lt $Height; $y++) {
        $filter = $y % 5
        $filtered[$y * ($stride + 1)] = $filter
        for ($i = 0; $i -lt $stride; $i++) {
            $left = if ($i -ge 3) { [int]$raw[$y * $stride + $i - 3] } else { 0 }
            $up = if ($y -gt 0) { [int]$raw[($y - 1) * $stride + $i] } else { 0 }
            $corner = if ($i -ge 3 -and $y -gt 0) { [int]$raw[($y - 1) * $stride + $i - 3] } else { 0 }
            $predicted = switch ($filter) {
                0 { 0 }
                1 { $left }
                2 { $up }
                3 { [int][Math]::Floor(($left + $up) / 2) }
                4 {
                    $p = $left + $up - $corner
                    $pa = [Math]::Abs($p - $left); $pb = [Math]::Abs($p - $up); $pc = [Math]::Abs($p - $corner)
                    if ($pa -le $pb -and $pa -le $pc) { $left } elseif ($pb -le $pc) { $up } else { $corner }
                }
            }
            $filtered[$y * ($stride + 1) + 1 + $i] = ([int]$raw[$y * $stride + $i] - $predicted + 256) % 256
        }
    }
    $packed = [System.IO.MemoryStream]::new()
    $z = [System.IO.Compression.ZLibStream]::new($packed, [System.IO.Compression.CompressionLevel]::Optimal, $true)
    $z.Write($filtered, 0, $filtered.Length)
    $z.Dispose()
    $ihdr = [byte[]]::new(13)
    (ConvertTo-TestUInt32 $Width).CopyTo($ihdr, 0)
    (ConvertTo-TestUInt32 $Height).CopyTo($ihdr, 4)
    $ihdr[8] = 8; $ihdr[9] = 2   # 8 bits, RGB
    $file = [System.IO.MemoryStream]::new()
    $file.Write([byte[]]@(137, 80, 78, 71, 13, 10, 26, 10), 0, 8)
    foreach ($chunk in @((New-TestChunk 'IHDR' $ihdr), (New-TestChunk 'IDAT' $packed.ToArray()), (New-TestChunk 'IEND' ([byte[]]::new(0))))) {
        $file.Write($chunk, 0, $chunk.Length)
    }
    [System.IO.File]::WriteAllBytes($Path, $file.ToArray())
}

# Reads one of the kit's heat maps: checks the signature and every chunk's CRC, inflates the image data, and returns
# width, height and the rows (RGBA, each after its filter byte, which must be 0).
function Read-TestPng([string]$Path) {
    $bytes = [System.IO.File]::ReadAllBytes($Path)
    $signature = [byte[]]@(137, 80, 78, 71, 13, 10, 26, 10)
    for ($i = 0; $i -lt 8; $i++) { if ($bytes[$i] -ne $signature[$i]) { throw "$Path is not a PNG" } }
    $at = 8; $width = 0; $height = 0; $colour = -1
    $idat = [System.IO.MemoryStream]::new()
    while ($at -lt $bytes.Length) {
        $length = [int](Read-TestUInt32 $bytes $at)
        $type = [System.Text.Encoding]::ASCII.GetString($bytes, $at + 4, 4)
        if ((Get-TestCrc $bytes ($at + 4) ($length + 4)) -ne (Read-TestUInt32 $bytes ($at + 8 + $length))) { throw "${Path}: bad CRC in $type" }
        if ($type -eq 'IHDR') { $width = [int](Read-TestUInt32 $bytes ($at + 8)); $height = [int](Read-TestUInt32 $bytes ($at + 12)); $colour = $bytes[$at + 17] }
        if ($type -eq 'IDAT') { $idat.Write($bytes, $at + 8, $length) }
        $at += 12 + $length
    }
    if ($colour -ne 6) { throw "${Path}: colour type $colour, expected RGBA (6)" }
    $idat.Position = 0
    $rows = [System.IO.MemoryStream]::new()
    $z = [System.IO.Compression.ZLibStream]::new($idat, [System.IO.Compression.CompressionMode]::Decompress)
    $z.CopyTo($rows)
    $z.Dispose()
    $data = $rows.ToArray()
    if ($data.Length -ne ($width * 4 + 1) * $height) { throw "${Path}: $($data.Length) bytes of rows for ${width}x$height" }
    return @{ Width = $width; Height = $height; Data = $data }
}
function Get-TestPixel($Png, [int]$X, [int]$Y) {
    $row = $Y * ($Png.Width * 4 + 1)
    if ($Png.Data[$row] -ne 0) { throw "row $Y uses filter $($Png.Data[$row])" }
    $i = $row + 1 + $X * 4
    return "$($Png.Data[$i]),$($Png.Data[$i + 1]),$($Png.Data[$i + 2]),$($Png.Data[$i + 3])"
}
function Assert-Equal($Actual, $Expected, [string]$What) {
    if ("$Actual" -ne "$Expected") { $failures.Add("${What}: got '$Actual', expected '$Expected'") }
}

try {
    # 1. The fixture as it is: counts, medians, hot cells, PNG sizes and colours.
    $r = Invoke-PlaytestCommand $fixture @('-Results', (Join-Path $work 'first'))
    if (-not $r.ok) { throw "playtest failed: $($r.error.code) $($r.error.message)" }
    $p = $r.playtest
    Assert-Equal "$($p.files) $($p.batches) $($p.sessions)" '5 6 3' 'files, batches, sessions'
    Assert-Equal "$($p.events) $($p.duplicates) $($p.invalidEvents) $($p.otherEvents)" '22 1 1 1' 'events, duplicates, invalid, other'
    Assert-Equal ($p.builds -join ',') '0.3.0-greybox,0.3.1-art' 'builds'
    Assert-Equal "$($p.skipped[0].file)" 'broken.json' 'skipped file'
    Assert-Equal "$($p.invalid[0].event) $($p.invalid[0].seq): $($p.invalid[0].reason)" 'death 3: checkpoint is missing' 'invalid event'
    Assert-Equal ($p.unknownLevels -join ',') 'secret' 'levels playtest.json does not list'
    Assert-Equal (@($p.levels | ForEach-Object level) -join ',') 'cave,hub,secret' 'level order (playtest.json first)'

    $hub = $p.levels | Where-Object level -eq 'hub'
    Assert-Equal "$($hub.sessions) $($hub.levelTime.count) $($hub.levelTime.median) $($hub.levelTime.min) $($hub.levelTime.max)" '3 3 200 100 400' 'hub level time (sessions, count, median, min, max)'
    Assert-Equal "$($hub.levelTime.finished)/$($hub.levelTime.quit)/$($hub.levelTime.failed)" '2/1/0' 'hub results'
    Assert-Equal "$($hub.deaths.total) $($hub.deaths.medianPerSession) $($hub.deaths.maxPerSession)" '3 1 2' 'hub deaths (total, median per session, max)'
    Assert-Equal "$($hub.stuck.total) $($hub.stuck.sessions) $($hub.stuck.medianPerSession) $($hub.stuck.medianSeconds) $($hub.stuck.maxSeconds)" '3 2 1 150 300' 'hub stalls (total, sessions, median per session, median s, max s)'
    Assert-Equal "$($hub.hints) $($hub.revisits)" '1 0' 'hub hints and revisits'
    Assert-Equal (@($hub.items | ForEach-Object { "$($_.item):$($_.sessions):$($_.share)" }) -join ' ') '1:2:0.667 2:1:0.333' 'hub items found'

    $cave = $p.levels | Where-Object level -eq 'cave'
    Assert-Equal "$($cave.sessions) $($cave.levelTime.median) $($cave.levelTime.finished)/$($cave.levelTime.failed)" '2 60 1/1' 'cave level time'
    Assert-Equal "$($cave.deaths.total) $($cave.deaths.medianPerSession) $($cave.stuck.total) $($cave.stuck.medianPerSession) $($null -eq $cave.stuck.medianSeconds)" '4 2 0 0 True' 'cave deaths and stalls'
    Assert-Equal "$($cave.revisits) $($cave.solvedButStayed.total) $($cave.solvedButStayed.medianSeconds)" '1 1 45' 'cave revisits and solved but stayed'
    Assert-Equal "$(($p.levels | Where-Object level -eq 'secret').levelTime.median)" '30' 'a level playtest.json does not list is still reported'

    Assert-Equal (@($p.heatmaps | ForEach-Object { "$($_.level).$($_.event)" }) -join ',') 'cave.death,cave.revisit,cave.solved_but_stayed,hub.stuck,hub.death,hub.item_found,hub.hint_requested' 'heat maps'
    $hubDeath = $p.heatmaps | Where-Object { $_.level -eq 'hub' -and $_.event -eq 'death' }
    Assert-Equal "$($hubDeath.plane) $($hubDeath.cell) $($hubDeath.cols)x$($hubDeath.rows) $($hubDeath.width)x$($hubDeath.height)" 'xy 64 4x4 64x64' 'hub grid (auto plane, playtest.json cell, 16 px a cell)'
    $hubStuck = $p.heatmaps | Where-Object { $_.level -eq 'hub' -and $_.event -eq 'stuck' }
    Assert-Equal (@($hubStuck.hotCells | ForEach-Object { "$($_.col),$($_.row)x$($_.count) from $($_.from -join ',')" }) -join '; ') '1,0x2 from 64,0; 2,1x1 from 128,64' 'hub stall hot cells'
    $caveDeath = $p.heatmaps | Where-Object { $_.level -eq 'cave' -and $_.event -eq 'death' }
    Assert-Equal "$($caveDeath.plane) $($caveDeath.cols)x$($caveDeath.rows) $($caveDeath.width)x$($caveDeath.height) $($caveDeath.count) $($caveDeath.outside) $($caveDeath.maxCount)" 'xz 10x5 160x80 4 1 2' 'cave death grid (bounds, xz, one death outside)'
    Assert-Equal "$($caveDeath.hotCells[0].col),$($caveDeath.hotCells[0].row)x$($caveDeath.hotCells[0].count)" '1,1x2' 'cave death hottest cell'

    foreach ($m in $p.heatmaps) {
        if (-not (Test-Path -LiteralPath $m.file)) { $failures.Add("missing $($m.file)"); continue }
        $png = Read-TestPng $m.file
        Assert-Equal "$($png.Width)x$($png.Height)" "$($m.width)x$($m.height)" "$(Split-Path $m.file -Leaf) size"
    }
    $png = Read-TestPng $caveDeath.file
    Assert-Equal (Get-TestPixel $png 24 24) '189,0,38,255' 'the hottest cell takes the top of the ramp'
    Assert-Equal (Get-TestPixel $png 152 72) '253,141,60,255' 'a cell at half the maximum takes the middle of the ramp'
    Assert-Equal (Get-TestPixel $png 0 0) '20,23,28,255' 'an empty cell stays dark'
    foreach ($f in 'playtest.json', 'playtest.md') { if (-not (Test-Path -LiteralPath (Join-Path $work "first/$f"))) { $failures.Add("no $f written") } }

    # 2. The same folder gives the same pictures.
    $again = Invoke-PlaytestCommand $fixture @('-Results', (Join-Path $work 'again'))
    foreach ($m in $p.heatmaps) {
        $twin = Join-Path $work "again/heatmaps/$(Split-Path $m.file -Leaf)"
        if ((Get-FileHash -LiteralPath $m.file).Hash -ne (Get-FileHash -LiteralPath $twin).Hash) { $failures.Add("$(Split-Path $m.file -Leaf) differs between two runs") }
    }
    if (-not $again.ok) { $failures.Add('the second run failed') }

    # 3. Over a screenshot: the picture keeps its size, empty cells keep their pixels, the rest are blended.
    $copy = Join-Path $work 'game'
    Copy-Item -Recurse $fixture $copy
    Write-TestScreenshot (Join-Path $copy 'playtests/cave.png') 200 100
    $config = Get-Content -LiteralPath (Join-Path $copy 'playtest.json') -Raw | ConvertFrom-Json -AsHashtable
    $config['levels']['cave']['image'] = 'playtests/cave.png'
    $config | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $copy 'playtest.json')
    $over = Invoke-PlaytestCommand $copy @('-Results', (Join-Path $work 'over'))
    if (-not $over.ok) { throw "playtest over a screenshot failed: $($over.error.code) $($over.error.message)" }
    $m = $over.playtest.heatmaps | Where-Object { $_.level -eq 'cave' -and $_.event -eq 'death' }
    $png = Read-TestPng $m.file
    Assert-Equal "$($png.Width)x$($png.Height)" '200x100' 'a map over a screenshot has its size'
    Assert-Equal (Get-TestPixel $png 110 10) '110,20,120,255' 'an empty cell keeps the screenshot (all five row filters read)'
    Assert-Equal (Get-TestPixel $png 25 30) '132,21,44,255' 'the hottest cell is blended at 65% over the screenshot'
    Assert-Equal (Get-TestPixel $png 190 90) '231,155,47,255' 'a cell at half the maximum is blended too'
    Assert-Equal "$(($over.playtest.heatmaps | Where-Object { $_.level -eq 'hub' -and $_.event -eq 'death' }).width)" '64' 'a level without a screenshot is unchanged'

    # 4. -HotspotCell overrides playtest.json's cell.
    $coarse = Invoke-PlaytestCommand $fixture @('-Results', (Join-Path $work 'coarse'), '-HotspotCell', '128')
    $m = $coarse.playtest.heatmaps | Where-Object { $_.level -eq 'hub' -and $_.event -eq 'stuck' }
    Assert-Equal "$($m.cell) $($m.cols)x$($m.rows) $($m.hotCells[0].col),$($m.hotCells[0].row)x$($m.hotCells[0].count)" '128 2x2 0,0x2' '-HotspotCell 128'

    # 4b. Level ids that differ only in case get a map each: on Windows and macOS one file would overwrite the other.
    $cased = Join-Path $work 'cased'
    New-Item -ItemType Directory -Force (Join-Path $cased 'playtests/sessions') | Out-Null
    Copy-Item -LiteralPath (Join-Path $fixture 'project.godot') -Destination $cased
    $seq = 0
    $deaths = @(foreach ($level in 'Cave', 'cave', 'cave-2') {
        $seq++
        [ordered]@{ event = 'death'; v = 1; seq = $seq; t = '2026-10-21T09:00:00.0000000Z'; fields = [ordered]@{ level = $level; x = 10; y = 10; z = 0; level_seconds = 5; checkpoint = 0 } }
    })
    [ordered]@{ schema = 1; session = 'c1'; build = '1'; events = $deaths } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $cased 'playtests/sessions/c1.json')
    $twins = Invoke-PlaytestCommand $cased @('-Results', (Join-Path $work 'cased-results'))
    $names = @($twins.playtest.heatmaps | ForEach-Object { "$($_.level)=$(Split-Path $_.file -Leaf)" }) -join ', '
    Assert-Equal $names 'Cave=Cave.death.png, cave=cave-2.death.png, cave-2=cave-2-2.death.png' 'level ids that differ in case get their own heat maps'
    Assert-Equal "$(@(Get-ChildItem -LiteralPath (Join-Path $work 'cased-results/heatmaps') -Filter '*.png').Count)" '3' 'three heat map files'

    # 4c. A cell that is tiny gives a grid too large for an int: invalid-playtest-config, not a crash; -HotspotCell 0 or below
    # is refused as invalid-arguments, and a tiny cell in playtest.json is the same config problem.
    $tiny = Invoke-PlaytestCommand $fixture @('-Results', (Join-Path $work 'tiny'), '-HotspotCell', '0.000000001')
    Assert-Equal "$($tiny.ok) $($tiny.error.code)" 'False invalid-playtest-config' '-HotspotCell 0.000000001'
    foreach ($badCell in '-5', '0') {
        $refused = Invoke-PlaytestCommand $fixture @('-Results', (Join-Path $work 'refused'), '-HotspotCell', $badCell)
        Assert-Equal "$($refused.ok) $($refused.error.code)" 'False invalid-arguments' "-HotspotCell $badCell"
    }
    $tinyJson = Join-Path $work 'tiny-json'
    Copy-Item -LiteralPath $fixture -Destination $tinyJson -Recurse
    $tinyConfig = Get-Content -LiteralPath (Join-Path $tinyJson 'playtest.json') -Raw | ConvertFrom-Json -AsHashtable
    $tinyConfig['levels']['cave']['cell'] = 0.000000001
    $tinyConfig | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $tinyJson 'playtest.json')
    $tinyResult = Invoke-PlaytestCommand $tinyJson @('-Results', (Join-Path $work 'tiny-json-results'))
    Assert-Equal "$($tinyResult.ok) $($tinyResult.error.code)" 'False invalid-playtest-config' 'a tiny cell in playtest.json'

    # 5. Errors.
    $none = Invoke-PlaytestCommand $fixture @('-Results', (Join-Path $work 'none'), '-Sessions', (Join-Path $work 'no-such-folder'))
    Assert-Equal "$($none.ok) $($none.error.code)" 'False no-playtest-sessions' 'a missing sessions folder'
    # Events of another version, unknown names, no events: nothing counted is a failure, not an empty report. Some bad ones
    # are a warning, which says when they are the most.
    $counts = { param([string]$Name, [object[]]$Events)
        $dir = Join-Path $work "events-$Name"
        New-Item -ItemType Directory -Force $dir | Out-Null
        ConvertTo-Json -InputObject ([ordered]@{ session = 's1'; build = '1.0'; events = @($Events) }) -Depth 6 | Set-Content -LiteralPath (Join-Path $dir 's1.json')
        return Invoke-PlaytestCommand $fixture @('-Results', (Join-Path $work "out-$Name"), '-Sessions', $dir)
    }
    $time = { param([int]$Seq, [int]$V) [ordered]@{ event = 'level_time'; v = $V; seq = $Seq; t = 1; fields = [ordered]@{ level = 'cave'; seconds = 60; result = 'finished' } } }
    $newer = & $counts 'newer' @((& $time 1 2), (& $time 2 2))
    Assert-Equal "$($newer.ok) $($newer.error.code) $($newer.playtest.invalidEvents) $($newer.playtest.events)" 'False no-playtest-events 2 0' 'every event at another version'
    if ("$($newer.error.message)" -notmatch 'level_time: version 2; this report reads version 1 \(2 of 2\)') { $failures.Add("the error should give the reason: $($newer.error.message)") }
    if (Test-Path -LiteralPath (Join-Path $work 'out-newer/playtest.md')) { $failures.Add('no report when nothing was counted') }
    $foreign = & $counts 'foreign' @([ordered]@{ event = 'boss_seen'; v = 1; seq = 1; t = 1; fields = [ordered]@{} })
    Assert-Equal "$($foreign.error.code) $($foreign.playtest.otherEvents)" 'no-playtest-events 1' 'only events that are not in the schema'
    if ("$($foreign.error.message)" -notmatch 'boss_seen.*-Schema') { $failures.Add("the error should name the events and -Schema: $($foreign.error.message)") }
    $empty = & $counts 'empty' @()
    Assert-Equal "$($empty.error.code) $($empty.error.message -match 'hold no events')" 'no-playtest-events True' 'batches without events'
    $few = & $counts 'few' @((& $time 1 1), (& $time 2 1), (& $time 3 2))
    Assert-Equal "$($few.ok) $($few.playtest.events) $(@($few.playtest.warnings).Count) $($few.playtest.warnings[0] -match '^1 of 3 ') $($few.playtest.warnings[0] -match 'more than half')" 'True 2 1 True False' 'a few bad events: a warning'
    $most = & $counts 'most' @((& $time 1 1), (& $time 2 2), (& $time 3 2))
    Assert-Equal "$($most.ok) $($most.playtest.warnings[0] -match '^2 of 3 .*more than half')" 'True True' 'mostly bad events: the warning says so'
    if ((Get-Content -LiteralPath $most.playtest.summary -Raw) -notmatch '\*\*Warning:\*\* 2 of 3') { $failures.Add('playtest.md should carry the warning') }
    $high = @(foreach ($n in 1..4) { $x = & $time $n 1; $x.fields.seconds = -1.5 * $n; $x })
    $range = & $counts 'range' @((& $time 9 1), (& $time 10 2), $high[0], $high[1], $high[2], $high[3])
    Assert-Equal "$($range.playtest.warnings[0] -match 'most often level_time: seconds does not fit number .*\(4 of 5\)')" 'True' 'the most common reason, whatever the values'
    # The same batch in two files: the bad event counts once, so one of two is not more than half.
    $twice = Join-Path $work 'events-twice'
    New-Item -ItemType Directory -Force $twice | Out-Null
    $batch = ConvertTo-Json -InputObject ([ordered]@{ session = 's1'; events = @((& $time 1 1), (& $time 2 2)) }) -Depth 6
    foreach ($file in 'a.json', 'b.json') { Set-Content -LiteralPath (Join-Path $twice $file) -Value $batch }
    $sent = Invoke-PlaytestCommand $fixture @('-Results', (Join-Path $work 'out-twice'), '-Sessions', $twice)
    Assert-Equal "$($sent.playtest.events) $($sent.playtest.invalidEvents) $($sent.playtest.duplicates) $($sent.playtest.warnings[0] -match '^1 of 2 ') $($sent.playtest.warnings[0] -match 'more than half')" '1 1 2 True False' 'a batch with a bad event sent twice'
    Set-Content -LiteralPath (Join-Path $twice 'a.json') -Value '{"session":"s1","events":null}'
    Remove-Item -LiteralPath (Join-Path $twice 'b.json')
    $null1 = Invoke-PlaytestCommand $fixture @('-Results', (Join-Path $work 'out-null'), '-Sessions', $twice)
    Assert-Equal "$($null1.error.code) $($null1.error.message -match 'hold no events')" 'no-playtest-events True' 'events: null'
    $good = & $counts 'good' @((& $time 1 1), [ordered]@{ event = 'run_end'; v = 1; seq = 2; t = 2; fields = [ordered]@{} })
    Assert-Equal "$($good.ok) $(@($good.playtest.warnings).Count) $($good.playtest.otherEvents)" 'True 0 1' 'a game''s other events are no warning'
    # A file or line that cannot be read is a tester missing from the figures: a warning, in the summary too (#572).
    $cut = Join-Path $work 'events-cut'
    New-Item -ItemType Directory -Force $cut | Out-Null
    $whole = ConvertTo-Json -InputObject ([ordered]@{ session = 's1'; events = @(, (& $time 1 1)) }) -Depth 6 -Compress
    Set-Content -LiteralPath (Join-Path $cut 'a.jsonl') -Value @($whole, $whole.Substring(0, $whole.Length - 20))
    Set-Content -LiteralPath (Join-Path $cut 'b.json') -Value '{"session":"s2","ev'
    [System.IO.File]::WriteAllText((Join-Path $cut 'c.json'), '')
    [System.IO.File]::WriteAllText((Join-Path $cut 'd.jsonl'), '')
    $partly = Invoke-PlaytestCommand $fixture @('-Results', (Join-Path $work 'out-cut'), '-Sessions', $cut)
    Assert-Equal "$($partly.ok) $($partly.playtest.events) $(@($partly.playtest.warnings).Count) $($partly.playtest.warnings[0] -match '^4 session file.*: a\.jsonl:2, b\.json, c\.json, d\.jsonl$')" 'True 1 1 True' 'files cut short: a warning that counts and names them'
    if ((Get-Content -LiteralPath $partly.playtest.summary -Raw) -notmatch '\*\*Warning:\*\* 4 session file') { $failures.Add('playtest.md should say that files were left out') }
    Remove-Item -LiteralPath (Join-Path $cut 'a.jsonl')
    $allCut = Invoke-PlaytestCommand $fixture @('-Results', (Join-Path $work 'out-cut'), '-Sessions', $cut)
    Assert-Equal "$($allCut.error.code) $($allCut.error.message -match 'b\.json is not valid JSON')" 'no-playtest-sessions True' 'only files cut short: the error says why'

    # playtest.json (#573): a misspelt key and a boolean for a number are refused, levels that differ in case keep their own
    # settings, and bounds that miss every place of an event are a warning.
    $place = { param([int]$Seq, [string]$Level) [ordered]@{ event = 'death'; v = 1; seq = $Seq; t = 1; fields = [ordered]@{ level = $Level; x = 5; y = 0; z = 5; level_seconds = 5; checkpoint = 0 } } }
    $configured = Join-Path $work 'configured'
    New-Item -ItemType Directory -Force (Join-Path $configured 'playtests/sessions') | Out-Null
    Copy-Item -LiteralPath (Join-Path $fixture 'project.godot') -Destination $configured
    ConvertTo-Json -InputObject ([ordered]@{ session = 's1'; events = @((& $place 1 'Cave'), (& $place 2 'cave')) }) -Depth 6 | Set-Content -LiteralPath (Join-Path $configured 'playtests/sessions/s1.json')
    $withConfig = { param([string]$Json) Set-Content -LiteralPath (Join-Path $configured 'playtest.json') -Value $Json; Invoke-PlaytestCommand $configured @('-Results', (Join-Path $work 'out-configured')) }
    foreach ($case in @(
            @('{ "level": { "cave": {} } }', 'level: unknown setting'), @('{ "Cell": 3 }', 'Cell: unknown setting'), @('{ "cell": true }', 'cell must be a number'),
            @('{ "levels": { "cave": { "Plane": "xy" } } }', 'levels.cave.Plane: unknown setting'), @('{ "levels": { "cave": { "cell": true } } }', 'levels.cave.cell must be a number'),
            @('{ "levels": { "cave": { "bounds": [false, 0, true, 9] } } }', 'levels.cave.bounds must be'))) {
        $refused = & $withConfig $case[0]
        Assert-Equal "$($refused.error.code) $("$($refused.error.message)".Contains($case[1]))" 'invalid-playtest-config True' "playtest.json $($case[0])"
    }
    $twinsConfig = & $withConfig '{ "$comment": "a note", "levels": { "Cave": { "cell": 3 }, "cave": { "cell": 7 } } }'
    Assert-Equal "$(@($twinsConfig.playtest.heatmaps | ForEach-Object { "$($_.level)=$($_.cell)" }) -join ' ') $(@($twinsConfig.playtest.unknownLevels).Count) $(@($twinsConfig.playtest.warnings).Count)" 'Cave=3 cave=7 0 0' 'levels that differ in case keep their own settings'
    $away = & $withConfig '{ "levels": { "Cave": { "bounds": [0, 0, 10, 10] }, "cave": { "bounds": [100, 100, 200.5, 200] } } }'
    Assert-Equal "$($away.ok) $(@($away.playtest.warnings).Count) $("$($away.playtest.warnings[0])".StartsWith('Level cave: every place of death (1) is outside its bounds in playtest.json ([100, 100, 200.5, 200] on the xz plane)'))" 'True 1 True' 'bounds that miss every place of an event: a warning'
    $past = & $withConfig '{ "levels": { "Cave": { "bounds": [0, 0, 4, 4], "cell": 64 } } }'
    Assert-Equal "$(@($past.playtest.heatmaps | Where-Object level -ceq 'Cave' | ForEach-Object outside)) $(@($past.playtest.warnings).Count)" '1 1' 'a place past the bounds but inside the last cell is outside'
    # 1.7 / 0.1 rounds down to 17 but (1.7 - 17 * 0.1) / 0.1 to just under 0: the place belongs on the map all the same.
    $edge = Join-Path $work 'edge'
    New-Item -ItemType Directory -Force $edge | Out-Null
    $at = & $place 1 'Cave'; $at.fields.x = 1.7; $at.fields.z = 1.7
    ConvertTo-Json -InputObject ([ordered]@{ session = 's1'; events = @(, $at) }) -Depth 6 | Set-Content -LiteralPath (Join-Path $edge 's1.json')
    Set-Content -LiteralPath (Join-Path $configured 'playtest.json') -Value '{ "cell": 0.1 }'
    $rounded = Invoke-PlaytestCommand $configured @('-Results', (Join-Path $work 'out-configured'), '-Sessions', $edge)
    Assert-Equal "$($rounded.ok) $(@($rounded.playtest.heatmaps | ForEach-Object { "$($_.outside) $($_.maxCount)" })) $(@($rounded.playtest.warnings).Count)" 'True 0 1 0' 'without bounds no place is outside, whatever the cell rounds to'
    $config['levels']['cave'].Remove('bounds')
    $config | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $copy 'playtest.json')
    $bad = Invoke-PlaytestCommand $copy @('-Results', (Join-Path $work 'bad'))
    Assert-Equal "$($bad.ok) $($bad.error.code)" 'False invalid-playtest-config' 'a screenshot without bounds'
    if ("$($bad.error.message)" -notmatch 'image needs bounds') { $failures.Add("the error should say the image needs bounds: $($bad.error.message)") }

    # 6. -Schema: the game's own events (rooms/events.json), some as one event a .jsonl line with its session. byEvent counts
    # each event, the share of each label value (an allowed list in its order, with values never seen) and each number's
    # median, alone and per label value; a field the schema does not declare (a player's name) leaves the event out; a
    # template event copied unchanged (death) keeps its per-level figures, and an event with a level and x, y but no z
    # (marker) gets a heat map.
    $own = Invoke-PlaytestCommand $fixture @('-Results', (Join-Path $work 'own'), '-Sessions', (Join-Path $fixture 'rooms/sessions'), '-Schema', 'rooms/events.json')
    if (-not $own.ok) { throw "playtest -Schema failed: $($own.error.code) $($own.error.message)" }
    $o = $own.playtest
    Assert-Equal "$($o.events) $($o.duplicates) $($o.invalidEvents) $($o.otherEvents) $($o.sessions) $($o.builds -join ',')" '11 1 1 1 2 1.0,1.1' '-Schema: events, duplicates, invalid, other, sessions, builds'
    Assert-Equal "$($o.invalid[0].file) $($o.invalid[0].reason)" 'a.jsonl:8 name is not in the schema' '-Schema: an undeclared field leaves the event out'
    Assert-Equal (Split-Path $o.schema -Leaf) 'events.json' '-Schema: the schema read'
    Assert-Equal (@($o.byEvent | ForEach-Object { "$($_.event)=$($_.count)/$($_.sessions)" }) -join ' ') 'room_opened=2/2 puzzle_ended=4/2 vote=3/2 death=1/1 marker=1/1 never=0/0' 'byEvent counts and sessions, in the schema''s order'
    $ended = $o.byEvent | Where-Object event -eq 'puzzle_ended'
    Assert-Equal (@($ended.labels.variant.values | ForEach-Object { "$($_.value):$($_.count):$($_.share)" }) -join ' ') 'classic:3:0.75 speed:1:0.25' 'label shares'
    Assert-Equal "$($ended.flags.solved.true) $($ended.flags.solved.share)" '3 0.75' 'a flag''s share'
    Assert-Equal "$($ended.numbers.seconds.median) $($ended.numbers.seconds.min) $($ended.numbers.seconds.max)" '150 30 300' 'a number''s median, min and max'
    Assert-Equal (@($ended.byLabel.variant | ForEach-Object { "$($_.value):$($_.numbers.seconds.median)" }) -join ' ') 'classic:200 speed:30' 'a number''s median per label value'
    $opened = $o.byEvent | Where-Object event -eq 'room_opened'
    Assert-Equal (@($opened.labels.variant.values | ForEach-Object { "$($_.value):$($_.count)" }) -join ' ') 'classic:2 speed:0' 'an allowed value never seen is listed'
    Assert-Equal "$($null -eq ($opened.byLabel.variant | Where-Object value -eq 'speed').numbers.players.median)" 'True' 'no median for a value never seen'
    $vote = $o.byEvent | Where-Object event -eq 'vote'
    Assert-Equal (@($vote.labels.choice.values | ForEach-Object { "$($_.value):$($_.count)" }) -join ' ') 'blue:2 red:1' 'a free label by count (the duplicate counted once)'
    Assert-Equal (@($o.levels | ForEach-Object { "$($_.level) $($_.deaths.total) $($_.stuck.total)" }) -join ',') 'hall 1 0' 'levels from the events with a level; stuck is not in this schema'
    Assert-Equal (@($o.heatmaps | ForEach-Object { "$($_.level).$($_.event)" }) -join ',') 'hall.death,hall.marker' 'heat maps for the events with a level and x, y'
    if ((Get-Content -LiteralPath (Join-Path $work 'own/playtest.md') -Raw) -notmatch '\| puzzle_ended \| 4 \| 2 \| variant: classic 75%, speed 25%; solved: 75% true \| seconds 150 \|') { $failures.Add('playtest.md has no events table row for puzzle_ended') }
    $plain = Invoke-PlaytestCommand $fixture @('-Results', (Join-Path $work 'plain'))
    Assert-Equal "$($plain.playtest.PSObject.Properties.Name -contains 'byEvent') $($plain.playtest.PSObject.Properties.Name -contains 'schema')" 'False False' 'without -Schema, no byEvent'

    # 6b. A schema that is broken says what is wrong; a missing one is refused.
    $badSchema = Join-Path $work 'bad-events.json'
    '{ "events": { "x": { "v": 0, "fields": { "a": { "kind": "text" }, "n": { "kind": "number", "min": 5, "max": 1 }, "level": { "kind": "integer", "min": 0, "max": 9 } } } } }' | Set-Content -LiteralPath $badSchema
    $broken = Invoke-PlaytestCommand $fixture @('-Results', (Join-Path $work 'broken'), '-Sessions', (Join-Path $fixture 'rooms/sessions'), '-Schema', $badSchema)
    Assert-Equal "$($broken.ok) $($broken.error.code)" 'False invalid-playtest-schema' 'a broken schema'
    foreach ($says in 'events.x.v must', 'fields.a: expected', 'fields.n: a number needs min and max', 'level is the level''s id') {
        if ("$($broken.error.message)" -notmatch [regex]::Escape($says)) { $failures.Add("the schema error should say '$says': $($broken.error.message)") }
    }
    'not json' | Set-Content -LiteralPath $badSchema
    $notJson = Invoke-PlaytestCommand $fixture @('-Results', (Join-Path $work 'broken'), '-Schema', $badSchema)
    Assert-Equal "$($notJson.ok) $($notJson.error.code)" 'False invalid-playtest-schema' 'a schema that is not JSON'
    $missing = Invoke-PlaytestCommand $fixture @('-Results', (Join-Path $work 'broken'), '-Schema', 'no-such-events.json')
    Assert-Equal "$($missing.ok) $($missing.error.code)" 'False invalid-arguments' 'a schema that does not exist'

    # The limits of the shipped event definitions, read by Get-PlaytestEventProblem: a value at its maximum fits, one past it
    # does not; a label of 64 characters fits, 65 does not; a label from an allowed list is case-sensitive; no fields is a problem.
    . (Join-Path $root 'ci/godot/lib/Playtest.ps1')
    $schema = Get-Content -LiteralPath (Join-Path $root 'ci/godot/templates/playtest-events.json') -Raw | ConvertFrom-Json -AsHashtable
    $death = $schema['events']['death']
    $okFields = [ordered]@{ level = 'hub'; x = 1; y = 2; z = 0; level_seconds = 3; checkpoint = 0 }
    function Test-EventFits($Definition, $Fields) { return (-not (Get-PlaytestEventProblem $Definition $Fields)) }
    function Get-FieldsWith([string]$Key, $Value) { $copy = [ordered]@{} + $okFields; $copy[$Key] = $Value; return $copy }
    Assert-Equal (Test-EventFits $death $okFields) 'True' 'a valid death event'
    Assert-Equal (Test-EventFits $death (Get-FieldsWith 'x' 1000000)) 'True' 'a number at its maximum'
    Assert-Equal (Test-EventFits $death (Get-FieldsWith 'x' 1000001)) 'False' 'a number past its maximum'
    Assert-Equal (Test-EventFits $death (Get-FieldsWith 'checkpoint' 100000)) 'True' 'an integer at its maximum'
    Assert-Equal (Test-EventFits $death (Get-FieldsWith 'checkpoint' 100001)) 'False' 'an integer past its maximum'
    Assert-Equal (Test-EventFits $death (Get-FieldsWith 'level' ('a' * 64))) 'True' 'a label of 64 characters'
    Assert-Equal (Test-EventFits $death (Get-FieldsWith 'level' ('a' * 65))) 'False' 'a label of 65 characters'
    Assert-Equal (Test-EventFits $death $null) 'False' 'no fields'
    $withResult = @($schema['events'].Values | Where-Object { $_['fields'].Contains('result') })[0]
    $resultFields = [ordered]@{}
    foreach ($key in $withResult['fields'].Keys) { $resultFields[$key] = ($key -eq 'result') ? 'finished' : 1 }
    if ($resultFields.Contains('level')) { $resultFields['level'] = 'hub' }
    Assert-Equal (Test-EventFits $withResult $resultFields) 'True' 'an allowed result'
    $resultFields['result'] = 'Finished'
    Assert-Equal (Test-EventFits $withResult $resultFields) 'False' 'an allowed value in the wrong case'

    # A session named by the time it started, and a build by its date, are text (#529).
    $timed = Join-Path $work 'timed'
    New-Item -ItemType Directory -Force $timed | Out-Null
    Set-Content -LiteralPath (Join-Path $timed 'a.json') -Value '{ "session": "2026-01-01T10:00:00+02:00", "build": "2025-12-31T00:00:00Z", "events": [] }'
    $timedRead = Read-PlaytestBatches $timed
    Assert-Equal "$($timedRead.Skipped.Count) $(@($timedRead.Batches | ForEach-Object { "$($_.Batch['session']) $($_.Batch['build'])" }))" '0 2026-01-01T10:00:00+02:00 2025-12-31T00:00:00Z' 'a session named by its start time'

    # A free label keeps its 50 most frequent values; the rest are counted under other.
    $voteDefinition = @{ v = 1; fields = [ordered]@{ choice = @{ kind = 'label' } } }
    $tally = @{ Count = 0; Sessions = [System.Collections.Generic.HashSet[string]]::new(); Labels = @{}; Flags = @{}; Numbers = @{}; Groups = @{} }
    for ($i = 1; $i -le 60; $i++) { for ($j = 0; $j -lt $i; $j++) { Add-PlaytestEventTally $tally $voteDefinition @{ choice = "c$i" } 's' } }
    $summary = ConvertTo-PlaytestEventSummary 'vote' $voteDefinition $tally
    $choice = $summary['labels']['choice']
    Assert-Equal "$($choice['distinct']) $(@($choice['values']).Count) $($choice['values'][0]['value']) $($choice['other'])" '60 50 c60 55' 'a free label: 50 values shown, the rest under other'
    # The shipped template passes the schema check.
    Assert-Equal (@((Read-PlaytestSchema (Join-Path $root 'ci/godot/templates/playtest-events.json'))['events'].Keys).Count) '7' 'the template passes its own schema check'

    # Somebody's own files in the results folder (#551): in heatmaps, heatmaps as a file, a playtest.json that is no report, and a playtest.md alone.
    foreach ($path in 'heatmaps/plan.txt', 'heatmaps/cave.death.png', 'heatmaps/old/plan.txt', 'heatmaps', 'playtest.json', 'playtest.md') {
        $keep = Join-Path $work "keep-$($path -replace '\W', '-')"
        $file = Join-Path $keep $path
        New-Item -ItemType Directory -Force (Split-Path $file) | Out-Null
        Set-Content -LiteralPath $file -Value '{ "levels": {} }'
        $kept = Invoke-PlaytestCommand $fixture @('-Results', $keep)
        Assert-Equal (-not $kept.ok -and $kept.error.code -eq 'unsafe-results-dir' -and (Get-Content -LiteralPath $file -Raw).Trim() -eq '{ "levels": {} }' -and @(Get-ChildItem -LiteralPath $keep -Recurse -File -Force).Count -eq 1) $true "playtest keeps $path and stops: $(if ($kept.PSObject.Properties['error']) { $kept.error.message } else { 'it ran' })"
    }
    # The same folder again: the maps the earlier report lists go, also those of levels no longer played.
    $second = Join-Path $work 'second'
    $r1 = Invoke-PlaytestCommand $fixture @('-Results', $second)
    $gone = Join-Path $second 'heatmaps/gone.death.png'
    Copy-Item -LiteralPath $r1.playtest.heatmaps[0].file -Destination $gone
    $listed = Get-Content -LiteralPath $r1.playtest.report -Raw | ConvertFrom-Json
    $listed.heatmaps[0].file = 'C:\elsewhere\heatmaps\gone.death.png'   # a report moved from another computer
    $listed.heatmaps += [pscustomobject]@{ file = $r1.playtest.heatmaps[0].file }
    $listed | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $r1.playtest.report
    # A run that stops on a grid too large keeps the earlier report's maps, and does not lock the folder.
    $stopped = Invoke-PlaytestCommand $fixture @('-Results', $second, '-HotspotCell', '0.000000001')
    Assert-Equal ($stopped.error.code -eq 'invalid-playtest-config' -and (Test-Path -LiteralPath $gone)) $true 'a run that stops keeps the earlier maps'
    # What a system leaves in a folder is nobody's work.
    Set-Content -LiteralPath (Join-Path $second 'heatmaps/.DS_Store') -Value ''
    # And Godot's import of a map, when the folder is in the project.
    Set-Content -LiteralPath "$gone.import" -Value '[remap]'
    $r2 = Invoke-PlaytestCommand $fixture @('-Results', $second)
    $left = @(Get-ChildItem -LiteralPath (Join-Path $second 'heatmaps') -Force | Where-Object Name -ne '.DS_Store')
    Assert-Equal ($r2.ok -and -not (Test-Path -LiteralPath $gone) -and $left.Count -eq @($r2.playtest.heatmaps).Count) $true "a second run in the same folder replaces the first one's maps: $($left.Name -join ', ')"
} catch {
    $failures.Add("$_ ($($_.InvocationInfo.PositionMessage))")
} finally {
    Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
}

if ($failures.Count) { $failures | ForEach-Object { Write-Host "FAIL $_" -ForegroundColor Red }; exit 1 }
Write-Host 'playtest reads split, repeated and broken session files, counts and medians per level, finds the hot cells, and draws the same PNG heat maps every time, alone and over a screenshot; with -Schema it reads a game''s own events'
exit 0
