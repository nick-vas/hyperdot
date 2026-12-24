# The `layout` runner: the game's screens laid out on phones, a tablet and an ultrawide monitor, headless. It fails on
# Controls and TouchScreenButtons that are off screen, inside a notch or the system bars (unless the game moves them out
# through a SafeArea autoload), or too small to touch (Android: 48 dp; Apple: 44 pt) or to click (WCAG 2.2: 24 CSS px).
# With minControlDp set, also on-screen game controls (TouchScreenButtons, Controls in the group "touch_control") under
# that size on touch profiles: controls pressed without looking need more than buttons the player looks at (75 suggested).
# layout.json in the project turns it on:
#   { "scenes": ["res://ui/menu.tscn"], "profiles": ["phone_portrait", "phone_landscape", "tablet", "ultrawide",
#     "foldable:1812x2176@374:touch:insets=0,96,0,48"], "minTouchDp": 48, "minPointerPx": 24, "minControlDp": 75,
#     "checks": ["off-screen", "unsafe-area", "small-target", "small-control"] }
# The game's autoloads (a HUD, a pause menu) are checked with the scenes, unless "autoloads" is false.
# One JUnit case per profile, or per profile, scene and node when something is wrong, and a failing one for a listed screen
# whose buttons, inputs and text are all hidden (Get-UnseenScreens in TextSize.ps1).

# Settings a command forces over layout.json for one run (deck: the steam_deck profile, off-screen only), by name.
$script:LayoutOverride = @{}
# The built-in profiles of layout.gd (tests/Test-Layout.ps1 holds them to it): touch screens, all with insets, and the others, with none.
$script:LayoutTouchProfiles = 'phone_portrait', 'phone_landscape', 'tablet'
$script:LayoutPointerProfiles = 'ultrawide', 'steam_deck'
function Get-LayoutConfig([string]$ProjectDir) {
    $config = [ordered]@{ scenes = @(); profiles = @('phone_portrait', 'phone_landscape', 'tablet', 'ultrawide'); minTouchDp = 48.0
        minPointerPx = 24.0; minControlDp = 0.0; checks = @('off-screen', 'unsafe-area', 'small-target', 'small-control'); autoloads = $true }
    $file = Join-Path $ProjectDir 'layout.json'
    if (Test-Path -LiteralPath $file) {
        try { $custom = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json -AsHashtable }
        catch { Stop-GodotCi "layout.json is not valid JSON: $($_.Exception.Message)" 'invalid-arguments' }
        if ($custom -isnot [System.Collections.IDictionary]) { Stop-GodotCi 'layout.json must be an object with settings such as "scenes"' 'invalid-arguments' }
        Remove-CommentKeys $custom
        foreach ($key in @($custom.Keys)) {
            if (-not $config.Contains($key)) { Stop-GodotCi "layout.json: unknown setting '$key' (settings: $($config.Keys -join ', '))" 'invalid-arguments' }
            $config[$key] = $custom[$key]
        }
    }
    foreach ($key in @($script:LayoutOverride.Keys)) { $config[$key] = $script:LayoutOverride[$key] }
    foreach ($key in 'minTouchDp', 'minPointerPx', 'minControlDp') { $config[$key] = ConvertTo-SettingNumber $config[$key] 'layout.json' $key }
    if (@($config.checks).Count -eq 0) { Stop-GodotCi 'layout.json: "checks" is empty, so nothing would be checked: list at least one of off-screen, unsafe-area, small-target, small-control, or leave it out for all' 'invalid-arguments' }
    foreach ($check in @($config.checks)) {
        # Case-sensitive, as layout.gd compares them: "Off-Screen" would check nothing.
        if ("$check" -cnotin 'off-screen', 'unsafe-area', 'small-target', 'small-control') { Stop-GodotCi "layout.json: unknown check '$check' (off-screen, unsafe-area, small-target, small-control)" 'invalid-arguments' }
    }
    $config.autoloads = ConvertTo-AutoloadArgument $config.autoloads 'layout.json'
    # As layout.gd takes them: joined with ";", and the spaces around each dropped.
    $config.profiles = @(foreach ($text in @($config.profiles)) { "$text" -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ } })
    if ($config.profiles.Count -eq 0) { Stop-GodotCi 'layout.json: "profiles" is empty' 'invalid-arguments' }
    # layout.gd refuses a profile whose name or size it cannot read, but skips a part it does not know (no "touch": judged as a
    # mouse screen) and reads an inset that is not a number as 0.
    $touch = $pointer = $insets = $false
    foreach ($profileText in $config.profiles) {
        $parts = @("$profileText" -split ':' | Select-Object -Skip 2 | Where-Object { $_.Trim() })
        foreach ($part in $parts) {
            if ($part -cnotmatch '^(touch|insets=\s*\d+(\.\d+)?\s*(,\s*\d+(\.\d+)?\s*){3})$') {
                Stop-GodotCi "layout.json: profile '$profileText' has the part '$part', which is neither touch nor insets=LEFT,TOP,RIGHT,BOTTOM in pixels" 'invalid-arguments'
            }
        }
        if ($script:LayoutTouchProfiles -ccontains $profileText) { $touch = $insets = $true }
        elseif ($script:LayoutPointerProfiles -ccontains $profileText) { $pointer = $true }
        elseif ($profileText -notmatch ':') { $touch = $pointer = $insets = $true }   # no such profile: layout.gd says so
        else {
            if ($parts -ccontains 'touch') { $touch = $true } else { $pointer = $true }
            if (@($parts | Where-Object { $_ -match '^insets=.*[1-9]' }).Count) { $insets = $true }
        }
    }
    # A check that cannot find anything on these profiles with these limits; one of the others must be left.
    $live = @(foreach ($check in @($config.checks)) {
        if ($check -eq 'off-screen' -or ($check -eq 'unsafe-area' -and $insets) -or ($check -eq 'small-control' -and $touch -and $config.minControlDp -gt 0) -or
            ($check -eq 'small-target' -and (($touch -and $config.minTouchDp -gt 0) -or ($pointer -and $config.minPointerPx -gt 0)))) { $check }
    })
    if ($live.Count -eq 0) {
        Stop-GodotCi "layout.json: ""checks"" ($(@($config.checks) -join ', ')) leaves nothing to check on $($config.profiles -join ', '): small-target needs ""minTouchDp"" above 0 and a touch profile, or ""minPointerPx"" above 0 and one without touch; small-control ""minControlDp"" above 0 and a touch profile; unsafe-area a profile with insets" 'invalid-arguments'
    }
    return $config
}

