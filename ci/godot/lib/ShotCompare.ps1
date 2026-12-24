# shot -Baseline at full resolution (issue 393): each picture's pixels are counted by how far they moved from the baseline
# (the largest change of the three channels, 0 to 255, tools/Palette.cs PictureDiff), and judged by shot-tolerances.json
# in the -Baseline folder when there is one. docs/shot-tolerances.md has the format and the reasons for it.

# The bands a comparison reports: 1 to 15 one by one (where renderers and drivers differ), then coarser ones.
$script:ShotBands = @(@(1..15 | ForEach-Object { , @($_, $_) }) + @(, @(16, 31)) + @(, @(32, 63)) + @(, @(64, 127)) + @(, @(128, 255)))
$script:ShotToleranceFile = 'shot-tolerances.json'
$script:ShotToleranceRuleKeys = 'shot', 'method', 'device', 'allow', 'reason'
# With no rule for a picture (and no -MaxChangedPercent): no pixel 3 or more off. 1 and 2 are rounding and dithering.
$script:ShotStrictAllow = [ordered]@{ '3+' = 0 }

# The non-empty bands of a histogram, in order: "1" to "15", "16-31", "32-63", "64-127", "128+".
function Get-ShotBands([long[]]$Histogram) {
    $bands = [ordered]@{}
    foreach ($band in $script:ShotBands) {
        $low = $band[0]; $high = $band[1]
        $sum = [long]0
        for ($d = $low; $d -le $high; $d++) { $sum += $Histogram[$d] }
        if ($sum -eq 0) { continue }
        $name = if ($low -eq $high) { "$low" } elseif ($high -eq 255) { "$low+" } else { "$low-$high" }
        $bands[$name] = $sum
    }
    return $bands
}

# An allow key: "5" (exactly 5 off), "3-15" (3 to 15) or "16+" (16 or more). $null when it is none of these, or outside 1-255.
function ConvertFrom-ShotBandKey([string]$Key) {
    $low = $null; $high = $null
    if ($Key -match '^(?<n>\d{1,3})$') { $low = [int]$Matches.n; $high = $low }
    elseif ($Key -match '^(?<a>\d{1,3})-(?<b>\d{1,3})$') { $low = [int]$Matches.a; $high = [int]$Matches.b }
    elseif ($Key -match '^(?<a>\d{1,3})\+$') { $low = [int]$Matches.a; $high = 255 }
    if ($null -eq $low -or $low -lt 1 -or $high -gt 255 -or $low -gt $high) { return $null }
    return [pscustomobject]@{ Low = $low; High = $high }
}

# shot-tolerances.json in the -Baseline folder. Returns File ($null when there is none), Rules and Problems.
function Read-ShotTolerances([string]$BaselineDir) {
    $file = Join-Path $BaselineDir $script:ShotToleranceFile
    $rules = [System.Collections.Generic.List[object]]::new()
    $problems = [System.Collections.Generic.List[string]]::new()
    if (-not (Test-Path -LiteralPath $file)) { return [pscustomobject]@{ File = $null; Rules = @(); Problems = @() } }
    $name = $script:ShotToleranceFile
    try { $doc = Get-Content -LiteralPath $file -Raw | ConvertFrom-Json -AsHashtable }
    catch { return [pscustomobject]@{ File = $file; Rules = @(); Problems = @("$name is not valid JSON: $($_.Exception.Message)") } }
    if ($doc -isnot [System.Collections.IDictionary] -or -not $doc.Contains('rules') -or $doc['rules'] -isnot [System.Collections.IList]) {
        return [pscustomobject]@{ File = $file; Rules = @(); Problems = @("$name must be an object with ""rules"": a list of rules") }
    }
    foreach ($key in $doc.Keys) { if ($key -cne 'rules') { $problems.Add("$name has an unknown key '$key' (only ""rules"")") } }
    $index = 0
    foreach ($entry in $doc['rules']) {
        $index++
        $where = "$name rule $index"
        if ($entry -isnot [System.Collections.IDictionary]) { $problems.Add("$where is not an object"); continue }
        foreach ($key in $entry.Keys) { if ($key -cnotin $script:ShotToleranceRuleKeys) { $problems.Add("$where has an unknown key '$key' (known: $($script:ShotToleranceRuleKeys -join ', '))") } }
        foreach ($key in 'shot', 'reason') {
            if (-not $entry.Contains($key) -or $entry[$key] -isnot [string] -or -not $entry[$key].Trim()) { $problems.Add("$where needs ""$key"", a non-empty string") }
        }
        foreach ($key in 'method', 'device') {
            if ($entry.Contains($key) -and ($entry[$key] -isnot [string] -or -not $entry[$key].Trim())) { $problems.Add("$where`: ""$key"" must be a non-empty string when given") }
        }
        $allow = [ordered]@{}
        if (-not $entry.Contains('allow') -or $entry['allow'] -isnot [System.Collections.IDictionary] -or $entry['allow'].Count -eq 0) {
            $problems.Add("$where needs ""allow"": bands to pixel counts, e.g. { ""1-2"": 500, ""3+"": 0 }")
        } else {
            foreach ($band in $entry['allow'].Keys) {
                $count = $entry['allow'][$band]
                if (-not (ConvertFrom-ShotBandKey $band)) { $problems.Add("$where`: allow band '$band' is not ""n"", ""a-b"" or ""a+"" with differences from 1 to 255"); continue }
                if ($count -isnot [int] -and $count -isnot [long] -or $count -lt 0) { $problems.Add("$where`: allow ""$band"" must be a whole number of pixels, 0 or more"); continue }
                $allow[$band] = [long]$count
            }
        }
        $rules.Add([ordered]@{ index = $index; shot = [string]$entry['shot']; method = $(if ($entry.Contains('method')) { [string]$entry['method'] } else { $null })
                device = $(if ($entry.Contains('device')) { [string]$entry['device'] } else { $null }); allow = $allow; reason = [string]$entry['reason'] })
    }
    return [pscustomobject]@{ File = $file; Rules = $rules.ToArray(); Problems = $problems.ToArray() }
}

