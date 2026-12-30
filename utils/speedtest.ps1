<#
    (c) 2026 ZAPRET ULTRA contributors | MIT License - see LICENSE.txt
    ZAPRET ULTRA :: SPEEDTEST
    Проверяет не только «открывается/нет», но и РЕАЛЬНУЮ СКОРОСТЬ:
      - пропускная способность канала (Cloudflare, 3 МБ)
      - скорость загрузки страницы YouTube
      - доступность googlevideo / Discord CDN / Telegram DC
    Используется AUTO-PICK для выбора самой БЫСТРОЙ стратегии.

    Запуск вручную: START.bat -> 9  или
      powershell -File utils\speedtest.ps1 [-Bytes 3000000] [-Quiet]
#>
[CmdletBinding()]
param(
    [int]$Bytes = 3000000,
    [switch]$Quiet
)

# Сетевые вызовы обёрнуты в try/catch, поэтому глушить все ошибки подряд
# незачем: так видно настоящие поломки самого скрипта.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Net.Http

# TLS 1.2/1.3 добавляем к системным настройкам, а не вместо них.
try {
    $want = [Net.SecurityProtocolType]::Tls12
    try { $want = $want -bor [Net.SecurityProtocolType]'Tls13' } catch {}
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor $want
} catch {}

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

# Проверка сертификата включена: иначе ответ DPI-заглушки считался бы
# успешной загрузкой, а "скорость" мерилась бы по странице блокировки.
function New-Client([int]$timeoutSec) {
    $h = New-Object System.Net.Http.HttpClientHandler
    $h.AllowAutoRedirect = $true
    $h.AutomaticDecompression = [System.Net.DecompressionMethods]::GZip -bor [System.Net.DecompressionMethods]::Deflate
    $c = New-Object System.Net.Http.HttpClient($h)
    $c.Timeout = [TimeSpan]::FromSeconds($timeoutSec)
    $c.DefaultRequestHeaders.UserAgent.ParseAdd('Mozilla/5.0 (Windows NT 10.0; Win64; x64) zapret-ultra')
    return $c
}

function Measure-Download([string]$url, [int]$bytes, [int]$timeoutSec = 12) {
    $client = New-Client $timeoutSec
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
        $resp = $client.GetAsync($url, [System.Net.Http.HttpCompletionOption]::ResponseHeadersRead).Result
        if (-not $resp.IsSuccessStatusCode) { throw "HTTP $([int]$resp.StatusCode)" }
        $stream = $resp.Content.ReadAsStreamAsync().Result
        $buf = New-Object byte[] 65536
        $total = 0
        while ($total -lt $bytes) {
            $n = $stream.Read($buf, 0, $buf.Length)
            if ($n -le 0) { break }
            $total += $n
        }
        $stream.Dispose(); $resp.Dispose()
        $sw.Stop()
        $sec = [Math]::Max($sw.Elapsed.TotalSeconds, 0.001)
        # Порог 65536 был больше, чем некоторые запрошенные объёмы (60000
        # байт для превью), и успешная загрузка отмечалась как провал.
        return [pscustomobject]@{
            Ok = ($total -ge [Math]::Min($bytes, 16384)); Bytes = $total
            Seconds = [Math]::Round($sec, 2)
            Kbps = [int]($total * 8 / $sec / 1000)
        }
    } catch {
        $sw.Stop()
        return [pscustomobject]@{ Ok = $false; Bytes = 0; Seconds = [Math]::Round($sw.Elapsed.TotalSeconds,2); Kbps = 0; Error = $_.Exception.Message }
    } finally { $client.Dispose() }
}

<#
    Для доменов проверяем полноценный TLS с проверкой сертификата.
    Для голых IP (Telegram DC) рукопожатие по имени-адресу всегда
    заканчивалось бы ошибкой сертификата, поэтому там проверяется
    только установка TCP-соединения.