# The tool's output as JUnit cases: a passing case per clean profile, and one failing case per profile, scene and node
# ("phone_portrait res://ui/menu.tscn TopBar/Pause") with every problem found for it, so each reaches the summary.
function ConvertFrom-LayoutLog([string[]]$Lines, $Config) {
    $byProfile = [ordered]@{}
    foreach ($profileText in @($Config.profiles)) { $byProfile[("$profileText" -split ':')[0]] = [ordered]@{} }
    $errors = [System.Collections.Generic.List[string]]::new()
    $warnings = [System.Collections.Generic.List[object]]::new()
    $checked = 0
    foreach ($line in $Lines) {
        if ($line -match '^@@layout ([^|]+)\|([^|]+)\|([^|]*)\|([a-z-]+)\|(.*)$') {
            $name, $where = $Matches[1], "$($Matches[2]) $($Matches[3])"
            if (-not $byProfile.Contains($name)) { $byProfile[$name] = [ordered]@{} }
            if (-not $byProfile[$name].Contains($where)) { $byProfile[$name][$where] = [System.Collections.Generic.List[string]]::new() }
            $problem = "$($Matches[4]): $($Matches[5])"
            if (-not $byProfile[$name][$where].Contains($problem)) { $byProfile[$name][$where].Add($problem) }
        } elseif ($line -match '^@@layout-parked ([^|]+)\|([^|]+)\|([^|]*)\|(.*)$') {
            # An autoload's toast or drawer waits off screen: a warning, once, with the first profile it is off on.
            $who, $what, $detail = $Matches[2], $Matches[3], "$($Matches[4]) on $($Matches[1])"
            if (-not @($warnings | Where-Object { $_.file -eq $who -and $_.message.StartsWith("$what is ") }).Count) {
                $warnings.Add([ordered]@{ rule = 'autoload-off-screen'; severity = 'warning'; file = $who; line = $null; message = "$what is entirely off screen: $detail" })
            }
        } elseif ($line -match '^@@layout-checked \S+ (\d+)$') {
            $checked += [int]$Matches[1]
        } elseif ($line -match '^@@layout-error ([^|]+)\|(.*)$') {
            $errors.Add("$($Matches[1]): $($Matches[2])")
        }
    }
    $cases = @(foreach ($name in $byProfile.Keys) {
        if ($byProfile[$name].Count -eq 0) { @{ Name = $name; Failure = '' } }
        foreach ($where in $byProfile[$name].Keys) { @{ Name = "$name $where"; Failure = ($byProfile[$name][$where] -join '; '); Problems = @($byProfile[$name][$where]).Count } }
    })
    return [pscustomobject]@{ Cases = $cases; Errors = $errors.ToArray(); Checked = $checked; Warnings = $warnings.ToArray() }
}

