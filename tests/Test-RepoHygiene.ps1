#!/usr/bin/env pwsh
# Self-test of doctor's repository checks (GameCI's troubleshooting, applied to Godot): Git LFS pointers left in place
# of assets, committed signing keys (the list is git's, so folders the file walk skips count too), API keys and .env files
# in tracked files (one invented key of each kind, UTF-16 included), names Windows cannot create, paths that differ only in case, and res:// paths whose
# case differs from the file, and a keep-aspect project whose STYLE.md lists resolutions of another shape. The broken project is made in a temporary folder: committed here, the reserved name and
# the case twins would break this repository's own checkout on Windows. Needs git; not Godot.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
$failures = @()

function New-Project([string]$Name) {
    $dir = Join-Path ([System.IO.Path]::GetTempPath()) "hygiene-$Name-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
    New-Item -ItemType Directory -Force (Join-Path $dir 'art') | Out-Null
    Set-Content -LiteralPath (Join-Path $dir 'project.godot') "config_version=5`n`n[application]`n`nconfig/name=`"Hygiene`"`nrun/main_scene=`"res://main.tscn`"`n"
    [System.IO.File]::WriteAllBytes((Join-Path $dir 'art/hero.png'), [byte[]](0x89, 0x50, 0x4E, 0x47) + [byte[]]::new(300))
    Set-Content -LiteralPath (Join-Path $dir 'main.tscn') "[gd_scene format=3]`n`n[ext_resource type=`"Texture2D`" path=`"res://art/hero.png`" id=`"1`"]`n`n[node name=`"Main`" type=`"Node2D`"]`n"
    & git -C $dir init -q
    return $dir
}

function Get-DoctorMessages([string]$Dir) {
    $json = & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') doctor -Project $Dir -Json 2>$null
    return @(($json | Out-String | ConvertFrom-Json).checks | ForEach-Object message)
}

$clean = New-Project 'clean'
& git -C $clean add -A
$messages = Get-DoctorMessages $clean
foreach ($pattern in 'LFS pointer', 'Signing keys', 'API keys', '\.env files', 'Windows cannot create', 'differ only in case', 'res:// paths whose case') {
    if ($messages -match $pattern) { $failures += "a clean project reported '$pattern': $($messages -match $pattern)" }
}

# A repository with no commits and nothing staged: git ls-files answers nothing, and the key scan reads the empty answer
# instead of failing on it (the wrapped result's .Lines threw "property not found" under strict mode, #747).
$empty = New-Project 'empty'
$emptyRaw = & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') doctor -Project $empty -Json 2>$null | Out-String
$emptyJson = if ($emptyRaw.Trim()) { $emptyRaw | ConvertFrom-Json } else { $null }
if (-not $emptyJson -or -not $emptyJson.PSObject.Properties['checks']) { $failures += "doctor should answer on a repository with no commits and nothing staged; got: $emptyRaw" }
$emptyMessages = @($emptyJson.checks | ForEach-Object message)
foreach ($pattern in 'Signing keys', 'API keys', '\.env files') {
    if ($emptyMessages -match $pattern) { $failures += "an empty repository reported '$pattern': $($emptyMessages -match $pattern)" }
}
Remove-Item -Recurse -Force $empty

$broken = New-Project 'broken'
Set-Content -LiteralPath (Join-Path $broken 'art/boss.png') "version https://git-lfs.github.com/spec/v1`noid sha256:4d7a214614ab2935c943f9e0ff69d22eadbb8f32b1258daaa5e2ca24d17e2393`nsize 12345`n" -NoNewline
[System.IO.File]::WriteAllBytes((Join-Path $broken 'release.keystore'), [byte[]](1, 2, 3))
[System.IO.File]::WriteAllBytes((Join-Path $broken 'local.p12'), [byte[]](1, 2, 3))   # not committed: fine
# A key in a folder with a non-ASCII name, which git quotes when it prints it ("cl\303\251s/..."); the name is written as
# code so this file stays ASCII.
$accented = 'cl' + [char]0xE9 + 's'
New-Item -ItemType Directory -Force (Join-Path $broken $accented) | Out-Null
[System.IO.File]::WriteAllBytes((Join-Path $broken "$accented/upload.keystore"), [byte[]](1, 2, 3))
# Keys in folders the file walk skips: .godot (where Godot keeps export_credentials.cfg), addons/, a .gdignore folder,
# and an upload.key. The list is git's, so all of them count (#723).
New-Item -ItemType Directory -Force (Join-Path $broken '.godot'), (Join-Path $broken 'addons'), (Join-Path $broken 'gdignore') | Out-Null
Set-Content -LiteralPath (Join-Path $broken '.godot/export_credentials.cfg') "credentials=`"pwd`"`n"
[System.IO.File]::WriteAllBytes((Join-Path $broken 'addons/deploy.keystore'), [byte[]](1, 2, 3))
Set-Content -LiteralPath (Join-Path $broken 'gdignore/.gdignore') ''
[System.IO.File]::WriteAllBytes((Join-Path $broken 'gdignore/keys.keystore'), [byte[]](1, 2, 3))
[System.IO.File]::WriteAllBytes((Join-Path $broken 'upload.key'), [byte[]](1, 2, 3))
if (-not $IsWindows) {
    Set-Content -LiteralPath (Join-Path $broken 'art/aux.txt') 'reserved'
    Set-Content -LiteralPath (Join-Path $broken 'art/Hero.png') 'twin'
}
Set-Content -LiteralPath (Join-Path $broken 'level.tscn') "[gd_scene format=3]`n`n[ext_resource type=`"Texture2D`" path=`"res://Art/hero.png`" id=`"1`"]`n`n[node name=`"Level`" type=`"Node2D`"]`n"
& git -C $broken add -- release.keystore "$accented/upload.keystore" .godot/export_credentials.cfg addons/deploy.keystore gdignore/.gdignore gdignore/keys.keystore upload.key
$messages = Get-DoctorMessages $broken
$expect = @(
    'Git LFS pointer files instead of assets \(LFS was not pulled\): art/boss\.png$'
    'Signing keys or login files are committed: .*release\.keystore'
    "Signing keys or login files are committed: .*$accented/upload\.keystore"
    'Signing keys or login files are committed: .*\.godot/export_credentials\.cfg'
    'Signing keys or login files are committed: .*addons/deploy\.keystore'
    'Signing keys or login files are committed: .*gdignore/keys\.keystore'
    'Signing keys or login files are committed: .*upload\.key'
    'res:// paths whose case differs from the file.*res://Art/hero\.png \(the file is res://art/hero\.png, in level\.tscn\)'
)
if (-not $IsWindows) {
    $expect += 'Names Windows cannot create.*art/aux\.txt$'
    $expect += 'Paths that differ only in case.*art/Hero\.png and art/hero\.png|art/hero\.png and art/Hero\.png'
}
foreach ($pattern in $expect) { if (-not ($messages -match $pattern)) { $failures += "doctor should report /$pattern/; got: $($messages -join ' | ')" } }
if ($messages -match 'local\.p12') { $failures += "an uncommitted key was reported: $($messages -match 'p12')" }

# Keys in tracked files, from the git root: a game in a folder of its repository, a key in the server code beside it. The
# keys are put together here so that this file holds none whole (doctor scans the kit's own repository for the examples).
$repo = Join-Path ([System.IO.Path]::GetTempPath()) "hygiene-keys-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
New-Item -ItemType Directory -Force (Join-Path $repo 'game/scripts'), (Join-Path $repo 'server'), (Join-Path $repo 'game/steam'), (Join-Path $repo 'notes') | Out-Null
Set-Content -LiteralPath (Join-Path $repo 'game/project.godot') "config_version=5`n`n[application]`n`nconfig/name=`"Keys`"`n"
$anthropic = 'sk-ant-' + 'api03-' + ('Ab9_-' * 19)
$github = 'gh' + 'p_' + ('x7' * 18)
$aws = 'AK' + 'IA' + 'QWERTYUIOPASDFGH'
Set-Content -LiteralPath (Join-Path $repo 'game/scripts/llm.gd') "extends Node`n`nconst KEY := `"$anthropic`"`n"
Set-Content -LiteralPath (Join-Path $repo 'server/deploy.js') "const token = '$github';`nconst id = `"$aws`";`n"
# A private key line is 64 base64 characters (70 in OpenSSH); doctor wants 40 after the header.
$keyLine = 'MIIEow' + ('IBAAKCAQEA0Z3V' * 4)
Set-Content -LiteralPath (Join-Path $repo 'server/id_rsa') ('-----BEGIN ' + "RSA PRIVATE KEY-----`n$keyLine`n-----END RSA PRIVATE KEY-----")
Set-Content -LiteralPath (Join-Path $repo 'server/.env') "STORE_KEY=1"
# A template, with AWS's documented example key (not a key), and an untracked .env; the example key beside a real one does
# not hide it.
$awsExample = 'AK' + 'IA' + 'IOSFODNN7EXAMPLE'
Set-Content -LiteralPath (Join-Path $repo '.env.example') "STORE_KEY=`nAWS_ACCESS_KEY_ID=$awsExample"
Set-Content -LiteralPath (Join-Path $repo 'server/ids.txt') "$awsExample,$aws"
Set-Content -LiteralPath (Join-Path $repo 'game/.env') "NOT_COMMITTED=1"
# Private keys in a JSON string (a service account file, escaped CRLF), in a YAML block, in a C# string in pieces and
# commented out count;
# a script that compares with the header, a comment, a sentence, a sample with no key text after the header, and a long URL
# or identifier near it do not. A PEM key encoded once more (a Kubernetes secret) counts.
$header = '-----BEGIN ' + 'PRIVATE KEY-----'
Set-Content -LiteralPath (Join-Path $repo 'server/account.json') ('{' + "`n  `"private_key`": `"$header" + "\r\n$keyLine\r\n-----END PRIVATE KEY-----\r\n`"" + "`n}")
Set-Content -LiteralPath (Join-Path $repo 'server/deploy.yml') "ssh_key: |`n  $header`n  $keyLine`n"
Set-Content -LiteralPath (Join-Path $repo 'game/scripts/Signer.cs') "static class Signer`n{`n    const string Key = @`"$header\n`" +`n        `"$keyLine\n`";`n}"
Set-Content -LiteralPath (Join-Path $repo 'game/scripts/old_key.gd') "# The key we used before:`n# $header`n# $keyLine`nextends Node"
Set-Content -LiteralPath (Join-Path $repo 'game/scripts/pem.gd') "# Accepts text that starts with $header`nfunc is_key(text: String) -> bool:`n`treturn text.begins_with(`"$header`") and import_pkcs8_private_key_from_pem_and_validate(text)`n`nconst MUSIC := `"Music/Soundtrack/Overworld/ThemeLoopIntroAndChorus.ogg`""
Set-Content -LiteralPath (Join-Path $repo 'server/key.go') "package server`n`nconst key = ``$header`n$keyLine-----END PRIVATE KEY-----``"
Set-Content -LiteralPath (Join-Path $repo 'notes/keys.md') "Paste the key, which starts with: $header`nSee github.com/someorganization/somerepository/blob/main/docs/keys`n``````n$header`n...`n``````"
Set-Content -LiteralPath (Join-Path $repo 'server/secret.yml') "data:`n  tls.key: $('LS0tLS1CRUdJTiB' + 'QUklWQVRFIEtFWS0tLS0tCk1JSUV2UUlCQURBTkJn')"
# A folder Godot skips that is not the kit (the steam skill's): its keys and .env count.
Set-Content -LiteralPath (Join-Path $repo 'game/steam/.gdignore') ''
Set-Content -LiteralPath (Join-Path $repo 'game/steam/upload.ps1') "`$token = '$github'"
Set-Content -LiteralPath (Join-Path $repo 'game/steam/.env') "STEAM_PASSWORD=1"
# Stand-ins shorter than a real key, and an untracked file with a key.
Set-Content -LiteralPath (Join-Path $repo 'notes/setup.md') "Set ANTHROPIC_API_KEY (it starts sk-ant-api03-) and GH_TOKEN (ghp_...)."
Set-Content -LiteralPath (Join-Path $repo 'notes/scratch.txt') $github
# One invented key of each kind #723 added, again built from pieces. The Steam one sits in a .gdignore folder: the
# folder is Godot's to skip and git's to track.
Set-Content -LiteralPath (Join-Path $repo 'server/gitlab.txt') ('glpat-' + ('Kp7' * 7) + 'xQ')
Set-Content -LiteralPath (Join-Path $repo 'server/npm.txt') ('npm_' + ('aB3' * 12))
Set-Content -LiteralPath (Join-Path $repo 'server/discord.txt') ((('Nz4' * 8) + '1') + '.' + ('kL9' * 2) + '.' + (('Wq8' * 12) + 'Zr'))
Set-Content -LiteralPath (Join-Path $repo 'server/webhook.txt') ('https://discord.com/api/webhooks/' + ('1834' * 4) + '56' + '/' + (('tR5' * 22) + 'kQ'))
Set-Content -LiteralPath (Join-Path $repo 'server/slackhook.txt') ('https://hooks.slack.com/services/T01234ABC/B04567DEF/' + ('mN2' * 8))
Set-Content -LiteralPath (Join-Path $repo 'server/sendgrid.txt') ('SG.' + (('Hj6' * 6) + 'pQ') + '.' + (('vC9' * 13) + '1'))
Set-Content -LiteralPath (Join-Path $repo 'server/telegram.txt') ('7654321098:AA' + ('FgH' * 11))
Set-Content -LiteralPath (Join-Path $repo 'server/jwt.txt') ('eyJ' + ('dWx' * 4) + '.eyJ' + ('b25' * 4) + '.' + (('ZXl' * 5) + 'f'))
Set-Content -LiteralPath (Join-Path $repo 'server/xai.txt') ('xai-' + ('Qs4' * 8))
Set-Content -LiteralPath (Join-Path $repo 'server/groq.txt') ('gsk_' + ('Tm7' * 12))
Set-Content -LiteralPath (Join-Path $repo 'game/steam/steamapi.cfg') ('steam_key: ' + ('0123456789abcdef' * 2))
Set-Content -LiteralPath (Join-Path $repo 'server/itch.txt') ('itch.io key ' + ('9f3c2a1b' * 8))
Set-Content -LiteralPath (Join-Path $repo 'server/azure.txt') ('AccountKey=' + ('aA1+' * 22))
Set-Content -LiteralPath (Join-Path $repo 'server/awssecret.cfg') ('aws_secret_access_key = ' + ('wJalr' * 8))
Set-Content -LiteralPath (Join-Path $repo 'server/eos.txt') ('EOS secret: ' + ('kp9' * 11) + 'x')
# Split so this file holds neither the word nor the value whole (the kit's own files are scanned above).
Set-Content -LiteralPath (Join-Path $repo 'game/settings.cfg') (('pass' + 'word=hunter') + '2secret')
# A UTF-16 file (Notepad's "Unicode"), which git grep -I passes over as binary: the scan decodes it (#723).
Set-Content -LiteralPath (Join-Path $repo 'server/utf16.txt') -Encoding unicode "# A note`n$github`n"
& git -C $repo init -q
& git -C $repo add -- game/project.godot game/scripts/llm.gd game/scripts/pem.gd game/scripts/old_key.gd game/scripts/Signer.cs server/deploy.js server/id_rsa server/account.json server/deploy.yml server/secret.yml server/key.go server/ids.txt server/.env .env.example game/steam notes/setup.md notes/keys.md server/gitlab.txt server/npm.txt server/discord.txt server/webhook.txt server/slackhook.txt server/sendgrid.txt server/telegram.txt server/jwt.txt server/xai.txt server/groq.txt server/itch.txt server/azure.txt server/awssecret.cfg server/eos.txt game/settings.cfg server/utf16.txt
$messages = Get-DoctorMessages (Join-Path $repo 'game')
$keyMessage = @($messages -match '^API keys or private keys in tracked files')
$envMessage = @($messages -match '^\.env files are committed')
$text = $keyMessage -join ' '
if ($text -notmatch 'game/scripts/llm\.gd:3 \(Anthropic key\)') { $failures += "the key check should fail and name the Anthropic key: $text" }
foreach ($unexpected in 'notes/', 'pem\.gd', '\.env\.example', [regex]::Escape($anthropic), [regex]::Escape($github), [regex]::Escape($aws)) {
    if ($text -match $unexpected) { $failures += "the key message should not hold /$unexpected/: $text" }
}
# The message names the first keys and then "and N more", so the whole list is checked through Get-TrackedKeys.
$tracked = & pwsh -NoProfile -NonInteractive -Command "Set-StrictMode -Version 3.0; `$ErrorActionPreference = 'Stop'; . '$root/ci/godot/lib/Common.ps1'; . '$root/ci/godot/lib/Doctor.ps1'; (Get-TrackedKeys '$repo').keys"
foreach ($expected in 'game/scripts/llm\.gd:3 \(Anthropic key\)', 'server/deploy\.js:1 \(GitHub token\)', 'server/deploy\.js:2 \(AWS access key\)', 'server/id_rsa:1 \(private key\)', 'server/account\.json:2 \(private key\)', 'server/deploy\.yml:2 \(private key\)', 'game/scripts/Signer\.cs:3 \(private key\)', 'game/scripts/old_key\.gd:2 \(private key\)', 'server/key\.go:3 \(private key\)', 'server/secret\.yml:2 \(encoded private key\)', 'server/ids\.txt:1 \(AWS access key\)', 'game/steam/upload\.ps1:1 \(GitHub token\)', 'server/gitlab\.txt:1 \(GitLab token\)', 'server/npm\.txt:1 \(npm token\)', 'server/discord\.txt:1 \(Discord token\)', 'server/webhook\.txt:1 \(Discord webhook\)', 'server/slackhook\.txt:1 \(Slack webhook\)', 'server/sendgrid\.txt:1 \(SendGrid key\)', 'server/telegram\.txt:1 \(Telegram bot token\)', 'server/jwt\.txt:1 \(JWT\)', 'server/xai\.txt:1 \(xAI key\)', 'server/groq\.txt:1 \(Groq key\)', 'game/steam/steamapi\.cfg:1 \(Steam web API key\)', 'server/itch\.txt:1 \(itch\.io API key\)', 'server/azure\.txt:1 \(Azure storage key\)', 'server/awssecret\.cfg:1 \(AWS secret access key\)', 'server/eos\.txt:1 \(EOS client secret\)', 'game/settings\.cfg:1 \(password in a settings file\)', 'server/utf16\.txt:2 \(GitHub token\)') {
    if (-not (@($tracked | Where-Object { $_ -match $expected }))) { $failures += "doctor should name /$expected/: $($tracked -join ', ')" }
}
foreach ($unexpected in 'notes/', 'pem\.gd', '\.env\.example', [regex]::Escape($anthropic), [regex]::Escape($github), [regex]::Escape($aws)) {
    if ($tracked -match $unexpected) { $failures += "the keys should not hold /$unexpected/: $($tracked -join ', ')" }
}
$envText = $envMessage -join ' '
if ($envText -notmatch 'server/\.env\b' -or $envText -notmatch 'game/steam/\.env\b' -or $envText -match '\.env\.example|game/\.env') { $failures += "the committed server/.env and game/steam/.env should be the .env files reported: $envText" }
if ($keyMessage.Count -ne 1 -or $envMessage.Count -ne 1) { $failures += "one key check and one .env check should fail: $($messages -join ' | ')" }
Remove-Item -LiteralPath $repo -Recurse -Force -ErrorAction SilentlyContinue

# The kit holds no whole key, so a copy of it placed in a game is scanned like the rest and passes: a test that needs one
# builds it from pieces, as above.
$kitKeys = & pwsh -NoProfile -NonInteractive -Command "Set-StrictMode -Version 3.0; `$ErrorActionPreference = 'Stop'; . '$root/ci/godot/lib/Common.ps1'; . '$root/ci/godot/lib/Doctor.ps1'; `$r = Get-TrackedKeys '$root'; @(`$r.keys) + @(`$r.envFiles) + @(foreach (`$s in `$script:PartialSteps) { 'cut short: ' + `$s.step })"
if ($LASTEXITCODE -ne 0 -or @($kitKeys | Where-Object { $_ }).Count) { $failures += "the kit's own files should hold no whole key or .env (a copy in a game would fail doctor): $($kitKeys -join ', ')" }


# Files the kit wrote that are not committed (and doctor -ReportIssue, with a stand-in gh that logs what it is asked).
function Invoke-DoctorJson([string]$Dir, [string]$Stdin, [string[]]$Extra = @()) {
    $out = $Stdin | & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') doctor -Project $Dir -Json @Extra 2>$null
    return ($out | Out-String | ConvertFrom-Json)
}
$kit = New-Project 'kitfiles'
& git -C $kit add -A
& git -C $kit -c user.name=t -c user.email=t@example.com commit -q -m start
$d = Invoke-DoctorJson $kit ''
if (@($d.checks | Where-Object message -match 'kit wrote are not committed').Count) { $failures += 'a committed project was told its kit files are uncommitted' }
if (@($d.uncommittedKitFiles).Count) { $failures += "uncommittedKitFiles should be empty: $($d.uncommittedKitFiles | ConvertTo-Json -Depth 5 -Compress)" }
Set-Content -LiteralPath (Join-Path $kit 'AGENTS.md') "Run pwsh C:/source/repos/hyperdot/ci/godot/hyperdot.ps1 test`n"
New-Item -ItemType Directory -Force (Join-Path $kit '.claude') | Out-Null
Set-Content -LiteralPath (Join-Path $kit '.claude/settings.json') '{ "enabledPlugins": { "hyperdot@hyperdot": true } }'
Set-Content -LiteralPath (Join-Path $kit '.claude/settings.local.json') '{ "env": { "GODOT_BIN": "C:/Godot/godot.exe" } }'
$d = Invoke-DoctorJson $kit ''
$warn = @($d.checks | Where-Object { $_.status -eq 'WARN' -and $_.message -match 'kit wrote are not committed' })
$paths = @($d.uncommittedKitFiles | ForEach-Object path)
if ($warn.Count -ne 1 -or $warn[0].message -notmatch 'AGENTS\.md' -or $warn[0].message -notmatch '\.claude/settings\.json') { $failures += "doctor should warn about AGENTS.md and .claude/settings.json: $($warn.message)" }
if ($paths -contains '.claude/settings.local.json' -or $warn[0].message -match 'settings\.local\.json is') { if ($paths -contains '.claude/settings.local.json') { $failures += 'the machine-local settings file was listed' } }
$agents = @($d.uncommittedKitFiles | Where-Object path -eq 'AGENTS.md')
$settings = @($d.uncommittedKitFiles | Where-Object path -eq '.claude/settings.json')
if ($agents.Count -ne 1 -or -not $agents[0].machinePath -or $agents[0].status -ne 'untracked') { $failures += "AGENTS.md names a drive path and is untracked: $($agents | ConvertTo-Json -Depth 5 -Compress)" }
if ($settings.Count -ne 1 -or $settings[0].machinePath) { $failures += "settings.json holds no machine path: $($settings | ConvertTo-Json -Depth 5 -Compress)" }
if ($warn.Count -eq 1 -and $warn[0].message -notmatch 'AGENTS\.md name') { $failures += "the warning should say AGENTS.md names a path of this machine: $($warn[0].message)" }

if (-not $IsWindows) {
    $bin = Join-Path ([System.IO.Path]::GetTempPath()) "fakegh-$([guid]::NewGuid().ToString('n').Substring(0, 8))"
    New-Item -ItemType Directory -Force $bin | Out-Null
    $log = Join-Path $bin 'calls.log'
    $existing = Join-Path $bin 'existing.json'
    Set-Content -LiteralPath $existing '[]'
    Set-Content -LiteralPath (Join-Path $bin 'gh') @'
#!/bin/sh
echo "$@" >> "$FAKE_GH_LOG"
case "$1 $2" in
  "auth status") exit 0 ;;
  "issue list") cat "$FAKE_GH_EXISTING" ;;
  "issue create")
    while [ $# -gt 0 ]; do if [ "$1" = "--body-file" ]; then cp "$2" "$FAKE_GH_LOG.body"; fi; shift; done
    echo "https://github.com/nick-vas/hyperdot/issues/999" ;;
esac
'@
    & chmod +x (Join-Path $bin 'gh')
    $oldPath = $env:PATH; $env:FAKE_GH_LOG = $log; $env:FAKE_GH_EXISTING = $existing
    $env:PATH = "$bin$([System.IO.Path]::PathSeparator)$oldPath"
    try {
        $d = Invoke-DoctorJson $kit '' @('-ReportIssue')
        $calls = if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log -Raw } else { '' }
        if ($calls -match 'issue create') { $failures += "-ReportIssue created an issue without a yes: $calls" }
        if ($d.issue.created -or $d.issue.open -notmatch '^https://github\.com/nick-vas/hyperdot/issues/new\?title=') { $failures += "without a yes the link to file it by hand is returned: $($d.issue | ConvertTo-Json -Depth 5 -Compress)" }

        $d = Invoke-DoctorJson $kit 'n' @('-ReportIssue')
        if ((Get-Content -LiteralPath $log -Raw) -match 'issue create') { $failures += 'an n created an issue' }

        $d = Invoke-DoctorJson $kit 'y' @('-ReportIssue')
        $calls = Get-Content -LiteralPath $log -Raw
        $body = if (Test-Path -LiteralPath "$log.body") { Get-Content -LiteralPath "$log.body" -Raw } else { '' }
        if ($calls -notmatch 'issue create --repo nick-vas/hyperdot --title doctor: files the kit wrote are not committed in a game' -or -not $d.issue.created -or $d.issue.url -ne 'https://github.com/nick-vas/hyperdot/issues/999') { $failures += "a y should create the issue: $($d.issue | ConvertTo-Json -Depth 5 -Compress); calls: $calls" }
        if ($body -notmatch 'AGENTS\.md' -or $body -match [regex]::Escape($kit) -or $body -match 'C:/source|hyperdot@hyperdot|GODOT_BIN') { $failures += "the issue text should name the files only, no paths, contents or the game folder: $body" }

        Remove-Item -LiteralPath $log, "$log.body" -Force
        Set-Content -LiteralPath $existing '[{"number":7,"url":"https://github.com/nick-vas/hyperdot/issues/7"}]'
        $d = Invoke-DoctorJson $kit 'y' @('-ReportIssue')
        if ((Get-Content -LiteralPath $log -Raw) -match 'issue create' -or $d.issue.url -ne 'https://github.com/nick-vas/hyperdot/issues/7' -or $d.issue.created) { $failures += "an open issue with the title should be shown, not duplicated: $($d.issue | ConvertTo-Json -Depth 5 -Compress)" }
    } finally {
        $env:PATH = $oldPath
        Remove-Item Env:FAKE_GH_LOG, Env:FAKE_GH_EXISTING -ErrorAction SilentlyContinue
        Remove-Item -Recurse -Force $bin
    }
}
& git -C $kit add -A -- AGENTS.md .claude/settings.json
& git -C $kit -c user.name=t -c user.email=t@example.com commit -q -m kit
$d = Invoke-DoctorJson $kit ''
if (@($d.uncommittedKitFiles).Count -or @($d.checks | Where-Object message -match 'kit wrote are not committed').Count) { $failures += 'committed kit files were still reported' }
# Names that start with a dot are hidden on Linux and macOS: .mcp.json as init writes it, untracked, staged, then modified.
$null = & pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') init -Mcp godot-mcp -Json -Project $kit 2>$null
foreach ($state in 'untracked', 'staged', 'modified') {
    if ($state -eq 'staged') { & git -C $kit add -- .mcp.json }
    if ($state -eq 'modified') {
        & git -C $kit -c user.name=t -c user.email=t@example.com commit -q -m mcp -- .mcp.json
        Add-Content -LiteralPath (Join-Path $kit '.mcp.json') ''
    }
    $d = Invoke-DoctorJson $kit ''
    $mcp = @(if ($d.PSObject.Properties['uncommittedKitFiles']) { $d.uncommittedKitFiles | Where-Object path -eq '.mcp.json' })
    $expected = $state -eq 'untracked' ? 'untracked' : 'modified'
    if ($mcp.Count -ne 1 -or $mcp[0].status -ne $expected) { $failures += "doctor should list the $state .mcp.json as ${expected}: $($d | ConvertTo-Json -Depth 5 -Compress)" }
}
$flag = (& pwsh -NoProfile -NonInteractive -File (Join-Path $root 'ci/godot/hyperdot.ps1') test -ReportIssue -Json 2>$null | Out-String | ConvertFrom-Json)
if ($flag.error.code -ne 'invalid-arguments') { $failures += "-ReportIssue on another command should be invalid-arguments: $($flag.error | ConvertTo-Json -Depth 5 -Compress)" }

