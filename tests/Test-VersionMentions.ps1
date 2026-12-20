#Requires -Version 7.6
# Version text that a Godot move would leave behind (#447). Godot minors older than the kit's ($KitGodotVersion in
# ci/godot/lib/Detect.ps1) may appear in the skills, docs, README, templates and the kit's own messages only as:
#   - a build, which is history: a patch version (4.7.2) or a dated line (a year on the line: "in October 2026 ...");
#   - a measurement: "measured on 4.7", "tested on", "checked on", "read on", "seen on", "verified on";
#   - a range: "4.7 and older", "4.7 or older", "4.7 and earlier", "before 4.7", "since 4.7", "from 4.7", "new in 4.7",
#     "up to 4.7", "starting with 4.7", "as of 4.7", "still on 4.7", "4.4 to 4.7";
#   - beside the kit's own minor on the same line ("4.7 and 4.8", "10 for Godot 4.8, 8 for 4.7"), which compares them.
#   - a range written with "+" (4.6+) or two versions ("between 4.3 and 4.6", "4.1 and 4.2").
# Only a minor that reads as Godot counts: after "Godot", after "in", "on", "for" or "at", or followed by "'s".
# "In 4.7 the keyboard is device 16", "## 4. Godot 4.7 specifics" or "4.7's default" read as the current engine and go
# stale at the next move; "4.5:1", "CC BY 4.0" and "vec2(4.0)" are not Godot. Also not versions: one after "d." (WCAG
# 2.4.7), before "%", ":", " s", " ms" or a digit, and inside a URL or a Markdown link (its text names a source). In ci/godot/lib only string literals are read (comments are notes).
# tests/version-mentions-allow.txt lists what stays on purpose, as "path<TAB>text on the line", never a line number.
# Runs without Godot. -Root checks another copy (the self-test of the rule itself uses tests/version-mentions-fixture).
param([string]$Root = (Split-Path $PSScriptRoot -Parent), [switch]$Json)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 3.0

# The rule itself first, on its fixture: exactly the lines that read as current are flagged, and a stale allowance is.
if (-not $PSBoundParameters.ContainsKey('Root')) {
    $fixture = Join-Path $PSScriptRoot 'version-mentions-fixture'
    $out = & pwsh -NoProfile -NonInteractive -File $PSCommandPath -Root $fixture -Json
    $r = ($out -join "`n") | ConvertFrom-Json
    $got = @($r.findings | ForEach-Object { "$($_.path):$($_.line)" } | Sort-Object)
    $want = @('ci/godot/lib/Messages.ps1:3', 'docs/page.md:1', 'docs/page.md:2', 'docs/page.md:3', 'docs/page.md:4')
    if (($got -join ',') -ne ($want -join ',') -or @($r.staleAllowances).Count -ne 1) {
        Write-Host "FAIL the fixture should flag $($want -join ', ') and one stale allowance; got $($got -join ', ') and $(@($r.staleAllowances).Count)"
        exit 1
    }
    Write-Host 'fixture  present-tense mentions flagged; dated, ranges, comparisons, non-versions, links, comments and allowed lines pass'
}

$detect = [System.IO.File]::ReadAllText((Join-Path $Root 'ci/godot/lib/Detect.ps1'))
$kit = [regex]::Match($detect, "KitGodotVersion = '(?<major>\d+)\.(?<minor>\d+)").Groups
if (-not $kit['minor'].Success) { throw 'Test-VersionMentions: KitGodotVersion not found in ci/godot/lib/Detect.ps1' }
$major = [int]$kit['major'].Value; $kitMinor = [int]$kit['minor'].Value
$kitText = "$major.$kitMinor"

# Paths read whole, and paths left out (history, release notes, research, the benchmark, and the page per Godot move).
$skip = @('CHANGELOG.md', 'changelog.d/', 'docs/godot-4.', 'docs/research.md', 'docs/case-study-', 'docs/gdc/', 'docs/roadmap.md')
$allowFile = Join-Path $Root 'tests/version-mentions-allow.txt'
$allow = @(if (Test-Path -LiteralPath $allowFile) {
        foreach ($line in [System.IO.File]::ReadAllLines($allowFile)) {
            if (-not $line.Trim() -or $line.StartsWith('#')) { continue }
            $parts = $line.Split("`t", 2)
            if ($parts.Count -ne 2) { throw "Test-VersionMentions: $allowFile line '$line' is not 'path<TAB>text'" }
            [pscustomobject]@{ Path = $parts[0]; Text = $parts[1]; Used = $false }
        }
    })

$older = ($(0..($kitMinor - 1)) | ForEach-Object { "$_" }) -join '|'
$mention = [regex]"(?<![\d.])$major\.(?<m>$older)(?:\.x)?(?![\d])(?!\.\d)"
$notVersion = [regex]'^(?:\s?%|:\d|\s?(?:s|ms|fps|MB|GB|KB|px|m|cm|x|degrees|frames|rooms)\b|×|\d)'
$asGodotBefore = [regex]'(?i)(\bGodot(\s+Engine)?|\b(in|on|for|at))\s+$'
$asGodotAfter = [regex]"^(\.x)?'s\b"
$forms = @(
    '(?i)\b(measured|tested|checked|read|seen|verified|built|run|ran|written|made)\s+(on|with|in|against)\s+(Godot\s+)?{v}'
    '(?i){v}(\.x)?\s+(and|or)\s+(older|earlier|before|newer|later)'
    '(?i)\b(before|since|from|up to|until|new in|added in|removed in|deprecated in|introduced in|starting with|as of|still on)\s+(Godot\s+)?{v}'
    '(?i)\b\d+\.\d+\s+(to|-|–|and|or)\s+{v}\b|\b{v}\s*(to|-|–|and|or)\s*\d+\.\d+'
    '{v}\+'
)
$dated = [regex]'\b20\d\d\b'
$kitOnLine = [regex]"(?<![\d.])$([regex]::Escape($kitText))(?![\d])"

