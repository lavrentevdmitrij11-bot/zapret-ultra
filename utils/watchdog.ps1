<#
    (c) 2026 ZAPRET ULTRA contributors | MIT License - see LICENSE.txt
    ZAPRET ULTRA :: WATCHDOG
    Проверяет, что обход DPI действительно работает, и поднимает его сам.
    Запускается Планировщиком каждые 5 минут (ставится: START.bat -> 8 -> 8).

    Логика:
      1. Нет сети вообще -> ничего не делаем (чинить нечего).
      2. Проверяем несколько сайтов настоящим TLS с проверкой сертификата.
         Заглушка провайдера сертификат не подделает, поэтому подмена больше
         не считается "всё работает".
      3. Подряд -FailThreshold неудач -> перезапуск: служба zapret, а если её
         нет - стратегия из utils\last_strategy.txt (её пишут и START.bat,
         и сами general*.bat, и GUI, и трей, и автоподбор).
      4. Если поднять не удалось - оставляем utils\watchdog-alert.txt, который
         показывает START.bat. Окно MessageBox из сеанса 0 никто не видит.
#>
[CmdletBinding()]
param(
    [int]$FailThreshold = 2,     # 2 проверки подряд = ~10 минут недоступности
    [int]$TimeoutMs     = 4000
)

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'
$utils = $PSScriptRoot
$root  = Split-Path -Parent $utils

# ---------- один экземпляр ----------
# Проверка может висеть на сетевых таймаутах, а планировщик запустит следующую.
# Раньше они наслаивались и грузили машину; теперь вторая сразу выходит.
$script:wdMutex = $null
try {
    $script:wdMutex = New-Object System.Threading.Mutex($false, 'Global\ZapretUltraWatchdog')
    if (-not $script:wdMutex.WaitOne(0)) { exit 0 }
} catch { $script:wdMutex = $null }

# TLS 1.2 и 1.3, без затирания того, что уже разрешено в системе.
try {
    $want = [Net.SecurityProtocolType]::Tls12
    try { $want = $want -bor [Net.SecurityProtocolType]'Tls13' } catch {}
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor $want
} catch {}

$alertFile = Join-Path $utils 'watchdog-alert.txt'
$failFile  = Join-Path $utils 'watchdog-fails.txt'

function Write-Alert([string]$text) {
    try { Set-Content -LiteralPath $alertFile -Value $text -Encoding UTF8 } catch {}
}

function Clear-Alert {
    try { if (Test-Path -LiteralPath $alertFile) { Remove-Item -LiteralPath $alertFile -Force } } catch {}
}

<#
    Настоящая проверка: TCP + TLS с проверкой цепочки и имени узла.
    Проверка сертификата включена намеренно - страница-заглушка провайдера
    отвечает по TCP и даже по TLS, но сертификат на чужое имя не подпишет.
#>
function Test-SiteTls([string]$hostName, [int]$timeoutMs) {
    # $host - автоматическая переменная PowerShell, перезаписать её нельзя.
    $tcp = $null; $ssl = $null
    try {
        $tcp = New-Object Net.Sockets.TcpClient
        $iar = $tcp.BeginConnect($hostName, 443, $null, $null)
        if (-not $iar.AsyncWaitHandle.WaitOne($timeoutMs)) { return $false }
        $tcp.EndConnect($iar)
        $tcp.SendTimeout = $timeoutMs
        $tcp.ReceiveTimeout = $timeoutMs
        $ssl = New-Object Net.Security.SslStream($tcp.GetStream(), $false)
        $ssl.AuthenticateAsClient($hostName)
        return $ssl.IsAuthenticated
    } catch {
        return $false
    } finally {
        if ($ssl) { try { $ssl.Dispose() } catch {} }
        if ($tcp) { try { $tcp.Dispose() } catch {} }
    }
}

# Интернет вообще есть? 1.1.1.1 не блокируют по SNI, и это не "наш" сайт:
# если даже он недоступен, чинить обход бессмысленно.
function Test-InternetAlive([int]$timeoutMs) {
    $tcp = $null
    try {
        $tcp = New-Object Net.Sockets.TcpClient
        $iar = $tcp.BeginConnect('1.1.1.1', 443, $null, $null)
        if (-not $iar.AsyncWaitHandle.WaitOne($timeoutMs)) { return $false }
        $tcp.EndConnect($iar)
        return $true
    } catch { return $false } finally { if ($tcp) { try { $tcp.Dispose() } catch {} } }
}

function Get-Fails {
    $n = 0
    try {
        if (Test-Path -LiteralPath $failFile) {
            [int]::TryParse(((Get-Content -LiteralPath $failFile -Raw) -replace '\s', ''), [ref]$n) | Out-Null
        }
    } catch {}
    return $n
}

