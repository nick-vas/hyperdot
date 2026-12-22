# `clip`: a short recording of a scene, for a trailer, a post or the weekly marketing brief. Godot's Movie Maker plays the
# scene at a fixed 30 fps under a display (Xvfb on Linux) and writes every frame and the sound, so the clip is the same on
# any machine however slow; ffmpeg turns it into an MP4 (H.264 and AAC, for posts and Steam) and a small looping GIF (480
# wide, 15 fps, for an issue or a chat). Writes <name>.mp4, <name>.gif and clip.json in -Output (default clips).
# Movie Maker records at the project's viewport size: the MP4 is fitted into -Resolution when given (bars where the shape
# differs, never stretched), else a viewport under 720 lines is scaled up to 720, and either way to even sides, which H.264
# needs. Pixel art (Nearest as the project's texture filter) is scaled with nearest neighbour, everything else smoothly.
# On Linux the scene is drawn with OpenGL (the Compatibility renderer), what a virtual display can draw, unless -Renderer
# project; elsewhere with the project's own renderer. clip.json says which one drew it, and a clip drawn with another than
# the project's, starting black, mostly black or mostly frozen is a warning: footage of a fade-in shows no game (#474).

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
# scaled to it exactly, which nobody sees, instead of getting bars a pixel or two wide.
function Get-ClipScale([string]$Resolution, $Source, [bool]$PixelArt) {
    $flags = if ($PixelArt) { 'neighbor' } else { 'lanczos' }
    if (-not $Resolution) {
        return [ordered]@{ filter = "scale=-2:'if(lt(ih,$($script:ClipMinHeight)),$($script:ClipMinHeight),trunc(ih/2)*2)':flags=$flags"; padded = $false }
    }
    $w, $h = @($Resolution -split 'x' | ForEach-Object { [math]::Max(2, [int]$_ - [int]$_ % 2) })
    if ($Source -and [math]::Abs(($Source.width / $Source.height) / ($w / $h) - 1) -lt 0.01) {
        return [ordered]@{ filter = "scale=${w}:${h}:flags=$flags,setsar=1"; padded = $false }
    }
    return [ordered]@{ filter = "scale=${w}:${h}:force_original_aspect_ratio=decrease:force_divisible_by=2:flags=$flags,pad=${w}:${h}:(ow-iw)/2:(oh-ih)/2,setsar=1"; padded = $true }
}

# What the recording shows, from ffmpeg's blackdetect and freezedetect over the part that is kept: the seconds it starts
# black, is black and stands still. Only identical frames are frozen, so one small thing that moves is enough.
function Measure-ClipContent([string]$Movie, [double]$Skip, [double]$Seconds) {
    $at = $Skip.ToString([cultureinfo]::InvariantCulture)
    $lines = @(& ffmpeg -hide_banner -nostats -loglevel info -ss $at -i $Movie -an -vf 'blackdetect=d=0.1:pix_th=0.10,freezedetect=n=0:d=0.5' -f null - 2>&1 | ForEach-Object { "$_" })
    if ($LASTEXITCODE -ne 0) { return $null }
    $number = { param([string]$Text) [double]::Parse($Text, [cultureinfo]::InvariantCulture) }
    $black = 0.0; $blackStart = 0.0; $frozen = 0.0; $frozenFrom = $null
    foreach ($line in $lines) {
        if ($line -match 'black_start:(?<s>[\d.]+) black_end:(?<e>[\d.]+)') {
            $from = & $number $Matches.s; $to = & $number $Matches.e
            $black += $to - $from
            if ($from -lt 0.05) { $blackStart = $to }
        } elseif ($line -match 'freeze_start: (?<s>[\d.]+)') { $frozenFrom = & $number $Matches.s }
        elseif ($line -match 'freeze_end: (?<e>[\d.]+)' -and $null -ne $frozenFrom) { $frozen += (& $number $Matches.e) - $frozenFrom; $frozenFrom = $null }
    }
    if ($null -ne $frozenFrom) { $frozen += [math]::Max(0, $Seconds - $frozenFrom) }  # still frozen at the end
    return [ordered]@{ blackStart = [math]::Round($blackStart, 2); black = [math]::Round($black, 2); frozen = [math]::Round($frozen, 2) }
}

