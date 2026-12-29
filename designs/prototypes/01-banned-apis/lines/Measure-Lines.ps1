# The 71 test lines (marked //# in sim/) through both checks: how many each flags, and which of the three harmless ones (//#- ) are among them.
param([Parameter(Mandatory)][string]$Kit, [string]$List = "$PSScriptRoot/../BannedSymbols.txt")
Set-StrictMode -Version 3.0; $ErrorActionPreference = 'Stop'
$work = Join-Path ([System.IO.Path]::GetTempPath()) "banned-lines-$PID"
Copy-Item -LiteralPath $PSScriptRoot -Destination $work -Recurse
try {
    Copy-Item -LiteralPath $List -Destination "$work/sim/BannedSymbols.txt"
    $tests = [ordered]@{}
    foreach ($file in Get-ChildItem -LiteralPath "$work/sim" -Filter '*.cs') {
        $n = 0; foreach ($line in [System.IO.File]::ReadAllLines($file.FullName)) { $n++; if ($line -match '//#(?<harmless>-?)\s*(?<what>.*)$') { $tests["$($file.Name):$n"] = [pscustomobject]@{ What = $Matches.what; Harmless = [bool]$Matches.harmless } } }
    }
    $report = { param($Name, $Flagged)
        $hit = @($tests.Keys | Where-Object { $_ -in $Flagged })
        $bad = @($tests.Keys | Where-Object { -not $tests[$_].Harmless })
        "$($Name): $(@($hit | Where-Object { $_ -in $bad }).Count) of $($bad.Count) forbidden lines, $(@($hit | Where-Object { $_ -notin $bad }).Count) of $($tests.Count - $bad.Count) harmless ones"
        "  not flagged: $(@($bad | Where-Object { $_ -notin $hit } | ForEach-Object { $tests[$_].What }) -join '; ')"
        "  harmless but flagged: $(@($hit | Where-Object { $_ -notin $bad } | ForEach-Object { $tests[$_].What }) -join '; ')" }

    # The kit's rule, on the lines without their marks, as Get-ArchitectureReport calls it.
    . "$Kit/ci/godot/lib/Common.ps1"; . "$Kit/ci/godot/lib/Architecture.ps1"
    $kitHits = @(foreach ($file in Get-ChildItem -LiteralPath "$work/sim" -Filter '*.cs') {
        $lines = @([System.IO.File]::ReadAllLines($file.FullName) -replace '\s*//#.*$'); $text = $lines -join "`n"
        $collections = @([regex]::Matches($text, '\b(Dictionary|HashSet)<[^;=(]*?>\s+(?<n>\w+)\s*[=;{]') | ForEach-Object { $_.Groups['n'].Value })
        for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -notmatch '^\s*//' -and (Find-NondeterministicCall $lines[$i] $true $collections)) { "$($file.Name):$($i + 1)" } }
    })
    & $report 'Kit rule' $kitHits
    $log = @(& dotnet build "$work/sim" --nologo -v q -clp:NoSummary 2>&1 | ForEach-Object { "$_" })
    if ($LASTEXITCODE -ne 0) { throw "the test lines do not build: $($log | Select-Object -Last 5)" }
    & $report "Analyzer, $(@(Get-Content -LiteralPath $List).Count) entries" @($log | ForEach-Object { if ($_ -match '([\w.]+\.cs)\((\d+),\d+\): warning RS0030') { "$($Matches[1]):$($Matches[2])" } } | Select-Object -Unique)
} finally { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
