#!/usr/bin/env pwsh
<#
.SYNOPSIS
    Says what the automatic run of .github/workflows/release.yml releases after Self-test passed on a commit of main: the
    highest `## x.y.z - ` section of CHANGELOG.md at that commit, when v<x.y.z> is not a tag on origin yet and that commit
    is the one that added the section (the merged release pull request), or a later one whose tag would carry the same
    notes. Held by tests/Test-ReleasePr.ps1.

.DESCRIPTION
    Prints one line of JSON: {"release": true|false, "version": "x.y.z", "sha": "...", "reason": "..."}. The commit that
    added the section is released. A later commit is released instead only when CHANGELOG.md is unchanged there and
    changelog.d/ holds no fragment, so nothing in it is missing from the notes: whichever of their runs passes first tags
    it. That rescues a release commit whose tag GitHub refuses (a later merge changed .github/workflows, and the token may
    not push a tag whose workflow files differ from main's) or whose own run failed. A later commit with fragments does not
    get the tag (its changes would ship in a release whose notes leave them out): re-run the release commit's run, or run
    Release by hand with the version and the commit.

.EXAMPLE
    pwsh .github/scripts/Get-PendingRelease.ps1 -Sha $sha
#>
param(
    [Parameter(Mandatory)][ValidatePattern('\A[0-9a-f]{40}\z')][string]$Sha,
    [string]$Remote = 'origin'
)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

function Write-Decision([bool]$Release, [string]$Version, [string]$Reason) {
    ConvertTo-Json -Compress -Depth 3 -InputObject ([ordered]@{ release = $Release; version = $Version; sha = $Sha; reason = $Reason })
}
# Why $Sha may not release a version that $Added brought, or $null when it may.
function Get-FallForwardRefusal([string]$Version, [string]$Added) {
    if (-not $Added) { return 'no commit added the section' }
    # The whole CHANGELOG.md, not only the section: text under "## Unreleased" also becomes release notes (Update-Changelog.ps1).
    $blobs = @(git rev-parse "$($Added):CHANGELOG.md" "$($Sha):CHANGELOG.md")
    if ($LASTEXITCODE -ne 0) { throw "git rev-parse CHANGELOG.md failed (exit code $LASTEXITCODE)" }
    if ($blobs[0] -ne $blobs[1]) { return 'CHANGELOG.md changed since' }
    $listed = @(git ls-tree --name-only $Sha -- changelog.d/)
    if ($LASTEXITCODE -ne 0) { throw "git ls-tree $Sha changelog.d/ failed (exit code $LASTEXITCODE)" }
    $fragments = @(foreach ($f in $listed) { if ($f -ne 'changelog.d/README.md') { $f } })
    if ($fragments.Count -gt 0) { return "changelog.d/ holds $($fragments -join ', ')" }
    return $null
}
$text = (git show "$($Sha):CHANGELOG.md") -join "`n"
if ($LASTEXITCODE -ne 0) { throw "git show $($Sha):CHANGELOG.md failed (exit code $LASTEXITCODE)" }
$latest = $null
foreach ($m in [regex]::Matches($text, '(?m)^## ([0-9]+)\.([0-9]+)\.([0-9]+) - ')) {
    $v = [version]::new([int]$m.Groups[1].Value, [int]$m.Groups[2].Value, [int]$m.Groups[3].Value)
    if ($null -eq $latest -or $v -gt $latest) { $latest = $v }
}
if ($null -eq $latest) { Write-Decision $false '' 'CHANGELOG.md has no released section'; exit 0 }
$version = "$latest"

$tagged = @(git ls-remote --tags $Remote "refs/tags/v$version")
if ($LASTEXITCODE -ne 0) { throw "git ls-remote $Remote failed (exit code $LASTEXITCODE)" }
if ($tagged.Count -gt 0) { Write-Decision $false $version "v$version is already released"; exit 0 }

# -S finds the commit that changed how often the heading occurs: the one that added it. --first-parent keeps to main's own
# commits, so a release pull request merged with a merge commit (not squashed) names the merge, the commit Self-test ran on.
$added = "$(git log -1 --first-parent --format=%H -S "## $version - " $Sha -- CHANGELOG.md)".Trim()
if ($LASTEXITCODE -ne 0) { throw "git log -S failed (exit code $LASTEXITCODE)" }
if ($added -ne $Sha) {
    # A later commit releases the version itself when its tag would read the same as the release commit's: CHANGELOG.md is
    # unchanged and changelog.d/ holds no fragment (what came after has no entry the notes leave out). That covers a release
    # commit whose tag GitHub refuses because a later merge changed .github/workflows (the token may not push a tag whose
    # workflow files differ from main's), and a release commit whose own run failed or was cancelled.
    $why = Get-FallForwardRefusal $version $added
    if (-not $why) {
        Write-Decision $true $version "the $version section came with $added and CHANGELOG.md is unchanged at $Sha, and changelog.d/ holds no fragment, so $Sha releases it"
        exit 0
    }
    Write-Decision $false $version "the $version section came with $added, so the Self-test run of that commit releases it, and $Sha does not ($why); if that run failed, re-run it, or run Release by hand with version $version and sha $added"
    exit 0
}
Write-Decision $true $version "$Sha added the $version section, which has no tag yet"
