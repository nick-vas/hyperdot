# The instructions every agent session loads: AGENTS.md and CLAUDE.md at the repository root (and in the project folder
# when it is elsewhere), with the files they import. A line there that names a kit flag or a file that no longer exists
# sends every session the wrong way, and a model follows it before it reads anything else ("context poisoning", IBM's
# context engineering overview). Claude Code's /doctor prompt-audit looks for the same by reading, when someone asks;
# this runs in every doctor and knows the kit's real commands and flags.

# Claude Code's imports: @path outside code spans and fenced blocks, relative to the importing file, a backslash before
# each space, at most four hops (code.claude.com/docs/en/memory). Only tokens that look like a path (a dot or a slash)
# count, so a handle such as @someone is left alone.
function Get-InstructionImports([string]$Text) {
    $paths = [System.Collections.Generic.List[string]]::new()
    $fenced = $false
    foreach ($line in $Text -split '\r?\n') {
        if ($line -match '^\s*(```|~~~)') { $fenced = -not $fenced; continue }
        if ($fenced) { continue }
        $prose = $line -replace '`[^`]*`', ''
        foreach ($m in [regex]::Matches($prose, '(?<![\w@`])@(?<path>(?:\\ |[^\s\\])+)')) {
            $path = $m.Groups['path'].Value -replace '\\ ', ' ' -replace '[.,;:)\]]+$', ''
            if ($path -match '[./]') { $paths.Add($path) }
        }
    }
    return @($paths)
}

# What a session sees of an instruction file: Claude Code strips block-level HTML comments (<!-- ... -->, outside fenced code)
# before the file reaches the model (code.claude.com/docs/en/memory), so a stale flag in one misleads no one and its lines
# cost nothing. Returns @{ Text = the text with those lines blank (line numbers stay right); Lines = the lines that load }.
function Get-InstructionVisibleText([string]$Text) {
    $lines = @($Text -split '\r?\n')
    $fenced = $false
    $comment = $false
    $hidden = 0
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $line = $lines[$i]
        if (-not $comment -and $line -match '^\s*(```|~~~)') { $fenced = -not $fenced; continue }
        if ($fenced) { continue }
        if (-not $comment -and $line -match '^\s*<!--') { $comment = $true }
        if (-not $comment) { continue }
        $end = $line.IndexOf('-->')
        if ($end -ge 0) {
            $comment = $false
            # Text after the comment on its closing line still loads.
            if ($line.Substring($end + 3).Trim()) { $lines[$i] = $line.Substring($end + 3); continue }
        }
        $lines[$i] = ''
        $hidden++
    }
    return @{ Text = ($lines -join "`n"); Lines = $lines.Count - $hidden }
}

# Whether a .claude/rules file loads at launch: one without `paths` in its YAML frontmatter does; one with it loads only
# when a matching file is read (code.claude.com/docs/en/memory).
function Test-RuleLoadsAtLaunch([string]$Text) {
    $lines = @($Text -split '\r?\n')
    if ($lines.Count -lt 2 -or $lines[0].Trim() -ne '---') { return $true }
    for ($i = 1; $i -lt $lines.Count; $i++) {
        if ($lines[$i].Trim() -eq '---') { return $true }
        if ($lines[$i] -match '^paths\s*:') { return $false }
    }
    return $true
}

