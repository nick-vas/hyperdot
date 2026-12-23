#!/usr/bin/env pwsh
# Self-test of what a kit run records with HYPERDOT_COVERAGE set (lib/Common.ps1), on a copy of the kit. The first start
# writes the names of the kit's functions to a file in the coverage folder and later starts read it (#542); a name missing
# from it would lower the coverage figure without a word. The list must be the functions the parser finds; a start that
# reads it must record what one that wrote it does; a function added to the kit must be recorded in the folder that holds
# the old list; several first starts at once must leave one whole list. The reports count records, not the list.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$pwshPath = (Get-Process -Id $PID).Path
$dir = Join-Path ([IO.Path]::GetTempPath()) "coverage-recording-$PID"
$kit = Join-Path $dir 'kit'
New-Item -ItemType Directory -Force -Path (Join-Path $kit 'ci') | Out-Null
Copy-Item -LiteralPath (Join-Path $root 'ci/godot') -Destination (Join-Path $kit 'ci') -Recurse -Force
# `help plan` is the cheapest command: it prints one page of docs/help.md and writes nothing.
New-Item -ItemType Directory -Force -Path (Join-Path $kit 'docs') | Out-Null
Copy-Item -LiteralPath (Join-Path $root 'docs/help.md') -Destination (Join-Path $kit 'docs')
$script = Join-Path $kit 'ci/godot/hyperdot.ps1'
$failures = @()

# Starts of the kit side by side, each recording into $Folder.
function Start-Kit([string]$Folder, [int]$Count = 1) {
    $running = @(foreach ($n in 1..$Count) {
        $log = Join-Path $dir "$([guid]::NewGuid().ToString('N')).log"
        $process = Start-Process -FilePath $pwshPath -PassThru -Environment @{ HYPERDOT_COVERAGE = $Folder } -RedirectStandardOutput $log -RedirectStandardError "$log.err" `
            -ArgumentList '-NoProfile', '-NonInteractive', '-File', "`"$script`"", 'help', 'plan'
        $null = $process.Handle   # without it ExitCode is empty once the process has gone
        @{ process = $process; log = $log }
    })
    foreach ($run in $running) {
        $run.process.WaitForExit()
        if ($run.process.ExitCode -ne 0) { throw "help plan exited $($run.process.ExitCode): $(Get-Content -LiteralPath "$($run.log).err" -Raw)" }
    }
}
function Get-Lists([string]$Folder) { @(Get-ChildItem -LiteralPath $Folder -Filter '*.list' -File | Sort-Object LastWriteTimeUtc) }
function Get-Records([string]$Folder) { @(Get-ChildItem -LiteralPath $Folder -Filter '*.txt' -File | Sort-Object LastWriteTimeUtc) }
function Read-Record($File) { @(Get-Content -LiteralPath $File.FullName | Sort-Object) -join "`n" }

