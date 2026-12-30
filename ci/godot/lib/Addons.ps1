# Add-ons and GDExtensions: which native library each export gets, as Godot picks it, and add-on mistakes that only show
# in an exported game. Godot 4.7.2 measured (docs/addons.md): a key in [libraries] fits a build when every one of its
# dot-separated tags is a feature of that build, and the fitting key with the most tags wins. A build that no key fits
# exports with only a warning ("No ... library found for GDExtension") and exit code 0, and the game then runs without
# the extension.

# The features of an export, as Godot 4.7.2 printed them for each platform (export with an extension no key fits:
# "Possible feature flags for your platform"), one set per build: debug and release, and per architecture where the
# export loops over them (Android, and macOS universal). custom_features are added to each.
function Get-ExportFeatureSets($Preset) {
    $options = $Preset.Options
    $option = { param([string]$Name, [string]$Default) if ($options -and $options.ContainsKey($Name) -and "$($options[$Name])") { "$($options[$Name])" } else { $Default } }
    $base = @(); $archs = @()
    switch -Regex ($Preset.Platform) {
        '^Windows Desktop$' { $base = 'pc', 'windows', 's3tc', 'bptc'; $archs = @(& $option 'binary_format/architecture' 'x86_64') }
        '^Linux' { $base = 'pc', 'linux', 'linuxbsd', 's3tc', 'bptc'; $archs = @(& $option 'binary_format/architecture' 'x86_64') }
        '^macOS$' {
            $arch = & $option 'binary_format/architecture' 'universal'
            $base = @('pc', 'macos', 's3tc', 'bptc') + @(if ($arch -eq 'universal') { 'universal' })
            $archs = if ($arch -eq 'universal') { @('x86_64', 'arm64') } else { @($arch) }
        }
        '^Web$' {
            $threads = (& $option 'variant/thread_support' 'false') -eq 'true'
            $base = @('web', 's3tc', 'bptc', $(if ($threads) { 'threads' } else { 'nothreads' })) +
                @(if ((& $option 'variant/extensions_support' 'false') -ne 'true') { 'web_noextensions' })
            $archs = @('wasm32')
        }
        '^Android$' {
            $base = 'mobile', 'android', 'etc2', 'astc'
            $abis = [ordered]@{ 'architectures/armeabi-v7a' = @('arm32', 'false'); 'architectures/arm64-v8a' = @('arm64', 'true'); 'architectures/x86' = @('x86_32', 'false'); 'architectures/x86_64' = @('x86_64', 'false') }
            $archs = @(foreach ($key in $abis.Keys) { if ((& $option $key $abis[$key][1]) -eq 'true') { $abis[$key][0] } })
        }
        '^iOS$' { $base = 'mobile', 'apple_embedded', 'ios', 'etc2', 'astc'; $archs = @('arm64') }
        default { return }
    }
    $custom = @("$($Preset.CustomFeatures)" -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    foreach ($mode in 'release', 'debug') {
        foreach ($arch in $archs) {
            [pscustomobject]@{ Mode = $mode; Arch = $arch
                Features = [System.Collections.Generic.HashSet[string]]::new([string[]](@($base) + @($arch, 'template', $mode, "template_$mode", 'single') + $custom)) }
        }
    }
}

# A .gdextension (ConfigFile syntax): [configuration] values, [libraries] key -> path, [dependencies] key -> paths. A
# value may span lines ({ "a.so": "", ... }), and paths may be res:// or relative to the .gdextension's folder.
function Read-GdextensionFile([string]$Path) {
    $result = @{ Configuration = @{}; Libraries = [ordered]@{}; Dependencies = [ordered]@{} }
    $section = ''; $key = $null; $value = ''
    $finish = {
        if ($null -eq $key) { return }
        $paths = @([regex]::Matches($value, '"(?<p>[^"]*)"\s*:') | ForEach-Object { $_.Groups['p'].Value })
        switch ($section) {
            'configuration' { $result.Configuration[$key] = $value.Trim().Trim('"') }
            'libraries' { $result.Libraries[$key] = $value.Trim().Trim('"') }
            'dependencies' { $result.Dependencies[$key] = $paths }
        }
    }
    foreach ($line in Get-Content -LiteralPath $Path) {
        if ($null -ne $key -and $value.Split('{').Count -gt $value.Split('}').Count) { $value += "`n$line"; continue }
        . $finish; $key = $null
        if ($line -match '^\s*\[(?<s>\w+)\]') { $section = $Matches.s; continue }
        if ($line -match '^\s*(?<k>[\w.]+)\s*=\s*(?<v>.*)$') { $key = $Matches.k; $value = $Matches.v }
    }
    . $finish
    return $result
}

# Godot's choice: the key whose tags are all features, with the most tags (the first such key on a tie). $null if none.
function Select-GdextensionKey([System.Collections.IEnumerable]$Keys, [System.Collections.Generic.HashSet[string]]$Features) {
    $best = $null; $bestCount = 0
    foreach ($key in $Keys) {
        $tags = @("$key" -split '\.')
        if (@($tags | Where-Object { -not $Features.Contains($_) }).Count -gt 0) { continue }
        if ($tags.Count -gt $bestCount) { $best = "$key"; $bestCount = $tags.Count }
    }
    return $best
}

function Resolve-GdextensionPath([string]$ProjectDir, [string]$ExtensionFile, [string]$Path) {
    if ($Path -match '^res://') { return Join-Path $ProjectDir ($Path -replace '^res://', '') }
    return Join-Path (Split-Path $ExtensionFile) $Path
}

# The .gdextension files Godot loads: none under .godot, and none in a folder with a .gdignore file or below one, which Godot never
# scans (a copy of this kit inside the game carries the steam fixture's godotsteam.gdextension, which no game loads).
function Get-ProjectGdextensionFiles([string]$ProjectDir) {
    $root = [System.IO.Path]::GetFullPath($ProjectDir).TrimEnd('/', '\')
    $ignored = @{}
    foreach ($file in @(Get-ChildItem -LiteralPath $ProjectDir -Recurse -File -Filter '*.gdextension' -ErrorAction SilentlyContinue)) {
        if ($file.FullName -match '[\\/]\.godot[\\/]') { continue }
        $skip = $false
        $dir = $file.DirectoryName
        while ($dir -and $dir.Length -gt $root.Length) {
            if (-not $ignored.ContainsKey($dir)) { $ignored[$dir] = [System.IO.File]::Exists((Join-Path $dir '.gdignore')) }
            if ($ignored[$dir]) { $skip = $true; break }
            $dir = Split-Path -Parent $dir
        }
        if (-not $skip) { $file }
    }
}

# Every .gdextension in the project against every export preset (a preset that excludes the extension's folder is
# skipped; a platform the add-on is known to need no library on is INFO), and against the Godot the project uses (compatibility_minimum and _maximum). $Presets: export preset details,
# or platform names for a preset with default options. Returns { Status, Message, Fix } objects.
function Get-GdextensionProblems([string]$ProjectDir, $Presets, [string]$GodotVersion = '') {
    $presetList = @(foreach ($p in @($Presets)) {
        if ($p -is [string]) { [pscustomobject]@{ Name = $p; Platform = $p; CustomFeatures = ''; ExcludeFilter = ''; Options = @{} } } else { $p }
    })
    $problems = [System.Collections.Generic.List[object]]::new()
    $add = { param([string]$Status, [string]$Message, [string]$Fix) $problems.Add([pscustomobject]@{ Status = $Status; Message = $Message; Fix = $Fix }) }
    $engine = [regex]::Match($GodotVersion, '^\d+\.\d+(\.\d+)?')
    $files = @(Get-ProjectGdextensionFiles $ProjectDir)
    foreach ($file in $files) {
        $res = ConvertTo-ResPath $ProjectDir $file.FullName
        $relative = $res -replace '^res://', ''
        $folder = (Split-Path $relative) -replace '\\', '/'
        $ext = Read-GdextensionFile $file.FullName
        $min = if ($ext.Configuration.ContainsKey('compatibility_minimum')) { $ext.Configuration['compatibility_minimum'] } else { '' }
        if (-not $min) {
            & $add FAIL "$res has no compatibility_minimum, so Godot refuses to load it" 'Add compatibility_minimum = "4.x" under [configuration] (the add-on''s own file has it)'
        } elseif ($engine.Success -and [version](ConvertTo-FullVersion $min) -gt [version](ConvertTo-FullVersion $engine.Value)) {
            & $add FAIL "$res needs Godot $min or later (compatibility_minimum), and the project uses $GodotVersion, so it does not load" 'Update Godot, or use a release of the add-on built for this version'
        }
        $max = if ($ext.Configuration.ContainsKey('compatibility_maximum')) { $ext.Configuration['compatibility_maximum'] } else { '' }
        if ($max -and $engine.Success -and [version](ConvertTo-FullVersion $engine.Value) -gt [version](ConvertTo-FullVersion $max -Upper)) {
            & $add FAIL "$res supports Godot up to $max (compatibility_maximum), and the project uses $GodotVersion, so it does not load" 'Update the add-on to a release for this Godot'
        }
        $keys = @($ext.Libraries.Keys)
        $noLibraryNeeded = Get-NoLibraryPlatforms $file.Name $ext.Configuration
        $exclude = if ($noLibraryNeeded.Count) { " (excluding $folder breaks the add-on)" } else { "; or exclude $folder/* from that preset" }
        $editorOnly = $keys.Count -gt 0 -and @($keys | Where-Object { "$_" -notmatch '(^|\.)editor(\.|$)' }).Count -eq 0
        foreach ($preset in $presetList) {
            if ((Test-ExportFilterMatch $relative $preset.ExcludeFilter) -or (Test-ExportFilterMatch "$folder/x" $preset.ExcludeFilter)) {
                if ($noLibraryNeeded.ContainsKey($preset.Platform)) {
                    & $add WARN "Export preset '$($preset.Name)' excludes $folder, which runs there without a library ($($noLibraryNeeded[$preset.Platform])), so the game ships without it" "Take $folder out of the preset's exclude filter if the game uses the add-on"
                }
                continue
            }
            if ($editorOnly) {
                & $add WARN "$res is an editor-only extension (every library key says editor), and export preset '$($preset.Name)' includes it" "Add $folder/* to the preset's exclude filter"
                continue
            }
            $sets = @(Get-ExportFeatureSets $preset)
            foreach ($set in $sets) {
                $build = "export preset '$($preset.Name)' ($($set.Mode))"
                $where = "export preset '$($preset.Name)' ($($set.Mode)$(if (@($sets | Where-Object Mode -eq $set.Mode).Count -gt 1) { ", $($set.Arch)" }))"
                $key = Select-GdextensionKey $keys $set.Features
                if (-not $key -and $noLibraryNeeded.ContainsKey($preset.Platform)) {
                    & $add INFO "$res has no library for export preset '$($preset.Name)', and needs none there: $($noLibraryNeeded[$preset.Platform])" "Keep $folder in the preset: excluding it breaks the add-on"
                    continue
                }
                if (-not $key) {
                    $status = if ($set.Mode -eq 'release') { 'FAIL' } else { 'WARN' }
                    $platformTag = @('windows', 'linux', 'macos', 'web', 'android', 'ios' | Where-Object { $set.Features.Contains($_) })[0]
                    & $add $status "$res has no library for $where, so that build exports without it and the extension does not load" `
                        "Add a [libraries] key whose tags are all among: $(@($set.Features) -join ', ') (e.g. $platformTag.$($set.Mode).$($set.Arch)), copying the file from the add-on's release$exclude"
                    continue
                }
                $target = $ext.Libraries[$key]
                if (-not (Test-Path -LiteralPath (Resolve-GdextensionPath $ProjectDir $file.FullName $target))) {
                    & $add FAIL "$res gives $build $key = $target, which does not exist" 'Copy that file from the add-on''s release, or correct the path in the .gdextension'
                }
                foreach ($depKey in @($ext.Dependencies.Keys)) {
                    if (@("$depKey" -split '\.' | Where-Object { -not $set.Features.Contains($_) }).Count -gt 0) { continue }
                    foreach ($dep in @($ext.Dependencies[$depKey])) {
                        if (-not (Test-Path -LiteralPath (Resolve-GdextensionPath $ProjectDir $file.FullName $dep))) {
                            & $add FAIL "$res [dependencies] $depKey names $dep for $build, which does not exist" 'Copy that file from the add-on''s release, or correct the path in the .gdextension'
                        }
                    }
                }
            }
        }
    }
    # One line per message: architectures and builds often fail the same way.
    return @($problems | Group-Object Message | ForEach-Object { $_.Group[0] })
}

# Every .gdextension against the machine the kit runs on, as the editor and `test` use it (tags: this OS, editor, debug, this
# architecture): a key must pick a library and the file must exist, or Godot prints "GDExtension dynamic library not found"
# and the run fails. Returns { Status, Message, Fix } objects; the export presets are checked by Get-GdextensionProblems.
function Get-GdextensionHostProblems([string]$ProjectDir) {
    $problems = [System.Collections.Generic.List[object]]::new()
    $os = if ($IsWindows) { 'windows' } elseif ($IsMacOS) { 'macos' } else { 'linux' }
    $arch = switch ([System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString().ToLowerInvariant()) {
        'x64' { 'x86_64' } 'arm64' { 'arm64' } 'x86' { 'x86_32' } 'arm' { 'arm32' } default { 'x86_64' } }
    $tags = @('pc', $os, 'editor', 'debug', 'single', $arch) + @(switch ($os) { 'linux' { 'linuxbsd' } 'macos' { 'universal' } })
    $features = [System.Collections.Generic.HashSet[string]]::new([string[]]$tags)
    $files = @(Get-ProjectGdextensionFiles $ProjectDir)
    foreach ($file in $files) {
        $res = ConvertTo-ResPath $ProjectDir $file.FullName
        $ext = Read-GdextensionFile $file.FullName
        $keys = @($ext.Libraries.Keys)
        if ($keys.Count -eq 0) { continue }
        $key = Select-GdextensionKey $keys $features
        if (-not $key) {
            $problems.Add([pscustomobject]@{ Status = 'WARN'; Message = "$res has no library for this machine ($os, $arch), so Godot cannot load it here and the editor and tests print errors"
                Fix = "Use an add-on release that ships $os.$arch libraries, or remove the extension on this platform" })
        } elseif (-not (Test-Path -LiteralPath (Resolve-GdextensionPath $ProjectDir $file.FullName $ext.Libraries[$key]))) {
            $problems.Add([pscustomobject]@{ Status = 'FAIL'; Message = "$res gives this machine ($os, $arch) $key = $($ext.Libraries[$key]), which does not exist, so Godot cannot load the extension and the editor and tests print errors"
                Fix = "Build or download the add-on's native library into that path (its release page or README says how), or remove the extension" })
        }
    }
    return @($problems)
}

# Copies of the kit below a folder (a submodule at tools/hyperdot, a copy of the repository): the folders that hold
# ci/godot/hyperdot.ps1, or a copy of ci/godot alone (hyperdot.ps1 next to lib/Common.ps1), not the folder itself. Godot skips the kit for its .gdignore files, but MSBuild reads no .gdignore:
# Godot.NET.Sdk compiles every **/*.cs under the csproj's folder, so the kit's examples, fixtures and tools land in the game's
# assembly (1,142 files and 21,064 errors with Godot.NET.Sdk 4.8.0 and .NET 10). Folders whose name starts with a dot are
# skipped, as MSBuild skips them (DefaultItemExcludesInProjectFolder), and node_modules for its size; a kit's own subfolders too.
function Find-KitFolders([string]$Root) {
    $options = [System.IO.EnumerationOptions]::new()
    $options.AttributesToSkip = [System.IO.FileAttributes]::None      # MSBuild compiles folders Windows marks hidden too
    $queue = [System.Collections.Generic.Queue[System.IO.DirectoryInfo]]::new()
    $queue.Enqueue([System.IO.DirectoryInfo]::new([System.IO.Path]::GetFullPath($Root)))
    while ($queue.Count -gt 0) {
        if (Test-DeadlinePassed) { Add-PartialStep 'kit folders' "reading folder $($queue.Peek().FullName)"; break }
        foreach ($sub in $queue.Dequeue().EnumerateDirectories('*', $options)) {
            if ($sub.Name.StartsWith('.') -or $sub.Name -eq 'node_modules') { continue }
            if ([System.IO.File]::Exists((Join-Path $sub.FullName 'ci/godot/hyperdot.ps1')) -or
                ([System.IO.File]::Exists((Join-Path $sub.FullName 'hyperdot.ps1')) -and [System.IO.File]::Exists((Join-Path $sub.FullName 'lib/Common.ps1')))) { $sub.FullName; continue }
            $queue.Enqueue($sub)
        }
    }
}

# A folder path as an MSBuild item spec: its special characters escaped as %XX (MSBuild would split at ; and expand $ and @).
function ConvertTo-MSBuildItemPath([string]$Path) {
    return ($Path -replace '%', '%25' -replace ';', '%3B' -replace '\$', '%24' -replace '@', '%40' -replace "'", '%27')
}

# The folders a csproj removes from Compile as a whole (folder/**, folder/**/*, folder/**/*.cs, and [base/]**/name/** for a folder of
# that name at any depth below base, the project's folder without one), as { Folder (a full path, or the name for any depth), Base
# (the full path any depth starts from), AnyDepth }, from the csproj and
# the Directory.Build.targets MSBuild imports for it (the nearest at or above its folder). Not Directory.Build.props: MSBuild imports
# it before the SDK adds **/*.cs, so a Remove there removes nothing (checked with Godot.NET.Sdk 4.8.0). Only unconditional removes
# count: one under a Condition (init's test exclusion, which applies to release exports only) leaves the files in other builds.
# MSBuild's %XX escapes (init writes %27 for ') are decoded.
function Get-CompileRemovedFolders([string]$Csproj) {
    $projectDir = Split-Path -Parent ([System.IO.Path]::GetFullPath($Csproj))
    $files = [System.Collections.Generic.List[string]]::new()
    $files.Add([System.IO.Path]::GetFullPath($Csproj))
    foreach ($name in @('Directory.Build.targets')) {
        $dir = $projectDir
        while ($dir) {
            $candidate = Join-Path $dir $name
            if (Test-Path -LiteralPath $candidate -PathType Leaf) { $files.Add($candidate); break }
            $dir = Split-Path -Parent $dir
        }
    }
    foreach ($file in $files) {
        try { $xml = [xml](Get-Content -LiteralPath $file -Raw) } catch { continue }
        if (-not $xml.DocumentElement) { continue }
        $fileDir = Split-Path -Parent $file
        foreach ($group in $xml.DocumentElement.ChildNodes) {
            if ($group -isnot [System.Xml.XmlElement] -or $group.LocalName -ne 'ItemGroup' -or $group.GetAttribute('Condition')) { continue }
            foreach ($item in $group.ChildNodes) {
                if ($item -isnot [System.Xml.XmlElement] -or $item.LocalName -ne 'Compile' -or $item.GetAttribute('Condition')) { continue }
                foreach ($pattern in ($item.GetAttribute('Remove') -split ';')) {
                    $pattern = [regex]::Replace($pattern, '%([0-9A-Fa-f]{2})', { param($m) [string][char][System.Convert]::ToInt32($m.Groups[1].Value, 16) })
                    $pattern = $pattern.Trim().Replace('\', '/').Replace('$(MSBuildProjectDirectory)', $projectDir).Replace('$(MSBuildThisFileDirectory)', "$fileDir/")
                    if (-not $pattern -or $pattern.Contains('$(')) { continue }
                    # [base/]**/name/**: a folder of that name anywhere below base (a $(...) prefix makes base a full path).
                    $anyDepth = [regex]::Match($pattern, '^(?:(?<base>[^*?]*?)/)?\*\*/(?<f>[^*?]+?)/\*\*(/\*(\.cs)?)?$')
                    if ($anyDepth.Success) {
                        $base = $anyDepth.Groups['base'].Value
                        $base = if (-not $base) { $projectDir } elseif ([System.IO.Path]::IsPathRooted($base)) { $base } else { Join-Path $projectDir $base }
                        [pscustomobject]@{ Folder = $anyDepth.Groups['f'].Value.Trim('/'); Base = [System.IO.Path]::GetFullPath($base).TrimEnd('/', '\'); AnyDepth = $true }
                        continue
                    }
                    $whole = [regex]::Match($pattern, '^(?<f>.*?)/?\*\*(/\*(\.cs)?)?$')
                    if (-not $whole.Success -or $whole.Groups['f'].Value -match '[*?]') { continue }
                    $folder = $whole.Groups['f'].Value
                    if (-not [System.IO.Path]::IsPathRooted($folder)) { $folder = Join-Path $projectDir $folder }
                    [pscustomobject]@{ Folder = [System.IO.Path]::GetFullPath($folder).TrimEnd('/', '\'); Base = ''; AnyDepth = $false }
                }
            }
        }
    }
}

# The csproj files of a C# game: those in the project folder and, with a .sln elsewhere, those under the solution's folder (tests,
# libraries), as full paths. The kit's own csproj files are not among them: Find-ProjectFiles skips its folder (.gdignore).
function Get-GameCsprojFiles($Info) {
    $all = [System.Collections.Generic.List[string]]::new()
    foreach ($file in @(Get-ChildItem -LiteralPath $Info.ProjectDir -File -Filter '*.csproj')) { $all.Add($file.FullName) }
    if ($Info.Solution -and $Info.Solution -notlike '*.csproj') {
        foreach ($file in @(Find-ProjectFiles -Root (Split-Path -Parent $Info.Solution) -Filter '*.csproj')) {
            if (-not $all.Contains($file.FullName)) { $all.Add($file.FullName) }
        }
    }
    return @($all)
}

# Whether a csproj builds without the default **/*.cs glob, so only the files it names compile: EnableDefaultCompileItems or
# EnableDefaultItems false outside any Condition (the SDK globs only when both are true), in the nearest Directory.Build.props, the
# csproj or the nearest Directory.Build.targets, the later one winning: MSBuild evaluates every property, from every import, before
# any item, so unlike a Compile Remove a property counts in either file.
function Test-CompileGlobOff([string]$Csproj) {
    $files = [System.Collections.Generic.List[string]]::new()
    foreach ($name in 'Directory.Build.props', '', 'Directory.Build.targets') {
        if (-not $name) { $files.Add([System.IO.Path]::GetFullPath($Csproj)); continue }
        $dir = Split-Path -Parent ([System.IO.Path]::GetFullPath($Csproj))
        while ($dir) {
            $candidate = Join-Path $dir $name
            if (Test-Path -LiteralPath $candidate -PathType Leaf) { $files.Add($candidate); break }
            $dir = Split-Path -Parent $dir
        }
    }
    $values = @{ EnableDefaultCompileItems = ''; EnableDefaultItems = '' }
    foreach ($file in $files) {
        try { $xml = [xml](Get-Content -LiteralPath $file -Raw) } catch { continue }
        if (-not $xml.DocumentElement) { continue }
        foreach ($group in $xml.DocumentElement.ChildNodes) {
            if ($group -isnot [System.Xml.XmlElement] -or $group.LocalName -ne 'PropertyGroup' -or $group.GetAttribute('Condition')) { continue }
            foreach ($property in $group.ChildNodes) {
                if ($property -isnot [System.Xml.XmlElement] -or $property.GetAttribute('Condition') -or -not $values.ContainsKey($property.LocalName)) { continue }
                $values[$property.LocalName] = $property.InnerText.Trim()
            }
        }
    }
    return $values['EnableDefaultCompileItems'] -eq 'false' -or $values['EnableDefaultItems'] -eq 'false'
}

# Each copy of the kit inside the folder of one of a game's csproj files: the csproj, the kit's folder relative to it (with /), and
# whether the csproj leaves the folder out of Compile.
function Get-KitCompileItems([string[]]$Csprojs) {
    $comparison = if ($IsWindows -or $IsMacOS) { [System.StringComparison]::OrdinalIgnoreCase } else { [System.StringComparison]::Ordinal }
    foreach ($csproj in $Csprojs) {
        $dir = Split-Path -Parent $csproj
        $kits = @(Find-KitFolders $dir)
        if ($kits.Count -eq 0) { continue }
        $noGlob = Test-CompileGlobOff $csproj
        $removed = @(Get-CompileRemovedFolders $csproj)
        foreach ($kit in $kits) {
            $relative = [System.IO.Path]::GetRelativePath($dir, $kit) -replace '\\', '/'
            $excluded = $noGlob
            foreach ($entry in $removed) {
                if ($entry.AnyDepth) {
                    # [base/]**/name/** removes every folder of that name below base, and all under it.
                    $belowBase = $kit.Equals($entry.Base, $comparison) -or $kit.StartsWith($entry.Base + [System.IO.Path]::DirectorySeparatorChar, $comparison)
                    $fromBase = [System.IO.Path]::GetRelativePath($entry.Base, $kit) -replace '\\', '/'
                    if ($belowBase -and "/$fromBase/".IndexOf("/$($entry.Folder)/", $comparison) -ge 0) { $excluded = $true }
                } elseif ($kit.Equals($entry.Folder, $comparison) -or $kit.StartsWith($entry.Folder + [System.IO.Path]::DirectorySeparatorChar, $comparison)) { $excluded = $true }
            }
            [pscustomobject]@{ Csproj = $csproj; Kit = $kit; Relative = $relative; Excluded = $excluded }
        }
    }
}

# C# files in a project with no .csproj or .sln: nothing compiles them, and the editor still writes a .cs.uid file for each.
function Get-CsWithoutProjectProblem([string]$ProjectDir, [bool]$HasProject) {
    if ($HasProject) { return $null }
    $skip = '[\\/](\.godot|\.git|bin|obj|node_modules)[\\/]'
    $cs = @(Get-ChildItem -LiteralPath $ProjectDir -Recurse -File -Filter '*.cs' -ErrorAction SilentlyContinue | Where-Object { $_.FullName -notmatch $skip })
    if ($cs.Count -eq 0) { return $null }
    return [pscustomobject]@{ Status = 'WARN'; Message = "$($cs.Count) C# file(s), the first $(ConvertTo-ResPath $ProjectDir $cs[0].FullName), but the project has no .csproj or .sln, so they never compile (the editor writes a .cs.uid file for each)"
        Fix = 'Create the C# solution (Project > Tools > C# > Create C# solution) if the game needs them, or remove the .cs files' }
}

# gdUnit4Net finds no test in a static class: a [TestSuite] that is one runs nothing, and `dotnet test` then reports no results.
function Get-StaticTestSuiteProblem([string]$ProjectDir) {
    $skip = '[\\/](\.godot|\.git|bin|obj|node_modules)[\\/]'
    $found = [System.Collections.Generic.List[string]]::new()
    foreach ($file in @(Get-ChildItem -LiteralPath $ProjectDir -Recurse -File -Filter '*.cs' -ErrorAction SilentlyContinue | Where-Object { $_.FullName -notmatch $skip })) {
        $text = Get-Content -LiteralPath $file.FullName -Raw
        if ($text -notmatch '\[TestSuite') { continue }
        foreach ($m in [regex]::Matches($text, '\[TestSuite[^\]]*\]\s*(?:(?:\[[^\]]*\]|//[^\r\n]*)\s*)*(?:public\s+|internal\s+)?static\s+(?:partial\s+)?class\s+(?<name>\w+)')) { $found.Add($m.Groups['name'].Value) }
    }
    if ($found.Count -eq 0) { return $null }
    return [pscustomobject]@{ Status = 'WARN'; Message = "$($found.Count) [TestSuite] class(es) are static ($(@($found | Select-Object -First 3) -join ', ')), and gdUnit4Net finds no test in a static class, so `dotnet test` runs none of them"
        Fix = 'Remove static from the test classes (a [TestCase] method is an instance method)' }
}

# The Godot.NET.Sdk pin in a csproj against the project's Godot: another minor is a mismatch; another patch is rewritten by the
# editor when it opens the project (a diff in the csproj the kit's runs leave behind).
function Get-SdkPinProblem([string]$Csproj, [string]$GodotVersion, [string]$Name) {
    $pin = [regex]::Match($Csproj, 'Sdk="Godot\.NET\.Sdk/(?<v>\d+\.\d+(\.\d+)?)')
    $engine = [regex]::Match($GodotVersion, '^\d+\.\d+(\.\d+)?')
    if (-not $pin.Success -or -not $engine.Success) { return $null }
    $pinned = $pin.Groups['v'].Value
    $minor = { param($v) ($v -split '\.')[0..1] -join '.' }
    if ((& $minor $pinned) -ne (& $minor $engine.Value)) {
        return [pscustomobject]@{ Status = 'WARN'; Message = "$Name pins Godot.NET.Sdk/$pinned, but the project is on Godot $($engine.Value): the editor rewrites the pin when it opens the project"
            Fix = "Set the Sdk to Godot.NET.Sdk/$($engine.Value) in $Name" }
    }
    # A Godot named by its minor (4.8, from the 4.8-stable build) is x.y.0, the Sdk version its editor writes.
    $full = if (($engine.Value -split '\.').Count -eq 2) { "$($engine.Value).0" } else { $engine.Value }
    if ($pinned -ne $full -and ($pinned -split '\.').Count -eq 3) {
        return [pscustomobject]@{ Status = 'INFO'; Message = "$Name pins Godot.NET.Sdk/$pinned and the project runs on Godot $($engine.Value): the editor rewrites the pin when it opens the project, so expect a changed $Name"
            Fix = "Set the Sdk to Godot.NET.Sdk/$($engine.Value) to keep the file unchanged" }
    }
    return $null
}

# A target framework below the .NET the csproj's Godot.NET.Sdk needs (net10.0 from 4.8): restore stops with NU1202
# ("Package GodotSharp 4.8.0 is not compatible with net8.0"), measured on 4.8.0. An upgrade that moves only the Sdk pin
# leaves exactly this, and so does a 4.7 game's Android condition (net9.0, for 4.7's prebuilt template) on 4.8: every
# Android build sets GodotTargetPlatform=android, Gradle or not.
function Get-SdkFrameworkProblem([string]$Csproj, [string]$Name) {
    $pin = [regex]::Match($Csproj, 'Sdk="Godot\.NET\.Sdk/(?<v>\d+\.\d+(\.\d+)?)')
    if (-not $pin.Success) { return $null }
    $needed = [int](Get-GodotDotnetChannel $pin.Groups['v'].Value).Split('.')[0]
    $low = @(foreach ($major in @(Get-CsprojDotnetMajors $Csproj)) { if ($major -lt $needed) { "net$major.0" } })
    if ($low.Count -eq 0) { return $null }
    return [pscustomobject]@{ Status = 'FAIL'; Message = "$Name targets $($low -join ', '), but Godot.NET.Sdk/$($pin.Groups['v'].Value) needs net$needed.0 or later: restore stops with NU1202"
        Fix = "Set each <TargetFramework> (an Android condition too) to net$needed.0 in $Name and install the .NET $needed SDK" }
}

# Workflow files that pin another Godot minor than the project, and disabled ones (a name ending .disabled).
function Get-CiVersionProblems([string]$ProjectDir, [string]$GodotVersion) {
    $problems = [System.Collections.Generic.List[object]]::new()
    $engine = [regex]::Match($GodotVersion, '^(?<m>\d+\.\d+)')
    # The project's own .github/workflows and, when the project sits in a subfolder, the repository root's.
    $dirs = @(Join-Path $ProjectDir '.github/workflows')
    $gitRoot = Get-GitRoot $ProjectDir
    if ($gitRoot) { $rootDir = Join-Path $gitRoot '.github/workflows'; if ($rootDir -ne $dirs[0]) { $dirs += $rootDir } }
    if (-not $engine.Success) { return @() }
    $files = @(foreach ($dir in $dirs) { if (Test-Path -LiteralPath $dir) { Get-ChildItem -LiteralPath $dir -File | Where-Object { $_.Name -match '\.(ya?ml)(\.disabled)?$' } } })
    foreach ($file in $files) {
        $disabled = $file.Name -match '\.disabled$'
        $text = Get-Content -LiteralPath $file.FullName -Raw
        foreach ($m in [regex]::Matches($text, '(?m)^\s*godot-version:\s*[''"]?(?<v>\d+\.\d+)')) {
            if ($m.Groups['v'].Value -ne $engine.Groups['m'].Value) {
                $problems.Add([pscustomobject]@{ Status = 'WARN'; Message = ".github/workflows/$($file.Name)$(if ($disabled) { ' (disabled)' }) pins godot-version $($m.Groups['v'].Value), and the project is on Godot $($engine.Groups['m'].Value)"
                    Fix = "Set godot-version to $($engine.Groups['m'].Value) in that workflow, or remove the file" })
                break
            }
        }
    }
    return @($problems)
}

# "4.5" -> "4.5.0"; with -Upper, "4.6" -> "4.6.99999" (a maximum of 4.6 includes every 4.6.x).
function ConvertTo-FullVersion([string]$Version, [switch]$Upper) {
    $parts = @($Version.Trim('"') -split '\.' | Where-Object { $_ -match '^\d+$' })
    while ($parts.Count -lt 3) { $parts += $(if ($Upper) { '99999' } else { '0' }) }
    return ($parts[0..2] -join '.')
}

# Add-on mistakes beyond the libraries: the Godot Jolt extension on a Godot that has Jolt built in; autoloads an add-on's
# plugin registers that the game uses but project.godot lacks; test and editor add-ons a preset ships; Debug Draw 3D's
# drawing forced on in a release preset. Returns { Status, Message, Fix } objects.
function Get-AddonProblems([string]$ProjectDir, [string]$ProjectGodot, $Presets, [string]$GodotVersion = '') {
    $problems = [System.Collections.Generic.List[object]]::new()
    $add = { param([string]$Status, [string]$Message, [string]$Fix) $problems.Add([pscustomobject]@{ Status = $Status; Message = $Message; Fix = $Fix }) }

    # Godot Jolt's README: "As of Godot 4.4, this integration of Jolt Physics is built into Godot itself" and "the only
    # supported versions of Godot are between 4.3 and 4.6". The extension's engine is "Jolt Physics (Extension)".
    $engine = [regex]::Match($GodotVersion, '^\d+\.\d+')
    if ($ProjectGodot -match '(?m)^3d/physics_engine="Jolt Physics \(Extension\)"' -and $engine.Success -and [version]$engine.Value -ge [version]'4.4') {
        & $add WARN "The project uses the Godot Jolt extension (3d/physics_engine=""Jolt Physics (Extension)""), which supports Godot 4.3 to 4.6 only; Godot $GodotVersion has Jolt built in" `
            'Set 3d/physics_engine="Jolt Physics" (Project Settings > Physics > 3D), remove addons/godot-jolt, and replace its substitute joints (docs/addons.md)'
    }

    # Autoloads registered by add-on plugins (add_autoload_singleton("Name", ...), or a constant holding the name).
    $autoloads = @{}
    $section = [regex]::Match($ProjectGodot, '(?ms)^\[autoload\]\s*$(?<body>.*?)(?=^\[|\z)')
    if ($section.Success) { foreach ($m in [regex]::Matches($section.Groups['body'].Value, '(?m)^(?<n>\w+)=')) { $autoloads[$m.Groups['n'].Value] = $true } }
    $addonsDir = Join-Path $ProjectDir 'addons'
    $registered = [ordered]@{}
    if (Test-Path -LiteralPath $addonsDir) {
        foreach ($script in @(Get-ChildItem -LiteralPath $addonsDir -Recurse -File -Filter '*.gd' -ErrorAction SilentlyContinue)) {
            $text = [System.IO.File]::ReadAllText($script.FullName)
            if ($text -notmatch 'add_autoload_singleton') { continue }
            $constants = @{}
            foreach ($c in [regex]::Matches($text, 'const\s+(?<n>\w+)\s*(?::\s*\w+\s*)?:?=\s*&?"(?<v>\w+)"')) { $constants[$c.Groups['n'].Value] = $c.Groups['v'].Value }
            foreach ($m in [regex]::Matches($text, 'add_autoload_singleton\(\s*(?:"(?<lit>\w+)"|(?<const>\w+))')) {
                $name = if ($m.Groups['lit'].Success) { $m.Groups['lit'].Value } elseif ($constants.ContainsKey($m.Groups['const'].Value)) { $constants[$m.Groups['const'].Value] } else { $null }
                if ($name -and -not $registered.Contains($name)) { $registered[$name] = ConvertTo-ResPath $ProjectDir $script.FullName }
            }
        }
    }
    if ($registered.Count -gt 0) {
        $gameFiles = @(@(Find-ProjectFiles -Root $ProjectDir -Filter '*.gd') + @(Find-ProjectFiles -Root $ProjectDir -Filter '*.cs') |
            Where-Object { $_.FullName -notmatch '[\\/]addons[\\/]' })
        $gameText = (@($gameFiles | ForEach-Object { [System.IO.File]::ReadAllText($_.FullName) }) -join "`n")
        foreach ($name in $registered.Keys) {
            if ($autoloads.ContainsKey($name) -or $gameText -notmatch "\b$([regex]::Escape($name))\b") { continue }
            & $add WARN "The game uses $name, an autoload that $($registered[$name]) registers when its plugin is enabled, but project.godot has no $name autoload: it is null in an export and in tests" `
                'Enable the plugin (Project Settings > Plugins), which adds the autoload, and commit project.godot'
        }
    }

    # Test and editor add-ons in an export: they ship to players for nothing (GUT's own scripts, gdUnit4, the git plugin, the kit's dock).
    $devOnly = 'addons/gut', 'addons/gdUnit4', 'addons/godot-git-plugin', 'addons/asset_placer', 'addons/hyperdot_dock'
    foreach ($folder in $devOnly) {
        if (-not (Test-Path -LiteralPath (Join-Path $ProjectDir $folder))) { continue }
        foreach ($preset in @($Presets)) {
            if (Test-ExportFilterMatch "$folder/x" $preset.ExcludeFilter) { continue }
            & $add WARN "Export preset '$($preset.Name)' ships $folder, a test or editor add-on" "Add $folder/* to its exclude filter"
        }
    }

    # Add-ons with a known status (archived, a Godot range that excludes this one, a prototype), from addons-status.json.
    foreach ($problem in @(Get-KnownAddonProblems $ProjectDir $GodotVersion)) {
        # One line per add-on: a check above (the Godot Jolt setting) may already name its folder and the same fix.
        $folders = @($problem.Folders)
        if (@($problems | Where-Object { $text = "$($_.Message) $($_.Fix)"; @($folders | Where-Object { $text.Contains($_) }).Count -gt 0 }).Count -gt 0) { continue }
        & $add WARN $problem.Message $problem.Fix
    }

    # Debug Draw 3D ships a library that draws nothing in release builds unless the forced_dd3d feature picks the real one.
    if (Test-Path -LiteralPath (Join-Path $ProjectDir 'addons/debug_draw_3d')) {
        foreach ($preset in @($Presets)) {
            if (@("$($preset.CustomFeatures)" -split ',' | ForEach-Object { $_.Trim() }) -contains 'forced_dd3d') {
                & $add WARN "Export preset '$($preset.Name)' sets forced_dd3d, so Debug Draw 3D draws in its release builds too" 'Remove forced_dd3d from custom features in presets that go to players'
            }
        }
    }
    return $problems.ToArray()
}


$script:AddonStatusFile = Join-Path $PSScriptRoot '../addons-status.json'

# The export platforms on which a .gdextension is known to work without a library, as platform -> why (noLibraryNeeded in
# addons-status.json), by its file name and entry_symbol, so in any folder.
function Get-NoLibraryPlatforms([string]$FileName, [hashtable]$Configuration, [string]$StatusFile = $script:AddonStatusFile) {
    $platforms = @{}
    if (-not (Test-Path -LiteralPath $StatusFile)) { return $platforms }
    foreach ($entry in @((Get-Content -LiteralPath $StatusFile -Raw | ConvertFrom-Json).addons)) {
        if ($entry.gdextension -ne $FileName -or $entry.entrySymbol -ne $Configuration['entry_symbol'] -or -not $entry.PSObject.Properties['noLibraryNeeded']) { continue }
        foreach ($item in @($entry.noLibraryNeeded)) { $platforms[$item.platform] = $item.why }
    }
    return $platforms
}

# Add-ons whose state is known to rule them out (ci/godot/addons-status.json, refreshed by the canary): one found by its
# folder under addons/ (any letter case), or by a .gdextension elsewhere with its file name and entry_symbol (a renamed
# folder). An entry with status usable is no problem: it is listed for noLibraryNeeded. One with godotMax applies when the project's Godot is above it (or unknown); one without, always.
# Returns { Id, Message, Fix, Folders } objects, one per add-on found.
function Get-KnownAddonProblems([string]$ProjectDir, [string]$GodotVersion = '', [string]$StatusFile = $script:AddonStatusFile) {
    if (-not (Test-Path -LiteralPath $StatusFile)) { return }
    $entries = @((Get-Content -LiteralPath $StatusFile -Raw | ConvertFrom-Json).addons | Where-Object status -ne 'usable')
    $addonsDir = Join-Path $ProjectDir 'addons'
    $installed = @{}
    if (Test-Path -LiteralPath $addonsDir) {
        foreach ($dir in @(Get-ChildItem -LiteralPath $addonsDir -Directory -ErrorAction SilentlyContinue)) { $installed["addons/$($dir.Name)".ToLowerInvariant()] = "res://addons/$($dir.Name)" }
    }
    $extensions = @(Get-ProjectGdextensionFiles $ProjectDir)
    $engine = [regex]::Match($GodotVersion, '^\d+\.\d+(\.\d+)?')
    foreach ($entry in $entries) {
        $where = @(foreach ($folder in @($entry.folders)) { if ($installed.ContainsKey($folder.ToLowerInvariant())) { $installed[$folder.ToLowerInvariant()] } })
        if (-not $where) {
            $where = @(foreach ($file in $extensions) {
                if ($file.Name -ne $entry.gdextension) { continue }
                $configuration = (Read-GdextensionFile $file.FullName).Configuration
                if ($configuration.ContainsKey('entry_symbol') -and $configuration['entry_symbol'] -eq $entry.entrySymbol) { ConvertTo-ResPath $ProjectDir $file.FullName }
            })
        }
        if (-not $where) { continue }
        $limit = ''
        if ($entry.godotMax) {
            if ($engine.Success -and [version](ConvertTo-FullVersion $engine.Value) -le [version](ConvertTo-FullVersion $entry.godotMax -Upper)) { continue }
            $limit = " It supports Godot up to $($entry.godotMax)$(if ($engine.Success) { ", and the project uses $GodotVersion" })."
        }
        $state = switch ($entry.status) {
            'archived' { 'no longer maintained' } 'superseded' { 'superseded by the engine' } 'unsupported' { 'not made for this Godot' } 'prototype' { 'a prototype, not a dependency' } default { $entry.status }
        }
        [pscustomobject]@{
            Id = $entry.id
            Message = "$($where[0]) is $($entry.name) ($($entry.repo)), $($state): $($entry.why).$limit"
            Fix = $entry.fix
            Folders = @(@($entry.folders) + @($where))
        }
    }
}
