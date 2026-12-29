# Self-test for test -PlantBugs (#582): which lines count as changed, the order of the planted bugs, and whole runs. On a GDScript
# game in a git repository the bugs no test notices are listed with file and line, a test that catches one takes it off the list, one
# that hangs and one that does not compile are counted apart, one that deletes files leaves the game, the player's user:// and the
# bugs after it alone, and nothing changed is said to be no check. The C# example runs within its cap. Needs Godot and, for C#,
# the .NET SDK (-NoCSharp leaves that out, -NoGodot leaves every kit run out).
param([switch]$NoGodot, [switch]$NoCSharp)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

$root = Split-Path $PSScriptRoot -Parent
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$work = Join-Path ([System.IO.Path]::GetTempPath()) "planted-test-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
New-Item -ItemType Directory -Force $work | Out-Null
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
function Write-Text([string]$Path, [string]$Text) { New-Item -ItemType Directory -Force (Split-Path $Path) | Out-Null; [System.IO.File]::WriteAllText($Path, $Text) }
function Invoke-Git([string]$Dir, [string[]]$Arguments) {
    & git -C $Dir -c user.name=test -c user.email=test@example.invalid -c core.autocrlf=false -c commit.gpgsign=false @Arguments 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "git $($Arguments -join ' ') failed" }
}
# Every file of a game with its hash, but what any run writes: the import cache, a new script's .uid and GUT.
function Get-GameHash([string]$Dir) {
    $files = @(Get-ChildItem -LiteralPath $Dir -Recurse -File -Force | Where-Object { $_.FullName -notmatch '[\\/](\.git|\.godot|addons|bin|obj|test-results)[\\/]' -and $_.Extension -ne '.uid' } | Sort-Object FullName)
    return ($files | ForEach-Object { "$($_.FullName) $((Get-FileHash -LiteralPath $_.FullName).Hash)" }) -join "`n"
}
function Invoke-Kit([string]$Project, [string[]]$Arguments) {
    $out = & pwsh -NoProfile -NonInteractive -File $kit test -Json -Quiet -Project $Project -Results (Join-Path $work 'results') @Arguments 2>(Join-Path $work 'stderr.log')
    $script:LastExit = $LASTEXITCODE
    return ($out -join "`n") | ConvertFrom-Json -AsHashtable
}
function Get-Places([object[]]$Entries) { return (@($Entries | ForEach-Object { "$($_.file):$($_.line) $($_.from)>$($_.to)" } | Sort-Object) -join ', ') }