function Invoke-Clip($Info, [string]$Scene, [double]$Seconds, [double]$Skip, [string]$Resolution, [string]$Renderer, [string[]]$GameArgs, [string]$Label, [string]$OutputDir) {
    if ($Seconds -lt 1 -or $Seconds -gt $script:ClipMaxSeconds) { Stop-GodotCi "-Seconds for clip is 1 to $($script:ClipMaxSeconds), not $Seconds" 'invalid-arguments' }
    if ($Resolution -and $Resolution -notmatch '^\d+x\d+$') { Stop-GodotCi "-Resolution is WIDTHxHEIGHT, like 1280x720, not $Resolution" 'invalid-arguments' }
    if ($Skip -lt 0 -or $Skip -gt $script:ClipMaxSkip) { Stop-GodotCi "-Skip for clip is 0 to $($script:ClipMaxSkip) seconds, not $Skip" 'invalid-arguments' }
    Assert-Display 'clip'
    Assert-Ffmpeg 'clip encodes video'
    New-Item -ItemType Directory -Force $OutputDir | Out-Null
    $name = Get-ClipName $Label $Scene
    $movie = Join-Path $OutputDir "$name.avi"
    $mp4 = Join-Path $OutputDir "$name.mp4"
    $gif = Join-Path $OutputDir "$name.gif"
    $log = Join-Path $OutputDir "$name.log"
    $frames = [int][math]::Ceiling($Seconds * $script:ClipFps) + [int][math]::Round($Skip * $script:ClipFps)
    $skipAt = ([math]::Round($Skip * $script:ClipFps) / $script:ClipFps).ToString([cultureinfo]::InvariantCulture)
    $godotProject = [System.IO.File]::ReadAllText((Join-Path $Info.ProjectDir 'project.godot'))
    $driver = if ($Renderer -eq 'compatibility' -or (-not $Renderer -and $IsLinux)) { @('--rendering-driver', 'opengl3') } else { @() }
    # OpenGL asks the least of a virtual display; Movie Maker renders every frame at the fixed rate, however long each takes.
    # tools/run.gd starts the game as Godot does and marks its last frame: a game whose shutdown blocks is stopped a short
    # grace after it, and ffmpeg reads the recording Godot never closed (#471).
    $engine = @('--path', $Info.ProjectDir) + $driver +
        @('--write-movie', $movie, '--fixed-fps', "$($script:ClipFps)", '--quit-after', "$frames") + @(Get-RunWrapperArgs $Info.ProjectDir) + $(if ($Scene) { $Scene }) + $(if ($GameArgs) { @('--') + $GameArgs })
    Start-LogGroup "Record $(if ($Scene) { $Scene } else { 'the main scene' }) for $Seconds s$(if ($Skip) { ", after its first $Skip s" })"
    $code = Invoke-Logged $env:GODOT_BIN $engine $log -DoneLine $script:RunDoneLine -Environment @{ HYPERDOT_RUN_FRAMES = $frames; HYPERDOT_RUN_RENDERER = '1' }
    Stop-LogGroup
    $lateExit = Get-LateExit $code 'the last frame' 'the clip is kept'
    if ($lateExit -or -not $script:JsonDoc.Contains('lateExit')) { Set-JsonField lateExit $lateExit }
    if ((-not $lateExit -and $code -ne 0) -or -not (Test-Path -LiteralPath $movie)) { Stop-GodotCi "Godot exited with $code while recording; see $log" 'clip-failed' }

    # ffmpeg's messages go to the clip's log too, so "see <log>" finds them.
    $toLog = { param($Line) Write-RunLog "$Line"; Add-Content -LiteralPath $log -Value "ffmpeg: $Line" }
    $source = Get-ClipSize $movie
    $scale = Get-ClipScale $Resolution $source (Test-PixelArtProject $godotProject)
    $content = Measure-ClipContent $movie ([double]::Parse($skipAt, [cultureinfo]::InvariantCulture)) $Seconds
    & ffmpeg -hide_banner -loglevel error -y -ss $skipAt -i $movie -vf $($scale.filter) -c:v libx264 -preset veryfast -crf 23 -pix_fmt yuv420p -movflags +faststart -c:a aac -b:a 128k $mp4 2>&1 |
        ForEach-Object { & $toLog $_ }
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $mp4)) { Stop-GodotCi "ffmpeg could not encode $movie as MP4; see $log" 'clip-failed' }
    $size = Get-ClipSize $mp4
    if (-not $size -and $source) { Stop-GodotCi "The clip has no frames: the game ended within the $Skip s that -Skip leaves out; see $log" 'clip-failed' }
    $palette = "fps=$($script:ClipGifFps),scale=$($script:ClipGifWidth):-2:flags=lanczos,split[a][b];[a]palettegen[p];[b][p]paletteuse"
    & ffmpeg -hide_banner -loglevel error -y -ss $skipAt -i $movie -vf $palette -loop 0 $gif 2>&1 | ForEach-Object { & $toLog $_ }
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $gif)) { Stop-GodotCi "ffmpeg could not make a GIF of $movie; see $log" 'clip-failed' }
    Remove-Item -LiteralPath $movie

    $drawn = @(Get-Content -LiteralPath $log | Where-Object { $_ -match '^@@run renderer (\w+)$' } | ForEach-Object { $_ -replace '^@@run renderer ', '' } | Select-Object -First 1)
    $drawn = if ($drawn.Count) { $drawn[0] } else { $null }
    $wanted = if ($godotProject -match '(?m)^renderer/rendering_method="(?<r>[^"]+)"') { $Matches.r } else { 'forward_plus' }
    $warnings = [System.Collections.Generic.List[string]]::new()
    if ($drawn -and $drawn -ne $wanted) {
        $name1, $name2 = @($drawn, $wanted | ForEach-Object { if ($script:ClipRendererNames.ContainsKey($_)) { $script:ClipRendererNames[$_] } else { $_ } })
        $warnings.Add("Recorded with the $name1 renderer, not the project's $name2`: effects only $name2 draws are missing. Record store footage on a computer with a GPU, or with -Renderer project (needs Vulkan)")
    }
    if ($content) {
        if ($content.black -ge $Seconds / 2) { $warnings.Add("The clip is black for $($content.black) of its $Seconds s: is it the right scene, and does it need -Skip?") }
        elseif ($content.blackStart -ge 0.25) { $warnings.Add("The clip starts with $($content.blackStart) s of black: -Skip $([math]::Ceiling($Skip + $content.blackStart)) starts past it") }
        if ($content.black -lt $Seconds / 2 -and $content.frozen -ge $Seconds / 2) { $warnings.Add("Nothing moves for $($content.frozen) of the clip's $Seconds s (a loading screen or a title card?): -Skip starts later, -GameArgs can start the action") }
    }
    $result = [ordered]@{
        name = $name; scene = $(if ($Scene) { $Scene } else { 'main scene' }); seconds = $Seconds; skip = $Skip; fps = $script:ClipFps; gameArgs = @($GameArgs)
        mp4 = $mp4; gif = $gif; log = $log; width = $(if ($size) { $size.width } else { $null }); height = $(if ($size) { $size.height } else { $null })
        sourceWidth = $(if ($source) { $source.width } else { $null }); sourceHeight = $(if ($source) { $source.height } else { $null })
        scaled = $(if ($size -and $source) { $size.width -ne $source.width -or $size.height -ne $source.height } else { $null }); padded = $scale.padded
        renderer = $drawn; projectRenderer = $wanted; content = $content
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