# A project that keeps its aspect ratio renders the same layout, with bars, in any other window shape: a target resolution of another shape in
# docs/STYLE.md cannot be judged by a screenshot, and doctor says so (six look rounds never judged 21:9 and 4:3 for that reason).
function New-StretchProject([string]$Name, [string]$Display, [string]$Resolutions) {
    $dir = New-Project $Name
    Set-Content -LiteralPath (Join-Path $dir 'project.godot') "config_version=5`n`n[application]`n`nconfig/name=`"Stretch`"`nrun/main_scene=`"res://main.tscn`"`n`n[display]`n`n$Display`n"
    New-Item -ItemType Directory -Force (Join-Path $dir 'docs') | Out-Null
    Set-Content -LiteralPath (Join-Path $dir 'docs/STYLE.md') "# Style`n`nResolutions: $Resolutions`n"
    & git -C $dir add -A
    return $dir
}
$base = "window/size/viewport_width=1920`nwindow/size/viewport_height=1080`nwindow/stretch/mode=`"canvas_items`""
$cases = [ordered]@{
    'keep'        = @{ display = "$base`nwindow/stretch/aspect=`"keep`""; resolutions = '1920x1080, 2560x1080, 1440x1080'; warn = $true }
    'keep-default' = @{ display = $base; resolutions = '1920x1080, 2560x1080'; warn = $true }                                  # aspect keep is Godot's default
    'keep-sameshape' = @{ display = "$base`nwindow/stretch/aspect=`"keep`""; resolutions = '1920x1080, 1280x720, 3840x2160'; warn = $false }
    'expand'      = @{ display = "$base`nwindow/stretch/aspect=`"expand`""; resolutions = '1920x1080, 2560x1080, 1440x1080'; warn = $false }
    'disabled'    = @{ display = "window/size/viewport_width=1920`nwindow/size/viewport_height=1080"; resolutions = '1920x1080, 2560x1080'; warn = $false }
}
foreach ($name in $cases.Keys) {
    $case = $cases[$name]
    $project = New-StretchProject "stretch-$name" $case.display $case.resolutions
    $messages = Get-DoctorMessages $project
    Remove-Item -Recurse -Force $project
    $hit = @($messages | Where-Object { $_ -match 'docs/STYLE\.md lists .* but the stretch aspect is' })
    if ($case.warn -and $hit.Count -ne 1) { $failures += "stretch case '$name' should warn that its other-shaped resolutions render with bars; got: $($messages -join ' | ')" }
    if (-not $case.warn -and $hit.Count -ne 0) { $failures += "stretch case '$name' should not warn about its resolutions; got: $hit" }
    if ($case.warn -and $hit.Count -eq 1 -and ($hit[0] -notmatch '2560x1080' -or $hit[0] -match '1920x1080,|, 1920x1080')) { $failures += "stretch case '$name' should name the resolutions of another shape and not the design one: $($hit[0])" }
}

