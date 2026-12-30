<#
    (c) 2026 ZAPRET ULTRA contributors | MIT License - see LICENSE.txt
.SYNOPSIS
    ZAPRET ULTRA - Auto Strategy Picker
    Перебирает все стратегии, измеряет реальную доступность YouTube / Discord,
    выбирает лучшую для ВАШЕГО провайдера и запускает её.

.DESCRIPTION
    Для каждой стратегии:
      1. запускает .bat (winws2 стартует с его параметрами)
      2. ждёт прогрева (--warmup секунд)
      3. проверяет TCP+TLS+HTTP до целей из utils/targets.txt и меряет задержку
      4. убивает winws2 и переходит к следующей
    В конце печатает таблицу результатов и запускает победителя.

.PARAMETER Warmup
    Сколько секунд ждать после запуска стратегии (по умолчанию 8).

.PARAMETER TimeoutMs
    Таймаут на одну цель в мс (по умолчанию 4000).

.PARAMETER Only
    Маска имён файлов стратегий, например "*ULTRA*" или "general (ALT*)".

.PARAMETER Round
    Сколько раз проверять каждую стратегию (по умолчанию 1, больше = точнее).

.PARAMETER NoLaunch
    Только показать рейтинг, ничего не запускать.
#>

[CmdletBinding()]
param(
    [int]$Warmup = 8,
    [int]$TimeoutMs = 4000,
    [string]$Only = "*",
    [int]$Round = 1,
    [int]$SpeedBytes = 1500000,
    [switch]$NoSpeed,
    [switch]$NoLaunch
)

$ErrorActionPreference = 'Continue'
$root = Split-Path -Parent $PSScriptRoot
if (-not (Test-Path (Join-Path $root 'bin\winws2.exe'))) { $root = (Get-Location).Path }
$utils = Join-Path $root 'utils'
$targetsFile = Join-Path $utils 'targets.txt'
# Ничего не пишем на диск: всё видно в этом окне, чистить потом нечего.
function Write-Log([string]$msg) {
    Write-Host ("[{0:HH:mm:ss}] {1}" -f (Get-Date), $msg)
}

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole(
        [Security.Principal.WindowsBuiltinRole]::Administrator)
}

