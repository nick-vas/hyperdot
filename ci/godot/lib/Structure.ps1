# Whether a game's code structure got worse since a point its owner chose (#628). `status -SaveStructure` writes that point,
# plan/structure.json beside project.godot (committed with the game): the architecture runner's findings per rule and the oversized
# functions. A plain `status` scans the code again and names what got worse, with the files. It informs and never fails, and it
# proposes no clean-up of its own.
# Growth is not decay: a rule got worse when both its count and its count per 1,000 code lines rose, and oversized functions
# did when their number, their share of all functions and their lines over the limit rose (so splitting a giant function is no
# decay). One that was already oversized is named once it has grown by half the limit, also under a new name in its file. These thresholds are choices, not measurements (docs/plan.md).

# Raised when what counts as a code line or a function changes: the numbers of an older baseline then mean something else.
$script:StructureFormat = 1

function Get-StructurePath([string]$ProjectDir) { return Join-Path $ProjectDir 'plan/structure.json' }

# A method's header in C#, from the end of the statement before it to its "{" or "=>".
$script:CsMethodHeader = [regex]::new('(?<n>operator\s*[^\s(]+|~?\w+)\s*(?:<[^()]*>)?\s*\((?>[^()]|(?<o>\()|(?<-o>\)))*(?(o)(?!))\)\s*' +
    '(?::\s*(?:base|this)\s*\((?>[^()]|(?<b>\()|(?<-b>\)))*(?(b)(?!))\)\s*)?(?:where\s[^{}]*)?\z')
$script:CsTypeHeader = [regex]::new('\bnamespace\s+\w|\b(?:class|struct|interface|enum|record)\s+(?:(?:class|struct)\s+)?(?!where\b)(?<t>@?\w+)|\bextension\s*(?:<[^()]*>)?\s*\(')
$script:CsAttribute = [regex]::new('\[(?>[^\[\]]|(?<o>\[)|(?<-o>\]))*(?(o)(?!))\]')

# C# without its preprocessor lines and with the first branch of each #if only: both branches may open the same brace.
function Remove-CsBranches([string[]]$Lines) {
    $skipping = [System.Collections.Generic.Stack[bool]]::new()
    return @(foreach ($line in $Lines) {
        if ($line -match '^\s*#\s*(?<d>\w+)') {
            switch ($Matches.d) {
                'if' { $skipping.Push($skipping.Count -gt 0 -and $skipping.Peek()) }
                { $_ -in 'else', 'elif' } { if ($skipping.Count) { [void]$skipping.Pop(); $skipping.Push($true) } }
                'endif' { if ($skipping.Count) { [void]$skipping.Pop() } }
            }
            ''
        } elseif ($skipping.Count -and $skipping.Peek()) { '' } else { $line }
    })
}