#>
function Measure-Tls([string]$hostName, [int]$timeoutMs = 4000) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $tcp = $null; $ssl = $null
    $parsedIp = $null
    $isIp = [Net.IPAddress]::TryParse($hostName, [ref]$parsedIp)
    try {
        $tcp = New-Object Net.Sockets.TcpClient
        $iar = $tcp.BeginConnect($hostName, 443, $null, $null)
        if (-not $iar.AsyncWaitHandle.WaitOne($timeoutMs)) { throw 'timeout' }
        $tcp.EndConnect($iar)
        if (-not $isIp) {
            $ssl = New-Object Net.Security.SslStream($tcp.GetStream(), $false)
            $ssl.ReadTimeout = $timeoutMs
            $ssl.WriteTimeout = $timeoutMs
            $ssl.AuthenticateAsClient($hostName)
        }
        $sw.Stop()
        return [pscustomobject]@{ Ok = $true; Ms = [int]$sw.ElapsedMilliseconds }
    } catch {
        $sw.Stop()
        return [pscustomobject]@{ Ok = $false; Ms = [int]$sw.ElapsedMilliseconds; Error = $_.Exception.Message }
    } finally {
        if ($ssl) { try { $ssl.Dispose() } catch {} }
        if ($tcp) { try { $tcp.Dispose() } catch {} }
    }
}

# ------------------------------------------------------------------
# 1. Пропускная способность канала
$goodput = Measure-Download "https://speed.cloudflare.com/__down?bytes=$Bytes" $Bytes 15

# 2. Скорость YouTube (страница отдаётся с серверов Google/YouTube)
$ytPage = Measure-Download 'https://www.youtube.com/' 400000 15

# 3. YouTube-статика (превью, аватары — i.ytimg.com)
$ytImg  = Measure-Download 'https://i.ytimg.com/vi/dQw4w9WgXcQ/maxresdefault.jpg' 60000 10

# 4. Доступность ключевых узлов
$probeHosts = Get-TargetHosts -File (Join-Path $PSScriptRoot 'targets.txt') -Directives @('fast-check', 'speedtest-extra')
if ($probeHosts.Count -eq 0) {
    $probeHosts = @('www.youtube.com','redirector.googlevideo.com','i.ytimg.com',
                    'discord.com','cdn.discordapp.com','149.154.167.51','1.1.1.1')
}
$tls = [ordered]@{}
foreach ($h in $probeHosts) {
    $tls[$h] = Measure-Tls $h
}

# ------------------------------------------------------------------
# Итоговый балл: скорость важнее задержки, но доступность важнее всего
$okCount = ($tls.Values | Where-Object { $_.Ok }).Count
$speedTotal = ($goodput.Kbps * 0.4) + ($ytPage.Kbps * 0.4) + ($ytImg.Kbps * 0.2)
$avgMs = 0
$msVals = @($tls.Values | Where-Object { $_.Ok } | ForEach-Object { $_.Ms })
if ($msVals.Count -gt 0) { $avgMs = [int](($msVals | Measure-Object -Average).Average) }

$score = [int]($okCount * 100000 + $speedTotal * 1.0 - $avgMs * 20)

$result = [pscustomobject]@{
    Ok            = $okCount
    Of            = $tls.Count
    Kbps          = [int]$speedTotal
    AvgMs         = $avgMs
    Score         = $score
    YtPageKbps    = $ytPage.Kbps
    GoodputKbps   = $goodput.Kbps
}

if (-not $Quiet) {
    Write-Host ''
    Write-Host ' ZAPRET ULTRA :: SPEEDTEST' -ForegroundColor Cyan
    Write-Host (' ' + ('-' * 60))
    Write-Host (" Канал (Cloudflare)      : {0} Кбит/с  ({1} КБ за {2} с)" -f $goodput.Kbps, [int]($goodput.Bytes/1024), $goodput.Seconds)
    Write-Host (" Страница YouTube        : {0} Кбит/с  ({1} КБ за {2} с)" -f $ytPage.Kbps, [int]($ytPage.Bytes/1024), $ytPage.Seconds)
    Write-Host (" Статика YouTube (ytimg) : {0} Кбит/с  ({1} КБ)" -f $ytImg.Kbps, [int]($ytImg.Bytes/1024))
    Write-Host (' ' + ('-' * 60))
    foreach ($k in $tls.Keys) {
        $v = $tls[$k]
        $line = if ($v.Ok) { "  [OK]  {0,-32} {1,5} ms" -f $k, $v.Ms } else { "  [--]  {0,-32} нет связи" -f $k }
        $color = if ($v.Ok) { 'Green' } else { 'Red' }
        Write-Host $line -ForegroundColor $color
    }
    Write-Host (' ' + ('-' * 60))
    Write-Host (" Доступно узлов: {0}/{1}   средняя задержка: {2} ms   СКОРОСТЬ-БАЛЛ: {3}" -f $okCount, $tls.Count, $avgMs, $score) -ForegroundColor Yellow
    Write-Host ''
}

$result
