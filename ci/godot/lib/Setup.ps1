# Installs the .NET SDK (when missing), the Godot .NET editor and, on request, export templates.
# Windows for local runs; Linux for GitHub runners and Claude Code cloud sessions; macOS for macOS and iOS exports.

# Whether a failed request was answered with 404.
function Test-NotFoundResponse($Exception) {
    return $Exception -is [Microsoft.PowerShell.Commands.HttpResponseException] -and [int]$Exception.Response.StatusCode -eq 404
}

function Save-Download([string]$Url, [string]$Destination) {
    Write-CiLog "Downloading $Url"
    $ProgressPreference = 'SilentlyContinue'   # the progress bar slows Invoke-WebRequest down a lot
    # On a fresh machine ~/.hyperdot does not exist yet, and .NET's installer is the first thing fetched into it.
    New-Item -ItemType Directory -Force (Split-Path -Parent $Destination) | Out-Null
    for ($attempt = 1; ; $attempt++) {
        try {
            # One partial file per process: two runs fetching the same file never write into each other.
            Invoke-WebRequest -Uri $Url -OutFile "$Destination.$PID.part" -MaximumRedirection 10
            Move-Item -Force -LiteralPath "$Destination.$PID.part" -Destination $Destination
            return
        } catch {
            # A file that is not there stays that way: only other failures are worth another attempt.
            if ($attempt -ge 4 -or (Test-NotFoundResponse $_.Exception)) { throw }
            Start-Sleep -Seconds ([math]::Pow(2, $attempt))
        }
    }
}

# Godot and its templates exist only behind this download. When it gives up, the failure is the network's or the
# server's, not the project's: its own code tells an agent to retry rather than change the game. A 404 is the opposite: the
# version asked for does not exist, and no retry finds it.
function Save-RequiredDownload([string]$Url, [string]$Destination) {
    try { Save-Download $Url $Destination }
    catch {
        if (Test-NotFoundResponse $_.Exception) {
            Stop-GodotCi "Godot publishes no such file: $Url (HTTP 404). Is there a Godot of that version for this system? It comes from -GodotVersion, else Godot.NET.Sdk in the .csproj, GODOT_VERSION or config/features in project.godot." 'unknown-godot-version'
        }
        Stop-GodotCi "Could not download $Url after 4 attempts ($($_.Exception.Message.TrimEnd("."))). Retry later or check the network; the project is not at fault." 'download-failed'
    }
}

# Godot publishes a SHA512-SUMS.txt beside each release (godot-builds). A download is compared with it before it is unpacked:
# HTTPS alone would trust whatever the server, a mirror or a proxy in the way hands over. A release without the file, or a
# file the sums do not list, is logged and used (older releases); a mismatch is never used.
$script:PublishedChecksums = @{}
function Get-PublishedChecksums([string]$BaseUrl) {
    if ($script:PublishedChecksums.ContainsKey($BaseUrl)) { return $script:PublishedChecksums[$BaseUrl] }
    $url = "$BaseUrl/SHA512-SUMS.txt"
    $ProgressPreference = 'SilentlyContinue'
    $sums = $null
    for ($attempt = 1; ; $attempt++) {
        try {
            $response = Invoke-WebRequest -Uri $url -MaximumRedirection 10 -SkipHttpErrorCheck
            if ($response.StatusCode -eq 404) { break }
            if ($response.StatusCode -ne 200) { throw "HTTP $($response.StatusCode)" }
            $text = if ($response.Content -is [byte[]]) { [System.Text.Encoding]::UTF8.GetString($response.Content) } else { [string]$response.Content }
            $sums = @{}
            foreach ($line in $text -split "`r?`n") {
                if ($line -match '^(?<hash>[0-9a-fA-F]{128})\s+\*?(?<name>\S.*?)\s*$') { $sums[$Matches['name']] = $Matches['hash'].ToLowerInvariant() }
            }
            if ($sums.Count -eq 0) { throw 'it lists no SHA-512 sums' }
            break
        } catch {
            if ($attempt -ge 4) { Stop-GodotCi "Could not read $url after 4 attempts ($($_.Exception.Message.TrimEnd("."))), so the download cannot be checked. Retry later or check the network; the project is not at fault." 'download-failed' }
            Start-Sleep -Seconds ([math]::Pow(2, $attempt))
        }
    }
    $script:PublishedChecksums[$BaseUrl] = $sums
    return $sums
}

