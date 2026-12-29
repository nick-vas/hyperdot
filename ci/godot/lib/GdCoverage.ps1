# Line coverage of GDScript (test -Coverage with GUT): the statements of a throwaway copy are marked, the GUT tests run on it
# once more, and the marks that were reached become a Cobertura file. Where the statements are: Get-GdStatements (GdStatements.ps1).
$script:GdCoverMark = 'preload("res://hyperdot_cover.gd").n'

# The text with a mark in front of every statement, on the statement's own line, so line numbers do not move.
function Add-GdMarks([string]$Text, [object[]]$Statements, [int]$FirstMark) {
    $lines = $Text -split "`n"
    $state = @{ Block = $false; Triple = $null; Open = $null; Quotes = 3; Verbatim = $false }
    $code = @(foreach ($line in $lines) { Hide-CodeLiterals $line.TrimEnd("`r") $false $state })
    $starts = [System.Collections.Generic.HashSet[int]]::new([int[]]@($Statements | ForEach-Object Line))
    for ($i = 0; $i -lt $Statements.Count; $i++) {
        $s = $Statements[$i]; $at = $s.Line - 1
        # An annotation on a line of its own covers what comes next, so the mark goes in front of it.
        # Comments and empty lines may stand between them.
        for ($up = $at - 1; $up -ge 0 -and $s.Column -and -not $starts.Contains($up + 1); $up--) {
            if (-not $code[$up].Trim()) { continue }
            if ($code[$up] -notmatch '^[ \t]+@\w+(\s*\(.*\))?\s*$' -or $code[$up].Length - $code[$up].TrimStart().Length -ne $s.Column) { break }
            $at = $up
        }
        $line = $lines[$at]
        $lines[$at] = $line.Substring(0, $s.Column) + $(if ($s.Column -and $line[$s.Column - 1] -eq ':') { ' ' }) + "$($script:GdCoverMark)[$($FirstMark + $i)] = 1; " + $line.Substring($s.Column).TrimStart()
    }
    return $lines -join "`n"
}