try {
    foreach ($lib in 'Common', 'WorkingTree', 'GdStatements', 'PlantedBugs') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }

    # Where a bug can go, and that planting changes that place only.
    $text = "extends Node`r`nconst A = 3`r`nfunc f(a, b):`r`n`tvar s = `"`"`"one`r`n`ttwo + 2`r`n`t`"`"`"`r`n`treturn a + b + 1`r`n"
    $swaps = @(Get-CodeSwaps $text $false)
    Assert-True ((@($swaps | ForEach-Object { "$($_.Line):$($_.From)>$($_.To)" }) -join ' ') -eq '7:+>- 7:+>- 7:1>2') "bugs go in code only, not in a constant or a long string ($(@($swaps | ForEach-Object { "$($_.Line):$($_.From)>$($_.To)" }) -join ' '))"
    $where = { param($Text, $CSharp) @(Get-CodeSwaps $Text $CSharp | ForEach-Object { "$($_.Line):$($_.From)" }) -join ' ' }
    Assert-True ((& $where "const P = {`n`t`"a`": 5,`n}`nenum E {`n`tA = 1,`n}`nclass In:`n`tconst B = 2`n`tfunc f(`n`t`ta,`n`t) -> int:`n`t`tvar s = '''`n`t`t3 + 3`n`t`t'''`n`t`treturn a + 1`n" $false) -eq '15:+ 15:1') 'constants and enums of several lines, in a class too, and long strings are left alone'
    Assert-True ((& $where "func a(x,`n`t`tb: int = 4) -> int:`n`treturn x + 1`nfunc c() \`n`t-> int:`n`treturn foo(`n`t`t2 - x)`nvar t = `"`"`"`nhello`n`"`"`"`nvar p:`n`tget:`n`t`treturn 3`nclass In:`n`tconst T = [`n`t`t62,`n`t]`n`tvar u = 7`n" $false) -eq '3:+ 3:1 7:2 7:- 13:3 18:7') "code after a signature or a string of several lines gets bugs ($(& $where "func a(x,`n`t`tb: int = 4) -> int:`n`treturn x + 1`nfunc c() \`n`t-> int:`n`treturn foo(`n`t`t2 - x)`n" $false))"
    Assert-True ((& $where "class A {`n  string p = `"`"`"`"a `"`"`" 1 + 1`"`"`"`" + 2;`n  int q = 4 + r;`n}`n" $true) -eq '2:+ 2:2 3:4 3:+') 'a C# raw string ends with as many quotes as it began'
    if (-not $IsWindows) {
        $links = Join-Path $work 'links'; Write-Text "$links/addons/a.gd" "extends Node`n"
        foreach ($name in 'gone.gd', 'addons/gone.gd') { [void][System.IO.File]::CreateSymbolicLink("$links/$name", '/nonexistent') }
        Assert-True ((@(Get-CopyFiles $links @($links) $false '') -join ' ') -eq 'addons/a.gd') 'a link whose target is gone is not copied'
    }
    Assert-True ((& $where "class A {`n  string p = @`"C:\`" + 1;`n  string q = @`"`"`"hi`"`" x`n 1 + 1`" + 2;`n  string r = `"a`" + 3;`n}`n" $true) -eq '2:+ 2:1 4:+ 4:2 5:+ 5:3') 'C# verbatim strings end where C# ends them'
    Assert-True ((& $where "func f():`n`tvar s = `"it's`n 2 + 3`n lines`" + a`n`treturn a - 1`n" $false) -eq '4:+ 5:- 5:1') 'a plain GDScript string of several lines is left alone'
    Assert-True ((& $where "func f():`n`tvar s = `"abc`n`"`n`treturn a - 1`nconst S = `"abc`n 1 + 1`" + str(5 + 6)`n" $false) -eq '4:- 4:1') 'a string that ends at the margin ends no function, and a constant of several lines stays one'
    Assert-True ((& $where "func f():`n`tvar s = `"`"`"He said \`"hi\`"`"`"`" + a`n`tprint(`"level 1 + 2`")`n`treturn a - 1`n" $false) -eq '2:+ 4:- 4:1') 'an escaped quote before the end of a long string does not turn the code around'

    # Bigger bugs: which statements are taken out, and which would not compile without.
    $drops = { param($Text, $CSharp) @(Get-CodeDrops $Text $CSharp | ForEach-Object { "$($_.Line):$($_.From)>$($_.To)" }) -join ' | ' }
    $script1 = @('extends Node', 'var on := true', 'func f(x: int) -> int:', "`tprint(x)", "`tadd(x)", "`tif x == 3: x = 4", "`telse: x = 5", "`tif x == 4: x = 6", "`t# a comment", '',
        "`telif x: x = 7", "`tlog_text += `"it's", ' 2 + 3', " lines`"", "`tif x > 8: x = 9", "`tfill(x,", "`t`t2)", "`tvar y := false", "`twhile x: x -= 1", "`tif x:", "`t`treturn 1", "`tawait done", "`treturn x",
        'func g() -> void: total += 1')
    foreach ($end in "`n", "`r`n") {
        $said = & $drops ($script1 -join $end) $false
        Assert-True ($said -ceq '5:add(x)>pass | 15:if x > 8: x = 9>pass | 19:while x: x -= 1>pass | 22:await done>pass | 24:total += 1>pass | 18:false>true') "GDScript statements that can go ($(if ($end.Length -eq 2) { 'CRLF' } else { 'LF' })): $said"
    }
    $said = & $drops "class A {`n  [Attr(true)]`n  const bool B = true;`n  bool ok = true;`n  void F() {`n    x = 1;`n    Foo();`n    if (a)`n      b = 1;`n    var y = 1;`n    GD.Print(1);`n    i++;`n    x =`n      5;`n    return;`n  }`n}`n" $true
    $odd = & $drops "class A {`n  A(int a) => _a = a;`n  [DllImport(`"c`")] static extern int f(int d);`n  void F() {`n    Foo(); return 3;`n    switch (a) {`n      case 1:`n        Foo();`n        return;`n      case 2:`n        break;`n    }`n    x = b switch { true => 1, false => 2 };`n    while (true) { }`n  }`n}`n" $true
    Assert-True ($odd -ceq '13:x = b switch { true => 1, false => 2 };>;') "C# code that would not compile without is left alone: $odd"
    $odd = & $drops "class A {`n  void F(out int n, out Dictionary<string, int> m) {`n    n = 1; `n    m = new();`n    Help(out k);`n    switch (a) {`n      case 1:`n        if (b)`n        {`n          return;`n        }`n        return;`n      case 2:`n      {`n        Foo();`n        return;`n      }`n      default:`n        return;`n    }`n  }`n}`n" $true
    Assert-True ($odd -ceq '10:return;>; | 15:Foo();>;') "the return that ends the last section of a switch and what fills an out parameter stay: $odd"
    $odd = & $drops "func f():`n`ta(); var k = 3`n`tprinter.append(3)`n`tif a:`n`t`tif b: hp = 3`n`telse:`n`t`tprints(k)`n`twhile true:`n`t`tbreak`n" $false
    Assert-True ($odd -ceq '3:printer.append(3)>pass | 5:if b: hp = 3>pass') "GDScript: a declaration after a semicolon stays, an else belongs to its own if: $odd"
    foreach ($case in @(@('server.listen(80)', $true), @('peer.create_server(80, 4)', $true), @('new TcpListener(ip, 0)', $true), @('_listen_to(a)', $false), @('callable.bind(3)', $false))) {
        Assert-True (($case[0] -cmatch $script:PortOpeners) -eq $case[1]) "opens a port: $($case[0]) $($case[1])"
    }
    Assert-True ($said -ceq '6:x = 1;>; | 7:Foo();>; | 12:i++;>; | 15:return;>; | 4:true>false') "C# statements that can go: $said"

    # Several copies. The runs are made up: a bug on an even line is noticed. Copy 2 cannot be made (its folder is a file), copy 3 breaks
    # at its second bug: each takes only itself out, and every bug is judged once.
    $stub = Join-Path $work 'stub.ps1'
    Write-Text $stub @'
function Invoke-PlantRun([string]$Kind, [string]$Target, [string]$Work, [string]$Filter, [int]$LimitSec) {
    Start-Sleep -Milliseconds 100
    $number = [System.IO.Path]::GetFileName($Work); $copy = if ($number -eq 'w3') { "$Work/copy" } else { "$(Split-Path $Work)/copy" }
    if ($number -notmatch '^w') { $copy = "$Work/copy" }
    $lines = [System.IO.File]::ReadAllLines("$copy/a.gd"); $at = [array]::IndexOf($lines, 'BUG') + 1
    if ($number -eq 'w3' -and $at -and (Test-Path "$Work/once")) { throw 'no space left' }
    if ($number -eq 'w3' -and $at) { [System.IO.File]::WriteAllText("$Work/once", '') }
    [pscustomobject]@{ Verdict = 'ran'; Failed = @(if ($at -and $at % 2 -eq 0) { 'test_a' }); Total = 1; Code = 0; Said = ''; Seconds = 0.1 }
}
'@
    $judge = { param([int]$Jobs, [string[]]$Files, [scriptblock]$Prepare)
        $at = Join-Path $work "queue$([guid]::NewGuid().ToString('N').Substring(0, 6))"; $source = Join-Path $at 'source'; $first = Join-Path $at 'copy'
        Write-Text "$source/a.gd" ((@('x') * 12) -join "`n"); Copy-PlantFile $source $first 'a.gd'
        & $Prepare $at
        $one = @{ Root = $source; Copy = $first; Work = $at; Good = (Get-CopyState $first); Volatile = @(); Targets = @{ gut = $first }; Sound = @{ gut = [pscustomobject]@{ Seconds = 0.1; Code = 0 } }; Filter = ''; Excused = @() }
        $queue = [System.Collections.Concurrent.ConcurrentQueue[object]]::new([object[]]@(foreach ($n in 1..12) { [pscustomobject]@{ At = $n; Swap = [pscustomobject]@{ Line = $n; Column = 0; From = 'x'; To = 'BUG'; Relative = 'a.gd'; Runs = @('gut') } } }))
        $answers = @(Invoke-PlantQueue $one $Files $queue $Jobs | Sort-Object At)
        "$(@($answers | ForEach-Object { "$($_.At)$($_.Verdict[0])" }) -join ' ') | $([System.IO.File]::ReadAllText("$first/a.gd") -ceq [System.IO.File]::ReadAllText("$source/a.gd"))"
    }
    $quiet = $script:QuietMode; $script:QuietMode = $true; $libs = $script:PlantLibs; $script:PlantLibs = @($libs) + $stub; . $stub
    $right = '1m 2n 3m 4n 5m 6n 7m 8n 9m 10n 11m 12n | True'
    try {
        foreach ($case in @(
                @('one copy', 1, @('a.gd'), {}), @('one copy of four cannot be made, another breaks later', 4, @('a.gd'), { param($At) [System.IO.File]::WriteAllText("$At/w2", ''); [System.IO.File]::WriteAllText("$At/w4", '') }),
                @('no copy but the first can be made', 3, @('a.gd', 'gone.gd'), {}))) {
            $said = & $judge $case[1] $case[2] $case[3]
            Assert-True ($said -ceq $right) "planting in several copies, $($case[0]): $said"
        }
        # No worker at all: the first copy's folder for its runs is taken too, and the bugs are done in it one after another.
        [System.IO.File]::AppendAllText($stub, "`nfunction New-PlantWorker(`$Number, `$One, `$Files, `$Queue, `$Together) { throw 'none' }`n")
        $said = & $judge 3 @('a.gd') {}
        Assert-True ($said -ceq $right) "planting in several copies, none takes part: $said"
    } finally { $script:QuietMode = $quiet; $script:PlantLibs = $libs; . (Join-Path $root 'ci/godot/lib/PlantedBugs.ps1') }

    Assert-True ((Set-CodeSwap $text $swaps[1]) -ceq $text.Replace('a + b + 1', 'a + b - 1')) 'a planted bug changes its own place, and keeps the line endings'
    foreach ($swap in $swaps) { $swap | Add-Member File 'a.gd' }
    $order = @(Get-SwapOrder $swaps); $moved = @(Get-CodeSwaps ("# new line`r`n" + $text) $false); foreach ($swap in $moved) { $swap | Add-Member File 'a.gd' }
    Assert-True ((@($order | ForEach-Object { "$($_.Column)$($_.To)" }) -join ' ') -eq (@(Get-SwapOrder $moved | ForEach-Object { "$($_.Column)$($_.To)" }) -join ' ')) 'an edit elsewhere in the file keeps the order'

    # Changed lines: committed on the branch, uncommitted, new files, and a changed line that looks like a header.
    $repo = Join-Path $work 'lines repo'
    Write-Text "$repo/a b.gd" "extends Node`nfunc f():`n`treturn 1`nfunc g():`n`treturn 2`n"
    Invoke-Git $work @('init', '-q', '-b', 'main', $repo)
    Assert-True ((Get-ChangeBase $repo) -eq '' -and (Get-ChangedLines $repo '').ContainsKey('a b.gd')) 'without a commit every file is new'
    Invoke-Git $repo @('add', '-A'); Invoke-Git $repo @('commit', '-q', '-m', 'one')
    Invoke-Git $repo @('checkout', '-q', '-b', 'work')
    Write-Text "$repo/a b.gd" "extends Node`nfunc f():`n`treturn 5`nfunc g():`n`treturn 2`n"
    Invoke-Git $repo @('commit', '-q', '-a', '-m', 'two')
    Write-Text "$repo/a b.gd" "extends Node`nfunc f():`n`treturn 5`nfunc g():`n`treturn 2`n++ b/x`n`tpass`n"
    Write-Text "$repo/new.cs" "class A {}`n"
    $changed = Get-ChangedLines $repo (Get-ChangeBase $repo)
    Assert-True ($changed.Count -eq 2 -and (@($changed['a b.gd'] | Sort-Object) -join ' ') -eq '3 6 7' -and $changed.ContainsKey('new.cs') -and $null -eq $changed['new.cs']) "the branch's commits, uncommitted lines and new files count ($(@($changed.Keys) -join ', '): $(@($changed['a b.gd'] | Sort-Object) -join ' '))"

    if (-not $NoGodot) {
        $game = Join-Path $work 'game'
        Copy-Item -LiteralPath (Join-Path $root 'examples/gdscript') -Destination $game -Recurse
        foreach ($made in '.godot', 'test-results', 'addons') { Remove-Item -LiteralPath (Join-Path $game $made) -Recurse -Force -ErrorAction SilentlyContinue }
        Invoke-Git $work @('init', '-q', '-b', 'main', $game)
        Write-Text "$game/.gitignore" ".godot/`ntest-results/`naddons/`n"
        Invoke-Git $game @('add', '-A'); Invoke-Git $game @('commit', '-q', '-m', 'the game')

        $doc = Invoke-Kit $game @('-Runners', 'gut', '-PlantBugs', '5')
        Assert-True ($LastExit -eq 0 -and $doc.ok -and $doc.plantedBugs.reason -eq 'nothing-changed' -and $doc.plantedBugs.planted -eq 0 -and $doc.plantedBugs.message -match '^No bug was planted') "nothing changed is said, and is no check ($($doc.plantedBugs.message))"
        $doc = Invoke-Kit $game @('-Runners', 'validate', '-PlantBugs', '5')
        Assert-True ($doc.ok -and $doc.plantedBugs.reason -eq 'no-unit-tests') "a run without unit tests says so ($($doc.plantedBugs.reason))"

        # Line 4 and 5: noticed and missed. 8: `i + 1` to `i - 1` hangs. 13: `==` to `!=` wipes the copy and the game's user://.
        # 18: a String minus a String does not compile.
        Write-Text "$game/rules.gd" (@(
                'class_name Rules', 'extends RefCounted', 'static func price(count: int) -> int:', "`tvar cost := count * 1", "`treturn mini(cost, 90)",
                'static func climb(to: int) -> int:', "`tvar i := 0", "`twhile i != to: i = i + 1", "`treturn i",
                'static func clean(name: String) -> void:', "`t# Only a save of this name.", "`tvar wanted := `"old`"", "`tif name == wanted:", "`t`t_wipe(`"res://`")", "`t`t_wipe(`"user://`")",
                'static func title(name: String) -> String:', "`tvar mark: String = `"-`"", "`treturn name + mark",
                'static func _wipe(folder: String) -> void:', "`tfor file in DirAccess.get_files_at(folder): DirAccess.remove_absolute(folder.path_join(file))",
                "`tfor sub in DirAccess.get_directories_at(folder): _wipe(folder.path_join(sub))") -join "`n")
        $test = "extends GutTest`n`nfunc test_price():`n`tassert_eq(Rules.price(6), 6)`n`tassert_eq(Rules.climb(4), 4)`n`tRules.clean(`"new`")`n`tassert_eq(Rules.title(`"a`"), `"a-`")`n"
        Write-Text "$game/test/test_rules.gd" $test

        # The player's user:// of this game: a home of the test's own, with a save in it.
        $playerHome = Join-Path $work 'player'
        $saved = @{}; foreach ($name in 'APPDATA', 'XDG_DATA_HOME') { $saved[$name] = [Environment]::GetEnvironmentVariable($name) }
        $title = [regex]::Match([System.IO.File]::ReadAllText("$game/project.godot"), 'config/name="(?<n>[^"]+)"').Groups['n'].Value
        $save = Join-Path $playerHome "$(if ($IsWindows) { 'Godot' } else { 'godot' })/app_userdata/$title/save.json"
        Write-Text $save '{}'
        $hash = Get-GameHash $game
        try {
            if ($IsWindows) { $env:APPDATA = $playerHome } else { $env:XDG_DATA_HOME = $playerHome }
            $doc = Invoke-Kit $game @('-Runners', 'gut', '-PlantBugs', '100')
        } finally { foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) } }
        $bugs = $doc.plantedBugs
        Write-Host "       $($bugs.message) ($($bugs.seconds) s)"
        Write-Host "       missed: $(Get-Places $bugs.missed); timed out: $(Get-Places $bugs.timedOut); broken: $(Get-Places $bugs.broken)"
        Assert-True ($LastExit -eq 0 -and $doc.ok -and $null -eq $bugs.reason -and $bugs.scope -eq 'changed') 'missed bugs are a warning, not a failure'
        Assert-True ((Get-Places $bugs.missed) -match 'rules\.gd:5 90>91') 'a bug no test notices is listed with its file, line and change'
        Assert-True ((Get-Places $bugs.timedOut) -match 'rules\.gd:8 \+>-') 'a bug that hangs is counted apart'
        Assert-True ((Get-Places $bugs.broken) -match 'rules\.gd:18 \+>-') 'a bug that does not compile is counted apart'
        Assert-True ($bugs.planted -eq $bugs.candidates -and $bugs.leftOut -eq 0 -and $bugs.planted -eq $bugs.noticed + @($bugs.missed).Count + @($bugs.timedOut).Count + @($bugs.broken).Count) 'the counts add up'
        Assert-True ((Get-Places (@($bugs.missed) + @($bugs.timedOut) + @($bugs.broken))) -notmatch 'score|main|playtest') 'only the changed code is planted in'
        Assert-True ($bugs.noticed -ge 3) "after the bug that deletes the copy's files, the others are still judged ($($bugs.noticed) noticed)"
        Assert-True ((Get-GameHash $game) -eq $hash) 'the game''s files are unchanged'
        Assert-True (Test-Path -LiteralPath $save) 'the player''s user:// is untouched'
        Assert-True (@(Get-ChildItem -LiteralPath ([System.IO.Path]::GetTempPath()) -Directory -Filter 'hyperdot-planted-*' | Where-Object { $_.CreationTime -gt (Get-Date).AddMinutes(-10) }).Count -eq 0) 'the copy is gone'
        Assert-True ((Get-Content -LiteralPath (Join-Path $work 'results/summary.md') -Raw) -match '## Planted bugs[\s\S]+rules\.gd:5') 'summary.md lists them'

        Write-Text "$game/test/test_rules.gd" ($test + "`tassert_eq(Rules.price(500), 90)`n")
        $doc = Invoke-Kit $game @('-Runners', 'gut', '-PlantBugs', '100')
        Assert-True ((Get-Places $doc.plantedBugs.missed) -notmatch 'rules\.gd:5 90>91') 'a test that catches a bug takes it off the list'
        $doc = Invoke-Kit $game @('-Runners', 'gut', '-PlantBugs', '1', '-PlantIn', 'all')
        Assert-True ($doc.plantedBugs.planted -eq 1 -and $doc.plantedBugs.leftOut -eq $doc.plantedBugs.candidates - 1 -and $doc.plantedBugs.candidates -gt 50) "-PlantIn all plants in all code, and says what the cap left out ($($doc.plantedBugs.leftOut))"

        $env:HYPERDOT_PLANT_JOBS = 'abc'
        try { $doc = Invoke-Kit $game @('-Runners', 'gut', '-PlantBugs', '1') } finally { Remove-Item Env:HYPERDOT_PLANT_JOBS }
        Assert-True ($doc.error.code -eq 'invalid-arguments') "HYPERDOT_PLANT_JOBS=abc is refused at the start: $($doc.error.message)"

        # As many copies as one likes give the same answer. A test that needs one fixed port fails in the copies that find it taken: those
        # drop out, and every bug is still judged.
        $answers = @{}
        try {
            foreach ($jobs in 1, 3) {
                $env:HYPERDOT_PLANT_JOBS = "$jobs"
                $bugs = (Invoke-Kit $game @('-Runners', 'gut', '-PlantBugs', '100')).plantedBugs; $bugs.Remove('seconds')
                $answers[$jobs] = $bugs | ConvertTo-Json -Depth 8 -Compress
            }
            Assert-True ($answers[1] -ceq $answers[3] -and $bugs.planted -gt 10) "one copy and three give the same answer ($($bugs.message))"
            $listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0); $listener.Start(); $port = $listener.LocalEndpoint.Port; $listener.Stop()
            Write-Text "$game/test/test_port.gd" "extends GutTest`n`nfunc test_port():`n`tvar server := TCPServer.new()`n`tassert_eq(server.listen($port, `"127.0.0.1`"), OK)`n`tawait wait_seconds(1.0)`n`tserver.stop()`n"
            $doc = Invoke-Kit $game @('-Runners', 'gut', '-PlantBugs', '100')
            $said = @(Get-Content -LiteralPath (Join-Path $work 'stderr.log') | Where-Object { $_ -match 'dropped out' })
            Assert-True ($said.Count -ge 1 -and $doc.plantedBugs.planted -eq $bugs.planted) "a fixed port: $($said.Count) of 3 copies dropped out, $($doc.plantedBugs.planted) of $($bugs.planted) bugs judged"
        } finally { Remove-Item Env:HYPERDOT_PLANT_JOBS -ErrorAction Ignore; Remove-Item -LiteralPath "$game/test/test_port.gd" -ErrorAction Ignore }

        # A test in quarantine notices nothing; a script git ignores is no reason to stop; and tests that fail on the copy check nothing.
        Write-Text "$game/secret.gd" "extends Node`nfunc f(a):`n`treturn a + 1`n"
        Write-Text "$game/.gitignore" ".godot/`ntest-results/`naddons/`nsecret.gd`nlocal.cfg`n"
        Write-Text "$game/test/test_rules.gd" "extends GutTest`n`nfunc test_price():`n`tassert_eq(Rules.price(6), 6)`n`tassert_eq(Rules.price(500), 91, `"known`")`n"
        Write-Text "$game/quarantine.json" ('{ "tests": [ { "runner": "gut", "name": "test/test_rules.gd.test_price", "owner": "sam", "until": "' + (Get-Date).AddDays(5).ToString('yyyy-MM-dd') + '", "reason": "known" } ] }')
        $doc = Invoke-Kit $game @('-Runners', 'gut', '-PlantBugs', '100')
        Assert-True ($doc.ok -and $doc.plantedBugs.planted -gt 0 -and $doc.plantedBugs.noticed -eq 0) "a quarantined test does not count as noticing ($(if ($doc.ok) { $doc.plantedBugs.message } else { $doc.error.message; $doc.runnerResults[0].failures | ForEach-Object name }))"
        Remove-Item -LiteralPath "$game/quarantine.json"
        Write-Text "$game/local.cfg" 'x'
        Write-Text "$game/test/test_rules.gd" "extends GutTest`n`nfunc test_local():`n`tassert_true(FileAccess.file_exists(`"res://local.cfg`"))`n"
        $doc = Invoke-Kit $game @('-Runners', 'gut', '-PlantBugs', '3')
        Assert-True ($doc.ok -and $doc.plantedBugs.reason -eq 'copy-does-not-run' -and $doc.plantedBugs.message -match 'test_local') "a test that fails on the unchanged copy is named, and nothing counts as missed ($($doc.plantedBugs.message))"

        # A red run plants nothing, and -PlantIn alone is refused.
        Write-Text "$game/test/test_rules.gd" ($test + "`tassert_eq(1, 2)`n")
        $doc = Invoke-Kit $game @('-Runners', 'gut', '-PlantBugs', '1')
        Assert-True (-not $doc.ok -and $doc.error.code -eq 'tests-failed' -and -not $doc.ContainsKey('plantedBugs')) 'a red run plants nothing'
        $doc = Invoke-Kit $game @('-PlantIn', 'all')
        Assert-True ($doc.error.code -eq 'invalid-arguments') '-PlantIn without -PlantBugs is refused'

        if (-not $NoCSharp) {
            $csharp = Join-Path $work 'csharp'
            Copy-Item -LiteralPath (Join-Path $root 'examples/csharp') -Destination $csharp -Recurse
            Get-ChildItem -LiteralPath $csharp -Recurse -Directory -Force | Where-Object { $_.Name -in 'bin', 'obj', '.godot' } | Sort-Object { $_.FullName.Length } -Descending | Remove-Item -Recurse -Force
            $hash = Get-GameHash $csharp
            # The solution's gdUnit4 tests are not run: they need a display on some machines and take minutes.
            $doc = Invoke-Kit (Join-Path $csharp 'game') @('-Runners', 'dotnet', '-Filter', 'FullyQualifiedName~Example.Core.Tests', '-PlantBugs', '3')
            $bugs = $doc.plantedBugs
            Write-Host "       $($bugs.message) ($($bugs.seconds) s)"
            Assert-True ($doc.ok -and $bugs.planted -eq 3 -and $bugs.leftOut -gt 1000 -and $bugs.noticed + @($bugs.missed).Count + @($bugs.timedOut).Count + @($bugs.broken).Count -eq 3) 'a C# game: as many as asked, the rest counted as left out'
            Assert-True ($bugs.noticed -ge 1 -and @($bugs.broken).Count -lt 3) 'the .NET tests notice one'
            Assert-True ((Get-GameHash $csharp) -eq $hash) 'the C# game''s files are unchanged'
        }
    }
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
if ($failures.Count -gt 0) { Write-Host "$($failures.Count) check(s) failed" -ForegroundColor Red; exit 1 }
Write-Host 'Planted bugs: all checks passed'
