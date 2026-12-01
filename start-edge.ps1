# local-cdp-injector / start-edge.ps1
#
# 用「专门的用户配置目录」启动一个能开调试端口的 Edge / Chrome。
#
# 为什么要单独开一个配置目录：
#   Chrome 136+ / Edge 同版本之后，官方禁止在「默认用户数据目录」上开启远程调试，
#   会直接报：DevTools remote debugging requires a non-default data directory.
#   所以要么改浏览器二进制（有风险），要么就用一个独立的 profile —— 本脚本选后者。
#   好处：完全不碰你平时用的浏览器、不共享 Cookie，坏处：这个窗口第一次要登录一次。
#
# 用法：
#   powershell -ExecutionPolicy Bypass -File .\start-edge.ps1
#   powershell -ExecutionPolicy Bypass -File .\start-edge.ps1 -Url https://example.com -Port 9222

param(
    [int]$Port = 9222,
    [string]$Url = '',
    [string]$ProfileDir = '',
    [string]$EdgePath = ''
)

$ErrorActionPreference = 'Stop'

function Test-Port {
    param([int]$p)
    try {
        $c = New-Object System.Net.Sockets.TcpClient
        $c.Connect('127.0.0.1', $p)
        $c.Close()
        return $true
    } catch { return $false }
}

if (-not $ProfileDir) { $ProfileDir = Join-Path $env:LOCALAPPDATA 'local-cdp-injector\profile' }
if (-not (Test-Path -LiteralPath $ProfileDir)) { New-Item -ItemType Directory -Path $ProfileDir -Force | Out-Null }

if (-not $EdgePath) {
    $cands = @(
        'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe',
        'C:\Program Files\Microsoft\Edge\Application\msedge.exe',
        'C:\Program Files\Google\Chrome\Application\chrome.exe',
        'C:\Program Files (x86)\Google\Chrome\Application\chrome.exe'
    )
    $EdgePath = $cands | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
}

if (-not $EdgePath) {
    Write-Host '[X] 没找到 Edge 或 Chrome，请用 -EdgePath 指定浏览器路径' -ForegroundColor Red
    exit 1
}

Write-Host ('浏览器  : ' + $EdgePath)
Write-Host ('调试端口: ' + $Port)
Write-Host ('配置目录: ' + $ProfileDir)

$firstRun = -not (Test-Path -LiteralPath (Join-Path $ProfileDir 'Default\Network\Cookies'))
if ($firstRun) {
    Write-Host ''
    Write-Host '提示：这是第一次用这个配置目录，浏览器里需要手动登录一次目标网站。' -ForegroundColor Yellow
    Write-Host '      登录状态会存在上面那个配置目录里，以后再打开就不用登了。'
}

if (Test-Port $Port) {
    Write-Host '调试端口已经开着，直接复用。' -ForegroundColor Green
} else {
    Start-Process -FilePath $EdgePath -ArgumentList @(
        ('--user-data-dir=' + $ProfileDir),
        ('--remote-debugging-port=' + $Port),
        '--remote-allow-origins=*',
        '--no-first-run',
        '--no-default-browser-check',
        '--disable-features=StartupBoost',
        '--window-size=1400,900'
    ) | Out-Null

    $ok = $false
    for ($i = 0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 500
        if (Test-Port $Port) { $ok = $true; break }
    }
    if (-not $ok) {
        Write-Host '[X] 端口没起来，检查是不是被安全软件拦了，或者这个浏览器版本不支持该参数' -ForegroundColor Red
        exit 1
    }
    Write-Host '调试端口已就绪。' -ForegroundColor Green
}

if ($Url) {
    Start-Process -FilePath $EdgePath -ArgumentList @(('--user-data-dir=' + $ProfileDir), $Url) | Out-Null
    Write-Host ('已打开: ' + $Url)
}

Write-Host ''
Write-Host ('接下去注入： powershell -ExecutionPolicy Bypass -File .\injector.ps1 -Script .\examples\demo-panel.js')
Write-Host ('看看有哪些标签页： http://127.0.0.1:' + $Port + '/json/list')
