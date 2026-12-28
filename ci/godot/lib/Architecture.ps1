# The `architecture` runner: a static scan of the project's scripts for structures that make Godot games hard to change or
# slow, without running Godot. Every rule is a warning unless architecture.json in the project says otherwise:
#   { "rules": { "parent-path": "error", "per-frame-alloc": "off" }, "maxAutoloads": 6, "simulation": ["sim", "src/Rules"] }
# "simulation" lists the folders (res:// relative, or globs) whose code must give the same result on every machine and run
# (lockstep, rollback, replays); nondeterministic-sim checks only those. "colourOwner" lists the files that may write colour
# literals (colour-literal, on with art.json or this list). "maxFunctionLines" is the size above which status counts a function
# as oversized (Structure.ps1); no rule here reads it.
# Warnings are reported but never fail the run; errors fail it.

$script:ArchitectureRules = [ordered]@{
    'parent-path'            = 'Reaches two or more levels up the scene tree; pass the dependency in, or signal up (patterns: Observer)'
    'ui-mutates-state'       = 'A UI script changes game state in an autoload; send an intent the game handles instead'
    'per-frame-lookup'       = 'Looks up nodes every frame; find them once in _Ready and keep the reference'
    'per-frame-alloc'        = 'Allocates every frame (collections, action names as string literals, interpolated strings, LINQ); this feeds the garbage collector (performance)'
    'event-not-unsubscribed' = 'Subscribes to an autoload''s event without unsubscribing; the autoload outlives this node and keeps calling it'
    'too-many-autoloads'     = 'Many autoloads become hidden global state; group state in one autoload or pass dependencies in (patterns: Singleton)'
    'audio-on-master'        = 'Plays on the Master bus, out of reach of the music, voice and effects volume settings; set its Bus (game-audio)'
    'enet-server-channels'   = 'Passes a channel count to ENet''s create_server: Godot 4.7 and older use it as the server''s incoming bandwidth limit in bytes per second, so every client stalls (4.8 fixed it); pass only the port and the client limit (multiplayer)'
    'untrusted-load'         = 'Loads a Godot resource from user://, where players, mods and downloads put files: a .tres or .tscn there runs any script embedded in it; read saves and mod data as JSON or plain files instead (saves, modding)'
    'steam-removed-api'      = 'Calls a Steamworks function that SDK 1.65 removed or deprecated: IsSteamRunningOnSteamDeck (choose defaults with GetSteamHardwareDefaultConfig) or RequestCurrentStats (Steam loads stats before launch) (steam)'
    'steam-env-dotnet'       = 'Sets a Steam variable with .NET''s Environment.SetEnvironmentVariable, which the native Steam API never sees on Linux and macOS; use Godot''s OS.SetEnvironment (steam)'
    'culture-parse'          = 'Parses a number without CultureInfo.InvariantCulture: on a German or French system "0.5" reads as 5 or throws, and CI machines never show it (game-data)'
    'nondeterministic-sim'   = 'Simulation code (architecture.json "simulation") that can give a different result on another machine or run, so lockstep, rollback and replays drift (determinism)'
    'colour-literal'         = 'A colour written as a literal outside the files that own colour (architecture.json "colourOwner", and the Palette classes the palette command writes): colours spread through code drift from docs/STYLE.md, and a later grade or preset fights them (look)'
    'frame-dependent-lerp'   = 'Moves a fixed fraction of the way to its target every frame, so it converges faster at higher frame rates and ignores time scale; use 1 - Mathf.Exp(-rate * delta) as the weight (math)'
}

# A rule's revision, 1 unless it is listed here. Raise it when a change to the scan makes the rule find more or less in the same
# code: status then leaves the rule out of its comparison with an older plan/structure.json (Structure.ps1) instead of calling
# the kit's change the game's decay. tests/Test-Structure.ps1 asks for this when the scan changes.
$script:ArchitectureRevisions = @{ 'nondeterministic-sim' = 2 }

# Godot's Control family, for spotting UI scripts by what they extend.
$script:UiBaseTypes = 'Control|Container|BoxContainer|HBoxContainer|VBoxContainer|GridContainer|MarginContainer|CenterContainer|' +
    'PanelContainer|ScrollContainer|TabContainer|FlowContainer|Panel|Button|BaseButton|CheckBox|CheckButton|OptionButton|' +
    'MenuButton|TextureButton|LinkButton|Label|RichTextLabel|LineEdit|TextEdit|TextureRect|ColorRect|NinePatchRect|' +
    'ProgressBar|TextureProgressBar|Slider|HSlider|VSlider|SpinBox|ItemList|Tree|CanvasLayer'

# A folder, file or glob of architecture.json relative to the project: without res://, ./ and slashes around it; '' for the
# project folder itself.
function ConvertTo-ProjectPath([string]$Path) {
    return ($Path.Trim() -replace '^res://', '' -replace '\\', '/' -replace '^(\.?/+)+', '' -replace '^\.$', '').Trim('/')
}

