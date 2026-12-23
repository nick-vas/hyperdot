# `clip`: a short recording of a scene, for a trailer, a post or the weekly marketing brief. Godot's Movie Maker plays the
# scene at a fixed 30 fps under a display (Xvfb on Linux) and writes every frame and the sound, so the clip is the same on
# any machine however slow; ffmpeg turns it into an MP4 (H.264 and AAC, for posts and Steam) and a small looping GIF (480
# wide, 15 fps, for an issue or a chat). Writes <name>.mp4, <name>.gif and clip.json in -Output (default clips).
# Movie Maker records at the project's viewport size: the MP4 is fitted into -Resolution when given (bars where the shape
# differs, never stretched), else a viewport under 720 lines is scaled up to 720, and either way to even sides, which H.264
# needs. Pixel art (Nearest as the project's texture filter) is scaled with nearest neighbour, everything else smoothly.
# On Linux the scene is drawn with OpenGL (the Compatibility renderer), what a virtual display can draw, unless -Renderer
# project; elsewhere with the project's own renderer. clip.json says which one drew it, and a clip drawn with another than
# the project's, starting black or still, mostly black or still, or shorter than asked is a warning: footage of a fade-in
# or a loading screen shows no game (#474).

$script:ClipFps = 30
$script:ClipMaxSeconds = 30
$script:ClipGifWidth = 480
$script:ClipGifFps = 15
$script:ClipMinHeight = 720
$script:ClipMaxSkip = 30
$script:ClipRendererNames = @{ forward_plus = 'Forward+'; mobile = 'Mobile'; gl_compatibility = 'Compatibility' }

# The clip's file name: -Label, else the scene's file name, else "main"; letters, digits, dots, hyphens and underscores.
function Get-ClipName([string]$Label, [string]$Scene) {
    $base = if ($Label) { $Label } elseif ($Scene) { [System.IO.Path]::GetFileNameWithoutExtension($Scene) } else { 'main' }
    $safe = ($base -replace '[^A-Za-z0-9._-]+', '-').Trim('-', '.')
    return $safe ? $safe : 'clip'
}

function Get-ClipSize([string]$File) {
    if (-not (Get-Command ffprobe -CommandType Application -ErrorAction SilentlyContinue)) { return $null }
    $line = @(& ffprobe -v error -select_streams v:0 -show_entries stream=width,height -of csv=p=0 $File 2>$null)
    if ($LASTEXITCODE -ne 0 -or $line.Count -eq 0 -or "$($line[0])" -notmatch '^(\d+),(\d+)') { return $null }
    return [ordered]@{ width = [int]$Matches[1]; height = [int]$Matches[2] }
}

# How the recording becomes the MP4: ffmpeg's filter, and whether it adds bars. A shape within 1% of the one asked for is
# scaled to it exactly, which nobody sees, instead of getting bars a pixel or two wide. Without the recording's size
# (no ffprobe) whether bars were needed is unknown.
function Get-ClipScale([string]$Resolution, $Source, [bool]$PixelArt) {
    $flags = if ($PixelArt) { 'neighbor' } else { 'lanczos' }
    if (-not $Resolution) {
        return [ordered]@{ filter = "scale=-2:'if(lt(ih,$($script:ClipMinHeight)),$($script:ClipMinHeight),trunc(ih/2)*2)':flags=$flags,setsar=1"; padded = $false }
    }
    $w, $h = @($Resolution -split 'x' | ForEach-Object { [math]::Max(2, [int]$_ - [int]$_ % 2) })
    if ($Source -and [math]::Abs(($Source.width / $Source.height) / ($w / $h) - 1) -lt 0.01) {
        return [ordered]@{ filter = "scale=${w}:${h}:flags=$flags,setsar=1"; padded = $false }
    }
    return [ordered]@{ filter = "scale=${w}:${h}:force_original_aspect_ratio=decrease:force_divisible_by=2:flags=$flags,pad=${w}:${h}:(ow-iw)/2:(oh-ih)/2,setsar=1"; padded = $($Source ? $true : $null) }
}

