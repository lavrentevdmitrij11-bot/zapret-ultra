<#
    (c) 2026 ZAPRET ULTRA contributors | MIT License - see LICENSE.txt
    ZAPRET ULTRA :: WATCHDOG
    Проверяет, что обход DPI действительно работает, и поднимает его сам.
    Запускается Планировщиком каждые 5 минут (ставится из TOOLS.bat).

    Логика:
      1. Если служба zapret установлена, но winws2.exe не запущен -> перезапуск службы.
      2. Если служба не установлена, но есть файл utils/last_strategy.txt -> запуск этой стратегии.
      3. Пишет всё в utils/watchdog.log (обрезается до 200 КБ).
#>

$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference = 'SilentlyContinue'
$utils = $PSScriptRoot
$root  = Split-Path -Parent $utils
$log   = Join-Path $utils 'watchdog.log'

function Log([string]$m) {
    $line = "[{0:yyyy-MM-dd HH:mm:ss}] $m" -f (Get-Date)
    Add-Content -LiteralPath $log -Value $line -Encoding UTF8
    if ((Get-Item $log).Length -gt 200KB) {
        Get-Content $log -Tail 300 | Set-Content $log -Encoding UTF8
    }
}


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
if (-not $net) { Log 'Сеть не подключена - пропуск.'; exit 0 }

# ---- 0.5 проверка, что обход реально РАБОТАЕТ ----
$failFile = Join-Path $utils 'watchdog-fails.txt'
$fails = 0
if (Test-Path $failFile) { [int]::TryParse((Get-Content $failFile -Raw).Trim(), [ref]$fails) | Out-Null }

$needRestart = $false
$proc = Get-Process -Name 'winws2','winws' -ErrorAction SilentlyContinue
if ($proc) {
    if (Test-YouTube) {
        if ($fails -ne 0) { Set-Content $failFile '0' -Encoding UTF8; Log 'YouTube снова доступен - счётчик сбоев сброшен.' }
        exit 0
    } else {
        $fails++
        Set-Content $failFile $fails -Encoding UTF8
        Log "YouTube недоступен при работающем winws2 (сбой $fails/3)."
        if ($fails -lt 3) { exit 0 }
        Log 'Три сбоя подряд - перезапускаю обход.'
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
        Log 'Останавливаю winws2 перед перезапуском службы.'
        Stop-Engine
    }
    Log "winws2 не найден, служба zapret = $($svc.Status). Перезапуск."
    Restart-Service -Name 'zapret' -Force
    Start-Sleep -Seconds 4
    if (Get-Process -Name 'winws2','winws' -ErrorAction SilentlyContinue) { Log 'Поднято успешно.' }
    else { Log 'Перезапуск не помог — проверьте: service.bat -> 12. Diagnostics.' }
    exit 0
}

if ($needRestart) {
    Log 'Служба не установлена - останавливаю winws2 и поднимаю стратегию заново.'
    Stop-Engine
} elseif (Get-Process -Name 'winws2','winws' -ErrorAction SilentlyContinue) { exit 0 }

$lastFile = Join-Path $utils 'last_strategy.txt'
if (Test-Path $lastFile) {
    $bat = (Get-Content $lastFile -Raw).Trim()
    $path = Join-Path $root $bat
    if (Test-Path $path) {
        Log "Служба не установлена, winws2 не запущен. Запускаю $bat"
        Start-Process -FilePath "$env:ComSpec" -ArgumentList '/c', "`"$path`"" -WorkingDirectory $root -WindowStyle Hidden
        Set-Content -LiteralPath $lastFile -Value $bat -Encoding UTF8
        exit 0
    }
    Log "Файл стратегии из last_strategy.txt не найден: $path"
} else {
    Log 'Служба не установлена и last_strategy.txt отсутствует — нечего поднимать.'
}
