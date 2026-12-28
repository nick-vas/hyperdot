#!/usr/bin/env pwsh
# Self-test of the structure comparison (ci/godot/lib/Structure.ps1, #628) in temporary games. After `status -SaveStructure`,
# planted decay is named with its rule, file and line: architecture findings, a new oversized function in GDScript and in C#, one
# that was oversized and grew. Clean growth, more findings in a game that grew faster, moved and renamed files are not. A rule
# whose settings, revision, engine or state changed is left out and named; without a baseline status says nothing; a damaged
# baseline and a scan cut short report no decay. The function counter is held to a file of awkward code in each language, and
# the scan to a pinned hash, so that a change to a rule raises its revision. Needs no Godot.
param([switch]$UpdatePin)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
foreach ($lib in 'Common', 'Report', 'Status', 'Architecture', 'Structure') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
$temp = Join-Path ([System.IO.Path]::GetTempPath()) "structure-$PID"
$failures = [System.Collections.Generic.List[string]]::new()

function Assert-True([bool]$Condition, [string]$Message) {
    if ($Condition) { Write-Host "ok       $Message" } else { Write-Host "FAILED   $Message" -ForegroundColor Red; $failures.Add($Message) }
}
function Set-Text([string]$Game, [string]$File, [string]$Text) {
    $path = Join-Path $Game $File
    New-Item -ItemType Directory -Force (Split-Path $path) | Out-Null
    Set-Content -LiteralPath $path -Value $Text
}
# $Count distinct lines of a body, so that a function has $Count + 1 code lines.
function Get-Body([int]$Count, [string]$Line = "`tx += 1") { return (@($Line) * $Count) -join "`n" }
function New-Game([string]$Name) {
    $game = Join-Path $temp $Name
    Set-Text $game 'project.godot' "config_version=5`n`n[application]`n`nconfig/name=`"$Name`"`nconfig/features=PackedStringArray(`"4.8`")`n"
    # 1 finding, 1 oversized function of 4 and about 100 code lines.
    Set-Text $game 'player.gd' "extends Node`nvar x := 0`nfunc _process(_delta: float) -> void:`n`tget_node(`"A`").show()`nfunc big() -> void:`n$(Get-Body 60)`nfunc small() -> void:`n$(Get-Body 30)`nfunc tiny() -> void:`n`tpass`n"
    return $game
}
function Get-Info([string]$Game, [string]$Godot = '4.8.0') { return [pscustomobject]@{ ProjectDir = $Game; GodotVersion = $Godot } }
function Save-Baseline([string]$Game) { Save-Structure (Get-Info $Game) *> $null }
function Get-Report([string]$Game, [string]$Godot = '4.8.0') {
    $report = Get-StructureReport (Get-Info $Game $Godot)
    return [pscustomobject]@{ Structure = $report.Structure; Problem = $report.Problem; Text = $(if ($report.Structure) { @(Format-StructureChanges $report.Structure) -join "`n" } else { '' }) }
}
function Invoke-Kit([string[]]$Arguments) {
    $out = & pwsh -NoProfile -NonInteractive -File $kit @Arguments -Json 2>$null
    return [pscustomobject]@{ Code = $LASTEXITCODE; Doc = ($out -join "`n" | ConvertFrom-Json -DateKind String) }
}

try {
    # --- the function counter ---------------------------------------------------------------------------------------
    $gd = @'
extends Node
@rpc("any_peer") func shot(
	a: int,
	b := {"x": 1},
) -> void:
	var d = {
"k": 1,
}
	print("""
func fake():
""")

	# comment
	if a and \
b:
		var f = func inner(): return 1
	pass
static func one() -> int: return 1
class In:
	func deep():
		pass

		pass
	func deep2(): pass
var x: int:
	set(v):
		x = v
func last():
	pass
@abstract class Out:
	const D = {
"k": 1,
}
	class Mid:
		func a(): pass
	func b(): pass
'@
    $got = @(Get-ScriptFunctions ([string[]]((Get-ScriptCode ($gd -replace "`r") $false) -split "`n")) $false | ForEach-Object { "$($_.Line) $($_.Name) $($_.Lines)" }) -join '; '
    Assert-True ($got -eq '2 shot 11; 18 one 1; 20 In.deep 3; 24 In.deep2 1; 28 last 2; 35 Out.Mid.a 1; 36 Out.b 1') "GDScript functions and their code lines: $got"
    $cs = @'
using Godot;
namespace A.B;
#region Foo (x)
public partial class Hero(int hp) : Node, IFoo<int>
{
    [Export(PropertyHint.Range, "0,{")] public int A { get; set; } = Make(1);
    private readonly List<int> _a = new(3) { 1, 2 };
    private static readonly Func<int, int> F = Wrap(x => { return x; });
    public int B => Calc(3);
    public int C { get { return Calc(1); } set { if (value > 1) { Go(); } } }
    [Signal] public delegate void DiedEventHandler(int a);
    public Hero(string s) : this(int.Parse(s)) { Go(); }
    [Rpc(CallLocal = true)]
    public (int a, int b) Pair<T>(T x, char c = '{')
        where T : class
    {
        // comment }
        var s = $"{Calc(1)} }}";
        for (int i = 0; i < 3; i++) { Go(); }
        void Local() { Go(); }

        return x switch { Foo(var q) => (1, 2), _ => (3, 4) };
    }
    public static bool operator ==(Hero a, Hero b) => a.B == b.B;
    int Expr() =>
        Calc(2) + new List<int> { 1 }.Count;
    abstract void Nope(int a);
    enum E { X = (1), Y }
    struct S { void In() { } }
    ~Hero() { }
    [Rpc(X = new[] { 1 })] void Tagged() { }
#if DEBUG
    void M(int a) {
#else
    void M() {
#endif
        Go();
    }
    void After() { }
}
#endregion
'@
    $got = @(Get-ScriptFunctions ([string[]]((Get-ScriptCode ($cs -replace "`r") $true) -split "`n")) $true | ForEach-Object { "$($_.Line) $($_.Name) $($_.Lines)" }) -join '; '
    Assert-True ($got -eq '12 Hero.Hero 1; 14 Hero.Pair 6; 24 Hero.operator == 1; 25 Hero.Expr 2; 29 Hero.S.In 1; 30 Hero.~Hero 1; 31 Hero.Tagged 1; 33 Hero.M 2; 39 Hero.After 1') "C# methods and their code lines: $got"

    # --- planted decay is named, clean growth is not ------------------------------------------------------------------
    $game = New-Game 'decay'
    $none = Get-Report $game
    Assert-True (-not $none.Structure -and -not $none.Problem) 'without a baseline there is no comparison and no warning'
    Save-Baseline $game
    $same = Get-Report $game
    Assert-True ($same.Structure -and -not $same.Structure.worse -and -not $same.Text -and $same.Structure.functions.then -eq 1 -and $same.Structure.functions.ofThen -eq 4) 'an unchanged game is no worse than its baseline'
    Set-Text $game 'enemy.gd' "extends Node`nvar x := 0`nfunc _process(_delta: float) -> void:`n`tget_node(`"A`").show()`n`tget_node(`"B`").show()`nfunc huge() -> void:`n$(Get-Body 55)`n"
    Set-Text $game 'Boss.cs' "public partial class Boss : Node`n{`n    void Fight()`n    {`n$(Get-Body 51 '        X++;')`n    }`n}`n"
    $r = Get-Report $game
    $lookup = @($r.Structure.rules | Where-Object { $_.rule -eq 'per-frame-lookup' })[0]
    Assert-True ($lookup.worse -and $lookup.then -eq 1 -and $lookup.now -eq 3 -and @($lookup.files).Count -eq 1 -and $lookup.files[0].file -eq 'res://enemy.gd' -and ($lookup.files[0].lines -join ',') -eq '4,5') 'added findings are reported with rule, file and lines'
    Assert-True ($r.Structure.functions.worse -and (@($r.Structure.functions.added | ForEach-Object { "$($_.file):$($_.line) $($_.name) $($_.now)" }) -join '; ') -eq 'res://enemy.gd:6 huge 56; res://Boss.cs:3 Boss.Fight 52') "added oversized functions are reported in both languages: $($r.Text)"
    Assert-True ($r.Text -match 'per-frame-lookup 1 to 3' -and $r.Text -match 'functions over 50 code lines 1 to 3, 25% to') 'the warnings carry both'

    $game = New-Game 'growth'
    Save-Baseline $game
    Set-Text $game 'more.gd' ("extends Node`nvar x := 0`n" + ((1..30 | ForEach-Object { "func f$_() -> void:`n$(Get-Body 20)" }) -join "`n") + "`n")
    $r = Get-Report $game
    Assert-True ($r.Structure -and -not $r.Structure.worse -and -not $r.Text) 'clean growth reports nothing'
    Set-Text $game 'late.gd' "extends Node`nvar x := 0`nfunc _process(_delta: float) -> void:`n`tget_node(`"A`").show()`nfunc long() -> void:`n$(Get-Body 55)`n"
    $r = Get-Report $game
    Assert-True (-not $r.Structure.worse -and @($r.Structure.rules | Where-Object { $_.rule -eq 'per-frame-lookup' })[0].now -eq 2 -and $r.Structure.functions.now -eq 2) 'more findings and oversized functions in a game that grew faster are counted, not called worse'
    Set-Text $game 'player.gd' "extends Node`nvar x := 0`nfunc _process(_delta: float) -> void:`n`tget_node(`"A`").show()`nfunc big() -> void:`n$(Get-Body 85)`nfunc small() -> void:`n$(Get-Body 30)`nfunc tiny() -> void:`n`tpass`n"
    $r = Get-Report $game
    Assert-True ($r.Structure.worse -and $r.Text -match 'player\.gd:5 big \(61 to 86\)' -and $r.Text -notmatch 'long') "an oversized function that grew by half the limit is reported: $($r.Text)"

    # Overloads and classes that share a method name, functions split, replaced and moved.
    $method = { param([string]$Class, [int]$Count) "class $Class`n{`n    void Enter()`n    {`n$(Get-Body $Count '        X++;')`n    }`n}`n" }
    $small = (1..40 | ForEach-Object { "func f$_() -> void:`n`tpass" }) -join "`n"
    foreach ($case in @(
            @{ Name = 'a new class with the same method name is not the old one grown'; File = 'S.cs'; Then = (& $method 'A' 60); Now = (& $method 'A' 63) + (& $method 'B' 100); More = $small; Want = '^$' },
            @{ Name = 'splitting a giant function is no decay'; File = 'a.gd'; Then = "func giant() -> void:`n$(Get-Body 400)"; Now = "func giant() -> void:`n$(Get-Body 61)`nfunc part() -> void:`n$(Get-Body 60)"; More = ''; Want = '^$' },
            @{ Name = 'an oversized function renamed and much longer is decay'; File = 'a.gd'; Then = "func old() -> void:`n$(Get-Body 60)"; Now = "func fresh() -> void:`n$(Get-Body 300)"; More = ''; Want = 'a\.gd:1 fresh \(61 to 301\)' },
            @{ Name = 'and stays decay beside a new one and much new code'; File = 'a.gd'; Then = "func old() -> void:`n$(Get-Body 60)"; Now = "func fresh() -> void:`n$(Get-Body 300)`nfunc n() -> void:`n$(Get-Body 52)"; More = $small; Want = 'fresh \(61 to 301\)' },
            @{ Name = 'a class renamed while its methods grew a little is no decay'; File = 'S.cs'; Then = (& $method 'A' 60) + (& $method 'B' 60); Now = (& $method 'C' 69) + (& $method 'D' 69); More = ''; Want = '^$' },
            @{ Name = 'a moved function beside a new one is not named'; File = 'a.gd'; Then = "func old() -> void:`n$(Get-Body 60)"; Now = "func fresh() -> void:`n$(Get-Body 70)"; More = "func old() -> void:`n$(Get-Body 60)"; Want = '(?-s)^(?!.*b\.gd).*fresh' })) {
        $game = New-Game "functions-$([guid]::NewGuid().ToString('n').Substring(0, 6))"
        Set-Text $game 'b.gd' "extends Node`n"
        Set-Text $game $case.File $case.Then
        Save-Baseline $game
        Set-Text $game $case.File $case.Now
        Set-Text $game 'b.gd' "extends Node`n$($case.More)`n"
        $r = Get-Report $game
        Assert-True ($r.Structure -and $r.Text -match $case.Want) "$($case.Name): $($r.Text)"
    }

    # The autoload rule has one finding however many there are.
    $game = New-Game 'autoloads'
    $autoloads = { param([int]$Count) "config_version=5`n`n[autoload]`n`n" + ((1..$Count | ForEach-Object { "A$_=`"*res://a$_.gd`"" }) -join "`n") + "`n" }
    Set-Text $game 'project.godot' (& $autoloads 9)
    Save-Baseline $game
    Assert-True (-not (Get-Report $game).Structure.worse) 'the same autoloads are no decay'
    Set-Text $game 'project.godot' (& $autoloads 12)
    Assert-True ((Get-Report $game).Text -match 'too-many-autoloads 1 to 4, .*project\.godot \(\+3\)') 'more autoloads in a game already over the limit are decay'

    # --- moved and renamed files -----------------------------------------------------------------------------------
    $game = New-Game 'renamed'
    Save-Baseline $game
    Move-Item -LiteralPath (Join-Path $game 'player.gd') (Join-Path $game 'hero.gd')
    $r = Get-Report $game
    Assert-True ($r.Structure -and -not $r.Structure.worse) 'a renamed file reports no decay'
    Set-Text $game 'foe.gd' "extends Node`nfunc _process(_delta: float) -> void:`n`tget_node(`"A`").show()`n`tget_node(`"B`").show()`n"
    $r = Get-Report $game
    Assert-True ($r.Structure.worse -and $r.Text -match 'foe\.gd' -and $r.Text -notmatch 'hero\.gd') "decay beside a renamed file names only the file that added it: $($r.Text)"

    $game = New-Game 'case'
    Save-Baseline $game
    Move-Item -LiteralPath (Join-Path $game 'player.gd') (Join-Path $game 'moving.gd')
    Move-Item -LiteralPath (Join-Path $game 'moving.gd') (Join-Path $game 'Player.gd')
    Set-Text $game 'foe.gd' "extends Node`nfunc _process(_delta: float) -> void:`n`tget_node(`"A`").show()`n`tget_node(`"B`").show()`n"
    $r = Get-Report $game
    Assert-True ($r.Structure.worse -and $r.Text -match 'foe\.gd' -and $r.Text -cnotmatch 'Player\.gd') "a file renamed only in case is matched: $($r.Text)"
    $game = New-Game 'renamed-more'
    Save-Baseline $game
    Remove-Item -LiteralPath (Join-Path $game 'player.gd')
    Set-Text $game 'hero.gd' "extends Node`nfunc _process(_delta: float) -> void:`n`tget_node(`"A`").show()`n`tget_node(`"B`").show()`n"
    Assert-True ((Get-Report $game).Text -match 'hero\.gd:3,4 \(\+1\)') 'a renamed file with more findings is named for those it added'

    # --- what cannot be compared is left out, and said ---------------------------------------------------------------
    $game = New-Game 'rules'
    Set-Text $game 'architecture.json' '{ "rules": { "culture-parse": "off" }, "simulation": ["sim"] }'
    Save-Baseline $game
    Set-Text $game 'enemy.gd' "extends Node`nfunc _process(_delta: float) -> void:`n`tget_node(`"A`").show()`n`tget_node(`"B`").show()`n"
    Set-Text $game 'architecture.json' '{ "rules": { "per-frame-lookup": "off", "parent-path": "error" }, "simulation": ["sim", "."], "maxFunctionLines": 20 }'.Replace('"."', '"*"')
    $r = Get-Report $game '4.7.2'
    $left = @($r.Structure.leftOut | ForEach-Object rule | Sort-Object) -join ','
    Assert-True (-not $r.Structure.worse -and $left -eq 'culture-parse,enet-server-channels,nondeterministic-sim,oversized functions,per-frame-lookup') "rules switched off or on, with other settings or on another engine are left out and named: $left"
    Assert-True (@($r.Structure.rules | Where-Object { $_.rule -eq 'parent-path' }).Count -eq 1) 'a rule whose severity alone changed is still compared'
    Set-Text $game 'architecture.json' '{ "rules": { "culture-parse": "off" }, "simulation": ["sim"] }'
    $script:ArchitectureRevisions['per-frame-lookup'] = 2
    $r = Get-Report $game
    [void]$script:ArchitectureRevisions.Remove('per-frame-lookup')
    Assert-True (-not $r.Structure.worse -and (@($r.Structure.leftOut | ForEach-Object rule) -join ',') -eq 'per-frame-lookup') 'a rule with a new revision is left out'
    Assert-True ((Get-Report $game).Structure.worse) 'and is compared again at the same revision'

    # --- the command ------------------------------------------------------------------------------------------------
    $r = Invoke-Kit @('status', '-Project', $game)
    Assert-True ($r.Code -eq 0 -and $r.Doc.structure.worse -and @($r.Doc.warnings -match '^Code structure got worse since .*per-frame-lookup').Count -eq 1) 'status -Json has the comparison and the warning, and passes'
    $r = Invoke-Kit @('status', '-SaveStructure', '-Project', $game)
    Assert-True ($r.Code -eq 0 -and $r.Doc.structureSaved.findings -eq 3 -and $r.Doc.structureReplaced.worse) 'status -SaveStructure saves again and shows what it accepts'
    Assert-True (-not (Invoke-Kit @('status', '-Project', $game)).Doc.structure.worse) 'after it, status compares with the new baseline'
    $r = Invoke-Kit @('test', '-SaveStructure', '-Project', $game)
    Assert-True ($r.Code -eq 1 -and $r.Doc.error.code -eq 'invalid-arguments') '-SaveStructure is refused on test'
    $r = Invoke-Kit @('status', '-SaveStructure', '-Handoff', 'godot-verifier', '-Checked', 'x', '-Verdict', 'PASS', '-Project', $game)
    Assert-True ($r.Code -eq 1 -and $r.Doc.error.code -eq 'invalid-arguments') '-SaveStructure with -Handoff is refused'

    # --- a scan cut short, and files that cannot be read --------------------------------------------------------------
    Set-Text $game 'enemy2.gd' "extends Node`nfunc _process(_delta: float) -> void:`n`tget_node(`"A`").show()`n"
    $file = Get-StructurePath $game
    $good = Get-Content -LiteralPath $file -Raw
    # The clock runs out in the middle: at the second question whether it has.
    $asked = 0
    $real = ${function:Test-DeadlinePassed}
    Set-CommandDeadline 60
    ${function:Test-DeadlinePassed} = { $script:asked++; return $script:asked -gt 8 }
    try { $script:asked = 0; $r = Get-Report $game } finally { ${function:Test-DeadlinePassed} = $real }
    Assert-True (-not $r.Structure -and -not $r.Text -and -not $r.Problem -and (Test-PartialStep 'structure')) 'a scan cut short reports no decay, and "partial" names it'
    ${function:Test-DeadlinePassed} = { return $true }
    $script:CatchStops = $true
    try { Save-Baseline $game; $code = 'none' } catch { $code = $_.Exception.Data['HyperdotCode'] } finally { $script:CatchStops = $false; ${function:Test-DeadlinePassed} = $real; Set-CommandDeadline 0 }
    Assert-True ($code -eq 'command-timeout' -and (Get-Content -LiteralPath $file -Raw) -ceq $good) 'a scan cut short saves no baseline'
    foreach ($broken in 'x', '[]', '{ "format": 99 }', '{ "format": 1 }', $good.Replace('"codeLines": ', '"codeLines": "a", "was": ')) {
        Set-Content -LiteralPath $file -Value $broken
        $r = Get-Report $game
        Assert-True (-not $r.Structure -and $r.Problem -match 'is not compared: .*SaveStructure') "a damaged baseline is a problem: $($r.Problem)"
    }
    Set-Content -LiteralPath $file -Value $good
    Set-Text $game 'architecture.json' '{ "rules": 3 }'
    $r = Invoke-Kit @('status', '-Project', $game)
    Assert-True ($r.Code -eq 0 -and $null -eq $r.Doc.structure -and @($r.Doc.warnings -match '^The code structure could not be compared: architecture\.json').Count -eq 1) 'status passes on an architecture.json it cannot use, and says so'

    # --- a changed scan needs a revision -------------------------------------------------------------------------------
    # The code of the scan without its comments, the rules' texts, the settings and the runner.
    $code = foreach ($part in @(@{ File = 'Architecture'; Skip = 'Get-ArchitectureConfig', 'Invoke-ArchitectureRunner' }, @{ File = 'Structure'; Only = 'Get-ScriptFunctions', 'Remove-CsBranches' })) {
        $tokens = $null; $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root "ci/godot/lib/$($part.File).ps1"), [ref]$tokens, [ref]$errors)
        $skip = @($ast.EndBlock.Statements | Where-Object {
            $name = if ($_ -is [System.Management.Automation.Language.FunctionDefinitionAst]) { $_.Name } else { "$($_.Left)" }
            $part['Only'] ? $name -notin @($part.Only) + '$script:CsMethodHeader' + '$script:CsTypeHeader' + '$script:CsAttribute' : $name -in @($part.Skip) + '$script:ArchitectureRules' + '$script:ArchitectureRevisions' })
        foreach ($t in $tokens) {
            if ($t.Kind -in 'Comment', 'NewLine', 'LineContinuation', 'EndOfInput') { continue }
            if (@($skip | Where-Object { $t.Extent.StartOffset -ge $_.Extent.StartOffset -and $t.Extent.EndOffset -le $_.Extent.EndOffset }).Count) { continue }
            $t.Text
        }
    }
    $hash = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData([System.Text.Encoding]::UTF8.GetBytes($code -join ' '))).Substring(0, 16)
    $pin = Join-Path $PSScriptRoot 'structure-scan.txt'
    if ($UpdatePin) { Set-Content -LiteralPath $pin -Value $hash }
    Assert-True ("$(Get-Content -LiteralPath $pin -Raw)".Trim() -eq $hash) ('the architecture scan is the one the revisions were set for. If not: raise $script:ArchitectureRevisions (Architecture.ps1) for each rule that now finds more or less in the same code, ' +
        'and $script:StructureFormat (Structure.ps1) when code lines or functions are counted differently; then run tests/Test-Structure.ps1 -UpdatePin')
} finally { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue }

if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed" -ForegroundColor Red; exit 1 }
Write-Host 'status names planted decay with rule and file, and stays quiet on growth, renames and what it cannot compare'
exit 0
