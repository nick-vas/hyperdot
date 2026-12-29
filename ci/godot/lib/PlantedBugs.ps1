# Planted bugs: whether a game's tests notice a bug (test -PlantBugs <n>, #582). One operator is swapped or one whole number
# raised by 1, in a throwaway copy of the game, one bug at a time, and the unit tests run on it. A bug no test notices is
# reported with its file and line, as a warning: some changes make no difference, so it never fails a run. A statement taken out and
# true for false are bugs too, and several copies share the work.
# The planter (Get-CodeSwaps) is shared with the benchmark's field test (benchmark/FieldTest.ps1).

$script:CodeSwaps = @{ '<' = '<='; '<=' = '<'; '>' = '>='; '>=' = '>'; '==' = '!='; '!=' = '=='; '+' = '-'; '-' = '+'; '*' = '/'; '/' = '*'
    '&&' = '||'; '||' = '&&'; 'and' = 'or'; 'or' = 'and' }

# A test file: a GUT script, or C# with a test framework's class or method attribute (gdUnit4, xUnit, NUnit, MSTest).
function Test-GameTestFile([string]$Path) {
    $text = [System.IO.File]::ReadAllText($Path)
    if ($Path -like '*.gd') { return $text -match '(?m)^extends\s+GutTest\b' }
    return $text -match '\[(TestSuite|TestClass|TestFixture|Fact|Theory|Test|TestCase|TestMethod)\b'
}

# Whether a script is the game's own code and not a test: by its path below the game's root, and what it holds.
function Test-PlantableFile([string]$Relative, [string]$Path) {
    return ($Relative -replace '\\', '/') -notmatch '(^|/)(tests?|[^/]*\.tests?)(/)' -and -not (Test-GameTestFile $Path)
}

