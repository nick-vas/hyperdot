# Where the statements of a GDScript start: for planted bugs that take one out (PlantedBugs.ps1) and for line coverage (GdCoverage.ps1).
# Hide-CodeLiterals, which blanks strings and comments, is in PlantedBugs.ps1.

# The statements of a script: Line (from 1) and Column, where a mark goes in front of them.
function Get-GdStatements([string]$Text) {
    $lines = $Text -split "`n"
    $state = @{ Block = $false; Triple = $null; Open = $null; Quotes = 3; Verbatim = $false }
    $stack = [System.Collections.Generic.Stack[object]]::new()   # Indent, Kind: func, match, class or other
    $pending = $null; $open = 0; $goesOn = $false
    for ($n = 0; $n -lt $lines.Count; $n++) {
        $inString = [bool]($state['Triple'] ?? $state['Open'])
        $code = Hide-CodeLiterals $lines[$n].TrimEnd("`r") $false $state
        $trimmed = $code.Trim()
        if (-not $trimmed) { continue }
        $first = -not $goesOn -and -not $inString
        if ($first) { $open = 0 }
        $open += [regex]::Matches($code, '[(\[{]').Count - [regex]::Matches($code, '[)\]}]').Count
        $goesOn = $open -gt 0 -or $trimmed.EndsWith('\') -or [bool]($state['Triple'] ?? $state['Open'])
        if (-not $first) { if (-not $goesOn -and $trimmed.EndsWith(':') -and $pending) { $pending.Opens = $true }; continue }
        $indent = $code.Length - $code.TrimStart().Length
        while ($stack.Count -and $stack.Peek().Indent -ge $indent) { [void]$stack.Pop() }
        if ($pending -and $indent -gt $pending.Indent) { $stack.Push($pending) }
        $pending = $null
        $inside = if ($stack.Count) { $stack.Peek().Kind } else { 'class' }
        $kind = if ($inside -eq 'class') {
            if ($trimmed -match '^(@\w+(\(.*?\))?\s+)*(static\s+)?func\b|^set\s*\(|^get\s*(\(\s*\))?\s*:') { 'func' }
            elseif ($trimmed -match '^(@\w+\s+)*class\b') { 'class' }
            elseif ($trimmed -match '^(@\w+(\(.*?\))?\s*)*(static\s+)?var\b') { 'class' }   # a property's set and get below it
            else { 'other' }
        } elseif ($inside -eq 'match') { 'func' } elseif ($trimmed -match '^match\b') { 'match' } else { $inside }
        $pending = [pscustomobject]@{ Indent = $indent; Kind = $kind; Opens = $false }
        if ($inside -eq 'class' -and $kind -eq 'func') {
            # A body on the header's own line starts after the colon that no bracket holds.
            $depth = 0
            for ($i = $indent; $i -lt $code.Length; $i++) {
                if ($code[$i] -in '(', '[', '{') { $depth++ } elseif ($code[$i] -in ')', ']', '}') { $depth-- } elseif ($code[$i] -eq ':' -and $depth -eq 0) { break }
            }
            if ($i -lt $code.Length -and $code.Substring($i + 1).Trim()) { [pscustomobject]@{ Line = $n + 1; Column = $i + 1 } }
        }
        if ($inside -ne 'func' -or $trimmed -match '^(else\b|elif\b|@)') { continue }
        [pscustomobject]@{ Line = $n + 1; Column = $indent }
    }
}