function Test-Accepted([string]$Line, [System.Text.RegularExpressions.Match]$Hit) {
    $after = $Line.Substring($Hit.Index + $Hit.Length)
    if ($notVersion.IsMatch($after)) { return $true }
    if (-not $asGodotBefore.IsMatch($Line.Substring(0, $Hit.Index)) -and -not $asGodotAfter.IsMatch($after)) { return $true }
    foreach ($url in [regex]::Matches($Line, '(https?://\S+|\[[^\]]*\]\([^)]*\))')) {
        if ($Hit.Index -ge $url.Index -and $Hit.Index -lt $url.Index + $url.Length) { return $true }
    }
    if ($dated.IsMatch($Line) -or $kitOnLine.IsMatch($Line)) { return $true }
    $v = [regex]::Escape(($Hit.Value -replace '\.x$', ''))
    foreach ($form in $forms) { if ([regex]::IsMatch($Line, $form.Replace('{v}', $v))) { return $true } }
    return $false
}

# The text to read, as (path, line number, line): Markdown, JSON, text and scripts whole; the kit's PowerShell
# libraries as their string literals only.
function Get-Lines {
    $files = @(foreach ($dir in '.agents/skills', 'docs', 'ci/godot/templates') {
            $full = Join-Path $Root $dir
            if (Test-Path -LiteralPath $full) { Get-ChildItem -LiteralPath $full -Recurse -File | Where-Object { $_.Extension -in '.md', '.json', '.txt', '.gd', '.cs', '.cfg', '.yml' } }
        })
    $readme = Join-Path $Root 'README.md'
    if (Test-Path -LiteralPath $readme) { $files += Get-Item -LiteralPath $readme }
    foreach ($file in $files) {
        $relative = [System.IO.Path]::GetRelativePath($Root, $file.FullName) -replace '\\', '/'
        if (@($skip | Where-Object { $relative.StartsWith($_) }).Count) { continue }
        $n = 0
        foreach ($line in [System.IO.File]::ReadAllLines($file.FullName)) { $n++; [pscustomobject]@{ Path = $relative; Line = $n; Text = $line } }
    }
    $lib = Join-Path $Root 'ci/godot/lib'
    foreach ($file in @(Get-ChildItem -LiteralPath $lib -File -Filter '*.ps1' -ErrorAction SilentlyContinue)) {
        $relative = [System.IO.Path]::GetRelativePath($Root, $file.FullName) -replace '\\', '/'
        $tokens = $null; $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$errors)
        $strings = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] -or $n -is [System.Management.Automation.Language.ExpandableStringExpressionAst] }, $true)
        foreach ($s in $strings) {
            # One string can span lines; each of its lines counts on its own.
            $i = 0
            foreach ($part in ($s.Extent.Text -split "`n")) { [pscustomobject]@{ Path = $relative; Line = $s.Extent.StartLineNumber + $i; Text = $part }; $i++ }
        }
    }
}

$findings = [System.Collections.Generic.List[object]]::new()
$seen = [System.Collections.Generic.HashSet[string]]::new()
foreach ($l in Get-Lines) {
    foreach ($hit in $mention.Matches($l.Text)) {
        if (Test-Accepted $l.Text $hit) { continue }
        $allowed = @($allow | Where-Object { $_.Path -eq $l.Path -and $l.Text.Contains($_.Text) })
        if ($allowed.Count) { foreach ($a in $allowed) { $a.Used = $true }; continue }
        if ($seen.Add("$($l.Path):$($l.Line)")) { $findings.Add([pscustomobject]@{ Path = $l.Path; Line = $l.Line; Version = $hit.Value; Text = $l.Text.Trim() }) }
    }
}
$stale = @($allow | Where-Object { -not $_.Used })

if ($Json) {
    [ordered]@{ kitMinor = $kitText; findings = @($findings | ForEach-Object { [ordered]@{ path = $_.Path; line = $_.Line; version = $_.Version; text = $_.Text } }); staleAllowances = @($stale | ForEach-Object { [ordered]@{ path = $_.Path; text = $_.Text } }) } |
        ConvertTo-Json -Depth 5
} else {
    foreach ($f in $findings) { Write-Host "FAIL $($f.Path):$($f.Line) names Godot $($f.Version) as if current (Godot $kitText is the kit's): $($f.Text)" }
    foreach ($s in $stale) { Write-Host "FAIL tests/version-mentions-allow.txt: '$($s.Path)' no longer has '$($s.Text)'; remove the line" }
    if ($findings.Count -eq 0 -and $stale.Count -eq 0) { Write-Host "version mentions: none names an older Godot minor as current (kit $kitText)" }
}
exit ($findings.Count + $stale.Count -gt 0 ? 1 : 0)