if (-not (Test-Admin)) {
    Write-Host "Нужны права администратора. Перезапуск..." -ForegroundColor Yellow
    # Ключи-переключатели раньше терялись при повышении прав, и -NoLaunch
    # внезапно запускал победителя.
    $argLine = '-NoProfile -ExecutionPolicy Bypass -File "' + $PSCommandPath + '" ' +
               "-Warmup $Warmup -TimeoutMs $TimeoutMs -Round $Round -SpeedBytes $SpeedBytes -Only `"$Only`""
    if ($NoSpeed)  { $argLine += ' -NoSpeed' }
    if ($NoLaunch) { $argLine += ' -NoLaunch' }
    Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argLine
    exit
}

# ---------- не мешать другим проверкам ----------
# Автоподбор, тестер и исследование гоняют трафик и глушат winws2. Запущенные
# одновременно, они портят замеры друг другу, поэтому делят один мьютекс.
$script:apMutex = $null
try {
    $script:apMutex = New-Object System.Threading.Mutex($false, 'Global\ZapretUltraProbe')
    if (-not $script:apMutex.WaitOne(0)) {
        Write-Host 'Уже идёт другая проверка (автоподбор, тестер или исследование).' -ForegroundColor Yellow
        Write-Host 'Дождитесь её завершения и запустите снова.' -ForegroundColor Yellow
        exit 1
    }
} catch { $script:apMutex = $null }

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

$targets = Get-TargetHosts -File $targetsFile -Directives @('fast-check')
if ($targets.Count -eq 0) {
    # targets.txt потеряли или в нём нет строки fast-check: берём минимум,
    # на котором видно и YouTube, и Discord. Перебирать весь файл нельзя:
    # 30 стратегий на 20 узлов - это десятки минут вместо нескольких.
    $targets = @('www.youtube.com','redirector.googlevideo.com','discord.com','cdn.discordapp.com')
}

# Проверка сертификата включена: страница-заглушка провайдера отвечает и по
# TCP, и по TLS, но не может предъявить валидный сертификат на чужое имя.
# С отключённой проверкой такая заглушка засчитывалась как "цель доступна".
function Test-Host([string]$hostName, [int]$timeoutMs) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $client = $null; $ssl = $null
    try {
        $client = New-Object Net.Sockets.TcpClient
        $iar = $client.BeginConnect($hostName, 443, $null, $null)
        if (-not $iar.AsyncWaitHandle.WaitOne($timeoutMs)) { throw 'connect timeout' }
        $client.EndConnect($iar)
        $client.ReceiveTimeout = $timeoutMs
        $ssl = New-Object Net.Security.SslStream($client.GetStream(), $false)
        $ssl.ReadTimeout = $timeoutMs
        $ssl.WriteTimeout = $timeoutMs
        $ssl.AuthenticateAsClient($hostName)
        $req = "HEAD / HTTP/1.1`r`nHost: $hostName`r`nUser-Agent: zapret-ultra`r`nConnection: close`r`n`r`n"
        $bytes = [Text.Encoding]::ASCII.GetBytes($req)
        $ssl.Write($bytes, 0, $bytes.Length)
        $ssl.Flush()
        $buf = New-Object byte[] 64
        $read = $ssl.Read($buf, 0, $buf.Length)
        if ($read -le 0) { throw 'no data (DPI reset?)' }
        $sw.Stop()
        return @{ Ok = $true; Ms = [int]$sw.ElapsedMilliseconds }
    } catch {
        $sw.Stop()
        return @{ Ok = $false; Ms = [int]$sw.ElapsedMilliseconds; Err = $_.Exception.Message }
    } finally {
        if ($ssl) { $ssl.Dispose() }
        if ($client) { $client.Dispose() }
    }
}

<#
    Служба zapret поднимает winws2 заново через несколько секунд после того,
    как его убили. Раньше автоподбор этого не учитывал: часть стратегий
    замерялась поверх чужого, служебного процесса. Поэтому на время проверки
    служба останавливается, а в конце возвращается в исходное состояние.
#>
$script:svcWasRunning = $false
$script:svc = Get-Service -Name 'zapret' -ErrorAction SilentlyContinue
if ($script:svc -and $script:svc.Status -eq 'Running') {
    $script:svcWasRunning = $true
    Write-Host ' Служба zapret остановлена на время проверки и будет включена снова.' -ForegroundColor Yellow
    try { Stop-Service -Name 'zapret' -Force -ErrorAction Stop } catch {
        Write-Host ' ! Не удалось остановить службу zapret - замеры будут неточными.' -ForegroundColor Red
    }
}

function Restore-Service {
    if ($script:svcWasRunning) {
        try { Start-Service -Name 'zapret' -ErrorAction Stop; Write-Host ' Служба zapret запущена снова.' -ForegroundColor DarkGray } catch {}
    }
}

function Stop-Winws {
    Get-Process -Name winws2, winws -ErrorAction SilentlyContinue | ForEach-Object {
        try { $_.Kill() } catch {}
    }
    Start-Sleep -Milliseconds 1200
}

# ---------- список стратегий ----------
# Стратегия - это general*.bat. START.bat и GUI.bat запускать нельзя:
# они открывают меню и ничего не измеряют.
$strategies = Get-ChildItem -LiteralPath $root -Filter '*.bat' -File |
    Where-Object {
        $_.Name -like 'general*' -and
        $_.Name -like $Only -and
        (Select-String -LiteralPath $_.FullName -Pattern '--wf-tcp-out' -Quiet)
    } | Sort-Object Name

if ($strategies.Count -eq 0) { Write-Host "Стратегии не найдены." -ForegroundColor Red; exit 1 }

Write-Host ""
Write-Host " ZAPRET ULTRA :: AUTO-PICK" -ForegroundColor Cyan
Write-Host " Стратегий к проверке : $($strategies.Count)"
Write-Host " Целей                : $($targets.Count)  ($($targets -join ', '))"
Write-Host " Прогрев / таймаут    : ${Warmup}s / ${TimeoutMs}ms   раундов: $Round"
Write-Host ""

Write-Log "=== AUTO-PICK START ==="

# базовая линия без zapret (для сравнения)
Write-Log "Базовая проверка БЕЗ zapret..."
Stop-Winws
$baseOk = 0; $baseMs = 0
foreach ($t in $targets) { $r = Test-Host $t $TimeoutMs; if ($r.Ok) { $baseOk++; $baseMs += $r.Ms } }
Write-Log ("Без zapret: {0}/{1} целей доступно, суммарно {2} ms" -f $baseOk, $targets.Count, $baseMs)

$results = @()

foreach ($file in $strategies) {
    $name = $file.Name
    $bestScore = $null

    for ($r = 1; $r -le $Round; $r++) {
        Write-Log "Проверка: $name (раунд $r)"
        Stop-Winws
        try {
            Start-Process -FilePath "$env:ComSpec" -ArgumentList '/c', "`"$($file.FullName)`"" `
                -WorkingDirectory $root -WindowStyle Hidden | Out-Null
        } catch {
            Write-Log "  ! не удалось запустить: $($_.Exception.Message)"; break
        }

        Start-Sleep -Seconds $Warmup

        $running = Get-Process -Name winws2, winws -ErrorAction SilentlyContinue
        if (-not $running) { Write-Log "  ! winws2 не запустился, пропуск"; break }

        $ok = 0; $total = 0; $fails = @()
        foreach ($t in $targets) {
            $res = Test-Host $t $TimeoutMs
            if ($res.Ok) { $ok++; $total += $res.Ms } else { $fails += $t }
        }

        $avgMs = if ($ok -gt 0) { [int]($total / $ok) } else { 0 }

        # ---- замер реальной СКОРОСТИ через эту стратегию ----
        $kbps = 0
        if (-not $NoSpeed -and $ok -gt 0) {
            $sp = & (Join-Path $utils 'speedtest.ps1') -Bytes $SpeedBytes -Quiet
            if ($sp) { $kbps = [int]$sp.Kbps }
            Write-Log ("  скорость: {0} Кбит/с" -f $kbps)
        }

        $score = ($ok * 100000) + $kbps - ($avgMs * 20)
        if ($null -eq $bestScore -or $score -gt $bestScore.Score) {
            $bestScore = [pscustomobject]@{
                Strategy = $name; Ok = $ok; Of = $targets.Count
                AvgMs = $avgMs; Kbps = $kbps
                Score = $score; Failed = ($fails -join ' ')
            }
        }
        Write-Log ("  -> {0}/{1} ок, средняя {2} ms, {3} Кбит/с" -f $ok, $targets.Count, $avgMs, $kbps)
    }

    if ($bestScore) { $results += $bestScore }
}

