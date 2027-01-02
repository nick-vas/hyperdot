# Works out everything about a project that would otherwise be configuration.

function Find-GodotProject([string]$Root = '.') {
    # The shallowest project.godot under the folder (the current one by default). Several at that depth are ambiguous:
    # the first by name would be tested and the run end green about the wrong game (#721), so it stops and lists them.
    # One below the current folder is used, and the notice says so (#721): a run in the wrong folder used to be silent.
    $start = (Resolve-Path -LiteralPath $Root).Path
    $found = @(Find-ProjectFiles -Root $start -Filter 'project.godot')
    if ($found.Count -eq 0) { Stop-GodotCi "No project.godot found under $start; pass -Project" }
    $best = [int]::MaxValue
    $shallow = @()
    foreach ($file in $found) {
        $depth = @(([System.IO.Path]::GetRelativePath($start, $file.DirectoryName) -split '[\\/]')).Count - 1
        if ($depth -lt $best) { $best = $depth; $shallow = @($file) }
        elseif ($depth -eq $best) { $shallow += $file }
    }
    if ($shallow.Count -gt 1) {
        $names = @($shallow | ForEach-Object { $_.DirectoryName } | Sort-Object) -join ', '
        Stop-GodotCi "More than one project.godot at the shallowest level under $start ($names); pass -Project"
    }
    if ([System.IO.Path]::GetFullPath($shallow[0].DirectoryName) -ne $start) {
        Write-CiLog "No project.godot in $start; using the one in $($shallow[0].DirectoryName)"
    }
    return $shallow[0].DirectoryName
}

# The nearest .sln at or above a C# project that includes the game's .csproj (an unrelated solution
# higher up in a monorepo is skipped), else the .csproj itself. GDScript projects have none. The search
# stops at the git root; outside a repository it goes on to the top of the drive, since only a solution
# that lists this very .csproj counts.
function Find-Solution([string]$ProjectDir) {
    $csproj = Get-ChildItem -LiteralPath $ProjectDir -File -Filter '*.csproj' | Sort-Object Name | Select-Object -First 1
    if (-not $csproj) { return '' }
    $stop = Get-GitRoot $ProjectDir
    $dir = Get-Item -LiteralPath $ProjectDir -Force
    while ($dir) {
        $sln = @(Get-ChildItem -LiteralPath $dir.FullName -File -ErrorAction SilentlyContinue) |
            Where-Object { $_.Extension -in '.sln', '.slnx' -and (Test-SolutionListsProject $_ $csproj) } |
            Sort-Object Name | Select-Object -First 1
        if ($sln) { return $sln.FullName }
        if ($stop -and ($dir.FullName -replace '\\', '/') -eq ($stop -replace '\\', '/')) { break }
        $dir = $dir.Parent
    }
    return $csproj.FullName
}

