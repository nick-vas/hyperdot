# `doctor`: checks the tools and the project for the mistakes that make CI fail or builds ship broken,
# and says how to fix each one. Exits 1 when anything is a hard failure.

# .gitignore files that apply to the project: its own and those above it, up to the repository root.
function Get-GitignoreFiles([string]$ProjectDir) {
    $root = Get-GitRoot $ProjectDir
    $dir = Get-Item -LiteralPath $ProjectDir -Force
    while ($dir) {
        $file = Join-Path $dir.FullName '.gitignore'
        if (Test-Path -LiteralPath $file) { $file }
        if (-not $root -or ($dir.FullName -replace '\\', '/') -eq ($root -replace '\\', '/')) { break }
        $dir = $dir.Parent
    }
}

# Godot export filters are comma-separated wildcards, matched against the path in the project and against the file name.
function Test-ExportFilterMatch([string]$Path, [string]$Filter) {
    foreach ($pattern in $Filter -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) {
        if ($Path -like $pattern -or "res://$Path" -like $pattern -or (Split-Path $Path -Leaf) -like $pattern) { return $true }
    }
    return $false
}

# Input actions in project.godot's [input] section and which kinds of device each one is bound to. Actions left at Godot's
# defaults (the ui_* ones) are not written there.
function Get-InputActionDevices([string]$ProjectGodot) {
    $actions = [ordered]@{}
    $section = [regex]::Match($ProjectGodot, '(?ms)^\[input\]\s*$(?<body>.*?)(?=^\[|\z)')
    if (-not $section.Success) { return $actions }
    foreach ($m in [regex]::Matches($section.Groups['body'].Value, '(?ms)^(?<name>[^\s=]+)=\{(?<events>.*?)^\}')) {
        $events = $m.Groups['events'].Value
        $actions[$m.Groups['name'].Value] = [ordered]@{
            keyboard = $events -match 'Object\(InputEvent(Key|MouseButton),'
            gamepad = $events -match 'Object\(InputEventJoypad(Button|Motion),'
            # Only the mouse wheel (button 4 to 7): there is no useful gamepad equivalent to ask for.
            wheelOnly = ($events -match 'Object\(InputEventMouseButton,') -and -not ($events -match 'Object\(InputEventKey,') -and -not ($events -match '"button_index":\s*(?![4-7]\b)\d+')
        }
    }
    return $actions
}

# One setting from project.godot ("sentry/options/auto_init" is "options/auto_init=" under [sentry]), or $null if unset.
function Get-GodotProjectSetting([string]$ProjectGodot, [string]$Name) {
    $section = $Name.Split('/')[0]; $key = $Name.Substring($section.Length + 1)
    $m = [regex]::Match($ProjectGodot, '(?ms)^\[' + [regex]::Escape($section) + '\]\s*$(?<body>.*?)(?=^\[|\z)')
    if (-not $m.Success) { return $null }
    $line = [regex]::Match($m.Groups['body'].Value, '(?m)^' + [regex]::Escape($key) + '=(?<v>.*)$')
    return $line.Success ? $line.Groups['v'].Value.Trim() : $null
}

# Steam bindings in the C# project that cannot work as installed (measured on Godot 4.7.2, October 2026).
function Get-SteamPackageProblems([string]$Csproj, [string[]]$Platforms) {
    $problems = [System.Collections.Generic.List[object]]::new()
    $anyCpu = [regex]::Match($Csproj, 'Include="Steamworks\.NET\.AnyCPU"\s+Version="(?<v>[^"]+)"')
    if ($anyCpu.Success -and $anyCpu.Groups['v'].Value -match '^2026\.165\.[0-2]$') {
        $problems.Add(@('FAIL', "Steamworks.NET.AnyCPU $($anyCpu.Groups['v'].Value) cannot load its native library on Linux or macOS (DllNotFoundException: libAnyCPU``steam_api)",
            'Pin 2026.164.4 (SDK 1.64) until a later release, or add a native library resolver (steam)'))
    }
    if ($Csproj -match 'Include="Steamworks\.NET"') {
        $problems.Add(@('WARN', 'The NuGet package Steamworks.NET is a third party''s, built against SDK 1.60, and has no native libraries',
            'Use Steamworks.NET.AnyCPU, or GodotSteam''s add-on (steam)'))
    }
    if ($Csproj -match 'Include="Facepunch\.Steamworks"' -and @($Platforms | Where-Object { $_ -ne 'Windows Desktop' })) {
        $problems.Add(@('WARN', 'The NuGet package Facepunch.Steamworks is for 64-bit Windows only, and this project exports to other platforms',
            'Build Facepunch.Steamworks.Posix from source per platform, or use Steamworks.NET.AnyCPU or GodotSteam (steam)'))
    }
    return , $problems.ToArray()
}

# Files that break a checkout, a build on another OS, or a secret: GameCI's troubleshooting lists, applied to Godot.
# lfsPointers: Git LFS pointer files where the asset should be (LFS not pulled; Godot imports 130 bytes of text).
# secrets: signing keys and Steam login files tracked by git. reserved: names Windows cannot create (CON, NUL, COM1...).
# caseTwins: paths that differ only in case (one is lost on Windows and macOS). wrongCase: res:// paths whose case differs
# from the file on disk, which load on Windows and fail on Linux and in exported games.
function Get-RepositoryHygiene([string]$ProjectDir) {
    $root = (Resolve-Path -LiteralPath $ProjectDir).Path
    $files = @(Find-ProjectFiles $root '*')
    $relative = @(foreach ($f in $files) { [System.IO.Path]::GetRelativePath($root, $f.FullName) -replace '\\', '/' })
    $result = [ordered]@{ lfsPointers = @(); secrets = @(); reserved = @(); caseTwins = @(); wrongCase = @() }

    $result.lfsPointers = @(for ($i = 0; $i -lt $files.Count; $i++) {
        if ($files[$i].Length -lt 200 -and $files[$i].Length -gt 0) {
            $head = [System.IO.File]::ReadAllText($files[$i].FullName)
            if ($head.StartsWith('version https://git-lfs.github.com/spec/')) { $relative[$i] }
        }
    })

    # The list is git's, not the walk's: a folder the walk skips (.godot, addons/, one with a .gdignore) still holds a
    # committed key (#723), and only git knows what is committed. -z leaves non-ASCII names unquoted.
    $secretPattern = '\.(keystore|jks|p12|pfx|p8|mobileprovision|key)$|(^|/)config\.vdf$|(^|/)export_credentials\.cfg$'
    $gitRoot = Get-GitRoot $root
    if ($gitRoot) {
        $listed = @((Invoke-GitBounded $gitRoot @('ls-files', '-z') 'committed key files').Lines -split "`0")
        $result.secrets = @($listed | Where-Object { $_ -match $secretPattern })
    }

    $result.reserved = @($relative | Where-Object {
        foreach ($part in $_ -split '/') { if ($part -match '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\..*)?$' -or $part -match '[ .]$') { return $true } }
        $false
    })

    $result.caseTwins = @($relative | Group-Object { $_.ToLowerInvariant() } | Where-Object Count -gt 1 | ForEach-Object { $_.Group -join ' and ' })

    # Each res:// path in scenes, resources, scripts and project.godot, compared with the files' real names.
    $exact = [System.Collections.Generic.HashSet[string]]::new([string[]]$relative, [System.StringComparer]::Ordinal)
    $folded = @{}
    foreach ($r in $relative) { $folded[$r.ToLowerInvariant()] = $r }
    $seen = [System.Collections.Generic.HashSet[string]]::new()
    $wrong = [System.Collections.Generic.List[string]]::new()
    for ($i = 0; $i -lt $files.Count -and $wrong.Count -lt 20; $i++) {
        if ($files[$i].Extension -notin '.tscn', '.tres', '.gd', '.cs', '.godot', '.cfg' -or $files[$i].Length -gt 4MB) { continue }
        foreach ($m in [regex]::Matches([System.IO.File]::ReadAllText($files[$i].FullName), 'res://([^"''\s)\]]+)')) {
            $path = $m.Groups[1].Value
            if (-not $seen.Add($path) -or $exact.Contains($path)) { continue }
            $match = $folded[$path.ToLowerInvariant()]
            if ($match) { $wrong.Add("res://$path (the file is res://$match, in $($relative[$i]))") }
        }
    }
    $result.wrongCase = @($wrong)
    return $result
}

# The shapes of API keys and private keys, at their real lengths (a stand-in such as sk-ant-api03-stand-in is far shorter),
# as POSIX extended expressions that git grep and .NET both read. A game that calls a model or a store service (the llm
# skill) is one paste away from committing one. Private keys are found by their header and judged by what follows it
# (Get-TrackedKeys), since what comes before it varies with every language that holds one.
$script:KeyShapes = [ordered]@{
    'Anthropic key'      = 'sk-ant-[a-z]+[0-9]{2}-[A-Za-z0-9_-]{80,}'
    'OpenAI key'         = 'sk-(proj|svcacct|admin|None)-[A-Za-z0-9_-]{40,}|sk-[A-Za-z0-9]{20}T3BlbkFJ[A-Za-z0-9]{20}'
    'GitHub token'       = 'gh[pousr]_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{80,}'
    'AWS access key'     = '(^|[^A-Za-z0-9])(AKIA|ASIA)[0-9A-Z]{16}([^A-Za-z0-9]|$)'
    'Google API key'     = '(^|[^A-Za-z0-9_-])AIza[0-9A-Za-z_-]{35}'
    'Slack token'        = 'xox[abposr]-[0-9]{8,}-[0-9A-Za-z-]{20,}|xoxe(\.xox[bp])?-[0-9]-[0-9A-Za-z]{140,}'
    'Stripe live key'    = '(sk|rk)_live_[0-9A-Za-z]{24,}'
    'Hugging Face token' = '(^|[^A-Za-z0-9_])hf_[A-Za-z0-9]{34}([^A-Za-z0-9]|$)'
    # The kinds #723 listed. A JWT comes before the Discord token: a short header and payload could match the
    # token's shape, and the eyJ headers say which one it is.
    'JWT'                = 'eyJ[A-Za-z0-9_-]{8,}\.eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{10,}'
    'GitLab token'       = 'glpat-[A-Za-z0-9_-]{20,}'
    'npm token'          = 'npm_[A-Za-z0-9]{36}'
    'Discord token'      = '(^|[^A-Za-z0-9_.-])(MFA\.)?[A-Za-z0-9_-]{19,25}\.[A-Za-z0-9_-]{6}\.[A-Za-z0-9_-]{27,38}'
    'Discord webhook'    = '(discord|discordapp)\.com/api/webhooks/[0-9]{17,20}/[A-Za-z0-9_-]{60,}'
    'Slack webhook'      = 'hooks\.slack\.com/services/T[0-9A-Z_]+/B[0-9A-Z_]+/[A-Za-z0-9_]+'
    'SendGrid key'       = 'SG\.[A-Za-z0-9_-]{16,32}\.[A-Za-z0-9_-]{32,64}'
    'Telegram bot token' = '(^|[^0-9])[0-9]{8,10}:AA[A-Za-z0-9_-]{33}'
    'xAI key'            = 'xai-[A-Za-z0-9_-]{20,}'
    'Groq key'           = 'gsk_[A-Za-z0-9]{32,}'
    # A PEM private key encoded once more in base64, as a Kubernetes secret holds it: the encoded header is exact.
    'encoded private key' = 'LS0tLS1CRUdJTiB(SU0EgUFJJVkFURSBLRVkt|QUklWQVRFIEtFWS0t|FQyBQUklWQVRFIEtFWS0t|PUEVOU1NIIFBSSVZBVEUgS0VZLS0t|EU0EgUFJJVkFURSBLRVkt|FTkNSWVBURUQgUFJJVkFURSBLRVkt|QR1AgUFJJVkFURSBLRVkgQkxPQ0st)'
}
# Kinds without a shape of their own: a keyword beside the value. git grep runs them with -i, so neither the keyword
# nor the value's case counts; the patterns are POSIX extended (as above), which have no inline (?i) of their own.
$script:ContextKeys = [ordered]@{
    'Steam web API key'    = 'steam.{0,40}[0-9a-f]{32}'
    'itch.io API key'      = 'itch.{0,40}[0-9a-f]{60,}'
    'Azure storage key'    = 'accountkey.{0,10}[a-z0-9+/=]{86,}'
    'AWS secret access key' = '(aws_secret_access_key|secret_access_key).{0,40}[a-z0-9+/=]{40}'
    'EOS client secret'    = 'eos.{0,60}secret.{0,20}[a-z0-9]{32,}'
    'password in a settings file' = 'password.{0,5}[:=].{0,3}[A-Za-z0-9!@#$%^&*_.+-]{8,}'
}
# A private key header (PEM, OpenSSH, PGP, SSH2, PuTTY) counts when its key text follows: later on its line or on one of the
# 6 lines after it, before the next BEGIN or END line, in any layout (a key file, a JSON or XML string, a YAML block, code in
# pieces, an echo, a comment). Key text is a run of 40 base64 characters (JSON's \/ included) after a boundary or an escaped
# line break, beginning as that kind of key begins: DER (PEM) with a SEQUENCE and its length (MII, MIG, MIH for a long one;
# MC4C, MEcC, MHcC for Ed25519, Ed448 and P-256, MFgw for a small encrypted PKCS#8), OpenSSH with openssh-key-v1, a PGP
# secret key packet with l or x (RFC
# 4880 and 9580), a PuTTY public blob with AAAA, SSH2 with its magic; a legacy encrypted PEM, after its DEK-Info line, with
# anything. So a sentence, a check that names the header, a URL, an asset path, an identifier or an image near it is not
# one. A line with the END (or the next BEGIN) is read up to it. .NET only.
$script:PrivateKeyHeader = '-----BEGIN ([A-Z0-9]+ )*PRIVATE KEY( BLOCK)?-----|---- BEGIN SSH2 ENCRYPTED PRIVATE KEY ----|PuTTY-User-Key-File-[0-9]+:'
$script:KeyArmour = '-{4,5} ?(BEGIN|END) '
function Get-KeyTextPattern([string]$Header, [bool]$Encrypted) {
    $lead = if ($Encrypted) { '[A-Za-z0-9+/]' }
    elseif ($Header -cmatch 'PGP') { '[lx]' }
    elseif ($Header -cmatch '^PuTTY') { 'AAAA' }
    elseif ($Header -cmatch 'SSH2') { 'P2/56w' }
    elseif ($Header -cmatch 'OPENSSH') { 'b3BlbnNzaC1rZXktdjE' }
    else { 'M(I[E-P]|[A-H][A-Za-z0-9+/][Cw])' }
    return "(^|[^A-Za-z0-9+/\\]|\\+[nr])$lead([A-Za-z0-9+/]|\\/){36,}"
}

# Keys in the repository's tracked files, from the git root: anyone who can clone the repository can use them. Every
# folder is scanned, steam/ and store/ with their .gdignore too, and a copy of the kit placed in the game: the kit holds no
# whole key (its tests build theirs from pieces, and Test-RepoHygiene checks it stays so). UTF-16 files, which git grep -I
# passes over as binary, are decoded and read with the shapes. An .env.example, .env.sample or .env.template is a template
# (a key in one still counts), and a key with EXAMPLE in it is a documented example (AWS's AKIAIOSFODNN7EXAMPLE); it is
# blanked before the line is read again, so a real key beside it is still found. Returns @{ keys = @('path:line (kind)');
# envFiles = @(path) }; the key itself is never kept or shown.
function Get-TrackedKeys([string]$ProjectDir) {
    $result = [ordered]@{ keys = @(); envFiles = @() }
    $gitRoot = Get-GitRoot $ProjectDir
    if (-not $gitRoot) { return $result }
    # Read directly, not as @( ... ).Lines: under strict mode the wrapped form throws "property not found" when the lines
    # are empty, which a repository with no commits is (git ls-files answers nothing).
    $tracked = Invoke-GitBounded $gitRoot @('ls-files', '-z') 'key scan'
    $paths = @($tracked.Lines -split "`0" | Where-Object { $_ })
    $result.envFiles = @($paths | Where-Object {
        $_ -match '(^|/)\.env(\.|$)' -and $_ -notmatch '(^|/)\.env\.(example|sample|template)$'
    })

    $patterns = @(foreach ($shape in $script:KeyShapes.Values) { '-e'; $shape })
    $grep = Invoke-GitBounded $gitRoot (@('grep', '--no-color', '-z', '-n', '-I', '-E') + $patterns + @('--', '.')) 'key scan'
    $found = [System.Collections.Generic.List[object]]::new()
    foreach ($line in @($grep.Lines)) {
        $parts = $line -split "`0", 3
        if ($parts.Count -lt 3) { continue }
        $kind = ''
        $examples = 0
        $text = $parts[2]
        foreach ($name in $script:KeyShapes.Keys) {
            while ($true) {
                $match = [regex]::Match($text, $script:KeyShapes[$name])
                if (-not $match.Success) { break }
                if (-not $match.Value.Contains('EXAMPLE')) { $kind = $name; break }
                $examples++
                $text = $text.Remove($match.Index, $match.Length).Insert($match.Index, ' ' * $match.Length)
            }
            if ($kind) { break }
        }
        if (-not $kind -and $examples) { continue }
        $found.Add([pscustomobject]@{ Path = $parts[0]; Line = [int]::Parse($parts[1], [cultureinfo]::InvariantCulture); Kind = $(if ($kind) { $kind } else { 'key' }) })
    }

    # git grep -z prints context lines like matches (path, line, text), with -- between groups.
    $pem = Invoke-GitBounded $gitRoot @('grep', '--no-color', '-z', '-n', '-I', '-E', '-A6', '-e', $script:PrivateKeyHeader, '--', '.') 'key scan'
    $rows = @(foreach ($line in @($pem.Lines)) {
        $parts = $line -split "`0", 3
        if ($parts.Count -eq 3) { [pscustomobject]@{ Path = $parts[0]; Line = [int]::Parse($parts[1], [cultureinfo]::InvariantCulture); Text = $parts[2] } }
    })
    for ($i = 0; $i -lt $rows.Count; $i++) {
        $header = [regex]::Match($rows[$i].Text, $script:PrivateKeyHeader)
        if (-not $header.Success) { continue }
        $keyText = Get-KeyTextPattern $header.Value $false
        $hasKey = $rows[$i].Text.Substring($header.Index + $header.Length) -cmatch $keyText
        for ($j = $i + 1; -not $hasKey -and $j -lt $rows.Count -and $rows[$j].Path -ceq $rows[$i].Path -and $rows[$j].Line -le $rows[$i].Line + 6; $j++) {
            $armour = [regex]::Match($rows[$j].Text, $script:KeyArmour)
            if ($armour.Success) { $hasKey = $rows[$j].Text.Substring(0, $armour.Index) -cmatch $keyText; break }
            if ($rows[$j].Text -cmatch 'DEK-Info:') { $keyText = Get-KeyTextPattern $header.Value $true; continue }
            $hasKey = $rows[$j].Text -cmatch $keyText
        }
        if ($hasKey) { $found.Add([pscustomobject]@{ Path = $rows[$i].Path; Line = $rows[$i].Line; Kind = 'private key' }) }
    }

    # Kinds whose keyword sits beside the value (Steam, Azure, a password in a settings file): git grep with -i, since
    # the patterns stay case-insensitive themselves (POSIX expressions have no (?i)).
    $contextPatterns = @(foreach ($shape in $script:ContextKeys.Values) { '-e'; $shape })
    $ctx = Invoke-GitBounded $gitRoot (@('grep', '--no-color', '-z', '-n', '-I', '-i', '-E') + $contextPatterns + @('--', '.')) 'key scan'
    foreach ($line in @($ctx.Lines)) {
        $parts = $line -split "`0", 3
        if ($parts.Count -lt 3) { continue }
        foreach ($name in $script:ContextKeys.Keys) {
            if ($parts[2] -match $script:ContextKeys[$name]) {
                $found.Add([pscustomobject]@{ Path = $parts[0]; Line = [int]::Parse($parts[1], [cultureinfo]::InvariantCulture); Kind = $name })
                break
            }
        }
    }

    # git grep -I skips what it takes for binary, which holds any UTF-16 text (a file saved as UTF-16 in Notepad):
    # those are decoded here and read with the shapes. A truly binary file holds no text key to read (#723).
    foreach ($path in $paths) {
        $full = Join-Path $gitRoot ($path -replace '/', [System.IO.Path]::DirectorySeparatorChar)
        if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { continue }
        $length = (Get-Item -LiteralPath $full).Length
        if ($length -lt 2 -or $length -gt 4MB) { continue }
        $bytes = [System.IO.File]::ReadAllBytes($full)
        $encoding = $null
        $offset = 0
        if ($bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) { $encoding = [System.Text.Encoding]::Unicode; $offset = 2 }
        elseif ($bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF) { $encoding = [System.Text.Encoding]::BigEndianUnicode; $offset = 2 }
        elseif ($bytes.Length -ge 4 -and $bytes[0] -eq 0 -and $bytes[2] -eq 0 -and $bytes[1] -ne 0 -and $bytes[3] -ne 0) { $encoding = [System.Text.Encoding]::Unicode }
        if (-not $encoding) { continue }
        $lines = $encoding.GetString($bytes, $offset, $bytes.Length - $offset) -split "`r?`n"
        for ($i = 0; $i -lt $lines.Count; $i++) {
            foreach ($name in $script:KeyShapes.Keys) {
                $match = [regex]::Match($lines[$i], $script:KeyShapes[$name])
                if ($match.Success -and -not $match.Value.Contains('EXAMPLE')) {
                    $found.Add([pscustomobject]@{ Path = $path; Line = $i + 1; Kind = $name })
                    break
                }
            }
        }
    }
    # In git's order: by path, ordinal, then line.
    $found.Sort([Comparison[object]] { param($a, $b) $byPath = [string]::CompareOrdinal($a.Path, $b.Path); if ($byPath) { $byPath } else { $a.Line.CompareTo($b.Line) } })
    $result.keys = @(foreach ($key in $found) { "$($key.Path):$($key.Line) ($($key.Kind))" })
    return $result
}