function Get-ArchitectureConfig([string]$ProjectDir) {
    $config = [ordered]@{ maxAutoloads = 8; rules = [ordered]@{}; simulation = @(); colourOwner = @(); maxFunctionLines = 50 }
    foreach ($rule in $script:ArchitectureRules.Keys) { $config.rules[$rule] = 'warning' }
    # colour-literal is for games that keep their colours in one place: on with art.json or a colourOwner list, else off.
    if (-not (Test-Path -LiteralPath (Join-Path $ProjectDir 'art.json'))) { $config.rules['colour-literal'] = 'off' }
    $file = Join-Path $ProjectDir 'architecture.json'
    if (Test-Path -LiteralPath $file) {
        try { $custom = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json -AsHashtable }
        catch { Stop-GodotCi "architecture.json is not valid JSON: $($_.Exception.Message)" 'invalid-arguments' }
        if ($custom -isnot [System.Collections.IDictionary]) { Stop-GodotCi 'architecture.json must be an object with settings such as "rules"' 'invalid-arguments' }
        Remove-CommentKeys $custom
        foreach ($key in @($custom.Keys)) {
            if ($key -cnotin @($config.Keys)) { Stop-GodotCi "architecture.json: unknown setting '$key' (settings: $($config.Keys -join ', ')); start a comment's key with `$" 'invalid-arguments' }
        }
        if ($custom.Contains('maxAutoloads')) { $config.maxAutoloads = ConvertTo-SettingNumber $custom.maxAutoloads 'architecture.json' 'maxAutoloads' }
        if ($custom.Contains('maxFunctionLines')) { $config.maxFunctionLines = ConvertTo-SettingNumber $custom.maxFunctionLines 'architecture.json' 'maxFunctionLines' }
        if ($custom.Contains('colourOwner')) {
            $config.colourOwner = @($custom.colourOwner | ForEach-Object { ConvertTo-ProjectPath "$_" } | Where-Object { $_ })
            if ($config.rules['colour-literal'] -eq 'off') { $config.rules['colour-literal'] = 'warning' }
        }
        # "res://" alone names no folder, and dropping it would leave nondeterministic-sim with nothing to check.
        if ($custom.Contains('simulation') -and @($custom.simulation | Where-Object { -not (ConvertTo-ProjectPath "$_") }).Count) {
            Stop-GodotCi 'architecture.json: "simulation" has an entry that names no folder; name folders (sim) or globs (* for every script)' 'invalid-arguments'
        }
        if ($custom.Contains('simulation')) { $config.simulation = @($custom.simulation | ForEach-Object { ConvertTo-ProjectPath "$_" }) }
        if ($custom.Contains('rules')) {
            if ($custom.rules -isnot [System.Collections.IDictionary]) { Stop-GodotCi 'architecture.json: "rules" must be an object: { "<rule>": "warning", "error" or "off" }' 'invalid-arguments' }
            Remove-CommentKeys $custom.rules
            foreach ($rule in $custom.rules.Keys) {
                if (-not $script:ArchitectureRules.Contains($rule)) { Stop-GodotCi "architecture.json: unknown rule '$rule' (rules: $($script:ArchitectureRules.Keys -join ', '))" 'invalid-arguments' }
                if ($custom.rules[$rule] -notin 'warning', 'error', 'off') { Stop-GodotCi "architecture.json: rule '$rule' must be warning, error or off" 'invalid-arguments' }
                $config.rules[$rule] = $custom.rules[$rule]
            }
        }
    }
    return $config
}

# What is text rather than code in a script: comments (c), strings (s) and C#'s interpolated strings (i), whose holes are
# code. A GDScript string may go on over several lines. In a hole, braces balance and strings are skipped.
$script:CsHole = '(?>[^{}"]|"(?:\\.|[^"\\\n])*"|(?<o>\{)|(?<-o>\}))*(?(o)(?!))'
$script:GdTextPattern = [regex]::new('(?<c>#[^\n]*)|(?<s>"""[\s\S]*?"""|\x27\x27\x27[\s\S]*?\x27\x27\x27|"(?:\\[\s\S]|[^"\\])*"|\x27(?:\\[\s\S]|[^\x27\\])*\x27)')
$script:CsTextPattern = [regex]::new('(?<c>//[^\n]*|/\*[\s\S]*?(?:\*/|\z))|' +
    "(?<i>\`$+(?<q>`"{3,})[\s\S]*?\k<q>|(?:\`$@|@\`$)`"(?:`"`"|\{\{|\{$script:CsHole\}|[^`"{])*`"|\`$`"(?:\\.|\{\{|\{$script:CsHole\}|[^`"\\\n{])*`")|" +
    '(?<s>(?<r>"{3,})[\s\S]*?\k<r>|@"(?:""|[^"])*"|"(?:\\.|[^"\\\n])*"|\x27(?:\\[^\x27\n]+|\\\x27|[^\x27\\\n])\x27)')

# A script without its comments and, unless -KeepStrings, with every string emptied (the code in the holes of an
# interpolated string stays). Line breaks are kept, so line N of the result is line N of the script.
function Get-ScriptCode([string]$Text, [bool]$IsCSharp, [switch]$KeepStrings) {
    $pattern = if ($IsCSharp) { $script:CsTextPattern } else { $script:GdTextPattern }
    return $pattern.Replace($Text, {
        param($m)
        $isComment = $m.Groups['c'].Success
        if ($KeepStrings -and -not $isComment) { return $m.Value }
        $inside = [System.Text.StringBuilder]::new()
        $from = 0
        if ($m.Groups['i'].Success) {
            # In a raw string as many braces open a hole as it has "$"; in the others "{{" is a brace.
            $dollars = if ($m.Groups['q'].Success) { $m.Value.IndexOf('"') } else { 1 }
            $escaped = if ($m.Groups['q'].Success) { '' } else { '\{\{|' }
            foreach ($hole in [regex]::Matches($m.Value, "$escaped\{{$dollars}(?!\{)(?<h>$script:CsHole)\}{$dollars}")) {
                if (-not $hole.Groups['h'].Success) { continue }
                [void]$inside.Append("`n" * ($m.Value.Substring($from, $hole.Index - $from).Split("`n").Count - 1))
                [void]$inside.Append("($(Get-ScriptCode $hole.Groups['h'].Value $true))")
                $from = $hole.Index + $hole.Length
            }
        }
        [void]$inside.Append("`n" * ($m.Value.Substring($from).Split("`n").Count - 1))
        if ($isComment) { return " $inside" }
        # The last line of a string of several is indented, so that Get-PerFrameLines does not take it for the end of a body.
        return "`"$inside$(if ($m.Value.Contains("`n")) { "`t" * 20 })`""
    })
}