# Whether a .sln or .slnx lists this .csproj by its path, not just by a name that ends the same
# (tools\OtherGame\OtherGame.csproj is not game/Game.csproj). An empty or unreadable solution lists nothing.
function Test-SolutionListsProject([System.IO.FileInfo]$Solution, [System.IO.FileInfo]$Csproj) {
    try { $text = [IO.File]::ReadAllText($Solution.FullName) } catch { return $false }
    foreach ($match in [regex]::Matches($text, '"(?<path>[^"]+\.csproj)"')) {
        $path = [IO.Path]::GetFullPath((Join-Path $Solution.DirectoryName ($match.Groups['path'].Value -replace '\\', '/')))
        if ([string]::Equals($path, $Csproj.FullName, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

function Get-GodotVersionFromProject([string]$ProjectDir) {
    foreach ($csproj in Get-ChildItem -LiteralPath $ProjectDir -File -Filter '*.csproj') {
        if ((Get-Content -LiteralPath $csproj.FullName -Raw) -match 'Godot\.NET\.Sdk/(?<v>\d+\.\d+(?:\.\d+)?(?:-[a-z]+\.?\d*)?)') {
            return $Matches.v
        }
    }
    return ''
}

# The .NET SDKs a C# project needs installed, as major.minor channels (10.0). First the one its Godot was built for (Godot
# 4.8 .NET 10, 4.7 and older .NET 8): its runtime keeps Godot off a newer .NET under DOTNET_ROLL_FORWARD=Major (#264).
# Then the newest netN.0 its csprojs target when it is newer, Android conditions included (an Android build on net9.0
# needs the .NET 9 SDK): one SDK builds every older target, and the roll-forward runs a net8.0 test project on a newer
# runtime, so a 4.8 game's net8.0 tests need no .NET 8. That second channel is for building only: a newer SDK serves it
# (Test-DotnetSdk -OrNewer). The csprojs read are the project folder's own and those the solution lists: no walk, as
# every command reads this.
function Get-DotnetChannels([string]$ProjectDir, [string]$Solution, [string]$GodotVersion) {
    $godot = [int](Get-GodotDotnetChannel $GodotVersion).Split('.')[0]
    $newest = $godot
    $csprojs = [System.Collections.Generic.List[string]]::new()
    foreach ($file in @(Get-ChildItem -LiteralPath $ProjectDir -File -Filter '*.csproj')) { $csprojs.Add($file.FullName) }
    if ($Solution -and $Solution -like '*.csproj') { $csprojs.Add($Solution) }
    elseif ($Solution -and (Test-Path -LiteralPath $Solution -PathType Leaf)) {
        $solutionDir = Split-Path -Parent $Solution
        # .sln: Project("{guid}") = "Name", "src\Name\Name.csproj", "{guid}"; .slnx: <Project Path="src/Name/Name.csproj" />
        foreach ($m in [regex]::Matches((Get-Content -LiteralPath $Solution -Raw), '"(?<p>[^"]+\.csproj)"')) {
            $path = Join-Path $solutionDir ($m.Groups['p'].Value -replace '[\\/]', [IO.Path]::DirectorySeparatorChar)
            if (Test-Path -LiteralPath $path -PathType Leaf) { $csprojs.Add([IO.Path]::GetFullPath($path)) }
        }
    }
    foreach ($csproj in @($csprojs | Select-Object -Unique)) {
        foreach ($major in @(Get-CsprojDotnetMajors (Get-Content -LiteralPath $csproj -Raw))) { if ($major -gt $newest) { $newest = $major } }
    }
    return @(@("$godot.0") + @(if ($newest -gt $godot) { "$newest.0" }))
}
# The .NET major the game itself targets on a computer: the newest netN.0 without a condition in the project folder's Godot
# csprojs. An Android condition builds another assembly, and a library or a test project is not what Godot loads. 0 when none.
function Get-GameDotnetTarget([string]$ProjectDir) {
    $majors = @(foreach ($file in @(Get-ChildItem -LiteralPath $ProjectDir -File -Filter '*.csproj')) {
            $text = Get-Content -LiteralPath $file.FullName -Raw
            if ($text -match 'Godot\.NET\.Sdk') { Get-CsprojDotnetMajors $text -Unconditioned }
        })
    return [int](@(0) + $majors | Measure-Object -Maximum).Maximum
}
# The Godot a project without a Godot.NET.Sdk pin was last saved with: the major.minor in config/features of project.godot
# ("4.7"), which the editor rewrites when a newer Godot saves the project. The kit's default when it is the same minor,
# else the newest patch of that minor in the table. So a GDScript game made on 4.7 keeps 4.7.2 when the kit moves to 4.8,
# until the game is opened and saved in 4.8. '' when there is none, and for a minor the table does not hold: an older one
# (the kit has no GUT for it) or a newer one (a beta editor's 4.9, which has no stable build yet): the caller's default then,
# which Get-GodotFallback reports.
# Both are moved by ci/godot/tools/Update-Versions.ps1: a new minor adds the old version to the table.
$script:KitGodotVersion = '4.8.0'
$script:GodotPatchByMinor = @{ '4.7' = '4.7.2'; '4.6' = '4.6.3'; '4.5' = '4.5.2'; '4.4' = '4.4.1' }
function Get-GodotVersionFromFeatures([string]$ProjectGodot, [string]$Default) {
    $minor = Get-GodotMinorFromFeatures $ProjectGodot
    if (-not $minor) { return '' }
    if ($Default -match ('^' + [regex]::Escape($minor) + '(\.|$)')) { return $Default }
    if ($script:GodotPatchByMinor.ContainsKey($minor)) { return $script:GodotPatchByMinor[$minor] }
    return ''
}

# The major.minor in config/features, '' when there is none.
function Get-GodotMinorFromFeatures([string]$ProjectGodot) {
    if ($ProjectGodot -notmatch '(?m)^config/features=PackedStringArray\((?<list>[^)]*)\)') { return '' }
    return [regex]::Match($Matches.list, '"(?<v>\d+\.\d+)"').Groups['v'].Value
}

# What to say when the project names a minor the kit has no version for and gets the kit's own (#537): project (that minor),
# used and warning; $null when it names none. Only for a version nobody chose: Get-ProjectInfo asks after the other sources.
function Get-GodotFallback([string]$ProjectGodot, [string]$Used) {
    $minor = Get-GodotMinorFromFeatures $ProjectGodot
    if (-not $minor) { return $null }
    $oldest = @($script:GodotPatchByMinor.Keys | Sort-Object { [version]$_ })[0]
    $newest = ($script:KitGodotVersion -split '\.')[0..1] -join '.'
    return [ordered]@{
        project = $minor; used = $Used
        warning = "The project was saved by Godot $minor, but the kit uses Godot $Used for it: without a chosen version it covers Godot $oldest to $newest. " +
            "A passing run says nothing about Godot $minor. Choose the version with -GodotVersion (godot-version in a workflow), or set GODOT_BIN to your own Godot"
    }
}

# A Godot the user chose with GODOT_BIN, not one the kit installed in an earlier step.
function Test-OwnGodotBin { return [bool]($env:GODOT_BIN -and -not $env:HYPERDOT_INSTALLED) }

function Test-ContainsText([System.IO.FileInfo[]]$Files, [string]$Pattern) {
    foreach ($file in $Files) {
        if ([System.IO.File]::ReadAllText($file.FullName) -match $Pattern) { return $true }
    }
    return $false
}

# The scene whose script calls GoTest.RunTests, or '' for the main scene.
function Find-GoDotTestScene([string]$ProjectDir) {
    $script = Find-ProjectFiles -Root $ProjectDir -Filter '*.cs' |
        Where-Object { [System.IO.File]::ReadAllText($_.FullName).Contains('GoTest.RunTests') } | Select-Object -First 1
    if (-not $script) { return '' }
    $res = ConvertTo-ResPath $ProjectDir $script.FullName
    $scene = Find-ProjectFiles -Root $ProjectDir -Filter '*.tscn' |
        Where-Object { [IO.File]::ReadAllText($_.FullName).Contains("path=""$res""") } | Select-Object -First 1
    if ($scene) { return ConvertTo-ResPath $ProjectDir $scene.FullName }
    return ''
}

function Get-GutTestFiles([string]$ProjectDir) {
    Find-ProjectFiles -Root $ProjectDir -Filter '*.gd' |
        Where-Object { [System.IO.File]::ReadAllText($_.FullName) -match '(?m)^extends\s+GutTest\b' }
}

function Get-ExportPresets([string]$ProjectDir) {
    $file = Join-Path $ProjectDir 'export_presets.cfg'
    if (-not (Test-Path -LiteralPath $file)) { return @() }
    # Get-Content splits CRLF and LF alike, so Windows checkouts parse the same.
    return @(Get-Content -LiteralPath $file | Where-Object { $_ -match '^name="(.*)"$' } | ForEach-Object { $Matches[1] })
}

# Platform, export_path and the options ([preset.N.options]: variant/thread_support, gradle_build/use_gradle_build, ...)
# of each preset, keyed by preset name. Option values are the raw text after "=", quotes removed.
function Get-ExportPresetDetails([string]$ProjectDir) {
    $file = Join-Path $ProjectDir 'export_presets.cfg'
    $details = [ordered]@{}
    if (-not (Test-Path -LiteralPath $file)) { return $details }
    $byIndex = @{}
    $current = $null
    $options = $null
    foreach ($line in Get-Content -LiteralPath $file) {
        if ($line -match '^\[preset\.(\d+)\]$') {
            $current = [ordered]@{ Name = ''; Platform = ''; ExportPath = ''; CustomFeatures = ''; ExportFilter = ''; ExcludeFilter = ''; DedicatedServer = $false; Options = @{} }
            $byIndex[$Matches[1]] = $current
            $options = $null
        } elseif ($line -match '^\[preset\.(\d+)\.options\]$') {
            $current = $null
            $options = if ($byIndex.ContainsKey($Matches[1])) { $byIndex[$Matches[1]].Options } else { $null }
        } elseif ($line -match '^\[') {
            $current = $null; $options = $null
        } elseif ($current -and $line -match '^dedicated_server=(?<value>\w+)\s*$') {
            $current.DedicatedServer = $Matches.value -eq 'true'
        } elseif ($current -and $line -match '^(?<key>name|platform|export_path|custom_features|export_filter|exclude_filter)="(?<value>.*)"$') {
            switch ($Matches.key) {
                'name' { $current.Name = $Matches.value; $details[$Matches.value] = $current }
                'platform' { $current.Platform = $Matches.value }
                'export_path' { $current.ExportPath = $Matches.value }
                'custom_features' { $current.CustomFeatures = $Matches.value }
                'export_filter' { $current.ExportFilter = $Matches.value }
                'exclude_filter' { $current.ExcludeFilter = $Matches.value }
            }
        } elseif ($null -ne $options -and $line -match '^(?<key>[^=\s]+)=(?<value>.*)$') {
            $options[$Matches.key] = $Matches.value.Trim('"')
        }
    }
    return $details
}

# The shader baker (#419; Godot 4.5 and later): the export option shader_baker/enabled ([preset.N.options], default off)
# compiles the game's shaders into the export, so players do not compile them the first time each thing is drawn. Godot
# 4.8 offers it for Windows, Linux, macOS, Android, iOS and visionOS presets, never for a dedicated server, and bakes for
# Forward+ and Mobile only. One entry per preset it applies to: Name, Platform, Renderer (the project's rendering_method
# for a desktop preset, rendering_method.mobile, default Mobile, for a phone or headset: as Godot picks them), Enabled.
function Get-ShaderBakerPresets([string]$ProjectDir) {
    $godotFile = Join-Path $ProjectDir 'project.godot'
    $projectGodot = if (Test-Path -LiteralPath $godotFile) { [System.IO.File]::ReadAllText($godotFile) } else { '' }
    $setting = { param([string]$Key, [string]$Default) if ($projectGodot -match "(?m)^renderer/$([regex]::Escape($Key))=`"(?<r>[^`"]+)`"") { $Matches.r } else { $Default } }
    $out = [System.Collections.Generic.List[object]]::new()
    foreach ($preset in @((Get-ExportPresetDetails $ProjectDir).Values)) {
        if ($preset.DedicatedServer -or $preset.Platform -notmatch '^(Windows Desktop|Linux|Linux/X11|macOS|Android|iOS|visionOS)$') { continue }
        $renderer = if ($preset.Platform -in 'Android', 'iOS', 'visionOS') { & $setting 'rendering_method.mobile' 'mobile' } else { & $setting 'rendering_method' 'forward_plus' }
        $out.Add([pscustomobject]@{ Name = $preset.Name; Platform = $preset.Platform; Renderer = $renderer
                Enabled = $preset.Options.ContainsKey('shader_baker/enabled') -and $preset.Options['shader_baker/enabled'] -eq 'true' })
    }
    return @($out)
}

# Whether the game talks to Steam: GodotSteam's add-on, or a Steamworks binding in the C# project.
function Test-UsesSteam([string]$ProjectDir) {
    if (Test-Path -LiteralPath (Join-Path $ProjectDir 'addons/godotsteam')) { return $true }
    foreach ($csproj in @(Get-ChildItem -LiteralPath $ProjectDir -File -Filter '*.csproj')) {
        if ((Get-Content -LiteralPath $csproj.FullName -Raw) -match 'Include="(Steamworks\.NET[^"]*|Facepunch\.Steamworks[^"]*|GodotSteam[^"]*)"') { return $true }
    }
    return $false
}

# Whether this machine can launch a build for the given export platform.
function Test-CanRunPlatform([string]$Platform) {
    return ($IsWindows -and $Platform -eq 'Windows Desktop') -or ($IsLinux -and $Platform -match '^Linux')
}

# Why export -Run does not launch a build of this platform here, and what to do.
function Get-NoLaunchReason([string]$Platform) {
    if ($Platform -eq 'Windows Desktop' -or $Platform -match '^Linux') {
        $system = if ($Platform -eq 'Windows Desktop') { 'Windows' } else { 'Linux' }
        return "a $Platform build starts only on ${system}: run export -Run there"
    }
    return "the kit launches no $Platform builds: start it by hand"
}

# The runners that run the game's own tests; the others check that it loads and holds together.
$script:GameTestRunners = @('dotnet', 'gdunit4', 'godottest', 'gut')

# The runners a plain `test` runs on the project: what its files ask for. $ProjectGodot is project.godot's text.
function Get-DetectedRunners([string]$ProjectDir, [string]$ProjectGodot, [string]$Solution) {
    $selected = @()
    # Every project gets the load check and the architecture scan; neither needs tests.
    $selected += 'validate', 'architecture'
    # dotnet test on the solution covers xUnit/NUnit/MSTest and gdUnit4Net suites alike.
    if ($Solution) {
        $csprojs = @(Find-ProjectFiles -Root (Split-Path $Solution) -Filter '*.csproj')
        if (Test-ContainsText $csprojs 'Microsoft\.NET\.Test\.Sdk|gdUnit4\.test\.adapter') { $selected += 'dotnet' }
    }
    $gameCsprojs = @(Get-ChildItem -LiteralPath $ProjectDir -File -Filter '*.csproj')
    if (Test-ContainsText $gameCsprojs 'Chickensoft\.GoDotTest') { $selected += 'godottest' }
    if (@(Get-GutTestFiles $ProjectDir).Count -gt 0) { $selected += 'gut' }
    if (@(Find-ProjectFiles -Root $ProjectDir -Filter '*.flow.json').Count -gt 0) { $selected += 'flows' }
    if ($ProjectGodot -match '(?m)^run/main_scene=') { $selected += 'smoke' }
    # A bot run that checks every gameplay event got its feedback in time, when juice.json says what to expect.
    if (Test-Path -LiteralPath (Join-Path $ProjectDir 'juice.json')) { $selected += 'juice' }
    # The game's bot plays to the ending, when playthrough.json names the milestones it must log.
    if (Test-Path -LiteralPath (Join-Path $ProjectDir 'playthrough.json')) { $selected += 'playthrough' }
    # Translation tables are checked for duplicate, untranslated, missing and too long keys; translation remaps
    # (localized voice, textures) for missing files and sounds that differ from their source.
    $translations = Get-TranslationSources $ProjectDir
    if ($translations.Csv.Count -gt 0 -or $translations.Po.Count -gt 0 -or $ProjectGodot -match '(?m)^locale/translation_remaps=\{[^}]*"') { $selected += 'l10n' }
    # Data tables are checked against data.json: ids, fields, types, ranges and references.
    if (Test-Path -LiteralPath (Join-Path $ProjectDir 'data.json')) { $selected += 'data' }
    # Text sizes are measured on small screens (the Steam Deck's 1280x800) when textsize.json asks for it.
    if (Test-Path -LiteralPath (Join-Path $ProjectDir 'textsize.json')) { $selected += 'textsize' }
    # Screens are laid out on phones, a tablet and an ultrawide monitor when layout.json asks for it.
    if (Test-Path -LiteralPath (Join-Path $ProjectDir 'layout.json')) { $selected += 'layout' }
    # Objects placed in levels are checked against the gameplay code's limits when placement.json names them.
    if (Test-Path -LiteralPath (Join-Path $ProjectDir 'placement.json')) { $selected += 'placement' }
    # Colours, fonts and the lineup are read against docs/STYLE.md when art.json is there (docs/art-checks.md).
    if (Test-Path -LiteralPath (Join-Path $ProjectDir 'art.json')) { $selected += 'art' }
    return $selected
}

function Get-ProjectInfo {
    param([string]$Project, [string]$Solution, [string]$GodotVersion, [string[]]$Runners, [switch]$SkipRunners)

    $projectDir = if ($Project) { (Resolve-Path -LiteralPath $Project).Path } else { Find-GodotProject }
    # -Project names a repository whose project.godot is in a subfolder: use the shallowest one, as without -Project.
    if ($Project -and -not (Test-Path -LiteralPath (Join-Path $projectDir 'project.godot'))) {
        $inner = @(Find-ProjectFiles -Root $projectDir -Filter 'project.godot' | Select-Object -First 1)
        if ($inner.Count -gt 0) {
            Write-CiLog "No project.godot in $projectDir; using the one in $($inner[0].DirectoryName)"
            $projectDir = $inner[0].DirectoryName
        }
    }
    if (-not (Test-Path -LiteralPath (Join-Path $projectDir 'project.godot'))) { Stop-GodotCi "No project.godot in $projectDir" }
    $projectGodot = Get-Content -LiteralPath (Join-Path $projectDir 'project.godot') -Raw

    $sln = if ($Solution) { (Resolve-Path -LiteralPath $Solution).Path } else { Find-Solution $projectDir }

    $version = if ($GodotVersion) { $GodotVersion } else { Get-GodotVersionFromProject $projectDir }
    if (-not $version) { $version = $env:GODOT_VERSION }
    if (-not $version) { $version = Get-GodotVersionFromFeatures $projectGodot $script:KitGodotVersion }
    $fallback = $null
    if (-not $version) {
        $version = $script:KitGodotVersion
        $fallback = Get-GodotFallback $projectGodot (ConvertTo-GodotVersion $version)
    }
    $version = ConvertTo-GodotVersion $version
    $isCSharp = @(Get-ChildItem -LiteralPath $projectDir -File -Filter '*.csproj').Count -gt 0

    $selected = @($Runners | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    # `content`: every runner detection selects except the game's own tests, for a change to levels, props or looks only
    # (the Stop hook accepts such a run for scene-only changes; docs/workflow.md).
    $content = $selected -contains 'content'
    if ($content) {
        if ($selected.Count -gt 1) { Stop-GodotCi "-Runners content selects the runners itself; use it alone (got $($selected -join ', '))" 'invalid-arguments' }
        $selected = @()
    }
    $detected = $false   # the runners are detection's whole list
    # A command that runs no tests (export) skips the runner search, which walks the project several times: tens of seconds
    # in a large project, before an error that needs none of it.
    if ($SkipRunners) {
        $selected = @()
    } elseif ($selected.Count -eq 0) {
        $selected = @(Get-DetectedRunners $projectDir $projectGodot $sln)
        $detected = -not $content
        if ($content) {
            $all = $selected
            $selected = @($selected | Where-Object { $_ -notin $script:GameTestRunners })
            # Nothing left out (a game without tests of its own): the run is a full run, and is recorded as one.
            if ($selected.Count -eq $all.Count) { $content = $false; $detected = $true }
        }
    } elseif ($selected -contains 'none') {
        $selected = @()
    }
    $valid = 'validate', 'architecture', 'dotnet', 'gdunit4', 'godottest', 'gut', 'flows', 'smoke', 'juice', 'playthrough', 'l10n', 'data', 'textsize', 'layout', 'placement', 'art'
    $unknown = @($selected | Where-Object { $_ -notin $valid })
    if ($unknown) {
        $hints = @(foreach ($u in $unknown) { $near = Get-ClosestName $u $valid; if ($near) { "'$u' is probably '$near'" } })
        Stop-GodotCi "Unknown runner(s) $($unknown -join ', ')$(if ($hints) { " ($($hints -join ', '))" }); use $($valid -join ', '), or content or none" 'invalid-arguments'
    }

    $name = if ($projectGodot -match '(?m)^config/name="(?<n>[^"]*)"') { $Matches.n } else { Split-Path $projectDir -Leaf }

    [pscustomobject]@{
        ProjectDir     = $projectDir
        IsCSharp       = $isCSharp
        Name           = ConvertTo-SafeName $name
        # The name as the project writes it: for what a person reads (the plan's title), where Name is a file-name slug.
        DisplayName    = $name
        Solution       = $sln
        GodotVersion   = $version
        # $null, or the minor the project names when the kit's own Godot stands in for it (Get-GodotFallback).
        GodotFallback  = $fallback
        # @(...): PowerShell unrolls one-item and empty arrays returned from functions.
        Runners        = @($selected)
        # -Runners content that left a test runner out: the history records it, so the Stop hook knows the run covered every
        # check but the game's tests.
        ContentRun     = [bool]$content
        # Every runner detection selects, so a run without -Filter is a full one (scope.full in the history).
        AllRunners     = [bool]$detected
        GoDotTestScene = $(if ($SkipRunners) { $null } else { Find-GoDotTestScene $projectDir })
        Presets        = @(Get-ExportPresets $projectDir)
        DotnetChannels = @(if ($isCSharp) { Get-DotnetChannels $projectDir $sln $version })
        DotnetTarget   = $(if ($isCSharp) { Get-GameDotnetTarget $projectDir } else { 0 })
    }
}