# Godot builds a C# game in Debug, and a plain library the game references inherits it (issue 311): doctor says so for each
# such library without <Optimize>, and not for one that opts in, a test project, or a project the game does not reference.
$cs = New-Project 'csharp-lib'
New-Item -ItemType Directory -Force (Join-Path $cs 'src/Rules'), (Join-Path $cs 'src/Fast'), (Join-Path $cs 'tests/Rules.Tests'), (Join-Path $cs 'src/Unused') | Out-Null
Set-Content -LiteralPath (Join-Path $cs 'Game.csproj') '<Project Sdk="Godot.NET.Sdk/4.7.2"><PropertyGroup><TargetFramework>net8.0</TargetFramework></PropertyGroup><ItemGroup><ProjectReference Include="src/Rules/Rules.csproj" /><ProjectReference Include="src\Fast\Fast.csproj" /><ProjectReference Include="tests/Rules.Tests/Rules.Tests.csproj" /></ItemGroup></Project>'
Set-Content -LiteralPath (Join-Path $cs 'src/Rules/Rules.csproj') '<Project Sdk="Microsoft.NET.Sdk"><PropertyGroup><TargetFramework>net8.0</TargetFramework></PropertyGroup></Project>'
Set-Content -LiteralPath (Join-Path $cs 'src/Fast/Fast.csproj') '<Project Sdk="Microsoft.NET.Sdk"><PropertyGroup><TargetFramework>net8.0</TargetFramework><Optimize>true</Optimize></PropertyGroup></Project>'
Set-Content -LiteralPath (Join-Path $cs 'tests/Rules.Tests/Rules.Tests.csproj') '<Project Sdk="Microsoft.NET.Sdk"><ItemGroup><PackageReference Include="Microsoft.NET.Test.Sdk" Version="17.0.0" /></ItemGroup></Project>'
Set-Content -LiteralPath (Join-Path $cs 'src/Unused/Unused.csproj') '<Project Sdk="Microsoft.NET.Sdk"><PropertyGroup><TargetFramework>net8.0</TargetFramework></PropertyGroup></Project>'
& git -C $cs add -A
$messages = @(Get-DoctorMessages $cs | Where-Object { $_ -match 'runs unoptimised' })
if ($messages.Count -ne 1 -or $messages[0] -notmatch 'Rules\.csproj runs unoptimised') { $failures += "doctor should name only the referenced library without <Optimize> (Rules.csproj); got: $($messages -join ' | ')" }
Remove-Item -Recurse -Force $cs

Remove-Item -Recurse -Force $clean, $broken, $kit
if ($failures) { $failures | ForEach-Object { Write-Host "FAIL $_" -ForegroundColor Red }; exit 1 }
Write-Host 'doctor reports LFS pointers, committed keys, Windows-reserved names, case twins, res:// paths in the wrong case, uncommitted kit files (and files an issue only after a yes) and referenced C# libraries that run unoptimised, and nothing on a clean project'
exit 0
