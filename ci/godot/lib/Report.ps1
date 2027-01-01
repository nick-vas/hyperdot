# Test results: JUnit/TRX parsing, job summaries, failure annotations and JUnit writing.

function New-TestTotals { [pscustomobject]@{ Total = 0; Passed = 0; Failed = 0; Skipped = 0; Failures = [System.Collections.Generic.List[object]]::new(); SkippedNames = [System.Collections.Generic.List[string]]::new(); Names = [System.Collections.Generic.HashSet[string]]::new() } }

# $Problems: how many things are wrong in this one failure (a table's bad rows); $Report: the file that lists them; $Cut: whether
# that list itself stops short. Log, Failed and Said: a GUT test's part of the log, its "[Failed]" lines and their whole text (Get-GutTestLogs).
function Add-Failure($Totals, [string]$Name, [string]$Message, [string]$Details, [int]$Problems = 1, [string]$Report = '', [bool]$Cut = $false) {
    $Totals.Failed++
    $Totals.Failures.Add([pscustomobject]@{ Name = $Name; Message = $Message; Details = $Details; Problems = $Problems; Report = $Report; Cut = $Cut; Log = @(); Failed = @(); Said = @() })
}

function Read-JUnit([string]$Path, $Totals) {
    [xml]$doc = Get-Content -LiteralPath $Path -Raw
    foreach ($case in $doc.SelectNodes('//testcase')) {
        $Totals.Total++
        $problem = $case.SelectSingleNode('failure|error')
        $name = (@($case.GetAttribute('classname'), $case.GetAttribute('name')) | Where-Object { $_ }) -join '.'
        [void]$Totals.Names.Add($name)
        if ($problem) {
            # The kit's own runners write the count (Write-JUnitCases); a test framework's failure is one, but see Get-GutTestLogs.
            $count = 0
            [void][int]::TryParse($problem.GetAttribute('problems'), [ref]$count)
            Add-Failure $Totals $name $problem.GetAttribute('message') $problem.InnerText ([math]::Max(1, $count)) $Path ($problem.GetAttribute('cut') -eq 'true')
        } elseif ($case.SelectSingleNode('skipped') -or $case.GetAttribute('status') -in 'pending', 'skipped') {
            $Totals.Skipped++
            $Totals.SkippedNames.Add($name)
        } else {
            $Totals.Passed++
        }
    }
}

