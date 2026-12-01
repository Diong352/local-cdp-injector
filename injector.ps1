# local-cdp-injector / injector.ps1
#
# 给「已经开着的浏览器标签页」现场注入你自己的 JS，并且在页面跳转、刷新之后自动补回去。
# 纯 PowerShell，不需要 Node.js / Python / 任何浏览器扩展。
#
# 用法：
#   powershell -ExecutionPolicy Bypass -File .\injector.ps1 -Script .\examples\demo-panel.js
#   powershell -ExecutionPolicy Bypass -File .\injector.ps1 -Script .\my.js -Once -Log .\run.log
#
# 参数：
#   -Script     要注入的 JS 文件（必填，UTF-8）
#   -Port       调试端口，默认 9222
#   -UrlMatch   只注入 URL 匹配这个正则的标签页，默认 '.'（全部）
#   -UrlSkip    跳过 URL 匹配这个正则的标签页（比如登录页、埋点页）
#   -AliveExpr  探活表达式，默认 '!!window.__INJECTED__'（你的脚本应当设置这个全局标记）
#   -ProbeSec   每隔几秒探活一次，默认 3
#   -Once       只扫一遍就退出（调试用）
#   -Log        把日志写到文件（UTF-8）

param(
    [Parameter(Mandatory = $true)][string]$Script,
    [int]$Port = 9222,
    [string]$UrlMatch = '.',
    [string]$UrlSkip = '',
    [string]$AliveExpr = '!!window.__INJECTED__',
    [int]$ProbeSec = 3,
    [switch]$Once,
    [string]$Log = ''
)

$ErrorActionPreference = 'Continue'
$script:reqId = 100
$tok = [System.Threading.CancellationToken]::None

function Write-Log {
    param([string]$msg)
    $line = (Get-Date -Format 'HH:mm:ss') + ' ' + $msg
    if ($Log) {
        try {
            [System.IO.File]::AppendAllText($Log, $line + [Environment]::NewLine,
                (New-Object System.Text.UTF8Encoding($false)))
        } catch { Write-Output $line }
    } else {
        Write-Output $line
    }
}

if (-not (Test-Path -LiteralPath $Script)) { Write-Log ('[X] 找不到脚本: ' + $Script); exit 1 }
$source = [System.IO.File]::ReadAllText((Resolve-Path -LiteralPath $Script), [System.Text.Encoding]::UTF8)
if (-not $source) { Write-Log '[X] 脚本是空的'; exit 1 }

Write-Log ('注入器启动  端口=' + $Port + '  脚本=' + (Split-Path -Leaf $Script) + '  ' + $source.Length + ' 字节')
$skipNote = ''
if ($UrlSkip) { $skipNote = '  跳过: ' + $UrlSkip }
Write-Log ('URL 规则: ' + $UrlMatch + $skipNote)

function Send-Cdp {
    param($Ws, [int]$Id, [string]$Method, $Params)
    $obj = @{ id = $Id; method = $Method; params = $Params }
    $json = ConvertTo-Json -InputObject $obj -Depth 8 -Compress
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    $seg = New-Object 'System.ArraySegment[byte]' -ArgumentList @(, $bytes)
    $Ws.SendAsync($seg, [System.Net.WebSockets.WebSocketMessageType]::Text, $true, $tok).Wait(8000) | Out-Null
}

# 发一条请求并等它的回包（中间的事件丢掉），超时返回 $null
function Invoke-Cdp {
    param($Ws, [string]$Method, $Params, [int]$TimeoutMs = 2500)

    $script:reqId++
    $id = $script:reqId
    Send-Cdp -Ws $Ws -Id $id -Method $Method -Params $Params

    $buf = New-Object byte[] 65536
    $sb = New-Object System.Text.StringBuilder
    $deadline = (Get-Date).AddMilliseconds($TimeoutMs)
    while ((Get-Date) -lt $deadline) {
        try {
            $rseg = New-Object 'System.ArraySegment[byte]' -ArgumentList @(, $buf)
            $task = $Ws.ReceiveAsync($rseg, $tok)
            if (-not $task.Wait(600)) { continue }
            $res = $task.Result
        } catch { return $null }
        if ($res.MessageType -eq [System.Net.WebSockets.WebSocketMessageType]::Close) { return $null }
        [void]$sb.Append([System.Text.Encoding]::UTF8.GetString($buf, 0, $res.Count))
        if (-not $res.EndOfMessage) { continue }
        $text = $sb.ToString()
        [void]$sb.Clear()
        try { $msg = $text | ConvertFrom-Json } catch { continue }
        if ($null -ne $msg.id -and [int]$msg.id -eq $id) { return $msg }
    }
    return $null
}