try {
    # What the list should hold, read the slow way.
    $expected = @(foreach ($file in @(Get-ChildItem -LiteralPath (Join-Path $kit 'ci/godot/lib') -Filter '*.ps1' -File) + @(Get-Item -LiteralPath $script)) {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$null)
        foreach ($fn in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)) { $fn.Name }
    }) | Where-Object { $_ -notin 'Start-KitCoverage', 'Add-KitCoverage', 'Get-KitFunctionNames' } | Sort-Object -Unique

    # Two starts in one folder, one after the other: the first writes the list, the second reads it.
    $shared = Join-Path $dir 'shared'
    Start-Kit $shared
    $lists = @(Get-Lists $shared)
    if ($lists.Count -ne 1) { throw "the first start left $($lists.Count) function lists, not 1" }
    $names = @(Get-Content -LiteralPath $lists[0].FullName)
    if (($names -join "`n") -ne (@($expected) -join "`n")) { $failures += "the list has $($names.Count) names and the kit $(@($expected).Count): $(@(Compare-Object @($expected) $names | ForEach-Object InputObject) -join ', ')" }
    Start-Kit $shared
    $records = @(Get-Records $shared)
    if ($records.Count -ne 2) { $failures += "two starts left $($records.Count) records" }
    elseif ((Read-Record $records[0]) -ne (Read-Record $records[1])) { $failures += "the start that read the list recorded something else than the one that wrote it:`n$(Read-Record $records[0])`n--- and`n$(Read-Record $records[1])" }
    if ((Read-Record $records[0]) -notmatch '(?m)^function:') { $failures += 'a start recorded no function at all' }
    if ((Read-Record $records[0]) -notmatch '(?m)^test:Test-CoverageRecording$') { $failures += 'a record does not name the test that started it' }

    # The second start must take its names from the file: with one name in it, that is the only function recorded.
    $one = @((Read-Record $records[0]) -split "`n" | Where-Object { $_ -like 'function:*' })[0].Substring(9)
    $planted = Join-Path $dir 'planted'
    New-Item -ItemType Directory -Force -Path $planted | Out-Null
    Set-Content -LiteralPath (Join-Path $planted $lists[0].Name) -Value $one
    Start-Kit $planted
    $seen = @((Read-Record @(Get-Records $planted)[0]) -split "`n" | Where-Object { $_ -like 'function:*' })
    if (($seen -join ',') -ne "function:$one") { $failures += "a start did not read the list that was there: it recorded $($seen.Count) functions" }

    # The kit gains a function that every start calls. The folder still holds the old list.
    $common = Join-Path $kit 'ci/godot/lib/Common.ps1'
    Add-Content -LiteralPath $common -Value "`nfunction Test-AddedLater { `$null = 1 }"
    $text = [IO.File]::ReadAllText($script)
    $changed = $text.Replace('Start-KitCoverage $Command', "Start-KitCoverage `$Command`nTest-AddedLater")
    if ($changed -eq $text) { throw 'hyperdot.ps1 no longer calls Start-KitCoverage $Command: this test must follow it' }
    [IO.File]::WriteAllText($script, $changed)
    $before = @(Get-Records $shared | ForEach-Object Name)
    Start-Kit $shared
    $new = @(Get-Records $shared | Where-Object { $_.Name -notin $before })
    if ($new.Count -ne 1 -or (Read-Record $new[0]) -notmatch '(?m)^function:Test-AddedLater$') { $failures += 'a function added to the kit is not recorded where an older list exists' }
    if (@(Get-Lists $shared).Count -ne 2) { $failures += "a changed kit left $(@(Get-Lists $shared).Count) lists, not one of its own beside the old one" }

    # A function of another lib file is renamed, with the file's length and date kept: only its text tells.
    $lib = Join-Path $kit 'ci/godot/lib/Calendar.ps1'
    $written = [IO.File]::GetLastWriteTimeUtc($lib)
    $text = [IO.File]::ReadAllText($lib)
    $old = [regex]::Match($text, '(?m)^function ([A-Za-z]+-[A-Za-z]+)').Groups[1].Value
    if (-not $old) { throw 'Calendar.ps1 has no function to rename: this test must follow it' }
    $renamed = $old.Substring(0, $old.Length - 1) + 'Q'
    [IO.File]::WriteAllText($lib, $text.Replace("function $old", "function $renamed"))
    [IO.File]::SetLastWriteTimeUtc($lib, $written)
    $before = @(Get-Lists $shared | ForEach-Object Name)
    Start-Kit $shared
    $new = @(Get-Lists $shared | Where-Object { $_.Name -notin $before })
    if ($new.Count -ne 1 -or $renamed -notin @(Get-Content -LiteralPath $new[0].FullName)) { $failures += "$old renamed to $renamed in Calendar.ps1, with its length and date kept, did not renew the list" }

    # Several first starts at once.
    $race = Join-Path $dir 'race'
    Start-Kit $race 6
    $lists = @(Get-Lists $race)
    $left = @(Get-ChildItem -LiteralPath $race -File | Where-Object { $_.Extension -notin '.txt', '.list' } | ForEach-Object Name)
    if ($lists.Count -ne 1) { $failures += "six starts at once left $($lists.Count) lists" }
    elseif (@(Get-Content -LiteralPath $lists[0].FullName).Count -ne @($expected).Count + 1) { $failures += "six starts at once left a list of $(@(Get-Content -LiteralPath $lists[0].FullName).Count) names, not $(@($expected).Count + 1)" }
    if ($left.Count) { $failures += "six starts at once left $($left -join ', ')" }
    $distinct = @(Get-Records $race | ForEach-Object { Read-Record $_ } | Sort-Object -Unique)
    if (@(Get-Records $race).Count -ne 6 -or $distinct.Count -ne 1) { $failures += "six starts at once left $(@(Get-Records $race).Count) records, $($distinct.Count) of them different" }

    # The report counts the starts, not the list beside them.
    $report = & $pwshPath -NoProfile -NonInteractive -File (Join-Path $PSScriptRoot 'Get-KitCoverage.ps1') -From $race -Json | ConvertFrom-Json
    if ($report.logs -ne 6) { $failures += "Get-KitCoverage.ps1 counted $($report.logs) records, not 6" }
} finally {
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures.Count) {
    foreach ($f in $failures) { Write-Host "FAILED $f" -ForegroundColor Red }
    exit 1
}
Write-Host 'Coverage recording: the function list is whole, read by later starts, renewed when the kit changes, and safe with several starts at once'
exit 0
