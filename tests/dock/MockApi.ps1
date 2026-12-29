#!/usr/bin/env pwsh
# A stand-in for Claude's server with scripted replies, so that Test-Dock.ps1 runs the real Claude Code without an account.
# A message "DO <Tool> {json}" makes it call that tool, "SAY <json string>" makes it say that, in small pieces. What it was
# sent goes to -Log, one line of JSON for each request.
param([Parameter(Mandatory)][int]$Port, [Parameter(Mandatory)][string]$Log)
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

function ConvertTo-Line($Value) { ConvertTo-Json -InputObject $Value -Depth 50 -Compress }
function Get-ContentText($Content) {
    if ($Content -is [string]) { return $Content }
    (@(foreach ($block in $Content) {
        switch ($block['type']) {
            'text' { $block['text'] }
            'tool_result' { if ($block['content'] -is [string]) { $block['content'] } else { ConvertTo-Line @($block['content']) } }
            default { "[$($block['type'])]" }
        }
    }) -join "`n")
}
function Send-Answer($Response, [string]$Body, [string]$Type) {
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Body)
    $Response.ContentType = $Type
    $Response.ContentLength64 = $bytes.Length
    $Response.OutputStream.Write($bytes, 0, $bytes.Length)
    $Response.Close()
}

$listener = [System.Net.HttpListener]::new()
$listener.Prefixes.Add("http://127.0.0.1:$Port/")
$listener.Start()
while ($true) {
    $context = $listener.GetContext()
    try {
        $reader = [System.IO.StreamReader]::new($context.Request.InputStream, [System.Text.Encoding]::UTF8)
        $text = $reader.ReadToEnd()
        # -DateKind String: text that looks like a date stays as it is.
        $body = if ($text) { $text | ConvertFrom-Json -AsHashtable -Depth 100 -DateKind String } else { @{} }
        if (-not $body.ContainsKey('messages')) { Send-Answer $context.Response '{}' 'application/json'; continue }
        if ($context.Request.RawUrl.Contains('count_tokens')) { Send-Answer $context.Response '{"input_tokens": 10}' 'application/json'; continue }
        $fromUser = @($body['messages'] | Where-Object { $_['role'] -eq 'user' })
        $last = $fromUser[-1]['content']
        $blocks = @(if ($last -is [string]) { @{ type = 'text'; text = $last } } else { $last })
        $said = @($blocks | Where-Object { $_['type'] -eq 'text' } | ForEach-Object { $_['text'] }) -join "`n"
        $results = @($blocks | Where-Object { $_['type'] -eq 'tool_result' })
        $images = @($blocks | Where-Object { $_['type'] -eq 'image' })
        $tools = @($body['tools'] | Where-Object { $_ }).Count
        $kinds = @(foreach ($block in $blocks) {
            if ($block['type'] -eq 'image') { "image/$($block['source']['media_type']) $("$($block['source']['data'])".Length)" } else { $block['type'] }
        })
        $resultKinds = @(foreach ($result in $results) {
            if ($result['content'] -is [string]) { $result['content'].Substring(0, [Math]::Min(200, $result['content'].Length)) } else { , @($result['content'] | ForEach-Object { $_['type'] }) }
        })
        $users = @(foreach ($message in $fromUser) { $all = Get-ContentText $message['content']; $all.Substring([Math]::Max(0, $all.Length - 400)) })
        [System.IO.File]::AppendAllText($Log, (ConvertTo-Line ([ordered]@{
            model = $body['model']; effort = $body['output_config']; thinking = $body['thinking']; history = @($body['messages']).Count
            tools = $tools; kinds = $kinds; result_kinds = $resultKinds; text = $said; users = $users
        })) + "`n")

        $ask = [regex]::Match($said, 'DO (\w+) (\{.*?\})\s*(?:$|\n)')
        $say = [regex]::Match($said, 'SAY (".*")')
        $call = $ask.Success -and -not $results.Count -and $tools
        $reply = if ($say.Success -and -not $results.Count) { $say.Groups[1].Value | ConvertFrom-Json -DateKind String } else { "I see $($images.Count) attached image(s). Tool results: $($results.Count)." }
        $events = [System.Collections.Generic.List[object]]::new()
        $events.Add([ordered]@{ type = 'message_start'; message = [ordered]@{
            id = "msg_$([guid]::NewGuid().ToString('N'))"; type = 'message'; role = 'assistant'; model = $body['model']; content = @()
            stop_reason = $null; stop_sequence = $null; usage = @{ input_tokens = 1; output_tokens = 1 } } })
        if ($call) {
            $events.Add([ordered]@{ type = 'content_block_start'; index = 0; content_block = [ordered]@{ type = 'tool_use'; id = "toolu_$(@($body['messages']).Count)"; name = $ask.Groups[1].Value; input = @{} } })
            $events.Add([ordered]@{ type = 'content_block_delta'; index = 0; delta = [ordered]@{ type = 'input_json_delta'; partial_json = $ask.Groups[2].Value } })
        } else {
            $events.Add([ordered]@{ type = 'content_block_start'; index = 0; content_block = [ordered]@{ type = 'text'; text = '' } })
            for ($at = 0; $at -lt $reply.Length; $at += 7) {
                $events.Add([ordered]@{ type = 'content_block_delta'; index = 0; delta = [ordered]@{ type = 'text_delta'; text = $reply.Substring($at, [Math]::Min(7, $reply.Length - $at)) } })
            }
        }
        $events.Add([ordered]@{ type = 'content_block_stop'; index = 0 })
        $events.Add([ordered]@{ type = 'message_delta'; delta = [ordered]@{ stop_reason = $(if ($call) { 'tool_use' } else { 'end_turn' }); stop_sequence = $null }; usage = @{ output_tokens = 5 } })
        $events.Add([ordered]@{ type = 'message_stop' })
        $stream = [System.Text.StringBuilder]::new()
        foreach ($one in $events) { $null = $stream.Append("event: $($one.type)`ndata: $(ConvertTo-Line $one)`n`n") }
        Send-Answer $context.Response $stream.ToString() 'text/event-stream'
    } catch {
        # Claude Code hangs up when its message is stopped; the next one is served.
        [Console]::Error.WriteLine("$_")
        $context.Response.Abort()
    }
}