# What the part of the recording that is kept shows, from ffmpeg's per-frame statistics, in seconds: how long it is, the
# black it starts with and has in all, and the stillness it starts with, has in all and has at its longest.
# A black frame has no pixel brighter than 8%, so a night scene with one lit thing in it is not black. A fade-in counts as
# black while a frame is under 10% bright and under a quarter of the clip's usual brightness. Still means identical frames
# for a second or more: one small thing that moves is enough, and so is a sprite animated twice a second.
function Measure-ClipContent([string]$Movie, [string]$SkipAt) {
    $lines = @(& ffmpeg -hide_banner -loglevel error -ss $SkipAt -i $Movie -an -vf 'freezedetect=n=0:d=1,scale=320:-2:out_range=full,format=yuv444p,signalstats,metadata=print:file=-' -f null - 2>$null)
    if ($LASTEXITCODE -ne 0) { return $null }
    $average = [System.Collections.Generic.List[double]]::new(); $brightest = [System.Collections.Generic.List[double]]::new()
    $freezes = [System.Collections.Generic.List[object]]::new(); $from = $null
    foreach ($line in $lines) {
        if ($line -notmatch '^lavfi\.(?:signalstats|freezedetect)\.(?<k>YAVG|YMAX|freeze_start|freeze_end)=(?<v>[\d.]+)') { continue }
        $value = [double]::Parse($Matches.v, [cultureinfo]::InvariantCulture)
        switch ($Matches.k) {
            'YAVG' { $average.Add($value / 255) }
            'YMAX' { $brightest.Add($value / 255) }
            'freeze_start' { $from = $value }
            'freeze_end' { if ($null -ne $from) { $freezes.Add(@($from, $value)); $from = $null } }
        }
    }
    $count = $average.Count
    $length = $count / $script:ClipFps
    if ($null -ne $from) { $freezes.Add(@($from, $length)) }  # still at the end
    $usual = if ($count) { @($average | Sort-Object)[[int][math]::Floor($count / 2)] } else { 0 }
    $black = @($brightest | Where-Object { $_ -le 0.08 }).Count
    $start = 0
    while ($start -lt $count -and ($brightest[$start] -le 0.08 -or ($average[$start] -lt 0.1 -and $average[$start] -lt $usual / 4))) { $start++ }
    $still = 0.0; $stillStart = 0.0; $stillLongest = 0.0
    foreach ($freeze in $freezes) {
        $long = [math]::Max(0.0, $freeze[1] - $freeze[0])
        $still += $long; $stillLongest = [math]::Max($stillLongest, $long)
        if ($freeze[0] -lt 0.05) { $stillStart = $long }
    }
    return [ordered]@{ seconds = [math]::Round($length, 2); blackStart = [math]::Round($start / $script:ClipFps, 2); black = [math]::Round($black / $script:ClipFps, 2)
        frozenStart = [math]::Round($stillStart, 2); frozen = [math]::Round($still, 2); frozenLongest = [math]::Round($stillLongest, 2) }
}

# What about the footage a person should know before posting it.
function Get-ClipWarnings($Content, [double]$Seconds, [double]$Skip) {
    if (-not $Content) { return }
    $length = $Content.seconds
    # A start to leave out: the -Skip that does, up to its limit.
    $past = { param([double]$Start)
        $to = [math]::Ceiling([math]::Round($Skip + $Start, 2))
        if ($to -le $script:ClipMaxSkip) { "-Skip $to starts past it" } else { 'a flag of the game (-GameArgs) can start past it' } }
    if ($length -lt $Seconds - 0.1) { "The game ended early: the clip is $length s long, not $Seconds s" }
    if ($Content.black -ge $length / 2) { "The clip is black for $($Content.black) of its $length s: is it the right scene, and does it start with a loading screen?"; return }
    if ($Content.blackStart -ge 0.25) { "The clip starts with $($Content.blackStart) s of black: $(& $past $Content.blackStart)" }
    if ($Content.frozenLongest -ge $length / 2) { "Nothing moves for $($Content.frozenLongest) of the clip's $length s (a loading screen, a title card, a menu?)" }
    elseif ($Content.frozenStart -ge 1 -and $Content.frozenStart -gt $Content.blackStart) { "Nothing moves in the clip's first $($Content.frozenStart) s (a loading screen or a title card?): $(& $past $Content.frozenStart)" }
}

# The files clip would replace in $OutputDir that it did not make (#551): a video or a log named $Name, unless the log is Godot's or, where
# *.log is not kept, clip.json names the clip; and a clip.json that describes no clip.
function Get-ForeignClipFiles([string]$OutputDir, [string]$Name) {
    $json = Join-Path $OutputDir 'clip.json'
    $clip = $null
    if (Test-Path -LiteralPath $json) {
        $clip = try { Get-Content -LiteralPath $json -Raw | ConvertFrom-Json -AsHashtable -NoEnumerate } catch [System.ArgumentException], [System.IO.IOException], [System.UnauthorizedAccessException] { $null }
        if ($clip -isnot [System.Collections.IDictionary] -or @('name', 'mp4', 'gif' | Where-Object { -not $clip.Contains($_) }).Count) {
            $clip = $null
            Get-Item -LiteralPath $json -Force
        }
    }
    if (($clip -and $clip['name'] -ceq $Name) -or (Test-GodotRunLog (Join-Path $OutputDir "$Name.log") 'run')) { return }
    foreach ($kind in 'mp4', 'gif', 'log') {
        $file = Join-Path $OutputDir "$Name.$kind"
        # An empty log is what a Godot that never started leaves.
        if (Test-Path -LiteralPath $file) { Get-Item -LiteralPath $file -Force | Where-Object { $kind -ne 'log' -or $_.PSIsContainer -or $_.Length -gt 0 } }
    }
}

