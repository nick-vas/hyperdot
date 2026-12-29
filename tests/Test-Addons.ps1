#!/usr/bin/env pwsh
# Self-test of doctor's add-on checks (lib/Addons.ps1), on a project made in a temporary folder: which GDExtension
# library each export preset's builds get, by Godot's own rule (measured on 4.7.2: every tag of a key must be a feature,
# the most tags wins), relative paths and multi-line dependencies, editor-only and excluded extensions, Godot version
# limits; and add-on mistakes: the Godot Jolt extension on 4.4+, an add-on's autoload the game uses but project.godot
# lacks, test add-ons shipped, and Debug Draw 3D forced on. No Godot needed.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
foreach ($lib in 'Common', 'Detect', 'Doctor', 'Addons', 'Assets') { . (Join-Path $root "ci/godot/lib/$lib.ps1") }
$failures = [System.Collections.Generic.List[string]]::new()
function Assert-True([bool]$Condition, [string]$What) {
    if ($Condition) { Write-Host "ok     $What" } else { Write-Host "FAILED $What" -ForegroundColor Red; $failures.Add($What) }
}
function New-Preset([string]$Name, [string]$Platform, [string]$Custom = '', [string]$Exclude = '', [hashtable]$Options = @{}) {
    [pscustomobject]@{ Name = $Name; Platform = $Platform; CustomFeatures = $Custom; ExcludeFilter = $Exclude; Options = $Options }
}
# The files Update-AddonStatus.ps1 looks up for an entry of the status list.
function New-SourceFiles($Addon) {
    $files = @{ $Addon.entrySymbolSource = "entry_symbol = `"$($Addon.entrySymbol)`"" }
    foreach ($item in @(if ($Addon.PSObject.Properties['noLibraryNeeded']) { $Addon.noLibraryNeeded })) { $files[$item.source] = 'extends EditorExportPlugin' }
    return $files
}
function Get-Messages($Problems) { @($Problems | ForEach-Object { "$($_.Status) $($_.Message)" }) -join "`n" }

# Feature sets as Godot 4.7.2 printed them.
$web = @(Get-ExportFeatureSets (New-Preset 'Web' 'Web'))
Assert-True ($web.Count -eq 2 -and $web[0].Features.Contains('nothreads') -and $web[0].Features.Contains('web_noextensions') -and $web[0].Features.Contains('template_release')) 'Web defaults to nothreads, without extensions'
$android = @(Get-ExportFeatureSets (New-Preset 'Android' 'Android' -Options @{ 'architectures/armeabi-v7a' = 'true'; 'architectures/arm64-v8a' = 'true' }))
Assert-True ($android.Count -eq 4 -and (@($android | ForEach-Object Arch | Sort-Object -Unique) -join ',') -eq 'arm32,arm64') 'Android gets one set per enabled architecture and build'
Assert-True (@(Get-ExportFeatureSets (New-Preset 'Android' 'Android')).Count -eq 2) 'Android defaults to arm64 only'
$mac = @(Get-ExportFeatureSets (New-Preset 'Mac' 'macOS'))
Assert-True ($mac.Count -eq 4 -and $mac[0].Features.Contains('universal')) 'a macOS universal export looks up x86_64 and arm64'

$dir = Join-Path ([System.IO.Path]::GetTempPath()) "addons-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
try {
    foreach ($d in 'addons/native/libs/web', 'addons/native/libs/linux', 'addons/vcs', 'addons/dm', 'addons/gut', 'addons/debug_draw_3d', 'addons/old', 'addons/new', 'scripts') {
        New-Item -ItemType Directory -Force (Join-Path $dir $d) | Out-Null
    }
    Set-Content -LiteralPath (Join-Path $dir 'project.godot') "config_version=5`n`n[application]`n`nconfig/name=`"Addons`"`n"
    foreach ($f in 'libs/linux/native.release.so', 'libs/linux/native.debug.so', 'libs/linux/native.tagged.so', 'libs/web/native.release.wasm', 'libs/linux/dep_a.so') {
        Set-Content -LiteralPath (Join-Path $dir "addons/native/$f") 'fake'
    }
    # Relative paths, a key that only a custom feature picks, release-only Web keys, a multi-line dependency with one file missing.
    Set-Content -LiteralPath (Join-Path $dir 'addons/native/native.gdextension') @'
[configuration]

entry_symbol = "native_init"
compatibility_minimum = 4.5

[libraries]

linux.debug.x86_64 = "libs/linux/native.debug.so"
linux.release.x86_64 = "libs/linux/native.release.so"
linux.template_release.x86_64.demo = "libs/linux/native.tagged.so"
linux.release.arm64 = "libs/linux/native.arm64.so"
web.release.wasm32.nothreads = "libs/web/native.release.wasm"
android.release.arm64 = "res://addons/native/libs/android/native.arm64.so"

[dependencies]

linux.release.x86_64 = {
"libs/linux/dep_a.so": "",
"libs/linux/dep_b.so": ""
}
'@
    $linux = New-Preset 'Linux' 'Linux'
    $problems = @(Get-GdextensionProblems $dir @($linux) '4.7.2')
    $text = Get-Messages $problems
    Assert-True ($text -notmatch 'native\.release\.so|native\.debug\.so|dep_a') "relative paths that exist are found: $text"
    Assert-True ($text -match 'FAIL .*\[dependencies\] linux\.release\.x86_64 names libs/linux/dep_b\.so') 'a missing file in a multi-line dependency fails'
    $tagged = @(Get-GdextensionProblems $dir @(New-Preset 'Demo' 'Linux' -Custom 'demo') '4.7.2')
    Assert-True (@($tagged | Where-Object Message -match 'native\.tagged|has no library').Count -eq 0) "a custom feature picks the key with more tags: $(Get-Messages $tagged)"
    $arm = @(Get-GdextensionProblems $dir @(New-Preset 'LinuxArm' 'Linux' -Options @{ 'binary_format/architecture' = 'arm64' }) '4.7.2')
    Assert-True ((Get-Messages $arm) -match "FAIL .*linux\.release\.arm64 = libs/linux/native\.arm64\.so, which does not exist" -and (Get-Messages $arm) -match "WARN .*no library for export preset 'LinuxArm' \(debug\)") "arm64: a missing release file fails, no debug key warns: $(Get-Messages $arm)"
    $webProblems = @(Get-GdextensionProblems $dir @(New-Preset 'Web' 'Web') '4.7.2')
    Assert-True ($webProblems.Count -eq 1 -and $webProblems[0].Status -eq 'WARN' -and $webProblems[0].Message -match '\(debug\)') "release-only Web keys: the debug build warns, release passes: $(Get-Messages $webProblems)"
    $threads = @(Get-GdextensionProblems $dir @(New-Preset 'WebThreads' 'Web' -Options @{ 'variant/thread_support' = 'true' }) '4.7.2')
    Assert-True (@($threads | Where-Object { $_.Status -eq 'FAIL' -and $_.Message -match '\(release\)' }).Count -eq 1) 'a threads Web export does not fit a nothreads key and fails'
    $two = @(Get-GdextensionProblems $dir @(New-Preset 'Android' 'Android' -Options @{ 'architectures/armeabi-v7a' = 'true' }) '4.7.2')
    Assert-True ((Get-Messages $two) -match "FAIL .*no library for export preset 'Android' \(release, arm32\)" -and (Get-Messages $two) -match "FAIL .*android\.release\.arm64 = res://") "Android names the architecture with no key: $(Get-Messages $two)"
    $excluded = @(Get-GdextensionProblems $dir @(New-Preset 'Excl' 'Web' -Exclude 'addons/native/*') '4.7.2')
    Assert-True ($excluded.Count -eq 0) 'a preset that excludes the add-on is not checked'
    Assert-True (@(Get-GdextensionProblems $dir @($linux) '4.4').Where({ $_.Message -match 'needs Godot 4\.5 or later' }).Count -eq 1) 'an unquoted compatibility_minimum above the engine fails'

    # Editor-only, and version limits.
    Set-Content -LiteralPath (Join-Path $dir 'addons/vcs/vcs.gdextension') "[configuration]`n`nentry_symbol = `"vcs_init`"`ncompatibility_minimum = `"4.3`"`n`n[libraries]`n`nlinux.editor.x86_64 = `"lib/vcs.so`"`n"
    Set-Content -LiteralPath (Join-Path $dir 'addons/old/old.gdextension') "[configuration]`n`nentry_symbol = `"old_init`"`ncompatibility_minimum = `"4.3`"`ncompatibility_maximum = `"4.6`"`n"
    Set-Content -LiteralPath (Join-Path $dir 'addons/new/new.gdextension') "[configuration]`n`nentry_symbol = `"new_init`"`ncompatibility_maximum = `"4.7`"`n"
    $moreProblems = @(Get-GdextensionProblems $dir @($linux) '4.7.2')
    $more = Get-Messages $moreProblems
    $editorOnly = @($moreProblems | Where-Object Message -match 'vcs\.gdextension is an editor-only extension')
    Assert-True ($editorOnly.Count -eq 1 -and $editorOnly[0].Status -eq 'WARN' -and $editorOnly[0].Fix -match 'addons/vcs/\*') 'an editor-only extension in an export warns, naming the folder to exclude'
    Assert-True ($more -match 'FAIL res://addons/old/old\.gdextension supports Godot up to 4\.6') 'a maximum below the engine fails'
    Assert-True ($more -notmatch 'new\.gdextension supports' -and $more -match 'FAIL res://addons/new/new\.gdextension has no compatibility_minimum') 'a maximum of 4.7 includes 4.7.2; a missing minimum fails'
    $vcsExcluded = Get-Messages @(Get-GdextensionProblems $dir @(New-Preset 'L' 'Linux' -Exclude 'addons/vcs/*') '4.7.2')
    Assert-True ($vcsExcluded -notmatch 'editor-only') 'an excluded editor-only extension is fine'

    # Add-on problems.
    Set-Content -LiteralPath (Join-Path $dir 'addons/dm/plugin.gd') "@tool`nextends EditorPlugin`nconst SINGLETON_NAME := `"DialogueManager`"`nfunc _enable_plugin():`n`tadd_autoload_singleton(SINGLETON_NAME, `"res://addons/dm/dialogue_manager.gd`")`n`tadd_autoload_singleton(`"DialogueUnused`", `"res://addons/dm/x.gd`")`n"
    Set-Content -LiteralPath (Join-Path $dir 'scripts/npc.gd') "extends Node`nfunc talk():`n`tDialogueManager.show_dialogue_balloon(load(`"res://intro.dialogue`"))`n"
    $godot = "config_version=5`n`n[physics]`n`n3d/physics_engine=`"Jolt Physics (Extension)`"`n"
    $addon = Get-Messages @(Get-AddonProblems $dir $godot @(New-Preset 'Release' 'Linux' -Custom 'forced_dd3d'; New-Preset 'Clean' 'Linux' -Exclude 'test/*, addons/gut/*') '4.7.2')
    Assert-True ($addon -match 'WARN The project uses the Godot Jolt extension') 'the Godot Jolt extension on 4.7 warns'
    Assert-True ($addon -match 'WARN The game uses DialogueManager, an autoload that res://addons/dm/plugin\.gd registers') 'an add-on autoload the game uses but project.godot lacks warns (through a constant)'
    Assert-True ($addon -notmatch 'DialogueUnused') 'an autoload the game does not use is not reported'
    Assert-True ($addon -match "WARN Export preset 'Release' ships addons/gut" -and $addon -notmatch "'Clean' ships") 'GUT in an export warns unless excluded'
    Assert-True ($addon -match "WARN Export preset 'Release' sets forced_dd3d" -and $addon -notmatch "'Clean' sets forced_dd3d") 'forced_dd3d in a preset warns'
    $clean = Get-Messages @(Get-AddonProblems $dir "config_version=5`n`n[autoload]`n`nDialogueManager=`"*res://addons/dm/dialogue_manager.gd`"`n`n[physics]`n`n3d/physics_engine=`"Jolt Physics`"`n" @() '4.7.2')
    Assert-True ($clean -notmatch 'Jolt|DialogueManager') "the built-in Jolt and a registered autoload pass: $clean"
    Assert-True ((Get-Messages @(Get-AddonProblems $dir $godot @() '4.3')) -notmatch 'Jolt') 'the Jolt extension on 4.3 is fine'

    # End to end: doctor reports them and fails on the release library.
    Set-Content -LiteralPath (Join-Path $dir 'export_presets.cfg') "[preset.0]`n`nname=`"Web`"`nplatform=`"Web`"`nrunnable=true`ncustom_features=`"`"`nexport_filter=`"all_resources`"`ninclude_filter=`"`"`nexclude_filter=`"addons/gut/*`"`nexport_path=`"build/web/index.html`"`n`n[preset.0.options]`n`nvariant/thread_support=true`n"
    & git -C $dir init -q
    $json = & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') doctor -Project $dir -Json 2>$null | Out-String | ConvertFrom-Json
    $messages = @($json.checks | ForEach-Object { "$($_.status) $($_.message)" }) -join "`n"
    Assert-True ($json.ok -eq $false -and $messages -match "FAIL res://addons/native/native\.gdextension has no library for export preset 'Web' \(release\)") "doctor fails on a release build with no library: $(($messages -split "`n" | Select-String 'gdextension|addons') -join ' | ')"
} finally {
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
}

# Add-ons with a known status (ci/godot/addons-status.json), in a project of their own: found by folder in any letter
# case, or renamed by their .gdextension's file name and entry_symbol; a Godot range only warns outside it.
$known = Join-Path ([System.IO.Path]::GetTempPath()) "addons-known-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
try {
    foreach ($d in 'addons/perfbullets', 'addons/godot-steam-audio', 'addons/py', 'addons/other') { New-Item -ItemType Directory -Force (Join-Path $known $d) | Out-Null }
    Set-Content -LiteralPath (Join-Path $known 'addons/py/python.gdextension') "[configuration]`n`nentry_symbol = `"initialize_pythonscript`"`ncompatibility_minimum = `"4.7.0`"`n"
    # The same file name with another entry_symbol is someone else's extension.
    Set-Content -LiteralPath (Join-Path $known 'addons/other/python.gdextension') "[configuration]`n`nentry_symbol = `"other_init`"`ncompatibility_minimum = `"4.5`"`n"
    $statusList = Get-Content -LiteralPath (Join-Path $root 'ci/godot/addons-status.json') -Raw | ConvertFrom-Json
    Assert-True (@($statusList.addons | Where-Object { -not ($_.id -and $_.repo -and $_.folders -and $_.gdextension -and $_.entrySymbol -and $_.entrySymbolSource -and $_.why -and $_.fix -and $_.head -match '^[0-9a-f]{40}$' -and $_.confirmed) }).Count -eq 0) 'every status entry names its repository, folders, file, entry_symbol, source, reason, fix, commit and how it was confirmed'
    $knownProblems = @(Get-AddonProblems $known "config_version=5`n" @() '4.7.2')
    $knownText = Get-Messages $knownProblems
    Assert-True ($knownText -match 'WARN res://addons/perfbullets is Godot-PerfBullets \(Moonzel/Godot-PerfBullets\), not made for this Godot: .*works with Godot 4\.1 and 4\.2.* It supports Godot up to 4\.2, and the project uses 4\.7\.2') "PerfBullets is found by its folder in another case, outside its Godot range: $knownText"
    Assert-True ($knownText -match 'WARN res://addons/godot-steam-audio is godot-steam-audio \(stechyo/godot-steam-audio\), no longer maintained: archived') 'godot-steam-audio warns as archived'
    Assert-True ($knownText -match 'WARN res://addons/py/python\.gdextension is py4godot' -and @($knownProblems | Where-Object Message -match 'addons/other').Count -eq 0) 'a renamed py4godot is found by file name and entry_symbol, another extension with its file name is not'
    Assert-True ((Get-Messages @(Get-AddonProblems $known "config_version=5`n" @() '4.2.2')) -notmatch 'PerfBullets') 'PerfBullets on Godot 4.2 is within its range'
    # Godot Jolt: the folder alone warns; with the extension's physics engine set, the setting's warning (which names the
    # folder) is the only Jolt line.
    New-Item -ItemType Directory -Force (Join-Path $known 'addons/godot-jolt') | Out-Null
    $joltFolder = Get-Messages @(Get-AddonProblems $known "config_version=5`n" @() '4.7.2')
    Assert-True ($joltFolder -match 'WARN res://addons/godot-jolt is Godot Jolt \(godot-jolt/godot-jolt\), superseded by the engine') "addons/godot-jolt on 4.7 warns from the list: $joltFolder"
    $joltBoth = @(Get-AddonProblems $known "config_version=5`n`n[physics]`n`n3d/physics_engine=`"Jolt Physics (Extension)`"`n" @() '4.7.2')
    Assert-True (@($joltBoth | Where-Object Message -match 'Jolt').Count -eq 1) "with the extension's physics engine set, one Jolt line: $(Get-Messages $joltBoth)"
    Assert-True ((Get-Messages @(Get-AddonProblems $known "config_version=5`n" @() '4.6.1')) -notmatch 'Godot Jolt') 'Godot Jolt on 4.6 is within its range'

    # An add-on listed as usable: no warning, and no failure on a platform that needs no library, in any folder; other
    # platforms, and another extension with its file name, are still checked. Its libraries are empty stand-ins.
    New-Item -ItemType Directory -Force (Join-Path $known 'cheetah/addons/purr/bin'), (Join-Path $known 'cheetah/addons/fake') | Out-Null
    $cheetah = Join-Path $known 'cheetah'
    Set-Content -LiteralPath (Join-Path $cheetah 'project.godot') "config_version=5`n"
    Set-Content -LiteralPath (Join-Path $cheetah 'addons/purr/bin/purr_godot.linux.x86_64.so') ''
    $purr = "[configuration]`n`nentry_symbol = `"purr_godot_init`"`ncompatibility_minimum = `"4.4`"`n`n[libraries]`n`nlinux.x86_64 = `"res://addons/purr/bin/purr_godot.linux.x86_64.so`"`n"
    Set-Content -LiteralPath (Join-Path $cheetah 'addons/purr/purr.gdextension') $purr
    $onWeb = @(Get-GdextensionProblems $cheetah @(New-Preset 'Web' 'Web') '4.8.0')
    Assert-True ($onWeb.Count -eq 1 -and $onWeb[0].Status -eq 'INFO' -and $onWeb[0].Message -match "export preset 'Web', and needs none there: .*WebAssembly" -and $onWeb[0].Fix -notmatch '(?i)or exclude') "Cheetah on the Web is INFO, and is not to be excluded: $(Get-Messages $onWeb)"
    Assert-True (@(Get-GdextensionProblems $cheetah @(New-Preset 'Linux' 'Linux') '4.8.0').Count -eq 0) 'Cheetah on Linux has its library'
    $onArm = Get-Messages @(Get-GdextensionProblems $cheetah @(New-Preset 'Arm' 'Linux' -Options @{ 'binary_format/architecture' = 'arm64' }) '4.8.0')
    Assert-True ($onArm -match "FAIL .*no library for export preset 'Arm' \(release\)") "a platform it has no library for still fails: $onArm"
    Assert-True (@(Get-GdextensionProblems $cheetah @(New-Preset 'Arm' 'Linux' -Options @{ 'binary_format/architecture' = 'arm64' }) '4.8.0' | Where-Object Fix -match 'or exclude').Count -eq 0) 'and nobody is told to exclude it there either'
    $left = @(Get-GdextensionProblems $cheetah @(New-Preset 'Web' 'Web' '' 'addons/purr/*') '4.8.0')
    Assert-True ($left.Count -eq 1 -and $left[0].Status -eq 'WARN' -and $left[0].Message -match "preset 'Web' excludes addons/purr") "a Web preset that leaves it out is a warning: $(Get-Messages $left)"
    Assert-True (@(Get-AddonProblems $cheetah "config_version=5`n" @() '4.8.0').Count -eq 0) 'an add-on listed as usable is not warned about'
    Set-Content -LiteralPath (Join-Path $cheetah 'export_presets.cfg') "[preset.0]`n`nname=`"Web`"`nplatform=`"Web`"`nrunnable=true`ncustom_features=`"`"`nexport_filter=`"all_resources`"`ninclude_filter=`"`"`nexclude_filter=`"`"`nexport_path=`"build/web/index.html`"`n`n[preset.0.options]`n`nvariant/thread_support=false`n"
    $doctored = & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') doctor -Project $cheetah -Json 2>$null | Out-String | ConvertFrom-Json
    $purrChecks = @($doctored.checks | Where-Object message -match 'purr\.gdextension')
    Assert-True ($purrChecks.Count -ge 1 -and @($purrChecks | Where-Object status -in 'FAIL', 'WARN').Count -eq 0) "doctor passes Cheetah with a Web preset: $(@($purrChecks | ForEach-Object { "$($_.status) $($_.message)" }) -join ' | ')"
    Set-Content -LiteralPath (Join-Path $cheetah 'addons/fake/purr.gdextension') $purr.Replace('purr_godot_init', 'other_init')
    Assert-True ((Get-Messages @(Get-GdextensionProblems $cheetah @(New-Preset 'Web' 'Web') '4.8.0')) -match "FAIL res://addons/fake/purr\.gdextension has no library") 'another extension with its file name still fails on the Web'

    # The canary's refresh (Update-AddonStatus.ps1) on a copy of the list, with made-up repositories (-Source).
    $copyRoot = Join-Path $known 'kit'
    New-Item -ItemType Directory -Force (Join-Path $copyRoot 'ci/godot') | Out-Null
    Copy-Item -LiteralPath (Join-Path $root 'ci/godot/addons-status.json') -Destination (Join-Path $copyRoot 'ci/godot/addons-status.json')
    $source = @{}
    foreach ($a in $statusList.addons) { $source[$a.repo] = @{ head = $a.head; archived = $a.archived; files = (New-SourceFiles $a) } }
    # The newest release's zip of each add-on with a releaseZip record: the right folder and file inside, in the recorded place.
    $zipDir = Join-Path $known 'zips'
    New-Item -ItemType Directory -Force $zipDir | Out-Null
    function New-TestZip([string]$Name, [string[]]$Entries) {
        $zipPath = Join-Path $zipDir $Name
        $stream = [System.IO.File]::Create($zipPath)
        $zip = [System.IO.Compression.ZipArchive]::new($stream, [System.IO.Compression.ZipArchiveMode]::Create)
        foreach ($e in $Entries) { $entry = $zip.CreateEntry($e); $w = [System.IO.StreamWriter]::new($entry.Open()); $w.Write('x'); $w.Dispose() }
        $zip.Dispose(); $stream.Dispose()
        return $zipPath
    }
    function New-ReleaseSource($Addon, [string]$Tag, [string]$Folder, [string]$Prefix, [bool]$Gdextension = $true, [string]$Label = 'good') {
        $rz = $Addon.releaseZip
        $inside = "$Prefix$Folder"
        $entries = @("$inside/LICENSE.txt")
        if ($Gdextension) { $entries += "$inside/$($Addon.gdextension)" }
        return @{ tag = $Tag; assets = @{ ($rz.asset.Replace('{tag}', $Tag)) = (New-TestZip "$Label-$($Addon.id)-$Tag.zip" $entries) } }
    }
    foreach ($a in $statusList.addons) {
        if ($a.PSObject.Properties['releaseZip']) { $source[$a.repo].release = New-ReleaseSource $a $a.releaseZip.tag $a.folders[0] $a.releaseZip.prefix }
    }
    Assert-True (@($statusList.addons | Where-Object { $_.PSObject.Properties['releaseZip'] }).Count -ge 3) 'the list records the release zip of Godot Jolt, godot-steam-audio and py4godot'
    $source['godot-jolt/godot-jolt'].archived = $true
    $source['stechyo/godot-steam-audio'].archived = $false
    $source['Moonzel/Godot-PerfBullets'].head = 'c' * 40
    $source['niklas2902/py4godot'].files = @{}
    $source['PurrNet/Cheetah-Godot'].head = 'd' * 40   # moves often, and needs no person for it, with a release or without
    $source['PurrNet/Cheetah-Godot'].release = @{ tag = 'v1'; assets = @{ 'x.zip' = $null } }
    $sourceFile = Join-Path $known 'source.json'
    $source | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $sourceFile
    $tool = Join-Path $root 'ci/godot/tools/Update-AddonStatus.ps1'
    $r = & pwsh -NoProfile -NonInteractive -File $tool -Root $copyRoot -Source $sourceFile -Apply -Json | Out-String | ConvertFrom-Json
    $updates = @($r.updates | ForEach-Object { "$($_.id).$($_.field)" } | Sort-Object)
    Assert-True (($updates -join ',') -eq 'godot-jolt.archived,godot-perfbullets.head,godot-steam-audio.archived,purrnet-cheetah.head') "head and archived changes are found: $($updates -join ',')"
    $reviewIds = @($r.review | ForEach-Object id | Sort-Object)
    Assert-True (($reviewIds -join ',') -eq 'godot-perfbullets,godot-steam-audio,py4godot') "a new commit on a warned add-on, an unarchived one and a missing entry_symbol file need a person: $($reviewIds -join ',')"
    $written = Get-Content -LiteralPath (Join-Path $copyRoot 'ci/godot/addons-status.json') -Raw | ConvertFrom-Json
    $perf = @($written.addons | Where-Object id -eq 'godot-perfbullets')[0]
    $jolt = @($written.addons | Where-Object id -eq 'godot-jolt')[0]
    Assert-True ($perf.head -eq ('c' * 40) -and $jolt.archived -eq $true -and $perf.status -eq 'unsupported' -and @($r.changed) -contains 'ci/godot/addons-status.json') '-Apply writes head and archived, and leaves the status to a person'
    $again = & pwsh -NoProfile -NonInteractive -File $tool -Root $copyRoot -Source $sourceFile -Apply -Json | Out-String | ConvertFrom-Json
    Assert-True (@($r.notes).Count -eq 0 -and ($updates -join ',') -notmatch 'releaseZip') "release zips with the recorded folder, file and tag change nothing and raise no note: $(@($r.notes) -join '; ')"
    Assert-True (@($again.updates).Count -eq 0 -and @($again.changed).Count -eq 0 -and (@($again.review | ForEach-Object id) -join ',') -eq 'py4godot') "a second run changes nothing; only the missing file is still reported: $(@($again.review | ForEach-Object id) -join ',')"

    $source['PurrNet/Cheetah-Godot'].files.Remove('addons/purr/build/purr_export.gd')
    $source | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $sourceFile
    $noWeb = & pwsh -NoProfile -NonInteractive -File $tool -Root $copyRoot -Source $sourceFile -Json | Out-String | ConvertFrom-Json
    Assert-True (@($noWeb.review | Where-Object { $_.id -eq 'purrnet-cheetah' -and $_.message -match 'purr_export\.gd is gone .*needs no library on Web' }).Count -eq 1) "the file that makes a library unnecessary is gone: a person looks: $(@($noWeb.review | ForEach-Object message) -join ' | ')"

    # The zip check: a wrong folder, a missing .gdextension, a download that fails, a new tag with a good zip, a folder under
    # another prefix, and a repository with a release and no record. Each on a fresh copy of the list.
    $zipCopy = Join-Path $known 'kit-zip'
    New-Item -ItemType Directory -Force (Join-Path $zipCopy 'ci/godot') | Out-Null
    Copy-Item -LiteralPath (Join-Path $root 'ci/godot/addons-status.json') -Destination (Join-Path $zipCopy 'ci/godot/addons-status.json')
    $byId = @{}; foreach ($a in $statusList.addons) { $byId[$a.id] = $a }
    $zs = @{}
    foreach ($a in $statusList.addons) { $zs[$a.repo] = @{ head = $a.head; archived = $a.archived; files = (New-SourceFiles $a) } }
    # Godot Jolt: the folder is named another way in the zip (the add-on would be missed by doctor).
    $zs['godot-jolt/godot-jolt'].release = New-ReleaseSource $byId['godot-jolt'] 'v0.16.0-stable' 'addons/godot_jolt' ''
    # godot-steam-audio: a new tag, with the folder under a wrapper folder.
    $zs['stechyo/godot-steam-audio'].release = New-ReleaseSource $byId['godot-steam-audio'] '0.3.2' 'addons/godot-steam-audio' 'pkg/'
    # py4godot: the folder is there and its .gdextension is not; PerfBullets has a release now.
    $zs['niklas2902/py4godot'].release = New-ReleaseSource $byId['py4godot'] '4.7-alpha21' 'addons/py4godot' 'install_dir/' $false 'nofile'
    $zs['Moonzel/Godot-PerfBullets'].release = @{ tag = 'v1'; assets = @{ 'x.zip' = $null } }
    $zsFile = Join-Path $known 'zs.json'
    $zs | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $zsFile
    $z = & pwsh -NoProfile -NonInteractive -File $tool -Root $zipCopy -Source $zsFile -Apply -Json | Out-String | ConvertFrom-Json
    $zMessages = @($z.review | ForEach-Object { "$($_.id): $($_.message)" })
    Assert-True (@($zMessages | Where-Object { $_ -match '^godot-jolt: .*godot-jolt_v0\.16\.0-stable\.zip.*no addons/godot-jolt/ folder \(addons/ in it: godot_jolt\)' }).Count -eq 1) "a zip with another folder name is reported with the folders it has: $($zMessages -join ' | ')"
    Assert-True (@($zMessages | Where-Object { $_ -match '^py4godot: .*no file named python\.gdextension' }).Count -eq 1) "a folder without the .gdextension is reported: $($zMessages -join ' | ')"
    Assert-True (@($zMessages | Where-Object { $_ -match '^godot-perfbullets: .*has a release \(v1\).*no releaseZip' }).Count -eq 1) "a repository that now has a release and no record is reported: $($zMessages -join ' | ')"
    Assert-True (@($zMessages | Where-Object { $_ -match '^godot-steam-audio: ' }).Count -eq 0) "a new tag whose zip matches needs no person: $($zMessages -join ' | ')"
    $zUpdates = @($z.updates | ForEach-Object { "$($_.id).$($_.field)=$($_.new)" } | Sort-Object)
    Assert-True (($zUpdates -join ',') -eq 'godot-steam-audio.releaseZip.prefix=pkg/,godot-steam-audio.releaseZip.tag=0.3.2') "a new tag and a new prefix are proposed and nothing else: $($zUpdates -join ',')"
    $zWritten = Get-Content -LiteralPath (Join-Path $zipCopy 'ci/godot/addons-status.json') -Raw | ConvertFrom-Json
    $zSteam = @($zWritten.addons | Where-Object id -eq 'godot-steam-audio')[0]
    $zJolt = @($zWritten.addons | Where-Object id -eq 'godot-jolt')[0]
    Assert-True ($zSteam.releaseZip.tag -eq '0.3.2' -and $zSteam.releaseZip.prefix -eq 'pkg/' -and $zSteam.releaseZip.checked -match '^\d{4}-\d\d-\d\d$' -and $zJolt.releaseZip.tag -eq 'v0.16.0-stable' -and $zJolt.folders[0] -eq 'addons/godot-jolt') '-Apply writes the tag, prefix and date of a good zip, and leaves a mismatched entry (the folders) to a person'
    Assert-True (@($z.notes).Count -eq 0) "no zip is read for an entry with no record: $(@($z.notes) -join '; ')"
    # A download that fails is a note; the entry is left as it was, and the run still succeeds.
    $zs['godot-jolt/godot-jolt'].release = @{ tag = 'v0.99.0-stable'; assets = @{ 'godot-jolt_v0.99.0-stable.zip' = $null } }
    $zs | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $zsFile
    $zf = & pwsh -NoProfile -NonInteractive -File $tool -Root $zipCopy -Source $zsFile -Json | Out-String | ConvertFrom-Json
    Assert-True (@($zf.notes | Where-Object { $_ -match '^godot-jolt: the newest release of godot-jolt/godot-jolt could not be checked \(the download of godot-jolt_v0\.99\.0-stable\.zip failed' }).Count -eq 1 -and @($zf.updates | Where-Object id -eq 'godot-jolt').Count -eq 0) "an unreachable download is a note and changes nothing: $(@($zf.notes) -join ' | ')"

    # The real path against a stand-in server on 127.0.0.1: the API's archived and releases answers, the zip downloaded to a
    # temporary folder and listed (a new tag, so the record moves), another repository's API answering 403 (a note, the entry
    # left as it was), and nothing left behind in the temporary folder.
    $goodZip = [System.IO.File]::ReadAllBytes((New-TestZip 'served.zip' @('addons/godot-jolt/', 'addons/godot-jolt/godot-jolt.gdextension')))
    $probe = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, 0)
    $probe.Start(); $port = $probe.LocalEndpoint.Port; $probe.Stop()
    $server = Start-ThreadJob -ArgumentList $port, $goodZip -ScriptBlock {
        param($Port, $ZipBytes)
        $listener = [System.Net.HttpListener]::new()
        $listener.Prefixes.Add("http://127.0.0.1:$Port/")
        $listener.Start()
        try {
            while ($true) {
                $context = $listener.GetContext()
                $path = $context.Request.Url.AbsolutePath
                $reply = switch ($path) {
                    '/repos/godot-jolt/godot-jolt' { @(200, 'application/json', [System.Text.Encoding]::UTF8.GetBytes('{"archived": true}')) }
                    '/repos/godot-jolt/godot-jolt/releases' { @(200, 'application/json', [System.Text.Encoding]::UTF8.GetBytes('[{"tag_name": "v0.17.0-stable", "assets": [{"name": "godot-jolt_v0.17.0-stable.zip", "size": 200, "browser_download_url": "http://127.0.0.1:1/never-used.zip"}]}]')) }
                    '/godot-jolt/godot-jolt/releases/download/v0.17.0-stable/godot-jolt_v0.17.0-stable.zip' { @(200, 'application/zip', $ZipBytes) }
                    '/repos/Moonzel/Godot-PerfBullets' { @(200, 'application/json', [System.Text.Encoding]::UTF8.GetBytes('{"archived": false}')) }
                    '/repos/Moonzel/Godot-PerfBullets/releases' { @(200, 'application/json', [System.Text.Encoding]::UTF8.GetBytes('[]')) }
                    '/stop' { $null }
                    default { @(403, 'application/json', [System.Text.Encoding]::UTF8.GetBytes('{"message": "rate limit exceeded"}')) }
                }
                if ($null -eq $reply) { $context.Response.Close(); break }
                $context.Response.StatusCode = $reply[0]; $context.Response.ContentType = $reply[1]
                $context.Response.OutputStream.Write($reply[2], 0, $reply[2].Length); $context.Response.Close()
            }
        } finally { $listener.Stop() }
    }
    $httpCopy = Join-Path $known 'kit-http'
    New-Item -ItemType Directory -Force (Join-Path $httpCopy 'ci/godot') | Out-Null
    Copy-Item -LiteralPath (Join-Path $root 'ci/godot/addons-status.json') -Destination (Join-Path $httpCopy 'ci/godot/addons-status.json')
    $hs = @{}
    foreach ($a in $statusList.addons) { $hs[$a.repo] = @{ head = $a.head; archived = $a.archived; files = (New-SourceFiles $a) } }
    $hs['godot-jolt/godot-jolt'].api = $true
    $hs['stechyo/godot-steam-audio'].api = $true
    $hs['Moonzel/Godot-PerfBullets'].api = $true
    $hsFile = Join-Path $known 'hs.json'
    $hs | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $hsFile
    $tempBefore = @(Get-ChildItem -LiteralPath ([System.IO.Path]::GetTempPath()) -Directory -Filter 'addon-zip-*' | ForEach-Object Name)
    $env:NO_PROXY = '127.0.0.1,localhost'; $env:no_proxy = '127.0.0.1,localhost'
    try {
        $h = & pwsh -NoProfile -NonInteractive -File $tool -Root $httpCopy -Source $hsFile -ApiBase "http://127.0.0.1:$port" -DownloadBase "http://127.0.0.1:$port" -Apply -Json | Out-String | ConvertFrom-Json
    } finally {
        try { Invoke-RestMethod "http://127.0.0.1:$port/stop" -NoProxy -TimeoutSec 5 | Out-Null } catch { Write-Host "stop: $($_.Exception.Message)" }
        Remove-Item Env:NO_PROXY, Env:no_proxy -ErrorAction SilentlyContinue
        Receive-Job $server -Wait -AutoRemoveJob -ErrorAction SilentlyContinue | Out-Null
    }
    $hUpdates = @($h.updates | ForEach-Object { "$($_.id).$($_.field)=$($_.new)" } | Sort-Object)
    Assert-True (($hUpdates -join ',') -eq 'godot-jolt.archived=True,godot-jolt.releaseZip.tag=v0.17.0-stable') "archived and the new tag are read from the stand-in API and its zip: $($hUpdates -join ',')"
    Assert-True (@($h.notes | Where-Object { $_ -match '^godot-steam-audio: GitHub''s API could not be read for archived' }).Count -eq 1 -and @($h.notes | Where-Object { $_ -match '^godot-steam-audio: the newest release of stechyo/godot-steam-audio could not be checked' }).Count -eq 1) "an API that answers 403 is a note for archived and for the release, not a failure: $(@($h.notes) -join ' | ')"
    Assert-True (@($h.notes | Where-Object { $_ -match '^godot-perfbullets' }).Count -eq 0 -and @($h.review | Where-Object { $_.id -eq 'godot-perfbullets' }).Count -eq 0) "a repository whose API lists no release ([]) has none, with no note: $(@($h.notes) -join ' | ')"
    $tempAfter = @(Get-ChildItem -LiteralPath ([System.IO.Path]::GetTempPath()) -Directory -Filter 'addon-zip-*' | ForEach-Object Name)
    Assert-True (@($tempAfter | Where-Object { $tempBefore -notcontains $_ }).Count -eq 0) 'the downloaded zip is deleted'
} finally {
    Remove-Item -LiteralPath $known -Recurse -Force -ErrorAction SilentlyContinue
}

# Checks that read the machine and the project's own files (field test M1, M2, M3, D10).
$wave = Join-Path ([System.IO.Path]::GetTempPath()) "wave3-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
try {
    $hostOs = if ($IsWindows) { 'windows' } elseif ($IsMacOS) { 'macos' } else { 'linux' }
    $otherOs = if ($hostOs -eq 'windows') { 'linux' } else { 'windows' }
    New-Item -ItemType Directory -Force (Join-Path $wave 'addons/native/bin') | Out-Null
    Set-Content -LiteralPath (Join-Path $wave 'project.godot') "config_version=5`n"
    $ext = Join-Path $wave 'addons/native/native.gdextension'
    $keys = @($hostOs, 'linux', 'windows', 'macos' | Select-Object -Unique)
    # The library key lists every platform, so it fits whichever machine runs this test; the file is what is missing.
    Set-Content -LiteralPath $ext (@("[configuration]", 'entry_symbol = "native_init"', 'compatibility_minimum = 4.5', '', '[libraries]', '') + @(foreach ($os in $keys) { "$os.debug = `"bin/native-$os.lib`"" }))
    $host1 = @(Get-GdextensionHostProblems $wave)
    Assert-True ($host1.Count -eq 1 -and $host1[0].Status -eq 'FAIL' -and $host1[0].Message -match 'which does not exist') "a library missing on this machine fails: $(Get-Messages $host1)"
    foreach ($os in $keys) { Set-Content -LiteralPath (Join-Path $wave "addons/native/bin/native-$os.lib") 'fake' }
    Assert-True (@(Get-GdextensionHostProblems $wave).Count -eq 0) 'the library on disk passes'
    Set-Content -LiteralPath $ext "[configuration]`nentry_symbol = `"native_init`"`ncompatibility_minimum = 4.5`n`n[libraries]`n`n$otherOs.debug = `"bin/native-$otherOs.lib`"`n"
    $host2 = @(Get-GdextensionHostProblems $wave)
    Assert-True ($host2.Count -eq 1 -and $host2[0].Status -eq 'WARN' -and $host2[0].Message -match 'no library for this machine') "an extension without a library for this OS warns: $(Get-Messages $host2)"

    $cs = Join-Path $wave 'cs'
    New-Item -ItemType Directory -Force (Join-Path $cs 'addons/imgui') | Out-Null
    Set-Content -LiteralPath (Join-Path $cs 'addons/imgui/Thing.cs') 'class Thing {}'
    $csProblem = Get-CsWithoutProjectProblem $cs $false
    Assert-True ($csProblem -and $csProblem.Status -eq 'WARN' -and $csProblem.Message -match '1 C# file\(s\), the first res://addons/imgui/Thing\.cs') "C# files with no project warn: $($csProblem.Message)"
    Assert-True ($null -eq (Get-CsWithoutProjectProblem $cs $true)) 'C# files with a project are fine'
    Assert-True ($null -eq (Get-CsWithoutProjectProblem (Join-Path $wave 'addons') $false)) 'no C# files, nothing to say'

    $suites = Join-Path $wave 'suites'
    New-Item -ItemType Directory -Force $suites | Out-Null
    Set-Content -LiteralPath (Join-Path $suites 'A.cs') "using GdUnit4;`n[TestSuite]`npublic static class StaticTests { }`n"
    Set-Content -LiteralPath (Join-Path $suites 'B.cs') "[TestSuite]`npublic class GoodTests { }`n"
    $staticProblem = Get-StaticTestSuiteProblem $suites
    Assert-True ($staticProblem -and $staticProblem.Status -eq 'WARN' -and $staticProblem.Message -match '1 \[TestSuite\] class\(es\) are static \(StaticTests\)') "a static [TestSuite] class warns and a normal one does not: $($staticProblem.Message)"
    # An XML doc comment between the attribute and the class (CSharpTemplate's ENetTests) still counts.
    Set-Content -LiteralPath (Join-Path $suites 'C.cs') "[TestSuite]`n/// <summary>`n/// Integration tests.`n/// </summary>`npublic static class DocTests { }`n"
    $docProblem = Get-StaticTestSuiteProblem $suites
    Assert-True ($docProblem -and $docProblem.Message -match '2 \[TestSuite\] class\(es\) are static') "a doc comment between [TestSuite] and static class is seen: $($docProblem.Message)"
    Remove-Item -LiteralPath (Join-Path $suites 'C.cs')
    Remove-Item -LiteralPath (Join-Path $suites 'A.cs')
    Assert-True ($null -eq (Get-StaticTestSuiteProblem $suites)) 'only normal test classes: nothing to say'

    $mismatch = Get-SdkPinProblem '<Project Sdk="Godot.NET.Sdk/4.6.2">' '4.7.2' 'Game.csproj'
    Assert-True ($mismatch -and $mismatch.Status -eq 'WARN' -and $mismatch.Message -match '4\.6\.2') 'a Godot.NET.Sdk pin of another minor warns'
    $patch = Get-SdkPinProblem '<Project Sdk="Godot.NET.Sdk/4.7.0">' '4.7.2' 'Game.csproj'
    Assert-True ($patch -and $patch.Status -eq 'INFO' -and $patch.Message -match 'rewrites the pin') 'a pin of another patch says the editor rewrites it'
    Assert-True ($null -eq (Get-SdkPinProblem '<Project Sdk="Godot.NET.Sdk/4.7.2">' '4.7.2' 'Game.csproj') -and $null -eq (Get-SdkPinProblem '<Project Sdk="Godot.NET.Sdk/4.7">' '4.7.2' 'Game.csproj')) 'the matching pin, or one with only a minor, is quiet'
    Assert-True ($null -eq (Get-SdkPinProblem '<Project Sdk="Godot.NET.Sdk/4.8.0">' '4.8' 'Game.csproj')) 'a 4.8.0 pin on Godot 4.8 (the 4.8-stable build) is quiet'
    $minorEngine = Get-SdkPinProblem '<Project Sdk="Godot.NET.Sdk/4.8.1">' '4.8' 'Game.csproj'
    Assert-True ($minorEngine -and $minorEngine.Status -eq 'INFO') 'a 4.8.1 pin on Godot 4.8 still says the editor rewrites it'

    $net8 = Get-SdkFrameworkProblem "<Project Sdk=`"Godot.NET.Sdk/4.8.0`">`n<PropertyGroup><TargetFramework>net8.0</TargetFramework></PropertyGroup>" 'Game.csproj'
    Assert-True ($net8 -and $net8.Status -eq 'FAIL' -and $net8.Message -match 'targets net8\.0, but Godot\.NET\.Sdk/4\.8\.0 needs net10\.0' -and $net8.Fix -match 'net10\.0') "Godot.NET.Sdk 4.8 on net8.0 fails: $($net8.Message)"
    $multi = Get-SdkFrameworkProblem '<Project Sdk="Godot.NET.Sdk/4.8"><TargetFrameworks>net10.0;net9.0</TargetFrameworks>' 'Game.csproj'
    Assert-True ($multi -and $multi.Message -match 'targets net9\.0,') 'each framework of TargetFrameworks is checked'
    $android = Get-SdkFrameworkProblem "<Project Sdk=`"Godot.NET.Sdk/4.8.0`"><TargetFramework>net10.0</TargetFramework>`n<TargetFramework Condition=`" '`$(GodotTargetPlatform)' == 'android' `">net9.0</TargetFramework>" 'Game.csproj'
    Assert-True ($android -and $android.Message -match 'targets net9\.0,') "4.7's Android condition (net9.0) fails on 4.8: $($android.Message)"
    Assert-True ($null -eq (Get-SdkFrameworkProblem '<Project Sdk="Godot.NET.Sdk/4.8.0"><TargetFramework>net10.0</TargetFramework>' 'Game.csproj') -and
        $null -eq (Get-SdkFrameworkProblem '<Project Sdk="Godot.NET.Sdk/4.7.2"><TargetFramework>net8.0</TargetFramework>' 'Game.csproj') -and
        $null -eq (Get-SdkFrameworkProblem '<Project Sdk="Microsoft.NET.Sdk"><TargetFramework>net8.0</TargetFramework>' 'Core.csproj')) 'net10.0 on 4.8, net8.0 on 4.7 and a plain library are quiet'
    Assert-True ($null -eq (Get-SdkFrameworkProblem "<Project Sdk=`"Godot.NET.Sdk/4.8.0`"><TargetFramework>net10.0</TargetFramework>`n<!-- was: <TargetFramework>net8.0</TargetFramework> -->" 'Game.csproj')) 'a commented-out framework is not read'
    $majors = Get-CsprojDotnetMajors "<TargetFrameworks>net10.0; net8.0</TargetFrameworks><TargetFramework Condition=`"x`">net9.0</TargetFramework><!-- <TargetFramework>net6.0</TargetFramework> -->"
    $plain = Get-CsprojDotnetMajors "<TargetFramework>net8.0</TargetFramework><TargetFramework Condition=`"x`">net9.0</TargetFramework><PropertyGroup Condition=`"y`"><TargetFramework>net11.0</TargetFramework></PropertyGroup><PropertyGroup Condition=`"z`" /><PropertyGroup><TargetFramework>net10.0</TargetFramework></PropertyGroup><Choose><When Condition=`"w`"><PropertyGroup><TargetFramework>net12.0</TargetFramework></PropertyGroup></When></Choose>" -Unconditioned
    Assert-True (($majors -join ',') -eq '8,9,10' -and ($plain -join ',') -eq '8,10' -and @(Get-CsprojDotnetMajors '<Project />').Count -eq 0) "a csproj's .NET majors, conditions included unless -Unconditioned, comments not: $($majors -join ','); $($plain -join ',')"

    $world = Join-Path $wave 'world'
    New-Item -ItemType Directory -Force (Join-Path $world 'actors') | Out-Null
    Set-Content -LiteralPath (Join-Path $world 'actors/door.gd') "extends Node3D`n`nfunc _enter_world() -> void:`n`tpass`n"
    Set-Content -LiteralPath (Join-Path $world 'ok.gd') "extends Node3D`n`nfunc _notification(what):`n`tif what == NOTIFICATION_ENTER_WORLD: pass`n"
    $on48 = Get-WorldCallbackProblem $world '4.8.0'
    Assert-True ($on48 -and $on48.Status -eq 'FAIL' -and $on48.Message -match 'actors/door\.gd never run' -and $on48.Fix -match 'NOTIFICATION_ENTER_WORLD') "an _enter_world override fails on 4.8: $($on48.Message)"
    $on47 = Get-WorldCallbackProblem $world '4.7.2'
    Assert-True ($on47 -and $on47.Status -eq 'WARN' -and $on47.Message -match 'stop running on Godot 4\.8') 'on 4.7 it warns before the upgrade'
    Remove-Item -LiteralPath (Join-Path $world 'actors/door.gd')
    Assert-True ($null -eq (Get-WorldCallbackProblem $world '4.8.0')) 'the notification form is quiet'
    # Only a 3D node's: through class_name and res:// parents; a 2D or plain node's own method of that name is quiet.
    Set-Content -LiteralPath (Join-Path $world 'actors/base.gd') "class_name ActorBase extends CharacterBody3D`n"
    Set-Content -LiteralPath (Join-Path $world 'actors/enemy.gd') "extends ActorBase`n`nfunc _exit_world():`n`tpass`n"
    Set-Content -LiteralPath (Join-Path $world 'actors/boss.gd') "extends `"res://actors/enemy.gd`"`n`nfunc _enter_world():`n`tpass`n"
    Set-Content -LiteralPath (Join-Path $world 'hud.gd') "extends Control`n`nfunc _enter_world():`n`tpass`n"
    Set-Content -LiteralPath (Join-Path $world 'map.gd') "class_name Map`nextends Node2D`n`nfunc _enter_world(name: String):`n`tpass`n"
    Set-Content -LiteralPath (Join-Path $world 'helper.gd') "func _exit_world():`n`tpass`n"
    $chain = Get-WorldCallbackProblem $world '4.8.0'
    Assert-True ($chain -and $chain.Message -match 'actors/boss\.gd, actors/enemy\.gd never run' -and $chain.Message -notmatch 'hud|map|helper') "a 3D node's override is found through class_name and res:// parents, a 2D, UI or plain script's is not: $($chain.Message)"
    foreach ($file in 'actors/base.gd', 'actors/enemy.gd', 'actors/boss.gd') { Remove-Item -LiteralPath (Join-Path $world $file) }
    Assert-True ($null -eq (Get-WorldCallbackProblem $world '4.8.0')) 'methods of that name on 2D, UI and plain scripts are quiet'
    # Parents in add-ons (a class_name, a res:// path), a path relative to the script's folder, and a Node3D without the
    # suffix; an add-on's own override is its author's, not reported.
    New-Item -ItemType Directory -Force (Join-Path $world 'addons/ctl'), (Join-Path $world 'level') | Out-Null
    Set-Content -LiteralPath (Join-Path $world 'addons/ctl/controller.gd') "class_name CharacterController`nextends CharacterBody3D`n`nfunc _enter_world():`n`tpass`n"
    Set-Content -LiteralPath (Join-Path $world 'level/a.gd') "extends CharacterController`n`nfunc _enter_world():`n`tpass`n"
    Set-Content -LiteralPath (Join-Path $world 'level/b.gd') "extends `"res://addons/ctl/controller.gd`"`n`nfunc _exit_world():`n`tpass`n"
    Set-Content -LiteralPath (Join-Path $world 'level/base.gd') "extends Node3D`n"
    Set-Content -LiteralPath (Join-Path $world 'level/c.gd') "extends `"base.gd`"`n`nfunc _exit_world():`n`tpass`n"
    Set-Content -LiteralPath (Join-Path $world 'level/grid.gd') "extends GridMap`n`nfunc _enter_world():`n`tpass`n"
    $wide = Get-WorldCallbackProblem $world '4.8.0'
    Assert-True ($wide -and $wide.Message -match 'level/a\.gd, level/b\.gd, level/c\.gd and 1 more never run' -and $wide.Message -notmatch 'addons') "add-on, relative and GridMap parents are followed, an add-on's own override is not reported: $($wide.Message)"
    Remove-Item -LiteralPath (Join-Path $world 'level'), (Join-Path $world 'addons') -Recurse

    $ci = Join-Path $wave 'ci/.github/workflows'
    New-Item -ItemType Directory -Force $ci | Out-Null
    Set-Content -LiteralPath (Join-Path $ci 'build.yml.disabled') "jobs:`n  t:`n    steps:`n      - with:`n          godot-version: '4.6'`n"
    Set-Content -LiteralPath (Join-Path $ci 'ok.yml') "jobs:`n  t:`n    steps:`n      - with:`n          godot-version: 4.7.2`n"
    # A project in a subfolder: the repository root's workflows count too.
    $repo = Join-Path $wave 'repo'
    New-Item -ItemType Directory -Force (Join-Path $repo 'Template'), (Join-Path $repo '.github/workflows') | Out-Null
    Set-Content -LiteralPath (Join-Path $repo '.github/workflows/old.yml.disabled') "jobs:`n  t:`n    steps:`n      - with:`n          godot-version: '4.6'`n"
    git -C $repo init -q 2>&1 | Out-Null
    $rootCi = @(Get-CiVersionProblems (Join-Path $repo 'Template') '4.7.2')
    Assert-True ($rootCi.Count -eq 1 -and $rootCi[0].Message -match 'old\.yml\.disabled') "a workflow at the repository root is read for a project in a subfolder: $(Get-Messages $rootCi)"
    $ciProblems = @(Get-CiVersionProblems (Join-Path $wave 'ci') '4.7.2')
    Assert-True ($ciProblems.Count -eq 1 -and $ciProblems[0].Message -match 'build\.yml\.disabled \(disabled\) pins godot-version 4\.6') "a workflow pinning another minor warns, a matching one does not: $(Get-Messages $ciProblems)"
} finally {
    Remove-Item -LiteralPath $wave -Recurse -Force -ErrorAction SilentlyContinue
}

# Licences: an add-on with code and no licence file is a gap, wherever it sits; the kit's own template, a game's own add-on
# with its entry, test and editor add-ons and a folder without code are not.
$lic = Join-Path ([System.IO.Path]::GetTempPath()) "addons-lic-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
try {
    foreach ($f in 'addons/bare/plugin.gd', 'addons/ours/tool.gd', 'addons/ours_listed/tool.gd', 'addons/empty/readme.txt', 'addons/gut/gut.gd',
        'addons/asset_placer/plugin.gd', 'physics-lib/physics.gdextension', 'physics-lib/lib/physics.so', 'scripts/game.gd', 'root.gdextension') {
        New-Item -ItemType Directory -Force (Split-Path (Join-Path $lic $f)) | Out-Null
        Set-Content -LiteralPath (Join-Path $lic $f) 'x'
    }
    Copy-Item -Recurse (Join-Path $root 'ci/godot/templates/addons/hyperdot_report_pins') (Join-Path $lic 'addons/hyperdot_report_pins')
    Copy-Item -Recurse (Join-Path $root 'addons/hyperdot_dock') (Join-Path $lic 'addons/hyperdot_dock')
    Set-Content -LiteralPath (Join-Path $lic 'project.godot') "config_version=5`n"
    Set-Content -LiteralPath (Join-Path $lic 'assets.json') '{ "assets": [ { "path": "addons/ours_listed/**", "source": "own", "licence": "own" } ] }'
    $gaps = @(Get-AddonLicenceGaps $lic)
    Assert-True (($gaps.Addon -join ',') -eq 'addons/bare,addons/ours,physics-lib') "add-ons with code and no licence file are gaps, also outside addons/: $($gaps.Addon -join ',')"
    Assert-True (@($gaps | Where-Object LicenceFile).Count -eq 0 -and $gaps[1].Entry -eq '{"path":"addons/ours/**","source":"own","licence":"own"}') "the entry for a game's own add-on is ready to paste: $($gaps.Entry -join ' ')"
    Set-Content -LiteralPath (Join-Path $lic 'physics-lib/LICENSE') "MIT License`n`nCopyright (c) 2021 Someone`n`nPermission is hereby granted, free of charge, to any person"
    Assert-True (@(Get-AddonLicenceGaps $lic | Where-Object { $_.Addon -eq 'physics-lib' -and $_.Licence -eq 'MIT' -and $_.Entry -match '"licenceFile":"physics-lib/LICENSE"' }).Count -eq 1) 'with its licence copied in, the full entry is offered'
    foreach ($f in 'addons/vend/a/a.gd', 'addons/vend/a/LICENSE', 'addons/vend/b/LICENSE', 'addons/public/p.gd', 'addons/public/UNLICENSE', 'native/deep/n.gdextension', 'spdx/deep/n.gdextension', 'spdx/LICENSES/MIT.txt', 'native/MIT-LICENSE.txt', 'addons/reuse/r.gd', 'addons/reuse/LICENSES/MIT.txt', 'addons/screen/my_license.gd') {
        New-Item -ItemType Directory -Force (Split-Path (Join-Path $lic $f)) | Out-Null
        Set-Content -LiteralPath (Join-Path $lic $f) 'x'
    }
    if (-not $IsWindows) { [void][System.IO.Directory]::CreateSymbolicLink("$lic/linked", "$lic/physics-lib") }
    $more = @{}; foreach ($gap in @(Get-AddonLicenceGaps $lic)) { $more[$gap.Addon] = $gap }
    Assert-True (($more['addons/vend'].Elsewhere -join ',') -eq 'addons/vend/a/LICENSE,addons/vend/b/LICENSE' -and ($more['native/deep'].Elsewhere -join ',') -eq 'native/MIT-LICENSE.txt' -and ($more['spdx/deep'].Elsewhere -join ',') -eq 'spdx/LICENSES/MIT.txt') 'a licence below or above the folder is named, not called missing'
    Assert-True (($more['addons/reuse'].Elsewhere -join ',') -eq 'addons/reuse/LICENSES/MIT.txt' -and $more['addons/screen'].LicenceFile -eq '') 'a file in LICENSES/ is a licence, a script named after one is not'
    Assert-True ($more['addons/public'].LicenceFile -eq 'addons/public/UNLICENSE' -and -not $more.ContainsKey('linked')) 'UNLICENSE counts, and a linked folder is not reported a second time'
    Set-Content -LiteralPath (Join-Path $lic 'export_presets.cfg') "[preset.0]`n`nname=`"Linux`"`nplatform=`"Linux`"`nrunnable=true`ncustom_features=`"`"`nexport_filter=`"all_resources`"`ninclude_filter=`"`"`nexclude_filter=`"addons/gut/*`"`nexport_path=`"build/game.x86_64`"`n`n[preset.0.options]`n"
    $doc = & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') doctor -Project $lic -Json 2>$null | Out-String | ConvertFrom-Json
    $bare = @($doc.checks | Where-Object { $_.message -match '^addons/bare has no licence file' })
    Assert-True ($bare.Count -eq 1 -and $bare[0].status -eq 'WARN' -and $bare[0].fix -match "Someone else's: copy" -and $bare[0].fix -match 'Your own: add') "doctor says what to do for someone else's add-on and for your own: $($bare.fix)"
    $ships = @($doc.checks | Where-Object { $_.message -match 'addons/(asset_placer|hyperdot_dock|gut)\b' -and $_.message -match 'Linux' })
    Assert-True ($ships.Count -eq 2 -and $ships[0].message -match 'asset_placer' -and $ships[1].message -match 'hyperdot_dock') "a preset that ships Asset Placer or the kit's dock warns, one that leaves GUT out does not: $($ships.message)"
} finally {
    Remove-Item -LiteralPath $lic -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failures.Count) { throw "$($failures.Count) add-on check(s) failed" }
Write-Host 'add-on self-test passed'
# The doctor run above failed on purpose; GitHub's pwsh wrapper would exit with its code.
exit 0