# Scenes and scripts that add OccluderInstance3D nodes, as res:// paths. Occluders cull nothing until
# rendering/occlusion_culling/use_occlusion_culling is on, which is off by default (Godot 4.7.2 and 4.8.0).
function Get-OccluderFiles([string]$ProjectDir) {
    $files = @(Find-ProjectFiles $ProjectDir '*.tscn') + @(Find-ProjectFiles $ProjectDir '*.gd') + @(Find-ProjectFiles $ProjectDir '*.cs')
    return @(foreach ($file in $files) {
        if ($file.Length -gt 8MB) { continue }
        if ([System.IO.File]::ReadAllText($file.FullName) -match 'type="OccluderInstance3D"|\bOccluderInstance3D\.new\s*\(|\bnew\s+OccluderInstance3D\s*\(') { ConvertTo-ResPath $ProjectDir $file.FullName }
    })
}

# The body of a GDScript function: the lines after its "func" line until one indented no deeper than it.
function Get-GdFunctionBody([string]$Text, [string]$Name) {
    $lines = $Text -split "`r?`n"
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $m = [regex]::Match($lines[$i], '^(?<indent>[ \t]*)(static\s+)?func\s+' + [regex]::Escape($Name) + '\s*\(')
        if (-not $m.Success) { continue }
        $depth = $m.Groups['indent'].Value.Length
        $body = [System.Collections.Generic.List[string]]::new()
        $body.Add($lines[$i].Substring($m.Length))
        for ($j = $i + 1; $j -lt $lines.Count; $j++) {
            if ($lines[$j].Trim() -and ($lines[$j].Length - $lines[$j].TrimStart().Length) -le $depth) { break }
            $body.Add($lines[$j])
        }
        return $body -join "`n"
    }
    return ''
}

# The body of a C# method: from its opening brace to the matching one (or an expression body up to its semicolon).
function Get-CsMethodBody([string]$Text, [string]$Name) {
    $m = [regex]::Match($Text, '\b' + [regex]::Escape($Name) + '\s*\([^)]*\)\s*(?<open>\{|=>)')
    if (-not $m.Success) { return '' }
    $start = $m.Groups['open'].Index
    if ($m.Groups['open'].Value -eq '=>') { $end = $Text.IndexOf(';', $start); return $Text.Substring($start, ($end -lt 0 ? $Text.Length : $end) - $start) }
    $depth = 0
    for ($k = $start; $k -lt $Text.Length; $k++) {
        if ($Text[$k] -eq '{') { $depth++ } elseif ($Text[$k] -eq '}') { $depth--; if ($depth -eq 0) { return $Text.Substring($start, $k - $start + 1) } }
    }
    return $Text.Substring($start)
}

# Scripts on a CharacterBody or RigidBody (2D or 3D) that move it in _physics_process or _PhysicsProcess, as res:// paths:
# move_and_slide and move_and_collide, forces and impulses, translate, or setting the position or linear velocity.
# Test folders are left out.
$script:PhysicsMovePattern = '\b(move_and_slide|move_and_collide|MoveAndSlide|MoveAndCollide|apply_(central_)?(force|impulse)|apply_torque(_impulse)?|Apply(Central)?(Force|Impulse)|ApplyTorque(Impulse)?|(global_)?translate|(Global)?Translate)\s*\(|\b(global_position|position|GlobalPosition|Position|linear_velocity|LinearVelocity)(\.[xyzXYZ])?\s*[-+*/]?=(?!=)'
function Get-PhysicsBodyMovers([string]$ProjectDir) {
    $files = @(Find-ProjectFiles $ProjectDir '*.gd') + @(Find-ProjectFiles $ProjectDir '*.cs')
    return @(foreach ($file in $files) {
        $res = ConvertTo-ResPath $ProjectDir $file.FullName
        if ($res -match '^res://(tests?|gdunit4_testadapter[^/]*)/') { continue }
        $text = [System.IO.File]::ReadAllText($file.FullName)
        $body = if ($file.Extension -eq '.gd') {
            if ($text -notmatch '(?m)^\s*(class_name\s+\w+\s+)?extends\s+(CharacterBody|RigidBody)[23]D\b') { continue }
            Get-GdFunctionBody $text '_physics_process'
        } else {
            if ($text -notmatch ':\s*(Godot\.)?(CharacterBody|RigidBody)[23]D\b') { continue }
            Get-CsMethodBody $text '_PhysicsProcess'
        }
        if ($body -match $script:PhysicsMovePattern) { $res }
    })
}

# Whether the game caps the frame rate at the physics tick rate (application/run/max_fps, or Engine.max_fps /
# Engine.MaxFps in code), which keeps bodies moved per tick from juddering. A value in code that is not a plain number
# (Engine.physics_ticks_per_second, a setting) counts as capped, to stay quiet when unsure.
function Test-MaxFpsAtTickRate([string]$ProjectDir, [string]$ProjectGodot) {
    $ticks = Get-GodotProjectSetting $ProjectGodot 'physics/common/physics_ticks_per_second'
    $tickRate = if ($ticks -match '^\d+$') { [int]$ticks } else { 60 }
    if ((Get-GodotProjectSetting $ProjectGodot 'application/run/max_fps') -eq "$tickRate") { return $true }
    foreach ($file in @(Find-ProjectFiles $ProjectDir '*.gd') + @(Find-ProjectFiles $ProjectDir '*.cs')) {
        foreach ($m in [regex]::Matches([System.IO.File]::ReadAllText($file.FullName), '\bEngine\.(max_fps|MaxFps)\s*=(?!=)\s*(?<v>[^;\r\n]+)')) {
            $value = $m.Groups['v'].Value.Trim()
            if ($value -notmatch '^\d+$' -or [int]$value -eq $tickRate) { return $true }
        }
    }
    return $false
}

