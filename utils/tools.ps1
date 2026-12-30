<#
    (c) 2026 ZAPRET ULTRA contributors | MIT License - see LICENSE.txt
    ZAPRET ULTRA :: TOOLS
    Дополнительные утилиты: DNS-over-HTTPS, тюнинг TCP, сторожевой таймер,
    тюнинг TCP, просмотр авто-списка доменов.

    Использование:
      powershell -File utils\tools.ps1 -Action doh-cloudflare
      powershell -File utils\tools.ps1 -Action watchdog-install
    Action: doh-cloudflare | doh-google | doh-quad9 | doh-off | dns-flush |
            tcp-optimize | tcp-default | watchdog-install | watchdog-remove |
            watchdog-status | auto-hosts | status
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('doh-cloudflare','doh-google','doh-quad9','doh-off','dns-flush',
                 'tcp-optimize','tcp-default','watchdog-install','watchdog-remove',
                 'watchdog-status','auto-hosts','status')]
    [string]$Action
)

$ErrorActionPreference = 'Continue'
$root  = Split-Path -Parent $PSScriptRoot
$lists = Join-Path $root 'lists'
$utils = Join-Path $root 'utils'
$watchdogTask = 'ZapretUltraWatchdog'

function Ok($m)   { Write-Host "  [OK] $m"   -ForegroundColor Green }
function Warn($m) { Write-Host "  [!]  $m"   -ForegroundColor Yellow }
function Err($m)  { Write-Host "  [X]  $m"   -ForegroundColor Red }

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole(
        [Security.Principal.WindowsBuiltinRole]::Administrator)
}

function Need-Admin {
    if (-not (Test-Admin)) {
        Warn 'Нужны права администратора — запрашиваю UAC...'
        $a = '-NoProfile -ExecutionPolicy Bypass -File "' + $PSCommandPath + '" -Action ' + $Action
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $a
        exit
    }
}

# ---------------- DNS over HTTPS ----------------
# Прежние адреса DNS сохраняются в utils\dns-backup.json. Без этого «doh-off»
# мог только включить DHCP, а вручную прописанные корпоративные или домашние
# серверы пропадали навсегда.
$script:dnsBackup = Join-Path $utils 'dns-backup.json'

function Save-DnsState($adapters) {
    if (Test-Path -LiteralPath $script:dnsBackup) { return }   # первый снимок - самый ценный
    try {
        $state = foreach ($a in $adapters) {
            $cur = Get-DnsClientServerAddress -InterfaceIndex $a.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
            [pscustomobject]@{
                Index   = $a.ifIndex
                Name    = $a.Name
                Servers = @($cur.ServerAddresses)
            }
        }
        $state | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $script:dnsBackup -Encoding UTF8
        Ok "Прежние DNS сохранены: $($script:dnsBackup)"
    } catch { Warn "Не удалось сохранить прежние DNS: $($_.Exception.Message)" }
}

function Set-DoH([string]$server, [string]$template, [string]$name) {
    Need-Admin
    Write-Host "`n Включаю Secure DNS (DoH): $name ($server)`n" -ForegroundColor Cyan

    $adapters = Get-NetAdapter -Physical -ErrorAction SilentlyContinue |
                Where-Object { $_.Status -eq 'Up' }
    if (-not $adapters) { $adapters = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' } }

    Save-DnsState $adapters

    foreach ($a in $adapters) {
        try {
            Set-DnsClientServerAddress -InterfaceIndex $a.ifIndex -ServerAddresses $server | Out-Null
            Ok "DNS на '$($a.Name)' -> $server"
        } catch { Err "Не удалось сменить DNS на '$($a.Name)': $($_.Exception.Message)" }
    }

    # регистрация DoH-шаблона (Win10 2004+ / Win11)
    netsh dns add encryption server=$server dohtemplate=$template autoupgrade=yes udpfallback=no 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0) { Ok "DoH-шаблон зарегистрирован: $template" }
    else { Warn "netsh не зарегистрировал шаблон (старая Windows?). DoH может не включиться, DNS всё равно сменён." }

    # принудительный апгрейд на уже настроенных серверах
    netsh dns update encryption server=$server 2>$null | Out-Null

    try {
        $key = 'HKLM:\SYSTEM\CurrentControlSet\Services\Dnscache\Parameters'
        if (-not (Test-Path $key)) { New-Item -Path $key -Force | Out-Null }
        New-ItemProperty -Path $key -Name 'EnableAutoDoh' -Value 2 -PropertyType DWord -Force | Out-Null
        Ok 'EnableAutoDoh = 2 (авто-переход на DoH включён)'
    } catch { Warn 'Не удалось выставить EnableAutoDoh в реестре' }

    Clear-DnsClientCache
    Ok 'DNS-кэш очищен'
    Write-Host "`n Проверка: откройте https://1.1.1.1/help (или dnsleaktest.com) —" -ForegroundColor DarkGray
    Write-Host " DoH должно быть 'Yes'. Перезапустите браузер.`n" -ForegroundColor DarkGray
}

