<#
    (c) 2026 ZAPRET ULTRA contributors | MIT License - see LICENSE.txt
    ZAPRET ULTRA :: TOOLS
    Дополнительные утилиты: DNS-over-HTTPS, тюнинг TCP, сторожевой таймер,
    бэкап настроек, просмотр авто-списка доменов.

    Использование:
      powershell -File utils\tools.ps1 -Action doh-cloudflare
      powershell -File utils\tools.ps1 -Action watchdog-install
    Action: doh-cloudflare | doh-google | doh-quad9 | doh-off | dns-flush |
            tcp-optimize | tcp-default | watchdog-install | watchdog-remove |
            watchdog-status | backup | restore | auto-hosts | auto-log | status
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('doh-cloudflare','doh-google','doh-quad9','doh-off','dns-flush',
                 'tcp-optimize','tcp-default','watchdog-install','watchdog-remove',
                 'watchdog-status','backup','restore','auto-hosts','auto-log','status')]
    [string]$Action
)

$ErrorActionPreference = 'Continue'
$root  = Split-Path -Parent $PSScriptRoot
$lists = Join-Path $root 'lists'
$utils = Join-Path $root 'utils'
$backupDir = Join-Path $root 'backup'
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
function Set-DoH([string]$server, [string]$template, [string]$name) {
    Need-Admin
    Write-Host "`n Включаю Secure DNS (DoH): $name ($server)`n" -ForegroundColor Cyan

    $adapters = Get-NetAdapter -Physical -ErrorAction SilentlyContinue |
                Where-Object { $_.Status -eq 'Up' }
    if (-not $adapters) { $adapters = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' } }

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
    Write-Host "`n Возвращаю автоматические DNS (DHCP) и отключаю DoH`n" -ForegroundColor Cyan
    $adapters = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' }
    foreach ($a in $adapters) {
        try { Set-DnsClientServerAddress -InterfaceIndex $a.ifIndex -ResetServerAddresses | Out-Null; Ok "DHCP DNS: $($a.Name)" }
        catch { Err "Не удалось сбросить DNS на '$($a.Name)'" }
    }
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
    netsh int ip reset 2>&1 | Out-Null
    ipconfig /flushdns | Out-Null
    Ok 'Сетевые настройки сброшены (перезагрузка желательна)'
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

function Watchdog-Status {
    $r = & schtasks /Query /TN $watchdogTask /FO LIST 2>&1
    if ($LASTEXITCODE -eq 0) { Ok 'Сторожевой таймер активен'; $r | Select-String 'Состояние|Status|Next|Следующее' }
    else { Warn 'Сторожевой таймер не установлен' }
}

# ---------------- бэкап ----------------
function Backup-Config {
    if (-not (Test-Path $backupDir)) { New-Item -ItemType Directory -Path $backupDir -Force | Out-Null }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $dst = Join-Path $backupDir "config-$stamp"
    New-Item -ItemType Directory -Path $dst -Force | Out-Null
    $files = @(
        'lists\list-general.txt','lists\list-google.txt','lists\list-exclude.txt',
        'lists\list-general-user.txt','lists\list-exclude-user.txt',
        'lists\ipset-all.txt','lists\ipset-exclude.txt','lists\ipset-exclude-user.txt',
        'lists\list-auto.txt',
        'utils\targets.txt','utils\youtube_ws.enabled','utils\check_updates.enabled',
        'utils\game_filter.enabled'
    )
    $n = 0
    foreach ($f in $files) {
        $src = Join-Path $root $f
        if (Test-Path $src) {
            $flat = ($f -replace '\\','_')
            Copy-Item $src (Join-Path $dst $flat) -Force
            $n++
        }
    }
    # текущая стратегия службы
    $reg = & reg query 'HKLM\System\CurrentControlSet\Services\zapret' /v zapret-discord-youtube 2>$null
    if ($LASTEXITCODE -eq 0) { $reg | Set-Content (Join-Path $dst 'service-strategy.txt') -Encoding UTF8 }
    # Каждый бэкап весит ~0,6 МБ (внутри ipset-all.txt), поэтому держим только
    # последние пять: иначе папка растёт на полгигабайта за год.
    $extra = @(Get-ChildItem $backupDir -Directory -ErrorAction SilentlyContinue |
               Sort-Object Name -Descending | Select-Object -Skip 5)
    foreach ($d in $extra) { Remove-Item $d.FullName -Recurse -Force -ErrorAction SilentlyContinue }
    if ($extra.Count -gt 0) { Write-Host "     L удалено старых бэкапов: $($extra.Count), храним последние 5" }

    Ok "Бэкап: $n файлов -> $dst"
}

function Restore-Config {
    Need-Admin
    if (-not (Test-Path $backupDir)) { Err 'Бэкапов нет'; return }
    $last = Get-ChildItem $backupDir -Directory | Sort-Object Name -Descending | Select-Object -First 1
    if (-not $last) { Err 'Бэкапов нет'; return }
    Get-ChildItem $last.FullName -File | Where-Object { $_.Name -ne 'service-strategy.txt' } | ForEach-Object {
        $target = Join-Path $lists ($_.Name -replace '^lists_','')
        Copy-Item $_.FullName $target -Force
        Ok "восстановлен lists\$($_.Name -replace '^lists_','')"
    }
    Ok "Восстановлено из $($last.Name)"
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
    if (Test-Path $wsFile) { Ok "YouTube WS: $((Get-Content $wsFile) -join ' ')" } else { Warn 'YouTube WS: по умолчанию (ws-disorder)' }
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
    'backup'           { Backup-Config }
    'restore'          { Restore-Config }
    'auto-hosts'       {
        $auto = Join-Path $lists 'list-auto.txt'
        if (Test-Path $auto) { Get-Content $auto | Sort-Object -Unique | Write-Host }
        else { Warn 'Авто-список пуст. Запустите general (ULTRA AUTO).bat и попользуйтесь интернетом.' }
    }
    'auto-log'         {
        $log = Join-Path $lists 'list-auto.log'
        if (Test-Path $log) { Get-Content $log -Tail 60 } else { Warn 'Лога пока нет' }
    }
    'status'           { Show-Status }
}
Write-Host ''
