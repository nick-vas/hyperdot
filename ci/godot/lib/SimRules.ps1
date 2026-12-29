# How the project that builds a folder gets the analyzer: its own reference or one from a Directory.Build or Directory.Packages file above it
# (Has), init's block (Kit), and whether package versions are kept centrally, where a Version in the csproj fails the build (Central).
function Get-SimulationPackage([string]$Csproj) {
    $read = { param($File) [System.IO.File]::ReadAllText($File) -replace '(?s)<!--.*?-->' }
    $own = & $read $Csproj
    $shared = ''
    foreach ($name in 'Directory.Build.props', 'Directory.Build.targets', 'Directory.Packages.props') {
        # MSBuild reads the nearest one only.
        for ($at = Split-Path $Csproj; $at; $at = Split-Path $at) { $file = Join-Path $at $name; if (Test-Path -LiteralPath $file) { $shared += & $read $file; break } }
    }
    $reference = '<(Global)?PackageReference\b[^>]*BannedApiAnalyzers'
    return [pscustomobject]@{ Has = "$own$shared" -match $reference; Kit = $own -match 'hyperdot\.globalconfig'; Central = "$own$shared" -match '(?i)<ManagePackageVersionsCentrally>\s*true' }
}

# Whether RS0030 is on in a folder: a project that brought the analyzer itself has it on everywhere, init's is on where an .editorconfig says so.
function Test-SimulationRules([string]$Csproj, [string]$Folder) {
    $package = Get-SimulationPackage $Csproj
    if (-not $package.Has -or -not $package.Kit) { return $package.Has }
    $top = Split-Path $Csproj
    for ($at = $Folder.TrimEnd('/', '\'); $at -and $at.Length -ge $top.Length; $at = Split-Path $at) {
        $file = Join-Path $at '.editorconfig'
        if ((Test-Path -LiteralPath $file) -and [System.IO.File]::ReadAllText($file) -match 'RS0030') { return $true }
    }
    return $false
}

# Whether a C# file declares a type that implements IDeterministic (a constraint, "where T : IDeterministic<...>", does not).
function Test-DeterministicType([string]$Text) {
    if (-not $Text.Contains('IDeterministic<')) { return $false }
    $code = Get-ScriptCode $Text $true
    foreach ($m in [regex]::Matches($code, '\bIDeterministic<')) {
        $from = $code.LastIndexOfAny([char[]]'{};', $m.Index) + 1
        $head = $code.Substring($from, $m.Index - $from)
        if ($head -match '\b(class|struct|record)\b' -and $head -notmatch '\bwhere\b') { return $true }
    }
    return $false
}

# architecture.json's "simulation" list, for a folder inside the Godot project: GDScript, and a foreach over a Dictionary, which the package cannot see.
function Add-SimulationFolder([string]$ProjectDir, [string]$Dir) {
    $relative = [System.IO.Path]::GetRelativePath([System.IO.Path]::GetFullPath($ProjectDir), $Dir) -replace '\\', '/'
    if ($relative -eq '..' -or $relative.StartsWith('../') -or [System.IO.Path]::IsPathRooted($relative)) { return }
    if ($relative -eq '.') { $relative = '*' }
    if ($relative -in (Get-ArchitectureConfig $ProjectDir).simulation) { Write-InitStep skipped "architecture.json already lists $relative as simulation"; return }
    $file = Join-Path $ProjectDir 'architecture.json'
    $text = if (Test-Path -LiteralPath $file) { [System.IO.File]::ReadAllText($file) } else { '{ }' }
    # Written anew, comments would be lost.
    if (($text -replace '"(?:\\.|[^"\\])*"') -match '//|/\*') { Write-InitStep skipped "architecture.json has comments: add ""$relative"" to its ""simulation"" list by hand"; return }
    $config = $text | ConvertFrom-Json -AsHashtable
    $config['simulation'] = @(@($config['simulation'] | Where-Object { $_ }) + $relative)
    [System.IO.File]::WriteAllText($file, (ConvertTo-Json -InputObject $config -Depth 16) + "`n")
    Write-InitStep $(if ($text -eq '{ }') { 'added' } else { 'updated' }) "architecture.json: $relative is simulation (nondeterministic-sim)"
}

# A folder as the user wrote it: in full, or relative to the project.
function Resolve-SimulationFolder([string]$ProjectDir, [string]$Folder) {
    $path = if ([System.IO.Path]::IsPathFullyQualified($Folder)) { $Folder } else { [System.IO.Path]::Join($ProjectDir, $Folder) }
    return [System.IO.Path]::GetFullPath($path).TrimEnd('/', '\')
}

# Checked before init does anything, so a misspelt folder changes nothing.
function Assert-SimulationFolders([string]$ProjectDir, [string[]]$Folders) {
    if (-not @($Folders | Where-Object { "$_".Trim() }).Count) { Stop-GodotCi 'init -Simulation needs a folder, such as sim' 'invalid-arguments' }
    [void](Get-ArchitectureConfig $ProjectDir)   # stops on one it cannot read
    foreach ($folder in $Folders) {
        if (-not (Test-Path -LiteralPath (Resolve-SimulationFolder $ProjectDir $folder) -PathType Container)) { Stop-GodotCi "init -Simulation: there is no folder $folder in $ProjectDir" 'invalid-arguments' }
    }
}

# init -Simulation: the C# files in these folders may use no call that differs between runs or machines (RS0030, an error at build).
# Everything else in the project stays as it was. Each folder is one below the project or, for a class library, beside it.
function Add-SimulationRules([string]$ProjectDir, [string[]]$Folders) {
    $template = Join-Path $PSScriptRoot '../templates/determinism/BannedSymbols.txt'
    foreach ($folder in $Folders) {
        $dir = Resolve-SimulationFolder $ProjectDir $folder
        Add-SimulationFolder $ProjectDir $dir
        if (-not @(Find-ProjectFiles -Root $dir -Filter '*.cs' | Select-Object -First 1).Count) { Write-InitStep skipped "$folder holds no C#: the architecture rule nondeterministic-sim checks its GDScript"; continue }
        # The project that builds the folder: the nearest csproj at or above it.
        $csproj = $null
        for ($at = $dir; $at -and -not $csproj; $at = Split-Path $at) { $csproj = Get-ChildItem -LiteralPath $at -File -Filter '*.csproj' | Select-Object -First 1 }
        if (-not $csproj) { Write-InitStep skipped "$folder has no C# project in it or above it, so no build checks it: name a folder inside one"; continue }
        $home_ = $csproj.DirectoryName; $name = $csproj.Name
        $content = Get-Content -LiteralPath $csproj.FullName -Raw
        $package = Get-SimulationPackage $csproj.FullName
        if ($package.Has -and -not $package.Kit) { Write-InitStep skipped "$name already uses BannedApiAnalyzers with a list of its own, and only that list applies in $($folder): add the rows of ci/godot/templates/determinism/BannedSymbols.txt you want to it"; $own = $true }
        elseif ($package.Kit) { Write-InitStep skipped "$name already references BannedApiAnalyzers"; $own = $false }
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
            $own = $false
            if ($package.Central) { $block = $block -replace ' Version=', ' VersionOverride=' }
            $newline = if ($content.Contains("`r`n")) { "`r`n" } else { "`n" }
            $content = $content -replace '</Project>\s*$', { ($block -replace "`r?`n", { $newline }) + "</Project>$newline" }
            $bytes = [System.IO.File]::ReadAllBytes($csproj.FullName)
            $bom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
            [System.IO.File]::WriteAllText($csproj.FullName, $content, [System.Text.UTF8Encoding]::new($bom))
            Write-InitStep updated "$($name): BannedApiAnalyzers"
        }
        $list = Join-Path $home_ 'BannedSymbols.txt'
        if (-not $own -and (Test-Path -LiteralPath $list)) {
            if (-not [System.IO.File]::ReadAllText($list).Contains('M:System.Math.Sin(')) { Write-InitStep skipped "$name has a BannedSymbols.txt of its own, and only that list applies in $($folder): add the rows of ci/godot/templates/determinism/BannedSymbols.txt you want to it" }
            else { Write-InitStep skipped "$name already has BannedSymbols.txt" }
        }
        elseif (-not $own) {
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