function Reset-DNS {
    Need-Admin
    Write-Host "`n Возвращаю прежние DNS и отключаю DoH`n" -ForegroundColor Cyan

    $saved = $null
    if (Test-Path -LiteralPath $script:dnsBackup) {
        try { $saved = @(Get-Content -LiteralPath $script:dnsBackup -Raw | ConvertFrom-Json) } catch { $saved = $null }
    }

    $adapters = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' }
    foreach ($a in $adapters) {
        $prev = $null
        if ($saved) { $prev = $saved | Where-Object { $_.Index -eq $a.ifIndex } | Select-Object -First 1 }
        try {
            if ($prev -and @($prev.Servers).Count -gt 0) {
                Set-DnsClientServerAddress -InterfaceIndex $a.ifIndex -ServerAddresses @($prev.Servers) | Out-Null
                Ok "DNS восстановлен на '$($a.Name)': $(@($prev.Servers) -join ', ')"
            } else {
                Set-DnsClientServerAddress -InterfaceIndex $a.ifIndex -ResetServerAddresses | Out-Null
                Ok "DHCP DNS: $($a.Name)"
            }
        }
        catch { Err "Не удалось сбросить DNS на '$($a.Name)'" }
    }
    if ($saved) { Remove-Item -LiteralPath $script:dnsBackup -Force -ErrorAction SilentlyContinue }
    try {
        $key = 'HKLM:\SYSTEM\CurrentControlSet\Services\Dnscache\Parameters'
        New-ItemProperty -Path $key -Name 'EnableAutoDoh' -Value 0 -PropertyType DWord -Force | Out-Null
        Ok 'EnableAutoDoh = 0'
    } catch {}
    Clear-DnsClientCache
    Ok 'DNS-кэш очищен'
}

# ---------------- TCP / сетевой тюнинг ----------------
function Tcp-Optimize {
    Need-Admin
    Write-Host "`n Тюнинг TCP под обход DPI и стабильный стриминг`n" -ForegroundColor Cyan
    $cmds = @(
        @('netsh','int tcp set global autotuninglevel=normal'),
        @('netsh','int tcp set global rss=enabled'),
        @('netsh','int tcp set global ecncapability=enabled'),
        @('netsh','int tcp set global timestamps=default'),
        @('netsh','int tcp set heuristics disabled'),
        @('netsh','int tcp set supplemental Internet congestionprovider=default')
    )
    foreach ($c in $cmds) {
        $out = & $c[0] $c[1..($c.Length-1)] 2>&1
        if ($LASTEXITCODE -eq 0) { Ok ($c -join ' ') } else { Warn (($c -join ' ') + " -> $out") }
    }
    ipconfig /flushdns | Out-Null
    Ok 'Готово. Некоторым провайдерам TCP timestamps нужны — если сеть «потупеет», жми «сброс».'
}

function Tcp-Default {
    Need-Admin
    Write-Host "`n Возврат сетевых настроек к умолчанию`n" -ForegroundColor Cyan
    foreach ($c in @(
        @('netsh','int tcp set global autotuninglevel=normal'),
        @('netsh','int tcp set global rss=enabled'),
        @('netsh','int tcp set global ecncapability=disabled'),
        @('netsh','int tcp set global timestamps=default'),
        @('netsh','int tcp set heuristics default')
    )) {
        & $c[0] $c[1..($c.Length-1)] 2>&1 | Out-Null
    }
    # "netsh int ip reset" сносит статические IP, маршруты и настройки адаптеров.
    # Для возврата TCP-параметров это не нужно, поэтому спрашиваем явно.
    Write-Host ''
    Warn 'Полный сброс стека IP (netsh int ip reset) удалит статические адреса,'
    Warn 'маршруты и настройки адаптеров. Для отмены тюнинга TCP он НЕ требуется.'
    $answer = Read-Host ' Выполнить полный сброс стека IP? (y/N)'
    if ($answer -match '^[YyДд]') {
        netsh int ip reset 2>&1 | Out-Null
        Ok 'Стек IP сброшен — нужна перезагрузка'
    } else {
        Ok 'Полный сброс пропущен — изменены только параметры TCP'
    }
    ipconfig /flushdns | Out-Null
    Ok 'Сетевые настройки возвращены к умолчанию'
}

# ---------------- watchdog ----------------
function Watchdog-Install {
    Need-Admin
    $script = Join-Path $utils 'watchdog.ps1'
    if (-not (Test-Path $script)) { Err "Не найден $script"; return }
    # Запуск через wscript: powershell.exe -WindowStyle Hidden всё равно успевает
    # показать консоль на старте и она мигает каждые 5 минут.
    $vbs = Join-Path $utils 'run-hidden.vbs'
    $inner = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File \"' + $script + '\"'
    $cmd = 'wscript.exe //B //Nologo "' + $vbs + '" "' + $inner + '"'
    & schtasks /Create /TN $watchdogTask /TR $cmd /SC MINUTE /MO 5 /RL HIGHEST /F 2>&1 | Out-Null
    if ($LASTEXITCODE -eq 0) {
        & schtasks /Run /TN $watchdogTask 2>&1 | Out-Null
        Ok 'Сторожевой таймер установлен (проверка каждые 5 минут)'
        Write-Host '     L Если winws2 упадёт или служба отвалится — она будет поднята автоматически.' -ForegroundColor DarkGray
    } else { Err 'Не удалось создать задачу в Планировщике' }
}