# What scripts turn on that a renderer may not draw (#481), as quality tiers and lighting built in code do: for each use a
# Kind (forwardOnly, forwardOnlyPost, notInMobile or notInCompatibilityPost, the lists of Get-LightingProblems), an Item
# ("res://tiers.gd:12 sdfgi_enabled") and Guarded, whether the script also asks for the renderer or the platform and so may leave
# it off there. An assignment of false is not a use; any other value may be true (a scaling mode or screen-space AA counts only when
# the line names FSR, FXAA or SMAA). A property counts on an object (env.ssr_enabled, not a variable of the script's own) or, in C#, in
# an initializer; when a script of the game declares a member of the same name (a settings object), only on what reads as an
# environment, camera or viewport. Attributes says whether a script makes CameraAttributes.
# Comments and strings are no uses, but set("ssr_enabled", true) is. The game's own files only, not addons/ or tests/.
$script:RenderEffects = @(
    @{ Kind = 'forwardOnly'; Names = 'sdfgi_enabled', 'ssil_enabled', 'ssr_enabled', 'volumetric_fog_enabled'; Server = 'environment_set_' }
    @{ Kind = 'notInMobile'; Names = @('ssao_enabled'); Server = 'environment_set_' }
    @{ Kind = 'notInCompatibilityPost'; Names = @('glow_enabled'); Server = 'environment_set_' }
    @{ Kind = 'notInCompatibilityPost'; Names = 'dof_blur_far_enabled', 'dof_blur_near_enabled' }
    @{ Kind = 'forwardOnlyPost'; Names = @('use_taa'); Server = 'viewport_set_' }
    @{ Kind = 'forwardOnlyPost'; Names = @('scaling_3d_mode'); Server = 'viewport_set_'; Value = 'FSR' }
    @{ Kind = 'notInCompatibilityPost'; Names = @('screen_space_aa'); Server = 'viewport_set_'; Value = 'FXAA|SMAA' }
)
function Get-ScriptRenderEffects([string]$ProjectDir) {
    $toPascal = { param([string]$Name) -join @($Name -split '_' | ForEach-Object { $_.Substring(0, 1).ToUpperInvariant() + $_.Substring(1) }) }
    $byName = @{}
    $servers = [System.Collections.Generic.List[string]]::new()
    foreach ($effect in $script:RenderEffects) {
        foreach ($name in $effect.Names) {
            $rule = [pscustomobject]@{ Kind = $effect.Kind; Name = $name; Value = "$($effect['Value'])" }
            # C# spells these two Scaling3DMode and ScreenSpaceAA.
            $pascal = (& $toPascal $name) -creplace '3d', '3D' -creplace 'Aa$', 'AA'
            foreach ($key in $name, $pascal, "set_$name", "Set$pascal") { $byName[$key] = $rule }
            if ($effect['Server']) {
                $call = $effect.Server + ($name -replace '_enabled$', '')
                foreach ($key in $call, ((& $toPascal $call) -creplace '3d', '3D' -creplace 'Aa$', 'AA')) { $byName[$key] = $rule; $servers.Add($key) }
            }
        }
    }
    $properties = @($byName.Keys | Where-Object { $_ -notin $servers -and $_ -cnotmatch '^(set_|Set)' }) -join '|'
    $pascalProperties = @($byName.Keys | Where-Object { $_ -notin $servers -and $_ -cmatch '^[A-Z]' -and $_ -cnotmatch '^Set' }) -join '|'
    $setters = @($byName.Keys | Where-Object { $_ -cmatch '^(set_|Set)' }) -join '|'
    $uses = @(
        "(?<!\b(?:self|this))\??\.(?<p>$properties)\s*=(?!=)\s*(?:\\\s*)?(?<v>[^;,}\r\n]*)"
        "[{,]\s*(?<p>$pascalProperties)\s*=(?![=>])\s*(?<v>[^;,}\r\n]*)"
        "\.(?<p>$setters)\s*\(\s*(?<v>[^),\r\n]*)"
        "\.(?<p>$($servers -join '|'))\s*\((?:[^,()]|\((?:[^()]|\([^()]*\))*\))*,\s*(?<v>[^,)]*)"
        '(?:\bnew\s+(?<p>VoxelGI|FogVolume)\b|\b(?<p>VoxelGI|FogVolume)\.new\s*\(|\b(?<p>VoxelGI|FogVolume)\??\s+\w+\s*=\s*new\s*\()'
    )
    $attributes = '\bCameraAttributes(?:Physical|Practical)\.new\s*\(|\bnew\s+CameraAttributes(?:Physical|Practical)\b|\bcamera_attributes_create\b|\bCameraAttributesCreate\b'
    $anyUse = "\b(?:$(@($byName.Keys) -join '|')|VoxelGI|FogVolume|CameraAttributes\w*|camera_attributes_create)\b"
    # Strings before comments: a # or // in a string starts no comment.
    $plain = @{
        '*.gd' = [regex]'"""[\s\S]*?"""|''''''[\s\S]*?''''''|"(?:[^"\\]|\\[\s\S])*"|''(?:[^''\\\r\n]|\\.)*''|#[^\r\n]*'
        '*.cs' = [regex]'"""[\s\S]*?"""|\$?@"(?:[^"]|"")*"|"(?:[^"\\\r\n]|\\.)*"|''(?:[^''\\\r\n]|\\.)+''|//[^\r\n]*|/\*[\s\S]*?\*/'
    }
    $guard = 'rendering_method|RenderingMethod|\bget_rendering_device\b|\bGetRenderingDevice\b|\bGODOT_\w+|\bhas_feature\s*\(|\bHasFeature\s*\(|\bOS\.get_name\s*\(|\bOS\.GetName\s*\('
    # The game's own members of these names, as a settings object has: var ssr_enabled, func set_glow_enabled(, bool SsrEnabled.
    $declared = [regex]"(?:\b(?:var|func)|\b(?:bool|int|void|[A-Z]\w*Enum)\??)\s+(?<n>$(@($byName.Keys | Where-Object { $_ -notin $servers }) -join '|'))\b"
    $own = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
    $engineObject = '(?i)env|world|cam|attr|lens|view|\b(?:root|window)\b'
    $scripts = [System.Collections.Generic.List[object]]::new()
    $hasAttributes = $false
    foreach ($filter in '*.gd', '*.cs') {
        foreach ($file in @(Find-ProjectFiles $ProjectDir $filter)) {
            $path = [System.IO.Path]::GetRelativePath($ProjectDir, $file.FullName) -replace '\\', '/'
            if ($path -match '^(addons|tests?)/') { continue }
            $text = [System.IO.File]::ReadAllText($file.FullName)
            if ($text -cnotmatch $anyUse) { continue }
            # set("ssr_enabled", ...) and Set(Environment.PropertyName.SsrEnabled, ...) read as assignments; line breaks stay before the name.
            $text = [regex]::Replace($text, '\.(?:set|set_deferred|Set|SetDeferred)\s*\(\s*(?:[&^]?"(?<p>\w+)"|(?:\w+\.)*PropertyName\.(?<p>\w+))\s*,', {
                    param($M) if ($byName.ContainsKey($M.Groups['p'].Value)) { ("`n" * ($M.Value.Split("`n").Count - 1)) + ".$($M.Groups['p'].Value) =" } else { $M.Value } })
            # The guard may be a string (a project setting's name), so only the comments are out for it.
            $guarded = $plain[$filter].Replace($text, { param($M) if ($M.Value[0] -in '#', '/') { '' } else { $M.Value } }) -cmatch $guard
            $text = $plain[$filter].Replace($text, { param($M) $(if ($M.Value[0] -in '#', '/') { '' } else { '""' }) + ("`n" * ($M.Value.Split("`n").Count - 1)) })
            # The kit's mirror gives its own camera a neutral exposure, which is none for the player's. C# may name the type and
            # write new() elsewhere.
            if ($file.Name -notin 'planar_reflection.gd', 'PlanarReflection.cs' -and ($text -cmatch $attributes -or
                    ($filter -eq '*.cs' -and $text -cmatch '\bCameraAttributes(?:Physical|Practical)\b' -and $text -cmatch '\bnew\s*\('))) { $hasAttributes = $true }
            foreach ($m in $declared.Matches($text)) { $null = $own.Add($byName[$m.Groups['n'].Value].Name) }
            $scripts.Add([pscustomobject]@{ Path = $path; Text = $text; Guarded = $guarded })
        }
    }
    $found = [System.Collections.Generic.List[object]]::new()
    foreach ($script in $scripts) {
        foreach ($use in $uses) {
            foreach ($m in [regex]::Matches($script.Text, $use)) {
                $name = $m.Groups['p'].Value
                $kind = 'forwardOnly'
                if ($byName.ContainsKey($name)) {
                    $rule = $byName[$name]
                    $value = $m.Groups['v'].Value.Trim()
                    # false, also in brackets or at the end of a chain (env.SsrEnabled = env.SsilEnabled = false).
                    if ($value -match '^(?:[\w.]+\s*=\s*)*\(*\s*false\b[\s)]*$' -or ($rule.Value -and $value -notmatch $rule.Value)) { continue }
                    if ($name -notin $servers -and $own.Contains($rule.Name)) {
                        # What it is set on: the expression before the dot, or what stands before the initializer's brace.
                        $before = $script.Text.Substring(0, $m.Index)
                        $brace = $(if ($m.Value[0] -eq '{') { $before.Length } elseif ($m.Value[0] -eq ',') { $before.LastIndexOf('{') } else { -1 })
                        $on = $(if ($brace -ge 0) { [regex]::Match($before.Substring(0, $brace), '[^;{}]*$').Value } else { [regex]::Match($before, '[\w.()\[\]"$%/]*\s*$').Value })
                        if ($on -notmatch $engineObject) { continue }
                    }
                    $kind = $rule.Kind; $name = $rule.Name
                }
                $line = $script.Text.Substring(0, $m.Groups['p'].Index).Split("`n").Count
                $found.Add([pscustomobject]@{ Kind = $kind; Item = "res://$($script.Path):$line $name"; Line = $line; Guarded = $script.Guarded })
            }
        }
    }
    return [pscustomobject]@{ Attributes = $hasAttributes; Uses = @($found | Sort-Object { $_.Item -replace ':\d+ .*$', '' }, Line) }
}

# Lighting traps in the game's scenes, resources and, for what a renderer does not draw, scripts (#407, #481), each a problem whatever the art style:
#   a LightmapGI with no baked data draws no lightmap (INFO: it may be baked later, on a machine with a GPU);
#   light_temperature or light_intensity_lux/_lumens written with physical light units off do nothing (Godot 4.8 neither
#   applies nor saves them then: measured, and their property usage has no storage flag), so someone wrote them by hand;
#   physical light units on with no CameraAttributes anywhere: lux-scale suns with no exposure, a white screen;
#   VoxelGI, SDFGI, SSIL, SSR, contact shadows (#408) and volumetric fog with its FogVolume nodes (#411: Godot 4.8 warns
#   and draws neither, and Compatibility cannot compile a fog shader) under Mobile or Compatibility, SSAO under Mobile (INFO), and
#   light projectors and area-light shadows under Compatibility, which those renderers do not draw: the project's
#   renderer, and the one an Android, iOS or Web export preset draws with (a Forward+ game draws with Mobile on phones
#   and Compatibility on the web unless told otherwise);
#   more than one ReflectionProbe updating every frame in one scene file (#408), which Godot's reference advises against;
#   post-processing a target's renderer skips (#414, tests/Test-PostProcessing.ps1): TAA and FSR 1.0/2.2 upscaling under
#   Mobile or Compatibility (both draw without them, bilinear for FSR), and under Compatibility FXAA, SMAA and depth of
#   field (not drawn) and glow (lit surfaces brighter than its threshold hardly glow there, emissive and unshaded ones well above 2 do) (INFO).
function Get-LightingProblems([string]$ProjectDir, [string]$ProjectGodot) {
    $problems = [System.Collections.Generic.List[object]]::new()
    $physical = $ProjectGodot -match '(?m)^lights_and_shadows/use_physical_light_units=true\s*$'
    # The renderer each target draws with: the project's, and for Android and iOS presets rendering_method.mobile (default
    # Mobile), for a Web preset rendering_method.web (default Compatibility), as Godot 4.8 picks them.
    $setting = { param([string]$Key, [string]$Default) if ($ProjectGodot -match "(?m)^renderer/$([regex]::Escape($Key))=`"(?<r>[^`"]+)`"") { $Matches.r } else { $Default } }
    $targets = [System.Collections.Generic.List[object]]::new()
    $targets.Add([pscustomobject]@{ Name = 'the project'; Renderer = (& $setting 'rendering_method' 'forward_plus'); Tags = @() })
    $presets = Join-Path $ProjectDir 'export_presets.cfg'
    $presetText = if (Test-Path -LiteralPath $presets) { [System.IO.File]::ReadAllText($presets) } else { '' }
    foreach ($platform in 'Android', 'iOS') { if ($presetText -match "(?m)^platform=`"$platform`"") { $targets.Add([pscustomobject]@{ Name = "the $platform preset"; Renderer = (& $setting 'rendering_method.mobile' 'mobile'); Tags = @($platform.ToLowerInvariant(), 'mobile') }) } }
    if ($presetText -match '(?m)^platform="Web"') { $targets.Add([pscustomobject]@{ Name = 'the Web preset'; Renderer = (& $setting 'rendering_method.web' 'gl_compatibility'); Tags = @('web') }) }
    $rendererNames = @{ forward_plus = 'Forward+'; mobile = 'Mobile'; gl_compatibility = 'Compatibility' }
    $describe = { param($Target) "$($Target.Name) draws with $(if ($rendererNames.ContainsKey($Target.Renderer)) { $rendererNames[$Target.Renderer] } else { $Target.Renderer })" }
    $notForward = @($targets | Where-Object Renderer -ne 'forward_plus')
    $compatibility = @($targets | Where-Object Renderer -eq 'gl_compatibility')
    $unbaked = [System.Collections.Generic.List[string]]::new()
    $unitProps = [System.Collections.Generic.List[string]]::new()
    $forwardOnly = [System.Collections.Generic.List[string]]::new()
    $notInCompatibility = [System.Collections.Generic.List[string]]::new()
    $notInMobile = [System.Collections.Generic.List[string]]::new()
    $alwaysProbes = [System.Collections.Generic.List[string]]::new()
    $hasAttributes = $false
    # Contact shadows (#408) are a project setting, drawn by Forward+ only (Godot's docs).
    if ($ProjectGodot -match '(?m)^lights_and_shadows/contact_shadow/enabled=true\s*$') { $forwardOnly.Add('project.godot contact shadows') }
    # Post-processing (#414): TAA and FSR are Forward+ only; Compatibility has no screen-space AA or depth of field, and
    # hardly any glow from lit surfaces. Godot warns once at run time and draws without them. Each target reads a setting
    # as Godot does: its feature-tag override (use_taa.android, then .mobile; .web) over the plain key.
    $forTarget = { param([string]$Key, $Target)
        foreach ($tag in @($Target.Tags) + @('')) {
            $name = if ($tag) { "$Key.$tag" } else { $Key }
            $m = [regex]::Match($ProjectGodot, "(?m)^$([regex]::Escape($name))=(?<v>\S+)\s*$")
            if ($m.Success) { return $m.Groups['v'].Value }
        }
        return $null
    }
    $forwardOnlyPost = [System.Collections.Generic.List[string]]::new()
    $notForwardPost = [System.Collections.Generic.List[object]]::new()
    foreach ($target in @($targets | Where-Object Renderer -ne 'forward_plus')) {
        $items = [System.Collections.Generic.List[string]]::new()
        if ((& $forTarget 'anti_aliasing/quality/use_taa' $target) -eq 'true') { $items.Add('TAA (anti_aliasing/quality/use_taa)') }
        $mode = & $forTarget 'scaling_3d/mode' $target
        if ($mode -in '1', '2') { $items.Add("$(if ($mode -eq '1') { 'FSR 1.0' } else { 'FSR 2.2' }) (scaling_3d/mode)") }
        if ($items.Count) { $notForwardPost.Add($target); foreach ($item in $items) { if (-not $forwardOnlyPost.Contains("project.godot $item")) { $forwardOnlyPost.Add("project.godot $item") } } }
    }
    $notInCompatibilityPost = [System.Collections.Generic.List[string]]::new()
    foreach ($target in @($targets | Where-Object Renderer -eq 'gl_compatibility')) {
        $aa = & $forTarget 'anti_aliasing/quality/screen_space_aa' $target
        $item = "project.godot $(if ($aa -eq '1') { 'FXAA' } else { 'SMAA' }) (anti_aliasing/quality/screen_space_aa)"
        if ($aa -in '1', '2' -and -not $notInCompatibilityPost.Contains($item)) { $notInCompatibilityPost.Add($item) }
    }
    $files = @(Find-ProjectFiles $ProjectDir '*.tscn') + @(Find-ProjectFiles $ProjectDir '*.tres')
    foreach ($file in $files) {
        $path = [System.IO.Path]::GetRelativePath($ProjectDir, $file.FullName) -replace '\\', '/'
        if ($path -match '^(addons|tests?)/') { continue }
        $type = ''; $name = ''; $start = 0; $number = 0; $props = @{}; $resourceType = ''
        $fileAlways = [System.Collections.Generic.List[string]]::new()
        $close = {
            if ($type -eq 'LightmapGI' -and -not $props.ContainsKey('light_data')) { $unbaked.Add("res://${path}:$start $name") }
            if ($type -eq 'VoxelGI') { $forwardOnly.Add("res://${path}:$start VoxelGI $name") }
            if ($type -eq 'FogVolume') { $forwardOnly.Add("res://${path}:$start FogVolume $name") }
            foreach ($p in 'sdfgi_enabled', 'ssil_enabled', 'ssr_enabled', 'volumetric_fog_enabled') { if ($type -eq 'Environment' -and $props[$p] -eq 'true') { $forwardOnly.Add("res://${path}:$start Environment $p") } }
            # SSAO: Forward+ and Compatibility draw it, Mobile does not (tests/Test-Shadows.ps1).
            if ($type -eq 'Environment' -and $props['ssao_enabled'] -eq 'true') { $notInMobile.Add("res://${path}:$start Environment ssao_enabled") }
            if ($type -eq 'ReflectionProbe' -and $props['update_mode'] -eq '1') { $fileAlways.Add("res://${path}:$start $name") }
            if ($type -eq 'CameraAttributesPractical') {
                foreach ($p in 'dof_blur_far_enabled', 'dof_blur_near_enabled') { if ($props[$p] -eq 'true') { $notInCompatibilityPost.Add("res://${path}:$start CameraAttributesPractical $p") } }
            }
            if ($type -eq 'Environment' -and $props['glow_enabled'] -eq 'true') { $notInCompatibilityPost.Add("res://${path}:$start Environment glow_enabled (hardly from lit surfaces)") }
            if ($type -match 'Light3D$') {
                if (-not $physical) { foreach ($p in 'light_temperature', 'light_intensity_lux', 'light_intensity_lumens') { if ($props.ContainsKey($p)) { $unitProps.Add("res://${path}:$start $name $p") } } }
                if ($props.ContainsKey('light_projector')) { $notInCompatibility.Add("res://${path}:$start $name light_projector") }
                if ($type -eq 'AreaLight3D' -and $props['shadow_enabled'] -eq 'true') { $notInCompatibility.Add("res://${path}:$start $name AreaLight3D shadows") }
                if ($type -eq 'AreaLight3D' -and $props.ContainsKey('area_texture')) { $notInCompatibility.Add("res://${path}:$start $name AreaLight3D area_texture") }
            }
        }
        foreach ($line in [System.IO.File]::ReadLines($file.FullName)) {
            $number++
            if ($line.StartsWith('[')) {
                & $close
                $props = @{}; $start = $number
                $t = [regex]::Match($line, '\btype="(?<t>[^"]+)"')
                $type = if ($t.Success) { $t.Groups['t'].Value } else { '' }
                if ($line.StartsWith('[gd_resource')) { $resourceType = $type; $type = '' }
                elseif ($line.StartsWith('[resource]')) { $type = $resourceType }
                $n = [regex]::Match($line, '\bname="(?<n>[^"]+)"')
                $name = if ($n.Success) { $n.Groups['n'].Value } else { '' }
                if ($type -like 'CameraAttributes*') { $hasAttributes = $true }
                continue
            }
            $eq = $line.IndexOf(' = ')
            if ($eq -gt 0) { $props[$line.Substring(0, $eq)] = $line.Substring($eq + 3) }
        }
        & $close
        # One probe that renders its six faces every frame is the most Godot's ReflectionProbe reference advises in a scene.
        # Counted per scene file: probes a level gets by instancing or inheriting another scene are not added up.
        if ($fileAlways.Count -gt 1) { $alwaysProbes.AddRange($fileAlways) }
    }
    # The same in scripts (#481). One that asks for the renderer or the platform may already leave the effect off there: INFO.
    $code = Get-ScriptRenderEffects $ProjectDir
    if ($code.Attributes) { $hasAttributes = $true }
    $guardedUses = [System.Collections.Generic.List[string]]::new()
    foreach ($use in $code.Uses) {
        if ($use.Guarded) { if ($use.Kind -in 'forwardOnly', 'forwardOnlyPost') { $guardedUses.Add($use.Item) }; continue }
        switch ($use.Kind) {
            'forwardOnly' { $forwardOnly.Add($use.Item) }
            'notInMobile' { $notInMobile.Add($use.Item) }
            'notInCompatibilityPost' { $notInCompatibilityPost.Add($use.Item) }
            'forwardOnlyPost' {
                $forwardOnlyPost.Add($use.Item)
                foreach ($target in $notForward) { if (-not $notForwardPost.Contains($target)) { $notForwardPost.Add($target) } }
            }
        }
    }
    $list = { param($Items) (@($Items | Select-Object -First 3) -join '; ') + $(if (@($Items).Count -gt 3) { " and $(@($Items).Count - 3) more" } else { '' }) }
    if ($unbaked.Count) {
        $problems.Add([pscustomobject]@{ Status = 'INFO'; Message = "LightmapGI with no baked lightmap (no light_data), so it lights nothing yet: $(& $list $unbaked)"
                Fix = 'Bake it in the editor (select the LightmapGI, Bake Lightmaps) on a machine with Vulkan, Direct3D 12 or Metal; meshes need UV2 and a Static bake mode (lighting skill)' })
    }
    if ($unitProps.Count) {
        $problems.Add([pscustomobject]@{ Status = 'WARN'; Message = "Physical light units are off, so these do nothing (Godot neither applies nor saves them): $(& $list $unitProps)"
                Fix = 'Turn on Rendering > Lights and Shadows > Use Physical Light Units and add CameraAttributes, or set light_color and light_energy instead (lighting skill)' })
    }
    if ($physical -and -not $hasAttributes) {
        $problems.Add([pscustomobject]@{ Status = 'WARN'; Message = 'Physical light units are on, but no scene or resource has CameraAttributes and no script makes one: a sun of 100,000 lux with no exposure draws a white screen'
                Fix = 'Give the WorldEnvironment (camera_attributes) or the Camera3D (attributes) a CameraAttributesPhysical or CameraAttributesPractical (lighting skill)' })
    }
    if ($notForward.Count -and $forwardOnly.Count) {
        $problems.Add([pscustomobject]@{ Status = 'WARN'; Message = "VoxelGI, SDFGI, SSIL, SSR, contact shadows and volumetric fog (FogVolume too) are Forward+ only, but $((@($notForward | ForEach-Object { & $describe $_ })) -join ' and '): $(& $list $forwardOnly)"
                Fix = 'Use LightmapGI and ReflectionProbes (or the kit''s planar reflection template for a floor or water), which every renderer draws, and depth or height fog for volumetric fog; or switch to Forward+; a script sets them only where RenderingServer.get_current_rendering_method() is "forward_plus" (lighting skill, atmosphere.md)' })
    }
    if ($notForward.Count -and $guardedUses.Count) {
        $problems.Add([pscustomobject]@{ Status = 'INFO'; Message = "Scripts that ask for the renderer or the platform turn on Forward+ only effects; $((@($notForward | ForEach-Object { & $describe $_ })) -join ' and '): $(& $list $guardedUses)"
                Fix = 'Check that the script leaves them off there: doctor reads the assignment, not the condition around it (lighting skill)' })
    }
    if ($compatibility.Count -and $notInCompatibility.Count) {
        $problems.Add([pscustomobject]@{ Status = 'INFO'; Message = "Compatibility ($((@($compatibility | ForEach-Object Name)) -join ', ')) does not draw light projectors, area-light shadows or area-light textures: $(& $list $notInCompatibility)"
                Fix = 'Expect them only on Forward+ and Mobile, or fake the pattern with a Decal or an emissive mesh (lighting skill)' })
    }
    if ($notForwardPost.Count) {
        $problems.Add([pscustomobject]@{ Status = 'WARN'; Message = "TAA and FSR upscaling are Forward+ only, but $((@($notForwardPost | ForEach-Object { & $describe $_ })) -join ' and '), which draws without them (FSR as bilinear): $(& $list $forwardOnlyPost)"
                Fix = 'Use MSAA there, with FXAA or SMAA on Mobile: override the setting for those targets (use_taa.mobile=false, scaling_3d/mode.web=0) or set the quality tier per renderer at run time (godot-shaders-vfx, post-processing.md)' })
    }
    if ($compatibility.Count -and $notInCompatibilityPost.Count) {
        $problems.Add([pscustomobject]@{ Status = 'INFO'; Message = "Compatibility ($((@($compatibility | ForEach-Object Name)) -join ', ')) draws no FXAA, SMAA or depth of field, and its glow takes surfaces bright by themselves (emission or an unshaded colour well above 2), and lit ones only when very bright: $(& $list $notInCompatibilityPost)"
                Fix = 'Use MSAA for edges; for bloom there, make what should glow emissive, or bright in an unshaded shader (godot-shaders-vfx, post-processing.md)' })
    }
    $mobile = @($targets | Where-Object Renderer -eq 'mobile')
    if ($mobile.Count -and $notInMobile.Count) {
        $problems.Add([pscustomobject]@{ Status = 'INFO'; Message = "Mobile ($((@($mobile | ForEach-Object Name)) -join ', ')) does not draw SSAO: $(& $list $notInMobile)"
                Fix = 'Bake ambient occlusion into a lightmap or the textures for Mobile, or accept the flatter corners there (lighting skill, shadows.md)' })
    }
    if ($alwaysProbes.Count) {
        $problems.Add([pscustomobject]@{ Status = 'WARN'; Message = "More than one ReflectionProbe in a scene file updates every frame (update_mode Always), each rendering six views a frame: $(& $list $alwaysProbes)"
                Fix = 'Keep Always for the one probe near fast-moving reflective things and set the others to Once (lighting skill, shadows.md)' })
    }
    return @($problems)
}

# GDScript overrides of Node3D's _enter_world/_exit_world: Godot 4.7.2 calls them, 4.8.0 removed the virtuals and calls
# neither, with no warning (measured on both). NOTIFICATION_ENTER_WORLD/EXIT_WORLD in _notification works on both. Only a
# script that is a 3D node counts: its extends chain, through class_name and res:// or relative-path scripts (the game's
# and its add-ons'), ends at an engine Node3D: one named ...3D, or one of the few without the suffix
# ($script:Node3DWithout3D, ClassDB's Node3D inheritors on 4.7.2 and 4.8.0). A 2D or plain node's method of that name is
# just a method. Only the game's own scripts are reported: an add-on's are its author's to fix.
$script:Node3DWithout3D = [System.Collections.Generic.HashSet[string]]::new([string[]]@(
    'Decal', 'FogVolume', 'GridMap', 'LightmapGI', 'LightmapProbe', 'OpenXRCompositionLayer', 'OpenXRCompositionLayerCylinder',
    'OpenXRCompositionLayerEquirect', 'OpenXRCompositionLayerQuad', 'OpenXRHand', 'OpenXRRenderModel', 'OpenXRRenderModelManager',
    'OpenXRVisibilityMask', 'ReflectionProbe', 'RootMotionView', 'VoxelGI'), [System.StringComparer]::Ordinal)
function Get-WorldCallbackProblem([string]$ProjectDir, [string]$GodotVersion) {
    $scripts = @{}   # res:// path -> @{ Extends (a class name or res:// path); Text; Own (not an add-on's) }
    $byName = @{}    # class_name -> res:// path
    $addons = Join-Path $ProjectDir 'addons'
    $files = @(foreach ($file in @(Find-ProjectFiles $ProjectDir '*.gd')) { @{ File = $file; Own = $true } }) +
        @(if (Test-Path -LiteralPath $addons -PathType Container) {
            foreach ($file in @(Get-ChildItem -LiteralPath $addons -Recurse -File -Filter '*.gd')) { @{ File = $file; Own = $false } }
        })
    foreach ($entry in $files) {
        $text = [System.IO.File]::ReadAllText($entry.File.FullName)
        $res = 'res://' + [System.IO.Path]::GetRelativePath($ProjectDir, $entry.File.FullName).Replace('\', '/')
        $match = [regex]::Match($text, '(?m)^(?:class_name\s+\w+\s+)?extends\s+(?<e>"[^"]+"|''[^'']+''|[\w.]+)')
        $extends = if ($match.Success) { $match.Groups['e'].Value } else { 'RefCounted' }
        if ($extends -match '^["'']') {
            # A quoted path: res://, or relative to the script's own folder.
            $extends = $extends.Trim('"', "'")
            if ($extends -notlike 'res://*') {
                $folder = $res.Substring('res://'.Length, $res.LastIndexOf('/') - 'res://'.Length + 1)
                $full = [System.IO.Path]::GetFullPath([System.IO.Path]::Join($ProjectDir, $folder, $extends))
                $extends = 'res://' + [System.IO.Path]::GetRelativePath($ProjectDir, $full).Replace('\', '/')
            }
        }
        $scripts[$res] = @{ Extends = $extends; Text = $text; Own = $entry.Own }
        $name = [regex]::Match($text, '(?m)^class_name\s+(?<n>\w+)')
        if ($name.Success) { $byName[$name.Groups['n'].Value] = $res }
    }
    $found = @(foreach ($res in @($scripts.Keys | Sort-Object)) {
        if (-not $scripts[$res].Own -or $scripts[$res].Text -notmatch '(?m)^\s*func\s+_(enter|exit)_world\s*\(') { continue }
        # Up the chain to the engine class (at most 32 steps, so a cycle ends); a script it cannot find is not a 3D node.
        $base = $scripts[$res].Extends
        for ($step = 0; $step -lt 32; $step++) {
            $next = if ($base -like 'res://*') { $base } elseif ($byName.ContainsKey($base)) { $byName[$base] } else { $null }
            if (-not $next) { break }
            $base = if ($scripts.ContainsKey($next)) { $scripts[$next].Extends } else { '' }
        }
        if ($base -cmatch '^\w+3D$' -or $script:Node3DWithout3D.Contains($base)) { $res.Substring('res://'.Length) }
    })
    if ($found.Count -eq 0) { return $null }
    $list = "$(@($found | Select-Object -First 3) -join ', ')$(if ($found.Count -gt 3) { " and $($found.Count - 3) more" })"
    $fix = 'Move the body into _notification(what), under what == NOTIFICATION_ENTER_WORLD (or NOTIFICATION_EXIT_WORLD), which works on 4.7 and 4.8'
    if ($GodotVersion -match '^(?<a>\d+)\.(?<b>\d+)' -and [version]::new([int]$Matches.a, [int]$Matches.b) -ge [version]'4.8') {
        return [pscustomobject]@{ Status = 'FAIL'; Message = "_enter_world/_exit_world in $list never run: Godot 4.8 removed these Node3D callbacks"; Fix = $fix }
    }
    return [pscustomobject]@{ Status = 'WARN'; Message = "_enter_world/_exit_world in $list stop running on Godot 4.8, which removed these Node3D callbacks"; Fix = $fix }
}

# The deprecated animation APIs older material teaches (#415), which all still run on 4.8, so warnings: SkeletonIK3D
# (deprecated since 4.0; SkeletonModifier3D's IK solvers replace it, TwoBoneIK3D for limbs since 4.6) in a scene, GDScript
# or C#; Skeleton3D's global pose override (deprecated since 4.3, when modifiers took over: a SkeletonModifier3D sets
# poses now); and the _process_modification override a custom SkeletonModifier3D had before 4.5
# (_process_modification_with_delta since). The game's own files only, not addons/ or tests/. A comment or a string is
# not a use: in scripts, string literals are emptied and then comments cut, line by line (a multi-line string is not).
function Get-DeprecatedAnimationProblems([string]$ProjectDir) {
    $found = @{ Ik = [System.Collections.Generic.List[string]]::new(); Override = [System.Collections.Generic.List[string]]::new()
        Modification = [System.Collections.Generic.List[string]]::new() }
    $patterns = @{
        '*.tscn' = @{ Strip = @('^\s*;.*$'); Ik = '(?m)^\[node [^\]]*type="SkeletonIK3D"' }
        '*.gd'   = @{ Strip = @('"(?:[^"\\]|\\.)*"|''(?:[^''\\]|\\.)*''', '#.*$'); Ik = '\bSkeletonIK3D\b'
            Modification = '(?m)^\s*func\s+_process_modification\s*\('
            Override = '\b(set_bone_global_pose_override|get_bone_global_pose_override|clear_bones_global_pose_override|get_bone_global_pose_no_override)\s*\(' }
        '*.cs'   = @{ Strip = @('@?"(?:[^"\\]|\\.)*"', '//.*$'); Ik = '\bSkeletonIK3D\b'; Modification = '\boverride\s+void\s+_ProcessModification\s*\('
            Override = '\b(SetBoneGlobalPoseOverride|GetBoneGlobalPoseOverride|ClearBonesGlobalPoseOverride|GetBoneGlobalPoseNoOverride)\s*\(' }
    }
    foreach ($filter in @($patterns.Keys | Sort-Object)) {
        $rule = $patterns[$filter]
        foreach ($file in @(Find-ProjectFiles $ProjectDir $filter)) {
            $path = [System.IO.Path]::GetRelativePath($ProjectDir, $file.FullName) -replace '\\', '/'
            if ($path -match '^(addons|tests?)/') { continue }
            $lines = foreach ($line in [System.IO.File]::ReadAllLines($file.FullName)) {
                foreach ($strip in $rule.Strip) { $line = $line -replace $strip, '' }
                $line
            }
            $text = @($lines) -join "`n"
            foreach ($kind in 'Ik', 'Override', 'Modification') {
                if ($rule.ContainsKey($kind) -and $text -match $rule[$kind]) { $found[$kind].Add($path) }
            }
        }
    }
    $list = { param($Paths) "$(@($Paths | Select-Object -First 3) -join ', ')$(if ($Paths.Count -gt 3) { " and $($Paths.Count - 3) more" })" }
    $problems = [System.Collections.Generic.List[object]]::new()
    if ($found.Ik.Count) {
        $problems.Add([pscustomobject]@{ Status = 'WARN'; Message = "SkeletonIK3D is deprecated since Godot 4.0: $(& $list $found.Ik)"
                Fix = 'Use a SkeletonModifier3D IK solver under the Skeleton3D: TwoBoneIK3D for arms and legs, FABRIK3D or CCDIK3D for chains, LookAtModifier3D for heads (animation skill, rigging.md)' })
    }
    if ($found.Override.Count) {
        $problems.Add([pscustomobject]@{ Status = 'WARN'; Message = "Skeleton3D's global pose override is deprecated since Godot 4.3: $(& $list $found.Override)"
                Fix = 'Set the pose from a SkeletonModifier3D under the Skeleton3D (set_bone_global_pose in _process_modification_with_delta), which blends with influence and runs in order after the animation (animation skill, rigging.md)' })
    }
    if ($found.Modification.Count) {
        $problems.Add([pscustomobject]@{ Status = 'WARN'; Message = "_process_modification is deprecated since Godot 4.5: $(& $list $found.Modification)"
                Fix = 'Override _process_modification_with_delta(delta) (C#: _ProcessModificationWithDelta) instead, which also gives the frame time' })
    }
    return @($problems)
}