# The functions of a script: name (after the classes it is in, "Boss.Fight"), line (1-based) and code lines, its signature included. A code line holds a letter, digit or
# underscore, so blank lines, comments, text inside strings and lines of brackets alone do not count, and a brace on its own
# line makes no C# method longer. $Lines come from Get-ScriptCode. Lambdas and local functions belong to the function they are in; property
# accessors are not counted.
function Get-ScriptFunctions([string[]]$Lines, [bool]$IsCSharp) {
    if ($IsCSharp) { $Lines = [string[]](Remove-CsBranches $Lines) }
    $sum = [int[]]::new($Lines.Count + 1)      # code lines before line i (0-based)
    for ($i = 0; $i -lt $Lines.Count; $i++) { $sum[$i + 1] = $sum[$i] + [int][regex]::IsMatch($Lines[$i], '\w') }
    if (-not $IsCSharp) {
        $classes = [System.Collections.Generic.Stack[object]]::new()      # the inner classes the line is in
        $open = 0      # brackets a class-level value left open: its lines may start anywhere
        for ($i = 0; $i -lt $Lines.Count; $i++) {
            if (-not $Lines[$i].Trim()) { continue }
            $wasOpen = $open -gt 0
            $open += [regex]::Count($Lines[$i], '[(\[{]') - [regex]::Count($Lines[$i], '[)\]}]')
            if ($wasOpen) { continue }
            $deep = $Lines[$i].Length - $Lines[$i].TrimStart().Length
            while ($classes.Count -and $deep -le $classes.Peek().Indent) { [void]$classes.Pop() }
            $class = $classes.Count ? $classes.Peek().Name : ''
            if ($Lines[$i] -match '^\s*(?:@\w+(?:\([^)]*\))?\s+)*class\s+(?<c>\w+)') { $classes.Push(@{ Name = "$class$($Matches.c)."; Indent = $deep }); continue }
            $head = [regex]::Match($Lines[$i], '^(?<i>\s*)(?:@\w+(?:\([^)]*\))?\s+)*(?:static\s+)?func\s+(?<n>\w+)\s*\(')
            if (-not $head.Success) { continue }
            $indent = $head.Groups['i'].Length
            # Inside brackets and after a "\" a line may start anywhere; else the first line that is not deeper ends the body.
            $depth = 0; $joined = $false
            for ($j = $i; $j -lt $Lines.Count; $j++) {
                $line = $Lines[$j]
                if (-not $line.Trim()) { continue }
                if ($j -gt $i -and $depth -le 0 -and -not $joined -and $line.Length - $line.TrimStart().Length -le $indent) { break }
                $depth += [regex]::Count($line, '[(\[{]') - [regex]::Count($line, '[)\]}]')
                $joined = $line.TrimEnd().EndsWith('\')
            }
            [pscustomobject]@{ Name = $class + $head.Groups['n'].Value; Line = $i + 1; Lines = $sum[$j] - $sum[$i] }
            $i = $j - 1; $open = 0
        }
        return
    }
    $text = $Lines -join "`n"
    $starts = [int[]]::new($Lines.Count)
    $at = 0
    for ($i = 1; $i -lt $Lines.Count; $i++) { $at = $text.IndexOf("`n", $at) + 1; $starts[$i] = $at }
    $lineOf = { param([int]$Index) $found = [array]::BinarySearch($starts, $Index); if ($found -lt 0) { -$found - 2 } else { $found } }
    # The method a header at class level names, or $null: a field or property with a call in its value has a "=" before it.
    $methodOf = { param([int]$From, [int]$To)
        $head = $script:CsMethodHeader.Match($text.Substring($From, $To - $From))
        if (-not $head.Success) { return $null }
        $name = $head.Groups['n']
        if ($script:CsAttribute.Replace($head.Result('$`'), '').Contains('=')) { return $null }
        return [pscustomobject]@{ Name = "$($inType.Count ? $inType.Peek() : '')$($name.Value)"; At = $From + $name.Index }
    }
    # The braces the scan is in: the names of its types, a dot after each, '' for a namespace, $null for anything else.
    $inType = [System.Collections.Generic.Stack[object]]::new()
    $start = 0; $depth = 0; $method = $null; $braces = 0; $isBlock = $false
    foreach ($token in [regex]::Matches($text, '[{}();\[\]]|=>')) {
        $sign = $token.Value
        if ($sign -in '(', '[') { $depth++; continue }
        if ($sign -in ')', ']') { $depth--; continue }
        if ($depth -gt 0) { continue }
        if ($method) {
            if ($sign -eq '{') { $braces++ } elseif ($sign -eq '}') { $braces-- }
            if ($braces -gt 0 -or $sign -ne ($isBlock ? '}' : ';')) { continue }
            $first = & $lineOf $method.At
            [pscustomobject]@{ Name = $method.Name; Line = $first + 1; Lines = $sum[(& $lineOf $token.Index) + 1] - $sum[$first] }
            $method = $null; $start = $token.Index + 1
            continue
        }
        $atType = $inType.Count -eq 0 -or $null -ne $inType.Peek()
        if ($sign -eq '{') {
            $type = $null
            if ($atType) {
                $header = $script:CsTypeHeader.Match($text.Substring($start, $token.Index - $start))
                if ($header.Success) { $type = "$($inType.Count ? $inType.Peek() : '')$(if ($header.Groups['t'].Success) { "$($header.Groups['t'].Value)." })" }
            }
            if ($atType -and $null -eq $type) { $method = & $methodOf $start $token.Index }
            if ($method) { $braces = 1; $isBlock = $true } else { $inType.Push($type); $start = $token.Index + 1 }
        } elseif ($sign -eq '=>') {
            if ($atType) { $method = & $methodOf $start $token.Index }
            if ($method) { $braces = 0; $isBlock = $false }
        } else {
            if ($sign -eq '}' -and $inType.Count) { [void]$inType.Pop() }
            $start = $token.Index + 1
        }
    }
}

# What a rule's findings depend on besides the game's code: its revision and the settings and engine version it reads. Two
# counts of a rule are comparable only when this is the same; the severity only decides whether a finding fails.
function Get-RuleBasis([string]$Rule, $Config, [string]$GodotVersion) {
    $revision = if ($script:ArchitectureRevisions.Contains($Rule)) { $script:ArchitectureRevisions[$Rule] } else { 1 }
    $reads = switch ($Rule) {
        'too-many-autoloads' { "limit $(([double]$Config.maxAutoloads).ToString([cultureinfo]::InvariantCulture))" }
        'nondeterministic-sim' { "simulation $(@($Config.simulation | Sort-Object) -join ', ')" }
        'colour-literal' { "colourOwner $(@($Config.colourOwner | Sort-Object) -join ', ')" }
        'enet-server-channels' { "ENet bug $(Test-EnetChannelBug $GodotVersion)" }
    }
    return "revision $revision$(if ($reads) { "; $reads" })"
}

# The structure of the project now, or $null when the command's time limit cut the scan short (then "partial" says so).
function Get-StructureSnapshot($Info) {
    $dir = $Info.ProjectDir
    $config = Get-ArchitectureConfig $dir
    $walks = $script:CutWalks
    $findings = @(Get-ArchitectureFindings $dir $config $Info.GodotVersion -StopAtDeadline)
    $limit = [double]$config.maxFunctionLines
    $codeLines = 0; $functionCount = 0
    $paths = [System.Collections.Generic.HashSet[string]]::new([string[]]@('project.godot'), [System.StringComparer]::Ordinal)
    $oversized = [System.Collections.Generic.List[object]]::new()
    foreach ($file in @(Get-ArchitectureScripts $dir)) {
        if (Test-DeadlinePassed) { break }
        [void]$paths.Add((ConvertTo-ResPath $dir $file.FullName))
        $isCSharp = $file.Extension -eq '.cs'
        $lines = [string[]]((Get-ScriptCode ([System.IO.File]::ReadAllText($file.FullName) -replace "`r`n?", "`n") $isCSharp) -split "`n")
        $codeLines += @($lines -match '\w').Count
        foreach ($function in @(Get-ScriptFunctions $lines $isCSharp)) {
            $functionCount++
            if ($limit -gt 0 -and $function.Lines -gt $limit) {
                $oversized.Add([ordered]@{ file = (ConvertTo-ResPath $dir $file.FullName); name = $function.Name; lines = $function.Lines; line = $function.Line })
            }
        }
    }
    $scenes = @(Get-ArchitectureScenes $dir)
    foreach ($file in $scenes) { [void]$paths.Add((ConvertTo-ResPath $dir $file.FullName)) }
    if ((Test-DeadlinePassed) -or $script:CutWalks -ne $walks) { Add-PartialStep 'structure' 'the time limit, while the code was scanned'; return $null }
    $rules = [ordered]@{}
    foreach ($rule in $script:ArchitectureRules.Keys) {
        if ($config.rules[$rule] -eq 'off') { continue }
        # A "simulation" entry that matches nothing is a finding about the settings, not about code.
        $hits = @($findings | Where-Object { $_.Rule -eq $rule -and $_.File -ne 'architecture.json' })
        # Paths that differ only in case are two files on Linux, and a rename on Windows.
        $files = [System.Collections.Specialized.OrderedDictionary]::new([System.StringComparer]::Ordinal)
        $at = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
        foreach ($group in @($hits | Group-Object File -CaseSensitive | Sort-Object Name -CaseSensitive)) { $files[$group.Name] = $group.Count; $at[$group.Name] = @($group.Group | ForEach-Object Line | Where-Object { $_ }) }
        $count = $hits.Count
        if ($rule -eq 'too-many-autoloads' -and $count) {
            # One finding however many there are, so its count is the autoloads over the limit.
            $count = @(Get-ProjectSectionKeys (Get-Content -LiteralPath (Join-Path $dir 'project.godot') -Raw) 'autoload').Count - $config.maxAutoloads
            $files['project.godot'] = $count
        }
        $rules[$rule] = [ordered]@{ basis = (Get-RuleBasis $rule $config $Info.GodotVersion); count = $count; files = $files; at = $at }
    }
    return [ordered]@{ codeLines = $codeLines; scenes = $scenes.Count; paths = $paths; findings = @($findings | Where-Object { $_.File -ne 'architecture.json' }).Count; rules = $rules
        functions = [ordered]@{ limit = $limit; count = $functionCount; oversized = @($oversized | Sort-Object { $_.file }, { $_.line }) } }
}

# plan/structure.json as Data, or why it cannot be used as Problem; both $null when there is none.
function Read-StructureBaseline([string]$ProjectDir) {
    $path = Get-StructurePath $ProjectDir
    if (-not (Test-Path -LiteralPath $path)) { return [pscustomobject]@{ Path = $path; Data = $null; Problem = $null } }
    $again = "Save it again with $(Format-KitCommand 'status -SaveStructure')"
    $problem = $null; $data = $null
    try {
        $data = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json -AsHashtable -DateKind String
        if ($data -isnot [System.Collections.IDictionary] -or -not $data.Contains('format')) { $problem = 'it is not a structure baseline' }
        elseif ($data.format -ne $script:StructureFormat) { $problem = "it was saved by a version of the kit that counts code differently (format $($data.format), now $script:StructureFormat)" }
        else {
            # Read every field the comparison reads, so that a file damaged by hand or by a merge is a problem here, not an error there.
            $numbers = @($data.codeLines, $data.scenes, $data.functions.limit, $data.functions.count) + @($data.functions.oversized | Where-Object { $null -ne $_ } | ForEach-Object { [void]"$($_.file)$($_.name)"; $_.lines }) +
                @($data.rules.Values | ForEach-Object { [void]"$($_.basis)"; $_.count; $_.files.Values })
            if (@($numbers | Where-Object { $_ -isnot [long] -and $_ -isnot [double] }).Count -or "$($data.saved)" -notmatch '^\d{4}-\d{2}-\d{2}$') { $problem = 'a value in it is missing or not a number' }
        }
    } catch { $problem = "it cannot be read: $($_.Exception.Message)" }
    if ($problem) { return [pscustomobject]@{ Path = $path; Data = $null; Problem = "$path is not compared: $($problem.TrimEnd('.')). $again" } }
    return [pscustomobject]@{ Path = $path; Data = $data; Problem = $null }
}

# The files whose findings of one rule rose. A file that is new since the baseline is matched with one that is gone from the
# project ($Paths has those there now), by its name, then by its count, then as the only two left, so that a moved or renamed file is
# not named for findings it already had.
function Get-GrownFiles($Then, $Now, $At, $Paths) {
    $gone = [System.Collections.Generic.List[string]]::new()
    foreach ($file in $Then.Keys) { if (-not $Now.Contains($file) -and -not $Paths.Contains($file)) { $gone.Add($file) } }
    $before = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::Ordinal)
    $fresh = @(foreach ($file in $Now.Keys) { if ($Then.Contains($file)) { $before[$file] = $Then[$file] } else { $file } })
    foreach ($test in { param($a, $b) ($a -split '/')[-1] -ceq ($b -split '/')[-1] }, { param($a, $b) $Now[$a] -eq $Then[$b] }) {
        foreach ($file in $fresh) {
            if ($before.ContainsKey($file)) { continue }
            $match = @($gone | Where-Object { & $test $file $_ } | Select-Object -First 1)
            if ($match.Count) { $before[$file] = $Then[$match[0]]; [void]$gone.Remove($match[0]) }
        }
    }
    $left = @($fresh | Where-Object { -not $before.ContainsKey($_) })
    if ($left.Count -eq 1 -and $gone.Count -eq 1) { $before[$left[0]] = $Then[$gone[0]] }
    return @(foreach ($file in $Now.Keys) {
        $was = $before.ContainsKey($file) ? $before[$file] : 0
        if ($Now[$file] -gt $was) { [ordered]@{ file = $file; then = $was; now = $Now[$file]; lines = @($At[$file] | Select-Object -First 10) } }
    })
}