function Set-Fails([int]$n) {
    try { Set-Content -LiteralPath $failFile -Value $n -Encoding UTF8 } catch {}
}

function Stop-Engine {
    Get-Process -Name 'winws2','winws' -ErrorAction SilentlyContinue | ForEach-Object {
        try { $_.Kill() } catch {}
    }
    Start-Sleep -Seconds 2
}

function Test-EngineAlive {
    return [bool](Get-Process -Name 'winws2','winws' -ErrorAction SilentlyContinue)
}

# ---- 0. сети нет? ничего не делаем ----
$net = Get-NetConnectionProfile -ErrorAction SilentlyContinue |
       Where-Object { $_.IPv4Connectivity -ne 'NoTraffic' -or $_.IPv6Connectivity -ne 'NoTraffic' }
if (-not $net) { exit 0 }

# ---- 1. проверка, что обход реально РАБОТАЕТ ----
# Несколько узлов: единственный сайт мог лежать сам по себе, и сторож зря
# перезапускал рабочий обход. Список общий для всей сборки и лежит в
# utils\targets.txt (строка "# fast-check:"); проверка обрывается на первом
# ответившем узле, поэтому длина списка на нагрузку почти не влияет.
$sites = @()
$targetsFile = Join-Path $utils 'targets.txt'
if (Test-Path -LiteralPath $targetsFile) {
    try {
        $lines = Get-Content -LiteralPath $targetsFile
        $urls = @{}
        foreach ($line in $lines) {
            if ($line -match '^\s*(\w+)\s*=\s*"https?://([^"/]+)') { $urls[$matches[1]] = $matches[2] }
        }
        foreach ($line in $lines) {
            if ($line -match '^\s*#\s*fast-check\s*:\s*(.+)$') {
                foreach ($item in ($matches[1] -split ',')) {
                    $name = $item.Trim()
                    if (-not $name) { continue }
                    if ($urls.ContainsKey($name)) { $sites += $urls[$name] }
                    elseif ($name -match '^[A-Za-z0-9._-]+$') { $sites += $name }
                }
            }
        }
    } catch { $sites = @() }
}
if ($sites.Count -eq 0) { $sites = @('www.youtube.com', 'discord.com', 'cdn.discordapp.com') }
$sites = @($sites | Select-Object -Unique)
$ok = $false
foreach ($s in $sites) {
    if (Test-SiteTls $s $TimeoutMs) { $ok = $true; break }
}

$needRestart = $false
if (Test-EngineAlive) {
    if ($ok) {
        if ((Get-Fails) -ne 0) { Set-Fails 0 }
        Clear-Alert
        exit 0
    }
    if (-not (Test-InternetAlive $TimeoutMs)) { exit 0 }   # интернета нет - не наша беда

    $fails = (Get-Fails) + 1
    Set-Fails $fails
    if ($fails -lt $FailThreshold) { exit 0 }
    Set-Fails 0
    $needRestart = $true
} elseif ($ok) {
    # Движок не запущен, а сайты открываются: блокировки нет или её сняли.
    # Поднимать обход незачем - и это не повод для тревоги.
    Clear-Alert
    exit 0
}

# ---- 2. восстановление: служба ----
$svc = Get-Service -Name 'zapret' -ErrorAction SilentlyContinue
if ($svc) {
    if (-not $needRestart -and (Test-EngineAlive)) { exit 0 }
    if ($needRestart) { Stop-Engine }
    try { Restart-Service -Name 'zapret' -Force -ErrorAction Stop } catch {}
    Start-Sleep -Seconds 4
    if (Test-EngineAlive) { Clear-Alert } else {
        Write-Alert 'Служба zapret не поднялась после перезапуска.'
    }
    exit 0
}

# ---- 3. восстановление: последняя стратегия ----
if ($needRestart) {
    Stop-Engine
} elseif (Test-EngineAlive) {
    exit 0
}

$lastFile = Join-Path $utils 'last_strategy.txt'
$bat = ''
if (Test-Path -LiteralPath $lastFile) {
    try { $bat = ((Get-Content -LiteralPath $lastFile -Raw) -split "`r?`n")[0].Trim() } catch {}
}

if (-not $bat) {
    Write-Alert 'Неизвестно, какую стратегию запускать: utils\last_strategy.txt пуст.'
    exit 0
}

$path = Join-Path $root $bat
if (-not (Test-Path -LiteralPath $path)) {
    Write-Alert ("Стратегия из last_strategy.txt не найдена: {0}" -f $bat)
    exit 0
}

Start-Process -FilePath "$env:ComSpec" -ArgumentList '/c', "`"$path`"" -WorkingDirectory $root -WindowStyle Hidden
Start-Sleep -Seconds 6
if (Test-EngineAlive) {
    Clear-Alert
} else {
    Write-Alert ("Не удалось поднять обход стратегией {0}." -f $bat)
}
exit 0
