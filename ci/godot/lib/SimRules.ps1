# architecture.json's "simulation" list, for a folder inside the Godot project: GDScript, and a foreach over a Dictionary, which the package cannot see.
function Add-SimulationFolder([string]$ProjectDir, [string]$Dir) {
    $relative = [System.IO.Path]::GetRelativePath([System.IO.Path]::GetFullPath($ProjectDir), $Dir) -replace '\\', '/'
    if ($relative -eq '..' -or $relative.StartsWith('../') -or [System.IO.Path]::IsPathRooted($relative)) { return }
    if ($relative -eq '.') { $relative = '*' }
    if ($relative -in (Get-ArchitectureConfig $ProjectDir).simulation) { Write-InitStep skipped "architecture.json already lists $relative as simulation"; return }
    $file = Join-Path $ProjectDir 'architecture.json'
    $text = if (Test-Path -LiteralPath $file) { [System.IO.File]::ReadAllText($file) } else { '{ }' }
    # Written anew, comments would be lost.
    if ($text -match '(?m)^\s*(//|/\*)|[,{\[]\s*//') { Write-InitStep skipped "architecture.json has comments: add ""$relative"" to its ""simulation"" list by hand"; return }
    $config = $text | ConvertFrom-Json -AsHashtable
    $config['simulation'] = @(@($config['simulation'] | Where-Object { $_ }) + $relative)
    [System.IO.File]::WriteAllText($file, (ConvertTo-Json -InputObject $config -Depth 16) + "`n")
    Write-InitStep $(if ($text -eq '{ }') { 'added' } else { 'updated' }) "architecture.json: $relative is simulation (nondeterministic-sim)"
}

# Checked before init does anything, so a misspelt folder changes nothing.
function Assert-SimulationFolders([string]$ProjectDir, [string[]]$Folders) {
    if (-not @($Folders | Where-Object { "$_".Trim() }).Count) { Stop-GodotCi 'init -Simulation needs a folder, such as sim' 'invalid-arguments' }
    foreach ($folder in $Folders) {
        if (-not (Test-Path -LiteralPath ([System.IO.Path]::Join($ProjectDir, $folder)) -PathType Container)) { Stop-GodotCi "init -Simulation: there is no folder $folder in $ProjectDir" 'invalid-arguments' }
    }
}

# init -Simulation: the C# files in these folders may use no call that differs between runs or machines (RS0030, an error at build).
# Everything else in the project stays as it was. Each folder is one below the project or, for a class library, beside it.
function Add-SimulationRules([string]$ProjectDir, [string[]]$Folders) {
    $template = Join-Path $PSScriptRoot '../templates/determinism/BannedSymbols.txt'
    foreach ($folder in $Folders) {
        $dir = [System.IO.Path]::GetFullPath([System.IO.Path]::Join($ProjectDir, $folder)).TrimEnd('/', '\')
        Add-SimulationFolder $ProjectDir $dir
        if (-not @(Find-ProjectFiles -Root $dir -Filter '*.cs' | Select-Object -First 1).Count) { Write-InitStep skipped "$folder holds no C#: the architecture rule nondeterministic-sim checks its GDScript"; continue }
        # The project that builds the folder: the nearest csproj at or above it.
        $csproj = $null
        for ($at = $dir; $at -and -not $csproj; $at = Split-Path $at) { $csproj = Get-ChildItem -LiteralPath $at -File -Filter '*.csproj' | Select-Object -First 1 }
        if (-not $csproj) { Write-InitStep skipped "$folder is in no C# project, so no build checks it"; continue }
        $home_ = $csproj.DirectoryName; $name = $csproj.Name
        $content = Get-Content -LiteralPath $csproj.FullName -Raw
        if ($content -match 'BannedApiAnalyzers') { Write-InitStep skipped "$name already references BannedApiAnalyzers" }
        elseif ($content -notmatch '</Project>\s*$') { Write-InitStep skipped "$name does not end with </Project>: add the BannedApiAnalyzers package by hand"; continue }
        else {
            $block = @'
  <!-- Hyperdot: calls that differ between runs or machines do not build in the simulation folders (their .editorconfig turns RS0030 on). -->
  <ItemGroup>
    <PackageReference Include="Microsoft.CodeAnalysis.BannedApiAnalyzers" Version="5.6.0" PrivateAssets="all" />
    <AdditionalFiles Include="BannedSymbols.txt" />
    <GlobalAnalyzerConfigFiles Include="hyperdot.globalconfig" />
  </ItemGroup>

'@
            $newline = if ($content.Contains("`r`n")) { "`r`n" } else { "`n" }
            $content = $content -replace '</Project>\s*$', { ($block -replace "`r?`n", { $newline }) + "</Project>$newline" }
            $bytes = [System.IO.File]::ReadAllBytes($csproj.FullName)
            $bom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
            [System.IO.File]::WriteAllText($csproj.FullName, $content, [System.Text.UTF8Encoding]::new($bom))
            Write-InitStep updated "$($name): BannedApiAnalyzers"
        }
        $list = Join-Path $home_ 'BannedSymbols.txt'
        if (Test-Path -LiteralPath $list) { Write-InitStep skipped "$name has a BannedSymbols.txt: the folder uses that list" }
        elseif ($content -notmatch 'BannedSymbols\.txt') { Write-InitStep skipped "$name has a list of its own: the folder uses that one" }
        else {
            # A library without Godot cannot resolve the Godot rows; they would do no harm, but they are noise.
            $rows = [System.IO.File]::ReadAllLines($template) | Where-Object { $content -match 'Godot\.NET\.Sdk' -or $_ -notmatch '^\w:Godot\.' }
            [System.IO.File]::WriteAllText($list, ($rows -join "`n") + "`n"); Write-InitStep added "$name BannedSymbols.txt ($(@($rows).Count) entries)"
        }
        # Off everywhere else, but only where init added the package: a project that had it uses the rule in its own way.
        $off = Join-Path $home_ 'hyperdot.globalconfig'
        if ($content -match 'hyperdot\.globalconfig' -and -not (Test-Path -LiteralPath $off)) { [System.IO.File]::WriteAllText($off, "is_global = true`ndotnet_diagnostic.RS0030.severity = none`n") }
        $rules = Join-Path $dir '.editorconfig'
        $text = if (Test-Path -LiteralPath $rules) { [System.IO.File]::ReadAllText($rules) } else { '' }
        if ($text -match 'RS0030') { Write-InitStep skipped "$folder/.editorconfig already sets RS0030" }
        else {
            $newline = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
            [System.IO.File]::WriteAllText($rules, "$(if ($text) { $text.TrimEnd() + $newline + $newline })[*.cs]$($newline)dotnet_diagnostic.RS0030.severity = error$newline"); Write-InitStep updated "$folder/.editorconfig: RS0030 is an error"
        }
    }
}