# Compares a snapshot with a baseline: status's "structure".
function Compare-Structure($Then, $Now, [string]$ProjectDir) {
    $rate = { param($Count, $Of, $Per) if ($Of -gt 0) { [math]::Round($Per * $Count / $Of, 2) } else { $null } }
    # More of it, and more of it for the size of the game; the products compare the unrounded rates, and hold for a size of 0.
    $worse = { param($CountThen, $SizeThen, $CountNow, $SizeNow) $CountNow -gt $CountThen -and ($SizeThen -le 0 -or [double]$CountNow * $SizeThen -gt [double]$CountThen * $SizeNow) }
    $leftOut = [System.Collections.Generic.List[object]]::new()
    $rules = @(foreach ($rule in @(@($Now.rules.Keys) + @($Then.rules.Keys) | Select-Object -Unique)) {
        $reason = if (-not $script:ArchitectureRules.Contains($rule)) { 'the kit no longer has it' }
            elseif (-not $Now.rules.Contains($rule)) { 'it is off now' }
            elseif (-not $Then.rules.Contains($rule)) { 'it was off, or the kit did not have it, when the baseline was saved' }
            elseif ($Then.rules[$rule].basis -cne $Now.rules[$rule].basis) { "it checks something else now ($($Then.rules[$rule].basis); now $($Now.rules[$rule].basis))" }
        if ($reason) { $leftOut.Add([ordered]@{ rule = $rule; reason = $reason }); continue }
        $a = $Then.rules[$rule]; $b = $Now.rules[$rule]
        # What a count is measured against: its findings are in scenes, in the project as a whole, or in code.
        $per = 1000; $unit = '1000 code lines'; $sizeThen = $Then.codeLines; $sizeNow = $Now.codeLines
        if ($rule -eq 'audio-on-master') { $per = 1; $unit = 'scene'; $sizeThen = $Then.scenes; $sizeNow = $Now.scenes }
        elseif ($rule -eq 'too-many-autoloads') { $per = 1; $unit = 'project'; $sizeThen = 1; $sizeNow = 1 }
        $isWorse = & $worse $a.count $sizeThen $b.count $sizeNow
        [ordered]@{ rule = $rule; then = $a.count; now = $b.count; per = $unit
            rateThen = (& $rate $a.count $sizeThen $per); rateNow = (& $rate $b.count $sizeNow $per); worse = $isWorse
            files = @(if ($isWorse) { Get-GrownFiles $a.files $b.files $b.at $Now.paths }) }
    })
    $functions = $null
    $a = $Then.functions; $b = $Now.functions
    if ($a.limit -ne $b.limit) { $leftOut.Add([ordered]@{ rule = 'oversized functions'; reason = "maxFunctionLines was $($a.limit) and is $($b.limit)" }) }
    elseif ($b.limit -gt 0) {
        # Each function now with the one it was, the surest match first and in each step the longest first: unchanged in its file; the
        # same name there (overloads share one), then in another class there; unchanged but moved; the same name from a file that is
        # gone; and one that took its place in its file under another name.
        $old = [System.Collections.Generic.List[object]]::new(@($a.oversized | Sort-Object { $_.lines } -Descending))
        $current = @($b.oversized | Sort-Object { $_.lines } -Descending)
        $was = [int[]]::new($current.Count)
        $short = { param($Name) ($Name -split '\.')[-1] }
        foreach ($same in @(
            { param($o, $f) $o.name -ceq $f.name -and $o.file -ceq $f.file -and $o.lines -eq $f.lines },
            { param($o, $f) $o.name -ceq $f.name -and $o.file -ceq $f.file },
            { param($o, $f) $o.file -ceq $f.file -and (& $short $o.name) -ceq (& $short $f.name) },
            { param($o, $f) $o.lines -eq $f.lines -and (& $short $o.name) -ceq (& $short $f.name) },
            { param($o, $f) (& $short $o.name) -ceq (& $short $f.name) -and -not $Now.paths.Contains($o.file) },
            { param($o, $f) $o.file -ceq $f.file })) {
            for ($i = 0; $i -lt $current.Count; $i++) {
                if ($was[$i]) { continue }
                $f = $current[$i]
                $match = @($old | Where-Object { & $same $_ $f } | Select-Object -First 1)
                if ($match.Count) { $was[$i] = $match[0].lines; [void]$old.Remove($match[0]) }
            }
        }
        $over = { param([object[]]$List) $total = 0; foreach ($f in $List) { $total += $f.lines - $b.limit }; $total }
        $overThen = & $over @($a.oversized); $overNow = & $over $current
        $isWorse = $overNow -gt $overThen -and (& $worse @($a.oversized).Count $a.count $current.Count $b.count)
        $named = { param($Index) $f = $current[$Index]; [ordered]@{ file = $f.file; line = $f.line; name = $f.name; then = ($was[$Index] ? $was[$Index] : $null); now = $f.lines } }
        $functions = [ordered]@{ limit = $b.limit; then = @($a.oversized).Count; now = $current.Count; ofThen = $a.count; ofNow = $b.count
            percentThen = (& $rate @($a.oversized).Count $a.count 100); percentNow = (& $rate $current.Count $b.count 100)
            linesOverThen = $overThen; linesOverNow = $overNow; worse = $isWorse
            added = @(if ($isWorse) { for ($i = 0; $i -lt $current.Count; $i++) { if (-not $was[$i]) { & $named $i } } })
            grown = @(for ($i = 0; $i -lt $current.Count; $i++) { if ($was[$i] -and $current[$i].lines -ge $was[$i] + $b.limit / 2) { & $named $i } }) }
    }
    return [ordered]@{ path = (Get-StructurePath $ProjectDir); saved = $Then.saved; commit = $Then['commit']
        worse = (@($rules | Where-Object { $_.worse }).Count -gt 0 -or ($functions -and ($functions.worse -or $functions.grown.Count -gt 0)))
        codeLinesThen = $Then.codeLines; codeLinesNow = $Now.codeLines; rules = $rules; functions = $functions; leftOut = @($leftOut) }
}

