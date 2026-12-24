#!/usr/bin/env pwsh
# Self-test of `clip`: a scene recorded with Godot's Movie Maker and encoded with ffmpeg. A copy of examples/gdscript gets
# a scene that fills the window with red, so the frames can be checked: the MP4 lasts the seconds asked for and shows red,
# the GIF is there, clip.json describes both. Then the refusals: -Seconds out of range, two scenes, a scene that does not
# exist (clip-failed), and no display (no-display). A Forward+ scene that fades in from black covers what the footage is (#474): the
# renderer, the black start, -Skip, the picture's shape. Needs Godot, a display (Xvfb on Linux) and ffmpeg with ffprobe.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$ci = Join-Path $root 'ci/godot/hyperdot.ps1'
$failures = @()
function Assert-True([bool]$Condition, [string]$Name) {
    if ($Condition) { Write-Host "ok     $Name" } else { Write-Host "FAIL   $Name"; $script:failures += $Name }
}
$game = Join-Path ([System.IO.Path]::GetTempPath()) "clip-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
Copy-Item -LiteralPath (Join-Path $root 'examples/gdscript') -Destination $game -Recurse
Set-Content -LiteralPath (Join-Path $game 'red.tscn') -Value "[gd_scene format=3]`n`n[node name=`"Red`" type=`"ColorRect`"]`noffset_right = 4000.0`noffset_bottom = 4000.0`ncolor = Color(1, 0, 0, 1)"
$out = Join-Path $game 'out'
Set-Content -LiteralPath (Join-Path $game 'fade.gd') -Value "extends Control`nvar t := 0.0`nfunc _process(delta: float) -> void:`n`tt += delta`n`t`$Black.color.a = clampf(1.0 - t / 3.0, 0.0, 1.0)`n`t`$Dot.position.x = t * 40.0`n`tif `"--quit`" in OS.get_cmdline_user_args() and t > 0.5:`n`t`tget_tree().quit()"
$rect = { param($Name, $Size, $Color) "`n`n[node name=`"$Name`" type=`"ColorRect`" parent=`".`"]`noffset_right = $Size`noffset_bottom = $Size`ncolor = Color($Color)" }
Set-Content -LiteralPath (Join-Path $game 'fade.tscn') -Value ("[gd_scene format=3]`n`n[ext_resource type=`"Script`" path=`"res://fade.gd`" id=`"1`"]`n`n[node name=`"Fade`" type=`"Control`"]`nscript = ExtResource(`"1`")" +
    (& $rect 'White' 4000.0 '1, 1, 1, 1') + (& $rect 'Dot' 8.0 '1, 0, 0, 1') + (& $rect 'Black' 4000.0 '0, 0, 0, 1'))