function Invoke-Clip($Info, [string]$Scene, [double]$Seconds, [double]$Skip, [string]$Resolution, [string]$Renderer, [string[]]$GameArgs, [string]$Label, [string]$OutputDir) {
    if ($Seconds -lt 1 -or $Seconds -gt $script:ClipMaxSeconds) { Stop-GodotCi "-Seconds for clip is 1 to $($script:ClipMaxSeconds), not $Seconds" 'invalid-arguments' }
    if ($Resolution -and $Resolution -notmatch '^\d{1,5}x\d{1,5}$') { Stop-GodotCi "-Resolution is WIDTHxHEIGHT, like 1280x720, not $Resolution" 'invalid-arguments' }
    if ($Skip -lt 0 -or $Skip -gt $script:ClipMaxSkip) { Stop-GodotCi "-Skip for clip is 0 to $($script:ClipMaxSkip) seconds, not $Skip" 'invalid-arguments' }
    Assert-Display 'clip'
    Assert-Ffmpeg 'clip encodes video'
    New-Item -ItemType Directory -Force $OutputDir | Out-Null
    $name = Get-ClipName $Label $Scene
    Assert-NoForeignItems @(Get-ForeignClipFiles $OutputDir $name) 'clip' 'pass another -Label or -Output'
    $mp4 = Join-Path $OutputDir "$name.mp4"
    $gif = Join-Path $OutputDir "$name.gif"
    $log = Join-Path $OutputDir "$name.log"
    $frames = [int][math]::Ceiling($Seconds * $script:ClipFps) + [int][math]::Round($Skip * $script:ClipFps)
    $skipAt = ([math]::Round($Skip * $script:ClipFps) / $script:ClipFps).ToString([cultureinfo]::InvariantCulture)
    $godotProject = [System.IO.File]::ReadAllText((Join-Path $Info.ProjectDir 'project.godot'))
    $driver = @(if ($Renderer -eq 'compatibility' -or (-not $Renderer -and $IsLinux)) { '--rendering-driver', 'opengl3' })
    $recording = New-RecordingDir $OutputDir
    try {
        $movie = Join-Path $recording "$name.avi"
        # OpenGL asks the least of a virtual display; Movie Maker renders every frame at the fixed rate, however long each takes.
        # tools/run.gd starts the game as Godot does and marks its last frame: a game whose shutdown blocks is stopped a short
        # grace after it, and ffmpeg reads the recording Godot never closed (#471).
        $engine = @('--path', $Info.ProjectDir) + $driver +
            @('--write-movie', $movie, '--fixed-fps', "$($script:ClipFps)", '--quit-after', "$frames") + @(Get-RunWrapperArgs $Info.ProjectDir $Scene) + $(if ($Scene) { $Scene }) + $(if ($GameArgs) { @('--') + $GameArgs })
        Start-LogGroup "Record $(if ($Scene) { $Scene } else { 'the main scene' }) for $Seconds s$(if ($Skip) { ", after its first $Skip s" })"
        $code = Invoke-Logged $env:GODOT_BIN $engine $log -DoneLine $script:RunDoneLine -Environment @{ HYPERDOT_RUN_FRAMES = $frames; HYPERDOT_RUN_RENDERER = '1' }
        Stop-LogGroup
        $lateExit = Get-LateExit $code (Get-RunEnd $log) 'the clip is kept'
        if ($lateExit -or -not $script:JsonDoc.Contains('lateExit')) { Set-JsonField lateExit $lateExit }
        if ((-not $lateExit -and $code -ne 0) -or -not (Test-Path -LiteralPath $movie)) { Stop-GodotCi "Godot exited with $code while recording; see $log" 'clip-failed' }

        # ffmpeg's messages go to the clip's log too, so "see <log>" finds them.
        $toLog = { param($Line) Write-RunLog "$Line"; Add-Content -LiteralPath $log -Value "ffmpeg: $Line" }
        $source = Get-ClipSize $movie
        $scale = Get-ClipScale $Resolution $source ($godotProject -match '(?m)^textures/canvas_textures/default_texture_filter=[03]\s*$')
        $content = Measure-ClipContent $movie $skipAt
        if ($content -and $content.seconds -eq 0) {
            Stop-GodotCi "The clip has no frames: the game ended within the $Skip s that -Skip leaves out; see $log" 'clip-failed'
        }
        & ffmpeg -hide_banner -loglevel error -y -ss $skipAt -i $movie -vf $($scale.filter) -c:v libx264 -preset veryfast -crf 23 -pix_fmt yuv420p -movflags +faststart -c:a aac -b:a 128k $mp4 2>&1 |
            ForEach-Object { & $toLog $_ }
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $mp4)) { Stop-GodotCi "ffmpeg could not encode the recording as MP4; see $log" 'clip-failed' }
        $size = Get-ClipSize $mp4
        $palette = "fps=$($script:ClipGifFps),scale=$($script:ClipGifWidth):-2:flags=lanczos,split[a][b];[a]palettegen[p];[b][p]paletteuse"
        & ffmpeg -hide_banner -loglevel error -y -ss $skipAt -i $movie -vf $palette -loop 0 $gif 2>&1 | ForEach-Object { & $toLog $_ }
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $gif)) { Stop-GodotCi "ffmpeg could not make a GIF of the recording; see $log" 'clip-failed' }
    } finally { Remove-Item -LiteralPath $recording -Recurse -Force -ErrorAction SilentlyContinue }

    $drawn = $null
    $wanted = if ($godotProject -match '(?m)^renderer/rendering_method="(?<r>\w+)"' -and $script:ClipRendererNames.ContainsKey($Matches.r)) { $Matches.r } else { 'forward_plus' }
    $said = @(Get-Content -LiteralPath $log | Where-Object { $_ -match '^@@run renderer \w+ \w+$' } | Select-Object -First 1)
    if ($said.Count) { $null, $null, $drawn, $wanted = $said[0] -split ' ' }
    elseif ($driver.Count) { $drawn = 'gl_compatibility' }  # a game with its own main loop runs without tools/run.gd
    $warnings = [System.Collections.Generic.List[string]]::new()
    if ($drawn -and $drawn -ne $wanted) {
        $drawnName, $wantedName = @($drawn, $wanted | ForEach-Object { $script:ClipRendererNames.ContainsKey($_) ? $script:ClipRendererNames[$_] : $_ })
        $advice = if ($driver.Count) { 'Record store footage on a computer with a GPU, or with -Renderer project (on Linux it needs Vulkan)' }
            else { "Godot could not use $wantedName here (it needs Vulkan, Direct3D 12 or Metal): record store footage on a computer with a GPU" }
        $warnings.Add("Recorded with the $drawnName renderer, not the project's $wantedName`: effects only $wantedName draws are missing. $advice")
    }
    foreach ($warning in @(Get-ClipWarnings $content $Seconds $Skip)) { $warnings.Add($warning) }
    $result = [ordered]@{
        name = $name; scene = $(if ($Scene) { $Scene } else { 'main scene' }); seconds = $Seconds; skip = $Skip; fps = $script:ClipFps; gameArgs = @($GameArgs)
        mp4 = $mp4; gif = $gif; log = $log; width = $(if ($size) { $size.width } else { $null }); height = $(if ($size) { $size.height } else { $null })
        sourceWidth = $(if ($source) { $source.width } else { $null }); sourceHeight = $(if ($source) { $source.height } else { $null })
        scaled = $(if ($size -and $source) { $size.width -ne $source.width -or $size.height -ne $source.height } else { $null }); padded = $scale.padded
        renderer = $drawn; projectRenderer = $wanted
        content = $content
        mp4Bytes = (Get-Item -LiteralPath $mp4).Length; gifBytes = (Get-Item -LiteralPath $gif).Length
    }
    # A clip is footage, not a test: errors the game printed are reported, and the clip is kept.
    $errors = @(Get-Content -LiteralPath $log -ErrorAction SilentlyContinue | Where-Object { $_ -match '^(ERROR|SCRIPT ERROR|USER ERROR):' } | Select-Object -First 3)
    # clip.json keeps only what is about the footage, which promo -Do clips repeats in a public comment.
    $result.warnings = $warnings.ToArray()
    $result | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $OutputDir 'clip.json') -Encoding utf8
    Set-JsonField clip $result
    Write-CiLog "Recorded $($result.scene) for $Seconds s: $mp4 ($([math]::Round($result.mp4Bytes / 1MB, 1)) MB), $gif ($([math]::Round($result.gifBytes / 1MB, 1)) MB)"
    foreach ($warning in $warnings) { Write-CiLog "WARNING: $warning" }
    if ($errors.Count) {
        $warnings.Add("The game printed errors while it was recorded: $($errors -join ' | ') (see $log)")
        Write-CiLog "WARNING: the game printed errors while it was recorded; see $log"
    }
    if ($warnings.Count) { Set-JsonField warnings $warnings.ToArray() }
}