# What got worse, one line per rule and one or two for the functions, for status's warnings.
function Format-StructureChanges($Structure) {
    $number = { param($Value) if ($null -eq $Value) { '?' } else { ([double]$Value).ToString('0.##', [cultureinfo]::InvariantCulture) } }
    $some = { param([object[]]$Items, [scriptblock]$Text) (@($Items | Select-Object -First 3 | ForEach-Object $Text) -join ', ') + $(if ($Items.Count -gt 3) { " and $($Items.Count - 3) more" }) }
    $since = "since $($Structure.saved)"
    foreach ($r in $Structure.rules) {
        if (-not $r.worse) { continue }
        $rates = if ($null -ne $r.rateThen -and $null -ne $r.rateNow) { ", $(& $number $r.rateThen) to $(& $number $r.rateNow) per $($r.per)" }
        $files = & $some @($r.files) { "$($_.file)$(if ($_.lines) { ":$(@($_.lines | Select-Object -First 3) -join ',')" }) (+$($_.now - $_.then))" }
        "Code structure got worse ${since}: $($r.rule) $($r.then) to $($r.now)$rates$(if ($files) { ": $files" })"
    }
    $f = $Structure.functions
    if (-not $f) { return }
    if ($f.worse) {
        "Code structure got worse ${since}: functions over $($f.limit) code lines $($f.then) to $($f.now), $(& $number $f.percentThen)% to $(& $number $f.percentNow)% of all, $($f.linesOverThen) to $($f.linesOverNow) lines over: $(& $some @($f.added) { "$($_.file):$($_.line) $($_.name) ($($_.now))" })"
    }
    if ($f.grown.Count) {
        "Code structure got worse ${since}: functions already over $($f.limit) code lines grew: $(& $some @($f.grown) { "$($_.file):$($_.line) $($_.name) ($($_.then) to $($_.now))" })"
    }
}