Set-Content -LiteralPath (Join-Path $game 'black.tscn') -Value "[gd_scene format=3]`n`n[node name=`"Black`" type=`"ColorRect`"]`noffset_right = 4000.0`noffset_bottom = 4000.0`ncolor = Color(0, 0, 0, 1)"
# The brightness (0 to 255) of one spot of one frame.
function Get-Brightness([string]$File, [string]$At, [int]$X, [int]$Y) {
    $raw = Join-Path $game 'spot.gray'
    & ffmpeg -hide_banner -loglevel error -y -ss $At -i $File -frames:v 1 -vf "crop=2:2:${X}:$Y" -f rawvideo -pix_fmt gray $raw
    return [int]([System.IO.File]::ReadAllBytes($raw)[0])
}
function Invoke-Kit([string[]]$Arguments) {
    $text = & pwsh -NoProfile -NonInteractive -File $ci clip @Arguments -Json -Quiet -Project $game 2>$null | Out-String
    return @{ code = $LASTEXITCODE; doc = ($text | ConvertFrom-Json -Depth 10) }
}
try {
    # Somebody's own recording of the same name is kept, and a video or GIF the kit did not make is not replaced (#551).
    New-Item -ItemType Directory -Force $out | Out-Null
    $avi = Join-Path $out 'red-storm.avi'
    Set-Content -LiteralPath $avi -Value 'mine'
    foreach ($kind in 'mp4', 'gif') {
        $own = Join-Path $out "own.$kind"
        Set-Content -LiteralPath $own -Value 'mine'
        Set-Content -LiteralPath (Join-Path $out 'own.log') -Value 'notes of another tool'
        $run = Invoke-Kit @('-Scene', 'res://red.tscn', '-Seconds', '1', '-Label', 'own', '-Output', $out)
        Assert-True ($run.code -ne 0 -and $run.doc.error.code -eq 'unsafe-results-dir' -and (Get-Content -LiteralPath $own -Raw).Trim() -eq 'mine') "clip keeps an own.$kind it did not make and stops: $($run.doc | ConvertTo-Json -Depth 4 -Compress)"
        Remove-Item -LiteralPath $own
    }
    # Nor a log or a clip.json of another tool, each alone.
    Remove-Item -LiteralPath (Join-Path $out 'own.log')
    foreach ($file in 'own.log', 'clip.json') {
        $own = Join-Path $out $file
        Set-Content -LiteralPath $own -Value '{ "mine": 1 }'
        $run = Invoke-Kit @('-Scene', 'res://red.tscn', '-Seconds', '1', '-Label', 'own', '-Output', $out)
        Assert-True ($run.code -ne 0 -and $run.doc.error.code -eq 'unsafe-results-dir' -and (Get-Content -LiteralPath $own -Raw).Trim() -eq '{ "mine": 1 }') "clip keeps a $file it did not write and stops: $($run.doc | ConvertTo-Json -Depth 4 -Compress)"
        Remove-Item -LiteralPath $own
    }

    $run = Invoke-Kit @('-Scene', 'res://red.tscn', '-Seconds', '2', '-Label', 'red storm', '-Output', $out)
    $clip = $run.doc.clip
    Assert-True ($run.code -eq 0 -and $run.doc.ok -and $clip.name -eq 'red-storm' -and $clip.fps -eq 30 -and $clip.seconds -eq 2) "clip records the scene, named after -Label: $(if ($run.doc.PSObject.Properties["error"]) { $run.doc.error.message })"
    $mp4 = Join-Path $out 'red-storm.mp4'; $gif = Join-Path $out 'red-storm.gif'
    Assert-True ((Test-Path -LiteralPath $mp4) -and (Test-Path -LiteralPath $gif) -and (Get-Content -LiteralPath $avi -Raw).Trim() -eq 'mine' -and @(Get-ChildItem -LiteralPath $out -Recurse -Force -Filter '*.avi').Count -eq 1) 'it writes an MP4 and a GIF, removes its raw recording and keeps an .avi it did not record'
    $duration = [double]::Parse((@(& ffprobe -v error -show_entries format=duration -of csv=p=0 $mp4)[0]), [cultureinfo]::InvariantCulture)
    Assert-True ([math]::Abs($duration - 2) -lt 0.1) "the MP4 lasts the seconds asked for: $duration s"
    $codecs = @(& ffprobe -v error -show_entries stream=codec_name -of csv=p=0 $mp4)
    Assert-True ($codecs -contains 'h264' -and $codecs -contains 'aac') "H.264 video and AAC sound, for posts and Steam: $($codecs -join ', ')"
    # One pixel, written to a file: PowerShell would decode a native program's binary stdout as text.
    $raw = Join-Path $game 'pixel.rgb'
    & ffmpeg -hide_banner -loglevel error -y -ss 1 -i $mp4 -frames:v 1 -vf 'crop=2:2:100:100' -f rawvideo -pix_fmt rgb24 $raw
    $pixel = @([System.IO.File]::ReadAllBytes($raw) | Select-Object -First 3)
    Assert-True ($pixel.Count -eq 3 -and $pixel[0] -gt 200 -and $pixel[1] -lt 40 -and $pixel[2] -lt 40) "the frames show the scene, not an empty window: $($pixel -join ',')"
    $gifWidth = @(& ffprobe -v error -select_streams v:0 -show_entries stream=width -of csv=p=0 $gif)[0]
    Assert-True ($gifWidth -eq '480') "the GIF is 480 wide: $gifWidth"
    $json = Get-Content -LiteralPath (Join-Path $out 'clip.json') -Raw | ConvertFrom-Json
    Assert-True ($json.mp4 -eq $mp4 -and $json.gif -eq $gif -and $json.width -gt 0 -and $json.mp4Bytes -gt 0 -and $json.scene -eq 'res://red.tscn') 'clip.json names the files, the size and the scene'

    Assert-True ($clip.content.frozen -ge 1.5 -and @($run.doc.warnings | Where-Object { $_ -match '^Nothing moves for 2 of the clip' }).Count -eq 1) "a clip in which nothing moves is a warning: $(@($run.doc.warnings) -join ' | ')"

    # What a killed run leaves: an empty log beside the earlier clip, and its recording. Somebody's own recordings are kept, also in a folder named after a date.
    foreach ($dir in 'hyperdot-recording-0123abcd0123abcd0123abcd0123abcd', 'recording-20261224', 'hyperdot-recording-89abcdef89abcdef89abcdef89abcdef') { New-Item -ItemType Directory -Force (Join-Path $out $dir) | Out-Null; Set-Content -LiteralPath (Join-Path $out "$dir/a.avi") -Value 'x' }
    Set-Content -LiteralPath (Join-Path $out 'hyperdot-recording-89abcdef89abcdef89abcdef89abcdef/notes.txt') -Value 'mine'
    Clear-Content -LiteralPath (Join-Path $out 'red-storm.log')
    Rename-Item -LiteralPath (Join-Path $out 'clip.json') -NewName 'aside.json'
    $run = Invoke-Kit @('-Scene', 'res://red.tscn', '-Seconds', '1', '-Label', 'red storm', '-Output', $out)
    $left = @(Get-ChildItem -LiteralPath $out -Directory | Sort-Object Name | ForEach-Object Name) -join ','
    Assert-True ($run.code -eq 0 -and $left -eq 'hyperdot-recording-89abcdef89abcdef89abcdef89abcdef,recording-20261224') "a clip after a killed run replaces it and removes its recording: $left $(if ($run.doc.PSObject.Properties['error']) { $run.doc.error.message })"
    foreach ($dir in 'recording-20261224', 'hyperdot-recording-89abcdef89abcdef89abcdef89abcdef') { Remove-Item -LiteralPath (Join-Path $out $dir) -Recurse }
    Remove-Item -LiteralPath (Join-Path $out 'aside.json')

    # The same clip again replaces the first, known by its log or, where *.log is not kept, by clip.json.
    foreach ($proof in 'log', 'clip.json') {
        if ($proof -eq 'clip.json') { Remove-Item -LiteralPath (Join-Path $out 'red-storm.log') } else { Rename-Item -LiteralPath (Join-Path $out 'clip.json') -NewName 'aside.json' }
        $old = (Get-Item -LiteralPath $mp4).LastWriteTimeUtc
        $run = Invoke-Kit @('-Scene', 'res://red.tscn', '-Seconds', '1', '-Label', 'red storm', '-Output', $out)
        Assert-True ($run.code -eq 0 -and (Get-Item -LiteralPath $mp4).LastWriteTimeUtc -gt $old) "a second run replaces the clip, known by its ${proof}: $(if ($run.doc.PSObject.Properties['error']) { $run.doc.error.message })"
    }

    # The game's own renderer is Forward+ here; the recording's shape (the example's window) is not the square asked for.
    $settingsFile = Join-Path $game 'project.godot'
    $original = Get-Content -LiteralPath $settingsFile -Raw
    $plain = ($original -replace '(?m)^renderer/rendering_method.*$', '') -replace '(?m)^\[rendering\]\s*$', "[rendering]`n`nrenderer/rendering_method=`"forward_plus`""
    if ($plain -notmatch '(?m)^\[rendering\]') { $plain += "`n[rendering]`n`nrenderer/rendering_method=`"forward_plus`"`n" }
    Set-Content -LiteralPath $settingsFile -Value $plain -NoNewline
    $run = Invoke-Kit @('-Scene', 'res://fade.tscn', '-Seconds', '3', '-Resolution', '640x640', '-Renderer', 'compatibility', '-Label', 'fade', '-Output', $out)
    $clip = $run.doc.clip
    Assert-True ($run.code -eq 0 -and $clip.renderer -eq 'gl_compatibility' -and $clip.projectRenderer -eq 'forward_plus' -and @($run.doc.warnings | Where-Object { $_ -match "^Recorded with the Compatibility renderer, not the project's Forward\+" }).Count -eq 1) "a clip drawn with another renderer than the project's says so: $(@($run.doc.warnings) -join ' | ')"
    Assert-True ($clip.content.blackStart -ge 0.25 -and $clip.content.blackStart -lt 1 -and @($run.doc.warnings | Where-Object { $_ -match '^The clip starts with .* s of black: -Skip 1 ' }).Count -eq 1) "a fade-in from black is a warning: $($clip.content.blackStart) s"
    $file = Join-Path $out 'fade.mp4'
    $barLines = [int]((640 - 640 * $clip.sourceHeight / $clip.sourceWidth) / 2)
    $bar = Get-Brightness $file '2.8' 320 ([math]::Max(0, $barLines - 8)); $picture = Get-Brightness $file '2.8' 320 ($barLines + 8)
    Assert-True ($clip.width -eq 640 -and $clip.height -eq 640 -and $clip.scaled -and $clip.padded -and $barLines -gt 20 -and $bar -lt 40 -and $picture -gt 180) "-Resolution keeps the picture's shape, with bars: $($clip.sourceWidth)x$($clip.sourceHeight), brightness $bar in the bar and $picture below it"
    $saved = Get-Content -LiteralPath (Join-Path $out 'clip.json') -Raw | ConvertFrom-Json
    Assert-True (@($saved.warnings).Count -eq 2 -and $saved.renderer -eq 'gl_compatibility' -and $saved.content.blackStart -eq $clip.content.blackStart) 'clip.json keeps the warnings and the conditions'

    $run = Invoke-Kit @('-Scene', 'res://fade.tscn', '-Seconds', '1', '-Skip', '2', '-Renderer', 'project', '-Label', 'skipped', '-Output', $out)
    $clip = $run.doc.clip
    $file = Join-Path $out 'skipped.mp4'
    $duration = [double]::Parse((@(& ffprobe -v error -show_entries format=duration -of csv=p=0 $file)[0]), [cultureinfo]::InvariantCulture)
    $first = Get-Brightness $file '0' 300 300
    Assert-True ($run.code -eq 0 -and $clip.skip -eq 2 -and [math]::Abs($duration - 1) -lt 0.1 -and $first -gt 130 -and $clip.content.blackStart -eq 0) "-Skip starts past the fade: $duration s, brightness $first in the first frame"
    # A computer without Vulkan (hidden here, so every Linux tests it): Godot falls back to Compatibility, and the clip says so.
    if ($IsLinux) {
        $env:VK_DRIVER_FILES = $env:VK_ICD_FILENAMES = Join-Path $game 'no-vulkan.json'
        $bare = Invoke-Kit @('-Scene', 'res://fade.tscn', '-Seconds', '1', '-Renderer', 'project', '-Label', 'bare', '-Output', $out)
        Remove-Item Env:VK_DRIVER_FILES, Env:VK_ICD_FILENAMES
        Assert-True ($bare.code -eq 0 -and $bare.doc.clip.renderer -eq 'gl_compatibility' -and @($bare.doc.warnings | Where-Object { $_ -match 'Godot could not use Forward\+ here' }).Count -eq 1) "without Vulkan -Renderer project still records, and says what it drew with: $($bare.doc | ConvertTo-Json -Depth 5 -Compress)"
    }
    # The run above, on whatever this computer has.
    $told = @(if ($run.doc.PSObject.Properties['warnings']) { $run.doc.warnings }) -match '^Recorded with the '
    Assert-True (($clip.renderer -eq 'forward_plus') -eq (@($told).Count -eq 0)) "-Renderer project draws with the project's renderer, or says it could not: $($clip.renderer)"

    $run = Invoke-Kit @('-Scene', 'res://black.tscn', '-Seconds', '1', '-Label', 'black', '-Output', $out)
    $about = @($run.doc.warnings | Where-Object { $_ -match 'black|Nothing moves' })
    Assert-True ($about.Count -eq 1 -and $about[0] -match '^The clip is black for ') "a black clip is one warning: $($about -join ' | ')"
    $run = Invoke-Kit @('-Scene', 'res://fade.tscn', '-Seconds', '1', '-Skip', '2', '-GameArgs', '--quit', '-Label', 'ended', '-Output', $out)
    Assert-True ($run.code -ne 0 -and $run.doc.error.code -eq 'clip-failed' -and $run.doc.error.message -match 'ended within the 2 s' -and -not @(Get-ChildItem -LiteralPath $out -Filter 'ended.*' | Where-Object Extension -in '.mp4', '.gif').Count -and @(Get-ChildItem -LiteralPath $out -Recurse -Force -Filter '*.avi').Count -eq 1) "a game that ends within -Skip is clip-failed: $(if ($run.doc.PSObject.Properties['error']) { $run.doc.error.message })"
    # A night scene with one lit thing that moves is not black; a game that ends early gives a shorter clip, and its real length.
    Set-Content -LiteralPath (Join-Path $game 'night.tscn') -Value ("[gd_scene format=3]`n`n[ext_resource type=`"Script`" path=`"res://night.gd`" id=`"1`"]`n`n[node name=`"Night`" type=`"Control`"]`nscript = ExtResource(`"1`")" +
        (& $rect 'Sky' 4000.0 '0.05, 0.06, 0.09, 1') + (& $rect 'Hero' 60.0 '1, 0.6, 0.1, 1'))
    Set-Content -LiteralPath (Join-Path $game 'night.gd') -Value "extends Control`nvar t := 0.0`nfunc _process(delta: float) -> void:`n`tt += delta`n`t`$Hero.position = Vector2(100.0 + t * 40.0, 200.0)`n`tif t > 1.5:`n`t`tget_tree().quit()"
    # The project asks for Compatibility on every desktop here, so that is no other renderer than its own.
    Set-Content -LiteralPath (Join-Path $game 'override.cfg') -Value "[rendering]`n`nrenderer/rendering_method=`"gl_compatibility`""
    $run = Invoke-Kit @('-Scene', 'res://night.tscn', '-Seconds', '3', '-Label', 'night', '-Output', $out)
    Remove-Item -LiteralPath (Join-Path $game 'override.cfg')
    $clip = $run.doc.clip
    Assert-True ($run.code -eq 0 -and $clip.content.black -eq 0 -and $clip.content.blackStart -eq 0 -and $clip.content.frozen -eq 0 -and $clip.content.seconds -lt 2 -and @($run.doc.warnings).Count -eq 1 -and
        $run.doc.warnings[0] -match '^The game ended early: the clip is 1\.\d+ s long, not 3 s$') "a dark game is not black, and one that ends early says so: $(@($run.doc.warnings) -join ' | ')"
    Assert-True ($clip.projectRenderer -eq 'gl_compatibility') "the project's renderer is the one it asks for with its overrides: $($clip.projectRenderer)"

    # A still title card, then the game; the game has its own main loop, so tools/run.gd cannot say what drew it.
    Set-Content -LiteralPath (Join-Path $game 'card.gd') -Value "extends Control`nvar t := 0.0`nfunc _process(delta: float) -> void:`n`tt += delta`n`tif t > 1.4:`n`t`t`$Dot.position.x = t * 40.0"
    Set-Content -LiteralPath (Join-Path $game 'card.tscn') -Value ("[gd_scene format=3]`n`n[ext_resource type=`"Script`" path=`"res://card.gd`" id=`"1`"]`n`n[node name=`"Card`" type=`"Control`"]`nscript = ExtResource(`"1`")" +
        (& $rect 'White' 4000.0 '1, 1, 1, 1') + (& $rect 'Dot' 8.0 '1, 0, 0, 1'))
    Set-Content -LiteralPath (Join-Path $game 'my_loop.gd') -Value "class_name MyLoop`nextends SceneTree"
    Set-Content -LiteralPath $settingsFile -Value ($plain -replace '(?m)^\[application\]\s*$', "[application]`n`nrun/main_loop_type=`"MyLoop`"") -NoNewline
    $run = Invoke-Kit @('-Scene', 'res://card.tscn', '-Seconds', '4', '-Renderer', 'compatibility', '-Label', 'card', '-Output', $out)
    Assert-True ($run.code -eq 0 -and @($run.doc.warnings | Where-Object { $_ -match "^Nothing moves in the clip's first 1\.\d+ s .*: -Skip 2 starts past it$" }).Count -eq 1) "a still title card before the game is a warning: $(@($run.doc.warnings) -join ' | ')"
    Assert-True ($run.doc.clip.renderer -eq 'gl_compatibility' -and @($run.doc.warnings) -match "not the project's Forward\+") "a game with its own main loop still says which renderer the kit used: $($run.doc.clip.renderer)"
    Set-Content -LiteralPath $settingsFile -Value $original -NoNewline

    # Only pixel art is scaled with nearest neighbour; a shape a pixel or two off is scaled, without bars.
    . (Join-Path $root 'ci/godot/lib/Clip.ps1')
    $wide = [ordered]@{ width = 1152; height = 648 }
    Assert-True ((Get-ClipScale '1920x1080' $wide $true).filter -match 'flags=neighbor' -and (Get-ClipScale '1920x1080' $wide $false).filter -match 'flags=lanczos' -and
        (Get-ClipScale '' $wide $true).filter -match 'flags=neighbor' -and (Get-ClipScale '' $wide $false).filter -match 'flags=lanczos') 'nearest neighbour is for pixel art'
    Assert-True (-not (Get-ClipScale '640x360' ([ordered]@{ width = 427; height = 241 }) $true).padded -and (Get-ClipScale '1280x800' $wide $false).padded -and $null -eq (Get-ClipScale '640x360' $null $false).padded) 'bars only where the shape differs'

    $about = { param($Black, $BlackStart, $FrozenStart, $Longest, $Skip) @(Get-ClipWarnings ([ordered]@{ seconds = 5; blackStart = $BlackStart; black = $Black; frozenStart = $FrozenStart; frozen = $Longest; frozenLongest = $Longest }) 5 $Skip) -join '|' }
    Assert-True ((& $about 0 0 0 1.5 0) -eq '' -and (& $about 0.5 0.5 0.4 0.4 0.5) -match '-Skip 1 starts' -and (& $about 1 1 0 0 30) -match '-GameArgs' -and (& $about 1 1 0 0 30) -notmatch '-Skip 31') '-Skip is suggested from the skip in use and never past its limit'

    # A pixel-art viewport of odd size: H.264 needs even sides, and a small one is scaled up to 720 lines.
    $settings = Get-Content -LiteralPath (Join-Path $game 'project.godot') -Raw
    $display = "`n[display]`n`nwindow/size/viewport_width=427`nwindow/size/viewport_height=241`n"
    Set-Content -LiteralPath (Join-Path $game 'project.godot') -Value ($settings -replace '(?m)^\[display\]\s*$', '[display_unused]') -NoNewline
    Add-Content -LiteralPath (Join-Path $game 'project.godot') -Value $display
    $run = Invoke-Kit @('-Scene', 'res://red.tscn', '-Seconds', '1', '-Label', 'small', '-Output', $out)
    Assert-True ($run.code -eq 0 -and $run.doc.clip.height -eq 720 -and $run.doc.clip.width % 2 -eq 0) "an odd 427x241 viewport still gives an MP4, scaled up to 720 lines with even sides: $(if ($run.doc.PSObject.Properties['clip']) { "$($run.doc.clip.width)x$($run.doc.clip.height)" } else { $run.doc.error.message })"
    $run = Invoke-Kit @('-Scene', 'res://red.tscn', '-Seconds', '1', '-Label', 'sized', '-Resolution', '641x361', '-Output', $out)
    Assert-True ($run.code -eq 0 -and $run.doc.clip.width -eq 640 -and $run.doc.clip.height -eq 360) "-Resolution sets the MP4's size (rounded down to even sides): $(if ($run.doc.PSObject.Properties['clip']) { "$($run.doc.clip.width)x$($run.doc.clip.height)" })"

    foreach ($bad in '0', '31') {
        $run = Invoke-Kit @('-Seconds', $bad, '-Output', $out)
        Assert-True ($run.code -ne 0 -and $run.doc.error.code -eq 'invalid-arguments') "-Seconds $bad is invalid-arguments"
    }
    foreach ($bad in @(@('-Skip', '31'), @('-Skip', '-1'), @('-Renderer', 'vulkan'), @('-Resolution', '99999999999x720'))) {
        $run = Invoke-Kit ($bad + @('-Output', $out))
        Assert-True ($run.code -ne 0 -and $run.doc.error.code -eq 'invalid-arguments') "$($bad -join ' ') is invalid-arguments"
    }
    $run = Invoke-Kit @('-Scene', 'res://red.tscn,res://main.tscn', '-Output', $out)
    Assert-True ($run.doc.error.code -eq 'invalid-arguments') 'clip records one scene'
    $run = Invoke-Kit @('-Scene', 'res://nope.tscn', '-Seconds', '1', '-Output', $out)
    Assert-True ($run.code -ne 0 -and $run.doc.error.code -eq 'clip-failed') 'a scene that does not exist is clip-failed'
    if ($IsLinux) {
        $display = $env:DISPLAY; $env:DISPLAY = $null
        try { $run = Invoke-Kit @('-Seconds', '1', '-Output', $out) } finally { $env:DISPLAY = $display }
        Assert-True ($run.doc.error.code -eq 'no-display') 'without a display it is no-display'
    }
} finally { Remove-Item -LiteralPath $game -Recurse -Force -ErrorAction SilentlyContinue }

if ($failures.Count) { Write-Host "`n$($failures.Count) failed"; exit 1 }
Write-Host "`nclip self-test passed"
exit 0