function New-Conn {
    param([string]$WsUrl)

    $ws = New-Object System.Net.WebSockets.ClientWebSocket
    $ws.ConnectAsync([uri]$WsUrl, $tok).Wait(6000) | Out-Null
    if ($ws.State -ne [System.Net.WebSockets.WebSocketState]::Open) { throw '连不上调试端口' }

    # 关键：注册「新文档钩子」。只要这条连接不断，这个标签页以后每次跳转 / 刷新都会自动注入。
    Send-Cdp -Ws $ws -Id 1 -Method 'Page.addScriptToEvaluateOnNewDocument' -Params @{ source = $source }
    return $ws
}

function Test-Alive {
    param($Ws)
    $r = Invoke-Cdp -Ws $Ws -Method 'Runtime.evaluate' `
        -Params @{ expression = $AliveExpr; returnByValue = $true } -TimeoutMs 2500
    if (-not $r) { return $true }   # 没回包就当它还活着，别乱重连
    if ($r.result.exceptionDetails) { return $false }
    return [bool]$r.result.result.value
}

function Push-Script {
    param($Ws)
    Send-Cdp -Ws $Ws -Id 900 -Method 'Runtime.evaluate' -Params @{ expression = $source; returnByValue = $false }
}

$conns = @{}

while ($true) {
    try {
        $list = Invoke-RestMethod -Uri ('http://127.0.0.1:' + $Port + '/json/list') -TimeoutSec 4
    } catch {
        if ($Once) { Write-Log '[X] 调试端口没开，先用 start-edge.ps1 启动浏览器'; exit 1 }
        Start-Sleep -Seconds 2
        continue
    }

    $alive = @{}
    $n = 0

    foreach ($t in @($list)) {
        if (-not $t -or $t.type -ne 'page') { continue }
        if (-not $t.webSocketDebuggerUrl) { continue }
        if ($t.url -notmatch $UrlMatch) { continue }
        if ($UrlSkip -and $t.url -match $UrlSkip) { continue }

        $id = [string]$t.id
        $url = [string]$t.url
        $short = $url.Substring(0, [Math]::Min(70, $url.Length))
        $alive[$id] = 1

        try {
            $c = $conns[$id]

            if (-not $c) {
                $ws = New-Conn -WsUrl $t.webSocketDebuggerUrl
                Push-Script -Ws $ws
                $conns[$id] = @{ ws = $ws; url = $url; next = (Get-Date).AddSeconds($ProbeSec) }
                $n++
                Write-Log ('已注入 ' + $short)
                continue
            }

            if ($c.ws.State -ne [System.Net.WebSockets.WebSocketState]::Open) {
                try { $c.ws.Dispose() } catch { }
                $conns.Remove($id)
                continue
            }

            # 同一标签页换了地址：预注入钩子还在，但当前文档要补一次
            if ($c.url -ne $url) {
                Push-Script -Ws $c.ws
                $c.url = $url
                $c.next = (Get-Date).AddSeconds($ProbeSec)
                Write-Log ('已注入(跳转后) ' + $short)
                continue
            }

            # 自愈：跳转太快或注入时机太早都可能丢，定期探活，丢了就补
            if ((Get-Date) -ge $c.next) {
                $c.next = (Get-Date).AddSeconds($ProbeSec)
                if (-not (Test-Alive -Ws $c.ws)) {
                    Push-Script -Ws $c.ws
                    Write-Log ('已注入(补) ' + $short)
                }
            }
        } catch {
            Write-Log ('[warn] ' + $_.Exception.Message)
            try { $conns[$id].ws.Dispose() } catch { }
            $conns.Remove($id)
        }
    }

    # 页面关掉了：把连接收拾掉
    foreach ($k in @($conns.Keys)) {
        if (-not $alive.ContainsKey($k)) {
            try { $conns[$k].ws.Dispose() } catch { }
            $conns.Remove($k)
        }
    }

    if ($Once) {
        Write-Log ('单次扫描完成，注入 ' + $n + ' 个页面')
        foreach ($k in @($conns.Keys)) { try { $conns[$k].ws.Dispose() } catch { } }
        break
    }
    Start-Sleep -Seconds 2
}
