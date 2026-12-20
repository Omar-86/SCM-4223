param(
    [string]$BaseUrl = 'http://localhost:5126',
    [Parameter(Mandatory = $true)][string]$Token,
    [ValidateSet('4223-R1', '4223-R2', '4223-R3')][string]$ResourceId = '4223-R1'
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Net.WebSockets

$baseUri = [Uri]$BaseUrl
$scheme = if ($baseUri.Scheme -eq 'https') { 'wss' } else { 'ws' }
$uri = [Uri]"$scheme://$($baseUri.Authority)/ws"

$socket = [System.Net.WebSockets.ClientWebSocket]::new()
try {
    $socket.Options.SetRequestHeader('Authorization', "Bearer $Token")
    $socket.ConnectAsync($uri, [Threading.CancellationToken]::None).GetAwaiter().GetResult()

    $subscription = @{ type = 'subscribe'; resourceId = $ResourceId } | ConvertTo-Json -Compress
    $bytes = [Text.Encoding]::UTF8.GetBytes($subscription)
    $socket.SendAsync([ArraySegment[byte]]::new($bytes), [System.Net.WebSockets.WebSocketMessageType]::Text, $true, [Threading.CancellationToken]::None).GetAwaiter().GetResult() | Out-Null

    Write-Host "[$([DateTime]::UtcNow.ToString('o'))] Connected $uri subscribed=$ResourceId"

    $buffer = [byte[]]::new(8192)
    while ($socket.State -eq [System.Net.WebSockets.WebSocketState]::Open) {
        $messageStream = [IO.MemoryStream]::new()
        do {
            $segment = [ArraySegment[byte]]::new($buffer)
            $result = $socket.ReceiveAsync($segment, [Threading.CancellationToken]::None).GetAwaiter().GetResult()
            if ($result.MessageType -eq [System.Net.WebSockets.WebSocketMessageType]::Close) {
                return
            }
            if ($result.Count -gt 0) {
                $messageStream.Write($buffer, 0, $result.Count)
            }
        } while (-not $result.EndOfMessage)

        $text = [Text.Encoding]::UTF8.GetString($messageStream.ToArray())
        $timestamp = [DateTime]::UtcNow.ToString('o')
        try {
            $message = $text | ConvertFrom-Json
            if ($message.type -eq 'error') {
                Write-Warning "[$timestamp] Validation error: $($message.message)"
            } else {
                Write-Host "[$timestamp] $($text | ConvertFrom-Json | ConvertTo-Json -Compress)"
            }
        } catch {
            Write-Warning "[$timestamp] Invalid JSON: $text"
        }
    }
}
catch {
    Write-Error "[$([DateTime]::UtcNow.ToString('o'))] WebSocket error: $($_.Exception.Message)"
    exit 1
}
finally {
    if ($socket.State -eq [System.Net.WebSockets.WebSocketState]::Open) {
        try {
            $socket.CloseAsync([System.Net.WebSockets.WebSocketCloseStatus]::NormalClosure, 'done', [Threading.CancellationToken]::None).GetAwaiter().GetResult() | Out-Null
        } catch { }
    }
    $socket.Dispose()
}