function Confirm-DownloadChecksum([string]$BaseUrl, [string]$File, [string]$Path) {
    $sums = Get-PublishedChecksums $BaseUrl
    if ($null -eq $sums) { Write-CiLog "No SHA512-SUMS.txt is published at ${BaseUrl}: $File was not checked"; return }
    if (-not $sums.ContainsKey($File)) { Write-CiLog "SHA512-SUMS.txt at ${BaseUrl} does not list ${File}: it was not checked"; return }
    $actual = (Get-FileHash -Algorithm SHA512 -LiteralPath $Path).Hash.ToLowerInvariant()
    if ($actual -ne $sums[$File]) {
        Remove-Item -Force -LiteralPath $Path
        Stop-GodotCi "$File does not match the SHA-512 Godot publishes for it ($BaseUrl/SHA512-SUMS.txt lists $($sums[$File]); the download is $actual). The file was deleted. Retry, and report it if it happens again: it was altered on the way or is damaged." 'checksum-mismatch'
    }
    Write-CiLog "$File matches the SHA-512 Godot publishes"
}

# Two runs installing the same Godot at once (parallel jobs on one machine, two agent sessions) would share the zip, and
# one could start a half-extracted editor. An exclusive lock on a file serialises them; the system releases it when a
# run dies, so a crash never leaves it held. The wait is bounded by HYPERDOT_TIMEOUT, like any program the kit runs.
function Use-InstallLock([string]$Name, [scriptblock]$Body, [string]$Dir = (Get-ToolsDir)) {
    New-Item -ItemType Directory -Force $dir | Out-Null
    $path = Join-Path $dir "$Name.lock"
    $limit = Get-ProcessTimeout
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $waiting = $false
    while ($true) {
        try {
            $lock = [IO.File]::Open($path, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
            break
        } catch [IO.IOException] {
            if ($limit -gt 0 -and $watch.Elapsed.TotalSeconds -ge $limit) {
                Stop-GodotCi "Another run has been installing $Name for $([int]$watch.Elapsed.TotalSeconds) s ($path is locked). Wait for it to finish, or stop it, and retry." 'install-busy'
            }
            if (-not $waiting) { Write-CiLog "Waiting for another run installing $Name"; $waiting = $true }
            Start-Sleep -Milliseconds 500
        }
    }
    try { & $Body } finally { $lock.Dispose() }
}
function Expand-Zip([string]$Archive, [string]$Destination) {
    # ZipFile instead of Expand-Archive: it accepts any extension (.tpz) and is much faster on large files.
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    New-Item -ItemType Directory -Force $Destination | Out-Null
    [System.IO.Compression.ZipFile]::ExtractToDirectory($Archive, $Destination, $true)
}

# Where Install-DotnetSdk puts the .NET SDKs, and makes that .NET the one of this run and of what it starts.
function Get-KitDotnetRoot { return Join-Path (Get-ToolsDir) 'dotnet' }
function Use-KitDotnet {
    $env:DOTNET_ROOT = Get-KitDotnetRoot
    $env:PATH = "$env:DOTNET_ROOT$([IO.Path]::PathSeparator)$env:PATH"
}

# The versions of the SDKs a dotnet has, a preview's without its suffix; none when it is not there or cannot start (an
# interrupted install, a home folder shared with another processor).
function Get-DotnetSdkVersions([string]$Dotnet) {
    if (-not (Get-Command $Dotnet -CommandType Application -ErrorAction SilentlyContinue)) { return @() }
    try { $sdks = Invoke-ExternalBounded $Dotnet @('--list-sdks') } catch {
        # Not repaired here: dotnet-install.sh skips an SDK whose folder is there, and another run may be installing it right now.
        $fix = if ($Dotnet.StartsWith((Get-KitDotnetRoot))) { "; delete the folder $(Get-KitDotnetRoot) and run setup again" } else { '' }
        Write-CiLog "WARNING: $Dotnet does not start, so it counts as having no SDK$fix ($($_.Exception.Message))"
        return @()
    }
    if ($sdks.TimedOut) { Add-PartialStep '.NET SDK' 'dotnet --list-sdks' }
    return @(foreach ($line in $sdks.Lines) { if ("$line" -match '^(?<v>\d+\.\d+\.\d+)') { [version]$Matches.v } })
}
# OrNewer: a channel only for building (a csproj's newer netN.0, Get-DotnetChannels), which any newer SDK serves.
function Test-DotnetSdk([string]$Channel, [switch]$OrNewer) {
    $major = [int]$Channel.Split('.')[0]
    return @(Get-DotnetSdkVersions 'dotnet' | Where-Object { $_.Major -eq $major -or ($OrNewer -and $_.Major -gt $major) }).Count -gt 0
}
# The channels (Get-DotnetChannels: Godot's, then a newer one for building) that none of these SDKs serves.
function Get-MissingDotnetChannels([string[]]$Channels, [version[]]$Sdks) {
    return @(for ($i = 0; $i -lt $Channels.Count; $i++) {
            $major = [int]$Channels[$i].Split('.')[0]
            if (@($Sdks | Where-Object { $_.Major -eq $major -or ($i -gt 0 -and $_.Major -gt $major) }).Count -eq 0) { $Channels[$i] }
        })
}
function Get-KitDotnetSdks { return @(Get-DotnetSdkVersions (Join-Path (Get-KitDotnetRoot) ($IsWindows ? 'dotnet.exe' : 'dotnet'))) }
function Get-NewestSdk([version[]]$Sdks) { return @(@([version]'0.0.0') + @($Sdks) | Sort-Object -Descending)[0] }

# Whether the kit's .NET has the SDK that a global.json asks for: dotnet --version fails when it does not. It is read from the
# folder the kit runs in and those above it, as the build reads it.
function Test-KitDotnetVersion {
    $answer = Invoke-ExternalBounded (Join-Path (Get-KitDotnetRoot) ($IsWindows ? 'dotnet.exe' : 'dotnet')) @('--version')
    return $answer.TimedOut -or $answer.Code -eq 0
}

# The .NET of this run: the one on PATH, unless it lacks a channel and the one an earlier run of the kit installed, which is on
# nobody's PATH, has them all (#614). A kit's .NET stays out of it when it lacks a channel too, when its newest SDK is older than
# PATH's (an .slnx solution may need the newer one) and when it lacks the SDK a global.json asks for: the one on PATH may still
# do. Returns the channels the chosen one lacks.
function Select-Dotnet([string[]]$Channels) {
    $path = @(Get-DotnetSdkVersions 'dotnet')
    $missing = @(Get-MissingDotnetChannels $Channels $path)
    if ($missing.Count -eq 0) { return @() }
    $kit = @(Get-KitDotnetSdks)
    if (@(Get-MissingDotnetChannels $Channels $kit).Count -gt 0 -or (Get-NewestSdk $kit) -lt (Get-NewestSdk $path)) { return $missing }
    if ($path.Count -gt 0 -and -not (Test-KitDotnetVersion)) { return $missing }
    Use-KitDotnet
    Write-CiLog ".NET $($Channels -join ' and ') SDK: using the kit's own in $env:DOTNET_ROOT"
    return @()
}

function Assert-MayInstall([string]$What) {
    if (Test-NoInstall) { Stop-GodotCi "$What is not installed, and HYPERDOT_NO_INSTALL=1 keeps this run from downloading it" 'install-needed' }
}

# Under HYPERDOT_NO_INSTALL the packages a C# solution asks for are resolved from those on this machine alone, and the builds after
# it restore nothing (--no-restore). Without this a build would go by what the last restore found and pass with a package
# reference that was changed since. The MSBuild SDKs (Godot.NET.Sdk/4.8.0) are looked for by hand: MSBuild downloads those as it
# reads a project, whatever sources the restore is given.
function Restore-InstalledPackages([string]$Solution) {
    $packages = if ($env:NUGET_PACKAGES) { $env:NUGET_PACKAGES } else { Join-Path $HOME '.nuget/packages' }
    $sdks = [System.Collections.Generic.HashSet[string]]::new()
    $folder = Split-Path $Solution
    foreach ($file in @(Find-ProjectFiles -Root $folder -Filter '*.csproj') + @(Find-ProjectFiles -Root $folder -Filter 'Directory.Build.*')) {
        $text = [System.IO.File]::ReadAllText($file.FullName)
        # Sdk="Name/1.0", also several with semicolons; and <Sdk Name=... Version=.../> and <Import Sdk=... Version=.../>, in any order.
        foreach ($m in [regex]::Matches($text, 'Sdk\s*=\s*["''](?<s>[^"'']+/[^"'']+)["'']')) { foreach ($one in $m.Groups['s'].Value -split ';') { if ($one -match '/') { $null = $sdks.Add($one.Trim()) } } }
        foreach ($m in [regex]::Matches($text, '<(Sdk|Import)\s[^>]*>')) {
            if ($m.Value -match '\s(Name|Sdk)\s*=\s*["''](?<n>[^"''/]+)["'']') { $name = $Matches.n; if ($m.Value -match '\sVersion\s*=\s*["''](?<v>[^"'']+)["'']') { $null = $sdks.Add("$name/$($Matches.v)") } }
        }
    }
    for ($dir = [System.IO.DirectoryInfo]::new($folder); $dir; $dir = $dir.Parent) {
        $global = Join-Path $dir.FullName 'global.json'
        if (-not (Test-Path -LiteralPath $global)) { continue }
        if ([System.IO.File]::ReadAllText($global) -match '"msbuild-sdks"\s*:\s*\{(?<s>[^}]*)\}') {
            foreach ($m in [regex]::Matches($Matches.s, '"(?<n>[^"]+)"\s*:\s*"(?<v>[^"]+)"')) { $null = $sdks.Add("$($m.Groups['n'].Value)/$($m.Groups['v'].Value)") }
        }
        break
    }
    $absent = { param([string]$In) @($sdks | Where-Object { -not (Test-Path -LiteralPath (Join-Path $In $_.ToLowerInvariant())) }) }
    if (@(& $absent $packages).Count) {
        # A nuget.config can name another folder; dotnet reads it from the folder it runs in.
        $here = [Environment]::CurrentDirectory
        try {
            [Environment]::CurrentDirectory = $folder
            $said = Invoke-ExternalBounded 'dotnet' @('nuget', 'locals', 'global-packages', '--list')
        } finally { [Environment]::CurrentDirectory = $here }
        if ("$(@($said.Lines) -join "`n")" -match 'global-packages:\s*(?<p>\S[^\r\n]*)') { $packages = $Matches.p.Trim() }
        foreach ($sdk in @(& $absent $packages)) { Assert-MayInstall "The MSBuild SDK $sdk" }
    }
    $none = Join-Path ([System.IO.Path]::GetTempPath()) "hyperdot-no-source-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
    $log = [System.IO.Path]::GetTempFileName()
    New-Item -ItemType Directory -Force $none | Out-Null
    try {
        # Without a source NuGet takes a higher version than the one asked for when that is the one on the machine, with only a
        # warning (NU1601, NU1603): here an error. A project can add sources of its own, which --source leaves in.
        if ((Invoke-Logged dotnet @('restore', $Solution, '--source', $none, '-p:RestoreAdditionalProjectSources=', '-warnaserror:NU1601,NU1603') $log) -eq 0) { return }
        $missing = @(Get-Content -LiteralPath $log | ForEach-Object { if ($_ -match 'error (NU\d+: .+?)( No packages exist.*)?( \[.*\])?$') { $Matches[1] } } | Select-Object -Unique -First 3)
        # A project MSBuild cannot read is the build's to report.
        if (-not $missing -and @(Select-String -LiteralPath $log -Pattern 'error MSB\d+' -Quiet) -contains $true) { return }
        Assert-MayInstall "A package of $(Split-Path $Solution -Leaf)$(if ($missing) { " ($($missing -join '; '))" })"
    } finally { Remove-Item -LiteralPath $none, $log -Recurse -Force -ErrorAction SilentlyContinue }
}

# Installs what Select-Dotnet does not find. The kit's folder then gets every channel and the newest SDK on PATH as well, since a
# .NET sees only the SDKs and runtimes in its own folder. -DownloadOnly, for a Godot of the user's own, whose setup installed no
# .NET before: what cannot be downloaded is a warning, and nothing is installed with apt.
function Install-DotnetSdks([string[]]$Channels, [switch]$DownloadOnly) {
    $missing = @(Select-Dotnet $Channels)
    if ($missing.Count -eq 0) { return }
    Assert-MayInstall "The .NET $($missing -join ' and ') SDK"
    if ($IsWindows) {
        Stop-GodotCi ".NET $($missing[0]) SDK not found. Install it with: winget install Microsoft.DotNet.SDK.$($missing[0].Split('.')[0])"
    }
    $newest = Get-NewestSdk @(Get-DotnetSdkVersions 'dotnet')
    $kit = @(Get-KitDotnetSdks)
    $wanted = @(Get-MissingDotnetChannels $Channels $kit)
    # A channel's download is its newest SDK, so one of the same major or a later one brings what PATH has.
    if ((Get-NewestSdk $kit) -lt $newest -and @($wanted | Where-Object { [int]$_.Split('.')[0] -ge $newest.Major }).Count -eq 0) { $wanted += "$($newest.Major).$($newest.Minor)" }
    foreach ($channel in $wanted) { if (-not (Install-DotnetSdk $channel)) { break } }
    if (@(Get-DotnetSdkVersions 'dotnet').Count -gt 0 -and @(Get-KitDotnetSdks).Count -gt 0 -and -not (Test-KitDotnetVersion)) {
        Write-CiLog "WARNING: the kit's .NET in $(Get-KitDotnetRoot) lacks the SDK that global.json asks for; the dotnet on PATH is used, without .NET $($missing -join ' and ')"
        return
    }
    # The kit's .NET, when it has every channel, or what PATH lacks and nothing older; a download that failed may leave neither.
    $kit = @(Get-KitDotnetSdks)
    if (@(Get-MissingDotnetChannels $Channels $kit).Count -eq 0 -or
        ((Get-NewestSdk $kit) -ge $newest -and @(Get-MissingDotnetChannels $Channels $kit | Where-Object { $_ -in $missing }).Count -eq 0)) { Use-KitDotnet; return }
    if ($DownloadOnly) { Write-CiLog "WARNING: the .NET $($missing -join ' and ') SDK could not be downloaded; the dotnet on PATH, if any, is used"; return }
    if ($IsMacOS) { Stop-GodotCi ".NET $($missing[0]) SDK not found and dotnet-install.sh failed. Install it with: brew install --cask dotnet-sdk" }
    # Sandboxed sessions may block Microsoft's CDN but allow the distro mirror.
    foreach ($channel in $missing) {
        Write-CiLog "Microsoft's .NET download failed; installing dotnet-sdk-$channel with apt"
        # Spelled out rather than indexing an array: PowerShell unrolls a one-item array to a plain string.
        $useSudo = (& id -u) -ne '0'
        foreach ($arguments in @(@('update', '-qq'), @('install', '-y', '-qq', "dotnet-sdk-$channel"))) {
            if ($useSudo) { Invoke-Checked 'sudo' (@('apt-get') + $arguments) } else { Invoke-Checked 'apt-get' $arguments }
        }
    }
}

# Downloads one SDK into the kit's folder (Linux and macOS). Returns whether that worked.
function Install-DotnetSdk([string]$Channel) {
    try {
        $script = Join-Path (Get-ToolsDir) 'dotnet-install.sh'
        Save-Download 'https://dot.net/v1/dotnet-install.sh' $script
        # Invoke-Logged, not Invoke-Checked: a failure here must reach the apt fallback, not end the run.
        # On a Mac the SDK has the processor of the Godot that loads it: under Rosetta the script would see x86_64 and Get-GodotPaths arm64.
        $architecture = @(if ($IsMacOS) { '--architecture'; $(if ((Get-HostArch) -eq 'arm64') { 'arm64' } else { 'x64' }) })
        return (Invoke-Logged bash (@($script, '--channel', $Channel, '--install-dir', (Get-KitDotnetRoot), '--no-path') + $architecture)) -eq 0
    } catch {
        Write-CiLog "dotnet-install.sh failed: $($_.Exception.Message)"
        return $false
    }
}

# This machine as Get-GodotPaths names it: windows, linux or macos ('' for anything else), and x86_64 or arm64.
function Get-HostOs {
    if ($IsWindows) { return 'windows' }
    if ($IsLinux) { return 'linux' }
    if ($IsMacOS) { return 'macos' }
    return ''
}
function Get-HostArch {
    if ([System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture -eq 'Arm64') { return 'arm64' }
    return 'x86_64'
}

# Download names and install paths. C# projects need the .NET ("mono") build; GDScript projects get the
# standard build, which needs no .NET SDK and is smaller. -Os and -Arch default to this machine's (tests pass others).
function Get-GodotPaths([string]$Version, [string]$Release, [bool]$Mono = $true, [string]$Os = (Get-HostOs), [string]$Arch = (Get-HostArch)) {
    $tag = "$Version-$Release"
    $flavor = if ($Mono) { 'mono' } else { 'standard' }
    $toolsDir = Join-Path (Get-ToolsDir) "$tag-$flavor"
    if ($Os -eq 'windows') {
        # The _console build writes to stdout, which logs and log checks need.
        if ($Mono) {
            $package = "Godot_v${tag}_mono_win64"
            $bin = Join-Path $toolsDir "$package/Godot_v${tag}_mono_win64_console.exe"
        } else {
            $package = "Godot_v${tag}_win64.exe"
            $bin = Join-Path $toolsDir "Godot_v${tag}_win64_console.exe"
        }
        $appData = if ($env:APPDATA) { $env:APPDATA } else { Join-Path $HOME 'AppData/Roaming' }
        $templatesRoot = Join-Path $appData 'Godot/export_templates'
    } elseif ($Os -eq 'linux') {
        if ($Mono) {
            $package = "Godot_v${tag}_mono_linux_$Arch"
            $bin = Join-Path $toolsDir "$package/Godot_v${tag}_mono_linux.$Arch"
        } else {
            $package = "Godot_v${tag}_linux.$Arch"
            $bin = Join-Path $toolsDir $package
        }
        $dataHome = if ($env:XDG_DATA_HOME) { $env:XDG_DATA_HOME } else { Join-Path $HOME '.local/share' }
        $templatesRoot = Join-Path $dataHome 'godot/export_templates'
    } elseif ($Os -eq 'macos') {
        # Up to 4.7 one universal build for Intel and Apple Silicon; since 4.8 (its first beta) one per processor (#514). The zip
        # holds the app bundle (Godot_mono.app for .NET).
        $perProcessor = $Version -match '^(\d+)\.(\d+)' -and [version]"$($Matches[1]).$($Matches[2])" -ge [version]'4.8' -and -not ($Version -match '^4\.8(\.0)?$' -and $Release -like 'dev*')
        $macArch = if ($perProcessor) { $Arch } else { 'universal' }
        if ($Mono) {
            $package = "Godot_v${tag}_mono_macos.$macArch"
            $bin = Join-Path $toolsDir 'Godot_mono.app/Contents/MacOS/Godot'
        } else {
            $package = "Godot_v${tag}_macos.$macArch"
            $bin = Join-Path $toolsDir 'Godot.app/Contents/MacOS/Godot'
        }
        $templatesRoot = Join-Path $HOME 'Library/Application Support/Godot/export_templates'
    } else {
        Stop-GodotCi 'Only Windows, Linux and macOS are supported'
    }
    $monoSuffix = if ($Mono) { '_mono' } else { '' }
    [pscustomobject]@{
        Tag           = $tag
        ToolsDir      = $toolsDir
        Package       = $package
        Bin           = $bin
        TemplatesDir  = Join-Path $templatesRoot ("$Version.$Release" + $(if ($Mono) { '.mono' } else { '' }))
        TemplatesFile = "Godot_v$tag${monoSuffix}_export_templates.tpz"
        BaseUrl       = "https://github.com/godotengine/godot-builds/releases/download/$tag"
    }
}

# The template files Godot reads for a preset, in the templates folder (Godot 4's names), for the platforms whose names are
# certain: Windows Desktop and Linux. Others: none, and the export finds out.
function Get-ExportTemplateFiles($Preset) {
    $arch = 'x86_64'
    if ($Preset.Options -and $Preset.Options.ContainsKey('binary_format/architecture') -and "$($Preset.Options['binary_format/architecture'])") { $arch = "$($Preset.Options['binary_format/architecture'])" }
    switch -Regex ($Preset.Platform) {
        '^Windows Desktop$' { return @("windows_release_$arch.exe", "windows_debug_$arch.exe") }
        '^Linux' { return @("linux_release.$arch", "linux_debug.$arch") }
        default { return @() }
    }
}

# Full paths of the template files a preset needs that the templates folder lacks (empty when all are there).
function Get-MissingExportTemplates($Preset, [string]$TemplatesDir) {
    @(foreach ($name in Get-ExportTemplateFiles $Preset) { $path = Join-Path $TemplatesDir $name; if (-not (Test-Path -LiteralPath $path)) { $path } })
}

function Install-GodotTools {
    # DotnetChannels: the .NET SDKs the project needs (Get-DotnetChannels): its Godot's, then a csproj's newer one for
    # building only, which a newer SDK serves; by default the one its Godot asks for. DotnetTarget: the .NET major the game itself
    # targets (Get-GameDotnetTarget), which the runtime Godot runs on must reach.
    param([string]$Version, [string]$Release = 'stable', [switch]$Templates, [bool]$Mono = $true, [string[]]$DotnetChannels = @(), [int]$DotnetTarget = 0)

    if ($Mono) {
        if ($DotnetChannels.Count -eq 0) { $DotnetChannels = @(Get-GodotDotnetChannel $Version) }
        Install-DotnetSdks $DotnetChannels
        $null = Set-DotnetRollForward ([int](Get-GodotDotnetChannel $Version).Split('.')[0]) $DotnetTarget
    }
    $paths = Get-GodotPaths $Version $Release $Mono
    if (-not (Test-Path -LiteralPath $paths.Bin)) { Assert-MayInstall "Godot $($paths.Tag)" }
    if ($Templates -and -not (Test-Path -LiteralPath (Join-Path $paths.TemplatesDir 'version.txt'))) { Assert-MayInstall "The export templates of Godot $($paths.Tag)" }

    Use-InstallLock (Split-Path -Leaf $paths.ToolsDir) {
        if (Test-Path -LiteralPath $paths.Bin) {
            Write-CiLog "Godot $($paths.Tag) already installed"
        } else {
            $zip = Join-Path (Get-ToolsDir) "$($paths.Package).zip"
            New-Item -ItemType Directory -Force (Get-ToolsDir) | Out-Null
            Save-RequiredDownload "$($paths.BaseUrl)/$($paths.Package).zip" $zip
            Confirm-DownloadChecksum $paths.BaseUrl "$($paths.Package).zip" $zip
            # Unpacked beside the final folder and renamed into place, so a run killed halfway never leaves an editor
            # that looks installed. ditto keeps what an app bundle needs (symbolic links, permissions, its code
            # signature) and ZipFile does not.
            $partial = "$($paths.ToolsDir).$PID.part"
            if ($IsMacOS) {
                New-Item -ItemType Directory -Force $partial | Out-Null
                Invoke-Checked ditto @('-x', '-k', $zip, $partial)
            } else {
                Expand-Zip $zip $partial
            }
            Remove-Item -Force -LiteralPath $zip
            if (Test-Path -LiteralPath $paths.ToolsDir) { Remove-Item -Recurse -Force -LiteralPath $paths.ToolsDir }
            Move-Item -LiteralPath $partial -Destination $paths.ToolsDir
            if (-not (Test-Path -LiteralPath $paths.Bin)) {
                $found = @(Get-ChildItem -LiteralPath $paths.ToolsDir | ForEach-Object Name)
                Stop-GodotCi "$($paths.Package).zip has no $([System.IO.Path]::GetRelativePath($paths.ToolsDir, $paths.Bin)) (it holds: $($found -join ', '))"
            }
            if (-not $IsWindows) { Invoke-Checked chmod @('+x', $paths.Bin) }
        }

        if ($Templates) {
            if (Test-Path -LiteralPath (Join-Path $paths.TemplatesDir 'version.txt')) {
                Write-CiLog "Export templates already installed"
            } else {
                $tpz = Join-Path (Get-ToolsDir) $paths.TemplatesFile
                Save-RequiredDownload "$($paths.BaseUrl)/$($paths.TemplatesFile)" $tpz
                Confirm-DownloadChecksum $paths.BaseUrl $paths.TemplatesFile $tpz
                # The templates are in the user's home, the lock above in the tools folder: runs with tools folders of their own share these.
                Use-InstallLock (Split-Path -Leaf $paths.TemplatesDir) -Dir (Split-Path $paths.TemplatesDir) {
                    if (Test-Path -LiteralPath (Join-Path $paths.TemplatesDir 'version.txt')) { Write-CiLog 'Export templates already installed'; return }
                    # Unpacked beside the final folder and moved in file by file, version.txt last: a stopped install has no version.txt, so
                    # the next one starts over, and templates of the user's own in the folder stay.
                    $tmp = "$($paths.TemplatesDir).part"
                    if (Test-Path -LiteralPath $tmp) { Remove-Item -Recurse -Force -LiteralPath $tmp }
                    Expand-Zip $tpz $tmp
                    New-Item -ItemType Directory -Force $paths.TemplatesDir | Out-Null
                    $files = @(Get-ChildItem -LiteralPath (Join-Path $tmp 'templates') -Force | Sort-Object { $_.Name -eq 'version.txt' })
                    foreach ($file in $files) { Move-Item -Force -LiteralPath $file.FullName -Destination $paths.TemplatesDir }
                    Remove-Item -Recurse -Force -LiteralPath $tmp
                }
                Remove-Item -Force -LiteralPath $tpz
            }
        }
    }

    $env:GODOT_BIN = $paths.Bin
    $env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'
    $env:DOTNET_NOLOGO = '1'
    if ($env:GITHUB_ENV) {
        Add-Content -LiteralPath $env:GITHUB_ENV -Value "GODOT_BIN=$($paths.Bin)"
        # Marks GODOT_BIN as ours, so a later step for another project picks its own Godot build instead
        # of treating this one as a Godot the user chose.
        Add-Content -LiteralPath $env:GITHUB_ENV -Value 'HYPERDOT_INSTALLED=1'
        if ($env:DOTNET_ROOT) {
            Add-Content -LiteralPath $env:GITHUB_ENV -Value "DOTNET_ROOT=$env:DOTNET_ROOT"
            Add-Content -LiteralPath $env:GITHUB_PATH -Value $env:DOTNET_ROOT
        }
    }
    # The SDK version, and the rule that picks the runtime Godot's C# runs on (Set-DotnetRollForward).
    $dotnet = if ($Mono) { "  .NET: $(& dotnet --version)  DOTNET_ROLL_FORWARD=$env:DOTNET_ROLL_FORWARD" } else { '' }
    Write-CiLog "Godot: $(& $paths.Bin --version)$dotnet"
}

# Installs an addon from a Git tag into <project>/addons. Idempotent.
#   gut@v9.6.1, gdunit4@v6.2.1, or owner/repo@ref:addons/<name>
function Install-Addon([string]$ProjectDir, [string]$Spec) {
    if ($Spec -notmatch '^(?<name>[^@]+)@(?<ref>.+)$') { Stop-GodotCi "Addon '$Spec' needs a version, e.g. gut@v9.6.1" }
    $name = $Matches.name; $ref = $Matches.ref
    switch -Regex ($name) {
        '^gut$' { $repo = 'bitwes/Gut'; $addon = 'addons/gut' }
        '^gdunit4$' { $repo = 'godot-gdunit-labs/gdUnit4'; $addon = 'addons/gdUnit4' }
        '/' {
            if ($ref -notmatch '^(?<r>[^:]+):(?<a>.+)$') { Stop-GodotCi "Custom addon '$Spec' must look like owner/repo@ref:addons/<name>" }
            $repo = $name; $ref = $Matches.r; $addon = $Matches.a
        }
        default { Stop-GodotCi "Unknown addon '$name' (use owner/repo@ref:addons/<name>)" }
    }
    $dest = Join-Path $ProjectDir $addon
    $stamp = Join-Path $dest '.hyperdot-version'
    if ((Test-Path -LiteralPath $stamp) -and (Get-Content -LiteralPath $stamp -Raw).Trim() -eq "$repo@$ref") {
        Write-CiLog "$addon already at $repo@$ref"
        return
    }
    Assert-MayInstall "$repo@$ref"
    Write-CiLog "Installing $repo@$ref -> $dest"
    $tmp = Join-Path ([IO.Path]::GetTempPath()) "godot-addon-$([guid]::NewGuid())"
    Invoke-Checked git @('-c', 'advice.detachedHead=false', 'clone', '-q', '--depth', '1', '--branch', $ref,
        '--filter=blob:none', '--sparse', "https://github.com/$repo.git", $tmp)
    Invoke-Checked git @('-C', $tmp, 'sparse-checkout', 'set', $addon)
    if (-not (Test-Path -LiteralPath (Join-Path $tmp $addon))) { Stop-GodotCi "$repo@$ref has no $addon folder" }
    # -LiteralPath throughout: a project path with [ or ] is a wildcard to -Path, which then removes nothing and the copy
    # below nests the new add-on inside the old one.
    if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Recurse -Force }
    New-Item -ItemType Directory -Force (Split-Path $dest) | Out-Null
    Copy-Item -Recurse -LiteralPath (Join-Path $tmp $addon) -Destination $dest
    Set-Content -LiteralPath $stamp -Value "$repo@$ref"
    Remove-Item -LiteralPath $tmp -Recurse -Force
}

# GUT release that matches the Godot minor version.
function Get-GutTag([string]$GodotVersion) {
    switch -Regex ($GodotVersion) {
        # No GUT release for Godot 4.8 yet: 4.7's v9.7.1 runs the kit's GUT suites on 4.8 (stand-in, verified 2026-12-11).
        '^4\.8' { 'v9.7.1' } '^4\.7' { 'v9.7.1' } '^4\.6' { 'v9.6.1' } '^4\.5' { 'v9.5.0' } '^4\.4' { 'v9.4.0' }
        default { Stop-GodotCi "No known GUT release for Godot $GodotVersion; commit addons/gut yourself" }
    }
}

# The major.minor of the user's own GODOT_BIN, '' when there is none or it does not answer. The GUT the kit installs must
# run on the Godot that will run the tests, not on the one the project was saved by (#731: a 4.2 GODOT_BIN got the GUT of
# the kit's 4.8, which does not compile on 4.2, and test hung until the time limit). Never throws: a GODOT_BIN that does
# not answer leaves the caller with the version it already had. On Windows a GODOT_BIN that is not the _console.exe build
# prints nothing to stdout, so it reads as no answer too; doctor warns about that build.
function Get-OwnGodotBinMinor {
    if (-not (Test-OwnGodotBin)) { return '' }
    $answer = Invoke-ExternalBounded $env:GODOT_BIN @('--version')
    if ($answer.TimedOut) { return '' }
    $reported = ($answer.Lines | Select-Object -Last 1) -as [string]
    if ($reported -and $reported -match '^(\d+\.\d+)') { return $Matches[1] }
    return ''
}