function Read-Trx([string]$Path, $Totals, [bool]$Filtered = $false) {
    [xml]$doc = Get-Content -LiteralPath $Path -Raw
    $ns = [System.Xml.XmlNamespaceManager]::new($doc.NameTable)
    $ns.AddNamespace('t', 'http://microsoft.com/schemas/VisualStudio/TeamTest/2010')
    foreach ($top in $doc.SelectNodes('/t:TestRun/t:Results/t:UnitTestResult', $ns)) {
        # Data-driven tests (e.g. MSTest [DataRow]) nest one result per row under an aggregate parent.
        $inner = $top.SelectNodes('t:InnerResults/t:UnitTestResult', $ns)
        $results = if ($inner.Count -gt 0) { $inner } else { @($top) }
        foreach ($result in $results) {
            $Totals.Total++
            switch ($result.GetAttribute('outcome')) {
                'Passed' { $Totals.Passed++ }
                { $_ -in 'Failed', 'Error', 'Timeout', 'Aborted' } {
                    $message = $result.SelectSingleNode('t:Output/t:ErrorInfo/t:Message', $ns)
                    $stack = $result.SelectSingleNode('t:Output/t:ErrorInfo/t:StackTrace', $ns)
                    Add-Failure $Totals $result.GetAttribute('testName') ($message ? $message.InnerText : $_) ($stack ? $stack.InnerText : '') 1 $Path
                }
                default { $Totals.Skipped++; $Totals.SkippedNames.Add($result.GetAttribute('testName')) }
            }
        }
    }
    # gdUnit4Net rebuilds the project inside Godot before running; when that rebuild fails or times out it runs nothing
    # and still exits 0. Its log says how many tests it discovered: count the ones that never ran as one failure. With a
    # -Filter, tests it found but the filter left out never run either, so only a rebuild that names its failure counts.
    $out = $doc.SelectSingleNode('/t:TestRun/t:ResultSummary/t:Output/t:StdOut', $ns)
    # What the Godot that ran the tests printed stands only here, each line behind ":: " and without its indent (the editor's lines of
    # the rebuild are behind ".. "): put the indent back under an error, where Get-GodotErrorDetails looks for its file and line.
    if ($out) {
        # A C# frame has the file's full path: under the project's folder, which gdUnit4Net names, it is a res:// path.
        $folder = $out.InnerText -match '(?m)^Set current working directory to: (.+?)[\\/]?\r?$' ? [regex]::Escape($Matches[1]) : '\z.'
        $printed = @($out.InnerText -split '\r?\n' | Where-Object { $_ -match '^\s*:: ' } |
            ForEach-Object { $_ -replace '^\s*:: (?=at: |\[\d+\] |\S+ backtrace )', '   ' -replace '^\s*:: ', '' } |
            ForEach-Object { [regex]::Replace($_, "(?<=\()$folder[\\/]([^()]+:\d+\))", { param($m) 'res://' + $m.Groups[1].Value.Replace('\', '/') }) })
        $engine = @(Get-GodotErrorDetails $printed)
        # Godot's own C# bindings: no test caused them, and a rerun usually passes (see EngineInternalPattern).
        foreach ($d in $engine) { if ($d.Text -match $script:EngineInternalPattern) { Write-CiLog "WARN: an error of Godot's C# bindings during the tests, not counted: $($d.Text)" } }
        $engine = @($engine | Where-Object { $_.Text -notmatch $script:EngineInternalPattern })
        if ($engine.Count) {
            $text = @($engine | Select-Object -First 10 | ForEach-Object { if ($_.File -and -not $_.Text.Contains($_.File)) { "$($_.Text) at $($_.File):$($_.Line)" } else { $_.Text } }) -join "`n"
            Add-Failure $Totals 'gdUnit4 (engine errors)' $text '' $engine.Count $Path ($engine.Count -gt 10)
        }
    }
    if ($out -and $out.InnerText -match 'Discover tests done, \d+ TestSuites and total (\d+) Tests found') {
        $found = [int]$Matches[1]
        $ran = $doc.SelectNodes('/t:TestRun/t:Results/t:UnitTestResult', $ns).Count
        $reason = @($out.InnerText -split '\r?\n' | Where-Object { $_ -match 'compilation (TIMEOUT|failure)|did not complete within|fails with' } |
            ForEach-Object { $_.Trim(' ', [char]0x2551, [char]0x2554, [char]0x2557, [char]0x2550) } | Select-Object -First 2) -join ' '
        if ($ran -lt $found -and (-not $Filtered -or $reason)) {
            Add-Failure $Totals 'gdUnit4 (tests not run)' "gdUnit4 found $found tests but ran $ran$(if ($reason) { ": $reason" })" $out.InnerText 1 $Path
        }
    }
}

function Write-Annotation([string]$Runner, $Failure) {
    function Escape([string]$Text, [switch]$Property) {
        $Text = $Text -replace '%', '%25' -replace "`r", '%0D' -replace "`n", '%0A'
        if ($Property) { $Text = $Text -replace ':', '%3A' -replace ',', '%2C' }
        return $Text
    }
    $props = @("title=$(Escape "${Runner}: $($Failure.Name)" -Property)")
    $location = Get-FailureLocation "$($Failure.Details)`n$($Failure.Message)"
    if ($location) { $props += "file=$(Escape $location.File -Property)", "line=$($location.Line)" }
    $message = if ($Failure.Message.Trim()) { $Failure.Message.Trim() } else { 'failed' }
    Write-Console "::error $($props -join ',')::$(Escape $message)"
}

# The tests GUT ran that asserted nothing (#531), as Name and File: it calls them risky, still exits 0, and writes them in its JUnit
# file with the status "no asserts" (a pending one has "pending"). Read-JUnit counts them as passed.
function Get-GutUnassertedTests([string]$ResultsDir) {
    $path = Join-Path $ResultsDir 'gut.junit.xml'
    if (-not (Test-Path -LiteralPath $path)) { return }
    # A file that cannot be read is logged by Write-TestSummary.
    try { [xml]$doc = Get-Content -LiteralPath $path -Raw } catch { return }
    foreach ($case in $doc.SelectNodes('//testcase[@status="no asserts"]')) {
        # classname is the script's path, with .<class> after it for an inner class.
        [pscustomobject]@{ Name = $case.GetAttribute('name'); File = "res://$($case.GetAttribute('classname') -replace '(?<=\.gd)\..*$')" }
    }
}

# Summarises one runner's results and returns them; .Ok is true when a test passed and none failed. A run that reports no
# tests at all fails, so a misconfigured runner can't pass silently, and so does one whose tests were all skipped (#485) or
# asserted nothing (#531).
function Write-TestSummary([string]$Runner, [string]$ResultsDir, [int]$ExitCode, [bool]$Filtered = $false) {
    $totals = New-TestTotals
    # Matched below the results folder only: a parent folder named coverage must not hide every result.
    $base = (Get-Item -LiteralPath $ResultsDir -Force).FullName.TrimEnd('\', '/').Length
    $files = Get-ChildItem -LiteralPath $ResultsDir -Recurse -File |
        Where-Object { $_.FullName.Substring($base) -notmatch '[\\/]coverage[\\/]' }
    foreach ($file in $files) {
        try {
            if ($file.Name.EndsWith('.junit.xml')) { Read-JUnit $file.FullName $totals }
            elseif ($file.Extension -eq '.trx') { Read-Trx $file.FullName $totals $Filtered }
        } catch {
            Write-CiLog "Could not parse $($file.FullName): $_"
        }
    }
    $unasserted = @(if ($Runner -eq 'gut') { Get-GutUnassertedTests $ResultsDir }).Count
    $ok = $ExitCode -eq 0 -and $totals.Failed -eq 0 -and $totals.Passed -gt $unasserted
    Write-CiLog "${Runner}: $($totals.Passed) passed, $($totals.Failed) failed, $($totals.Skipped) skipped$(if ($unasserted) { "; $unasserted of the passed asserted nothing" })"
    if ($totals.Total -eq 0) { Write-CiLog "$Runner reported no test results (exit code $ExitCode)" }
    elseif ($ExitCode -ne 0) { Write-CiLog "$Runner exited with code $ExitCode" }

    if ($env:GITHUB_ACTIONS) {
        $totals.Failures | Select-Object -First 20 | ForEach-Object { Write-Annotation $Runner $_ }
    }
    if ($env:GITHUB_STEP_SUMMARY) {
        $icon = [char]::ConvertFromUtf32($(if ($ok) { 0x2705 } else { 0x274C }))   # check mark / cross
        $out = [System.Collections.Generic.List[string]]::new()
        $out.AddRange([string[]]@("### $icon Godot tests: ``$Runner``", '',
            '| Total | Passed | Failed | Skipped |', '|---:|---:|---:|---:|',
            "| $($totals.Total) | $($totals.Passed) | $($totals.Failed) | $($totals.Skipped) |", ''))
        if ($totals.Total -eq 0) { $out.Add("No test results were reported (exit code $ExitCode); see the job log."); $out.Add('') }
        foreach ($failure in $totals.Failures | Select-Object -First 50) {
            $detail = if ($failure.Details.Contains($failure.Message.Trim())) { $failure.Details } else { "$($failure.Message)`n$($failure.Details)" }
            $detail = $detail.Trim()
            if ($detail.Length -gt 3000) { $detail = $detail.Substring(0, 3000) }
            $out.AddRange([string[]]@("<details><summary><code>$([System.Net.WebUtility]::HtmlEncode($failure.Name))</code></summary>", '',
                '```', $detail, '```', '</details>', ''))
        }
        Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Value $out -Encoding utf8
    }
    $logLines = @(Get-ChildItem -LiteralPath $ResultsDir -File -Filter '*.log' | ForEach-Object { Get-Content -LiteralPath $_.FullName })
    # Why a runner with no failing test still fails: it found no test, or exited non-zero without recording a failure.
    $reason = if ($totals.Total -eq 0) {
        $locked = if ($Runner -in 'dotnet', 'gdunit4') { Get-LockedFileProblem $logLines }
        "reported no test results (exit code $ExitCode)" + $(if ($locked) { "; $locked" } elseif ($Runner -in 'dotnet', 'gdunit4') { '; gdUnit4Net finds no test in a static class' })
    } elseif ($totals.Passed -eq 0 -and $totals.Failed -eq 0) {
        "every test was skipped ($($totals.Skipped)), so nothing was tested$(if ($ExitCode -ne 0) { " (exit code $ExitCode)" })"
    } elseif ($totals.Passed -eq $unasserted -and $totals.Failed -eq 0) {
        "no test asserted anything ($unasserted without an assert$(if ($totals.Skipped) { ", $($totals.Skipped) skipped" })), so nothing was tested$(if ($ExitCode -ne 0) { " (exit code $ExitCode)" })"
    } elseif ($ExitCode -ne 0 -and $totals.Failed -eq 0) { "exited with code $ExitCode and recorded no failing test" } else { $null }
    $gutLogs = if ($Runner -eq 'gut') { Get-GutTestLogs $totals.Names $logLines } else { @{} }
    return [pscustomobject]@{
        Reason = $reason
        Runner = $Runner; Ok = $ok; Total = $totals.Total; Passed = $totals.Passed
        Failed = $totals.Failed; Skipped = $totals.Skipped; ExitCode = $ExitCode
        Failures = @(foreach ($failure in @($totals.Failures | Select-Object -First 10)) {
            if ($gutLogs.ContainsKey($failure.Name)) {
                $test = $gutLogs[$failure.Name]
                $failure.Log = $test.Lines.ToArray(); $failure.Failed = $test.Failed.ToArray(); $failure.Said = $test.Said.ToArray()
                $failure.Problems = [math]::Max(1, $failure.Failed.Count); $failure.Report = Join-Path $ResultsDir 'gut.log'
            }
            Resolve-FailureDetail $failure $logLines
        })
        # Every failing test's name, for comparing with the previous run (Get-FailureIds); Failures keeps the first 10 only.
        FailedNames = @($totals.Failures | ForEach-Object Name)
        SkippedNames = @($totals.SkippedNames | Where-Object { $_ })
        Unasserted = $unasserted
    }
}

# Lines of a failure text that say something: no framework banners, no "at line -1", no numbering.
function Get-MeaningfulLines([string]$Text) {
    @($Text -split "`r?`n" | ForEach-Object { ($_ -replace "`e\[[0-9;]*m", '').Trim() } |
        Where-Object { $_ -notmatch '^\[\d+\] \S+ \((res://|/|[A-Za-z]:)' } |
        ForEach-Object { $_ -replace '^\[\d+\]\s*<engine-\d+>', '' -replace '^\[Failed\]:\s*', '' -replace '^(SCRIPT ERROR|USER ERROR|ERROR):\s*', '' } |
        Where-Object { $_ -and $_ -notmatch '^(Unexpected Errors:|at line -?\d+$|at: |GDScript backtrace|Test failed$|fail(ed)?$)' })
}

# GUT's report has only the first failed assertion of a test; its log has a "[Failed]" line for each, below the script's own line
# (res://test/x.gd, with .Inner for an inner class) and "* <test>". Returns, by the test's name in the report, the lines the log has for it,
# the "[Failed]" ones, and all that those say (a text of several lines goes on until "at line"). A game prints into the same log, so only
# the names the report has ($Names) start a script or a test, and a script starts after the last one's "N/M passed." or an empty line.
function Get-GutTestLogs([System.Collections.Generic.HashSet[string]]$Names, [string[]]$LogLines) {
    $scripts = [System.Collections.Generic.HashSet[string]]::new()
    foreach ($name in $Names) { if ($name.LastIndexOf('.') -gt 0) { [void]$scripts.Add($name.Substring(0, $name.LastIndexOf('.'))) } }
    $tests = @{}; $in = ''; $test = $null; $before = ''; $saying = $false
    foreach ($line in $LogLines) {
        $text = ($line -replace "`e\[[0-9;]*m", '').TrimEnd()
        $previous = $before; $before = $text
        if ($text.StartsWith('res://') -and $scripts.Contains($text.Substring(6)) -and ($null -eq $test -or (-not $previous -and $text.Substring(6) -cne $in))) {
            $in = $text.Substring(6); $test = $null; $saying = $false; continue
        }
        if ($text -match '^\* (?<test>\w+)(<parameterized>)?$' -and $Names.Contains("$in.$($Matches.test)")) {
            $test = "$in.$($Matches.test)"; $saying = $false
            if (-not $tests.ContainsKey($test)) { $tests[$test] = @{ Lines = [System.Collections.Generic.List[string]]::new(); Failed = [System.Collections.Generic.List[string]]::new(); Said = [System.Collections.Generic.List[string]]::new() } }
            continue
        }
        if ($text -match '^\d+/\d+ passed\.$') { $test = $null }
        if ($null -eq $test) { continue }
        $tests[$test].Lines.Add($text)
        if ($text -match '^\s*\[Failed\]') { $tests[$test].Failed.Add($text); $saying = $true }
        elseif ($text -match '^\s+at line -?\d+$') { $saying = $false }
        if ($saying) { $tests[$test].Said.Add($text) }
    }
    return $tests
}

# Turns a parsed failure into what an agent needs without opening a log: a specific message, the file and line in the
# project, and a few lines of detail. Frameworks often report only "failed" (GUT on a script error, for example), so when
# the report is vague the runner's own log is searched for the test's block and its first project frame.
function Resolve-FailureDetail($Failure, [string[]]$LogLines) {
    $text = "$($Failure.Details)`n$($Failure.Message)"
    $message = $Failure.Message.Trim()
    $at = Get-FailureLocation $text
    $block = @($Failure.Log)
    if (-not $at -and $block) { $at = Get-FailureLocation ($block -join "`n") }
    # validate names the file it checked, and its errors are already in the text: a location in the log around it is another file's.
    $isFile = $Failure.Name -match '^validate\.res://(?<f>.+)$'
    # Its own path may hold spaces, where the search above stops.
    if ($isFile -and -not $at) { $named = $Matches.f; if ($text -match "$([regex]::Escape("res://$named")):(?<l>[1-9]\d*)") { $at = [pscustomobject]@{ File = $named; Line = [int]$Matches.l } } }
    if (-not $isFile -and -not $block -and (-not $at -or $message -match '^(|fail|failed|error|test failed)$') -and $LogLines.Count -gt 0) {
        $short = ($Failure.Name -split '[.:/]')[-1]
        for ($i = 0; $i -lt $LogLines.Count; $i++) {
            if ($short -and $LogLines[$i] -match "(^|\W)$([regex]::Escape($short))(\W|$)") {
                for ($j = $i + 1; $j -lt [math]::Min($LogLines.Count, $i + 40); $j++) {
                    if ($LogLines[$j] -match '^\* ' -or $LogLines[$j] -match '^\S.*\[Test\] > Test (passed|failed)') { break }
                    $block += $LogLines[$j]
                }
                if (@($block | Where-Object { $_ -match 'ERROR|Expected|expected|res://' }).Count -gt 0) { break }
                $block = @()
            }
        }
        if (-not $at -and $block) { $at = Get-FailureLocation ($block -join "`n") }
    }
    # What the failure says, which $truncated is about; the log around it is a help on top.
    $own = @(Get-MeaningfulLines $text) + @(Get-MeaningfulLines ($Failure.Said -join "`n"))
    $lines = $own + @(Get-MeaningfulLines ($block -join "`n"))
    if ($message -match '^(|fail|failed|error|test failed)$' -or $message -eq $Failure.Name) {
        $specific = @($lines | Select-Object -First 1)
        if ($specific) { $message = $specific[0] }
    }
    if (-not $message) { $message = 'failed' }
    $all = @($lines | Select-Object -Unique)
    $detail = (@($all | Select-Object -First 6) -join "`n")
    if ($detail.Length -gt 600) { $detail = $detail.Substring(0, 600) }
    $file = if ($at) { $at.File } elseif ($Failure.Name -match '^validate\.res://(?<f>.+)$') { $Matches.f } elseif ($Failure.Name -match 'res://(?<f>\S+?\.(?:gdshader|gd|cs|tscn|tres|json))') { $Matches.f }
        elseif ($Failure.Name -match '^(?<f>.+?\.(?:gd|cs))[.:]') { $Matches.f } else { $null }
    $line = if ($at) { $at.Line } elseif ($file -and $text -match 'at line (?<l>[1-9]\d*)') { [int]$Matches.l } else { $null }   # GUT: "at line 7"
    # "Expecting be equal:" says nothing without the line after it.
    $parts = @(Get-MeaningfulLines $message)
    $message = if ($parts.Count -gt 1 -and $parts[0].EndsWith(':')) { "$($parts[0]) $($parts[1])" } elseif ($parts) { $parts[0] } else { $message }
    # Something is left out when a line is in neither text, when the runner itself stopped listing (data and l10n, after 50), or when
    # assertions that failed with one and the same text are shown as one.
    $shown = $detail -split "`n"
    $truncated = @($own | Where-Object { $_ -cnotin $shown -and $_ -cne $message }).Count -gt 0 -or $Failure.Cut -or
        @($Failure.Failed | Select-Object -Unique).Count -lt @($Failure.Failed).Count
    return [pscustomobject]@{ Name = $Failure.Name; Message = $message; File = $file; Line = $line; Details = $detail
        Problems = $Failure.Problems; Truncated = $truncated; Report = $(if ($truncated -and $Failure.Report) { $Failure.Report } else { $null }) }
}

# Text for an XML 1.0 document: drops the characters XML cannot hold (NUL, BEL, ESC and other controls, lone surrogates,
# U+FFFE and U+FFFF), which would make Read-JUnit throw and lose the real error text. Keeps tab, LF, CR and surrogate pairs.
function Remove-XmlInvalidChar([string]$Text) {
    if (-not $Text) { return '' }
    return [regex]::Replace($Text, '([\uD800-\uDBFF][\uDC00-\uDFFF])|[^\x09\x0A\x0D\x20-퟿-�]', '$1')
}

# JUnit for runners without their own report. Each case: @{ Name = ...; Failure = '' or the reason }, and optionally
# Skipped = the reason a case could not run, ClassName (default: the suite), Time (seconds) and Problems = how many things the
# failure is about, when that is not its number of different lines (several on one line), with Cut = $true when it lists only some of them.
function Write-JUnitCases([string]$Path, [string]$Suite, [object[]]$Cases) {
    $e = { param($t) [System.Security.SecurityElement]::Escape((Remove-XmlInvalidChar ([string]$t))) }
    $failed = @($Cases | Where-Object { $_.Failure }).Count
    $xml = [System.Collections.Generic.List[string]]::new()
    $xml.Add('<?xml version="1.0" encoding="UTF-8"?>')
    $xml.Add("<testsuites><testsuite name=""$(& $e $Suite)"" tests=""$($Cases.Count)"" failures=""$failed"">")
    foreach ($case in $Cases) {
        $dict = $case -is [System.Collections.IDictionary]
        $class = if ($dict -and $case['ClassName']) { $case['ClassName'] } else { $Suite }
        $time = if ($dict -and $null -ne $case['Time']) { ' time="{0}"' -f ([double]$case['Time']).ToString('0.###', [cultureinfo]::InvariantCulture) } else { '' }
        $xml.Add("  <testcase classname=""$(& $e $class)"" name=""$(& $e $case.Name)""$time>")
        if ($case.Failure) {
            $problems = if ($dict -and $case['Problems']) { $case['Problems'] } else { [math]::Max(1, @(Get-MeaningfulLines $case.Failure | Select-Object -Unique).Count) }
            $xml.Add("    <failure message=""$(& $e ($case.Failure -split "`n")[0])"" problems=""$problems""$(if ($dict -and $case['Cut']) { ' cut="true"' })>$(& $e $case.Failure)</failure>")
        } elseif ($case -is [System.Collections.IDictionary] -and $case['Skipped']) {
            $xml.Add("    <skipped message=""$(& $e $case['Skipped'])"" />")
        }
        $xml.Add('  </testcase>')
    }
    $xml.Add('</testsuite></testsuites>')
    Set-Content -LiteralPath $Path -Value $xml -Encoding utf8
}

# A case that lists its problems, one per line, the first 50 of them; no items, no failure. Cut also when two read the same (rows with one
# id): they count as two, and the details show one line.
function New-ListCase([string]$Name, [object[]]$Items) {
    $list = @($Items | Where-Object { $_ })
    return @{ Name = $Name; Failure = @($list | Select-Object -First 50) -join "`n"; Problems = $list.Count; Cut = $list.Count -gt 50 -or @($list | Select-Object -Unique).Count -lt $list.Count }
}

function Write-SingleCaseJUnit([string]$Path, [string]$Name, [bool]$Passed, [string]$Message) {
    Write-JUnitCases $Path $Name @(@{ Name = $Name; Failure = $(if ($Passed) { '' } else { $Message }) })
}

# Every runner's results as JUnit in one folder, <results>/junit/<runner>-<file>.junit.xml, for CI systems that read
# JUnit only: the runners' own JUnit copied, and dotnet's and gdUnit4's TRX converted.
# Failed attempts kept for -Retry (<runner>.attemptN) and coverage folders are left out. Returns the folder, or $null.
function Export-JUnitReports([string]$ResultsDir, [string[]]$Runners) {
    $target = Join-Path $ResultsDir 'junit'
    $written = 0
    foreach ($runner in $Runners) {
        $dir = Join-Path $ResultsDir $runner
        if (-not (Test-Path -LiteralPath $dir -PathType Container)) { continue }
        $base = (Get-Item -LiteralPath $dir -Force).FullName.TrimEnd('\', '/').Length
        foreach ($file in @(Get-ChildItem -LiteralPath $dir -Recurse -File | Where-Object { $_.FullName.Substring($base) -notmatch '[\\/](coverage|In)[\\/]' })) {
            $stem = [System.IO.Path]::GetFileNameWithoutExtension($file.Name) -replace '\.junit$', ''
            $name = ConvertTo-SafeName $(if ($stem.StartsWith($runner)) { $stem } else { "$runner-$stem" })
            if ($file.Name.EndsWith('.junit.xml')) {
                New-Item -ItemType Directory -Force $target | Out-Null
                Copy-Item -LiteralPath $file.FullName -Destination (Join-Path $target "$name.junit.xml") -Force
                $written++
            } elseif ($file.Extension -eq '.trx') {
                New-Item -ItemType Directory -Force $target | Out-Null
                try { ConvertFrom-TrxToJUnit $file.FullName (Join-Path $target "$name.junit.xml") $runner; $written++ }
                catch { Write-CiLog "Could not convert $($file.FullName) to JUnit: $_" }
            }
        }
    }
    return $(if ($written) { $target } else { $null })
}

# A TRX file (dotnet test, gdUnit4Net) as JUnit: one case per result (rows of data-driven tests each), with the test's
# class, its time, and the failure's message and stack trace.
function ConvertFrom-TrxToJUnit([string]$TrxPath, [string]$JUnitPath, [string]$Suite) {
    [xml]$doc = Get-Content -LiteralPath $TrxPath -Raw
    $ns = [System.Xml.XmlNamespaceManager]::new($doc.NameTable)
    $ns.AddNamespace('t', 'http://microsoft.com/schemas/VisualStudio/TeamTest/2010')
    $classes = @{}
    foreach ($test in $doc.SelectNodes('/t:TestRun/t:TestDefinitions/t:UnitTest', $ns)) {
        $method = $test.SelectSingleNode('t:TestMethod', $ns)
        if ($method) { $classes[$test.GetAttribute('id')] = $method.GetAttribute('className') }
    }
    $cases = @(foreach ($top in $doc.SelectNodes('/t:TestRun/t:Results/t:UnitTestResult', $ns)) {
        $inner = $top.SelectNodes('t:InnerResults/t:UnitTestResult', $ns)
        foreach ($result in $(if ($inner.Count -gt 0) { $inner } else { @($top) })) {
            $id = $result.GetAttribute('testId'); if (-not $id) { $id = $top.GetAttribute('testId') }
            $duration = [timespan]::Zero
            $time = if ([timespan]::TryParse($result.GetAttribute('duration'), [cultureinfo]::InvariantCulture, [ref]$duration)) { $duration.TotalSeconds } else { $null }
            $case = [ordered]@{ Name = $result.GetAttribute('testName'); Failure = ''; ClassName = $(if ($classes.ContainsKey($id)) { $classes[$id] } else { $Suite }); Time = $time }
            $outcome = $result.GetAttribute('outcome')
            if ($outcome -in 'Failed', 'Error', 'Timeout', 'Aborted') {
                $message = $result.SelectSingleNode('t:Output/t:ErrorInfo/t:Message', $ns)
                $stack = $result.SelectSingleNode('t:Output/t:ErrorInfo/t:StackTrace', $ns)
                $case.Failure = (@($(if ($message) { $message.InnerText.Trim() } else { $outcome }), $(if ($stack) { $stack.InnerText.Trim() })) | Where-Object { $_ }) -join "`n"
                $case['Problems'] = 1
            } elseif ($outcome -ne 'Passed') { $case['Skipped'] = $outcome }
            $case
        }
    })
    Write-JUnitCases $JUnitPath $Suite $cases
}

# Chickensoft GoDotTest prints results to the console only; turn its log into JUnit.
function ConvertFrom-GoDotTestLog([string]$LogFile, [string]$JUnitFile) {
    $lines = @(Get-Content -LiteralPath $LogFile | ForEach-Object { $_ -replace "`e\[[0-9;]*m", '' })
    $cases = [ordered]@{}; $errors = @{}
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match '>\s*(OK|!!)\s*>>\s*(?<suite>[\w.`+]+)::(?<test>\w+) \[Test\] > Test (?<outcome>passed|failed)') {
            $cases["$($Matches.suite)::$($Matches.test)"] = $Matches.outcome
        } elseif ($lines[$i] -match '>\s*!!\s*>>\s*(?<suite>[\w.`+]+)::(?<test>\w+) \[Test\] > Error occurred: (?<msg>.*)') {
            $key = "$($Matches.suite)::$($Matches.test)"
            $detail = [System.Collections.Generic.List[string]]::new(); $detail.Add($Matches.msg)
            # The message, then the exception dump with the stack trace, up to the next GoTest status line.
            for ($j = $i + 1; $j -lt [math]::Min($lines.Count, $i + 60); $j++) {
                if ($lines[$j].StartsWith('Info (GoTest)')) { break }
                $detail.Add($lines[$j])
            }
            $errors[$key] = $detail -join "`n"
        }
    }
    $e = { param($t) [System.Security.SecurityElement]::Escape((Remove-XmlInvalidChar ([string]$t))) }
    $xml = [System.Collections.Generic.List[string]]::new()
    $xml.Add('<?xml version="1.0" encoding="UTF-8"?>'); $xml.Add('<testsuites>')
    foreach ($group in $cases.Keys | Group-Object { ($_ -split '::')[0] }) {
        $failed = @($group.Group | Where-Object { $cases[$_] -eq 'failed' }).Count
        $xml.Add("  <testsuite name=""$(& $e $group.Name)"" tests=""$($group.Count)"" failures=""$failed"">")
        foreach ($key in $group.Group) {
            $test = ($key -split '::')[1]
            $xml.Add("    <testcase classname=""$(& $e $group.Name)"" name=""$(& $e $test)"">")
            if ($cases[$key] -eq 'failed') {
                $detail = if ($errors.ContainsKey($key)) { $errors[$key] } else { 'Test failed' }
                $xml.Add("      <failure message=""$(& $e ($detail.Split("`n")[0]))"">$(& $e $detail)</failure>")
            }
            $xml.Add('    </testcase>')
        }
        $xml.Add('  </testsuite>')
    }
    $xml.Add('</testsuites>')
    Set-Content -LiteralPath $JUnitFile -Value $xml -Encoding utf8
}

# One coverage report across runners: <results>/coverage/index.html (+ the job summary on GitHub).
function Merge-Coverage([string]$ResultsDir) {
    $base = (Get-Item -LiteralPath $ResultsDir -Force).FullName.TrimEnd('\', '/').Length
    $reports = @(Get-ChildItem -LiteralPath $ResultsDir -Recurse -File -Filter '*.cobertura.xml' |
        Where-Object { $_.FullName.Substring($base) -notmatch '[\\/]In[\\/]|\.attempt\d+[\\/]' })   # <runner>.attempt1/: a failed attempt kept for -Retry
    if ($reports.Count -eq 0) { Write-CiLog 'No coverage data was produced'; return $null }
    $target = Join-Path $ResultsDir 'coverage'
    $tool = Get-DotnetTool 'dotnet-reportgenerator-globaltool' 'reportgenerator'
    $code = Invoke-Logged $tool @("-reports:$(($reports.FullName) -join ';')", "-targetdir:$target",
        '-reporttypes:Html;MarkdownSummaryGithub;TextSummary', '-title:Coverage', '-verbosity:Warning') -Environment (Get-DotnetToolEnvironment)
    if ($code -ne 0) { Stop-GodotCi "reportgenerator exited with $code (its output is in the log; the tool is $tool)" 'coverage-tool-failed' }
    $line = Get-Content -LiteralPath (Join-Path $target 'Summary.txt') | Where-Object { $_ -match 'Line coverage' } | Select-Object -First 1
    $percent = if ($line -match '([\d.]+)%') { [double]::Parse($Matches[1], [cultureinfo]::InvariantCulture) } else { $null }
    if ($null -eq $percent) { Write-CiLog 'Coverage: no coverable lines were found'; return $null }
    Write-CiLog "Coverage: $($line.Trim()) -> $(Join-Path $target 'index.html')"
    if ($env:GITHUB_STEP_SUMMARY) {
        Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Encoding utf8 -Value (
            @('<details><summary>Coverage</summary>', '') + (Get-Content -LiteralPath (Join-Path $target 'SummaryGithub.md')) + @('</details>', ''))
    }
    return $percent
}

# summary.json (machine-readable, used for coverage baselines) and summary.md (used for PR comments).
# $CoverageError: why the coverage report could not be made; such a run is not a pass, whatever its tests did.
function Write-RunSummary([string]$ResultsDir, $Info, [object[]]$Results, $Coverage, [double]$MinCoverage, [string]$CoverageError) {
    $ok = @($Results | Where-Object { -not $_.Ok }).Count -eq 0
    $coverageOk = -not $CoverageError -and ($MinCoverage -le 0 -or ($null -ne $Coverage -and $Coverage -ge $MinCoverage))
    # Flaky (passed on a retry) and quarantined failures: present on results from Invoke-TestRunnerWithRetry.
    $listOf = { param($Run, [string]$Key) @(if ($Run.PSObject.Properties[$Key]) { $Run.$Key | Where-Object { $_ } }) }
    $summary = [ordered]@{
        name = $Info.Name; godotVersion = $Info.GodotVersion; ok = ($ok -and $coverageOk)
        runners = @($Results | ForEach-Object {
            [ordered]@{ runner = $_.Runner; ok = $_.Ok; total = $_.Total; passed = $_.Passed; failed = $_.Failed
                skipped = $_.Skipped; failures = @($_.Failures); flaky = @(& $listOf $_ 'Flaky'); quarantined = @(& $listOf $_ 'Quarantined') } })
        coverage = $Coverage; minCoverage = $MinCoverage
    }
    if ($CoverageError) { $summary.coverageError = $CoverageError }
    $summary | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $ResultsDir 'summary.json') -Encoding utf8

    $mark = { param($good) if ($good) { 'pass' } else { 'FAIL' } }
    $md = [System.Collections.Generic.List[string]]::new()
    $md.Add("| Runner | Result | Passed | Failed | Skipped |"); $md.Add('|---|---|---:|---:|---:|')
    foreach ($r in $Results) {
        $notes = @($(if (@(& $listOf $r 'Flaky').Count) { "$(@(& $listOf $r 'Flaky').Count) flaky" }), $(if (@(& $listOf $r 'Quarantined').Count) { "$(@(& $listOf $r 'Quarantined').Count) quarantined" }) | Where-Object { $_ })
        $md.Add("| $($r.Runner) | $(& $mark $r.Ok)$(if ($notes) { " ($($notes -join ', '))" }) | $($r.Passed) | $($r.Failed) | $($r.Skipped) |")
    }
    if ($null -ne $Coverage) {
        $line = "**Line coverage: $Coverage%**"
        if ($MinCoverage -gt 0) { $line += " (minimum $MinCoverage%: $(& $mark $coverageOk))" }
        $md.Add(''); $md.Add($line)
    }
    if ($CoverageError) { $md.Add(''); $md.Add("**Coverage: FAIL**, the report could not be made: $CoverageError") }
    $failures = @($Results | ForEach-Object { $runner = $_.Runner; $_.Failures | ForEach-Object { "- ``$runner`` **$($_.Name)**: $($_.Message)$(if ($_.Problems -gt 1) { " ($($_.Problems) problems)" })" } })
    if ($failures) { $md.Add(''); $md.Add('**Failures**'); $failures | Select-Object -First 15 | ForEach-Object { $md.Add($_) } }
    # A pass on a retry and an excused failure are never silent: both are listed under the table.
    $flaky = @($Results | ForEach-Object { $runner = $_.Runner; & $listOf $_ 'Flaky' | ForEach-Object { "- ``$runner`` **$($_.Name)** failed on attempt $($_.FailedAttempt), then passed: $($_.Message)" } })
    if ($flaky) { $md.Add(''); $md.Add("**Passed only on a retry (flaky)** ($($flaky.Count))"); $flaky | Select-Object -First 15 | ForEach-Object { $md.Add($_) } }
    $quarantined = @($Results | ForEach-Object { $runner = $_.Runner; & $listOf $_ 'Quarantined' | ForEach-Object {
        "- ``$runner`` **$($_.Name)** failed but is quarantined until $($_.Until) (owner $($_.Owner)$(if ($_.Reason) { ": $($_.Reason)" })): $($_.Message)" } })
    if ($quarantined) { $md.Add(''); $md.Add("**Quarantined, failing** ($($quarantined.Count))"); $quarantined | Select-Object -First 15 | ForEach-Object { $md.Add($_) } }
    # Warnings fail nothing, so this list is the only place a pull request shows them.
    $warnings = @($Results | Where-Object { $_.PSObject.Properties['Warnings'] } | ForEach-Object { $_.Warnings } | Where-Object { $_ })
    if ($warnings) {
        $md.Add(''); $md.Add("**Warnings** ($($warnings.Count))")
        $warnings | Select-Object -First 10 | ForEach-Object { $md.Add("- ``$($_.rule)`` $($_.file)$(if ($_.line) { ":$($_.line)" })$(if ($_.rule -in 'engine-internal-error', 'late-exit', 'rebuild-crash', 'flow-without-check', 'test-without-assert') { ": $($_.message)" })") }
        if ($warnings.Count -gt 10) { $md.Add("- and $($warnings.Count - 10) more in the run's JSON") }
    }
    Set-Content -LiteralPath (Join-Path $ResultsDir 'summary.md') -Value $md -Encoding utf8
}

# What changed since the previous run: failures this run added, kept and fixed. Media Molecule's test report put that in
# its subject line ("assert +1"), so whoever just broke something sees it at once, apart from failures already there.
# A failure's id is "<runner>|<test name>"; the message is left out because it can hold numbers that change between runs
# (the talk stripped line numbers from call stacks for the same reason). Only a run with the same scope (runners and
# -Filter) is compared, so a filtered run never reports every test it did not run as fixed.
$script:FailureIdCap = 200

# -Content marks a `-Runners content` run (every detected runner but the game's tests); only such a line carries `content`.
# $Detected is every runner detection selects (not known for a -Filter run): with all of them the scope is `full`, which the
# Stop hook and status ask for (Test-FullRun); without, `missing` names what an explicit -Runners left out.
function Get-TestScope([string[]]$Runners, [string]$Filter, [switch]$Content, [string[]]$Detected = @()) {
    $scope = [ordered]@{ runners = @($Runners | Where-Object { $_ } | Sort-Object -Unique); filter = $(if ($Filter) { $Filter } else { '' }) }
    if ($Content) { $scope.content = $true }
    elseif (-not $Filter -and $Detected.Count -gt 0) {
        $missing = @($Detected | Where-Object { $_ -notin $Runners })
        if ($missing.Count -eq 0) { $scope.full = $true } else { $scope.missing = $missing }
    }
    return $scope
}

function Test-SameScope($Recorded, $Scope) {
    if (-not $Recorded -or -not $Recorded.PSObject.Properties['runners'] -or -not $Recorded.PSObject.Properties['filter']) { return $false }
    $recordedFilter = if ($Recorded.filter) { [string]$Recorded.filter } else { '' }
    return (@($Recorded.runners | Sort-Object -Unique) -join ',') -ceq (@($Scope.runners) -join ',') -and $recordedFilter -ceq $Scope.filter
}

# The skipped tests of a run as ids, sorted and cut like Get-FailureIds's.
function Get-SkippedIds([object[]]$Runs, [int]$Cap = $script:FailureIdCap) {
    $ids = [string[]]@(foreach ($run in $Runs) { foreach ($name in $run.SkippedNames) { "$($run.Runner)|$name" } })
    [Array]::Sort($ids, [StringComparer]::Ordinal)
    return [pscustomobject]@{ Ids = @($ids | Select-Object -First $Cap -Unique); Count = $ids.Count }
}

# The failing tests of a run as ids in ordinal order, cut at $script:FailureIdCap so a history line stays small however much
# broke. A runner that failed without naming a test (it crashed, timed out or reported no tests) counts as "<runner>|(runner)".
function Get-FailureIds([object[]]$Runs, [int]$Cap = $script:FailureIdCap) {
    $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($run in $Runs) {
        $names = @(if ($run.PSObject.Properties['FailedNames']) { $run.FailedNames } else { $run.Failures | ForEach-Object Name })
        foreach ($name in $names | Where-Object { $_ }) { [void]$set.Add("$($run.Runner)|$name") }
        if (-not $run.Ok -and $names.Count -eq 0) { [void]$set.Add("$($run.Runner)|(runner)") }
    }
    $ids = [string[]]@($set)
    [Array]::Sort($ids, [StringComparer]::Ordinal)
    return [pscustomobject]@{ Ids = @($ids | Select-Object -First $Cap); Truncated = $ids.Count -gt $Cap }
}

# Every readable line of the project's run history, oldest first. A damaged line is skipped; a missing or unreadable file
# gives none, which only means there is nothing to compare with.
function Read-RunHistory([string]$ProjectDir, [ref]$SkippedLines) {
    $file = Join-Path $ProjectDir '.godot/hyperdot-history.jsonl'
    $skipped = 0
    try {
        if (-not (Test-Path -LiteralPath $file)) { return @() }
        # A try per line is about four times faster than Test-Json on a long history.
        $entries = @(foreach ($line in Get-Content -LiteralPath $file) {
            if (-not $line.Trim()) { continue }
            try { ConvertFrom-Json -InputObject $line } catch { $skipped++; Write-RunLog "[hyperdot] Skipped a damaged line in ${file}" }
        })
        if ($SkippedLines) { $SkippedLines.Value = $skipped }
        return $entries
    } catch {
        Write-RunLog "[hyperdot] Could not read ${file}: $_"
        return @()
    }
}

# How many test runs in a row, this one included, a failure id was in: 1 when it is new, 2 when the last run of the same
# scope had it too, and so on. $Scoped are the earlier test runs of this scope, newest first. A run that did not list it
# ends the streak, and so does a run whose list was cut before the id (whether it failed there is unknown, so the count
# stops at what is known).
function Get-FailureStreak([string]$Id, [object[]]$Scoped) {
    $streak = 1
    foreach ($entry in $Scoped) {
        $listed = [string[]]@($entry.failures | Where-Object { $_ } | ForEach-Object { [string]$_ })
        if ($listed -ccontains $Id) { $streak++; continue }
        return $streak
    }
    return $streak
}

# Compares this run's failure ids with the newest earlier test run of the same scope in $History. Without one,
# comparedWith and the three lists are null: nothing claims to be new without a baseline. When either side was cut at
# the cap, an id past the other side's cut is in neither list, because whether it failed there is unknown. $Excused are ids
# that failed this run but do not count (flaky: passed on a retry; quarantined): they are not "fixed". $Skipped are the ids
# skipped now: not "fixed" either, and newlySkipped when the earlier run did not skip them (null when it did not record its
# skips, or either list was cut).
function Get-FailureDelta([string[]]$Ids, [bool]$Truncated, $Scope, [object[]]$History, [string[]]$Excused = @(), [string[]]$Skipped = @()) {
    # The earlier test runs of this scope, newest first (the scan of the history runs from its end).
    $scoped = @(for ($i = $History.Count - 1; $i -ge 0; $i--) {
        $entry = $History[$i]
        if ($entry -isnot [psobject] -or -not $entry.PSObject.Properties['command'] -or $entry.command -ne 'test') { continue }
        if (-not $entry.PSObject.Properties['failures'] -or -not $entry.PSObject.Properties['scope']) { continue }
        if (Test-SameScope $entry.scope $Scope) { $entry }
    })
    $previous = if ($scoped.Count -gt 0) { $scoped[0] } else { $null }
    if (-not $previous) { return [ordered]@{ comparedWith = $null; new = $null; stillFailing = $null; fixed = $null; newlySkipped = $null; truncated = $Truncated; longestStreak = $null } }

    $now = [string[]]@($Ids | Where-Object { $_ })
    $before = [string[]]@($previous.failures | Where-Object { $_ } | ForEach-Object { [string]$_ })
    [Array]::Sort($now, [StringComparer]::Ordinal)
    [Array]::Sort($before, [StringComparer]::Ordinal)
    $beforeCut = [bool]($previous.PSObject.Properties['failuresTruncated'] -and $previous.failuresTruncated)
    $nowSet = [System.Collections.Generic.HashSet[string]]::new($now, [StringComparer]::Ordinal)
    foreach ($id in @($Excused) + @($Skipped) | Where-Object { $_ }) { [void]$nowSet.Add($id) }
    $beforeSet = [System.Collections.Generic.HashSet[string]]::new($before, [StringComparer]::Ordinal)
    $known = {
        param([string]$Id, [bool]$Cut, [string[]]$List)
        -not $Cut -or $List.Count -eq 0 -or [string]::CompareOrdinal($Id, $List[$List.Count - 1]) -le 0
    }
    $split = { param([string]$Id) $runner, $name = $Id -split '\|', 2; [ordered]@{ runner = $runner; name = $name } }
    $splitStreak = { param([string]$Id, [int]$Streak) $item = & $split $Id; $item['streak'] = $Streak; $item }
    $streaks = @{}
    foreach ($id in $now) { if ($beforeSet.Contains($id)) { $streaks[$id] = Get-FailureStreak $id $scoped } }
    $skippedBefore = $previous.PSObject.Properties['skipped'] ? [string[]]@($previous.skipped | Where-Object { $_ }) : $null
    $skipsKnown = $null -ne $skippedBefore -and $skippedBefore.Count -lt $script:FailureIdCap -and @($Skipped).Count -lt $script:FailureIdCap
    $time = $previous.PSObject.Properties['time'] ? $previous.time : $null
    return [ordered]@{
        comparedWith = $(if ($time -is [datetime]) { $time.ToUniversalTime().ToString('o') } else { [string]$time })
        new = @(foreach ($id in $now) { if (-not $beforeSet.Contains($id) -and (& $known $id $beforeCut $before)) { & $split $id } })
        stillFailing = @(foreach ($id in $now) { if ($beforeSet.Contains($id)) { & $splitStreak $id $streaks[$id] } })
        fixed = @(foreach ($id in $before) { if (-not $nowSet.Contains($id) -and (& $known $id $Truncated $now)) { & $split $id } })
        newlySkipped = $(if ($skipsKnown) { , @(foreach ($id in $Skipped | Where-Object { $_ }) { if ($id -cnotin $skippedBefore) { & $split $id } }) } else { $null })
        truncated = ($Truncated -or $beforeCut)
        longestStreak = $(if ($streaks.Count -gt 0) { [int]($streaks.Values | Measure-Object -Maximum).Maximum } else { $(if ($now.Count -gt 0) { 1 } else { 0 }) })
    }
}

# true: the failure is new since the compared run; false: it failed then too; null: no baseline, or not known.
function Get-FailureNewFlag($Delta, [string]$Runner, [string]$Name) {
    if (-not $Delta -or $null -eq $Delta.comparedWith) { return $null }
    foreach ($f in $Delta.new) { if ($f.runner -eq $Runner -and $f.name -ceq $Name) { return $true } }
    foreach ($f in $Delta.stillFailing) { if ($f.runner -eq $Runner -and $f.name -ceq $Name) { return $false } }
    return $null
}

# The console line, e.g. "Since the run of 2026-10-21T10:00:00Z with the same runners and filter: 1 new (gut: test_x),
# 2 still failing, 0 fixed". Nothing without a baseline.
function Format-FailureDelta($Delta) {
    if (-not $Delta -or $null -eq $Delta.comparedWith) { return $null }
    $names = @($Delta.new | Select-Object -First 3 | ForEach-Object { "$($_.runner): $($_.name)" })
    $more = if ($Delta.new.Count -gt 3) { ", and $($Delta.new.Count - 3) more" } else { '' }
    $newText = if ($names) { "$($Delta.new.Count) new ($($names -join '; ')$more)" } else { '0 new' }
    $skips = @($Delta.newlySkipped | Where-Object { $_ })
    $skipText = if ($skips.Count) { ", $($skips.Count) newly skipped ($(@($skips | Select-Object -First 3 | ForEach-Object { "$($_.runner): $($_.name)" }) -join '; ')$(if ($skips.Count -gt 3) { ", and $($skips.Count - 3) more" }))" } else { '' }
    return "Since the run of $($Delta.comparedWith) with the same runners and filter: $newText, $($Delta.stillFailing.Count) still failing, $($Delta.fixed.Count) fixed$skipText"
}

# Flaky and quarantined tests, after Rare's build system for Sea of Thieves (docs/gdc/sea-of-thieves-automated-testing.md):
# a failed test was run again at once and turned the build red only if it failed again, every failure that passed on the
# rerun was recorded and the worst offenders were looked at each week, and a test that kept failing went to a quarantine,
# still run but not failing the build, with an owner and a few weeks to fix it before it was deleted. Here a pass on a
# retry is never silent (flaky[] in the JSON, the summary and the history), and a quarantine names one test of one test
# framework, with an owner and an end date; it never covers a crash, a runner that found no tests, or another test.

# The runners a quarantine can apply to. The kit's own checks (validate, smoke, flows, ...) are not one behaviour per
# case: excusing one could hide anything.
$script:QuarantineRunners = @('dotnet', 'gdunit4', 'godottest', 'gut')
# Failures the kit makes up when a runner itself went wrong; they are never excused.
$script:KitFailureNames = @('(runner)', 'gdUnit4 (tests not run)', 'gdUnit4 (engine errors)')

# quarantine.json in the project: { "tests": [ { "runner", "name", "owner", "until": "yyyy-MM-dd", "reason" } ] }.
# Entries are checked, not trusted: a problem is returned (test stops on it, doctor reports it, status warns), never
# skipped. An entry applies through its "until" day; after that it is Expired and its test counts again.
function Read-Quarantine([string]$ProjectDir, [datetime]$Today = [datetime]::Today) {
    $file = Join-Path $ProjectDir 'quarantine.json'
    $entries = [System.Collections.Generic.List[object]]::new()
    $problems = [System.Collections.Generic.List[string]]::new()
    if (-not (Test-Path -LiteralPath $file)) { return [pscustomobject]@{ File = $null; Entries = @(); Problems = @() } }
    $doc = $null
    try { $doc = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json -AsHashtable -DateKind String } catch { $problems.Add("not valid JSON: $($_.Exception.Message)") }
    if ($doc -and ($doc -isnot [System.Collections.IDictionary] -or -not $doc.Contains('tests') -or $doc['tests'] -isnot [System.Collections.IList])) {
        $problems.Add('needs "tests": [ { "runner", "name", "owner", "until" } ]')
    } elseif ($doc) {
        $n = 0
        foreach ($item in $doc['tests']) {
            $n++
            if ($item -isnot [System.Collections.IDictionary]) { $problems.Add("entry $n is not an object"); continue }
            $field = { param($Key) if ($item.Contains($Key) -and $null -ne $item[$Key]) { ([string]$item[$Key]).Trim() } else { '' } }
            $runner = & $field 'runner'; $name = & $field 'name'; $owner = & $field 'owner'; $untilText = & $field 'until'
            $what = if ($name) { "entry $n ($name)" } else { "entry $n" }
            $until = [datetime]::MinValue
            if ($runner -notin $script:QuarantineRunners) { $problems.Add("${what}: runner must be one of $($script:QuarantineRunners -join ', '), not '$runner'"); continue }
            if (-not $name) { $problems.Add("${what}: name is missing (the test's name as in runnerResults[].failures[].name)"); continue }
            if ($name -in $script:KitFailureNames) { $problems.Add("${what}: '$name' means the runner itself failed, which a quarantine never covers"); continue }
            if (-not $owner) { $problems.Add("${what}: owner is missing (who will fix or delete the test)"); continue }
            if (-not [datetime]::TryParseExact($untilText, 'yyyy-MM-dd', [cultureinfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::None, [ref]$until)) {
                $problems.Add("${what}: until must be a date such as 2026-11-30, not '$untilText'"); continue
            }
            $entries.Add([pscustomobject]@{ Runner = $runner; Name = $name; Owner = $owner; Until = $untilText
                Reason = (& $field 'reason'); Expired = ($Today.Date -gt $until.Date); DaysLeft = [int]($until.Date - $Today.Date).TotalDays })
        }
    }
    return [pscustomobject]@{ File = $file; Entries = $entries.ToArray(); Problems = $problems.ToArray() }
}

# Moves the failures of a runner's quarantined tests out of its result into .Quarantined, so they no longer fail it. The
# runner passes only when nothing else failed, it reported tests, and its exit code is 0 or 1 (a framework's "some tests
# failed"): a crash, a time-out or a runner that found nothing still fails, as does any test that is not in quarantine.
function Set-RunQuarantine($Run, [object[]]$Entries) {
    $active = @($Entries | Where-Object { $_ -and $_.Runner -eq $Run.Runner -and -not $_.Expired })
    $excused = [System.Collections.Generic.List[object]]::new()
    if ($active.Count -gt 0 -and -not $Run.Ok) {
        $byName = @{}
        foreach ($entry in $active) { $byName[$entry.Name] = $entry }
        $kept = [System.Collections.Generic.List[string]]::new()
        foreach ($name in $Run.FailedNames) {
            # Hashtable keys ignore case; test names do not.
            if ($byName.ContainsKey($name) -and $byName[$name].Name -ceq $name) {
                $detail = @($Run.Failures | Where-Object { $_.Name -ceq $name } | Select-Object -First 1)
                $entry = $byName[$name]
                $excused.Add([pscustomobject]@{ Name = $name; Message = $(if ($detail) { $detail[0].Message } else { '' })
                    Owner = $entry.Owner; Until = $entry.Until; Reason = $entry.Reason })
            } else { $kept.Add($name) }
        }
        if ($excused.Count -gt 0) {
            $excusedNames = @($excused | ForEach-Object Name)
            $Run.Failures = @($Run.Failures | Where-Object { $_.Name -cnotin $excusedNames })
            $Run.FailedNames = $kept.ToArray()
            $Run.Failed = [math]::Max(0, $Run.Failed - $excused.Count)
            # As in Write-TestSummary, tests that were all skipped or asserted nothing show nothing; ones that are all quarantined did run.
            $unasserted = $Run.PSObject.Properties['Unasserted'] ? $Run.Unasserted : 0
            $Run.Ok = $kept.Count -eq 0 -and $Run.Total -gt 0 -and ($Run.Passed -gt $unasserted -or ($Run.Skipped + $unasserted) -eq 0) -and $Run.ExitCode -in 0, 1
        }
    }
    $Run | Add-Member -Force -NotePropertyName Quarantined -NotePropertyValue $excused.ToArray()
    return $Run
}

# The tests that failed in an earlier attempt of a runner but not in its last one: they passed on a retry. Each attempt is a
# runner result (Write-TestSummary, after Set-RunQuarantine). A runner that failed without naming a test counts as
# "(runner)", as in Get-FailureIds, so a crash that went away on the retry is reported too. A last attempt that failed
# without running a test (a crash, a time-out) shows nothing passed, so then no test is flaky.
function Get-FlakyTests([object[]]$Attempts) {
    $flaky = [ordered]@{}
    if ($Attempts.Count -lt 2) { return @() }
    $last = $Attempts[$Attempts.Count - 1]
    if (-not $last.Ok -and $last.Total -eq 0) { return @() }
    $failing = {
        param($Attempt)
        $names = @($Attempt.FailedNames | Where-Object { $_ })
        if (-not $Attempt.Ok -and $names.Count -eq 0) { $names = @('(runner)') }
        return $names
    }
    $final = [System.Collections.Generic.HashSet[string]]::new([string[]]@(& $failing $Attempts[$Attempts.Count - 1]), [StringComparer]::Ordinal)
    for ($i = 0; $i -lt $Attempts.Count - 1; $i++) {
        foreach ($name in @(& $failing $Attempts[$i])) {
            if ($final.Contains($name) -or $flaky.Contains($name)) { continue }
            $detail = @($Attempts[$i].Failures | Where-Object { $_.Name -ceq $name } | Select-Object -First 1)
            $message = if ($detail) { $detail[0].Message } elseif ($name -eq '(runner)') { "the runner failed without naming a test (exit code $($Attempts[$i].ExitCode))" } else { '' }
            $flaky[$name] = [pscustomobject]@{ Name = $name; Message = $message; FailedAttempt = $i + 1 }
        }
    }
    return @($flaky.Values)
}

# The tests that passed only on a retry most often in the recent history: Rare's weekly list of the worst offenders, since a
# flaky test can hide a real bug in the test or in the game. Counts each test run of the last $Days days whose line has
# "flaky" ids; the 10 most frequent come first.
function Get-FlakyOffenders([object[]]$History, [int]$Days = 30, [datetime]$Now = (Get-Date)) {
    $since = $Now.ToUniversalTime().AddDays(-$Days)
    $counts = @{}; $last = @{}; $runs = 0
    foreach ($entry in $History) {
        if ($entry -isnot [psobject] -or -not $entry.PSObject.Properties['command'] -or $entry.command -ne 'test' -or -not $entry.PSObject.Properties['time']) { continue }
        $time = try { ConvertTo-UtcTime $entry.time } catch { continue }
        if ($time -lt $since) { continue }
        $runs++
        if (-not $entry.PSObject.Properties['flaky']) { continue }
        foreach ($id in @($entry.flaky | Where-Object { $_ } | ForEach-Object { [string]$_ } | Select-Object -Unique)) {
            $counts[$id] = 1 + $(if ($counts.ContainsKey($id)) { $counts[$id] } else { 0 })
            $last[$id] = $time
        }
    }
    $tests = @($counts.Keys | Sort-Object @{ Expression = { $counts[$_] }; Descending = $true }, @{ Expression = { $last[$_] }; Descending = $true }, @{ Expression = { $_ } } |
        Select-Object -First 10 | ForEach-Object {
            $runner, $name = $_ -split '\|', 2
            [ordered]@{ runner = $runner; name = $name; count = $counts[$_]; last = $last[$_].ToString('o') }
        })
    return [ordered]@{ days = $Days; testRuns = $runs; tests = $tests }
}

# Submit-to-verdict time (Croteam kept theirs under an hour; Rare stopped watching Sea of Thieves' and lost the gain within
# months, docs/gdc/folds-testing-misc.md): the median seconds of the last $Count passing test runs without -Filter, and of
# the $Count before them. A run with -Filter or -Runners other than the usual is a different, shorter thing, so only runs of
# the most common scope count. $null medians when there are no such runs.
function Get-TestDuration([object[]]$History, [int]$Count = 10) {
    $runs = @(foreach ($entry in $History) {
        if ($entry -isnot [psobject] -or -not $entry.PSObject.Properties['command'] -or $entry.command -ne 'test') { continue }
        if (-not $entry.PSObject.Properties['ok'] -or -not $entry.ok -or -not $entry.PSObject.Properties['seconds']) { continue }
        if (-not $entry.PSObject.Properties['scope'] -or -not $entry.scope -or $entry.scope.filter) { continue }
        [pscustomobject]@{ Seconds = [double]$entry.seconds; Scope = (@($entry.scope.runners | Sort-Object -Unique) -join ',') }
    })
    $usual = @($runs | Group-Object Scope | Sort-Object Count -Descending | Select-Object -First 1)
    $runs = @(if ($usual) { $runs | Where-Object { $_.Scope -eq $usual[0].Name } })
    $recent = @($runs | Select-Object -Last $Count)
    $before = @($runs | Select-Object -SkipLast $recent.Count | Select-Object -Last $Count)
    return [ordered]@{
        runners = @(if ($usual) { $usual[0].Name -split ',' | Where-Object { $_ } })
        runs = $recent.Count
        medianSeconds = Get-RunMedian @($recent | ForEach-Object Seconds)
        previousRuns = $before.Count
        previousMedianSeconds = Get-RunMedian @($before | ForEach-Object Seconds)
    }
}

function Get-RunMedian([double[]]$Values, [int]$Decimals = 1) {
    if ($Values.Count -eq 0) { return $null }
    $sorted = @($Values | Sort-Object)
    $mid = [int][math]::Floor($sorted.Count / 2)
    return [math]::Round($(if ($sorted.Count % 2) { $sorted[$mid] } else { ($sorted[$mid - 1] + $sorted[$mid]) / 2 }), $Decimals)
}

# Activision's error buckets for Call of Duty (docs/gdc/call-of-duty-error-keys.md): every run whose history line has
# errorKeys (Get-RunErrorKeys) is grouped by key, so a failure shows whether its error is new or has been seen before, how
# often, since when and at which commit, and in which commands. Lists the keys that were in at least one failed run (a
# key from passing runs only is background, never what failed), the most recently seen first; count includes passing
# runs, so an error that also shows up when everything passes stands out as unlikely to be the cause.
function Get-RecurringErrors([object[]]$History) {
    $buckets = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
    $n = 0
    foreach ($entry in $History) {
        $n++
        if ($entry -isnot [psobject] -or -not $entry.PSObject.Properties['errorKeys'] -or -not $entry.PSObject.Properties['command']) { continue }
        $time = if (-not $entry.PSObject.Properties['time']) { $null } elseif ($entry.time -is [datetime]) { $entry.time.ToUniversalTime().ToString('o') } else { [string]$entry.time }
        $seen = [ordered]@{ time = $time; commit = $(if ($entry.PSObject.Properties['commit']) { $entry.commit } else { $null }); command = $entry.command }
        $failed = -not ($entry.PSObject.Properties['ok'] -and $entry.ok)
        foreach ($key in @($entry.errorKeys | Where-Object { $_ } | ForEach-Object { [string]$_ } | Select-Object -Unique)) {
            if (-not $buckets.ContainsKey($key)) {
                $buckets[$key] = [pscustomobject]@{ Key = $key; Count = 0; FailedRuns = 0; First = $seen; Last = $null; Order = 0
                    Commands = [System.Collections.Generic.List[string]]::new() }
            }
            $b = $buckets[$key]
            $b.Count++; $b.Last = $seen; $b.Order = $n
            if ($failed) { $b.FailedRuns++ }
            if (-not $b.Commands.Contains($entry.command)) { $b.Commands.Add($entry.command) }
        }
    }
    return @($buckets.Values | Where-Object { $_.FailedRuns -gt 0 } |
        Sort-Object @{ Expression = 'Order'; Descending = $true }, @{ Expression = 'Count'; Descending = $true }, @{ Expression = 'Key' } | ForEach-Object {
            [ordered]@{ key = $_.Key; count = $_.Count; failedRuns = $_.FailedRuns; firstSeen = $_.First; lastSeen = $_.Last; commands = @($_.Commands) } })
}

# The keys the newest run failed with that are older than it: first seen at another commit (or, outside git, more than a
# day before). Such an error was there before the change under test, so it may not be what the change broke.
function Get-OlderErrors([object[]]$History, [object[]]$Recurring) {
    $latest = @($History | Where-Object { $_ -is [psobject] -and $_.PSObject.Properties['command'] } | Select-Object -Last 1)
    if (-not $latest -or ($latest[0].PSObject.Properties['ok'] -and $latest[0].ok) -or -not $latest[0].PSObject.Properties['errorKeys']) { return @() }
    $run = $latest[0]
    $commit = if ($run.PSObject.Properties['commit']) { $run.commit } else { $null }
    $toTime = { param($t) try { ConvertTo-UtcTime $t } catch { $null } }
    $now = if ($run.PSObject.Properties['time']) { & $toTime $run.time } else { $null }
    $keys = @($run.errorKeys | ForEach-Object { [string]$_ })
    return @($Recurring | Where-Object { $_.key -cin $keys -and $_.count -ge 2 } | Where-Object {
            if ($commit -and $_.firstSeen.commit) { return $_.firstSeen.commit -ne $commit }
            $first = & $toTime $_.firstSeen.time
            $null -ne $first -and $null -ne $now -and ($now - $first).TotalHours -gt 24
        })
}

# Installs a .NET global tool into the shared tools folder once; returns its path.
function Get-DotnetTool([string]$Package, [string]$Command) {
    $dir = Join-Path (Get-ToolsDir) 'tools'
    $exe = Join-Path $dir ($IsWindows ? "$Command.exe" : $Command)
    if (-not (Test-Path -LiteralPath $exe)) { Invoke-Checked dotnet @('tool', 'install', $Package, '--tool-path', $dir) }
    return $exe
}

# The variables a tool of Get-DotnetTool needs to find .NET: it looks in DOTNET_ROOT and the standard folders, never on the PATH, so
# with a dotnet in a folder of its own it cannot start (#541). dotnet itself says where it is, which holds behind a symlink, a shim or
# a wrapper script and on every system: `--list-runtimes` prints "Microsoft.NETCore.App 10.0.0 [<root>/shared/Microsoft.NETCore.App]",
# the newest last. Empty when the user set DOTNET_ROOT, or when dotnet names no folder of this machine. For Invoke-Logged
# -Environment, so the kit's own environment, and with it the game's, stays as it is.
function Get-DotnetToolEnvironment {
    if ($env:DOTNET_ROOT) { return @{} }
    $found = $null
    foreach ($line in (Invoke-ExternalBounded 'dotnet' @('--list-runtimes')).Lines) {
        if ($line -notmatch '^Microsoft\.NETCore\.App \S+ \[(?<dir>.+)\]\s*$') { continue }
        $root = [System.IO.Path]::GetDirectoryName([System.IO.Path]::GetDirectoryName($Matches.dir))
        if ($root -and (Test-Path -LiteralPath (Join-Path $root 'host/fxr') -PathType Container)) { $found = $root }
    }
    if (-not $found) { return @{} }
    return @{ DOTNET_ROOT = $found }
}

# Runs a step that needs a coverage tool. Whatever stops it (a tool that cannot be installed or started, a file it did not
# write) comes back as Error, so the results of tests that have already run are reported (#541); Value is what the step returned.
function Invoke-CoverageStep([scriptblock]$Body) {
    $before = $script:CatchStops
    $script:CatchStops = $true
    try { return [pscustomobject]@{ Value = (& $Body); Error = $null } }
    catch {
        Write-CiLog "Coverage tool: $($_.Exception.Message)"
        return [pscustomobject]@{ Value = $null; Error = $_.Exception.Message }
    } finally { $script:CatchStops = $before }
}
