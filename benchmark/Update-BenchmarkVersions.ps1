#Requires -Version 7.6
<#
.SYNOPSIS
    Moves the benchmark's games, prompts and fixtures to the kit's Godot (or -To): config/features, Godot.NET.Sdk and the
    target framework, Android-only targets the new prebuilt template does not need, the prompts and designs that name the
    version; with -Notices, the third-party notices rebuilt with `credits`; and a dated line in docs/token-benchmark.md.

.DESCRIPTION
    Run by hand, never by the canary: moving the benchmark makes runs before and after two baselines (docs/token-benchmark.md).
    The version it moves from is the one the C# games pin (they must agree). The .NET is the one the new Godot needs
    (Get-GodotDotnetChannel, ci/godot/lib/Common.ps1). Recorded runs (reference-runs, calibration) are history and stay.

    Text that names the old version in another way (a sentence about what the old template wanted, say) is listed in
    `review` for a person, not rewritten.

    -Notices runs `credits` on every benchmark game that ships THIRD-PARTY-NOTICES.txt, with -Godot (default GODOT_BIN; the
    .NET build, for the C# games' runtime notices), after restoring the .NET runtime pack `credits` reads, and copies each
    game's notices to its solutions that ship them. Without it, the notices are listed in `review` as stale.

.EXAMPLE
    pwsh benchmark/Update-BenchmarkVersions.ps1 -DryRun                  # what would move
.EXAMPLE
    pwsh benchmark/Update-BenchmarkVersions.ps1 -Notices -Godot ~/.hyperdot/4.9-stable-mono/.../Godot_v4.9-stable_mono_linux.x86_64
#>
[CmdletBinding()]
param(
    [string]$Root = (Join-Path $PSScriptRoot '..'),
    [string]$To,
    [switch]$Notices,
    [string]$Godot = $env:GODOT_BIN,
    [switch]$DryRun,
    [switch]$Json
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 3.0
$Root = (Resolve-Path -LiteralPath $Root).Path
. (Join-Path $Root 'ci/godot/lib/Common.ps1')

function Get-Relative([string]$Path) { [System.IO.Path]::GetRelativePath($Root, $Path) -replace '\\', '/' }
function Get-MinorOf([string]$Version) { ($Version -split '\.')[0..1] -join '.' }

if (-not $To) { $To = [regex]::Match([System.IO.File]::ReadAllText((Join-Path $Root 'ci/godot/lib/Detect.ps1')), "KitGodotVersion = '(?<v>[\d.]+)'").Groups['v'].Value }
if ($To -notmatch '\A[0-9]+\.[0-9]+\.[0-9]+\z') { throw "Update-BenchmarkVersions: -To '$To' is not a version such as 4.9.0" }

# What the benchmark is on now: the C# games' pins, which must agree.
$games = Join-Path $Root 'benchmark/games'
$csprojs = @(Get-ChildItem -LiteralPath $games -Recurse -File -Filter '*.csproj' | Where-Object { $_.FullName -notmatch '[\\/](bin|obj|\.godot)[\\/]' })
$pins = @($csprojs | ForEach-Object { [regex]::Match([System.IO.File]::ReadAllText($_.FullName), 'Godot\.NET\.Sdk/(?<v>[\d.]+)').Groups['v'].Value } | Sort-Object -Unique)
if ($pins.Count -ne 1 -or -not $pins[0]) { throw "Update-BenchmarkVersions: the benchmark's C# games pin $(if ($pins) { $pins -join ', ' } else { 'no' }) Godot.NET.Sdk; make them agree first" }
$from = $pins[0]
$frameworks = @($csprojs | ForEach-Object { [regex]::Match([System.IO.File]::ReadAllText($_.FullName), '<TargetFramework>net(?<v>\d+\.\d+)</TargetFramework>').Groups['v'].Value } | Sort-Object -Unique)
if ($frameworks.Count -ne 1 -or -not $frameworks[0]) { throw "Update-BenchmarkVersions: the benchmark's C# games target $($frameworks -join ', '); make them agree first" }
$fromDotnet = $frameworks[0]
$toDotnet = Get-GodotDotnetChannel $To
$fromMinor = Get-MinorOf $from; $toMinor = Get-MinorOf $To

$changed = [System.Collections.Generic.List[string]]::new()
$review = [System.Collections.Generic.List[string]]::new()
# Rewrites are staged and written together once every check passed: a failed check leaves the tree as it was, and a
# rerun starts from the same place.
$pending = [ordered]@{}
function Set-Text([string]$Path, [string]$Before, [string]$After) {
    if ($After -ceq $Before) { return }
    $pending[$Path] = $After
    $changed.Add((Get-Relative $Path))
}
# As Invoke-TokenBenchmark's Test-BenchmarkTerm: a term the prompt itself holds is passed by echoing the question.
function Test-Term([string]$Text, [string]$Term) {
    if ($Term.StartsWith('re:')) { return [regex]::IsMatch($Text, $Term.Substring(3), 'IgnoreCase') }
    $pattern = $(if ($Term -match '^[A-Za-z0-9]') { '(?<![A-Za-z0-9])' }) + [regex]::Escape($Term) + $(if ($Term -match '[A-Za-z0-9]$') { '(?![A-Za-z0-9])' })
    return [regex]::IsMatch($Text, $pattern, 'IgnoreCase')
}
# Every file credits writes, and a fingerprint, so `changed` lists only what moved.
function Get-Fingerprint([string]$Path) { if (Test-Path -LiteralPath $Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash } else { '' } }

# -Notices needs the new Godot: checked before anything is written.
if ($Notices -and -not $DryRun -and (-not $Godot -or -not (Test-Path -LiteralPath $Godot -PathType Leaf))) {
    throw "Update-BenchmarkVersions: -Notices needs Godot $To (-Godot or GODOT_BIN), its .NET build for the C# games; nothing was written"
}
$noticeGames = @(Get-ChildItem -LiteralPath $games -Recurse -File -Filter 'THIRD-PARTY-NOTICES.txt' | Where-Object { $_.Directory.Name -eq 'game' } | ForEach-Object Directory)

if ($from -ne $To) {
    # The benchmark's own text and projects; recorded runs and calibration data are history.
    $places = @('benchmark/games', 'benchmark/templates', 'benchmark/game', 'benchmark/drift', 'tests/drift-fixture', 'tests/game-benchmark', 'tests/token-benchmark') | ForEach-Object { Join-Path $Root $_ } | Where-Object { Test-Path -LiteralPath $_ }
    $files = @(foreach ($place in $places) { Get-ChildItem -LiteralPath $place -Recurse -File | Where-Object { $_.FullName -notmatch '[\\/](bin|obj|\.godot)[\\/]' } })
    $files += @(foreach ($name in 'game-benchmark.json', 'game-programme.json', 'token-benchmark.json', 'drift-benchmark.json', 'PLAN.md') { $p = Join-Path $Root "benchmark/$name"; if (Test-Path -LiteralPath $p) { Get-Item -LiteralPath $p } })
    $fromFull = [regex]::Escape($from); $fromMinorRe = [regex]::Escape($fromMinor)
    foreach ($file in $files) {
        $before = [System.IO.File]::ReadAllText($file.FullName)
        $after = $before
        switch -Regex ($file.Name) {
            '^project\.godot$' {
                $after = [regex]::Replace($after, '(?m)^(config/features=PackedStringArray\(")' + $fromMinorRe + '"', { param($m) "$($m.Groups[1].Value)$toMinor`"" })
            }
            '\.csproj$' {
                $after = $after.Replace("Godot.NET.Sdk/$from", "Godot.NET.Sdk/$To")
                $after = $after.Replace("<TargetFramework>net$fromDotnet</TargetFramework>", "<TargetFramework>net$toDotnet</TargetFramework>")
                # From 4.8 the prebuilt Android template takes the game's own .NET: an Android-only target (and the comment
                # that explains it) only makes the export build for another one.
                if ([version]$toMinor -ge [version]'4.8') {
                    $after = [regex]::Replace($after, '(?m)^[ \t]*<!--[^\r\n]*Android[^\r\n]*-->[ \t]*\r?\n(?=[ \t]*<TargetFramework Condition="[^"]*android)', '')
                    $after = [regex]::Replace($after, '(?m)^[ \t]*<TargetFramework Condition="[^"]*android[^"]*">net[\d.]+</TargetFramework>[ \t]*\r?\n', '')
                }
            }
            '\.(json|md)$' {
                # Prompts, stage goals and designs: "Godot 4.8.0 is at the path", "this Godot 4.8 game" (also at a sentence's end).
                $after = [regex]::Replace($after, "Godot(\s+)$fromFull(?!\d|\.\d)", { param($m) "Godot$($m.Groups[1].Value)$To" })
                $after = [regex]::Replace($after, "Godot(\s+)$fromMinorRe(?!\d|\.\d)", { param($m) "Godot$($m.Groups[1].Value)$toMinor" })
            }
        }
        Set-Text $file.FullName $before $after
        # A programme whose prompt now holds one of its own required terms ("Godot 4.20" and the term 20) would not load,
        # and an answer could pass the term by echoing the prompt: the move stops before writing anything.
        if ($file.Name -match '\.json$' -and $after -cne $before) {
            $spec = try { $after | ConvertFrom-Json -AsHashtable } catch { $null }
            foreach ($task in @(if ($spec -is [System.Collections.IDictionary] -and $spec.Contains('tasks')) { $spec['tasks'] })) {
                if ($task -isnot [System.Collections.IDictionary] -or -not $task.Contains('prompt') -or -not $task.Contains('expected') -or -not $task['expected']) { continue }
                foreach ($key in 'mustInclude', 'mustAdd') {
                    if (-not $task['expected'].Contains($key)) { continue }
                    foreach ($term in @($task['expected'][$key])) {
                        if (Test-Term "$($task['title']) $($task['prompt'])" "$term") {
                            throw "Update-BenchmarkVersions: in $(Get-Relative $file.FullName), task '$($task['id'])' requires '$term', which its prompt holds once it names Godot $To; anchor the term (re:(?<![\d.])$term(?!\d)) first; nothing was written"
                        }
                    }
                }
            }
        }
        # For a person to read (generated notices are rebuilt below): what still names the old version another way, and a
        # rewritten line that also states a fact tied to the version (.NET, a target framework, a template, a platform),
        # which may no longer hold ("the .NET 9 target framework Godot 4.8's prebuilt Android template needs").
        if ($file.Name -match '\.(json|md|csproj|cfg)$') {
            $old = $before -split '\r?\n'
            $n = 0
            foreach ($line in ($after -split '\r?\n')) {
                $n++
                $rewritten = $n -le $old.Count -and $old[$n - 1] -cne $line
                if ($line -match "(?<![\d.])$fromMinorRe(?![\d])(\.\d+)?(?![\d])" -or ($fromDotnet -ne $toDotnet -and $line -match "net$([regex]::Escape($fromDotnet))\b") -or
                    ($rewritten -and $file.Name -notmatch '\.csproj$' -and $line -match '(?i)\.NET \d|\bnet\d+\.\d|template|Android|\bWeb\b|iOS')) {
                    $review.Add("$(Get-Relative $file.FullName):$n $($line.Trim())")
                }
            }
        }
    }

    # A dated line: runs before and after measured different engines.
    $doc = Join-Path $Root 'docs/token-benchmark.md'
    $text = [System.IO.File]::ReadAllText($doc)
    $anchor = [regex]::Match($text, '(?m)^- \*\*Godot version\.\*\*.*(?:\r?\n  .*)*')
    $today = [datetime]::UtcNow.ToString('yyyy-MM-dd', [cultureinfo]::InvariantCulture)
    $moved = "On $today they moved from Godot $from and .NET $($fromDotnet.Split('.')[0]) to $To and .NET $($toDotnet.Split('.')[0]) (``benchmark/Update-BenchmarkVersions.ps1``): runs before and after are different baselines."
    if (-not $text.Contains("to $To and .NET")) {
        # The item gains a line; a page without it gets it, at the end.
        $updated = if ($anchor.Success) { $text.Insert($anchor.Index + $anchor.Length, "`n  $moved") }
            else { $text.TrimEnd() + "`n`n- **Godot version.** The games under ``benchmark/games`` and the programme's game. $moved`n" }
        Set-Text $doc $text $updated
    }
    if (-not $DryRun) { foreach ($path in $pending.Keys) { [System.IO.File]::WriteAllText($path, $pending[$path]) } }
    if (-not $Notices) {
        foreach ($dir in $noticeGames) { $review.Add("$(Get-Relative (Join-Path $dir.FullName 'THIRD-PARTY-NOTICES.txt')) is from Godot ${from}: rerun with -Notices") }
    }
}

# The third-party notices name the engine's and the runtime's versions: -Notices rebuilds them from the Godot given,
# whether or not the pins moved in this run (a move made without -Notices is finished by a second run with it).
if ($Notices -and -not $DryRun) {
    $env:GODOT_BIN = (Resolve-Path -LiteralPath $Godot).Path
    # `credits` reads the .NET runtime's notices from its runtime pack in the NuGet cache, which a plain restore does
    # not fetch: a self-contained restore of an empty project does.
    $nuget = if ($env:NUGET_PACKAGES) { $env:NUGET_PACKAGES } else { Join-Path $HOME '.nuget/packages' }
    $major = $toDotnet.Split('.')[0]
    if ($csprojs.Count -gt 0 -and @(Get-ChildItem -Path (Join-Path $nuget "microsoft.netcore.app.runtime.*/$major.*/THIRD-PARTY-NOTICES.TXT") -ErrorAction SilentlyContinue).Count -eq 0) {
        $pack = Join-Path ([System.IO.Path]::GetTempPath()) "runtime-pack-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
        New-Item -ItemType Directory $pack | Out-Null
        try {
            $rid = [System.Runtime.InteropServices.RuntimeInformation]::RuntimeIdentifier
            [System.IO.File]::WriteAllText((Join-Path $pack 'pack.csproj'), "<Project Sdk=`"Microsoft.NET.Sdk`"><PropertyGroup><TargetFramework>net$toDotnet</TargetFramework><RuntimeIdentifier>$rid</RuntimeIdentifier><SelfContained>true</SelfContained></PropertyGroup></Project>")
            $null = & dotnet restore (Join-Path $pack 'pack.csproj') 2>&1
            if ($LASTEXITCODE) { throw "Update-BenchmarkVersions: dotnet restore of the .NET $toDotnet runtime pack failed ($LASTEXITCODE)" }
        } finally { Remove-Item -LiteralPath $pack -Recurse -Force -ErrorAction SilentlyContinue }
    }
    $kit = Join-Path $Root 'ci/godot/hyperdot.ps1'
    $written = @('THIRD-PARTY-NOTICES.txt', 'CREDITS.md', 'credits.json')
    foreach ($dir in $noticeGames) {
        $prints = @{}; foreach ($name in $written) { $prints[$name] = Get-Fingerprint (Join-Path $dir.FullName $name) }
        $out = & pwsh -NoProfile -NonInteractive -File $kit credits -Json -Quiet -Project $dir.FullName -Output $dir.FullName 2>$null
        $r = try { ($out -join "`n") | ConvertFrom-Json } catch { $null }
        if (-not $r -or -not $r.ok) { throw "Update-BenchmarkVersions: credits failed on $(Get-Relative $dir.FullName): $($out -join ' ')" }
        # A C# game's notices without the .NET runtime's are incomplete: credits only warns, this stops.
        $warnings = @(if ($r.PSObject.Properties['credits'] -and $r.credits.PSObject.Properties['warnings']) { $r.credits.warnings })
        $missing = @($warnings | Where-Object { $_.code -eq 'dotnet-notices-missing' })
        if ($missing.Count) { throw "Update-BenchmarkVersions: credits found no .NET $toDotnet runtime notices for $(Get-Relative $dir.FullName): $($missing[0].message)" }
        foreach ($name in $written) {
            $path = Join-Path $dir.FullName $name
            if ((Get-Fingerprint $path) -ne $prints[$name]) { $changed.Add((Get-Relative $path)) }
        }
        # The solutions that ship the credits files ship the game's.
        $solutions = Join-Path $dir.Parent.FullName 'solutions'
        if (Test-Path -LiteralPath $solutions) {
            foreach ($name in $written) {
                foreach ($copy in @(Get-ChildItem -LiteralPath $solutions -Recurse -File -Filter $name)) {
                    if ((Get-Fingerprint $copy.FullName) -eq (Get-Fingerprint (Join-Path $dir.FullName $name))) { continue }
                    Copy-Item -LiteralPath (Join-Path $dir.FullName $name) -Destination $copy.FullName -Force
                    $changed.Add((Get-Relative $copy.FullName))
                }
            }
        }
    }
}
$result = [ordered]@{
    from = $from; to = $To; dotnet = [ordered]@{ from = $fromDotnet; to = $toDotnet }; dryRun = [bool]$DryRun
    changed = @($changed | Sort-Object -Unique); review = @($review)
}
if ($Json) { $result | ConvertTo-Json -Depth 4 }
else {
    if ($from -eq $To) { Write-Host "The benchmark is on Godot $To already." }
    else {
        Write-Host "Godot $from -> $To, .NET $fromDotnet -> $toDotnet$(if ($DryRun) { ' (dry run: nothing written)' }): $($result.changed.Count) file(s)"
        foreach ($r in $review) { Write-Host "review  $r" }
    }
}