# The always-loaded files: AGENTS.md and CLAUDE.md (and CLAUDE.local.md) in each folder, the .claude/rules files (in
# subfolders too) without `paths` frontmatter, then their imports, depth first.
# Returns @{ files = [ordered] full path -> text; brokenImports = @("file: @path") }.
function Get-InstructionFiles([string[]]$Folders, [string]$Root) {
    $files = [ordered]@{}
    $broken = [System.Collections.Generic.List[string]]::new()
    $visit = $null
    $visit = {
        param([string]$Path, [int]$Depth)
        if ($files.Contains($Path)) { return }
        $text = [System.IO.File]::ReadAllText($Path)
        $files[$Path] = $text
        if ($Depth -ge 4) { return }
        foreach ($import in @(Get-InstructionImports $text)) {
            $expanded = $import -replace '^~(?=/)', { $HOME }
            $target = if ([System.IO.Path]::IsPathRooted($expanded)) { $expanded } else { Join-Path (Split-Path $Path) $expanded }
            if (Test-Path -LiteralPath $target -PathType Leaf) { & $visit ([System.IO.Path]::GetFullPath($target)) ($Depth + 1) }
            else { $broken.Add("$([System.IO.Path]::GetRelativePath($Root, $Path) -replace '\\', '/'): @$import") }
        }
    }
    foreach ($folder in $Folders) {
        foreach ($name in 'CLAUDE.md', 'CLAUDE.local.md', 'AGENTS.md') {
            $path = Join-Path $folder $name
            if (Test-Path -LiteralPath $path -PathType Leaf) { & $visit ([System.IO.Path]::GetFullPath($path)) 0 }
        }
        $rules = Join-Path $folder '.claude/rules'
        if (Test-Path -LiteralPath $rules -PathType Container) {
            foreach ($rule in @(Get-ChildItem -LiteralPath $rules -Recurse -File -Filter '*.md' | Sort-Object FullName)) {
                if (Test-RuleLoadsAtLaunch ([System.IO.File]::ReadAllText($rule.FullName))) { & $visit $rule.FullName 0 }
            }
        }
    }
    return @{ files = $files; brokenImports = @($broken) }
}

# The kit's commands and parameters, read from hyperdot.ps1's own param block, so the check follows the script.
$script:KitCommandLine = $null
function Get-KitCommandLine {
    if ($script:KitCommandLine) { return $script:KitCommandLine }
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot '../hyperdot.ps1'), [ref]$null, [ref]$null)
    $names = [System.Collections.Generic.List[string]]::new()
    $commands = @()
    foreach ($p in $ast.ParamBlock.Parameters) {
        $name = $p.Name.VariablePath.UserPath
        if ($name -eq 'UnboundArguments') { continue }   # catches what does not bind; not a flag
        $names.Add($name)
        # A flag can bind to a variable of another name (-Profile to $PlanProfile).
        foreach ($alias in @($p.Attributes | Where-Object { $_.TypeName.Name -eq 'Alias' })) {
            foreach ($a in $alias.PositionalArguments) { $names.Add($a.Value) }
        }
        if ($name -eq 'Command') {
            $set = @($p.Attributes | Where-Object { $_.TypeName.Name -in 'ArgumentCompletions', 'ValidateSet' })
            if ($set.Count -gt 0) { $commands = @($set[0].PositionalArguments | ForEach-Object { $_.Value }) }
        }
    }
    $common = 'Verbose', 'Debug', 'ErrorAction', 'WarningAction', 'InformationAction', 'ProgressAction', 'ErrorVariable',
        'WarningVariable', 'InformationVariable', 'OutVariable', 'OutBuffer', 'PipelineVariable'
    $script:KitCommandLine = @{ commands = $commands; parameters = @($names) + $common }
    return $script:KitCommandLine
}

# What PowerShell does with -Name: an exact name or a prefix of exactly one parameter binds; anything else fails.
function Resolve-KitParameter([string]$Name, [string[]]$Parameters) {
    $exact = @($Parameters | Where-Object { $_ -eq $Name })
    if ($exact.Count -gt 0) { return $exact[0] }
    $prefixed = @($Parameters | Where-Object { $_.StartsWith($Name, [System.StringComparison]::OrdinalIgnoreCase) })
    if ($prefixed.Count -eq 1) { return $prefixed[0] }
    return $null
}

# What AGENTS.md says when the kit is outside the game, in place of {{KIT_LOCATION}}; Get-TemplateLinePatterns knows it as the
# kit's own line.
$script:KitLocationText = 'The kit is not in this repository: each machine sets `HYPERDOT_KIT` to its own clone of https://github.com/nick-vas/hyperdot (`$HYPERDOT_KIT` in bash, `$env:HYPERDOT_KIT` in PowerShell, where `$HYPERDOT_KIT` is empty). Claude Code reads it from `.claude/settings.local.json`, the machine''s own file: `"env": { "HYPERDOT_KIT": "<the clone>" }`.'