function Watchdog-Remove {
    Need-Admin
    & schtasks /Delete /TN $watchdogTask /F 2>&1 | Out-Null
    if ($LASTEXITCODE -eq 0) { Ok 'Сторожевой таймер удалён' } else { Warn 'Задача не найдена' }
}

<#
    Раньше состояние искалось в выводе schtasks по русским и английским
    словам - на немецкой или турецкой Windows не находилось ничего.
    Планировщик доступен через ScheduledTasks: поля там одинаковы везде.
#>
function Watchdog-Status {
    $task = Get-ScheduledTask -TaskName $watchdogTask -ErrorAction SilentlyContinue
    if (-not $task) {
        $r = & schtasks /Query /TN $watchdogTask /FO LIST 2>&1
        if ($LASTEXITCODE -eq 0) { Ok 'Сторожевой таймер активен'; $r | Write-Host }
        else { Warn 'Сторожевой таймер не установлен' }
        return
    }
    Ok "Сторожевой таймер: $($task.State)"
    $info = Get-ScheduledTaskInfo -TaskName $watchdogTask -ErrorAction SilentlyContinue
    if ($info) {
        Write-Host ("     Последний запуск : {0}" -f $info.LastRunTime) -ForegroundColor DarkGray
        Write-Host ("     Код последнего   : {0}" -f $info.LastTaskResult) -ForegroundColor DarkGray
        Write-Host ("     Следующий запуск : {0}" -f $info.NextRunTime) -ForegroundColor DarkGray
    }
    $alert = Join-Path $utils 'watchdog-alert.txt'
    if (Test-Path -LiteralPath $alert) {
        Warn ("Последняя проблема: " + ((Get-Content -LiteralPath $alert -Raw).Trim()))
    }
}

# ---------------- прочее ----------------
function Dns-Flush {
    Clear-DnsClientCache
    ipconfig /flushdns 2>&1 | Out-Null
    Ok 'DNS-кэш очищен'
}

function Show-Status {
    Write-Host "`n ZAPRET ULTRA :: состояние`n" -ForegroundColor Cyan
    $svc = Get-Service -Name zapret -ErrorAction SilentlyContinue
    if ($svc) { Ok "Служба zapret: $($svc.Status)" } else { Warn 'Служба zapret не установлена' }
    $proc = Get-Process -Name winws2, winws -ErrorAction SilentlyContinue
    if ($proc) { Ok "Процесс: $($proc.Name -join ', ') (PID $($proc.Id -join ','))" } else { Warn 'winws2 не запущен' }
    $wsFile = Join-Path $utils 'youtube_ws.enabled'
    if (Test-Path $wsFile) {
        $wsMode = ((Get-Content $wsFile) -join ' ').Trim()
        if ($wsMode -match 'disabled') { Warn "YouTube WS: выключен" } else { Ok "YouTube WS: $wsMode" }
    } else { Warn 'YouTube WS: по умолчанию (ws-disorder)' }
    $doh = netsh dns show encryption 2>&1 | Out-String
    $dohCount = ([regex]::Matches($doh, 'https://')).Count
    if ($dohCount -gt 0) { Ok "DoH-шаблонов зарегистрировано: $dohCount" } else { Warn 'DoH не настроен' }
    $auto = Join-Path $lists 'list-auto.txt'
    if (Test-Path $auto) { Ok "Авто-список доменов: $((Get-Content $auto | Measure-Object -Line).Lines) строк" }
    $wd = & schtasks /Query /TN $watchdogTask 2>&1
    if ($LASTEXITCODE -eq 0) { Ok 'Сторожевой таймер: активен' } else { Warn 'Сторожевой таймер: выключен' }
}

Write-Host ''
switch ($Action) {
    'doh-cloudflare'   { Set-DoH '1.1.1.1' 'https://cloudflare-dns.com/dns-query' 'Cloudflare' }
    'doh-google'       { Set-DoH '8.8.8.8' 'https://dns.google/dns-query' 'Google' }
    'doh-quad9'        { Set-DoH '9.9.9.9' 'https://dns.quad9.net/dns-query' 'Quad9' }
    'doh-off'          { Reset-DNS }
    'dns-flush'        { Dns-Flush }
    'tcp-optimize'     { Tcp-Optimize }
    'tcp-default'      { Tcp-Default }
    'watchdog-install' { Watchdog-Install }
    'watchdog-remove'  { Watchdog-Remove }
    'watchdog-status'  { Watchdog-Status }
    'auto-hosts'       {
        $auto = Join-Path $lists 'list-auto.txt'
        if (Test-Path $auto) { Get-Content $auto | Sort-Object -Unique | Write-Host }
        else { Warn 'Авто-список пуст. Запустите general (ULTRA AUTO).bat и попользуйтесь интернетом.' }
    }
    'status'           { Show-Status }
}
Write-Host ''
