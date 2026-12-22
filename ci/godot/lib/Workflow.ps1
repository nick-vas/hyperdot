# Which kit command to run now: ci/godot/workflow.json holds the rules, status reports the result as suggestedCommands.
# docs/workflow.md is the same table for people. Nothing here runs a command or writes a file.

function Read-WorkflowTable {
    return Get-Content -LiteralPath (Join-Path $PSScriptRoot '../workflow.json') -Raw | ConvertFrom-Json -Depth 8
}

# The stage (0 concept to 6 post-launch) of a plan phase id, or $null for a phase the table does not know (a plan edited by hand).
function Get-WorkflowStage($Table, [string]$PhaseId) {
    if (-not $PhaseId -or -not $Table.stages.PSObject.Properties[$PhaseId]) { return $null }
    return [int]$Table.stages.$PhaseId
}

# $Runs: command -> its newest history entry (Get-LastRuns). $Files: FileInfo list of the project. $Now is a parameter for the test.
# $PhaseId is the plan's current phase: a rule's optional exceptPhases (wildcards, e.g. "jam-*") skips it in those phases,
# where the stage alone cannot tell a jam plan from a full one. A rule names a kit command ("command") or a skill ("skill",
# printed as /<skill>); runner-warnings fires when the latest test run's "runner" reported warnings (its runnerWarnings).
# only-content-newer is files-newer when, besides, $ContentOnly returns true: every change since the last passing full test
# run is content (Test-ContentOnly). It is a script block because the answer costs a few git calls, and most runs need none.
function Get-SuggestedCommands($Table, $Runs, [object[]]$Files, $Stage, [datetime]$Now = (Get-Date), [string]$PhaseId = '', [scriptblock]$ContentOnly = $null) {
    $found = [ordered]@{}
    foreach ($rule in $Table.rules) {
        $skill = $rule.PSObject.Properties['skill'] ? [string]$rule.skill : ''
        # A rule names a skill only with runner-warnings (Test-Workflow holds workflow.json to it); any other such rule is skipped.
        if ($skill -and $rule.trigger -ne 'runner-warnings') { continue }
        $key = $skill ? "/$skill" : [string]$rule.command
        if ($found.Contains($key)) { continue }
        $from = $rule.PSObject.Properties['fromStage'] ? [int]$rule.fromStage : $null
        if ($null -ne $from -and ($null -eq $Stage -or $Stage -lt $from)) { continue }
        $except = @($rule.PSObject.Properties['exceptPhases'] ? $rule.exceptPhases : @())
        if ($PhaseId -and @($except | Where-Object { $PhaseId -like $_ }).Count) { continue }
        $lastCommand = $rule.trigger -eq 'runner-warnings' ? "test:$($rule.runner)" : [string]$rule.command
        $last = $Runs.Contains($lastCommand) ? $Runs[$lastCommand] : $null
        $patterns = @($rule.PSObject.Properties['files'] ? $rule.files : @())
        # A loop and compiled wildcards, not a pipeline per file and pattern: a game has thousands of files and a rule several patterns.
        $wild = @($patterns | ForEach-Object { [System.Management.Automation.WildcardPattern]::new([string]$_, [System.Management.Automation.WildcardOptions]::IgnoreCase) })
        $matching = @(foreach ($file in $Files) {
            foreach ($w in $wild) { if ($w.IsMatch($file.Name)) { $file; break } }
        })
        $fire = switch ($rule.trigger) {
            'never-run' { -not $last -and ($patterns.Count -eq 0 -or $matching.Count -gt 0) }
            'failed-last' { $last -and -not $last.ok }
            { $_ -in 'files-newer', 'only-content-newer' } {
                $newest = $matching | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1
                $last -and $newest -and $newest.LastWriteTimeUtc -gt (ConvertTo-UtcTime $last.time) -and
                    ($rule.trigger -eq 'files-newer' -or ($ContentOnly -and (& $ContentOnly)))
            }
            'older-than' { $last -and ($Now.ToUniversalTime() - (ConvertTo-UtcTime $last.time)).TotalDays -gt [double]$rule.days }
            'runner-warnings' {
                $counts = ($last -and $last.PSObject.Properties['runnerWarnings']) ? $last.runnerWarnings : $null
                $counts -and $counts.PSObject.Properties[[string]$rule.runner] -and [int]$counts.([string]$rule.runner) -gt 0
            }
            default { $false }
        }
        if ($fire) {
            $entry = [ordered]@{ command = ($skill ? $null : [string]$rule.command); args = ($rule.PSObject.Properties['args'] ? [string]$rule.args : '')
                reason = [string]$rule.reason; rule = [string]$rule.id }
            if ($skill) { $entry['skill'] = $skill }
            $found[$key] = $entry
        }
    }
    return @($found.Values)
}