# The kit's AGENTS.md template as one pattern per line ({{SUITE}} is any path; {{KIT_LOCATION}} is the line init writes for a
# kit outside the game, $KitLocationText, word for word). A line a game kept from the template is
# the kit's to keep right (tests/Test-Context.ps1 checks the template itself), so only the game's own lines are judged.
function Get-TemplateLinePatterns {
    $template = Join-Path $PSScriptRoot '../templates/AGENTS.md'
    return @(foreach ($line in (Get-Content -LiteralPath $template)) {
        if ($line.Trim() -eq '{{KIT_LOCATION}}') { '^' + [regex]::Escape($script:KitLocationText) + '$' }
        elseif ($line.Trim()) { '^' + ([regex]::Escape($line.Trim()) -replace '\\\{\\\{SUITE}}', '.+?') + '$' }
    })
}

# Kit commands in a text: each hyperdot.ps1 call with an unknown command or a flag that binds to no parameter.
function Get-KitCommandProblems([string]$Text, [string]$Where, [string[]]$Skip = @()) {
    $kit = Get-KitCommandLine
    $problems = [System.Collections.Generic.List[string]]::new()
    $number = 0
    foreach ($line in $Text -split '\r?\n') {
        $number++
        if (@($Skip | Where-Object { $line.Trim() -match $_ }).Count -gt 0) { continue }
        # Only a call: after pwsh (and its own switches) or &, or as ./ (a file listing or Get-Help naming the script is not one).
        foreach ($m in [regex]::Matches($line, '(?<lead>\bpwsh(?:\.exe)?(?:\s+-(?:NoProfile|NoLogo|NonInteractive|File|ExecutionPolicy\s+\S+))*\s+|&\s*)?["'']?(?<path>[^\s"''`]*hyperdot\.ps1)["'']?(?<rest>[^`\r\n]*)')) {
            if (-not $m.Groups['lead'].Success -and $m.Groups['path'].Value -notmatch '^\.[\\/]') { continue }
            $rest = ($m.Groups['rest'].Value -split '\s#|\s\||;')[0]
            $words = @($rest.Trim() -split '\s+' | Where-Object { $_ })
            if ($words.Count -gt 0 -and $words[0] -match '^[a-z]+$' -and $words[0] -notin $kit.commands) {
                $problems.Add("${Where}:$number '$($words[0])' is not a kit command")
            }
            foreach ($flag in [regex]::Matches($rest, '(?<=^|\s)-(?<name>[A-Za-z][A-Za-z0-9]*)')) {
                $name = $flag.Groups['name'].Value
                if (-not (Resolve-KitParameter $name $kit.parameters)) {
                    $problems.Add("${Where}:$number -$name is not a kit parameter")
                }
            }
        }
    }
    return @($problems)
}