Stop-Winws

$sorted = $results | Sort-Object -Property @{Expression='Ok';Descending=$true},
                                          @{Expression='Score';Descending=$true}

Write-Host ""
Write-Host ("=" * 78)
Write-Host (" Базовая линия без zapret: {0}/{1} целей" -f $baseOk, $targets.Count) -ForegroundColor DarkGray
Write-Host " РЕЙТИНГ СТРАТЕГИЙ" -ForegroundColor Cyan
Write-Host ("=" * 78)
$i = 0
$rep = foreach ($row in $sorted) {
    $i++
    [pscustomobject]@{
        '#'         = $i
        'Стратегия' = $row.Strategy
        'Доступно'  = "$($row.Ok)/$($row.Of)"
        'Кбит/с'    = $row.Kbps
        'Сред. мс'  = $row.AvgMs
    }
}
$rep | Format-Table -AutoSize | Out-String -Width 200 | Write-Host


$best = $sorted | Select-Object -First 1
if (-not $best) {
    Write-Host "Ни одна стратегия не запустилась. Проверьте права и антивирус." -ForegroundColor Red
    Restore-Service
    exit 1
}

Write-Host ""
Write-Host " ПОБЕДИТЕЛЬ: $($best.Strategy)  ($($best.Ok)/$($best.Of), $($best.Kbps) Кбит/с, $($best.AvgMs) ms)" -ForegroundColor Green
Write-Log "Победитель: $($best.Strategy) $($best.Ok)/$($best.Of) $($best.AvgMs)ms"

if ($NoLaunch) { Restore-Service; exit 0 }

$answer = Read-Host "Запустить победителя сейчас? (Y/n)"
if ($answer -eq '' -or $answer -match '^[YyДд]') {
    Stop-Winws
    Start-Process -FilePath "$env:ComSpec" -ArgumentList '/c', "`"$($best.Strategy)`"" -WorkingDirectory $root
    # Сторожу нужно имя стратегии: перебор успел переписать last_strategy.txt
    # именем последней проверенной, поэтому пишем победителя явно.
    try { Set-Content -LiteralPath (Join-Path $utils 'last_strategy.txt') -Value $best.Strategy -Encoding UTF8 } catch {}
    Write-Host "Запущено: $($best.Strategy)" -ForegroundColor Green
    Write-Host "Чтобы поставить в автозапуск: service.bat -> 1. Install/Reinstall Service" -ForegroundColor DarkGray
} else {
    Restore-Service
}