function Invoke-LayoutRunner($Info, [string]$ResultsDir) {
    $config = Get-LayoutConfig $Info.ProjectDir
    $scenes = @($config.scenes)
    if ($scenes.Count -eq 0) {
        $projectGodot = Get-Content -LiteralPath (Join-Path $Info.ProjectDir 'project.godot') -Raw
        $main = [regex]::Match($projectGodot, '(?m)^run/main_scene="([^"]+)"')
        if (-not $main.Success) { Stop-GodotCi 'layout runner: no scenes to lay out (set a main scene, or "scenes" in layout.json)' 'invalid-arguments' }
        $scenes = @($main.Groups[1].Value)
    }
    $tool = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '../tools/layout.gd')).Path -replace '\\', '/'
    $log = Join-Path $ResultsDir 'layout.log'
    Start-LogGroup "Layout on $(@($config.profiles) -join ', ')"
    $code = Invoke-Logged $env:GODOT_BIN @('--headless', '--path', $Info.ProjectDir, '-s', $tool, '--',
        "--scenes=$($scenes -join ',')", "--profiles=$(@($config.profiles) -join ';')", "--min-dp=$($config.minTouchDp)",
        "--min-css=$($config.minPointerPx)", "--min-control-dp=$($config.minControlDp)", "--checks=$(@($config.checks) -join ',')",
        "--autoloads=$($config.autoloads)") $log -DoneLine '^@@layout done$'
    Stop-LogGroup
    # After "@@layout done" Godot gets a short grace to exit; one stopped then is judged on what it printed, and a warning (#471).
    if (Get-LateExit $code 'the last profile' 'every scene it laid out is judged') { $code = 0 }
    $lines = @(Get-Content -LiteralPath $log)
    $result = ConvertFrom-LayoutLog $lines $config
    $unseen = Get-UnseenScreens $lines 'layout' 'button, input or text'
    # The hidden screens first: -Json keeps the first 10 failures.
    $cases = @(foreach ($name in $unseen.Failures.Keys) { @{ Name = $name; Failure = $unseen.Failures[$name] } }) + @($result.Cases)
    $warnings = @($result.Warnings) + @($unseen.Warnings)
    $problems = @($result.Errors) + @(Get-GodotLogErrors $log)
    if ($code -ne 0) { $problems = @("Godot exited with $code") + $problems }
    if ($problems) { $cases += @{ Name = 'run'; Failure = ($problems -join "`n") } }
    elseif ($result.Checked -eq 0) { $cases += @{ Name = 'run'; Failure = "no visible buttons, inputs or text found on $($scenes -join ', ')" } }
    Write-JUnitCases (Join-Path $ResultsDir 'layout.junit.xml') 'layout' $cases
    ConvertTo-Json -InputObject $warnings -Depth 4 | Set-Content -LiteralPath (Join-Path $ResultsDir 'findings.json') -Encoding utf8
    foreach ($w in $warnings) { Write-CiLog "layout warning $($w.file): $($w.message)" }
    return 0
}