# Paths an instruction names that do not exist: res:// paths, and relative paths in code spans that have a folder and a
# file extension (or end in /). Globs, placeholders and URLs are skipped.
function Get-InstructionPathProblems([string]$Text, [string]$Where, [string]$ProjectDir, [string]$FileDir, [string]$RepoRoot, [string[]]$Skip = @()) {
    $problems = [System.Collections.Generic.List[string]]::new()
    $seen = [System.Collections.Generic.HashSet[string]]::new()
    $number = 0
    foreach ($line in $Text -split '\r?\n') {
        $number++
        if (@($Skip | Where-Object { $line.Trim() -match $_ }).Count -gt 0) { continue }
        # A line that says what not to commit or what git ignores names folders the kit's runs create, which may not exist yet.
        if ($line -match '(?i)\b(do not|don''t|never)\s+commit\b|\bgit-?ignore[ds]?\b') { continue }
        $candidates = @(
            foreach ($m in [regex]::Matches($line, 'res://(?<p>[^\s"''`)\]]+)')) { @{ text = "res://$($m.Groups['p'].Value)"; roots = @($ProjectDir); path = $m.Groups['p'].Value } }
            foreach ($m in [regex]::Matches($line, '`(?<p>[^`\s]+)`')) {
                $p = $m.Groups['p'].Value
                if ($p -match '^(res|user|https?)://|^[@$~-]|[*?<>{}|]' -or $p -notmatch '/') { continue }
                if ($p -notmatch '\.[A-Za-z0-9]{1,8}$' -and -not $p.EndsWith('/')) { continue }
                # An absolute path is looked up as it is written, not under the repository, and only when it lies in the game
                # or its repository: one that points elsewhere (the kit on the author's machine, a tool folder) belongs to a
                # machine and cannot be checked from another, so it is not reported as missing (issue 214).
                $absolute = $p -match '^([A-Za-z]:[\\/]|/)'
                if ($absolute) {
                    $slashed = $p -replace '\\', '/'
                    $inside = @(@($ProjectDir, $RepoRoot) | Where-Object { $_ } | Where-Object {
                        $base = ([System.IO.Path]::GetFullPath("$_") -replace '\\', '/').TrimEnd('/')
                        $slashed.StartsWith("$base/", [System.StringComparison]::OrdinalIgnoreCase) })
                    if ($inside.Count -eq 0) { continue }
                }
                $roots = if ($absolute) { @('') } else { @($FileDir, $RepoRoot, $ProjectDir) }
                @{ text = $p; roots = $roots; path = $p }
            }
        )
        foreach ($c in $candidates) {
            $clean = $c.path -replace '[.,;:]+$', ''
            if (-not $seen.Add("$($c.text)")) { continue }
            # The folders the kit's own runs create (.godot, bin, obj, test-results, build) are not "missing" before the first run.
            if ($clean -match '^(\.godot|bin|obj|test-results|build|gdunit4_testadapter[^/]*)/?$') { continue }
            # Claude Code's per-machine settings are git-excluded by design (Initialize-HyperdotGame.ps1 writes them), never in a clone.
            if ($clean -match '(^|/)\.claude/settings\.local\.json$') { continue }
            $found = @($c.roots | Where-Object { $null -ne $_ -and (Test-Path -LiteralPath $(if ($_ -eq '') { $clean } else { Join-Path $_ $clean })) })
            if ($found.Count -eq 0) { $problems.Add("${Where}:$number $($c.text)") }
        }
    }
    return @($problems)
}

# doctor: a WARN when the game has the kit's skills or subagents both as copies (init -Agents -CopySkills, or an older init -Agents) and through the enabled
# plugin, which lists each twice (/game-plan and hyperdot:game-plan) and leaves the copy to go
# stale as the kit changes. Only copies of the kit's own names count; a skill the game wrote itself is left alone.
# Whether the hyperdot plugin is enabled for the game in .claude/settings.json or settings.local.json (a plugin switched off does not count).
function Test-HyperdotPluginEnabled([string]$Root) {
    $enabled = $false
    foreach ($name in 'settings.json', 'settings.local.json') {
        $file = Join-Path $Root ".claude/$name"
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { continue }
        try { $settings = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json -AsHashtable } catch { continue }
        if ($settings -isnot [System.Collections.IDictionary] -or -not $settings.Contains('enabledPlugins')) { continue }
        $plugins = $settings['enabledPlugins']
        if ($plugins -isnot [System.Collections.IDictionary]) { continue }
        foreach ($key in $plugins.Keys) { if ("$key" -like 'hyperdot@*' -and $plugins[$key] -eq $true) { $enabled = $true } }
    }
    return $enabled
}

function Get-PluginCopyProblem([string]$ProjectDir) {
    $root = Get-GitRoot $ProjectDir
    $root = if ($root) { $root } else { $ProjectDir }
    $enabled = Test-HyperdotPluginEnabled $root
    if (-not $enabled) { return $null }
    $suiteRoot = Split-Path (Split-Path (Split-Path $PSScriptRoot))
    $copies = [System.Collections.Generic.List[string]]::new()
    foreach ($skill in @(Get-ChildItem -LiteralPath (Join-Path $suiteRoot '.agents/skills') -Directory)) {
        $where = @(foreach ($base in '.claude/skills', '.agents/skills') { if (Test-Path -LiteralPath (Join-Path $root "$base/$($skill.Name)")) { $base } })
        if ($where.Count) { $copies.Add("$($skill.Name) ($($where -join ', '))") }
    }
    foreach ($agent in @(Get-ChildItem -LiteralPath (Join-Path $suiteRoot 'agents') -File -Filter '*.md')) {
        if (Test-Path -LiteralPath (Join-Path $root ".claude/agents/$($agent.Name)")) { $copies.Add("$($agent.BaseName) (.claude/agents)") }
    }
    if ($copies.Count -eq 0) { return $null }
    $shown = (@($copies) | Select-Object -First 5) -join '; '
    if ($copies.Count -gt 5) { $shown += "; and $($copies.Count - 5) more" }
    return [pscustomobject]@{ Status = 'WARN'
        Message = "$($copies.Count) kit skill(s) or subagent(s) are in the game as copies and also come from the enabled hyperdot plugin, so each is listed twice (/game-plan and hyperdot:game-plan) and the copy goes stale as the kit changes: $shown"
        Fix = 'Delete the copies (the plugin loads them from the kit); keep them only if an agent other than Claude Code reads .agents/skills' }
}