# status's part: Structure ($null without a baseline or with one that cannot be compared) and Problem. It never stops status.
function Get-StructureReport($Info) {
    $baseline = Read-StructureBaseline $Info.ProjectDir
    if (-not $baseline.Data) { return [pscustomobject]@{ Structure = $null; Problem = $baseline.Problem } }
    $before = $script:CatchStops
    $script:CatchStops = $true
    try {
        $now = Get-StructureSnapshot $Info
        return [pscustomobject]@{ Structure = $(if ($now) { Compare-Structure $baseline.Data $now $Info.ProjectDir }); Problem = $null }
    } catch { return [pscustomobject]@{ Structure = $null; Problem = "The code structure could not be compared: $($_.Exception.Message)" } }
    finally { $script:CatchStops = $before }
}

# status -SaveStructure: writes plan/structure.json. What got worse since the one it replaces is shown once more, because the
# new baseline accepts it.
function Save-Structure($Info) {
    $path = Get-StructurePath $Info.ProjectDir
    $now = Get-StructureSnapshot $Info
    if (-not $now) { Stop-GodotCi "The time limit (-TimeoutSec) ran out while the code was scanned, so $path was not written; raise it, or 0 for none" 'command-timeout' }
    $old = Read-StructureBaseline $Info.ProjectDir
    $replaced = if ($old.Data) { Compare-Structure $old.Data $now $Info.ProjectDir } else { $null }
    $rules = [ordered]@{}
    foreach ($rule in $now.rules.Keys) { $r = $now.rules[$rule]; $rules[$rule] = [ordered]@{ basis = $r.basis; count = $r.count; files = $r.files } }
    $doc = [ordered]@{ format = $script:StructureFormat; saved = (Get-Date).ToUniversalTime().ToString('yyyy-MM-dd', [cultureinfo]::InvariantCulture)
        commit = (Get-HeadCommit $Info.ProjectDir); codeLines = $now.codeLines; scenes = $now.scenes; rules = $rules
        functions = [ordered]@{ limit = $now.functions.limit; count = $now.functions.count
            oversized = @($now.functions.oversized | ForEach-Object { [ordered]@{ file = $_.file; name = $_.name; lines = $_.lines } }) } }
    New-Item -ItemType Directory -Force (Split-Path $path) | Out-Null
    [System.IO.File]::WriteAllText($path, ((ConvertTo-Json -InputObject $doc -Depth 6) -replace "`r`n", "`n") + "`n", [System.Text.UTF8Encoding]::new($false))
    $saved = [ordered]@{ path = $path; codeLines = $now.codeLines; findings = $now.findings; functions = $now.functions.count; oversizedFunctions = @($now.functions.oversized).Count }
    Set-JsonField structureSaved $saved
    Set-JsonField structureReplaced $replaced
    Write-CiLog "Structure saved in ${path}: $($now.findings) architecture finding(s) in $($saved.codeLines) code lines, $($saved.oversizedFunctions) of $($saved.functions) functions over $($now.functions.limit) code lines. Commit it; status compares with it from now on"
    if ($old.Problem) { Write-CiLog "The baseline before it could not be compared: $($old.Problem)" }
    if ($replaced) { foreach ($line in @(Format-StructureChanges $replaced)) { Write-CiLog "Accepted with it: $line" } }
}