# The lines (0-based) of a GDScript file that look up a scene-unique node (%Name). The same sign is the modulo and the format
# operator after a value (i %count, "%d" %score), so it counts only where a value can start.
function Get-UniqueNodeLines([string]$Code) {
    $found = [System.Collections.Generic.HashSet[int]]::new()
    if ($Code -notmatch '%["\w]') { return , $found }
    $open = [System.Collections.Generic.Stack[int]]::new()
    $line = 0; $at = 0
    foreach ($m in [regex]::Matches($Code, '[(\[{]|[)\]}]|\n|%(?=["\w])')) {
        switch -Regex ($m.Value) {
            '\n' { $line++; break }
            '[(\[{]' { $open.Push($m.Index); break }
            '[)\]}]' { if ($open.Count) { [void]$open.Pop() }; break }
            '%' {
                # Back to what stands before it. A line break ends the expression, except after a "\" or in open brackets,
                # and there it does when it is in the body of a lambda.
                $at = $m.Index - 1; $broken = $false
                while ($at -ge 0) {
                    if ($Code[$at] -eq "`n") { if ($at -gt 0 -and $Code[$at - 1] -eq '\') { $at-- } else { $broken = $true } }
                    elseif (-not [char]::IsWhiteSpace($Code[$at])) { break }
                    $at--
                }
                $start = [Math]::Max(0, $at - 11)
                $afterValue = $at -ge 0 -and $Code.Substring($start, $at + 1 - $start) -cmatch '[\w)\]}"]\z(?<!(?<!\w)(return|if|elif|while|in|and|or|not|await|else|match|when|assert))'
                if ($broken -and $afterValue) {
                    $afterValue = $open.Count -gt 0 -and $Code.Substring($open.Peek(), $m.Index - $open.Peek()) -cnotmatch '\bfunc\b[^\n]*:[ \t]*\n'
                }
                if (-not $afterValue) { [void]$found.Add($line) }
            }
        }
    }
    return , $found
}

# Line numbers (1-based) of the bodies of _Process/_PhysicsProcess (C#) or _process/_physics_process (GDScript);
# with -IdleOnly, of _Process/_process alone (the one that runs once per rendered frame). $Lines come from Get-ScriptCode, so
# a brace in a string and a comment at the left margin do not end a body.
function Get-PerFrameLines([string[]]$Lines, [bool]$IsCSharp, [bool]$IdleOnly = $false) {
    $inside = [System.Collections.Generic.HashSet[int]]::new()
    $csharpName = if ($IdleOnly) { '_Process' } else { '_(Process|PhysicsProcess)' }
    $gdName = if ($IdleOnly) { '_process' } else { '_(physics_)?process' }
    for ($i = 0; $i -lt $Lines.Count; $i++) {
        if ($IsCSharp) {
            if ($Lines[$i] -notmatch "\bvoid\s+$csharpName\s*\(") { continue }
            $depth = 0; $opened = $false
            for ($j = $i; $j -lt $Lines.Count; $j++) {
                $code = $Lines[$j]
                foreach ($ch in $code.ToCharArray()) {
                    if ($ch -eq '{') { $depth++; $opened = $true } elseif ($ch -eq '}') { $depth-- }
                }
                if ($j -gt $i -or $code -match '=>|\{\s*[^\s}]') { [void]$inside.Add($j + 1) }
                if (($opened -and $depth -le 0) -or (-not $opened -and $code -match '=>.*;\s*$')) { break }
            }
        } else {
            if ($Lines[$i] -notmatch "^(?<indent>\s*)func\s+$gdName\s*\(") { continue }
            $indent = $Matches.indent.Length
            if ($Lines[$i] -match '\)\s*(->\s*\w+\s*)?:\s*\S') { [void]$inside.Add($i + 1) }   # a body on the same line
            for ($j = $i + 1; $j -lt $Lines.Count; $j++) {
                if ($Lines[$j].Trim() -eq '') { continue }
                if (($Lines[$j].Length - $Lines[$j].TrimStart().Length) -le $indent) { break }
                [void]$inside.Add($j + 1)
            }
        }
    }
    return , $inside   # the comma keeps an empty set from unrolling to $null
}

# The top-level arguments of the call whose "(" is at $Open, or $null when it does not close on this line.
function Get-CallArguments([string]$Code, [int]$Open) {
    $list = [System.Collections.Generic.List[string]]::new()
    $depth = 0; $start = $Open + 1; $quote = $null
    for ($k = $Open; $k -lt $Code.Length; $k++) {
        $ch = $Code[$k]
        if ($quote) { if ($ch -eq '\') { $k++ } elseif ($ch -eq $quote) { $quote = $null }; continue }
        if ($ch -eq '"' -or $ch -eq "'") { $quote = $ch }
        elseif ($ch -in '(', '[', '{') { $depth++ }
        elseif ($ch -in ')', ']', '}') {
            $depth--
            if ($depth -eq 0) { $list.Add($Code.Substring($start, $k - $start).Trim()); return , $list }
        } elseif ($ch -eq ',' -and $depth -eq 1) { $list.Add($Code.Substring($start, $k - $start).Trim()); $start = $k + 1 }
    }
    return $null
}

# True when a lerp weight depends on the frame time: it names delta (or dt), or is a variable the script assigns from it
# (`var w := 1.0 - exp(-rate * delta)` on an earlier line).
function Test-DeltaWeight([string]$Weight, [string]$Text) {
    $deltaPattern = '(?i:delta|\bdt\b)'
    if ($Weight -match $deltaPattern) { return $true }
    foreach ($id in @([regex]::Matches($Weight, '(?<![\w.])[A-Za-z_]\w*') | ForEach-Object Value | Sort-Object -Unique)) {
        if ($Text -match "(?m)(?<![\w.])$id\s*(:\s*[\w.<>\[\]]+\s*)?(:=|=>|[-+*/]?=(?!=))[^\n]*?$deltaPattern") { return $true }
    }
    return $false
}

# A lerp of a value toward a target by a fixed weight, assigned back to the same value, on one line:
#   C#: Position = Position.Lerp(target, 0.1f); x = Mathf.Lerp(x, target, 0.1f); x += (target - x) * 0.1f;
#   GDScript: position = position.lerp(target, 0.1); x = lerp(x, target, 0.1) (or lerpf, lerp_angle, slerp).
# Returns the line, or $null. A lerp between two other values (a blend, or a tween's progress) is not flagged.
function Find-FrameDependentLerp([string]$Line, [string]$Text, [bool]$IsCSharp) {
    $code = if ($IsCSharp) { $Line -replace '\s*//.*$', '' } else { $Line -replace '\s*#.*$', '' }
    $assign = [regex]::Match($code, '^\s*(?<lhs>[A-Za-z_][\w.]*)\s*(?<op>\+?=)(?!=)')
    if (-not $assign.Success) { return $null }
    $lhs = $assign.Groups['lhs'].Value -replace '^(this|self)\.', ''
    $isSelf = { param($from) $from = $from.Trim() -replace '^(this|self)\.', ''; $from -ceq $lhs -or $from.StartsWith("$lhs.") }

    if ($assign.Groups['op'].Value -eq '+=') {
        # The asymptotic average written out: x += (target - x) * k, or x += k * (target - x).
        $rest = $code.Substring($assign.Length).Trim().TrimEnd(';')
        $esc = [regex]::Escape($assign.Groups['lhs'].Value)
        $average = [regex]::Match($rest, "^\(\s*[^()]+?-\s*$esc\s*\)\s*\*\s*(?<w>.+)$|^(?<w>[^()]+?)\s*\*\s*\(\s*[^()]+?-\s*$esc\s*\)$")
        if ($average.Success -and -not (Test-DeltaWeight $average.Groups['w'].Value $Text)) { return $Line.Trim() }
        return $null
    }
    $names = if ($IsCSharp) { '(?-i:Lerp|LerpAngle|Slerp|InterpolateWith)' } else { '(?-i:lerp|lerpf|lerp_angle|slerp|interpolate_with)' }
    foreach ($m in [regex]::Matches($code, "(?:(?<recv>[A-Za-z_][\w.]*)\.)?(?<![\w])$names\s*\(")) {
        $callArgs = Get-CallArguments $code ($m.Index + $m.Length - 1)
        if ($null -eq $callArgs) { continue }
        # Three arguments: the static form (Mathf.Lerp, lerp, Vector2.Lerp), from first. Two: the method form, from the receiver.
        $from = if ($callArgs.Count -eq 3) { $callArgs[0] } elseif ($callArgs.Count -eq 2 -and $m.Groups['recv'].Success) { $m.Groups['recv'].Value } else { $null }
        if ($null -eq $from -or -not (& $isSelf $from)) { continue }
        if (-not (Test-DeltaWeight $callArgs[$callArgs.Count - 1] $Text)) { return $Line.Trim() }
    }
    return $null
}

# What makes simulation code differ between machines or runs (determinism, docs/determinism.md), as the problem to
# report, or $null. $Collections are the names this file declares as Dictionary or HashSet. rand_from_seed and
# GD.RandFromSeed are not reported: they read and move no generator, and the same seed gave the same number in two
# processes (4.8.0).
$script:SimulationTimerMessage = '{0} runs on the {1} clock, and a waiting await is not in the saved state, so a rollback cannot undo it; count ticks down in the state'
function Find-NondeterministicCall([string]$Line, [bool]$IsCSharp, [string[]]$Collections) {
    if ($IsCSharp) {
        if ($Line -match '\b(Math|MathF|Mathf)\.(?<f>Sin|Cos|Tan|Asin|Acos|Atan2?|Sinh|Cosh|Tanh|Exp|Log(10|2)?|Pow|Cbrt|SinCos)\s*\(') { return "$($Matches[1]).$($Matches.f) comes from each OS's C library and can differ in the last bit (Sqrt and + - * / are exact)" }
        if ($Line -match '\bnew\s+(System\.)?Random\s*\(|\bRandom\.Shared\b') { return 'System.Random: no promise across .NET versions, and no state to save for rollback; use a seeded generator with saveable state' }
        if ($Line -match '\bGD\.(Randf|Randi|RandRange|Randfn)\b') { return "GD.$($Matches[1]) is the global, unseeded generator" }
        if ($Line -match '\bGD\.Randomize\s*\(|(?<!\bGD)\.Randomize\s*\(\s*\)') { return 'Randomize() seeds the generator from the clock; set Seed from the match instead' }
        if ($Line -match '\.(?<f>Shuffle|PickRandom)\s*\(\s*\)') { return "$($Matches.f)() draws from the global, unseeded generator; pick indices with the simulation's own generator" }
        if ($Line -match '\bGuid\.(NewGuid|CreateVersion7)\s*\(') { return "Guid.$($Matches[1]) is new on every machine and run; count ids up in the simulation's state" }
        if ($Line -match '\b(Time\.Get\w+FromSystem)\b') { return "$($Matches[1]) reads the clock" }
        if ($Line -match '\.(?<f>CreateTimer)\s*\(|\b(?<f>Task\.Delay)\s*\(') { return $script:SimulationTimerMessage -f "$($Matches.f)()", $(if ($Matches.f -eq 'Task.Delay') { 'wall' } else { 'frame' }) }
        if ($Line -match '\bnew\s+(System\.Threading\.)?(Thread|GodotThread)\s*\(|\b(Task\.Run|Task\.Factory\.StartNew|Parallel\.(For|ForEach|ForEachAsync|Invoke)|ThreadPool\.QueueUserWorkItem|WorkerThreadPool\.Add\w+)\b') { return 'threads finish in another order on every run; step the simulation on one thread' }
        if ($Line -match '(?<!\b(ulong|UInt64)\s+)\bGetInstanceId\s*\(\s*\)') { return 'GetInstanceId() differs in every run; use an id the simulation hands out' }
        if ($Line -match '\.(?<f>Rotated|Angle|AngleTo|AngleToPoint|SignedAngleTo|FromAngle|Slerpn?i?)\s*\(') { return "$($Matches.f)() uses sine or arctangent, which come from each OS's C library and can differ in the last bit" }
        if ($Line -match '\b(DateTime(?:Offset)?\.(Now|UtcNow|Today)|Stopwatch|Environment\.TickCount(64)?|Time\.GetTicks(Msec|Usec)|Time\.GetUnixTime\w*)\b') { return "$($Matches[1]) reads the clock" }
        if ($Line -match '\bHashCode\.Combine\b|\.GetHashCode\s*\(\s*\)') { return 'HashCode.Combine and string or tuple hashes change in every process' }
        if ($Collections -and $Line -match '\bforeach\s*\(\s*[\w<>,\s()]+?\s+in\s+(this\.)?(?<c>\w+)(\.(Keys|Values))?\s*\)' -and $Matches.c -in $Collections) {
            return "iterates the Dictionary or HashSet $($Matches.c), whose order follows its history of adds and removes; iterate sorted ids"
        }
    } else {
        if ($Line -match '(?<![\w.])(?<f>sin|cos|tan|asin|acos|atan2?|sinh|cosh|tanh|exp|log|pow)\s*\(') { return "$($Matches.f)() comes from each OS's C library and can differ in the last bit" }
        if ($Line -match '(?<![\w.])(?<f>randf|randi|randf_range|randi_range|randfn)\s*\(') { return "$($Matches.f)() is the global, unseeded generator; use a RandomNumberGenerator with a seed" }
        if ($Line -match '\bTime\.(get_ticks_msec|get_ticks_usec|get_unix_time\w*|get_\w+_from_system)\b') { return "Time.$($Matches[1]) reads the clock" }
        if ($Line -match '(?<![\w.])(?<!\bfunc\s+)randomize\s*\(|\.randomize\s*\(\s*\)') { return 'randomize() seeds the generator from the clock; set its seed from the match instead' }
        if ($Line -match '\.(?<f>shuffle|pick_random)\s*\(\s*\)') { return "$($Matches.f)() draws from the global, unseeded generator; pick indices with the simulation's own RandomNumberGenerator" }
        if ($Line -match '(?<!\bfunc\s+)\bcreate_timer\s*\(') { return $script:SimulationTimerMessage -f 'create_timer()', 'frame' }
        if ($Line -match '\bThread\.new\s*\(|\bWorkerThreadPool\.add_\w+\s*\(') { return 'threads finish in another order on every run; step the simulation on one thread' }
        if ($Line -match '(?<!\bfunc\s+)\bget_instance_id\s*\(\s*\)') { return 'get_instance_id() differs in every run; use an id the simulation hands out' }
        if ($Line -match '\.(?<f>rotated|rotated_local|angle|angle_to|angle_to_point|signed_angle_to|from_angle|slerpn?i?)\s*\(') { return "$($Matches.f)() uses sine or arctangent, which come from each OS's C library and can differ in the last bit" }
    }
    return $null
}

function Test-SimulationPath([string]$ResPath, [string[]]$Folders) {
    $path = $ResPath -replace '^res://', ''
    foreach ($folder in $Folders) {
        if ($folder -match '[*?]') { if ($path -like $folder) { return $true } }
        elseif ($path -eq $folder -or $path.StartsWith("$folder/", [StringComparison]::Ordinal)) { return $true }
    }
    return $false
}

# ENet's create_server put its channel count in the incoming-bandwidth slot up to Godot 4.7 (read in 4.3 to 4.7-stable's
# modules/enet/enet_multiplayer_peer.cpp); 4.8.0 passes it as the channel limit.
function Test-EnetChannelBug([string]$GodotVersion) {
    return $GodotVersion -notmatch '^(?<a>\d+)\.(?<b>\d+)' -or [version]::new([int]$Matches.a, [int]$Matches.b) -lt [version]'4.8'
}

# The scripts the rules read: the game's own, without its tests (Find-ProjectFiles leaves out addons/).
function Get-ArchitectureScripts([string]$ProjectDir) {
    return @(@(Find-ProjectFiles -Root $ProjectDir -Filter '*.gd') + @(Find-ProjectFiles -Root $ProjectDir -Filter '*.cs') |
        Where-Object { [System.IO.Path]::GetRelativePath($ProjectDir, $_.FullName) -notmatch '^(tests?|gdunit4_testadapter[^\\/]*)[\\/]|[\\/](tests?)[\\/]' })
}
function Get-ArchitectureScenes([string]$ProjectDir) {
    return @(Find-ProjectFiles -Root $ProjectDir -Filter '*.tscn' |
        Where-Object { [System.IO.Path]::GetRelativePath($ProjectDir, $_.FullName) -notmatch '^(tests?|addons)[\\/]|[\\/](tests?)[\\/]' })
}

# $GodotVersion is the Godot the project runs on. The runner passes Get-ProjectInfo's, which is never empty (a project that
# states none runs on the kit's); a direct caller may pass '' for not known, and then version-bound rules fire.
# -StopAtDeadline (status): past the command's time limit the scan stops where it is; the caller then discards it.
function Get-ArchitectureFindings([string]$ProjectDir, $Config, [string]$GodotVersion = '', [switch]$StopAtDeadline) {
    $enetChannelBug = Test-EnetChannelBug $GodotVersion
    $projectGodot = Get-Content -LiteralPath (Join-Path $ProjectDir 'project.godot') -Raw
    $autoloads = @(Get-ProjectSectionKeys $projectGodot 'autoload')
    $findings = [System.Collections.Generic.List[object]]::new()
    $add = { param($rule, $file, $line, $detail)
        if ($Config.rules[$rule] -eq 'off') { return }
        $findings.Add([pscustomobject]@{ Rule = $rule; Severity = $Config.rules[$rule]; File = $file; Line = $line
            Message = "$($script:ArchitectureRules[$rule])$(if ($detail) { ": $detail" })" })
    }

    if ($autoloads.Count -gt $Config.maxAutoloads) {
        & $add 'too-many-autoloads' 'project.godot' $null "$($autoloads.Count) autoloads, limit $($Config.maxAutoloads)"
    }
    $autoloadPattern = if ($autoloads.Count -gt 0) { '\b(?<a>' + (($autoloads | ForEach-Object { [regex]::Escape($_) }) -join '|') + ')' } else { $null }

    $scripts = @(Get-ArchitectureScripts $ProjectDir)
    # A warning also when the rule is an error: the game may not have the folder yet.
    if ($Config.rules['nondeterministic-sim'] -ne 'off') {
        foreach ($entry in $Config.simulation) {
            if (@($scripts | Where-Object { Test-SimulationPath (ConvertTo-ResPath $ProjectDir $_.FullName) @($entry) }).Count) { continue }
            $findings.Add([pscustomobject]@{ Rule = 'nondeterministic-sim'; Severity = 'warning'; File = 'architecture.json'; Line = $null
                Message = "The ""simulation"" entry '$entry' matches no script outside the tests, so nothing is checked for it: fix the path, or ignore this until the folder has scripts" })
        }
    }
    foreach ($file in $scripts) {
        if ($StopAtDeadline -and (Test-DeadlinePassed)) { break }
        $isCSharp = $file.Extension -eq '.cs'
        $relative = ConvertTo-ResPath $ProjectDir $file.FullName
        $lines = @(Get-Content -LiteralPath $file.FullName)
        $text = $lines -join "`n"
        $code = [string[]]((Get-ScriptCode $text $isCSharp) -split "`n")
        $uniqueNodes = Get-UniqueNodeLines $(if ($isCSharp) { '' } else { $code -join "`n" })
        $uncommented = [string[]]((Get-ScriptCode $text $isCSharp -KeepStrings) -split "`n")
        $comment = if ($isCSharp) { '^\s*//' } else { '^\s*#' }
        $isUi = $relative -match '(?i)/(ui|hud|menus?)/' -or
            ($isCSharp -and $text -match "(?m)class\s+\w+\s*:\s*($script:UiBaseTypes)\b") -or
            (-not $isCSharp -and $text -match "(?m)^extends\s+($script:UiBaseTypes)\b")
        $perFrame = Get-PerFrameLines $code $isCSharp
        $isSimulation = $Config.simulation.Count -gt 0 -and (Test-SimulationPath $relative $Config.simulation)
        $collections = @(if ($isSimulation -and $isCSharp) {
            [regex]::Matches($text, '\b(Dictionary|HashSet|SortedDictionary)<[^;=(]*?>\s+(?<n>\w+)\s*[=;{]') | Where-Object { $_.Groups[1].Value -ne 'SortedDictionary' } | ForEach-Object { $_.Groups['n'].Value }
            [regex]::Matches($text, '\bvar\s+(?<n>\w+)\s*=\s*new\s+(Dictionary|HashSet)<') | ForEach-Object { $_.Groups['n'].Value }
        })
        $perRenderedFrame = Get-PerFrameLines $code $isCSharp $true
        # A file that owns colour: listed in colourOwner, or one the palette command wrote.
        $ownsColour = $Config.rules['colour-literal'] -eq 'off' -or ($Config.colourOwner.Count -gt 0 -and (Test-SimulationPath $relative $Config.colourOwner)) -or
            ($lines.Count -gt 0 -and $lines[0] -match 'Generated by hyperdot palette')
        # A literal colour: numbers, a hex string or integer, or a named constructor fed literals. Case-sensitive (color() is not
        # Color()); comments and strings are taken out of the line first.
        $number = '-?(\d+\.?\d*|\.\d+)([eE][-+]?\d+)?f?'
        $colourPattern = if ($isCSharp) { "(?-i)new\s+Color\s*\(\s*(""|0x|$number\s*[,)])|(?-i)\bColor\s+\w+\s*=\s*new\s*\(\s*(""|0x|$number\s*[,)])|(?-i)\bColor\.(FromHtml|FromHsv|FromOkHsl|Color8|FromString)\s*\(\s*[""0-9.]" }
            else { "(?-i)\bColor8?\s*\(\s*(""|0x|$number\s*[,)])|(?-i)\bColor\.(html|hex|hex64|from_string|from_rgba8|from_hsv|from_ok_hsl)\s*\(\s*[""0-9.]" }

        for ($i = 0; $i -lt $lines.Count; $i++) {
            $line = $lines[$i]; $n = $i + 1
            if ($line -match $comment) { continue }

            if (-not $ownsColour) {
                $plain = $line -replace '"(\\.|[^"\\])*"', '""' -replace $(if ($isCSharp) { '//.*$' } else { '#.*$' }), ''
                # White or black, at any alpha, is a fade or a reset of modulate, not a palette colour.
                $neutral = $plain -match '\bColor8?\s*\(\s*(1(\.0*)?f?|255)\s*,\s*(1(\.0*)?f?|255)\s*,\s*(1(\.0*)?f?|255)\s*[,)]|\bColor8?\s*\(\s*0(\.0*)?f?\s*,\s*0(\.0*)?f?\s*,\s*0(\.0*)?f?\s*[,)]'
                if (-not $neutral -and $plain -match $colourPattern) { & $add 'colour-literal' $relative $n $line.Trim() }
            }
            if ($isSimulation) {
                $problem = Find-NondeterministicCall $code[$i] $isCSharp $collections
                if ($problem) { & $add 'nondeterministic-sim' $relative $n $problem }
            }
            # The path is in a string, so only comments are left out.
            if ($uncommented[$i] -match 'GetNode(OrNull)?(<[^>]*>)?\s*\(\s*[@$]*"\.\./\.\.|get_node(_or_null)?\s*\(\s*\^?["\x27]\.\./\.\.|\$["\x27]?\.\./\.\.|GetParent(<[^>]*>)?\(\)\s*\.\s*GetParent(<[^>]*>)?\(\)|get_parent\(\)\s*\.\s*get_parent\(\)') {
                & $add 'parent-path' $relative $n $line.Trim()
            }
            # create_server(port, max_clients, max_channels, ...): a third argument that is not 0, on Godot 4.7 and older.
            # WebSocketMultiplayerPeer.create_server(port, bind_address, tls_options) has the same shape: its second argument
            # is a string (the bind address) and its third TLS options, so a string literal second or a TLS third is not ENet.
            if ($enetChannelBug -and $line -match '\b(create_server|CreateServer)\s*\(\s*[^,()]+,\s*(?<second>[^,()]+),\s*(?!0\s*[,)])(?<third>[^,()\s][^,()]*)' -and
                $Matches['second'].Trim() -notmatch '^[@$]?["'']' -and $Matches['third'] -notmatch '(?i)\btls') {
                & $add 'enet-server-channels' $relative $n $line.Trim()
            }
            # load("user://..."), GD.Load($"user://{x}"), ResourceLoader.Load<T>("user://" + name): files players can replace.
            if ($line -match '\b(load|GD\.Load|ResourceLoader\.(Load|load)(Threaded(Request)?)?|ResourceLoader\.LoadThreadedRequest|ResourceLoader\.load_threaded_request)\s*(<[^>]*>)?\s*\(\s*\$?["'']user://') {
                & $add 'untrusted-load' $relative $n $line.Trim()
            }
            if ($line -match '\b(IsSteamRunningOnSteamDeck|isSteamRunningOnSteamDeck|RequestCurrentStats|requestCurrentStats)\b') {
                & $add 'steam-removed-api' $relative $n $line.Trim()
            }
            if ($isCSharp -and $line -match 'Environment\.SetEnvironmentVariable\s*\(\s*"Steam(AppId|GameId)"') {
                & $add 'steam-env-dotnet' $relative $n $line.Trim()
            }
            # float.Parse("0.5") follows the player's locale; pass CultureInfo.InvariantCulture (or any IFormatProvider).
            if ($isCSharp -and $line -match '\b(float|double|decimal|Single|Double|Decimal)\.(Try)?Parse\s*\(' -and $line -notmatch 'CultureInfo|NumberFormatInfo|FormatProvider|Invariant') {
                & $add 'culture-parse' $relative $n $line.Trim()
            }
            # Assignments only: "Events.Instance.Changed += OnChanged" subscribes a handler, which is how UI should listen.
            $subscribes = $line -match '[-+]=\s*(On[A-Z]\w*|_on_\w+|\([^)]*\)\s*=>|\w+\s*=>)'
            if ($isUi -and $autoloadPattern -and -not $subscribes -and $line -match ($autoloadPattern + '(\.Instance)?\.\w+\s*([-+*/]=|=(?!=)|\+\+|--)')) {
                & $add 'ui-mutates-state' $relative $n $line.Trim()
            }
            # Only _process: _physics_process runs at a fixed rate, so a fixed weight there does not change with the frame rate.
            if ($perRenderedFrame.Contains($n)) {
                $lerp = Find-FrameDependentLerp $line $text $isCSharp
                if ($lerp) { & $add 'frame-dependent-lerp' $relative $n $lerp }
            }
            if ($perFrame.Contains($n)) {
                $lookup = if ($isCSharp) { '\bGetNode(OrNull)?\b|\bFindChild(ren)?\b|\bGet(Nodes|FirstNode)InGroup\b' } else { '\bget_node(_or_null)?\b|\bfind_child(ren)?\b|\bget_(nodes|first_node)_in_group\b|\$["\w%/]' }
                if ($code[$i] -match $lookup -or $uniqueNodes.Contains($i)) {
                    & $add 'per-frame-lookup' $relative $n $line.Trim()
                }
                if ($isCSharp -and $line -match 'new\s+(List|Dictionary|HashSet|Queue|Stack)<|new\s+Godot\.Collections\.|new\s+(StringName|NodePath)\s*\(|\b(IsAction\w*|GetAction\w*|GetAxis|GetVector)\s*\(\s*"|\$"|string\.Format\s*\(|\.(Where|Select|OrderBy|ToList|ToArray)\s*\(') {
                    & $add 'per-frame-alloc' $relative $n $line.Trim()
                }
            }
            if ($autoloadPattern) {
                $sub = if ($isCSharp) { [regex]::Match($line, $autoloadPattern + '(\.Instance)?\.(?<e>\w+)\s*\+=') }
                       else { [regex]::Match($line, $autoloadPattern + '\.(?<e>\w+)\.connect\s*\(\s*func\b') }
                if ($sub.Success) {
                    $eventName = [regex]::Escape($sub.Groups['e'].Value)
                    $undone = if ($isCSharp) { $text -match "\.$eventName\s*-=" } else { $text -match "\.$eventName\.disconnect\s*\(" }
                    if (-not $undone) { & $add 'event-not-unsubscribed' $relative $n $line.Trim() }
                }
            }
        }
    }

    # Scenes: a sound player saved without a bus plays on Master (Godot leaves the property out of the .tscn).
    foreach ($file in @(Get-ArchitectureScenes $ProjectDir)) {
        if ($StopAtDeadline -and (Test-DeadlinePassed)) { break }
        $relative = ConvertTo-ResPath $ProjectDir $file.FullName
        $lines = @(Get-Content -LiteralPath $file.FullName)
        $player = $null
        for ($i = 0; $i -le $lines.Count; $i++) {
            $line = if ($i -lt $lines.Count) { $lines[$i] } else { '[' }
            if ($line.StartsWith('[')) {
                if ($player -and -not $player.HasBus) { & $add 'audio-on-master' $relative $player.Line $player.Name }
                $player = if ($line -match '^\[node name="(?<name>[^"]+)" type="AudioStreamPlayer(2D|3D)?"') { @{ Name = $Matches.name; Line = $i + 1; HasBus = $false } }
            } elseif ($player -and $line -match '^bus = ') {
                $player.HasBus = $true
            }
        }
    }
    return $findings
}

# Runner: one JUnit case per rule (failed only for rules set to error that found something) and findings.json with every finding.
function Invoke-ArchitectureRunner([string]$ProjectDir, [string]$ResultsDir, [string]$GodotVersion = '') {
    $config = Get-ArchitectureConfig $ProjectDir
    $findings = @(Get-ArchitectureFindings $ProjectDir $config $GodotVersion)
    $cases = @(foreach ($rule in $script:ArchitectureRules.Keys) {
        $hits = @($findings | Where-Object { $_.Rule -eq $rule -and $_.Severity -eq 'error' })
        $failure = if ($hits.Count -gt 0) {
            ($hits | ForEach-Object { "$($_.File):$($_.Line) $($_.Message)" }) -join "`n"
        } else { '' }
        @{ Name = $rule; Failure = $failure }
    })
    Write-JUnitCases (Join-Path $ResultsDir 'architecture.junit.xml') 'architecture' $cases
    @($findings | ForEach-Object { [ordered]@{ rule = $_.Rule; severity = $_.Severity; file = $_.File; line = $_.Line; message = $_.Message } }) |
        ConvertTo-Json -Depth 4 -AsArray | Set-Content -LiteralPath (Join-Path $ResultsDir 'findings.json') -Encoding utf8
    foreach ($f in $findings | Where-Object Severity -eq 'warning' | Select-Object -First 20) {
        Write-CiLog "architecture warning [$($f.Rule)] $($f.File)$(if ($f.Line) { ":$($f.Line)" })"
    }
    return 0
}