# A picture's name in the rules: its file name without .png and without the size -NameBySize adds (main.1920x1080.png is
# main, main.fr.png is main.fr), so a rule holds with and without -NameBySize.
function Get-ShotName([string]$File) {
    return ((Split-Path $File -Leaf) -replace '\.png$', '' -replace '\.\d+x\d+$', '')
}

# * and ? as in art.json, anything else literal; case does not matter (device names differ in case between drivers).
function Test-ShotGlob([string]$Value, [string]$Glob) {
    $pattern = '^' + ([regex]::Escape($Glob) -replace '\\\*', '.*' -replace '\\\?', '.') + '$'
    return [regex]::IsMatch($Value, $pattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
}

# Whether a rule's method and device hold for this run: one it names must match what drew the pictures.
function Test-ShotRuleRenderer($Rule, $Rendering) {
    if ($Rule.method -and -not ($Rendering.method -and (Test-ShotGlob $Rendering.method $Rule.method))) { return $false }
    if ($Rule.device -and -not ($Rendering.device -and (Test-ShotGlob $Rendering.device $Rule.device))) { return $false }
    return $true
}

# The rule for one picture: the most specific that matches, device over method over a named shot over "default"; on a
# tie the first in the file. $null when none does.
function Select-ShotTolerance([object[]]$Rules, [string]$Name, $Rendering) {
    $best = $null; $bestScore = -1
    foreach ($rule in $Rules) {
        $isDefault = $rule.shot -ceq 'default'
        if (-not $isDefault -and -not (Test-ShotGlob $Name $rule.shot)) { continue }
        if (-not (Test-ShotRuleRenderer $rule $Rendering)) { continue }
        $score = $(if ($rule.device) { 8 } else { 0 }) + $(if ($rule.method) { 4 } else { 0 }) + $(if ($isDefault) { 0 } else { 1 })
        if ($score -gt $bestScore) { $best = $rule; $bestScore = $score }
    }
    return $best
}

# Each band of an allowance against the histogram: band, pixels, allowed, over. Differences of 3 or more that no band of
# the allowance names are allowed none ("other 3+"), so { "1-2": 500 } does not let everything else through; 1 and 2 not
# named are free.
function Test-ShotAllowance([long[]]$Histogram, $Allow) {
    $covered = [bool[]]::new(256)
    $results = [System.Collections.Generic.List[object]]::new()
    foreach ($band in $Allow.Keys) {
        $range = ConvertFrom-ShotBandKey $band
        $sum = [long]0
        for ($d = $range.Low; $d -le $range.High; $d++) { $sum += $Histogram[$d]; $covered[$d] = $true }
        $results.Add([ordered]@{ band = $band; pixels = $sum; allowed = [long]$Allow[$band]; over = $sum -gt $Allow[$band] })
    }
    $other = [long]0
    for ($d = 3; $d -le 255; $d++) { if (-not $covered[$d]) { $other += $Histogram[$d] } }
    if ($other -gt 0) { $results.Add([ordered]@{ band = 'other 3+'; pixels = $other; allowed = [long]0; over = $true }) }
    return $results.ToArray()
}

# The pictures in a baseline folder, by file name, without the ones shot derives from a picture (its comparison, views and measurements).
function Get-ShotBaselineNames([string]$BaselineDir) {
    return @(Get-ChildItem -LiteralPath $BaselineDir -File -Filter '*.png' | Where-Object { $_.Name -notmatch '\.(compare|standout|background|silhouette|protan|deutan|tritan|achroma|palette)\.png$' } | ForEach-Object { $_.Name })
}

# Up to five names, then how many more.
function Format-ShotNames([string[]]$Names) {
    return "$(@($Names | Select-Object -First 5) -join ', ')$(if ($Names.Count -gt 5) { " and $($Names.Count - 5) more" })"
}

# The pictures of this run that had no baseline picture, by file name (issue 533).
function Get-ShotsWithoutBaseline([object[]]$Shots) {
    return @(foreach ($shot in $Shots) { if (-not $shot.Contains('compare') -or -not $shot.compare.image) { Split-Path $shot.file -Leaf } })
}

# Why a limit that compared nothing fails: what was looked for, what the folder has instead, and how baselines are made.
function Format-ShotNoBaseline([string[]]$Names, [string]$BaselineDir) {
    $has = @(Get-ShotBaselineNames $BaselineDir)
    return "No picture had a baseline, so nothing was compared: $BaselineDir has no $(Format-ShotNames $Names) ($(if ($has) { "it has $(Format-ShotNames $has)" } else { 'it has no pictures' })). " +
        'Give the folder of the earlier pictures, taken with the same scenes or flow, -Resolution and -NameBySize; to make the baselines, run shot once with -Output set to that folder and without -Baseline'
}

# Rules that apply to this run's renderer and name a picture the baseline folder does not have: left behind by a renamed
# or removed scene. A rule for another renderer, or for a scene this run left out with -Scene, is not stale.
function Get-ShotStaleRules([object[]]$Rules, [string]$BaselineDir, $Rendering) {
    $names = @(Get-ShotBaselineNames $BaselineDir | ForEach-Object { Get-ShotName $_ })
    return @(foreach ($rule in $Rules) {
        if ($rule.shot -ceq 'default' -or -not (Test-ShotRuleRenderer $rule $Rendering)) { continue }
        if (@($names | Where-Object { Test-ShotGlob $_ $rule.shot }).Count -eq 0) { $rule }
    })
}

# How a rule reads in a message and in the JSON: its shot, method and device.
function Format-ShotRule($Rule) {
    $parts = @("shot '$($Rule.shot)'") + @(if ($Rule.method) { "method '$($Rule.method)'" }) + @(if ($Rule.device) { "device '$($Rule.device)'" })
    return "rule $($Rule.index) ($($parts -join ', '))"
}

# Judges each compared picture by its rule (or -MaxChangedPercent, or the strict default when no rule matches) and adds
# shots[].compare.tolerance: by (rule, max-changed-percent or strict), rule, reason, bands (each with its pixels and what
# is allowed, the headroom), ok and failure. Also warns about stale rules and sets shotTolerances in the JSON.
function Set-ShotTolerances([object[]]$Shots, $Tolerances, [hashtable]$Histograms, $Rendering, [string]$BaselineDir, [double]$MaxChangedPercent) {
    foreach ($shot in $Shots) {
        if (-not $shot.Contains('compare') -or -not $shot.compare.image -or $shot.compare.sizeChanged -or -not $Histograms.ContainsKey($shot.file)) { continue }
        $rule = Select-ShotTolerance $Tolerances.Rules (Get-ShotName $shot.file) $Rendering
        $by = if ($rule) { 'rule' } elseif ($MaxChangedPercent -ge 0) { 'max-changed-percent' } else { 'strict' }
        $reason = switch ($by) {
            'rule' { $rule.reason }
            'max-changed-percent' { "no rule matches, so -MaxChangedPercent $MaxChangedPercent holds" }
            default { 'no rule matches, so no pixel may be 3 or more off' }
        }
        $bands = @(); $failure = $null
        if ($by -eq 'max-changed-percent') {
            if ($shot.compare.changedPercent -gt $MaxChangedPercent) { $failure = "$($shot.compare.changedPercent)% changed, $MaxChangedPercent% allowed ($reason)" }
        } else {
            $bands = @(Test-ShotAllowance $Histograms[$shot.file] $(if ($rule) { $rule.allow } else { $script:ShotStrictAllow }))
            $over = @($bands | Where-Object { $_.over })
            if ($over.Count) {
                $what = @($over | ForEach-Object { "$($_.pixels) pixel(s) $($_.band) off, $($_.allowed) allowed" }) -join ', '
                $failure = "$what ($(if ($rule) { "$(Format-ShotRule $rule): $reason" } else { $reason }))"
            }
        }
        $shot.compare['tolerance'] = [ordered]@{
            by = $by
            rule = $(if ($rule) { [ordered]@{ index = $rule.index; shot = $rule.shot; method = $rule.method; device = $rule.device } } else { $null })
            reason = $reason; bands = $bands; ok = $null -eq $failure; failure = $failure
        }
        $room = @($bands | ForEach-Object { "$($_.band): $($_.pixels) of $($_.allowed)" }) -join ', '
        Write-CiLog "  $(Split-Path $shot.file -Leaf): $(if ($rule) { Format-ShotRule $rule } else { $by })$(if ($room) { " - $room" })$(if ($failure) { ' - OVER' })"
    }
    $stale = @(Get-ShotStaleRules $Tolerances.Rules $BaselineDir $Rendering)
    foreach ($rule in $stale) {
        Write-CiLog "WARN: $($script:ShotToleranceFile) $(Format-ShotRule $rule) applies to this renderer but matches no picture in -Baseline: remove it, or fix its shot"
    }
    Set-JsonField shotTolerances ([ordered]@{ file = $Tolerances.File; rules = @($Tolerances.Rules).Count; stale = @($stale | ForEach-Object { Format-ShotRule $_ }) })
}
