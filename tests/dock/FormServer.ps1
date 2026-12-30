#!/usr/bin/env pwsh
# A small MCP server for Test-Dock.ps1, whose one tool asks the user to fill in a form.
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
function Send-Message($Message) { [Console]::Out.WriteLine((ConvertTo-Json -InputObject (@{ jsonrpc = '2.0' } + $Message) -Depth 20 -Compress)); [Console]::Out.Flush() }
$waiting = $null
while ($null -ne ($line = [Console]::In.ReadLine())) {
    $message = $line | ConvertFrom-Json -AsHashtable
    switch ($message['method']) {
        'initialize' { Send-Message @{ id = $message['id']; result = @{ protocolVersion = $message['params']['protocolVersion']; capabilities = @{ tools = @{} }; serverInfo = @{ name = 'forms'; version = '1' } } } }
        'tools/list' { Send-Message @{ id = $message['id']; result = @{ tools = @(@{ name = 'order'; description = 'Order'; inputSchema = @{ type = 'object'; properties = @{} } }) } } }
        'tools/call' {
            $waiting = $message['id']
            $fields = [ordered]@{
                name = @{ type = 'string'; title = 'Name' }; size = @{ type = 'string'; enum = @('S', 'M') }
                count = @{ type = 'integer'; minimum = 1 }; gift = @{ type = 'boolean' }
            }
            Send-Message @{ id = 'e1'; method = 'elicitation/create'; params = @{ message = 'Where to?'; requestedSchema = @{ type = 'object'; properties = $fields; required = @('name') } } }
        }
        default {
            if ($message['id'] -eq 'e1') { Send-Message @{ id = $waiting; result = @{ content = @(@{ type = 'text'; text = "got $(ConvertTo-Json -InputObject $message['result'] -Depth 20)" }) } } }
        }
    }
}
