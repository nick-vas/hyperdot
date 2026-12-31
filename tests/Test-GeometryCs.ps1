#!/usr/bin/env pwsh
# Self-test of the geometry template's C# twin (ci/godot/templates/geometry/Impostor.cs, #410) on
# tests/geometry-fixture-cs, through gdUnit4 (4 cases): the model's box, no texture baked headless, the quad's size,
# place, billboard, alpha cut, shading and shadow, and the swap by distance with its margin. tests/Test-Geometry.ps1
# runs the GDScript twin, and bakes and draws it under a display.
# Needs Godot mono (the kit installs it) and .NET.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$kit = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}

$game = Join-Path ([IO.Path]::GetTempPath()) "geometry-cs-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
try {
    Copy-Item -Recurse -LiteralPath (Join-Path $PSScriptRoot 'geometry-fixture-cs') -Destination $game
    Copy-Item -LiteralPath (Join-Path $root 'ci/godot/templates/geometry/Impostor.cs') (Join-Path $game 'test/Impostor.cs')
    $results = Join-Path $game 'r'
    $stderr = Join-Path $game 'kit.stderr'
    $raw = @(pwsh -NoProfile -NonInteractive -File $kit test -Json -Quiet -Project $game -Runners gdunit4 -Results $results 2>$stderr) -join "`n"
    # A kit that failed before its tests may print an error document, or nothing: the summary below says which.
    $json = try { $raw | ConvertFrom-Json } catch { $null }
    $run = @(if ($json -and $json.PSObject.Properties['runnerResults']) { $json.runnerResults | Where-Object runner -eq 'gdunit4' })
    $summary = if ($run.Count) {
        "$($run[0].passed) of $($run[0].total) passed$(if (@($run[0].failures).Count) { ': ' + (@($run[0].failures | ForEach-Object { "$($_.name) $($_.message)" }) -join '; ') })"
    } else { "no runner result: $(if ($json -and $json.PSObject.Properties['error']) { "$($json.error.code) $($json.error.message)" })`n$(@(Get-Content -LiteralPath $stderr -Tail 15) -join "`n")" }
    Assert-True ($null -ne $json -and [bool]$json.ok -and $run.Count -eq 1 -and $run[0].total -eq 4 -and $run[0].passed -eq 4) "C#: Impostor's box, headless bake, quad and swap ($summary)"
    # On the same project, a real run of a test that passes while Godot prints errors (#716): red, each error with its place.
    Set-Content -LiteralPath (Join-Path $game 'test/QuietErrors.cs') -Value @'
using GdUnit4;
using Godot;

[TestSuite]
public class QuietErrors
{
    [TestCase, RequireGodotRuntime]
    public void PassesWhileGodotPrintsErrors()
    {
        var node = new Node();
        node.Renamed += () => { string text = null!; _ = text.Length; };
        ((SceneTree)Engine.GetMainLoop()).Root.AddChild(node);
        GD.PushError("planted engine error");
        _ = node.GetNode("Misspelt");
        node.Name = "Other";
        node.Free();
        Assertions.AssertInt(1).IsEqual(1);
    }
}
'@
    $raw = @(pwsh -NoProfile -NonInteractive -File $kit test -Json -Quiet -Project $game -Runners gdunit4 -Results $results 2>$stderr) -join "`n"
    $run = @(($raw | ConvertFrom-Json).runnerResults)[0]
    $said = @($run.failures | Where-Object name -eq 'gdUnit4 (engine errors)' | ForEach-Object details) -join ''
    Assert-True (-not $run.ok -and $run.passed -eq 5 -and $run.failed -eq 1) "C#: 5 of 5 tests pass, and the errors Godot printed fail the run ($($run.passed) passed, $($run.failed) failed)"
    foreach ($place in 'planted engine error at res://test/QuietErrors.cs:13', 'Misspelt.* at res://test/QuietErrors.cs:14', 'NullReferenceException.* at res://test/QuietErrors.cs:11') { Assert-True ($said -match $place) "C#: the failure says '$place': $said" }
} finally {
    if (Test-Path -LiteralPath $game) { Remove-Item -LiteralPath $game -Recurse -Force }
}
if ($failures.Count) { Write-Host "$($failures.Count) check(s) failed"; exit 1 }
Write-Host 'geometry C#: Impostor works as the GDScript twin does; an engine error during passing tests fails the run'
exit 0
