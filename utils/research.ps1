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

    Результат: отчёт в %TEMP%\zapret-ultra\research-report.txt и вывод в консоль.
    Внутри папки сборки ничего не создаётся.

    Запуск: START.bat → 12   (или powershell -File utils\research.ps1)
#>
[CmdletBinding()]
param(
    [string[]]$Hosts = @('www.youtube.com','redirector.googlevideo.com','i.ytimg.com',
                         'discord.com','gateway.discord.gg','cdn.discordapp.com',
                         'web.telegram.org','drive.google.com','chatgpt.com'),
    [switch]$NoPause
)

$ErrorActionPreference = 'SilentlyContinue'
$utils = $PSScriptRoot
$root  = Split-Path -Parent $utils
# Отчёт живёт во временной папке: сборка не должна обрастать файлами.
$reportDir = Join-Path $env:TEMP 'zapret-ultra'
if (-not (Test-Path -LiteralPath $reportDir)) {
    New-Item -ItemType Directory -Path $reportDir -Force | Out-Null
}
$report = Join-Path $reportDir 'research-report.txt'

$script:certCb = [System.Net.Security.RemoteCertificateValidationCallback]{
    param($s,$c,$ch,$e) return $true
}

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
foreach ($h in $Hosts | Select-Object -First 5) {
    $sys = (Resolve-DnsName -Name $h -Type A -DnsOnly -ErrorAction SilentlyContinue |
            Where-Object { $_.IPAddress } | Select-Object -First 1).IPAddress
    $cf  = $null
    try {
        $r = Resolve-DnsName -Name $h -Type A -Server 1.1.1.1 -DnsOnly -ErrorAction Stop |
             Where-Object { $_.IPAddress } | Select-Object -First 1
        $cf = $r.IPAddress
    } catch {}
    if (-not $sys) { W ("   {0,-30} локальный DNS: НЕТ ОТВЕТА" -f $h) 'Yellow' }
    elseif (-not $cf) { W ("   {0,-30} {1,-16} (через 1.1.1.1 недоступно)" -f $h, $sys) }
    else {
        $same = ($sys -eq $cf)
        W ("   {0,-30} локальный: {1,-16} Cloudflare: {2,-16} {3}" -f $h, $sys, $cf, $(if ($same) { 'совпадает' } else { 'РАСХОЖДЕНИЕ — возможна подмена' })) `
          $(if ($same) { 'Gray' } else { 'Yellow' })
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
            if ($iar.AsyncWaitHandle.WaitOne(4000)) { $c.EndConnect($iar); $tcpOk = $true }
        } catch {}
        finally { $sw.Stop(); $tcpMs = [int]$sw.ElapsedMilliseconds; $c.Dispose() }
    }

    # TLS (по имени — проверяет SNI-фильтрацию)
    $tlsOk = $false; $ssl = $null; $tcp2 = $null
    try {
        $tcp2 = New-Object Net.Sockets.TcpClient
        $iar = $tcp2.BeginConnect($h, 443, $null, $null)
        if ($iar.AsyncWaitHandle.WaitOne(4000)) {
            $tcp2.EndConnect($iar)
            $ssl = New-Object Net.Security.SslStream($tcp2.GetStream(), $false, $script:certCb)
            $ssl.ReadTimeout = 4000; $ssl.WriteTimeout = 4000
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
            $c3.Connect($h, 443)
            $s3 = New-Object Net.Security.SslStream($c3.GetStream(), $false, $script:certCb)
            $c3.ReceiveTimeout = 5000; $s3.ReadTimeout = 5000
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

if (-not $winws) {
    W ''
    W '   ВАЖНО: замеры сделаны БЕЗ обхода (winws2 не запущен).' 'Yellow'
    W '   Запустите стратегию и повторите исследование — сравнение покажет эффект.'
}

$out | Set-Content -LiteralPath $report -Encoding UTF8

# дописываем таблицу для наглядности
$matrix | Format-Table -AutoSize | Out-String -Width 200 | Add-Content -LiteralPath $report -Encoding UTF8

W ''
if (Test-Path -LiteralPath $report) {
    W (" Полный отчёт сохранён: {0}" -f $report) 'Cyan'
} else {
    W ' Отчёт сохранить не удалось — таблица выше осталась в консоли.' 'Yellow'
}
W ''

if (-not $NoPause) { Read-Host 'Нажмите Enter, чтобы закрыть' | Out-Null }