# Scattered copies (#410): in one scene file, at least $script:MultiMeshCandidateMin MeshInstance3D nodes with the same
# mesh and materials, or instances of the same model file (.glb, .gltf, .fbx, .obj, .blend), with no script of their own
# and nothing that moves them above them in the file (a physics body, a PathFollow3D, or a node with a script other than
# the scene's root). Each is culled on its own, and under Compatibility drawn on its own (Forward+ merges the draws):
# measured in Godot 4.8 (tests/Test-Geometry.ps1), 10,000 such nodes cost over three times the render CPU of one
# MultiMeshInstance3D of 10,000. INFO: copies that collide one by one or break are better as nodes. Copies a scene gets
# by instancing other scenes are not added up; add-ons and tests are skipped.
$script:MultiMeshCandidateMin = 100
$script:MovingNodeTypes = '^(RigidBody3D|CharacterBody3D|AnimatableBody3D|VehicleBody3D|PhysicalBone3D|PathFollow3D|SoftBody3D)$'
function Get-MultiMeshCandidates([string]$ProjectDir) {
    $found = [System.Collections.Generic.List[string]]::new()
    foreach ($file in @(Find-ProjectFiles $ProjectDir '*.tscn')) {
        if ($file.Length -gt 8MB) { continue }
        $path = [System.IO.Path]::GetRelativePath($ProjectDir, $file.FullName) -replace '\\', '/'
        if ($path -match '^(addons|tests?)/') { continue }
        $ext = @{}       # ext_resource id -> res:// path
        $copies = [System.Collections.Generic.List[object]]::new()   # @{ Name; Parent }
        $moving = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::Ordinal)
        $node = $null; $props = @{}
        $close = {
            if ($null -eq $node) { return }
            if ($node.Type -match $script:MovingNodeTypes -or ($null -ne $node.Parent -and $props.ContainsKey('script'))) { [void]$moving.Add($node.Path) }
            if ($null -eq $node.Key -or $props.ContainsKey('script')) { return }
            if ($node.Key -eq 'mesh') {
                if (-not $props.ContainsKey('mesh')) { return }
                $mesh = $props['mesh']
                $em = [regex]::Match($mesh, '^ExtResource\("(?<id>[^"]+)"\)$')
                if ($em.Success -and $ext.ContainsKey($em.Groups['id'].Value)) { $mesh = $ext[$em.Groups['id'].Value] }
                $materials = @($props.Keys | Where-Object { $_ -eq 'material_override' -or $_ -like 'surface_material_override/*' } | Sort-Object | ForEach-Object { "$_=$($props[$_])" }) -join ' '
                $copies.Add(@{ Name = "$mesh$(if ($materials) { " ($materials)" })"; Parent = $node.Parent })
            } else {
                $copies.Add(@{ Name = "$($node.Key) instances"; Parent = $node.Parent })
            }
        }
        foreach ($line in [System.IO.File]::ReadLines($file.FullName)) {
            if ($line.StartsWith('[')) {
                & $close
                $node = $null; $props = @{}
                if ($line.StartsWith('[ext_resource')) {
                    $id = [regex]::Match($line, '\bid="(?<v>[^"]+)"'); $p = [regex]::Match($line, '\bpath="(?<v>[^"]+)"')
                    if ($id.Success -and $p.Success) { $ext[$id.Groups['v'].Value] = $p.Groups['v'].Value }
                } elseif ($line.StartsWith('[node')) {
                    $n = [regex]::Match($line, '\bname="(?<v>[^"]+)"'); $pa = [regex]::Match($line, '\bparent="(?<v>[^"]*)"'); $ty = [regex]::Match($line, '\btype="(?<v>[^"]+)"')
                    $parent = if ($pa.Success) { $pa.Groups['v'].Value } else { $null }
                    $own = if ($null -eq $parent) { '.' } elseif ($parent -eq '.') { $n.Groups['v'].Value } else { "$parent/$($n.Groups['v'].Value)" }
                    $key = $null
                    $instance = [regex]::Match($line, '\binstance=ExtResource\("(?<id>[^"]+)"\)')
                    if ($instance.Success) {
                        $model = if ($ext.ContainsKey($instance.Groups['id'].Value)) { $ext[$instance.Groups['id'].Value] } else { '' }
                        if ($model -match '\.(glb|gltf|fbx|obj|blend)$') { $key = $model }
                    } elseif ($ty.Success -and $ty.Groups['v'].Value -eq 'MeshInstance3D') { $key = 'mesh' }
                    $node = @{ Path = $own; Parent = $parent; Type = $(if ($ty.Success) { $ty.Groups['v'].Value } else { '' }); Key = $key }
                }
                continue
            }
            $eq = $line.IndexOf(' = ')
            if ($eq -gt 0) { $props[$line.Substring(0, $eq)] = $line.Substring($eq + 3) }
        }
        & $close
        # A copy under something that moves it (its parent, or any node above) moves too.
        $counts = [ordered]@{}
        foreach ($copy in $copies) {
            $above = $copy.Parent; $moves = $false
            while ($above) {
                if ($moving.Contains($above)) { $moves = $true; break }
                $above = if ($above -eq '.') { '' } elseif ($above.Contains('/')) { $above.Substring(0, $above.LastIndexOf('/')) } else { '.' }
            }
            if ($moves) { continue }
            $counts[$copy.Name] = 1 + $(if ($counts.Contains($copy.Name)) { $counts[$copy.Name] } else { 0 })
        }
        foreach ($entry in $counts.GetEnumerator()) {
            if ($entry.Value -ge $script:MultiMeshCandidateMin) { $found.Add("res://$path $($entry.Value) x $($entry.Key)") }
        }
    }
    if (-not $found.Count) { return $null }
    $list = (@($found | Select-Object -First 3) -join '; ') + $(if ($found.Count -gt 3) { " and $($found.Count - 3) more" } else { '' })
    return [pscustomobject]@{ Status = 'INFO'
        Message = "At least $($script:MultiMeshCandidateMin) copies of one mesh in a scene file, each culled on its own (and drawn on its own under Compatibility); one MultiMeshInstance3D culls and draws them as one: $list"
        Fix = 'Scatter static copies with a MultiMeshInstance3D (the editor''s MultiMesh > Populate Surface, or MultiMesh.set_instance_transform in code), with their collision shapes on one StaticBody3D; keep as nodes the copies that collide one by one or break (asset-pipeline skill, geometry.md)' }
}

# Foliage edges (#413): a StandardMaterial3D or ORMMaterial3D cut by alpha scissor or alpha hash without
# alpha_antialiasing_mode, or a spatial shader (a file, or one saved inside a scene or resource) that sets
# ALPHA_SCISSOR_THRESHOLD or ALPHA_HASH_SCALE without render_mode alpha_to_coverage, shimmers as the camera moves where
# MSAA is on: under Forward+ and Mobile alpha to coverage flipped 4 to 5 times fewer pixels (tests/Test-Foliage.ps1).
# INFO, and only for a target that draws 3D with MSAA and a renderer that honours it: the desktop (msaa_3d,
# rendering_method), phones (their .mobile overrides, Mobile by default) and the web (.web, Compatibility by default).
# Compatibility ignores alpha to coverage, and without MSAA it does nothing.
function Get-FoliageAlphaProblems([string]$ProjectDir, [string]$ProjectGodot) {
    $setting = { param([string]$Key) if ($ProjectGodot -match "(?m)^$([regex]::Escape($Key))=(?<v>.*)$") { $Matches.v.Trim().Trim('"') } else { $null } }
    $targets = @(
        @{ Name = 'the desktop'; Tag = '' ; Renderer = 'forward_plus' },
        @{ Name = 'phones'; Tag = '.mobile'; Renderer = 'mobile' },
        @{ Name = 'the web'; Tag = '.web'; Renderer = 'gl_compatibility' })
    $plainRenderer = & $setting 'renderer/rendering_method'
    $plainMsaa = & $setting 'anti_aliasing/quality/msaa_3d'
    $where = @(foreach ($target in $targets) {
        $renderer = & $setting "renderer/rendering_method$($target.Tag)"
        if (-not $renderer) { $renderer = if ($target.Tag) { $target.Renderer } elseif ($plainRenderer) { $plainRenderer } else { $target.Renderer } }
        $msaa = & $setting "anti_aliasing/quality/msaa_3d$($target.Tag)"
        if ($null -eq $msaa) { $msaa = $plainMsaa }
        if ($msaa -match '^[1-9]$' -and $renderer -ne 'gl_compatibility') { $target.Name }
    })
    if (-not $where.Count) { return $null }
    $found = [System.Collections.Generic.List[string]]::new()
    $cuts = { param([string]$Code) $Code -match '(?m)^\s*shader_type\s+spatial\b' -and $Code -match '\b(ALPHA_SCISSOR_THRESHOLD|ALPHA_HASH_SCALE)\s*=' -and $Code -notmatch '(?m)^\s*render_mode\b[^;]*\balpha_to_coverage' }
    $files = @(@(Find-ProjectFiles $ProjectDir '*.tres') + @(Find-ProjectFiles $ProjectDir '*.tscn') + @(Find-ProjectFiles $ProjectDir '*.gdshader'))
    foreach ($file in $files) {
        if ($file.Length -gt 8MB) { continue }
        $path = [System.IO.Path]::GetRelativePath($ProjectDir, $file.FullName) -replace '\\', '/'
        if ($path -match '^(addons|tests?)/') { continue }
        $text = [System.IO.File]::ReadAllText($file.FullName)
        if ($file.Extension -eq '.gdshader') {
            if (& $cuts $text) { $found.Add("res://$path") }
            continue
        }
        $lineOf = { param([int]$Index) 1 + ([regex]::Matches($text.Substring(0, $Index), "`n")).Count }
        foreach ($m in [regex]::Matches($text, '(?ms)^\[(?<kind>gd_resource|sub_resource)\s[^\]]*\btype="(?<type>StandardMaterial3D|ORMMaterial3D|Shader)"[^\]]*\](?<body>.*?)(?=^\[|\z)')) {
            $body = $m.Groups['body'].Value
            # A .tres keeps its values under [resource], after the header and any sub-resources.
            if ($m.Groups['kind'].Value -eq 'gd_resource') {
                $resource = [regex]::Match($text, '(?ms)^\[resource\]\s*$(?<body>.*?)(?=^\[|\z)')
                $body = if ($resource.Success) { $resource.Groups['body'].Value } else { '' }
            }
            $id = [regex]::Match($m.Value, '\bid="(?<v>[^"]+)"')
            $label = "res://${path}:$(& $lineOf $m.Index)$(if ($id.Success) { " $($id.Groups['v'].Value)" })"
            if ($m.Groups['type'].Value -eq 'Shader') {
                # A shader saved inside the file: its code is one string with \" and \n escapes.
                $code = [regex]::Match($body, '(?ms)^code = "(?<c>(?:[^"\\]|\\.)*)"')
                if ($code.Success -and (& $cuts ([regex]::Unescape($code.Groups['c'].Value)))) { $found.Add($label) }
                continue
            }
            if ($body -notmatch '(?m)^transparency = [23]\s*$') { continue }
            if ($body -match '(?m)^alpha_antialiasing_mode = [12]\s*$') { continue }
            $found.Add($label)
        }
    }
    if (-not $found.Count) { return $null }
    $list = (@($found | Select-Object -First 5) -join '; ') + $(if ($found.Count -gt 5) { " and $($found.Count - 5) more" } else { '' })
    return [pscustomobject]@{ Status = 'INFO'
        Message = "MSAA is on for 3D on $($where -join ' and '), but $($found.Count) material$(if ($found.Count -ne 1) { 's' }) cut$(if ($found.Count -eq 1) { 's' }) leaves or grass with alpha scissor or hash without alpha to coverage, so their edges shimmer as the camera moves: $list"
        Fix = 'Set alpha_antialiasing_mode to Alpha To Coverage (Transparency > Alpha Antialiasing), or add alpha_to_coverage to a shader''s render_mode; Compatibility ignores it (godot-shaders-vfx skill, foliage.md)' }
}
# Physics (#416). The project's scripts and scenes outside addons/ and tests/, read once for both rules below.
function Get-PhysicsSources([string]$ProjectDir) {
    $files = @(@(Find-ProjectFiles $ProjectDir '*.tscn') + @(Find-ProjectFiles $ProjectDir '*.gd') + @(Find-ProjectFiles $ProjectDir '*.cs'))
    return @(foreach ($file in $files) {
        if ($file.Length -gt 8MB) { continue }
        $path = [System.IO.Path]::GetRelativePath($ProjectDir, $file.FullName) -replace '\\', '/'
        if ($path -match '^(addons|tests?)/') { continue }
        [pscustomobject]@{ Path = "res://$path"; Extension = $file.Extension; Text = [System.IO.File]::ReadAllText($file.FullName) }
    })
}

