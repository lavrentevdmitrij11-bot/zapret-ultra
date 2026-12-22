<#
    (c) 2026 ZAPRET ULTRA contributors | MIT License - see LICENSE.txt
    ZAPRET ULTRA :: NET AUTOSTART
    Автозапуск обхода при подключении к Wi-Fi / появлении сети (для ноутбуков).

    Создаёт задачу Планировщика ZapretUltraNetStart с триггерами:
      - событие 10000 в журнале NetworkProfile (сеть подключена) + задержка 15 с
      - вход пользователя в систему + задержка 30 с
    Задача запускает utils\watchdog.ps1: если winws2/служба не работают — поднимает.

    Использование:
      powershell -File utils\net-autostart.ps1 -Action install
      powershell -File utils\net-autostart.ps1 -Action remove
      powershell -File utils\net-autostart.ps1 -Action status
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('install','remove','status')]
    [string]$Action
)

$ErrorActionPreference = 'Continue'
$utils = $PSScriptRoot
$taskName = 'ZapretUltraNetStart'
$watchdog = Join-Path $utils 'watchdog.ps1'

function Ok($m)   { Write-Host "  [OK] $m" -ForegroundColor Green }
function Warn($m) { Write-Host "  [!]  $m" -ForegroundColor Yellow }
function Err($m)  { Write-Host "  [X]  $m" -ForegroundColor Red }

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole(
        [Security.Principal.WindowsBuiltinRole]::Administrator)
}

if ($Action -ne 'status' -and -not (Test-Admin)) {
    Warn 'Нужны права администратора — запрашиваю UAC...'
    $a = '-NoProfile -ExecutionPolicy Bypass -File "' + $PSCommandPath + '" -Action ' + $Action
    Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $a
    exit
}

switch ($Action) {

    'install' {
        if (-not (Test-Path $watchdog)) { Err "Нет файла $watchdog"; return }

        # $args - автоматическая переменная PowerShell: своё имя надёжнее
        $wdArgs = '-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + $watchdog + '"'
        $xml = @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.4" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>ZAPRET ULTRA: автозапуск обхода DPI при подключении к сети</Description>
  </RegistrationInfo>
  <Triggers>
    <EventTrigger>
      <Enabled>true</Enabled>
      <Subscription>&lt;QueryList&gt;&lt;Query Id="0" Path="Microsoft-Windows-NetworkProfile/Operational"&gt;&lt;Select Path="Microsoft-Windows-NetworkProfile/Operational"&gt;*[System[EventID=10000]]&lt;/Select&gt;&lt;/Query&gt;&lt;/QueryList&gt;</Subscription>
      <Delay>PT15S</Delay>
    </EventTrigger>
    <LogonTrigger>
      <Enabled>true</Enabled>
      <Delay>PT30S</Delay>
    </LogonTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author">
      <UserId>S-1-5-18</UserId>
      <RunLevel>HighestAvailable</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>true</AllowHardTerminate>
    <StartWhenAvailable>true</StartWhenAvailable>
    <RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>
    <IdleSettings>
      <StopOnIdleEnd>false</StopOnIdleEnd>
      <RestartOnIdle>false</RestartOnIdle>
    </IdleSettings>
    <AllowStartOnDemand>true</AllowStartOnDemand>
    <Enabled>true</Enabled>
    <Hidden>false</Hidden>
    <RunOnlyIfIdle>false</RunOnlyIfIdle>
    <WakeToRun>false</WakeToRun>
    <ExecutionTimeLimit>PT10M</ExecutionTimeLimit>
    <Priority>4</Priority>
  </Settings>
  <Actions Context="Author">
    <Exec>
      <Command>powershell.exe</Command>
      <Arguments>$wdArgs</Arguments>
    </Exec>
  </Actions>
</Task>
"@
        $tmp = Join-Path $env:TEMP 'zapret-ultra-netstart.xml'
        [IO.File]::WriteAllText($tmp, $xml, [Text.Encoding]::Unicode)
        & schtasks /Create /TN $taskName /XML $tmp /F 2>&1 | Out-Null
        if ($LASTEXITCODE -eq 0) {
            Remove-Item $tmp -Force -ErrorAction SilentlyContinue
            Ok 'Автозапуск по сети установлен'
            Write-Host '     L Срабатывает при подключении к Wi-Fi/Ethernet и при входе в систему.' -ForegroundColor DarkGray
            Write-Host '     L Проверка и подъём делает utils\watchdog.ps1 (журнал не пишется).' -ForegroundColor DarkGray
        } else {
            Err "Не удалось создать задачу. Попробуйте запустить от админа: schtasks /Create /TN $taskName /XML $tmp /F"
        }
    }

    'remove' {
        & schtasks /Delete /TN $taskName /F 2>&1 | Out-Null
        if ($LASTEXITCODE -eq 0) { Ok 'Автозапуск по сети удалён' } else { Warn 'Задача не найдена' }
    }

    'status' {
        $r = & schtasks /Query /TN $taskName /FO LIST 2>&1
        if ($LASTEXITCODE -eq 0) {
            Ok 'Автозапуск по сети: УСТАНОВЛЕН'
            $r | Select-String 'Состояние|Status|Следующее|Next' | ForEach-Object { Write-Host "     $($_.Line.Trim())" }
        } else {
            Warn 'Автозапуск по сети: не установлен'
        }
        $wd = & schtasks /Query /TN 'ZapretUltraWatchdog' 2>&1
        if ($LASTEXITCODE -eq 0) { Ok 'Сторожевой таймер (каждые 5 мин): активен' }
        else { Warn 'Сторожевой таймер: не установлен (START.bat -> 8 -> 8)' }
    }
}
