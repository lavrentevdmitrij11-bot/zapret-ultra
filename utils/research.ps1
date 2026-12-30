<#
    (c) 2026 ZAPRET ULTRA contributors | MIT License - see LICENSE.txt
    ZAPRET ULTRA :: RESEARCH — исследование блокировок провайдера

    Отвечает на вопрос «что именно режет провайдер»:
      DNS    — подменяет ли DNS-ответы
      IP     — доступен ли сервер по адресу без участия доменных имён
      TCP    — устанавливается ли соединение на 443
      TLS    — проходит ли рукопожатие (SNI-фильтрация)
      HTTP   — отдаёт ли сервер данные
      MTU    — нет ли проблем с размером пакета

    Результат: utils\research-report.txt + вывод в консоль с интерпретацией.

    Запуск: START.bat → 10   (или powershell -File utils\research.ps1)
#>
[CmdletBinding()]
param(
    # Пусто = взять список из utils\targets.txt (см. Get-TargetHosts ниже).
    [string[]]$Hosts = @(),
    [switch]$NoPause
)

# SilentlyContinue глушил бы и настоящие ошибки скрипта; сетевые вызовы и так
# обёрнуты в try/catch, а каждый Resolve-DnsName вызывается с -ErrorAction.
$ErrorActionPreference = 'Stop'
$utils = $PSScriptRoot
$root  = Split-Path -Parent $utils
$report = Join-Path $utils 'research-report.txt'

# ---------- цели проверок ----------
# Единственный список точек на всю сборку - utils\targets.txt. Строки
# "# fast-check:" и "# research-extra:" тестер читает как комментарии, а
# быстрые проверки берут из них имена узлов: адреса правятся в одном месте,
# а не в четырёх скриптах, как было до 2.4.0.
function Get-TargetHosts {
    param([string]$File, [string[]]$Directives)
    if (-not (Test-Path -LiteralPath $File)) { return @() }
    $lines = @()
    try { $lines = Get-Content -LiteralPath $File } catch { return @() }
    $urls = @{}
    foreach ($line in $lines) {
        if ($line -match '^\s*(\w+)\s*=\s*"https?://([^"/]+)') { $urls[$matches[1]] = $matches[2] }
    }
    $picked = @()
    foreach ($d in $Directives) {
        foreach ($line in $lines) {
            if ($line -match ('^\s*#\s*' + [Regex]::Escape($d) + '\s*:\s*(.+)$')) {
                foreach ($item in ($matches[1] -split ',')) {
                    $name = $item.Trim()
                    if (-not $name) { continue }
                    if ($urls.ContainsKey($name)) { $picked += $urls[$name] }
                    elseif ($name -match '^[A-Za-z0-9._-]+$') { $picked += $name }
                }
            }
        }
    }
    return @($picked | Select-Object -Unique)
}

if (-not $Hosts -or $Hosts.Count -eq 0) {
    $Hosts = Get-TargetHosts -File (Join-Path $utils 'targets.txt') -Directives @('fast-check', 'research-extra')
}
if (-not $Hosts -or $Hosts.Count -eq 0) {
    $Hosts = @('www.youtube.com','redirector.googlevideo.com','i.ytimg.com',
               'discord.com','gateway.discord.gg','cdn.discordapp.com',
               'web.telegram.org','drive.google.com','chatgpt.com')
}

# TLS 1.2/1.3 поверх системных настроек, без их затирания.
try {
    $want = [Net.SecurityProtocolType]::Tls12
    try { $want = $want -bor [Net.SecurityProtocolType]'Tls13' } catch {}
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor $want
} catch {}

<#
    Сертификат проверяем по-настоящему. Со свободным callback'ом ответ
    DPI-заглушки с чужим сертификатом засчитывался как "TLS ок", и
    исследование показывало зелёный там, где соединение подменено.
    Отдельно отмечаем именно ошибку сертификата: это признак подмены.
#>
$script:certBad = @{}
$script:certHost = ''
$script:certCb = [System.Net.Security.RemoteCertificateValidationCallback]{
    param($s,$c,$ch,$e)
    if ($e -ne [System.Net.Security.SslPolicyErrors]::None) {
        if ($script:certHost) { $script:certBad[$script:certHost] = [string]$e }
        return $false
    }
    return $true
}