# doctor: one { Status, Message, Fix } per finding for the project's instruction files.
function Get-InstructionProblems([string]$ProjectDir) {
    $results = [System.Collections.Generic.List[object]]::new()
    $root = Get-GitRoot $ProjectDir
    $root = if ($root) { $root } else { $ProjectDir }
    $folders = @($root; if ([System.IO.Path]::GetFullPath($ProjectDir).TrimEnd('/', '\') -ne [System.IO.Path]::GetFullPath($root).TrimEnd('/', '\')) { $ProjectDir })
    $found = Get-InstructionFiles $folders $root
    if ($found.files.Count -eq 0) { return }
    $skip = @(Get-TemplateLinePatterns)
    $commands = [System.Collections.Generic.List[string]]::new()
    $paths = [System.Collections.Generic.List[string]]::new()
    $long = [System.Collections.Generic.List[string]]::new()
    foreach ($file in $found.files.Keys) {
        $visible = Get-InstructionVisibleText $found.files[$file]
        $where = [System.IO.Path]::GetRelativePath($root, $file) -replace '\\', '/'
        foreach ($p in @(Get-KitCommandProblems $visible.Text $where $skip)) { $commands.Add($p) }
        foreach ($p in @(Get-InstructionPathProblems $visible.Text $where $ProjectDir (Split-Path $file) $root $skip)) { $paths.Add($p) }
        if ($visible.Lines -gt 200) { $long.Add("$where ($($visible.Lines) lines)") }
    }
    $first = { param($items) "$((@($items) | Select-Object -First 5) -join '; ')$(if (@($items).Count -gt 5) { "; and $(@($items).Count - 5) more" })" }
    if ($commands.Count) {
        $results.Add([pscustomobject]@{ Status = 'WARN'
            Message = "Agent instructions call the kit with commands or flags it does not have, so every session that follows them fails: $(& $first $commands)"
            Fix = "Correct them against the kit's docs/reference.md: an agent repeats a wrong line every session until it is fixed" })
    }
    if ($paths.Count) {
        $results.Add([pscustomobject]@{ Status = 'WARN'
            Message = "Agent instructions name files that do not exist (moved, renamed or never written): $(& $first $paths)"
            Fix = 'Point them at the real files or delete the lines: an instruction about a missing file is followed anyway' })
    }
    if ($found.brokenImports.Count) {
        $results.Add([pscustomobject]@{ Status = 'WARN'
            Message = "Imports that load nothing (the file is missing): $(& $first $found.brokenImports)"
            Fix = 'Fix the path (relative to the importing file, a backslash before each space) or remove the import' })
    }
    if ($long.Count) {
        $results.Add([pscustomobject]@{ Status = 'WARN'
            Message = "Agent instruction files over 200 lines, which Claude Code says cost context and adherence: $(& $first $long)"
            Fix = 'Keep in them only what every session needs; move the rest into docs/, or into .claude/rules/ files with paths: frontmatter, which load only when a matching file is read (a rule without it loads every session)' })
    }
    if ($results.Count -eq 0) {
        $names = @($found.files.Keys | ForEach-Object { [System.IO.Path]::GetRelativePath($root, $_) -replace '\\', '/' })
        $results.Add([pscustomobject]@{ Status = 'OK'; Message = "Agent instructions: $($names -join ', ') name only real kit flags and files"; Fix = '' })
    }
    return $results.ToArray()
}