function Write-GdCobertura([object[]]$Files, [byte[]]$Marks, [string]$Path) {
    $all = 0; $hitAll = 0
    $classes = foreach ($file in $Files) {
        $rows = for ($i = 0; $i -lt $file.Statements.Count; $i++) {
            $hit = [int]($Marks[$file.First + $i] -ne 0); $all++; $hitAll += $hit
            "<line number=`"$($file.Statements[$i].Line)`" hits=`"$hit`" branch=`"false`" />"
        }
        # reportgenerator keeps only what stands before a slash of a class name, and would show one row for a whole folder.
        $name = [System.Security.SecurityElement]::Escape($file.Name.Replace('/', '.'))
        "<class name=`"$name`" filename=`"$([System.Security.SecurityElement]::Escape($file.Path))`" line-rate=`"0`" branch-rate=`"0`" complexity=`"0`"><methods /><lines>$($rows -join '')</lines></class>"
    }
    $rate = if ($all) { ($hitAll / $all).ToString('0.####', [cultureinfo]::InvariantCulture) } else { '0' }
    [System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($Path)) | Out-Null
    [System.IO.File]::WriteAllText($Path, "<?xml version=`"1.0`" encoding=`"utf-8`"?>`n<coverage line-rate=`"$rate`" branch-rate=`"0`" version=`"1.9`" timestamp=`"$([System.DateTimeOffset]::UtcNow.ToUnixTimeSeconds())`" lines-covered=`"$hitAll`" lines-valid=`"$all`"><sources /><packages><package name=`"GDScript`" line-rate=`"$rate`" branch-rate=`"0`" complexity=`"0`"><classes>$($classes -join "`n")</classes></package></packages></coverage>`n")
    return [pscustomobject]@{ Lines = $all; Hit = $hitAll }
}

# The errors of a log that say a script did not compile or could not be read, whatever folder the game is in.
function Get-GdLoadErrors([string]$Log) {
    if (-not (Test-Path -LiteralPath $Log)) { return }
    foreach ($line in [System.IO.File]::ReadAllLines($Log)) { if ($line -match 'Parse Error:|Compile Error:|Failed to load script|Attempt to open script') { $line.Trim() } }
}

# The GDScript files below a folder that are tests: by Test-PlantableFile, and those whose class comes from GutTest through one of the game's own.
function Get-GdGameFiles([string]$Root) {
    $files = @(foreach ($file in @(Find-ProjectFiles -Root $Root -Filter '*.gd' | Sort-Object FullName)) {
        $text = [System.IO.File]::ReadAllText($file.FullName)
        [pscustomobject]@{ File = $file; Relative = [System.IO.Path]::GetRelativePath($Root, $file.FullName) -replace '\\', '/'; Text = $text
            Class = [regex]::Match($text, '(?m)^(?:@\w+\s+)*class_name\s+(\w+)').Groups[1].Value
            From = [regex]::Match($text, '(?m)^(?:class_name\s+\w+\s+)?extends\s+(?:"(?:res://)?([^"]+)"|(\w+))').Groups[1, 2] | Where-Object Success | ForEach-Object Value }
    })
    $tests = [System.Collections.Generic.HashSet[string]]::new([string[]]@('GutTest', 'addons/gut/test.gd'))
    do { $before = $tests.Count
        foreach ($file in $files) { if ($file.From -and $tests.Contains($file.From)) { [void]$tests.Add($file.Relative); if ($file.Class) { [void]$tests.Add($file.Class) } } }
    } while ($tests.Count -gt $before)
    foreach ($file in $files) { if (-not $tests.Contains($file.Relative) -and (Test-PlantableFile $file.Relative $file.File.FullName)) { $file } }
}

# Runs the GUT tests once more on a marked copy and writes gut.cobertura.xml. Stops with a reason when the marked copy does not run
# as the game did: the verdict of the tests is always that of the unmarked run.
function Invoke-GutCoverage([string]$Project, [string]$ResultsDir, [string]$Filter, $Run) {
    $work = Join-Path ([System.IO.Path]::GetTempPath()) "hyperdot-cover-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
    $copy = Join-Path $work 'copy'
    try {
        foreach ($relative in @(Get-CopyFiles $Project @($Project) $false $ResultsDir)) { Copy-PlantFile $Project $copy $relative }
        $next = 0
        $files = @(foreach ($found in @(Get-GdGameFiles $copy)) {
            $file = $found.File; $relative = $found.Relative; $text = $found.Text
            $statements = @(Get-GdStatements $text)
            if ($statements.Count -eq 0) { continue }
            [System.IO.File]::WriteAllText($file.FullName, (Add-GdMarks $text $statements $next))
            [pscustomobject]@{ Name = $relative; Path = [System.IO.Path]::Join($Project, $relative); Statements = $statements; First = $next }
            $next += $statements.Count
        })
        if ($next -eq 0) { Write-CiLog 'GDScript coverage: no statement outside the tests'; return }
        [System.IO.File]::WriteAllText((Join-Path $copy 'hyperdot_cover.gd'), ([System.IO.File]::ReadAllText((Join-Path $PSScriptRoot '../tools/cover.gd')).Replace('n.resize(1)', "n.resize($next)")))
        $settings = Join-Path $copy 'project.godot'; $text = [System.IO.File]::ReadAllText($settings); $entry = 'HyperdotCover="*res://hyperdot_cover.gd"'
        $header = [regex]'(?m)^\[autoload\][ \t]*\r?$'
        [System.IO.File]::WriteAllText($settings, $(if ($header.IsMatch($text)) { $header.Replace($text, "[autoload]`n$entry", 1) } else { "$text`n[autoload]`n$entry`n" }))
        $marks = Join-Path $work 'marks.bin'; $log = Join-Path $ResultsDir 'gut-coverage.log'; $junit = Join-Path $work 'junit'
        New-Item -ItemType Directory -Force $junit | Out-Null
        $code = Invoke-Logged $env:GODOT_BIN (Get-GutArguments $copy $junit $Filter) $log -DoneLine '^Results saved to ' -Environment @{ HYPERDOT_COVER = $marks }
        $totals = New-TestTotals
        foreach ($file in @(Get-ChildItem -LiteralPath $junit -File -Filter '*.xml')) { Read-JUnit $file.FullName $totals }
        if (-not (Test-Path -LiteralPath $marks)) { Stop-GodotCi "GDScript coverage: the marked copy of the game ended without writing its marks (exit code $code, $log)" 'coverage-tool-failed' }
        # A script that does not load there and does here would only lower the number, without a word.
        $known = @(Get-GdLoadErrors (Join-Path $ResultsDir 'gut.log'))
        $new = @(Get-GdLoadErrors $log | Where-Object { $_ -notin $known })
        if ($new.Count) { Stop-GodotCi "GDScript coverage: a script does not load in the marked copy of the game: $($new[0]) ($log)" 'coverage-tool-failed' }
        # A script that does not load here either was counted as a failure of its own.
        $expected = $Run.Total - @(Get-GutLoadFailures (Join-Path $ResultsDir 'gut.log') $Project).Count
        $failing = @($totals.Failures | ForEach-Object Name | Where-Object { $_ -notin @($Run.Failures | ForEach-Object Name) })
        if ($failing.Count) { Write-CiLog "GDScript coverage: $($failing.Count) test(s) fail on the marked copy only, such as $($failing[0]); their lines may be missing ($log)" }
        if ($totals.Total -ne $expected) { Stop-GodotCi "GDScript coverage: $($totals.Total) test(s) ran on the marked copy of the game and $expected on the game itself ($log)" 'coverage-tool-failed' }
        [void](Write-GdCobertura $files ([System.IO.File]::ReadAllBytes($marks)) (Join-Path $ResultsDir 'coverage/gut.cobertura.xml'))
    } finally { if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue } }
}
