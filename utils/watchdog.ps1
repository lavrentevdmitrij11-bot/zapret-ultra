<#
    (c) 2026 ZAPRET ULTRA contributors | MIT License - see LICENSE.txt
    ZAPRET ULTRA :: WATCHDOG
    Проверяет, что обход DPI действительно работает, и поднимает его сам.
    Запускается Планировщиком каждые 5 минут (ставится: START.bat -> 8 -> 8).

    Логика:
      1. Если служба zapret установлена, но winws2.exe не запущен -> перезапуск службы.
      2. Если служба не установлена, но есть файл utils/last_strategy.txt -> запуск этой стратегии.
      3. Журнал не ведёт: на диске остаётся только счётчик сбоев.
#>

$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference = 'SilentlyContinue'
$utils = $PSScriptRoot
$root  = Split-Path -Parent $utils

# ---------- один экземпляр ----------
# Проверка может висеть на сетевых таймаутах, а планировщик запустит следующую.
# Раньше они наслаивались и грузили машину; теперь вторая сразу выходит.
try {
    $script:wdMutex = New-Object System.Threading.Mutex($false, 'Local\ZapretUltraWatchdog')
    if (-not $script:wdMutex.WaitOne(0)) { exit }
} catch { }


$script:certCb = [System.Net.Security.RemoteCertificateValidationCallback]{
    param($sender, $cert, $chain, $errors) return $true
}

function Test-YouTube([int]$timeoutMs = 3500) {
    $tcp = $null; $ssl = $null
    try {
        $tcp = New-Object Net.Sockets.TcpClient
        $iar = $tcp.BeginConnect('www.youtube.com', 443, $null, $null)
        if (-not $iar.AsyncWaitHandle.WaitOne($timeoutMs)) { throw 'timeout' }
        $tcp.EndConnect($iar)
        $ssl = New-Object Net.Security.SslStream($tcp.GetStream(), $false, $script:certCb)
        $ssl.AuthenticateAsClient('www.youtube.com')
        return $true
    } catch { return $false }
    finally {
        if ($ssl) { $ssl.Dispose() }
        if ($tcp) { $tcp.Dispose() }
    }
}

# ---- 0. сети нет? ничего не делаем ----
$net = Get-NetConnectionProfile -ErrorAction SilentlyContinue |
       Where-Object { $_.IPv4Connectivity -ne 'NoTraffic' -or $_.IPv6Connectivity -ne 'NoTraffic' }
if (-not $net) { exit 0 }

# ---- 0.5 проверка, что обход реально РАБОТАЕТ ----
$failFile = Join-Path $utils 'watchdog-fails.txt'
$fails = 0
if (Test-Path $failFile) { [int]::TryParse((Get-Content $failFile -Raw).Trim(), [ref]$fails) | Out-Null }

$needRestart = $false
$proc = Get-Process -Name 'winws2','winws' -ErrorAction SilentlyContinue
if ($proc) {
    if (Test-YouTube) {
        if ($fails -ne 0) { Set-Content $failFile '0' -Encoding UTF8 }
        exit 0
    } else {
        $fails++
        Set-Content $failFile $fails -Encoding UTF8
        if ($fails -lt 3) { exit 0 }
        Set-Content $failFile '0' -Encoding UTF8
        $needRestart = $true
    }
}

function Stop-Engine {
    Get-Process -Name 'winws2','winws' -ErrorAction SilentlyContinue | ForEach-Object {
        try { $_.Kill() } catch {}
    }
    Start-Sleep -Seconds 2
}

$svc = Get-Service -Name 'zapret' -ErrorAction SilentlyContinue

if ($svc) {
    # процесс жив и сбоев не было - тихо выходим
    if (-not $needRestart -and (Get-Process -Name 'winws2','winws' -ErrorAction SilentlyContinue)) { exit 0 }
    if ($needRestart) {
        Stop-Engine
    }
    Restart-Service -Name 'zapret' -Force
    Start-Sleep -Seconds 4
    if (-not (Get-Process -Name 'winws2','winws' -ErrorAction SilentlyContinue)) {
        # Перезапуск не помог. Раньше это оседало в watchdog.log, который никто
        # не читал; вместо файла показываем окно — его хотя бы видно.
        try {
            Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
            [Windows.Forms.MessageBox]::Show(
                'Обход DPI не поднялся после трёх проверок.' + [Environment]::NewLine +
                'Откройте START.bat и выберите другую стратегию (пункт 4).',
                'ZAPRET ULTRA') | Out-Null
        } catch { }
    }
    exit 0
}

if ($needRestart) {
    Stop-Engine
} elseif (Get-Process -Name 'winws2','winws' -ErrorAction SilentlyContinue) { exit 0 }

$lastFile = Join-Path $utils 'last_strategy.txt'
if (Test-Path $lastFile) {
    $bat = (Get-Content $lastFile -Raw).Trim()
    $path = Join-Path $root $bat
    if (Test-Path $path) {
        Start-Process -FilePath "$env:ComSpec" -ArgumentList '/c', "`"$path`"" -WorkingDirectory $root -WindowStyle Hidden
        Set-Content -LiteralPath $lastFile -Value $bat -Encoding UTF8
        exit 0
    }
} else {
}