# A line with string and character literals and comments blanked out (same length), so no bug lands in them. $State carries over to the next
# line: a C# block comment (Block), a string of three or more quotes (Triple, the quote, and Quotes, how many) and a C# verbatim string, @"..." (Verbatim).
function Hide-CodeLiterals([string]$Line, [bool]$CSharp, [hashtable]$State) {
    $chars = $Line.ToCharArray()
    $i = 0
    # A plain GDScript string may go on over several lines too.
    $quote = if (-not $CSharp -and $State['Open']) { [char]$State['Open'] } else { [char]0 }
    while ($i -lt $chars.Length) {
        $c = $chars[$i]
        $next = if ($i + 1 -lt $chars.Length) { $chars[$i + 1] } else { [char]0 }
        $isQuote = $c -eq '"' -or $c -eq "'"
        $triple = $isQuote -and $next -eq $c -and $i + 2 -lt $chars.Length -and $chars[$i + 2] -eq $c
        if ($State['Verbatim']) {
            # Two quotes are one in the text, and a backslash is only a backslash.
            if ($c -eq '"' -and $next -eq '"') { $chars[$i] = ' '; $chars[$i + 1] = ' '; $i += 2; continue }
            if ($c -eq '"') { $State['Verbatim'] = $false } else { $chars[$i] = ' ' }
            $i++; continue
        }
        if ($State['Triple']) {
            if (-not $CSharp -and $c -eq '\') { $chars[$i] = ' '; if ($i + 1 -lt $chars.Length) { $chars[$i + 1] = ' ' }; $i += 2; continue }   # \""" does not end it; a C# raw string has no escapes
            $end = [string]::new([char]$State['Triple'], $State['Quotes'])
            if ($i + $end.Length -le $chars.Length -and (-join $chars[$i..($i + $end.Length - 1)]) -ceq $end) { $State['Triple'] = $null; $i += $end.Length; continue }
            $chars[$i] = ' '; $i++; continue
        }
        if ($State['Block']) {
            if ($c -eq '*' -and $next -eq '/') { $chars[$i] = ' '; $chars[$i + 1] = ' '; $State['Block'] = $false; $i += 2; continue }
            $chars[$i] = ' '; $i++; continue
        }
        if ($quote -ne [char]0) {
            if ($c -eq '\') { $chars[$i] = ' '; if ($i + 1 -lt $chars.Length) { $chars[$i + 1] = ' ' }; $i += 2; continue }
            if ($c -eq $quote) { $quote = [char]0; $i++; continue }
            $chars[$i] = ' '; $i++; continue
        }
        if ($CSharp -and $c -eq '"' -and (($i -ge 1 -and $chars[$i - 1] -eq '@') -or ($i -ge 2 -and $chars[$i - 1] -eq '$' -and $chars[$i - 2] -eq '@'))) { $State['Verbatim'] = $true; $i++; continue }
        if ($triple -and ($c -eq '"' -or -not $CSharp)) {
            # A C# raw string can open with more than three, and then ends with as many.
            $count = 3
            while ($CSharp -and $i + $count -lt $chars.Length -and $chars[$i + $count] -eq $c) { $count++ }
            $State['Triple'] = $c; $State['Quotes'] = $count; $i += $count; continue
        }
        if ($isQuote) { $quote = $c; $i++; continue }
        $comment = if ($CSharp) { $c -eq '/' -and $next -eq '/' } else { $c -eq '#' }
        if ($comment) { for ($j = $i; $j -lt $chars.Length; $j++) { $chars[$j] = ' ' }; break }
        if ($CSharp -and $c -eq '/' -and $next -eq '*') { $State['Block'] = $true; $chars[$i] = ' '; $chars[$i + 1] = ' '; $i += 2; continue }
        $i++
    }
    if (-not $CSharp) { $State['Open'] = if ($quote -eq [char]0) { $null } else { $quote } }
    return -join $chars
}

# Every place in a script's text a bug could go: Line (from 1), Column (from 0), From, To, Before and After (the whole line).
function Get-CodeSwaps([string]$Text, [bool]$CSharp) {
    $lines = $Text -split "`n"
    $state = @{ Block = $false; Triple = $null; Quotes = 3; Verbatim = $false }
    # GDScript, whose statements can go on over several lines: whether the last statement at the margin opened a body (it ends with a
    # colon), whether the current one is at the margin, or is one no bug goes in, and the brackets it has open.
    $inBody = $false; $atMargin = $false; $skip = $false; $open = 0; $goesOn = $false
    $pattern = if ($CSharp) { '(?<=\s)(<=|>=|==|!=|&&|\|\||<|>|\+|-|\*|/)(?=\s)|(?<![\w.])\d+(?![\w.])' } else { '(?<=\s)(<=|>=|==|!=|and|or|<|>|\+|-|\*|/)(?=\s)|(?<![\w.])\d+(?![\w.])' }
    for ($n = 0; $n -lt $lines.Count; $n++) {
        $line = $lines[$n].TrimEnd("`r")
        $code = Hide-CodeLiterals $line $CSharp $state
        $trimmed = $code.Trim()
        if (-not $trimmed) { continue }
        if (-not $CSharp) {
            if (-not $goesOn) {
                $atMargin = $code -notmatch '^\s'
                $skip = $trimmed -match '^(static\s+)?(func|const|enum|class|signal|class_name|extends)\b|^@'
                $open = 0
            }
            $open += [regex]::Matches($code, '[(\[{]').Count - [regex]::Matches($code, '[)\]}]').Count
            $goesOn = $open -gt 0 -or $trimmed.EndsWith('\') -or [bool]$state['Triple'] -or [bool]$state['Open']
            if ($atMargin) { $inBody = -not $goesOn -and $trimmed.EndsWith(':'); continue }
            if (-not $inBody -or $skip) { continue }
        }
        # C#: not directives, attributes or usings.
        if ($CSharp -and $trimmed -match '^(#|\[|using\b|namespace\b)') { continue }
        foreach ($m in [regex]::Matches($code, $pattern)) {
            # Hashes, seeds and masks are not the numbers a game's rules are made of.
            if ($m.Value -match '^\d{10,}$') { continue }
            $to = if ($m.Value -match '^\d+$') { [string]([long]$m.Value + 1) } else { $script:CodeSwaps[$m.Value] }
            [pscustomobject]@{ Line = $n + 1; Column = $m.Index; From = $m.Value; To = $to; Before = $line
                After = $line.Substring(0, $m.Index) + $to + $line.Substring($m.Index + $m.Length) }
        }
    }
}

# Whether the return or continue on this line is the last statement of a switch section: a case or the switch's end follows, or the
# braces of the section close, with or without braces of its own.
function Test-EndsSection([string[]]$Code, [int]$At) {
    $width = { param($Line) $Line.Length - $Line.TrimStart().Length }
    $next = $At + 1; while ($next -lt $Code.Count -and -not $Code[$next].Trim()) { $next++ }
    if ($next -ge $Code.Count) { return $false }
    if ($Code[$next] -match '^\s*(case\b|default\s*:)') { return $true }
    if ($Code[$next].Trim() -ne '}') { return $false }
    $indent = & $width $Code[$At]
    for ($i = $At - 1; $i -ge 0; $i--) {
        if (-not $Code[$i].Trim() -or (& $width $Code[$i]) -ge $indent) { continue }
        if ($Code[$i] -match '^\s*(case\b|default\s*:)') { return $true }
        if ($Code[$i].Trim() -ne '{') { return $false }
        $indent = (& $width $Code[$i]) + 1      # the line that opens these braces
    }
    return $false
}

# Bigger bugs: a statement taken out, and true for false. Same objects as Get-CodeSwaps, which the benchmark shares and which stays as it is.
function Get-CodeDrops([string]$Text, [bool]$CSharp) {
    $lines = $Text -split "`n"
    $state = @{ Block = $false; Triple = $null; Open = $null; Quotes = 3; Verbatim = $false }
    $cut = [System.Collections.Generic.HashSet[int]]::new()     # lines that end inside a string: without them the rest of it is no code
    $code = @(for ($i = 0; $i -lt $lines.Count; $i++) {
        Hide-CodeLiterals $lines[$i].TrimEnd("`r") $CSharp $state
        if ($state['Triple'] ?? $state['Open']) { [void]$cut.Add($i + 1) }
    })
    $new = { param($N, $Column, $From, $To) $line = $lines[$N - 1].TrimEnd("`r")
        [pscustomobject]@{ Line = $N; Column = $Column; From = $From; To = $To; Before = $line; After = $line.Substring(0, $Column) + $To + $line.Substring($Column + $From.Length) } }
    # A log line changes nothing a test should see.
    $log = '^(print(s|t|raw|err|_\w+)?|push_(error|warning)|assert|GD\.Print\w*|GD\.Push\w*|Debug\.\w+|Console\.\w+)\s*\(|^breakpoint\b'
    if ($CSharp) {
        # One whole statement on one line: a call, an assignment, ++ or --, return; or continue;, after a line that ended one.
        $before = ''
        # An out parameter needs a value, so its assignments stay.
        $outs = [System.Collections.Generic.HashSet[string]]::new([string[]]@([regex]::Matches($code -join "`n", '\bout\s+[\w.]+(?:<[^()]*?>)?[\[\],?]*\s+(\w+)\s*[,)]') | ForEach-Object { $_.Groups[1].Value }))
        $places = @(for ($i = 0; $i -lt $code.Count; $i++) {
            $trimmed = $code[$i].Trim()
            if (-not $trimmed) { continue }
            if ($before -match '[;{}]$' -and $trimmed -notmatch ';.*;|^\[|^\w+\s*\([^()]*\)\s*=>' -and $trimmed -match '^(?!(return|throw|await|using|yield|break|goto|new|else|case|if|for|foreach|while|switch|lock|do)\b)(this\.|base\.)?[\w.\[\]?!]+(\s*([-+*/|&^%]|<<|>>|\?\?)?=[^=>].*|\+\+|--|(<[\w<>, ]+>)?\(.*\)[^{}]*);$|^(return|continue);$') {
                # The return or continue that ends a switch section: without it the section falls through.
                if ($trimmed -match '^(return|continue);$' -and (Test-EndsSection $code $i)) { $before = $trimmed; continue }
                if ($trimmed -match '\bout\b' -or ($trimmed -match '^(\w+)\s*[^=!<>]?=[^=]' -and $outs.Contains($Matches[1]))) { $before = $trimmed; continue }
                [pscustomobject]@{ Line = $i + 1; Column = $code[$i].Length - $code[$i].TrimStart().Length } }
            $before = $trimmed
        })
    } else { $places = @(Get-GdStatements $Text) }
    foreach ($place in $places) {
        $statement = $code[$place.Line - 1].Substring($place.Column).Trim()
        $column = $code[$place.Line - 1].Length - $code[$place.Line - 1].Substring($place.Column).TrimStart().Length
        if ($statement -match $log) { continue }
        if (-not $CSharp) {
            # A declaration or a return with a value would not compile without; one that goes on below is left alone.
            if ($statement -match '^(var|const|pass|break)\b|\breturn\s+\S|;\s*(var|const)\b|[:\\,]$') { continue }
            if ($cut.Contains($place.Line) -or [regex]::Matches($statement, '[(\[{]').Count -ne [regex]::Matches($statement, '[)\]}]').Count) { continue }
            # An if on one line with an else or elif below it: those need it.
            if ($statement -match '^if\b' -and @($code | Select-Object -Skip $place.Line | Where-Object { $_.Trim() } | Select-Object -First 1) -match "^\s{$column}(else|elif)\b") { continue }
        }
        & $new $place.Line $column $lines[$place.Line - 1].Substring($column, $statement.Length) $(if ($CSharp) { ';' } else { 'pass' })
    }
    $bodies = [System.Collections.Generic.HashSet[int]]::new([int[]]@($places | ForEach-Object Line))
    for ($i = 0; $i -lt $code.Count; $i++) {
        if ($CSharp) { if ($code[$i] -match '^\s*(#|\[|using\b)|\bconst\b') { continue } } elseif (-not $bodies.Contains($i + 1)) { continue }
        foreach ($m in [regex]::Matches($code[$i], '(?<![\w.])(?<!\bwhile\s*\(?\s*)(true|false)(?![\w(]|\s*=>)')) { & $new ($i + 1) $m.Index $m.Value $(if ($m.Value -eq 'true') { 'false' } else { 'true' }) }
    }
}

# The text with one such place changed; its line endings stay as they are.
function Set-CodeSwap([string]$Text, $Swap) {
    $start = 0
    for ($n = 1; $n -lt $Swap.Line; $n++) { $start = $Text.IndexOf("`n", $start, [StringComparison]::Ordinal) + 1 }
    $at = $start + $Swap.Column
    return $Text.Substring(0, $at) + $Swap.To + $Text.Substring($at + $Swap.From.Length)
}

# The places in an order that is the same on every machine and every run, and that an edit elsewhere does not change: by a hash of
# the file, the line's text and the place in it. The first place of every line comes before any line's second, so a few bugs
# are spread out.
function Get-SwapOrder([object[]]$Swaps) {
    $seen = @{}
    $keyed = foreach ($swap in $Swaps) {
        $key = "$($swap.File)|$($swap.Before.Trim())|$($swap.Column - ($swap.Before.Length - $swap.Before.TrimStart().Length))|$($swap.To)"
        $repeat = [int]$seen[$key]; $seen[$key] = $repeat + 1
        $hash = [System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes("$key|$repeat"))
        [pscustomobject]@{ Swap = $swap; Hash = [System.Convert]::ToHexString($hash) }
    }
    $perLine = @{}
    $ranked = foreach ($item in @($keyed | Sort-Object Hash)) {
        $line = "$($item.Swap.File):$($item.Swap.Line)"
        $rank = [int]$perLine[$line]; $perLine[$line] = $rank + 1
        [pscustomobject]@{ Swap = $item.Swap; Hash = $item.Hash; Rank = $rank }
    }
    return @($ranked | Sort-Object Rank, Hash | ForEach-Object Swap)
}

# The commit a branch's own changes are counted from: where it left the default branch, or HEAD when there is no other branch to compare
# with (none found, or a shallow clone without that commit), so that only uncommitted changes count then. '' without a commit.
function Get-ChangeBase([string]$Root) {
    $head = (Invoke-TreeGit $Root @('rev-parse', '--verify', '-q', 'HEAD^{commit}')).Text.Trim()
    if (-not $head) { return '' }
    $remote = (Invoke-TreeGit $Root @('symbolic-ref', '-q', '--short', 'refs/remotes/origin/HEAD')).Text.Trim()
    foreach ($name in @($remote, 'origin/main', 'origin/master', 'main', 'master' | Where-Object { $_ })) {
        if ((Invoke-TreeGit $Root @('rev-parse', '--verify', '-q', "$name^{commit}")).Code -ne 0) { continue }
        $base = Invoke-TreeGit $Root @('merge-base', 'HEAD', $name)
        if ($base.Code -eq 0 -and $base.Text.Trim()) { return ($base.Text.Trim() -split '\s+')[0] }
        break
    }
    return $head
}

# The lines a branch and the uncommitted work changed since $Base, by path below the repository's root: a set of line numbers, or
# $null for a whole new file. $null instead of the table when git cannot say.
function Get-ChangedLines([string]$Root, [string]$Base) {
    $changed = @{}
    if ($Base) {
        $diff = Invoke-TreeGit $Root @('diff', '-U0', '--inter-hunk-context=0', '-M', '--no-color', '--no-ext-diff', '--no-textconv', '--src-prefix=a/', '--dst-prefix=b/', $Base, '--', '*.gd', '*.cs')
        if ($diff.Code -ne 0) { return $null }
        $file = ''; $skip = 0
        foreach ($line in ($diff.Text -split "`n")) {
            # The lines of a hunk are counted off, so that a changed line that reads "+++ b/x" is not taken for a header.
            if ($skip -gt 0 -and $line -match '^[-+]') { $skip--; continue }
            if ($line -match '^\+\+\+ (?:b/(?<path>.*?)\t?|/dev/null)\r?$') { $file = "$($Matches['path'])"; continue }
            # git quotes a path that holds a quote or a backslash.
            if ($line -match '^\+\+\+ "b/(?<path>.*)"\r?$') { $file = $Matches['path'] -replace '\\(["\\])', '$1'; continue }
            if ($line -match '^@@ -\d+(?:,(?<old>\d+))? \+(?<at>\d+)(?:,(?<new>\d+))? @@') {
                $old = if ($Matches['old']) { [int]$Matches['old'] } else { 1 }
                $new = if ($Matches['new']) { [int]$Matches['new'] } else { 1 }
                $at = [int]$Matches['at']; $skip = $old + $new
                if (-not $file) { continue }
                if (-not $changed.ContainsKey($file)) { $changed[$file] = [System.Collections.Generic.HashSet[int]]::new() }
                for ($n = $at; $n -lt $at + $new; $n++) { [void]$changed[$file].Add($n) }
            }
        }
    }
    # Files git does not know yet; without a first commit, the ones it was told to add too.
    $listed = Invoke-TreeGit $Root (@('ls-files', '-z', '-o', '--exclude-standard') + @(if (-not $Base) { '-c' }) + @('--', '*.gd', '*.cs'))
    if ($listed.Code -ne 0) { return $null }
    foreach ($path in @($listed.Text.Split([char]0) | Where-Object { $_ })) { $changed[$path] = $null }
    return $changed
}

# The C# test projects plain `dotnet test` runs without Godot (not gdUnit4 suites), each with the code files it builds from the projects
# it references: @{ Project; Files }.
function Get-PlainTestProjects([string]$Solution) {
    if (-not $Solution) { return }
    $byPath = @{}
    foreach ($csproj in @(Find-ProjectFiles -Root (Split-Path $Solution) -Filter '*.csproj')) { $byPath[$csproj.FullName] = [System.IO.File]::ReadAllText($csproj.FullName) }
    foreach ($path in @($byPath.Keys | Sort-Object)) {
        $text = $byPath[$path]
        if ($text -notmatch 'Microsoft\.NET\.Test\.Sdk' -or $text -match 'Godot\.NET\.Sdk|gdUnit4') { continue }
        $seen = [System.Collections.Generic.HashSet[string]]::new(); $queue = [System.Collections.Generic.Queue[string]]::new(); $queue.Enqueue($path)
        $files = [System.Collections.Generic.HashSet[string]]::new()
        while ($queue.Count -gt 0) {
            $project = $queue.Dequeue()
            if (-not $seen.Add($project) -or -not (Test-Path -LiteralPath $project -PathType Leaf)) { continue }
            $dir = Split-Path $project
            $xml = if ($byPath.ContainsKey($project)) { $byPath[$project] } else { [System.IO.File]::ReadAllText($project) }
            $resolve = { param($Include) [System.IO.Path]::GetFullPath([System.IO.Path]::Join($dir, ($Include -replace '\\', '/'))) }
            foreach ($m in [regex]::Matches($xml, '<ProjectReference\s[^>]*Include="(?<p>[^"$]+)"')) { $queue.Enqueue((& $resolve $m.Groups['p'].Value)) }
            # Code linked in from elsewhere, one file or a pattern (../game/rules/**/*.cs).
            foreach ($m in [regex]::Matches($xml, '<Compile\s[^>]*Include="(?<p>[^"$]+\.cs)"')) {
                foreach ($include in ($m.Groups['p'].Value -split ';')) {
                    $full = (& $resolve $include) -replace '\\', '/'
                    if ($full -notmatch '\*') { if (Test-Path -LiteralPath $full -PathType Leaf) { [void]$files.Add([System.IO.Path]::GetFullPath($full)) }; continue }
                    $from = $full.Substring(0, $full.IndexOf('*')); $from = $from.Substring(0, $from.LastIndexOf('/') + 1)
                    if (-not (Test-Path -LiteralPath $from -PathType Container)) { continue }
                    $like = '^' + ([regex]::Escape($full) -replace '\\\*\\\*/', '(.*/)?' -replace '\\\*', '[^/]*') + '$'
                    foreach ($file in @(Find-ProjectFiles -Root $from -Filter '*.cs')) { if (($file.FullName -replace '\\', '/') -match $like) { [void]$files.Add($file.FullName) } }
                }
            }
            if ($project -eq $path) { continue }
            # A project's own files, not those of a project in a folder below it.
            $nested = @($byPath.Keys | Where-Object { $_ -ne $project } | ForEach-Object { (Split-Path $_) + [System.IO.Path]::DirectorySeparatorChar } | Where-Object { $_.StartsWith($dir + [System.IO.Path]::DirectorySeparatorChar) -and $_.Length -gt $dir.Length + 1 })
            foreach ($file in @(Find-ProjectFiles -Root $dir -Filter '*.cs')) {
                if (@($nested | Where-Object { $file.FullName.StartsWith($_) }).Count -eq 0) { [void]$files.Add($file.FullName) }
            }
        }
        [pscustomobject]@{ Project = $path; Files = $files }
    }
}

# Whether a file is there; a link whose target is gone is not, though .NET's Exists says so on Linux.
function Test-ReadableFile([string]$Path) {
    $file = [System.IO.FileInfo]::new($Path)
    if (-not $file.Exists) { return $false }
    if (-not $file.LinkTarget) { return $true }
    try { $target = $file.ResolveLinkTarget($true); return $null -ne $target -and $target.Exists } catch [System.IO.IOException] { return $false }
}

# The files a throwaway copy needs, as paths below $Root: what git tracks, and, of the folders in $Dirs, what it does not ignore plus
# Godot's import cache and the add-ons (often ignored, as the kit installs GUT). Without git: all files of $Dirs but build output.
# A linked folder's files are listed as files, so the copy never leads back to the originals.
function Get-CopyFiles([string]$Root, [string[]]$Dirs, [bool]$UseGit, [string]$LeaveOut) {
    $files = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $relativeTo = { param($Path) [System.IO.Path]::GetRelativePath($Root, $Path) -replace '\\', '/' }
    $out = if ($LeaveOut) { "$(& $relativeTo $LeaveOut)/" } else { '' }
    $walk = {
        param([string]$Start)
        $stack = [System.Collections.Generic.Stack[object]]::new()
        $stack.Push(@($Start, @()))
        while ($stack.Count -gt 0) {
            $dir, $above = $stack.Pop()
            if (-not [System.IO.Directory]::Exists($dir)) { continue }
            $info = [System.IO.DirectoryInfo]::new($dir)
            $target = $info.ResolveLinkTarget($true)
            $real = if ($target) { $target.FullName } else { $info.FullName }
            if ($real -in $above) { continue }      # a link to a folder it is in
            # A link whose target is gone is listed too, and cannot be copied.
            foreach ($file in [System.IO.Directory]::GetFiles($dir)) { if (Test-ReadableFile $file) { [void]$files.Add((& $relativeTo $file)) } }
            foreach ($sub in [System.IO.Directory]::GetDirectories($dir)) {
                $name = [System.IO.Path]::GetFileName($sub)
                $inCache = $dir -match '[\\/]\.godot([\\/]|$)'
                if ($name -in '.git', '.vs', '.idea' -and -not $inCache) { continue }
                # What a build leaves beside a C# project. Elsewhere it is a folder of the game's, or an add-on's libraries.
                if ($name -in 'bin', 'obj' -and -not $inCache -and @([System.IO.Directory]::GetFiles($dir, '*.*proj')).Count) { continue }
                if (($name -eq 'obj' -and $inCache) -or $name -eq 'shader_cache') { continue }
                $stack.Push(@($sub, (@($above) + $real)))
            }
        }
    }
    if ($UseGit) {
        foreach ($listing in @(, @('ls-files', '-z', '-c')) + @(, (@('ls-files', '-z', '-o', '--exclude-standard', '--') + @($Dirs | ForEach-Object { & $relativeTo $_ })))) {
            $listed = Invoke-TreeGit $Root $listing
            if ($listed.Code -ne 0) { throw "git $($listing[0]) failed in $Root" }
            foreach ($path in @($listed.Text.Split([char]0) | Where-Object { $_ })) {
                $full = [System.IO.Path]::Join($Root, $path)
                # A submodule or a linked folder is one entry.
                if ([System.IO.Directory]::Exists($full)) { & $walk $full.TrimEnd('/') } elseif (Test-ReadableFile $full) { [void]$files.Add($path) }
            }
        }
        foreach ($dir in $Dirs) { foreach ($name in '.godot', 'addons') { & $walk (Join-Path $dir $name) } }
    } else { foreach ($dir in $Dirs) { & $walk $dir } }
    return @($files | Where-Object { -not $out -or -not $_.StartsWith($out, [StringComparison]::Ordinal) })
}

function Copy-PlantFile([string]$Root, [string]$Copy, [string]$Relative) {
    $to = [System.IO.Path]::Join($Copy, $Relative)
    [void][System.IO.Directory]::CreateDirectory([System.IO.Path]::GetDirectoryName($to))
    [System.IO.File]::Copy([System.IO.Path]::Join($Root, $Relative), $to, $true)
    [System.IO.File]::SetAttributes($to, [System.IO.FileAttributes]::Normal)     # a read-only file could not be restored
}

# Size and write time of each file in the copy, but the build output, which the next build renews.
function Get-CopyState([string]$Copy) {
    $state = @{}
    foreach ($file in [System.IO.DirectoryInfo]::new($Copy).EnumerateFiles('*', [System.IO.SearchOption]::AllDirectories)) {
        $relative = [System.IO.Path]::GetRelativePath($Copy, $file.FullName) -replace '\\', '/'
        if ($relative -match '(^|/)(bin|obj|\.godot/mono)/') { continue }
        $state[$relative] = "$($file.Length) $($file.LastWriteTimeUtc.Ticks)"
    }
    return $state
}

# Puts back what a planted bug did to the copy's own files: changed and deleted ones are copied again, new ones removed.
function Restore-PlantCopy([string]$Root, [string]$Copy, [hashtable]$Good, [string[]]$Volatile) {
    $now = if ([System.IO.Directory]::Exists($Copy)) { Get-CopyState $Copy } else { @{} }
    foreach ($relative in @($Good.Keys)) {
        if ($now[$relative] -eq $Good[$relative] -or $relative -in $Volatile) { continue }
        Copy-PlantFile $Root $Copy $relative
        $to = [System.IO.FileInfo]::new([System.IO.Path]::Join($Copy, $relative))
        $to.LastWriteTimeUtc = [datetime]::UtcNow      # newer than what was built from the spoilt one
        $to.Refresh()
        $Good[$relative] = "$($to.Length) $($to.LastWriteTimeUtc.Ticks)"
    }
    foreach ($relative in @($now.Keys)) { if (-not $Good.ContainsKey($relative) -and $relative -notin $Volatile) { Remove-Item -LiteralPath ([System.IO.Path]::Join($Copy, $relative)) -Force } }
}

# One run of the unit tests on the copy: Verdict ('ran', 'broken' or 'timedOut'), Failed (names of the tests that failed), Total, Code and Seconds.
# It gets a home, user:// and temp folder of its own, which go when it ends, and a time limit of its own.
function Invoke-PlantRun([string]$Kind, [string]$Target, [string]$Work, [string]$Filter, [int]$LimitSec) {
    $own = Join-Path $Work 'run'
    if (Test-Path -LiteralPath $own) { Remove-Item -LiteralPath $own -Recurse -Force }
    $results = Join-Path $own 'results'
    foreach ($dir in 'results', 'home', 'temp') { New-Item -ItemType Directory -Force (Join-Path $own $dir) | Out-Null }
    $ownHome = Join-Path $own 'home'; $temp = Join-Path $own 'temp'
    $environment = if ($IsWindows) { @{ APPDATA = $ownHome; LOCALAPPDATA = $ownHome; TEMP = $temp; TMP = $temp } } else {
        @{ HOME = $ownHome; XDG_DATA_HOME = "$ownHome/data"; XDG_CONFIG_HOME = "$ownHome/config"; XDG_CACHE_HOME = "$ownHome/cache"; TMPDIR = $temp } }
    $environment['DOTNET_NOLOGO'] = '1'; $environment['DOTNET_CLI_TELEMETRY_OPTOUT'] = '1'; $environment['DOTNET_GENERATE_ASPNET_CERTIFICATE'] = 'false'
    $watch = [System.Diagnostics.Stopwatch]::StartNew()
    $totals = New-TestTotals
    $log = Join-Path $own 'run.log'
    $verdict = 'ran'
    # What these runs print is about bugs that were planted: it stays out of the console and the run's log.
    $quiet = $script:QuietMode; $runLog = $script:RunLogPath
    $script:QuietMode = $true; $script:RunLogPath = $null
    try {
        if ($Kind -eq 'gut') {
            $code = Invoke-Logged $env:GODOT_BIN (Get-GutArguments $Target $results $Filter) $log -DoneLine '^Results saved to ' -Environment $environment -OwnLimitSec $LimitSec
            if ($code -eq 124 -and $script:LastLoggedRun.DoneSeen) { $code = 0 }
            if ($code -eq 124) { $verdict = 'timedOut' }
            elseif (@(Select-String -LiteralPath $log -Pattern 'SCRIPT ERROR: (Parse|Compile) Error' -List).Count) { $verdict = 'broken' }
            foreach ($file in @(Get-ChildItem -LiteralPath $results -File -Filter '*.xml')) { Read-JUnit $file.FullName $totals }
        } else {
            # Built first, in the usual environment (NuGet's folders), so a bug that does not compile is told from one a test noticed.
            $code = Invoke-Logged dotnet @('build', $Target, '-v', 'q', '--nologo') $log -Environment @{ MSBUILDDISABLENODEREUSE = '1' } -OwnLimitSec ([Math]::Max(300, $LimitSec))
            if ($code -ne 0) { $verdict = if ($code -eq 124) { 'timedOut' } else { 'broken' } }
            else {
                $arguments = @('test', $Target, '--no-build', '--results-directory', $results, '--logger', 'trx;LogFilePrefix=planted') + @(if ($Filter) { '--filter', $Filter })
                $code = Invoke-Logged dotnet $arguments $log -Environment $environment -OwnLimitSec $LimitSec
                if ($code -eq 124) { $verdict = 'timedOut' }
                else { foreach ($file in @(Get-ChildItem -LiteralPath $results -File -Filter '*.trx' -Recurse)) { Read-Trx $file.FullName $totals } }
            }
        }
    } finally { $script:QuietMode = $quiet; $script:RunLogPath = $runLog }
    $said = @(if ($verdict -eq 'broken') { Get-Content -LiteralPath $log | Where-Object { $_ -match '\berror\b' } | Select-Object -First 1 | ForEach-Object { $_.Trim() } })
    Remove-Item -LiteralPath $own -Recurse -Force -ErrorAction SilentlyContinue
    return [pscustomobject]@{ Verdict = $verdict; Failed = @($totals.Failures | ForEach-Object Name); Total = $totals.Total; Code = $code; Said = "$($said)"; Seconds = $watch.Elapsed.TotalSeconds }
}

# What a worker's runspace loads: it starts empty.
$script:PlantLibs = @(foreach ($name in 'Common', 'Setup', 'Detect', 'Report', 'Runners', 'WorkingTree', 'PlantedBugs') { Join-Path $PSScriptRoot "$name.ps1" })

# Plants the bugs of a queue one at a time in one copy; a worker of a parallel run has a copy of its own.
function Invoke-PlantWorker($One, $Queue) {
    $item = $null
    while ($Queue.TryDequeue([ref]$item)) {
        try {
            $swap = $item.Swap
            $path = [System.IO.Path]::Join($One.Copy, $swap.Relative)
            $bytes = [System.IO.File]::ReadAllBytes($path)
            $bom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
            [System.IO.File]::WriteAllText($path, (Set-CodeSwap ([System.IO.File]::ReadAllText($path)) $swap), [System.Text.UTF8Encoding]::new($bom))
            $verdict = 'missed'
            foreach ($run in @($swap.Runs | Where-Object { $One.Sound.ContainsKey($_) })) {
                $kind = if ($run -eq 'gut') { 'gut' } else { 'dotnet' }
                $limit = [int][Math]::Max(10, [Math]::Ceiling($One.Sound[$run].Seconds * 3))
                $result = Invoke-PlantRun $kind $One.Targets[$run] $One.Work $One.Filter $limit
                if ($result.Verdict -ne 'ran') { $verdict = $result.Verdict; break }
                # A test failed, all of which pass without the bug, or the run itself did (a crash leaves no results).
                $told = @($result.Failed | Where-Object { "$kind|$_" -notin $One.Excused })
                if ($told.Count -or $result.Total -eq 0 -or ($result.Code -ne 0 -and $result.Failed.Count -eq 0 -and $One.Sound[$run].Code -eq 0)) { $verdict = 'noticed'; break }
            }
            Restore-PlantCopy $One.Root $One.Copy $One.Good $One.Volatile
        } catch { $Queue.Enqueue($item); throw }      # another copy judges it
        [pscustomobject]@{ At = $item.At; Swap = $swap; Verdict = $verdict }
    }
}

# Worker $Number: its own copy (the first takes the one there is) and its own time of the unchanged tests, measured while the others
# run them too, which $Together waits for. Throws when it cannot take part.
function New-PlantWorker([int]$Number, $One, [string[]]$Files, $Queue, [System.Threading.Barrier]$Together) {
    $script:QuietMode = $true
    # A hashtable, read only here: a [pscustomobject] that several runspaces touch at once breaks now and then.
    $mine = @{}; foreach ($name in 'Root', 'Copy', 'Good', 'Volatile', 'Filter', 'Excused') { $mine[$name] = $One[$name] }
    $mine.Sound = @{}; $mine.Targets = @{}
    $mine.Work = Join-Path $One.Work "w$Number"
    try {
        if ($Number -gt 1) {
            $mine.Copy = Join-Path $mine.Work 'copy'
            foreach ($relative in $Files) { Copy-PlantFile $One.Root $mine.Copy $relative }
        }
    } catch { $Together.RemoveParticipant(); throw }
    [void]$Together.SignalAndWait([timespan]::FromMinutes(10))
    foreach ($run in @($One.Sound.Keys)) {
        $kind = if ($run -eq 'gut') { 'gut' } else { 'dotnet' }
        $mine.Targets[$run] = [System.IO.Path]::GetFullPath([System.IO.Path]::Join($mine.Copy, [System.IO.Path]::GetRelativePath($One.Copy, $One.Targets[$run])))
        $first = Invoke-PlantRun $kind $mine.Targets[$run] $mine.Work $One.Filter (Get-ProcessTimeout)
        $failing = @($first.Failed | Where-Object { "$kind|$_" -notin $One.Excused })
        if ($first.Verdict -ne 'ran' -or $first.Total -eq 0 -or $failing.Count) { throw "its unchanged tests did not pass ($(if ($failing.Count) { $failing[0] } else { $first.Verdict }))" }
        $mine.Sound[$run] = $first
    }
    if ($Number -gt 1) { $mine.Good = Get-CopyState $mine.Copy }
    Invoke-PlantWorker $mine $Queue
}

# The verdicts of a queue of bugs: { At, Swap, Verdict }, in the order they were done. A worker that fails takes only itself out, and
# what no worker judged is done in the first copy, one after another.
function Invoke-PlantQueue($One, [string[]]$Files, $Queue, [int]$Jobs) {
    if ($Jobs -gt 1) {
        $libs = $script:PlantLibs; $together = [System.Threading.Barrier]::new($Jobs)
        $answers = @(1..$Jobs | ForEach-Object -ThrottleLimit $Jobs -Parallel {
            Set-StrictMode -Version 3.0; $ErrorActionPreference = 'Stop'      # neither comes over from the caller
            $number = $_
            try {
                foreach ($lib in $using:libs) { . $lib }
                New-PlantWorker $number $using:One $using:Files $using:Queue $using:together
            } catch { [pscustomobject]@{ At = -1; Swap = $null; Verdict = "copy $number of $($using:Jobs) dropped out: $($_.Exception.Message)" } }
        })
        $together.Dispose()
        foreach ($answer in $answers) { if ($answer.At -lt 0) { Write-CiLog "Planted bugs: $($answer.Verdict)" } else { $answer } }
        if (-not $Queue.IsEmpty) { Restore-PlantCopy $One.Root $One.Copy $One.Good $One.Volatile }
    }
    Invoke-PlantWorker $One $Queue
}

$script:PortOpeners = '\.\s*(listen|create_server|CreateServer|Listen)\s*\(|\b(TcpListener|HttpListener|UdpClient|PacketPeerUDP|PacketPeerUdp|UDPServer|UdpServer)\b|\bnew Socket\('

# HYPERDOT_PLANT_JOBS, or 0 when it is not set.
function Get-PlantJobs {
    if (-not $env:HYPERDOT_PLANT_JOBS) { return 0 }
    $jobs = 0
    if (-not [int]::TryParse($env:HYPERDOT_PLANT_JOBS, [ref]$jobs) -or $jobs -lt 1) { Stop-GodotCi "HYPERDOT_PLANT_JOBS must be a whole number from 1: $env:HYPERDOT_PLANT_JOBS" 'invalid-arguments' }
    return $jobs
}

# test -PlantBugs: plants up to $Count bugs in a copy and returns the result's plantedBugs. `reason` is set, and nothing counts as
# checked, when no bug was planted.
# $Excused names tests whose failure says nothing ("<runner>|<name>"): those in quarantine, and those that passed only on a retry.
function New-PlantedBugsResult([string]$In) {
    return [ordered]@{ scope = $In; base = $null; candidates = 0; planted = 0; noticed = 0; missed = @(); timedOut = @(); broken = @(); leftOut = 0; seconds = 0.0; reason = $null; message = '' }
}
function Invoke-PlantedBugs($Info, [int]$Count, [string]$In, [string]$Filter, [string]$ResultsDir, [string[]]$Excused = @()) {
    $watch = [System.Diagnostics.Stopwatch]::StartNew()
    $doc = New-PlantedBugsResult $In
    $none = { param($Reason, $Message) $doc.reason = $Reason; $doc.message = "No bug was planted: $Message"; $doc.seconds = [math]::Round($watch.Elapsed.TotalSeconds, 1); return $doc }
    $project = [System.IO.Path]::GetFullPath($Info.ProjectDir)
    $gut = 'gut' -in $Info.Runners
    $testProjects = @(if ('dotnet' -in $Info.Runners) { Get-PlainTestProjects $Info.Solution })
    if (-not $gut -and $testProjects.Count -eq 0) { return & $none 'no-unit-tests' 'this run had no GUT tests and no plain .NET test project (gdUnit4 and GoDotTest suites are not covered)' }

    $place = Get-TreePlace $project
    # The project's own path and git's can differ by a link: the files are named as git names them.
    $codeDirs = @($project) + @(if ($testProjects.Count) { [System.IO.Path]::GetFullPath((Split-Path $Info.Solution)) })
    $root = if ($place) { [System.IO.Path]::GetFullPath($place.Root) } else { $codeDirs | Sort-Object Length | Select-Object -First 1 }
    if ($place) {
        $real = [System.IO.Path]::GetFullPath([System.IO.Path]::Join($root, $place.Prefix)).TrimEnd('/', '\')
        if (-not [string]::Equals($real, $project.TrimEnd('/', '\'), $(if ($IsWindows) { 'OrdinalIgnoreCase' } else { 'Ordinal' }))) {
            return & $none 'project-behind-link' "$project is reached through a link; run it on $real"
        }
    }
    $inRoot = { param($Path) $below = [System.IO.Path]::GetRelativePath($root, $Path) -replace '\\', '/'; $below -ne '..' -and -not $below.StartsWith('../') -and -not [System.IO.Path]::IsPathRooted($below) }
    foreach ($path in @($codeDirs) + @($testProjects | ForEach-Object Project)) {
        if (-not (& $inRoot $path)) { return & $none 'outside-root' "$path is outside $root, which is what the copy holds" }
    }

    # Which test runs reach a file: a GDScript one GUT, a C# one the .NET test projects that build it.
    $reach = [ordered]@{}
    if ($gut) { foreach ($file in @(Find-ProjectFiles -Root $project -Filter '*.gd')) { $reach[$file.FullName] = @('gut') } }
    foreach ($test in $testProjects) { foreach ($file in $test.Files) { $reach[$file] = @($reach[$file] | Where-Object { $_ }) + $test.Project } }
    $changed = $null
    if ($In -eq 'changed' -and $place) {
        $doc.base = Get-ChangeBase $root
        $changed = Get-ChangedLines $root $doc.base
        if ($null -eq $changed) { return & $none 'git-failed' 'git could not list the changed lines (-PlantIn all plants in all code)' }
        if (-not $doc.base) { $doc.base = $null }
    }
    $copied = [System.Collections.Generic.HashSet[string]]::new([string[]]@(Get-CopyFiles $root $codeDirs ([bool]$place) $(if (& $inRoot $ResultsDir) { $ResultsDir })), [StringComparer]::Ordinal)
    $swaps = [System.Collections.Generic.List[object]]::new()
    foreach ($file in @($reach.Keys)) {
        if (-not (& $inRoot $file)) { continue }
        $relative = [System.IO.Path]::GetRelativePath($root, $file) -replace '\\', '/'
        $lines = $null
        if (-not $copied.Contains($relative)) { continue }      # a script git ignores
        if ($null -ne $changed) { if (-not $changed.ContainsKey($relative)) { continue }; $lines = $changed[$relative] }
        $below = [System.IO.Path]::GetRelativePath($project, $file) -replace '\\', '/'
        if (-not (Test-PlantableFile $below $file)) { continue }
        $text = [System.IO.File]::ReadAllText($file); $csharp = $file -like '*.cs'
        foreach ($swap in @(Get-CodeSwaps $text $csharp) + @(Get-CodeDrops $text $csharp)) {
            if ($null -ne $lines -and -not $lines.Contains($swap.Line)) { continue }
            $swap | Add-Member -NotePropertyMembers @{ File = $below; Relative = $relative; Runs = $reach[$file] }
            $swaps.Add($swap)
        }
    }
    $doc.candidates = $swaps.Count
    if ($swaps.Count -eq 0) {
        if ($null -ne $changed) {
            $since = if ($doc.base) { "since $($doc.base.Substring(0, 7))" } else { 'in this repository without a commit' }
            return & $none 'nothing-changed' "no changed line (a submodule's are not seen) $since has a place for one, in code the GUT or plain .NET tests can reach (-PlantIn all plants in all of it)"
        }
        return & $none 'no-candidates' 'the code the GUT or plain .NET tests can reach has no place for one'
    }
    $ordered = @(Get-SwapOrder $swaps.ToArray())

    $work = Join-Path ([System.IO.Path]::GetTempPath()) "hyperdot-planted-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
    $copy = Join-Path $work 'copy'
    Write-CiLog "Planting $([Math]::Min($Count, $swaps.Count)) of $($swaps.Count) possible bugs, one at a time, in a copy of $root"
    try {
        foreach ($relative in $copied) { Copy-PlantFile $root $copy $relative }
        $before = Get-CopyState $copy
        # Each test run on the unchanged copy first. One that finds no test (a project the -Filter leaves out) judges no bug, so the bugs only
        # it reaches make way for others.
        $targets = @{}; $sound = @{}; $empty = [System.Collections.Generic.HashSet[string]]::new()
        do {
            $ordered = @($ordered | Where-Object { @($_.Runs | Where-Object { -not $empty.Contains($_) }).Count })
            $chosen = @($ordered | Select-Object -First $Count)
            $next = @($chosen | ForEach-Object Runs | Select-Object -Unique | Where-Object { -not $sound.ContainsKey($_) -and -not $empty.Contains($_) })
            foreach ($run in $next) {
                $targets[$run] = [System.IO.Path]::GetFullPath([System.IO.Path]::Join($copy, [System.IO.Path]::GetRelativePath($root, $(if ($run -eq 'gut') { $project } else { $run }))))
                $first = Invoke-PlantRun $(if ($run -eq 'gut') { 'gut' } else { 'dotnet' }) $targets[$run] $work $Filter (Get-ProcessTimeout)
                $failing = @($first.Failed | Where-Object { "$(if ($run -eq 'gut') { 'gut' } else { 'dotnet' })|$_" -notin $Excused })
                if ($first.Verdict -eq 'ran' -and $failing.Count) {
                    return & $none 'copy-does-not-run' "$($failing.Count) test(s) fail on an unchanged copy of the game ($(@($failing | Select-Object -First 3) -join ', ')); files git ignores are not in it, but for .godot and addons"
                }
                if ($first.Verdict -ne 'ran') {
                    $what = if ($run -eq 'gut') { 'the GUT tests' } else { [System.IO.Path]::GetFileName($run) }
                    return & $none 'copy-does-not-run' "$what did not run on an unchanged copy of the game ($(if ($first.Said) { $first.Said } else { $first.Verdict })); files git ignores are not in it, but for .godot and addons"
                }
                if ($first.Total -eq 0) { [void]$empty.Add($run) } else { $sound[$run] = $first }
            }
        } while ($next.Count -gt 0)
        $doc.candidates = $ordered.Count
        if ($chosen.Count -eq 0) { return & $none 'copy-does-not-run' 'the tests ran, but none of them on an unchanged copy of the game; files git ignores are not in it, but for .godot and addons' }
        # A file the tests themselves write is not put back after each bug.
        $good = Get-CopyState $copy
        $volatile = @($good.Keys | Where-Object { $before[$_] -ne $good[$_] })
        $missed = [System.Collections.Generic.List[object]]::new(); $timedOut = [System.Collections.Generic.List[object]]::new(); $broken = [System.Collections.Generic.List[object]]::new()
        # Half the processor's cores, four copies at most. HYPERDOT_PLANT_JOBS=1 is for tests that cannot run beside themselves (a fixed port).
        $jobs = Get-PlantJobs
        if (-not $jobs) {
            $jobs = [Math]::Clamp([int][Math]::Floor([Environment]::ProcessorCount / 2), 1, 4)
            # Two copies that open one port fail each other's tests, and that would read as a bug noticed.
            $opens = if ($jobs -gt 1) { $copied | Where-Object { $_ -match '\.(gd|cs)$' -and $_ -notmatch '(^|/)addons/' -and [System.IO.File]::ReadAllText([System.IO.Path]::Join($copy, $_)) -cmatch $script:PortOpeners } | Select-Object -First 1 }
            if ($opens) { $jobs = 1; Write-CiLog "Planted bugs: one copy at a time, because $opens opens a port, which two copies cannot share (HYPERDOT_PLANT_JOBS overrides)" }
        }
        $jobs = [Math]::Min($jobs, $chosen.Count)
        $one = @{ Root = $root; Copy = $copy; Work = $work; Good = $good; Volatile = $volatile; Targets = $targets; Sound = $sound; Filter = $Filter; Excused = $Excused }
        $queue = [System.Collections.Concurrent.ConcurrentQueue[object]]::new([object[]]@(for ($k = 0; $k -lt $chosen.Count; $k++) { [pscustomobject]@{ At = $k; Swap = $chosen[$k] } }))
        $results = @(Invoke-PlantQueue $one ([string[]]@($copied)) $queue $jobs)
        foreach ($result in @($results | Sort-Object At)) {
            $doc.planted++; $swap = $result.Swap
            $entry = [ordered]@{ file = $swap.File; line = $swap.Line; from = $swap.From; to = $swap.To; code = $swap.Before.Trim() }
            switch ($result.Verdict) { 'noticed' { $doc.noticed++ } 'missed' { $missed.Add($entry) } 'timedOut' { $timedOut.Add($entry) } 'broken' { $broken.Add($entry) } }
        }
        $doc.missed = $missed.ToArray(); $doc.timedOut = $timedOut.ToArray(); $doc.broken = $broken.ToArray()
    } finally {
        if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
    }
    $doc.leftOut = $doc.candidates - $doc.planted
    $doc.seconds = [math]::Round($watch.Elapsed.TotalSeconds, 1)
    $doc.message = "Planted $($doc.planted) bug(s), one at a time, in a copy: the tests noticed $($doc.noticed) and missed $($doc.missed.Count)" +
        $(if ($doc.timedOut.Count) { ", $($doc.timedOut.Count) ran into the time limit" }) + $(if ($doc.broken.Count) { ", $($doc.broken.Count) did not compile" }) +
        $(if ($doc.leftOut) { "; $($doc.leftOut) more place(s) not tried" })
    return $doc
}

# Runs it, prints the outcome, adds it to summary.md and the JSON. A failure to plant is a warning too: the tests themselves passed.
function Invoke-PlantedBugsReport($Info, [int]$Count, [string]$In, [string]$Filter, [string]$ResultsDir, [string[]]$Excused = @()) {
    try { $doc = Invoke-PlantedBugs $Info $Count $In $Filter $ResultsDir $Excused }
    catch { $doc = New-PlantedBugsResult $In; $doc.reason = 'failed'; $doc.message = "Planting bugs failed: $($_.Exception.Message)" }
    Set-JsonField plantedBugs $doc
    Write-CiLog $doc.message
    $lines = @(foreach ($miss in $doc.missed) { "$($miss.file):$($miss.line) ``$($miss.from)`` changed to ``$($miss.to)`` in ``$($miss.code)``" })
    foreach ($line in $lines) { Write-CiLog "WARNING: no test noticed: $line" }
    $summary = Join-Path $ResultsDir 'summary.md'
    if (Test-Path -LiteralPath $summary) {
        Add-Content -LiteralPath $summary -Encoding utf8 -Value (@('', '## Planted bugs', '', "$($doc.message).") + @(if ($lines.Count) { ''; $lines | ForEach-Object { "- $_" } }))
    }
}