# Единый таймаут на сетевую операцию: 21-секундное ожидание Connect() на
# девяти узлах превращало исследование в многоминутное.
$script:netTimeoutMs = 4000

# Исследование гоняет трафик к тем же узлам, что автоподбор и тестер.
# Общий мьютекс не даёт им мешать друг другу.
$script:rsMutex = $null
try {
    $script:rsMutex = New-Object System.Threading.Mutex($false, 'Global\ZapretUltraProbe')
    if (-not $script:rsMutex.WaitOne(0)) {
        Write-Host 'Уже идёт другая проверка (автоподбор, тестер или исследование).' -ForegroundColor Yellow
        if (-not $NoPause) { Read-Host 'Нажмите Enter, чтобы закрыть' | Out-Null }
        exit 1
    }
} catch { $script:rsMutex = $null }

$out = New-Object System.Collections.Generic.List[string]
function W([string]$line, [string]$color = 'Gray') {
    Write-Host $line -ForegroundColor $color
    $out.Add($line)
}

W ''
W ' ZAPRET ULTRA :: ИССЛЕДОВАНИЕ БЛОКИРОВОК' 'Cyan'
W (' ' + ('-' * 70)) 'Cyan'
W (" Дата: {0}   ПК: {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm'), $env:COMPUTERNAME)
$curStrat = if (Test-Path (Join-Path $utils 'last_strategy.txt')) { (Get-Content (Join-Path $utils 'last_strategy.txt') -Raw).Trim() } else { 'не определена' }
W (" Стратегия сейчас: {0}" -f $curStrat)
$winws = Get-Process -Name winws2,winws -ErrorAction SilentlyContinue
$engState = if ($winws) { 'ЗАПУЩЕН' } else { 'остановлен (замеры показывают работу БЕЗ обхода)' }
W (" Движок winws2: {0}" -f $engState)
W ''

# ---------- 1. DNS ----------
W ' [1] DNS: подмена ответов?' 'Cyan'

<#
    Сравнивать первый адрес локального резолвера с первым адресом 1.1.1.1
    нельзя: CDN выдаёт разные адреса при каждом запросе, и честный ответ
    выглядел как подмена. Сравниваем МНОЖЕСТВА адресов, а тревогу поднимаем
    только на настоящем признаке заглушки - сером или нулевом адресе.
    Проверяются все узлы, а не первые пять.
#>
function Resolve-Ips([string]$name, [string]$server) {
    try {
        $p = @{ Name = $name; Type = 'A'; DnsOnly = $true; ErrorAction = 'Stop' }
        if ($server) { $p['Server'] = $server }
        return @(Resolve-DnsName @p | Where-Object { $_.IPAddress } | ForEach-Object { $_.IPAddress } | Sort-Object -Unique)
    } catch { return @() }
}

function Test-StubIp([string]$ip) {
    if (-not $ip) { return $false }
    return ($ip -eq '0.0.0.0' -or $ip -eq '127.0.0.1' -or
            $ip -like '10.*' -or $ip -like '192.168.*' -or $ip -like '169.254.*' -or
            $ip -match '^172\.(1[6-9]|2[0-9]|3[01])\.')
}

$dnsSuspect = @()
foreach ($h in $Hosts) {
    $sys = Resolve-Ips $h $null
    $cf  = Resolve-Ips $h '1.1.1.1'

    if ($sys.Count -eq 0) {
        W ("   {0,-30} локальный DNS: НЕТ ОТВЕТА" -f $h) 'Yellow'
        $dnsSuspect += $h
        continue
    }
    if ($cf.Count -eq 0) {
        W ("   {0,-30} {1,-16} (через 1.1.1.1 недоступно)" -f $h, $sys[0])
        continue
    }

    $common = @($sys | Where-Object { $cf -contains $_ })
    $stub   = @($sys | Where-Object { Test-StubIp $_ })

    if ($stub.Count -gt 0) {
        W ("   {0,-30} локальный: {1,-16} ЗАГЛУШКА (серый адрес)" -f $h, $sys[0]) 'Red'
        $dnsSuspect += $h
    } elseif ($common.Count -gt 0) {
        W ("   {0,-30} локальный: {1,-16} Cloudflare: {2,-16} совпадает" -f $h, $sys[0], $cf[0])
    } else {
        W ("   {0,-30} локальный: {1,-16} Cloudflare: {2,-16} другие адреса (обычно это CDN)" -f $h, $sys[0], $cf[0]) 'DarkGray'
    }
}
W ''

# ---------- 2. TCP / IP / TLS / HTTP ----------
W ' [2] Соединение по каждому узлу' 'Cyan'
W ("   {0,-28} {1,-8} {2,-8} {3,-8} {4,-6} {5}" -f 'узел','IP','TCP','TLS','HTTP','вердикт')
$matrix = @()

foreach ($h in $Hosts) {
    $ip = (Resolve-DnsName -Name $h -Type A -DnsOnly -ErrorAction SilentlyContinue |
           Where-Object { $_.IPAddress } | Select-Object -First 1).IPAddress

    # TCP (по IP напрямую — исключает DNS из уравнения)
    $tcpOk = $false; $tcpMs = 0
    if ($ip) {
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $c = New-Object Net.Sockets.TcpClient
        try {
            $iar = $c.BeginConnect($ip, 443, $null, $null)
            if ($iar.AsyncWaitHandle.WaitOne($script:netTimeoutMs)) { $c.EndConnect($iar); $tcpOk = $true }
        } catch {}
        finally { $sw.Stop(); $tcpMs = [int]$sw.ElapsedMilliseconds; $c.Dispose() }
    }

    # TLS (по имени — проверяет SNI-фильтрацию)
    $tlsOk = $false; $ssl = $null; $tcp2 = $null
    try {
        $tcp2 = New-Object Net.Sockets.TcpClient
        $script:certHost = $h
        $iar = $tcp2.BeginConnect($h, 443, $null, $null)
        if ($iar.AsyncWaitHandle.WaitOne($script:netTimeoutMs)) {
            $tcp2.EndConnect($iar)
            $ssl = New-Object Net.Security.SslStream($tcp2.GetStream(), $false, $script:certCb)
            $ssl.ReadTimeout = $script:netTimeoutMs; $ssl.WriteTimeout = $script:netTimeoutMs
            $ssl.AuthenticateAsClient($h)
            $tlsOk = $true
        }
    } catch {}
    finally { if ($ssl) { $ssl.Dispose() }; if ($tcp2) { $tcp2.Dispose() } }

    # HTTP по уже проверенному TLS-каналу
    $httpOk = $false
    if ($tlsOk) {
        $c3 = New-Object Net.Sockets.TcpClient; $s3 = $null
        try {
            # Connect() без таймаута ждал системные ~21 секунду на каждом
            # недоступном узле - на девяти узлах это минуты тишины.
            $iar3 = $c3.BeginConnect($h, 443, $null, $null)
            if (-not $iar3.AsyncWaitHandle.WaitOne($script:netTimeoutMs)) { throw 'connect timeout' }
            $c3.EndConnect($iar3)
            $s3 = New-Object Net.Security.SslStream($c3.GetStream(), $false, $script:certCb)
            $c3.ReceiveTimeout = $script:netTimeoutMs; $s3.ReadTimeout = $script:netTimeoutMs
            $s3.AuthenticateAsClient($h)
            $req = "HEAD / HTTP/1.1`r`nHost: $h`r`nUser-Agent: zapret-ultra`r`nConnection: close`r`n`r`n"
            $b = [Text.Encoding]::ASCII.GetBytes($req)
            $s3.Write($b,0,$b.Length); $s3.Flush()
            $buf = New-Object byte[] 32
            if ($s3.Read($buf,0,32) -gt 0) { $httpOk = $true }
        } catch {}
        finally { if ($s3) { $s3.Dispose() }; $c3.Dispose() }
    }

    $verdict = if ($tcpOk -and $tlsOk -and $httpOk) { 'работает' }
               elseif ($tcpOk -and -not $tlsOk) { 'TLS/SNI режется' }
               elseif (-not $tcpOk) { 'IP недоступен' }
               else { 'TLS ок, HTTP режется' }

    $color = if ($verdict -eq 'работает') { 'Green' } else { 'Yellow' }
    W ("   {0,-28} {1,-8} {2,-8} {3,-8} {4,-6} {5}" -f `
        $h.Substring(0,[Math]::Min(28,$h.Length)), $(if ($ip) { $ip } else { '—' }),
        $(if ($tcpOk) { "ок ${tcpMs}мс" } else { 'нет' }),
        $(if ($tlsOk) { 'ок' } else { 'нет' }),
        $(if ($httpOk) { 'ок' } else { 'нет' }), $verdict) $color

    $matrix += [pscustomobject]@{ Host=$h; IP=$ip; Tcp=$tcpOk; Tls=$tlsOk; Http=$httpOk; Verdict=$verdict }
}
W ''

# ---------- 3. MTU ----------
W ' [3] MTU: проходят ли крупные пакеты?' 'Cyan'
$mtuOk = $null
$p = & ping -n 1 -f -l 1472 1.1.1.1 2>&1 | Out-String
if ($p -match 'TTL=' -or $p -match 'ttl=') { $mtuOk = $true;  W '   1472 байта проходят — MTU в порядке' 'Green' }
else { $mtuOk = $false; W '   1472 байта НЕ проходят — вероятны проблемы с MTU (фрагментация)' 'Yellow' }
W ''

# ---------- 4. Итог ----------
W ' [4] Интерпретация' 'Cyan'
$sniblocks = @($matrix | Where-Object { $_.Verdict -eq 'TLS/SNI режется' })
$ipblocks  = @($matrix | Where-Object { $_.Verdict -eq 'IP недоступен' })
$good      = @($matrix | Where-Object { $_.Verdict -eq 'работает' })

if ($good.Count -eq $matrix.Count) {
    W '   Всё доступно. Если видео всё равно тормозит — это дроссель скорости, не блокировка:' 'Green'
    W '   проверьте SPEEDTEST (googlevideo) и включите YouTube WS → ws-disorder2.'
}
if ($sniblocks.Count -gt 0) {
    W ("   SNI-фильтрация у: {0}" -f (($sniblocks | ForEach-Object { $_.Host }) -join ', ')) 'Yellow'
    W '   Лечится fake/multidisorder — это как раз то, что делают стратегии ULTRA.'
}
if ($ipblocks.Count -gt 0) {
    W ("   Похоже на блокировку по IP у: {0}" -f (($ipblocks | ForEach-Object { $_.Host }) -join ', ')) 'Red'
    W '   DPI-обход тут бессилен: нужен прокси/VPN именно для этих сервисов.'
}
if ($script:certBad.Count -gt 0) {
    W ("   Подменённый сертификат у: {0}" -f (($script:certBad.Keys | Sort-Object) -join ', ')) 'Red'
    W '   Это не DPI-фильтр, а перехват TLS: трафик расшифровывает посредник'
    W '   (корпоративный прокси, антивирус с HTTPS-сканированием или провайдер).'
}
if ($dnsSuspect.Count -gt 0) {
    W ("   DNS отвечает заглушкой для: {0}" -f ($dnsSuspect -join ', ')) 'Yellow'
    W '   Поможет DoH: START.bat → 8 → 1 (DNS провайдера перестанет врать).'
}

if (-not $winws) {
    W ''
    W '   ВАЖНО: замеры сделаны БЕЗ обхода (winws2 не запущен).' 'Yellow'
    W '   Запустите стратегию и повторите исследование — сравнение покажет эффект.'
}

W ''
W (" Полный отчёт сохранён: {0}" -f $report) 'Cyan'
W ''

$out | Set-Content -LiteralPath $report -Encoding UTF8

# дописываем таблицу для наглядности
$matrix | Format-Table -AutoSize | Out-String -Width 200 | Add-Content -LiteralPath $report -Encoding UTF8

if (-not $NoPause) { Read-Host 'Нажмите Enter, чтобы закрыть' | Out-Null }