# A project whose scenes or scripts make 3D rigid, vehicle, soft or ragdoll bodies with physics/3d/physics_engine unset or
# DEFAULT runs GodotPhysics3D, whatever an agent assumes: a car scraping its body along the floor in a turn leaned 12 degrees
# under "GodotPhysics3D", the same with the setting missing and with DEFAULT, and stayed level under "Jolt Physics"; Jolt took under half the time for a heap of 1,600 boxes and for a cloth (tests/Test-Physics.ps1).
# INFO: both engines are supported; the note says which one runs.
function Get-PhysicsEngineProblem([string]$ProjectGodot, $Sources) {
    $engine = if ($ProjectGodot -match '(?m)^3d/physics_engine="(?<v>[^"]*)"') { $Matches.v } else { '' }
    if ($engine -and $engine -ne 'DEFAULT') { return $null }
    $kinds = 'RigidBody3D|VehicleBody3D|SoftBody3D|PhysicalBone3D'
    $found = @(foreach ($source in $Sources) {
        $makes = if ($source.Extension -eq '.tscn') { $source.Text -match "(?m)^\[node [^\]]*\btype=`"($kinds)`"" } else { $source.Text -match "\b($kinds)\.new\(|\bnew\s+($kinds)\s*[\(\{]" }
        if ($makes) { $source.Path }
    })
    if (-not $found.Count) { return $null }
    $list = (@($found | Select-Object -First 3) -join ', ') + $(if ($found.Count -gt 3) { " and $($found.Count - 3) more" } else { '' })
    return [pscustomobject]@{ Status = 'INFO'
        Message = "3D bodies ($list) run on GodotPhysics3D: physics/3d/physics_engine is $(if ($engine) { 'DEFAULT' } else { 'not set' }), and that is GodotPhysics, not Jolt"
        Fix = 'Say which engine the game uses: Project Settings > Physics > 3D > Physics Engine, 3d/physics_engine="Jolt Physics" (or "GodotPhysics3D") under [physics]; they differ in cost for heaps of bodies and cloth (physics skill)' }
}

# A script that makes RigidBody3D nodes at runtime (RigidBody3D.new(), new RigidBody3D(), or instancing a scene whose
# root is one, named by path or uid) and never frees anything piles up bodies if it makes them more than once: each
# keeps costing until it sleeps, and a heap of 1,600 took 18 ms a tick under GodotPhysics (tests/Test-Physics.ps1).
# A body scene whose own root script frees it (a grenade that queue_frees on impact) does not count. INFO, since a
# script may make a fixed number once or hand its bodies to another that frees them; a DebrisPool
# (ci/godot/templates/physics) reuses its bodies and is skipped.
function Get-UncappedBodyProblem($Sources) {
    $frees = '\bqueue_free\b|\bQueueFree\b|\.free\(\)|\.Free\(\)'
    $byPath = @{}
    foreach ($source in $Sources) { $byPath[$source.Path] = $source }
    $bodyScenes = @(foreach ($source in $Sources) {
        if ($source.Extension -ne '.tscn') { continue }
        $root = [regex]::Match($source.Text, '(?ms)^\[node (?<head>[^\]]*)\](?<body>.*?)(?=^\[|\z)')
        if (-not $root.Success -or $root.Groups['head'].Value -match '\bparent=' -or $root.Groups['head'].Value -notmatch '\btype="RigidBody3D"') { continue }
        $rootScript = [regex]::Match($root.Groups['body'].Value, '(?m)^script = ExtResource\("(?<id>[^"]+)"\)')
        if ($rootScript.Success) {
            $id = [regex]::Escape($rootScript.Groups['id'].Value)
            $ext = [regex]::Match($source.Text, "(?m)^\[ext_resource [^\]]*\bpath=`"(?<path>[^`"]+)`"[^\]]*\bid=`"$id`"")
            if ($ext.Success -and $byPath.ContainsKey($ext.Groups['path'].Value) -and $byPath[$ext.Groups['path'].Value].Text -match $frees) { continue }
        }
        $uid = [regex]::Match($source.Text, '^\[gd_scene [^\]]*\buid="(?<uid>uid://[^"]+)"')
        @($source.Path) + @(if ($uid.Success) { $uid.Groups['uid'].Value })
    })
    $found = @(foreach ($source in $Sources) {
        if ($source.Extension -eq '.tscn') { continue }
        $text = $source.Text
        if ($text -match '(?m)^\s*class_name\s+DebrisPool\b|\bclass\s+DebrisPool\b') { continue }
        $makes = $text -match '\bRigidBody3D\.new\(|\bnew\s+RigidBody3D\s*[\(\{]'
        if (-not $makes -and $text -match '\b(instantiate|Instantiate)\b') {
            foreach ($scene in $bodyScenes) {
                if ($text.Contains("`"$scene`"")) { $makes = $true; break }
            }
        }
        if (-not $makes) { continue }
        # queue_free also as a Callable (a timer's timeout.connect(body.queue_free)).
        if ($text -match $frees) { continue }
        $source.Path
    })
    if (-not $found.Count) { return $null }
    $list = (@($found | Select-Object -First 5) -join ', ') + $(if ($found.Count -gt 5) { " and $($found.Count - 5) more" } else { '' })
    return [pscustomobject]@{ Status = 'INFO'
        Message = "$($found.Count) script$(if ($found.Count -ne 1) { 's' }) make$(if ($found.Count -eq 1) { 's' }) RigidBody3D nodes at runtime and free$(if ($found.Count -eq 1) { 's' }) none: made more than once (each hit, shot or wave), they pile up without a cap: $list"
        Fix = 'Reuse a fixed number of bodies (ci/godot/templates/physics/debris_pool.gd, DebrisPool.cs), or free each after a lifetime; measure the count with bench -Sweep (physics skill)' }
}

# The shader baker (#419, Get-ShaderBakerPresets): a Forward+ or Mobile preset that leaves it off ships a game that
# compiles each pipeline the first time it is drawn, a hitch bench counts in pipelines.measured (INFO: Godot's ubershaders
# soften it, and baking costs export time). A preset that turns it on for a Compatibility build gets nothing (INFO).
function Get-ShaderBakerProblems([string]$ProjectDir) {
    $problems = [System.Collections.Generic.List[object]]::new()
    $presets = @(Get-ShaderBakerPresets $ProjectDir)
    $off = @($presets | Where-Object { -not $_.Enabled -and $_.Renderer -in 'forward_plus', 'mobile' } | ForEach-Object { "'$($_.Name)'" })
    if ($off.Count) {
        $problems.Add([pscustomobject]@{ Status = 'INFO'; Message = "The shader baker is off in $($off -join ', '): players compile each shader pipeline the first time it is drawn, a hitch (bench: pipelines.measured, hitches[].pipelines)"
                Fix = 'Export dialog > the preset > Shader Baker > Enabled (shader_baker/enabled=true under [preset.N.options]); a headless export cannot bake, so `export` then runs Godot with a display (performance skill)' })
    }
    $wasted = @($presets | Where-Object { $_.Enabled -and $_.Renderer -notin 'forward_plus', 'mobile' } | ForEach-Object { "'$($_.Name)'" })
    if ($wasted.Count) {
        $problems.Add([pscustomobject]@{ Status = 'INFO'; Message = "The shader baker is on in $($wasted -join ', '), which draws with Compatibility: Godot bakes for Forward+ and Mobile only"
                Fix = 'Turn it off there, or export that platform with Forward+ or Mobile' })
    }
    return @($problems)
}

# The files `init` and the kit's skills write into a game, as git pathspecs from the project folder. Never
# .claude/settings.local.json: that file is the machine's own.
$script:KitManagedFiles = @('AGENTS.md', 'CLAUDE.md', 'docs/kit-notes.md', 'docs/kit-help.md', '.claude/settings.json', '.mcp.json',
    '.github/workflows/hyperdot.yml', '.claude/skills', '.claude/agents', '.agents/skills')

# Kit files that git sees as new or changed, relative to the project folder: path, status (untracked, modified) and
# machinePath (the file names a drive or a home folder, so committing it would point other checkouts at this machine).
function Get-UncommittedKitFiles([string]$ProjectDir) {
    $found = [System.Collections.Generic.List[object]]::new()
    $gitRoot = Get-GitRoot $ProjectDir
    if (-not $gitRoot) { return @() }
    $prefix = "$(@((Invoke-GitBounded $ProjectDir @('rev-parse', '--show-prefix') 'uncommitted kit files').Lines) | Select-Object -First 1)".Trim()
    $raw = @((Invoke-GitBounded $ProjectDir (@('status', '--porcelain=v1', '-z', '--untracked-files=all', '--') + @($script:KitManagedFiles)) 'uncommitted kit files').Lines) -join "`n"
    foreach ($entry in @($raw -split "`0" | Where-Object { $_.Length -gt 3 })) {
        $state = $entry.Substring(0, 2)
        $path = $entry.Substring(3)
        if ($prefix -and $path.StartsWith($prefix)) { $path = $path.Substring($prefix.Length) }
        $full = Join-Path $ProjectDir $path
        $machine = $false
        if ((Test-Path -LiteralPath $full -PathType Leaf) -and (Get-Item -LiteralPath $full -Force).Length -lt 200KB) {
            $machine = [System.IO.File]::ReadAllText($full) -match '(?i)\b[A-Z]:[\\/]|/home/[^/\s"'']+/|/Users/[^/\s"'']+/'
        }
        $found.Add([pscustomobject]@{ path = $path; status = $(if ($state -eq '??') { 'untracked' } else { 'modified' }); machinePath = [bool]$machine })
    }
    return @($found | Sort-Object path)
}

# y or yes on the keyboard, or on a line piped in; anything else, no keyboard and no input are a no.
function Read-KitConfirmation([string]$Question) {
    Write-Console "$Question [y/N] " -NoNewline
    $answer = $null
    try {
        if ([Console]::IsInputRedirected) { $answer = [Console]::In.ReadLine() } else { $answer = Read-Host }
    } catch { $answer = $null }
    Write-Console ''
    return ("$answer").Trim() -match '^(y|yes)$'
}

# doctor -ReportIssue: the issue for the kit's repository about kit files that are not committed. Shows the title and text
# first and creates nothing without a yes; names only paths relative to the game, never file contents, absolute paths or
# the game's name. If an open issue with the title exists, it is shown instead.
function Invoke-KitFilesIssueReport($Files) {
    $repo = 'nick-vas/hyperdot'
    if (@($Files).Count -eq 0) { Write-Console 'Nothing to report: no kit file is uncommitted.'; return }
    $version = Get-KitVersion
    $title = 'doctor: files the kit wrote are not committed in a game'
    $rows = @($Files | ForEach-Object { "| ``$($_.path)`` | $($_.status) | $($_.machinePath ? 'yes' : 'no') |" })
    $body = (@(
        '`hyperdot.ps1 doctor` found files the kit wrote into a game that are not committed in its repository.', '',
        "Kit version: $version", '',
        '| File | State | Names a path of the machine it was written on |', '|---|---|---|') + $rows + @('',
        'No file contents, absolute paths or game name are included. Reported with `doctor -ReportIssue`, after the user said yes.')) -join "`n"
    Write-Console ''
    Write-Console "Issue for ${repo}: $title"
    Write-Console $body
    $url = "https://github.com/$repo/issues/new?title=$([uri]::EscapeDataString($title))&body=$([uri]::EscapeDataString($body))"
    $gh = Get-Command gh -ErrorAction SilentlyContinue
    $auth = if ($gh) { Invoke-ExternalBounded 'gh' @('auth', 'status') }
    if (-not $auth -or $auth.Code -ne 0) {
        Write-Console "Not created: the GitHub CLI (gh) $(if ($auth -and $auth.TimedOut) { 'did not answer within the time limit' } else { 'is missing or not logged in' }). File it by hand: $url"
        Set-JsonField issue ([ordered]@{ created = $false; url = $null; open = $url })
        return
    }
    $list = Invoke-ExternalBounded 'gh' @('issue', 'list', '--repo', $repo, '--state', 'open', '--search', "$title in:title", '--json', 'number,url', '--limit', '3')
    if ($list.TimedOut) {
        Write-Console "Not created: gh did not say within the time limit whether an issue with this title exists. File it by hand: $url"
        Set-JsonField issue ([ordered]@{ created = $false; url = $null; open = $url })
        return
    }
    $existing = @($list.Lines -join "`n" | ConvertFrom-Json)
    if ($existing.Count -gt 0) {
        Write-Console "Not created: an open issue with this title exists, $($existing[0].url). Add your case there if it differs."
        Set-JsonField issue ([ordered]@{ created = $false; url = $existing[0].url; open = $null })
        return
    }
    if (-not (Read-KitConfirmation "Create this issue in ${repo}?")) {
        Write-Console "Not created. To file it later: $url"
        Set-JsonField issue ([ordered]@{ created = $false; url = $null; open = $url })
        return
    }
    $bodyFile = [System.IO.Path]::GetTempFileName()
    try {
        [System.IO.File]::WriteAllText($bodyFile, $body, [System.Text.UTF8Encoding]::new($false))
        $created = @(& gh issue create --repo $repo --title $title --body-file $bodyFile 2>&1)
        $ok = $LASTEXITCODE -eq 0
    } finally { Remove-Item -LiteralPath $bodyFile -Force }
    $createdUrl = @($created | ForEach-Object { "$_" } | Where-Object { $_ -match '^https://github\.com/' }) | Select-Object -First 1
    if ($ok -and $createdUrl) {
        Write-Console "Created: $createdUrl"
        Set-JsonField issue ([ordered]@{ created = $true; url = $createdUrl; open = $null })
    } else {
        Write-Console "gh could not create the issue ($(($created | ForEach-Object { "$_" }) -join ' ')). File it by hand: $url"
        Set-JsonField issue ([ordered]@{ created = $false; url = $null; open = $url })
    }
}

# What init -SceneMerge set up in this clone: the rule in .gitattributes (shared), the driver (this clone only), the program, and how many
# working copies the repository has. $null when git did not answer in time.
function Get-SceneMergeState([string]$ProjectDir) {
    $ask = { param([string[]]$GitArgs) $r = Invoke-GitBounded $ProjectDir $GitArgs 'scene merges'; if ($r.TimedOut) { throw [System.TimeoutException]::new() }; @($r.Lines) }
    try {
        $rule = @(& $ask @('check-attr', 'merge', '--', 'x.tscn', 'x.tres') | Where-Object { $_ -match ': merge: gdmerge$' }).Count -gt 0
        if (-not $rule) {
            # A bare repository and a worktree whose folder is gone are listed too, each with a line that says so.
            $listed = @(& $ask @('worktree', 'list', '--porcelain'))
            $count = @($listed -match '^worktree ').Count - @($listed -match '^(bare$|prunable\b)').Count
            return [pscustomobject]@{ Rule = $false; Driver = $false; Program = $false; Foreign = $false; Worktrees = $count }
        }
        $set = @(& $ask @('config', '--get', 'merge.gdmerge.driver')) -join ''
        $driver = $set -ceq $script:SceneMergeDriver
        if ($driver) {
            $copy = Join-Path (Resolve-GitCommonFolder $ProjectDir @(& $ask @('rev-parse', '--git-common-dir'))[0]) 'hyperdot-scene-merge.sh'
            $driver = (Test-Path -LiteralPath $copy) -and [System.IO.File]::ReadAllText($copy) -ceq (Get-SceneMergeScript)
        }
        return [pscustomobject]@{ Rule = $true; Driver = $driver; Program = [bool](Get-Command gdmerge -CommandType Application -ErrorAction SilentlyContinue); Foreign = $set -and $set -cne $script:SceneMergeDriver; Worktrees = 0 }
    } catch [System.TimeoutException] { return $null }
}

# A check that reads the project's files, unless the time limit (-TimeoutSec) has passed or passes while it looks for them: then it is listed in "partial" and $Skipped comes back.
function Get-DoctorScan([string]$Step, [scriptblock]$Read, $Skipped = $null) {
    if (Test-DeadlinePassed) { Add-PartialStep $Step 'the time limit, before it was checked'; if ($null -ne $Skipped) { $Skipped }; return }
    $cut = $script:CutWalks
    $result = @(& $Read)   # @(): a scan that returns one pair must not be unrolled a second time below
    # What a walk that stopped midway did not find may well be there: no result, rather than a false one.
    if ($script:CutWalks -gt $cut) { Add-PartialStep $Step "the time limit, while the project's files were read"; if ($null -ne $Skipped) { $Skipped }; return }
    $result
}

function Invoke-Doctor($Info, [switch]$ReportIssue) {
    $checks = [System.Collections.Generic.List[object]]::new()
    function Add-Check([string]$Status, [string]$Message, [string]$Fix = '') {
        $checks.Add([pscustomobject]@{ Status = $Status; Message = $Message; Fix = $Fix })
    }
    $project = $Info.ProjectDir
    $csprojs = @(Get-ChildItem -LiteralPath $project -File -Filter '*.csproj')
    $isCSharp = $csprojs.Count -gt 0
    $gameCsproj = if ($isCSharp) { Get-Content -LiteralPath $csprojs[0].FullName -Raw } else { '' }
    $projectGodot = Get-Content -LiteralPath (Join-Path $project 'project.godot') -Raw

    # --- Tools ------------------------------------------------------------------------------------
    Add-Check OK "PowerShell $($PSVersionTable.PSVersion)"
    if (Get-Command git -ErrorAction SilentlyContinue) {
        $gitVersion = Invoke-GitBounded $project @('--version') 'git version'
        if (-not $gitVersion.TimedOut) { Add-Check OK "Git $($gitVersion.Lines -replace '^git version ', '')" }
    }
    else { Add-Check FAIL 'Git not found' 'winget install Git.Git' }
    if ($isCSharp) {
        # Godot 4.8 needs .NET 10, 4.7 .NET 8; a newer netN.0 a csproj targets needs that SDK or a newer one (Get-DotnetChannels).
        $channels = @($Info.DotnetChannels)
        $null = Select-Dotnet $channels
        for ($i = 0; $i -lt $channels.Count; $i++) {
            $major = $channels[$i].Split('.')[0]
            if (Test-DotnetSdk $channels[$i] -OrNewer:($i -gt 0)) { Add-Check OK ".NET $major SDK$(if ($i -gt 0) { ' or newer' }) found" }
            elseif (-not (Test-PartialStep '.NET SDK')) { Add-Check FAIL ".NET $major SDK not found (needed for this C# project)" $(if ($IsWindows) { "winget install Microsoft.DotNet.SDK.$major" } else { Format-KitCommand 'setup' }) }
        }
    }
    $version, $release = $Info.GodotVersion -split '-', 2
    $paths = Get-GodotPaths $version ($release ? $release : 'stable') $isCSharp
    # A GODOT_BIN the kit installed (HYPERDOT_INSTALLED, as setup leaves it in CI) for another project or Godot is not this
    # project's: its commands install their own (Invoke-Setup), so only the user's own GODOT_BIN is checked.
    $otherKitGodot = $env:GODOT_BIN -and $env:HYPERDOT_INSTALLED -and $env:GODOT_BIN -ne $paths.Bin
    if ($otherKitGodot) { Add-Check INFO "GODOT_BIN is not checked while HYPERDOT_INSTALLED marks it as the kit's own install; this project's commands use Godot $($Info.GodotVersion)" }
    if ($env:GODOT_BIN -and -not $otherKitGodot) {
        # Your own Godot (GODOT_BIN) is used by test, build, bench and shot; check it is the one this project needs.
        if (-not (Test-Path -LiteralPath $env:GODOT_BIN)) {
            Add-Check FAIL "GODOT_BIN points to a file that does not exist: $env:GODOT_BIN" 'Set GODOT_BIN to the full path of the Godot executable, or remove it to let the kit download Godot'
        } else {
            $answer = Invoke-ExternalBounded $env:GODOT_BIN @('--version')
            $reported = ($answer.Lines | Select-Object -Last 1) -as [string]
            $wanted = "$version.$($release ? $release : 'stable')"
            # A pin of only major.minor ("4.7", what a Godot.NET.Sdk/4.7.0 pin or "4.7" in config/features becomes) is met by any
            # patch release of that minor: Godot 4.7.2 reports 4.7.2.stable.
            $isMinorPin = $version -match '^\d+\.\d+$'
            $patchOk = $isMinorPin -and $reported -and $reported -match ('^' + [regex]::Escape($version) + '\.\d+\.' + [regex]::Escape($release ? $release : 'stable') + '(\.|$)')
            # A minor the kit has no version for (GodotFallback): your own Godot of that minor is the right one.
            $ownMinorOk = $Info.GodotFallback -and $reported -and $reported -match ('^' + [regex]::Escape($Info.GodotFallback.project) + '\.')
            if ($answer.TimedOut) { Add-PartialStep 'Godot version' "$env:GODOT_BIN --version" }
            elseif (-not $reported -or -not ($reported.StartsWith($wanted) -or $patchOk -or $ownMinorOk)) {
                $needs = $Info.GodotFallback ? $Info.GodotFallback.project : $Info.GodotVersion
                Add-Check FAIL "GODOT_BIN is Godot $reported, but the project needs $needs" "Point GODOT_BIN at Godot $needs$(if ($isCSharp) { ' (.NET)' })"
            } elseif ($isCSharp -and $reported -notmatch '\.mono\.') {
                Add-Check FAIL "GODOT_BIN is not the .NET (mono) build of Godot, which C# projects need: $env:GODOT_BIN" 'Use the Godot .NET download'
            } elseif ($IsWindows -and $env:GODOT_BIN -notmatch '_console\.exe$') {
                Add-Check WARN "GODOT_BIN is not the _console.exe build, so the kit cannot read Godot's output: $env:GODOT_BIN" 'Use the _console.exe file next to it'
            } else {
                Add-Check OK "Godot $reported from GODOT_BIN ($env:GODOT_BIN)"
                if (-not $isCSharp -and $reported -match '\.mono\.') {
                    Add-Check INFO 'GODOT_BIN is the .NET build and this project is GDScript-only: Godot adds [dotnet] to project.godot and writes a .cs.uid file for each C# file it finds' 'Commit those changes, or use the standard Godot build for a GDScript-only game'
                }
            }
        }
    } elseif (Test-Path -LiteralPath $paths.Bin) { Add-Check OK "Godot $($Info.GodotVersion) installed in $(Get-ToolsDir)" }
    else { Add-Check INFO "Godot $($Info.GodotVersion) will be downloaded on the first run (about 100 MB); set GODOT_BIN to use your own" }
    if ($Info.Presets.Count -gt 0 -and -not (Test-Path -LiteralPath (Join-Path $paths.TemplatesDir 'version.txt'))) {
        Add-Check INFO 'Export templates will be downloaded on the first export (about 1 GB)'
    }

    # --- Project ----------------------------------------------------------------------------------
    if (-not $Info.GodotFallback) { Add-Check OK "Project $project (Godot $($Info.GodotVersion))" }
    else {
        Add-Check OK "Project $project (saved by Godot $($Info.GodotFallback.project))"
        if (-not (Test-OwnGodotBin)) {
            Set-JsonField godotFallback $Info.GodotFallback
            Add-Check WARN $Info.GodotFallback.warning "Pass -GodotVersion with a Godot $($Info.GodotFallback.project) release, or open and save the project in Godot $($Info.GodotFallback.used) if you mean to move it"
        }
    }
    if ($projectGodot -notmatch '(?m)^run/main_scene=') {
        Add-Check WARN 'No main scene set, so the smoke run is skipped' 'Project Settings > Application > Run > Main Scene'
    }
    # Exports turn config/version into the Windows file version and the macOS and Android versions; anything but
    # numbers and dots only warns, and Windows silently gets 1.0.0.0 (tested on 4.7.2). Full semver goes in the assembly's
    # InformationalVersion instead (godot-export-release).
    $configVersion = [regex]::Match($projectGodot, '(?m)^config/version="([^"]*)"')
    if ($configVersion.Success -and $configVersion.Groups[1].Value -notmatch '^\d+(\.\d+){0,3}$') {
        Add-Check WARN "application/config/version is '$($configVersion.Groups[1].Value)': exports accept only numbers and dots, so Windows builds get version 1.0.0.0" `
            'Use x.y.z there; put pre-release and build labels in the InformationalVersion of the C# assembly (godot-export-release)'
    }
    # A project that keeps its aspect ratio renders the same layout, with bars, in any other window shape: a wider or squarer target in
    # docs/STYLE.md shows nothing new, and shot returns the base-size picture for it (six look rounds never judged 21:9 and 4:3 that way).
    $stretch = Get-StretchSetting $Info
    $look = Get-LookSetup $Info
    if ($look.juiceProblem) { Add-Check WARN "The juice runner cannot use juice.json: $($look.juiceProblem)" 'Fix it as docs/reference.md shows; test stops on it' }
    $targets = @($look.resolutions)
    if ($stretch.mode -ne 'disabled' -and $stretch.aspect -in 'keep', 'ignore' -and $targets.Count -gt 0) {
        $base = if ($stretch.baseSize) { $stretch.baseSize } else { '1152x648' }      # Godot's default viewport
        $baseRatio = [double]($base -split 'x')[0] / [double]($base -split 'x')[1]
        $other = @($targets | Where-Object { $parts = $_ -split 'x'; [math]::Abs(([double]$parts[0] / [double]$parts[1]) / $baseRatio - 1) -gt 0.01 })
        if ($other.Count -gt 0) {
            Add-Check WARN "docs/STYLE.md lists $($other -join ', ') but the stretch aspect is $($stretch.aspect) (base size $base): the game renders the same layout, with bars, at those sizes, so shot cannot show a different one" `
                'Project Settings > Display > Window > Stretch > Aspect: expand (or keep_width, keep_height) to design for them, or drop them from the Resolutions line of docs/STYLE.md (look)'
        }
    }
    # STYLE.md's tables that tools read (docs/art-checks.md): a Grading row the checks cannot read, and an art.json group
    # the Palette table does not have, say so here, before a shot or the art runner reads them.
    $styleGuide = Get-StyleGuidePath $Info
    $art = Read-ArtConfig $project
    foreach ($artProblem in $art.Problems) { Add-Check WARN $artProblem 'Fix art.json as docs/art-checks.md section 3 shows; the art runner and shot stop on it' }
    # sound.json and STYLE.md's sound tables (docs/sound-checks.md): audio reads them and says so too, but only when it runs.
    foreach ($soundProblem in @((Read-SoundConfig $project).Problems) + @((Read-SoundStyle $styleGuide).Problems)) {
        Add-Check WARN $soundProblem 'Fix it as docs/sound-checks.md shows; audio skips what it cannot read'
    }
    if ($art.Config.exists -and $art.Problems.Count -eq 0) {
        $strictness = Get-ArtStrictness $Info $art.Config
        if ($strictness.Note) {
            $fix = if ($strictness.Source -match 'could not be read') { 'Fix plan/plan.json (plan says what is wrong with it)' } else { 'Remove "strict" from art.json; mark beta.artlock done in the plan to make the art findings failures (plan -Do done -Id beta.artlock)' }
            Add-Check INFO "$($strictness.Note)" $fix
        }
    }
    if ($styleGuide) {
        foreach ($gradingProblem in @((Read-StyleGrading $styleGuide).problems)) { Add-Check WARN "docs/STYLE.md: $gradingProblem" 'Write the row as docs/art-checks.md section 2 shows (look)' }
        if ($art.Config.exists -and $art.Problems.Count -eq 0) {
            $known = @((Read-StylePaletteRows $styleGuide).groups)
            $unknown = @($art.Config.groups.Values | ForEach-Object { "$_" } | Where-Object { $_ -cnotin $known } | Sort-Object -Unique)
            if ($unknown.Count) { Add-Check WARN "art.json maps scenes to palette groups that docs/STYLE.md's Palette table does not have: $($unknown -join ', ')" "Add the group's rows to the Palette table (Group column), or fix the name in art.json; groups there: $($known -join ', ')" }
        } elseif (-not $art.Config.exists -and -not (Read-StylePalette $styleGuide).problem) {
            Add-Check INFO 'docs/STYLE.md has a palette, but there is no art.json, so the art runner does not check scenes and Themes against it' 'Write {} to art.json next to project.godot (docs/art-checks.md section 3)'
        }
    }
    # Without modify_resources, a Windows exe keeps the export template's version and icon (Godot's own 4.7.2).
    $presetsFile = Join-Path $project 'export_presets.cfg'
    if ((Test-Path -LiteralPath $presetsFile) -and (Get-Content -LiteralPath $presetsFile -Raw) -match '(?m)^application/modify_resources=false') {
        Add-Check WARN "A Windows preset has application/modify_resources=false, so the exe shows Godot's version and icon, not the game's" `
            'Set Modify Resources on in the Windows preset (export_presets.cfg: application/modify_resources=true)'
    }
    if ($isCSharp) {
        if ($gameCsproj -notmatch 'Godot\.NET\.Sdk/') {
            Add-Check FAIL "$($csprojs[0].Name) does not use Godot.NET.Sdk" 'Recreate it from Godot: Project > Tools > C# > Create C# solution'
        }
        if (-not $Info.Solution -or $Info.Solution -like '*.csproj') {
            Add-Check WARN 'No .sln found; Godot needs one to export C# projects' 'Project > Tools > C# > Create C# solution'
        } elseif ((Split-Path $Info.Solution) -ne $project -and $projectGodot -notmatch '(?m)^project/solution_directory=') {
            Add-Check FAIL "The .sln is outside the project folder, but project.godot doesn't say where" `
                "Add solution_directory under [dotnet] in project.godot (or run: $(Format-KitCommand 'init')). Without it, exports ship without your C# code"
        }
    }

    $presetDetails = @((Get-ExportPresetDetails $project).Values)
    $exportPlatforms = @($presetDetails | ForEach-Object Platform)
    # Each GDExtension's library for each preset's builds, as Godot picks it, and add-on mistakes (lib/Addons.ps1).
    foreach ($problem in @(Get-DoctorScan 'GDExtensions' { Get-GdextensionProblems $project $presetDetails $Info.GodotVersion })) { Add-Check $problem.Status $problem.Message $problem.Fix }
    foreach ($problem in @(Get-DoctorScan 'GDExtensions' { Get-GdextensionHostProblems $project })) { Add-Check $problem.Status $problem.Message $problem.Fix }
    $csProblem = Get-DoctorScan 'C# files without a project' { Get-CsWithoutProjectProblem $project ([bool]($isCSharp -or $Info.Solution)) }
    if ($csProblem) { Add-Check $csProblem.Status $csProblem.Message $csProblem.Fix }
    foreach ($problem in @(Get-DoctorScan 'lighting' { Get-LightingProblems $project $projectGodot })) { Add-Check $problem.Status $problem.Message $problem.Fix }
    $worldCallbacks = Get-DoctorScan 'world callbacks' { Get-WorldCallbackProblem $project $Info.GodotVersion }
    if ($worldCallbacks) { Add-Check $worldCallbacks.Status $worldCallbacks.Message $worldCallbacks.Fix }
    foreach ($problem in @(Get-DoctorScan 'deprecated animation calls' { Get-DeprecatedAnimationProblems $project })) { Add-Check $problem.Status $problem.Message $problem.Fix }
    foreach ($problem in @(Get-DoctorScan 'shader baker' { Get-ShaderBakerProblems $project })) { Add-Check $problem.Status $problem.Message $problem.Fix }
    $foliageAlpha = Get-DoctorScan 'foliage' { Get-FoliageAlphaProblems $project $projectGodot }
    if ($foliageAlpha) { Add-Check $foliageAlpha.Status $foliageAlpha.Message $foliageAlpha.Fix }
    $physicsSources = Get-DoctorScan 'physics scripts' { Get-PhysicsSources $project }
    $physicsEngine = if (-not (Test-PartialStep 'physics scripts')) { Get-PhysicsEngineProblem $projectGodot $physicsSources }
    if ($physicsEngine) { Add-Check $physicsEngine.Status $physicsEngine.Message $physicsEngine.Fix }
    $uncappedBodies = if (-not (Test-PartialStep 'physics scripts')) { Get-UncappedBodyProblem $physicsSources }
    if ($uncappedBodies) { Add-Check $uncappedBodies.Status $uncappedBodies.Message $uncappedBodies.Fix }
    $multiMesh = Get-DoctorScan 'repeated meshes' { Get-MultiMeshCandidates $project }
    if ($multiMesh) { Add-Check $multiMesh.Status $multiMesh.Message $multiMesh.Fix }
    $staticSuites = Get-DoctorScan 'static test suites' { Get-StaticTestSuiteProblem $project }
    if ($staticSuites) { Add-Check $staticSuites.Status $staticSuites.Message $staticSuites.Fix }
    if ($isCSharp) {
        # A copy of the kit inside a csproj's folder: Godot skips it (.gdignore), MSBuild compiles its C# into the game.
        foreach ($item in @(Get-KitCompileItems (Get-GameCsprojFiles $Info))) {
            $name = Split-Path $item.Csproj -Leaf
            if ($item.Excluded) { Add-Check OK "$name leaves the kit in $($item.Relative)/ out of the build" }
            else {
                Add-Check FAIL "$name compiles the kit's C# in $($item.Relative)/ (its tools, tests and examples): Godot skips the folder for its .gdignore, MSBuild does not, so the build fails or the kit's code ships in the game" `
                    "Add <ItemGroup><Compile Remove=`"$([System.Security.SecurityElement]::Escape((ConvertTo-MSBuildItemPath $item.Relative)))/**`" /></ItemGroup> to $name (or run: $(Format-KitCommand 'init'))"
            }
        }
        foreach ($csproj in $csprojs) {
            $sdkProblem = Get-SdkPinProblem (Get-Content -LiteralPath $csproj.FullName -Raw) $Info.GodotVersion $csproj.Name
            if ($sdkProblem) { Add-Check $sdkProblem.Status $sdkProblem.Message $sdkProblem.Fix }
            $frameworkProblem = Get-SdkFrameworkProblem (Get-Content -LiteralPath $csproj.FullName -Raw) $csproj.Name
            if ($frameworkProblem) { Add-Check $frameworkProblem.Status $frameworkProblem.Message $frameworkProblem.Fix }
        }
    }
    foreach ($problem in @(Get-CiVersionProblems $project $Info.GodotVersion)) { Add-Check $problem.Status $problem.Message $problem.Fix }
    foreach ($problem in @(Get-DoctorScan 'add-ons' { Get-AddonProblems $project $projectGodot $presetDetails $Info.GodotVersion })) { Add-Check $problem.Status $problem.Message $problem.Fix }
    $steamProblems = Get-SteamPackageProblems $gameCsproj $exportPlatforms
    foreach ($problem in $steamProblems) { Add-Check $problem[0] $problem[1] $problem[2] }
    # Steamworks files in steam/ against the code: rich presence tokens, achievement and stat names, app build scripts.
    # The solution's C# outside the Godot folder counts too (the C# example keeps its Steam names in src/).
    $solutionDir = if ($Info.Solution) { Split-Path -Parent $Info.Solution } else { $null }
    $steamworksProblems = Get-DoctorScan 'Steamworks files' { Get-SteamworksProblems $project @($solutionDir) }
    foreach ($problem in $steamworksProblems) { Add-Check $problem[0] $problem[1] $problem[2] }
    if (Test-UsesSteam $project) {
        foreach ($problem in @(Get-ReviewPromptProblems $project)) { Add-Check $problem[0] $problem[1] $problem[2] }
    }

    # Store art for Steam, if the project keeps it in store/steam: sizes, formats, screenshots, the short description.
    $storeDir = Join-Path $project 'store'
    $steamDir = Join-Path $storeDir 'steam'
    $pressDir = Join-Path $storeDir 'press'
    if (((Test-Path -LiteralPath $steamDir) -or (Test-Path -LiteralPath $pressDir)) -and -not (Test-Path -LiteralPath (Join-Path $storeDir '.gdignore'))) {
        Add-Check WARN 'store/ has no .gdignore: Godot imports the store art and ships it inside the game' 'Add an empty store/.gdignore'
    }
    if (Test-Path -LiteralPath $steamDir) {
        $macExport = (Test-Path -LiteralPath (Join-Path $project 'export_presets.cfg')) -and ((Get-Content -LiteralPath (Join-Path $project 'export_presets.cfg') -Raw) -match '(?m)^platform="macOS"')
        $store = Test-SteamStoreAssets $steamDir -MacExport:$macExport
        foreach ($p in $store.problems) {
            $status = if ($p.code -eq 'asset-missing') { 'WARN' } else { 'FAIL' }
            Add-Check $status "Steam store art: $($p.message)" 'Sizes: partner.steamgames.com/doc/store/assets (store-page)'
        }
        if (-not $store.problems) { Add-Check OK "Steam store art: $($store.checked) image(s) at Steam's current sizes" }
        foreach ($description in @(Get-ChildItem -LiteralPath $steamDir -File -Filter 'short_description*.txt')) {
            $descriptionProblems = Test-SteamShortDescription (Get-Content -LiteralPath $description.FullName -Raw).Trim()
            foreach ($p in $descriptionProblems) { Add-Check WARN "Steam $($description.Name): $p" 'Genre, hook and what the player does, in plain text (store-page)' }
        }
        # Trailers: warnings only, Steam re-encodes what it accepts.
        if (@(Get-TrailerFiles $steamDir).Count -gt 0) {
            if (-not (Get-Command ffprobe -CommandType Application -ErrorAction SilentlyContinue)) {
                $how = if ($IsWindows) { 'winget install Gyan.FFmpeg' } elseif ($IsMacOS) { 'brew install ffmpeg' } else { 'sudo apt-get install ffmpeg' }
                Add-Check WARN 'Steam trailers in store/steam were not checked: ffprobe is not installed' "Install ffmpeg, which brings ffprobe ($how)"
            } else {
                $trailerCheck = Test-SteamTrailers $steamDir
                foreach ($p in $trailerCheck.problems) { Add-Check $p.status "Steam trailer: $($p.message)" '30 or 60 fps, 44.1 or 48 kHz, up to 1920x1080; H.264, AAC, 16:9 and 5,000+ Kbps are preferred (store-page)' }
                foreach ($t in $trailerCheck.trailers) {
                    $sound = $t.audioCodec ? "$($t.audioCodec) $($t.sampleRate) Hz" : 'no audio'
                    Add-Check INFO "Steam trailer $($t.file): $($t.container), $($t.videoCodec) $($t.width)x$($t.height) at $($t.fps) fps, $sound, $($t.seconds) s"
                }
            }
        }
        $tagsFile = Join-Path $steamDir 'tags.txt'
        if (Test-Path -LiteralPath $tagsFile) {
            $tagCheck = Test-SteamTags (Get-Content -LiteralPath $tagsFile -Raw)
            foreach ($p in $tagCheck.problems) { Add-Check $p.status "Steam tags.txt: $($p.message)" 'One tag per line, 5 to 20, the 5 that describe the game best first (store-page)' }
            if (-not @($tagCheck.problems | Where-Object { $_.status -eq 'WARN' })) { Add-Check OK "Steam tags.txt: $($tagCheck.tags.Count) tags, the first $(@($tagCheck.tags | Select-Object -First 5) -join ', ')" }
        }
    }
    # Press kit, if the project keeps one in store/press: warnings only, a game can ship without one.
    if (Test-Path -LiteralPath $pressDir) {
        $press = Test-PressKit $pressDir
        foreach ($p in $press.problems) { Add-Check WARN "Press kit: $($p.message)" 'Key art with and without the title, 6 to 10 screenshots, a fact sheet with a contact address (store-page)' }
        if (-not $press.problems) { Add-Check OK "Press kit: key art with and without the title, $($press.screenshots) screenshots, a fact sheet with a contact address" }
    }

    # A game playable with a keyboard and with a gamepad needs both kinds of binding on every action (Crashlands
    # postmortem; Xbox Accessibility Guideline 107). Godot 4.7 and 4.8's default ui_accept and ui_cancel have no gamepad button.
    $actions = Get-InputActionDevices $projectGodot
    $custom = @($actions.Keys | Where-Object { $_ -notlike 'ui_*' })
    $noPad = @($custom | Where-Object { $actions[$_].keyboard -and -not $actions[$_].gamepad -and -not $actions[$_].wheelOnly })
    $noKeys = @($custom | Where-Object { $actions[$_].gamepad -and -not $actions[$_].keyboard })
    if ($noPad) { Add-Check WARN "Input actions with no gamepad binding: $($noPad -join ', ')" 'Project Settings > Input Map: add a joypad button or axis to each (input)' }
    if ($noKeys) { Add-Check WARN "Input actions with no keyboard or mouse binding: $($noKeys -join ', ')" 'Project Settings > Input Map: add a key to each (input)' }
    $menuPad = @('ui_accept', 'ui_cancel' | Where-Object { -not ($actions.Contains($_) -and $actions[$_].gamepad) })
    if ($menuPad) {
        Add-Check WARN "A gamepad can move through menus but not confirm or go back: $($menuPad -join ' and ') $(if ($menuPad.Count -gt 1) { 'have' } else { 'has' }) no gamepad button (Godot's default)" `
            'Project Settings > Input Map > Show Built-in Actions: add Joypad Button 0 to ui_accept and Button 1 to ui_cancel (ui-accessibility)'
    }
    if ($custom -and -not $noPad -and -not $noKeys -and -not $menuPad) { Add-Check OK "Input: $($custom.Count) action(s), each with keyboard and gamepad bindings" }

    # Sound: players expect a volume per kind of sound (Xbox Accessibility Guideline 105), which needs a bus per kind.
    $soundFiles = @(Get-DoctorScan 'sound files' { Get-AudioFiles $project })
    if ($soundFiles.Count -gt 0) {
        $buses = Get-AudioBusNames $project $projectGodot
        if ($null -eq $buses) {
            Add-Check WARN "$($soundFiles.Count) sound file(s) but no audio bus layout: everything plays on Master, so music, voices and effects cannot be set apart" `
                'Audio panel at the bottom of the editor: add Music, Voice, SFX, Ambience and UI buses (saved as default_bus_layout.tres; game-audio)'
        } else {
            $missing = @(Get-MissingAudioBuses $buses)
            if ($missing) {
                Add-Check WARN "Kinds of sound with no bus of their own: $($missing -join ', ') (buses: $($buses -join ', '))" `
                    'Add a bus for each in the Audio panel and give each its own volume setting; skip a kind the game will never have (game-audio)'
            } else { Add-Check OK "Audio: $($soundFiles.Count) sound file(s), buses $($buses -join ', ')" }
        }
    }

    # Text-to-speech: with audio/general/text_to_speech off (the default on Godot 4.7.2 and 4.8.0), the engine starts speech on the first
    # call instead of at launch. Read in 4.7.2's source: Android then waits up to 1 s on the main thread and drops the line
    # if speech is still not ready; Linux opens Speech Dispatcher on a thread that the first line can overtake, which loses it.
    # Narration that is slow or silent the first time breaks the player's trust in it (ui-accessibility).
    $ttsCalls = @(Get-DoctorScan 'text-to-speech calls' { @(Find-ProjectFiles -Root $project -Filter '*.gd') + @(Find-ProjectFiles -Root $project -Filter '*.cs') |
        Where-Object { (Get-Content -LiteralPath $_.FullName -Raw) -match '\btts_speak\s*\(|\bTtsSpeak\s*\(' } })
    $ttsOn = (Get-GodotProjectSetting $projectGodot 'audio/general/text_to_speech') -eq 'true'
    if ($ttsCalls -and -not $ttsOn) {
        Add-Check WARN "Scripts speak with text-to-speech, but audio/general/text_to_speech is off, so the first line is late or lost: $(($ttsCalls | ForEach-Object { ConvertTo-ResPath $project $_.FullName } | Select-Object -First 3) -join ', ')" `
            'Project Settings > Audio > General > Text to Speech on ([audio] general/text_to_speech=true in project.godot; ui-accessibility)'
    } elseif ($ttsCalls) { Add-Check OK 'Text-to-speech: started at launch (audio/general/text_to_speech)' }
    elseif ($ttsOn -and -not (Test-PartialStep 'text-to-speech calls')) { Add-Check INFO 'audio/general/text_to_speech is on but no script calls tts_speak or TtsSpeak; Godot says it costs idle CPU' 'Turn it off unless an add-on speaks' }

    # Screen readers: Godot 4.7.2 and 4.8.0 save Disabled as accessibility/general/accessibility_support=2 (0 is Auto, the default,
    # 1 Always Active), and the dummy driver has the same effect. Either one hides every menu from blind players
    # (WCAG 4.1.2; a BBC game shipped without VoiceOver because the last build went unchecked,
    # docs/gdc/folds-accessibility.md).
    $a11yOff = @()
    if ((Get-GodotProjectSetting $projectGodot 'accessibility/general/accessibility_support') -eq '2') { $a11yOff += 'accessibility_support is Disabled' }
    if ((Get-GodotProjectSetting $projectGodot 'accessibility/general/accessibility_driver') -eq '"dummy"') { $a11yOff += 'accessibility_driver is dummy' }
    if ($a11yOff) {
        Add-Check WARN "Screen readers cannot read the game: $($a11yOff -join ' and ')" `
            'Project Settings > Accessibility > General: Accessibility Support on Auto and the driver on accesskit (ui-accessibility)'
    }

    # Occluders cull nothing while occlusion culling is off, Godot's default: the work of placing them is lost.
    $occluders = @(Get-DoctorScan 'occluders' { Get-OccluderFiles $project })
    if ($occluders -and (Get-GodotProjectSetting $projectGodot 'rendering/occlusion_culling/use_occlusion_culling') -ne 'true') {
        Add-Check WARN "OccluderInstance3D nodes cull nothing, since rendering/occlusion_culling/use_occlusion_culling is off: $(($occluders | Select-Object -First 3) -join ', ')$(if ($occluders.Count -gt 3) { " and $($occluders.Count - 3) more" })" `
            'Project Settings > Rendering > Occlusion Culling > Use Occlusion Culling on, then bake the occluders; or delete them (performance)'
    }
    # A body moved per physics tick (60 a second by default) without physics interpolation judders on a faster screen.
    # Quiet when interpolation is on, or the frame rate is capped at the tick rate.
    if ((Get-GodotProjectSetting $projectGodot 'physics/common/physics_interpolation') -ne 'true') {
        $movers = @(Get-DoctorScan 'physics interpolation' { Get-PhysicsBodyMovers $project })
        if ($movers -and -not (Test-MaxFpsAtTickRate $project $projectGodot)) {
            Add-Check WARN "Physics bodies moved in _physics_process with physics/common/physics_interpolation off, so they judder on screens faster than the tick rate: $(($movers | Select-Object -First 3) -join ', ')$(if ($movers.Count -gt 3) { " and $($movers.Count - 3) more" })" `
                'Project Settings > Physics > Common > Physics Interpolation on, and call reset_physics_interpolation() after a teleport (performance)'
        }
    }

    # Crash reporting: the Sentry addon starts before game code and attaches the Godot log unless told otherwise
    # (sentry-godot 2.4.0 defaults). Reporting needs the player's consent first, and the log can hold their data (game-telemetry).
    if ((Test-Path -LiteralPath (Join-Path $project 'addons/sentry')) -or $projectGodot -match '(?m)^\[sentry\]') {
        $sentry = @()
        if ((Get-GodotProjectSetting $projectGodot 'sentry/options/auto_init') -ne 'false') { $sentry += 'starts before the player is asked (auto_init)' }
        if ((Get-GodotProjectSetting $projectGodot 'sentry/options/attach_log') -ne 'false') { $sentry += 'attaches the whole Godot log to every report (attach_log)' }
        if ((Get-GodotProjectSetting $projectGodot 'sentry/options/send_default_pii') -eq 'true') { $sentry += 'sends personal data such as the IP address (send_default_pii)' }
        if ($sentry) {
            Add-Check WARN "Sentry $($sentry -join '; ')" 'Project Settings > Sentry > Options: auto_init off and SentrySdk.Init after the player agrees; attach_log off; send_default_pii off (game-telemetry)'
        } else { Add-Check OK 'Sentry: started by the game after consent, no log attached' }
    }
    # A privacy policy when the game collects player data or goes to a phone store, naming the version the code asks consent for.
    $privacyProblems = Get-DoctorScan 'privacy policy' { Get-PrivacyProblems $project $projectGodot (Get-ExportPresetDetails $project) }
    foreach ($problem in $privacyProblems) { Add-Check $problem[0] $problem[1] $problem[2] }

    # Assets: every image, sound, model, font and shader has a source and a licence in assets.json (asset-pipeline).
    $assets = Get-DoctorScan 'asset licences' { Get-AssetManifestReport $project }
    if ($assets -and $assets.files -gt 0) {
        $fix = 'assets.json in the project: one entry per file or folder with path, source and licence (an SPDX id); asset-pipeline'
        $list = { param([string[]]$Files) "$(($Files | Select-Object -First 5) -join ', ')$(if ($Files.Count -gt 5) { " and $($Files.Count - 5) more" })" }
        if (-not $assets.manifest) {
            Add-Check WARN "$($assets.files) asset file(s) and no assets.json saying where they came from and under which licence" $fix
        } else {
            foreach ($problem in $assets.invalid) { Add-Check WARN "assets.json: $problem" $fix }
            if ($assets.uncovered) { Add-Check WARN "Asset files with no entry in assets.json: $(& $list $assets.uncovered)" $fix }
            $kinds = $assets.byKind
            if ($kinds.Contains('nonCommercial')) { Add-Check WARN "Non-commercial licence, so these cannot ship in a game that is sold: $(& $list $kinds.nonCommercial)" 'Replace them, or get the author''s permission in writing' }
            if ($kinds.Contains('copyleft')) { Add-Check WARN "GPL-family licence: the work that includes these may have to be released under the same licence: $(& $list $kinds.copyleft)" 'Replace them, or keep them in a part of the game you will publish under that licence' }
            if ($kinds.Contains('unknown')) { Add-Check WARN "Licence not recognised: $(& $list $kinds.unknown)" 'Use an SPDX identifier (CC0-1.0, CC-BY-4.0, MIT...), or LicenseRef-<name> for custom terms' }
            if ($kinds.Contains('noDerivs')) { Add-Check INFO "No-derivatives licence, so use these unchanged: $(& $list $kinds.noDerivs)" }
            if ($kinds.Contains('shareAlike')) { Add-Check INFO "Share-alike licence, so changed versions of these keep it: $(& $list $kinds.shareAlike)" }
            if ($kinds.Contains('fileCopyleft')) { Add-Check INFO "File-level copyleft (MPL-2.0): tell players where the source of these files is, and publish your changes to them: $(& $list $kinds.fileCopyleft)" }
            if ($kinds.Contains('custom')) { Add-Check INFO "Custom licence terms to read before release: $(& $list $kinds.custom)" }
            if ($kinds.Contains('attribution')) { Add-Check INFO "$($kinds.attribution.Count) file(s) need a credit in the game (CC-BY, MIT and similar); build the credits screen from assets.json" }
            # Commissioned work belongs to whoever made it until a signed agreement says otherwise (legal).
            $made = $assets.commissioned
            $paperwork = 'A signed work-for-hire or IP assignment (or a licence) from whoever made it, owners included; its reference in ''agreement'', ''rights'' assigned or licensed (legal)'
            if ($made.noAgreement) { Add-Check WARN "Commissioned work with no signed agreement recorded, so whoever made it may still own it: $(& $list $made.noAgreement)" $paperwork }
            if ($made.noRights) { Add-Check WARN "Commissioned work whose rights are not 'assigned' or 'licensed': $(& $list $made.noRights)" $paperwork }
            if ($made.noUses) { Add-Check WARN "Commissioned work licensed with no uses saying where it may appear: $(& $list $made.noUses)" 'List them in ''uses'' as the agreement states them (game, trailer, store, soundtrack, merchandise...)' }
            if ($made.licensed) { Add-Check INFO "Commissioned work licensed, not owned; anything outside its uses needs a new agreement: $(& $list $made.licensed)" }
            if (-not $assets.uncovered -and -not $assets.invalid) { Add-Check OK "Assets: $($assets.files) file(s), each with a source and licence in assets.json" }
        }
    }
    # Add-on code ships in the game, so its licence notice does too; credits writes notices only for assets.json entries.
    foreach ($gap in @(Get-DoctorScan 'add-on licences' { Get-AddonLicenceGaps $project })) {
        if (-not $gap.LicenceFile -and $gap.Elsewhere.Count) {
            Add-Check WARN "$($gap.Addon) has no licence file of its own, only $(@($gap.Elsewhere | Select-Object -First 3) -join ', ')$(if ($gap.Elsewhere.Count -gt 3) { " and $($gap.Elsewhere.Count - 3) more" }), and no assets.json entry covers its code, so credits writes no notice for it" `
                "Add an entry to assets.json for each part, with its path, source, licence and licenceFile (godot-addons)"
            continue
        }
        if (-not $gap.LicenceFile) {
            Add-Check WARN "$($gap.Addon) has no licence file and no assets.json entry covers its code, so credits writes no notice for it" `
                "Someone else's: copy the licence from its repository into $($gap.Addon)/, then run doctor again for the entry. Your own: add $($gap.Entry) to assets.json (godot-addons)"
            continue
        }
        Add-Check WARN "$($gap.Addon) has a licence file ($($gap.LicenceFile)$(if ($gap.Licence -ne '<SPDX id>') { ", $($gap.Licence)" })) but no assets.json entry covers its code, so credits writes no notice for it" `
            "Add this entry to assets.json with the real source: $($gap.Entry) (godot-addons)"
    }
    # Placeholders: stand-ins to replace before release. Past its due date one fails, as an ended quarantine does: the date
    # was the team's own promise; replace the asset or set a new date.
    $placeholders = Get-DoctorScan 'placeholders' { Get-AssetPlaceholders $project } @{ problems = @(); entries = @() }
    foreach ($problem in $placeholders.problems) { Add-Check WARN "assets.json: $problem" 'due is yyyy-MM-dd; status is needed or in-progress (asset-pipeline)' }
    $describe = {
        param($Items)
        $shown = @(foreach ($p in @($Items) | Select-Object -First 5) { "$($p.path) ($(if ($p.due) { "due $($p.due), " })$($p.status))" })
        "$($shown -join ', ')$(if (@($Items).Count -gt 5) { " and $(@($Items).Count - 5) more" })"
    }
    $late = @($placeholders.entries | Where-Object { $_.pastDue })
    $open = @($placeholders.entries | Where-Object { -not $_.pastDue })
    if ($late) { Add-Check FAIL "Placeholders past their due date in assets.json: $(& $describe $late)" 'Replace each with the real asset and remove "placeholder" from its entry, or agree a new "due" date (asset-pipeline)' }
    if ($open) { Add-Check WARN "$($open.Count) placeholder(s) in assets.json to replace before release: $(& $describe $open)" 'Replace each with the real asset, then remove "placeholder" from its entry (asset-pipeline)' }
    # Copies of one file: each is imported and shipped, and a fix to one misses the others.
    $duplicates = @(Get-DoctorScan 'duplicate files' { Get-DuplicateAssetFiles $project })
    if ($duplicates) {
        Add-Check WARN "Files with the same content, each imported and shipped on its own: $(($duplicates | Select-Object -First 3 | ForEach-Object { $_.Files -join ' = ' }) -join '; ')$(if ($duplicates.Count -gt 3) { " and $($duplicates.Count - 3) more" })" `
            'Keep one copy, point the scenes, resources and code that use the others at it, then delete the others'
    }

    # Pixel art: Nearest filtering declared, so check the imports that would blur or smear it (asset-pipeline).
    $pixel = Get-DoctorScan 'pixel art imports' { Get-PixelArtImportReport $project $projectGodot } @{ pixelArt = $false }
    if ($pixel.pixelArt) {
        $list = { param([string[]]$Files) "$(($Files | Select-Object -First 5) -join ', ')$(if ($Files.Count -gt 5) { " and $($Files.Count - 5) more" })" }
        if ($pixel.mipmaps) { Add-Check WARN "Pixel art textures with mipmaps (blurred when scaled down, a third more memory): $(& $list $pixel.mipmaps)" 'Import dock: Mipmaps > Generate off, then Reimport; or a PixelArt import preset' }
        if ($pixel.lossy) { Add-Check WARN "Pixel art textures with Lossy compression (artefacts around hard edges): $(& $list $pixel.lossy)" 'Import dock: Compress > Mode Lossless' }
        if ($pixel.vram) { Add-Check WARN "Pixel art textures with VRAM or Basis compression (smeared colours; often set by Detect 3D): $(& $list $pixel.vram)" 'Import dock: Compress > Mode Lossless, and Detect 3D > Compress To Disabled' }
        foreach ($setting in $pixel.stretch) { Add-Check INFO "Pixel art: $setting, so pixels can end up uneven sizes" 'Project Settings > Display > Window > Stretch: Mode viewport (or canvas_items), Scale Mode integer' }
        if (-not ($pixel.mipmaps -or $pixel.lossy -or $pixel.vram)) { Add-Check OK "Pixel art: $($pixel.textures) texture(s) imported without mipmaps, lossy or VRAM compression" }
    }

    $hygiene = Get-DoctorScan 'repository files' { Get-RepositoryHygiene $project } @{ lfsPointers = @(); secrets = @(); reserved = @(); caseTwins = @(); wrongCase = @() }
    $first = { param($items) "$((@($items) | Select-Object -First 5) -join ', ')$(if (@($items).Count -gt 5) { " and $(@($items).Count - 5) more" })" }
    if ($hygiene.lfsPointers) {
        Add-Check FAIL "Git LFS pointer files instead of assets (LFS was not pulled): $(& $first $hygiene.lfsPointers)" 'git lfs install; git lfs pull (in CI: actions/checkout with lfs: true, or the workflow''s lfs input)'
    }
    if ($hygiene.secrets) {
        Add-Check FAIL "Signing keys or login files are committed: $(& $first $hygiene.secrets)" 'git rm --cached them, add them to .gitignore, replace the keys (they are public now), and pass them to CI as secrets'
    }
    # Every key has to be revoked, so up to 20 places are named, not 5.
    $keys = Get-DoctorScan 'key scan' { Get-TrackedKeys $project } @{ keys = @(); envFiles = @() }
    if ($keys.keys) {
        $places = "$((@($keys.keys) | Select-Object -First 20) -join ', ')$(if (@($keys.keys).Count -gt 20) { " and $(@($keys.keys).Count - 20) more" })"
        Add-Check FAIL "API keys or private keys in tracked files (anyone who can clone the repository can use them): $places" 'Revoke each key and make a new one now: once committed it stays in the git history, so deleting the line is not enough. Then keep keys out of the repository: read them at run time from an untracked .env (init ignores .env files) or from CI secrets'
    }
    if ($keys.envFiles) {
        Add-Check FAIL ".env files are committed (they hold keys and passwords): $(& $first $keys.envFiles)" 'git rm --cached them and add .env and .env.* to .gitignore (keep a .env.example with the names and no values), then replace every key they held: once committed they stay in the git history'
    }
    if ($hygiene.reserved) {
        Add-Check FAIL "Names Windows cannot create (a checkout there fails or loses them): $(& $first $hygiene.reserved)" 'Rename them: CON, PRN, AUX, NUL, COM1-9 and LPT1-9 are reserved with any extension, and names cannot end in a dot or a space'
    }
    if ($hygiene.caseTwins) {
        Add-Check FAIL "Paths that differ only in case (Windows and macOS keep one of each pair): $(& $first $hygiene.caseTwins)" 'Rename or merge them'
    }
    if ($hygiene.wrongCase) {
        Add-Check WARN "res:// paths whose case differs from the file, which load on Windows but not on Linux or in an exported game: $(& $first $hygiene.wrongCase)" 'Write the path exactly as the file is named'
    }

    # The instructions every agent session loads, against the kit's real flags and the project's real files.
    foreach ($problem in @(Get-DoctorScan 'agent instructions' { Get-InstructionProblems $project })) { Add-Check $problem.Status $problem.Message $problem.Fix }
    $copyProblem = Get-PluginCopyProblem $project
    if ($copyProblem) { Add-Check $copyProblem.Status $copyProblem.Message $copyProblem.Fix }

    # Work that lives on one disk is lost with it (Eastshade postmortem); keep the game in git with a remote.
    $gitRoot = Get-GitRoot $project
    $remotes = @(if ($gitRoot) { (Invoke-GitBounded $gitRoot @('remote') 'git remote').Lines })
    if (Test-PartialStep 'git remote') { Write-Verbose 'Listed in "partial": nothing is known about the remotes.' }
    elseif (-not $gitRoot) {
        Add-Check WARN 'The project is not in a git repository, so there is no history or backup' 'git init, commit, and push to a private remote'
    } elseif ($remotes.Count -eq 0) {
        Add-Check WARN 'The git repository has no remote, so the only copy is on this disk' 'git remote add origin <url>; git push -u origin HEAD'
    }

    # Scenes merged by node (init -SceneMerge). Without the driver git merges them as text, which can lose a node's place.
    $merges = if ($gitRoot) { Get-SceneMergeState $project }
    if ($merges -and $merges.Rule) {
        if ($merges.Foreign) { Add-Check INFO 'Scenes are merged with a gdmerge driver that is not the kit''s, so a node that lost its place is not noticed before validate runs' "$(Format-KitCommand 'init -SceneMerge') replaces it with the kit's" }
        elseif (-not $merges.Driver) { Add-Check WARN '.gitattributes merges scenes with gdmerge, but this clone does not have the kit''s driver (or has an older one), so git merges them without its check' (Format-KitCommand 'init -SceneMerge') }
        elseif (-not $merges.Program) { Add-Check WARN 'Scenes are to be merged with gdmerge, which is not on PATH: git merges them as text here' 'Install gdmerge: https://github.com/hyprtuna/gdmerge/releases' }
        else { Add-Check OK 'Scenes that git cannot merge go to gdmerge' }
    } elseif ($merges -and $merges.Worktrees -gt 1) {
        Add-Check INFO "This repository has $($merges.Worktrees) working copies: when two change the same scene, gdmerge can merge it by node" "$(Format-KitCommand 'init -SceneMerge') (needs gdmerge)"
    }

    # Two workflows that call the kit run twice on every push and pull request. With one concurrency group (what init writes) and cancel-in-progress,
    # each run cancels the other, so Export and Release showed as failed after 0 seconds on every pull request for a week while Test passed.
    if ($gitRoot) {
        $callers = @(Get-KitWorkflowFiles $gitRoot)
        if ($callers.Count -gt 1) {
            $groups = @($callers | ForEach-Object { if ((Get-Content -LiteralPath $_.FullName -Raw) -match '(?m)^\s*group:\s*(?<g>\S.*?)\s*$') { $Matches.g } })
            $shared = @($groups | Group-Object | Where-Object Count -gt 1).Count -gt 0
            $names = @($callers | ForEach-Object { ".github/workflows/$($_.Name)" })
            Add-Check WARN "Two workflows call the kit ($(& $first $names)): each push and pull request runs both$(if ($shared) { ', and they share a concurrency group with cancel-in-progress, so each run cancels the other (Export and Release show as failed after 0 seconds)' })" 'Delete one of them (init keeps .github/workflows/hyperdot.yml)'
        }
    }

    # AGENTS.md runs the kit from HYPERDOT_KIT (init writes that when the kit is outside the game, issue 314): an agent copying
    # its commands here gets /ci/godot/hyperdot.ps1 when the variable is unset or points elsewhere. INFO: doctor itself runs.
    $agentsFile = Join-Path $(if ($gitRoot) { $gitRoot } else { $project }) 'AGENTS.md'
    if ((Test-Path -LiteralPath $agentsFile) -and (Get-Content -LiteralPath $agentsFile -Raw).Contains('$HYPERDOT_KIT')) {
        $thisKit = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../../..')) -replace '\\', '/'
        $set = "$env:HYPERDOT_KIT"
        if (-not $set) {
            Add-Check INFO 'AGENTS.md runs the kit from $HYPERDOT_KIT, which is not set in this shell' "Set HYPERDOT_KIT=$thisKit (init puts it in .claude/settings.local.json for Claude Code; a terminal needs it in the shell profile)"
        } elseif (-not (Test-Path -LiteralPath (Join-Path $set 'ci/godot/hyperdot.ps1') -PathType Leaf)) {
            Add-Check INFO "AGENTS.md runs the kit from `$HYPERDOT_KIT, but $set has no ci/godot/hyperdot.ps1" "Point HYPERDOT_KIT at the kit's clone, such as $thisKit"
        } else { Add-Check OK "HYPERDOT_KIT points at the kit ($set)" }
    }

    # Files the kit wrote that are not committed: a fresh clone of the game would lack the instructions, skills and
    # workflow its agents rely on.
    $kitFiles = @()
    if ($gitRoot) {
        $kitFiles = @(Get-UncommittedKitFiles $project)
        Set-JsonField uncommittedKitFiles @($kitFiles | ForEach-Object { [ordered]@{ path = $_.path; status = $_.status; machinePath = $_.machinePath } })
        if ($kitFiles.Count) {
            $machine = @($kitFiles | Where-Object machinePath | ForEach-Object path)
            $caution = if ($machine) { "; $(& $first $machine) name$(if ($machine.Count -eq 1) { 's' }) a path of this machine, so check or keep $(if ($machine.Count -eq 1) { 'it' } else { 'them' }) local (.claude/settings.local.json is the machine's own) before committing" } else { '' }
            Add-Check WARN "Files the kit wrote are not committed: $(& $first @($kitFiles | ForEach-Object path))$caution" 'Review them with git diff, then commit on a branch (git switch -c bugfix/kit-files; git add <files>; git commit). doctor -ReportIssue offers to tell the kit''s maintainers'
        }
    }

    # The GDD's feature grammar (Get-GddProblems): status reads it, so a malformed line fails here with its one fix, instead
    # of a warning an agent can note and step past.
    $gddPath = Get-GddPath $Info
    if ($gddPath) {
        $gdd = Read-Gdd $gddPath
        $gddProblems = @(Get-GddProblems $gdd)
        if ($gddProblems.Count -eq 0) { Add-Check OK "GDD: $(@($gdd.features).Count) feature(s), each with one Priority and one Fun line" }
        foreach ($gddProblem in $gddProblems) { Add-Check FAIL "$gddPath line $($gddProblem.line): $($gddProblem.problem)" $gddProblem.fix }
        # A rejected idea status cannot read only warns: the log still tells a person what was turned down.
        foreach ($bad in @(Get-GddRejectionProblems $gdd)) { Add-Check WARN "$gddPath line $($bad.line): $($bad.problem)" $bad.fix }
    }

    # --- Tests ------------------------------------------------------------------------------------
    $testRunners = @($Info.Runners | Where-Object { $_ -in $script:TestFrameworkRunners })
    if ($testRunners.Count -eq 0 -and (Test-PartialStep 'project files')) { Add-PartialStep 'test runners' "the time limit, while the project's files were read" }
    elseif ($testRunners.Count -eq 0) {
        Add-Check WARN 'No tests found; only the load check and smoke run will happen' "Run: $(Format-KitCommand 'init') (adds a starter test)"
    } else {
        Add-Check OK "Test runners: $($Info.Runners -join ', ')"
    }
    $gutFiles = @(Get-GutTestFiles $project)
    $unprefixed = @($gutFiles | Where-Object { $_.Name -notlike 'test_*' })
    if ($unprefixed.Count -gt 0 -and -not (Test-Path -LiteralPath (Join-Path $project '.gutconfig.json'))) {
        Add-Check WARN "GUT only runs files named test_*.gd; these won't run: $($unprefixed.Name -join ', ')" 'Rename them, or set "prefix" in .gutconfig.json'
    }
    $ignored = (Get-GitignoreFiles $project | ForEach-Object { Get-Content -LiteralPath $_ -Raw }) -join "`n"
    if ($gameCsproj -match 'gdUnit4\.test\.adapter' -and $ignored -notmatch 'gdunit4_testadapter') {
        Add-Check WARN 'gdUnit4Net generates gdunit4_testadapter_v5/ in the project, and .gitignore does not exclude it' 'Add gdunit4_testadapter*/ to .gitignore (or run init)'
    }
    $searchRoot = if ($Info.Solution) { Split-Path $Info.Solution } else { $project }
    $testsWithoutCoverage = @(Get-DoctorScan 'coverage packages' { Find-ProjectFiles -Root $searchRoot -Filter '*.csproj' |
        Where-Object { $c = Get-Content -LiteralPath $_.FullName -Raw; $c -match 'Microsoft\.NET\.Test\.Sdk' -and $c -notmatch 'coverlet\.collector' } })
    if ($testsWithoutCoverage.Count -gt 0) {
        Add-Check INFO "No coverage for $($testsWithoutCoverage.Name -join ', ') (-Coverage needs coverlet.collector)" 'dotnet add package coverlet.collector'
    }
    # Simulation in C# that nothing stops from calling the clock or a global generator: folders named in architecture.json, and libraries
    # beside the game that implement IDeterministic.
    $unchecked = @(Get-DoctorScan 'simulation code' {
        $before = $script:CatchStops
        $script:CatchStops = $true
        $listed = try { (Get-ArchitectureConfig $project).simulation } catch { Add-Check WARN $_.Exception.Message 'Correct architecture.json: the architecture runner stops on it'; @() }
        finally { $script:CatchStops = $before }
        $named = @($listed | Where-Object { $_ -notmatch '[*?]' } | ForEach-Object { Join-Path $project $_ })
        foreach ($csproj in @(Find-ProjectFiles -Root $searchRoot -Filter '*.csproj')) {
            $c = Get-Content -LiteralPath $csproj.FullName -Raw
            if ($c -match 'Microsoft\.NET\.Test\.Sdk') { continue }
            $inside = $csproj.DirectoryName + [System.IO.Path]::DirectorySeparatorChar
            $folders = if ($csproj.DirectoryName -eq $project) { @($named | Where-Object { $_.StartsWith($inside) -and (Test-Path -LiteralPath $_ -PathType Container) -and @(Find-ProjectFiles -Root $_ -Filter '*.cs' | Select-Object -First 1).Count }) }
                elseif (-not $project.StartsWith($inside)) { @(Find-ProjectFiles -Root $csproj.DirectoryName -Filter '*.cs' | Where-Object { Test-DeterministicType ([System.IO.File]::ReadAllText($_.FullName)) } | ForEach-Object DirectoryName | Select-Object -Unique) }
            foreach ($folder in $folders) { if (Test-SimulationRules $csproj.FullName $folder) { continue }; [System.IO.Path]::GetRelativePath($project, $folder) -replace '\\', '/' }
        }
    })
    if ($unchecked.Count -gt 0) {
        Add-Check INFO "Simulation code in $($unchecked -join ', ') may call the clock or a global generator without a build error (determinism)" (Format-KitCommand "init -Simulation $(if ("$unchecked" -match "[^\w./, -]| ") { "'$($unchecked -join ',')'" } else { $unchecked -join ',' })")
    }
    # Godot builds and runs a C# game in Debug, and a plain library it references inherits that: no optimisation. A hot path
    # in one (a server tick, pathfinding, a simulation) can run several times slower than it will ship, and bench measures it
    # that way (issue 311). The library can opt in with <Optimize>true</Optimize> for every configuration.
    if ($isCSharp) {
        $gameDir = Split-Path $csprojs[0].FullName
        foreach ($ref in [regex]::Matches($gameCsproj, '<ProjectReference\s+Include="(?<p>[^"]+)"')) {
            $refPath = Join-Path $gameDir ($ref.Groups['p'].Value -replace '\\', '/')
            if (-not (Test-Path -LiteralPath $refPath)) { continue }
            $refText = Get-Content -LiteralPath $refPath -Raw
            if ($refText -match 'Godot\.NET\.Sdk|Microsoft\.NET\.Test\.Sdk' -or $refText -match '<Optimize>') { continue }
            Add-Check INFO "Godot builds the game in Debug, so $(Split-Path $refPath -Leaf) runs unoptimised in every kit run and in bench" 'If it holds a hot path (a server tick, pathfinding, a simulation), set <Optimize>true</Optimize> in its csproj for every configuration, and measure before and after'
        }
        # bench counts the managed bytes each frame allocates only through a monitor the game registers (issue 392): a
        # gen-0 collection count stays at 0 for small steady garbage, which still collects later as a hitch.
        # The solution folder, so a library beside the game that registers them counts; a comment naming it does not.
        $registers = @(Get-DoctorScan 'allocation monitor' { Find-ProjectFiles -Root $searchRoot -Filter '*.cs' | Where-Object { (Get-Content -LiteralPath $_.FullName -Raw) -match '"hyperdot/allocated_bytes"' } })
        if ($registers.Count -eq 0 -and -not (Test-PartialStep 'allocation monitor')) {
            Add-Check INFO 'bench cannot count what each frame allocates: no C# file registers the monitor hyperdot/allocated_bytes' 'Register it in an autoload (the performance skill, "C#: zero garbage in the frame loop"); bench then reports allocations and takes -MaxAllocBytesPerFrame'
        }
    }
    # quarantine.json: a test in quarantine still runs but does not fail the run, for a few weeks, with an owner. After its
    # date the test counts again, and this is a FAIL until it is fixed or deleted (Rare's rule for Sea of Thieves).
    $quarantine = Read-Quarantine $project
    $quarantineFix = 'Each entry: runner (dotnet, gdunit4, godottest or gut), name (as in runnerResults[].failures[].name), owner, until (yyyy-MM-dd), reason'
    foreach ($problem in $quarantine.Problems) { Add-Check FAIL "quarantine.json: $problem" $quarantineFix }
    foreach ($q in $quarantine.Entries | Where-Object Expired) {
        Add-Check FAIL "The quarantine of $($q.Runner) $($q.Name) ended on $($q.Until) (owner $($q.Owner)); its failures count again" 'Fix the test or delete it, then remove its quarantine.json entry'
    }
    foreach ($q in $quarantine.Entries | Where-Object { -not $_.Expired -and $_.DaysLeft -gt 28 }) {
        Add-Check WARN "The quarantine of $($q.Runner) $($q.Name) lasts $($q.DaysLeft) more days" 'Keep it to a few weeks: a test nobody fixes by then is not worth keeping'
    }
    $active = @($quarantine.Entries | Where-Object { -not $_.Expired })
    if ($active) { Add-Check INFO "$($active.Count) test(s) in quarantine.json run but do not fail the run: $(($active | ForEach-Object { "$($_.Name) (owner $($_.Owner), until $($_.Until))" }) -join '; ')" }

    # --- Release builds ---------------------------------------------------------------------------
    if ($isCSharp -and $gameCsproj -match 'Microsoft\.NET\.Test\.Sdk|gdUnit4|Chickensoft\.GoDotTest' -and $gameCsproj -notmatch 'ExportRelease') {
        Add-Check WARN 'Test packages are referenced unconditionally, so they ship in release builds' `
            "Put them in an ItemGroup with Condition=""'`$(Configuration)' != 'ExportRelease'"" (or run init)"
    }
    $testDirs = @($gutFiles | ForEach-Object { (ConvertTo-ResPath $project $_.DirectoryName) -replace '^res://', '' } |
        ForEach-Object { ($_ -split '/')[0] } | Where-Object { $_ })
    $testDirs += @(Find-ProjectFiles -Root $project -Filter '*.flow.json' | ForEach-Object { (ConvertTo-ResPath $project $_.DirectoryName) -replace '^res://', '' } |
        ForEach-Object { ($_ -split '/')[0] } | Where-Object { $_ })
    if (Test-Path -LiteralPath (Join-Path $project 'test')) { $testDirs += 'test' }
    $testDirs = @($testDirs | Sort-Object -Unique)
    $details = Get-ExportPresetDetails $project
    if ($details.Count -eq 0) {
        Add-Check INFO 'No export presets yet' 'Project > Export > Add...'
    }
    # Godot exports resources only; notes and design documents ship only when a preset's include_filter pulls them in.
    $documents = @(Get-DoctorScan 'exported documents' { Find-ProjectFiles -Root $project -Filter '*.*' | Where-Object { $_.Extension -in '.md', '.pdf' } |
        ForEach-Object { [System.IO.Path]::GetRelativePath($project, $_.FullName) -replace '\\', '/' } })
    $presetsText = if ($details.Count -gt 0) { Get-Content -LiteralPath (Join-Path $project 'export_presets.cfg') -Raw } else { '' }
    foreach ($preset in $details.Values) {
        $filter = $presetsText -match "(?ms)name=""$([regex]::Escape($preset.Name))"".*?^exclude_filter=""(?<f>[^""]*)""" ? $Matches.f : ''
        $include = $presetsText -match "(?ms)name=""$([regex]::Escape($preset.Name))"".*?^include_filter=""(?<f>[^""]*)""" ? $Matches.f : ''
        $shipped = @($documents | Where-Object { (Test-ExportFilterMatch $_ $include) -and -not (Test-ExportFilterMatch $_ $filter) })
        if ($shipped.Count -gt 0) {
            Add-Check WARN "Export preset '$($preset.Name)' ships $($shipped.Count) document(s) because its include filter '$include' matches them: $(($shipped | Select-Object -First 3) -join ', ')" `
                'Add *.md, *.pdf to its exclude filter, or narrow the include filter'
        }
        $missing = @($testDirs | Where-Object { $filter -notmatch [regex]::Escape("$_/") })
        if ($missing.Count -gt 0) {
            Add-Check WARN "Export preset '$($preset.Name)' ships test folders: $($missing -join ', ')" `
                "Add $(($missing | ForEach-Object { "$_/*" }) -join ', ') to its exclude filter (or run init)"
        } else {
            Add-Check OK "Export preset '$($preset.Name)' ($($preset.Platform))"
        }
    }

    $platformProblems = Get-PlatformPresetProblems $project $projectGodot $gameCsproj $details
    foreach ($problem in $platformProblems) { Add-Check $problem[0] $problem[1] $problem[2] }

    # A doctor cut short must not read as a healthy project (#513).
    $partial = Get-PartialResult
    if ($partial) {
        Add-Check WARN "Not checked within the time limit (-TimeoutSec $($partial.timeoutSec)): $(($partial.skipped | ForEach-Object { "$($_.step) (waiting for $($_.waitingOn))" }) -join '; ')" `
            'See to what it waited for (an editor holding git, a GODOT_BIN that opens a window), or raise -TimeoutSec (0: no limit), and run doctor again'
    }

    # --- Report -----------------------------------------------------------------------------------
    $colors = @{ OK = 'Green'; INFO = 'Cyan'; WARN = 'Yellow'; FAIL = 'Red' }
    foreach ($check in $checks) {
        Write-Console ('[{0,-4}] ' -f $check.Status) -ForegroundColor $colors[$check.Status] -NoNewline
        Write-Console $check.Message
        if ($check.Fix -and $check.Status -ne 'OK') { Write-Console "       fix: $($check.Fix)" -ForegroundColor DarkGray }
    }
    $counts = $checks | Group-Object Status -AsHashTable
    $fails = if ($counts -and $counts.ContainsKey('FAIL')) { $counts['FAIL'].Count } else { 0 }
    $warns = if ($counts -and $counts.ContainsKey('WARN')) { $counts['WARN'].Count } else { 0 }
    Write-Console ''
    Write-CiLog "$fails problem(s), $warns warning(s)"
    Set-JsonField checks @($checks | ForEach-Object { [ordered]@{ status = $_.Status; message = $_.Message; fix = $_.Fix ? $_.Fix : $null } })
    Set-JsonField problems $fails
    Set-JsonField partial $partial
    Set-JsonField warnings $warns
    if ($ReportIssue) { Invoke-KitFilesIssueReport @($kitFiles) }
    if ($fails -gt 0) {
        Set-JsonField ok $false
        Set-JsonField error ([ordered]@{ code = 'doctor-problems'; message = "$fails problem(s) found" })
        Add-RunHistory $false 'doctor-problems'
        Write-JsonResult
        exit 1
    }
}
