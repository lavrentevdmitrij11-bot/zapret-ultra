<#
    (c) 2026 ZAPRET ULTRA contributors | MIT License - see LICENSE.txt
    ZAPRET ULTRA :: FIRST RUN (универсальная настройка «всё за меня»)

    Подходит любому пользователю и любому провайдеру:
      1. бэкап текущих настроек
      2. YouTube WS = ws-disorder2 (лечит падение качества googlevideo)
      3. IPSet: если файл пустой — грузим полный набор диапазонов
      4. Secure DNS (DoH) Cloudflare — блокировки по DNS больше не мешают
      5. сторожевой таймер (проверка каждые 5 минут, 3 сбоя → перезапуск)
      6. автозапуск при подключении к сети и при входе в Windows
      7. по желанию — установка службы (пункт 5 меню START.bat)

    Запуск: START.bat → 3  (или powershell -File utils\firstrun.ps1)
#>
[CmdletBinding()]
param(
    [string]$WsMode = 'ws-disorder2',
    [int]$WatchdogMinutes = 5,
    [switch]$SkipDoh,
    [switch]$NoPause
)

$ErrorActionPreference = 'Continue'
$utils = $PSScriptRoot
$root  = Split-Path -Parent $utils
$lists = Join-Path $root 'lists'

function Ok($m)   { Write-Host "  [OK] $m"   -ForegroundColor Green }
function Info($m) { Write-Host "  ..  $m"    -ForegroundColor DarkGray }
function Warn($m) { Write-Host "  [!]  $m"   -ForegroundColor Yellow }
function Err($m)  { Write-Host "  [X]  $m"   -ForegroundColor Red }

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole(
        [Security.Principal.WindowsBuiltinRole]::Administrator)
}
if (-not (Test-Admin)) {
    Warn 'Нужны права администратора — запрашиваю UAC...'
    $a = '-NoProfile -ExecutionPolicy Bypass -File "' + $PSCommandPath + '"'
    Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $a
    exit
}

Write-Host ''
Write-Host ' ZAPRET ULTRA :: быстрая настройка «всё за меня»' -ForegroundColor Cyan
Write-Host (' ' + ('-' * 62))

# 1. бэкап
Info 'Делаю бэкап настроек...'
try { & (Join-Path $utils 'tools.ps1') -Action backup | Out-Null; Ok 'Бэкап в папке backup\' }
catch { Warn 'Бэкап не сделан (не критично)' }

# 2. YouTube WS
"mode=$WsMode" | Set-Content -LiteralPath (Join-Path $utils 'youtube_ws.enabled') -Encoding ASCII
Ok "YouTube WS = $WsMode (против буферизации и падения на 144p)"

# 3. IPSet
$ipset  = Join-Path $lists 'ipset-all.txt'
$backup = Join-Path $lists 'ipset-all.txt.backup'
$lines = 0
if (Test-Path $ipset) { $lines = (Get-Content $ipset | Measure-Object -Line).Lines }
if ($lines -le 2 -and (Test-Path $backup)) {
    $b = (Get-Content $backup | Measure-Object -Line).Lines
    if ($b -gt 100) {
        Copy-Item $backup $ipset -Force
        Ok "IPSet загружен ($b диапазонов) — работает обход по IP"
    }
} elseif ($lines -gt 100) { Ok "IPSet уже загружен ($lines диапазонов)" }
else { Warn 'IPSet пуст. Позже: service.bat → 9. Update IPSet List (нужен интернет)' }

# 4. DoH
if (-not $SkipDoh) {
    Info 'Включаю Secure DNS (Cloudflare 1.1.1.1)...'
    try { & (Join-Path $utils 'tools.ps1') -Action doh-cloudflare | Out-Null; Ok 'DoH включён' }
    catch { Warn 'DoH не включился — сделай вручную: TOOLS.bat → 1' }
}

# 5. сторож
$wd = Join-Path $utils 'watchdog.ps1'
if (Test-Path $wd) {
    $vbs = Join-Path $utils 'run-hidden.vbs'
    $inner = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File \"' + $wd + '\"'
    $cmd = 'wscript.exe //B //Nologo "' + $vbs + '" "' + $inner + '"'
    & schtasks /Create /TN 'ZapretUltraWatchdog' /TR $cmd /SC MINUTE /MO $WatchdogMinutes /RL HIGHEST /F 2>&1 | Out-Null
    if ($LASTEXITCODE -eq 0) { Ok "Сторожевой таймер: каждые $WatchdogMinutes мин" } else { Warn 'Задача сторожа не создана' }
}

# 6. автозапуск по сети
try { & (Join-Path $utils 'net-autostart.ps1') -Action install | Out-Null; Ok 'Автозапуск при подключении к сети / входе в Windows' }
catch { Warn 'Автозапуск по сети не установился' }

# 6b. ярлыки с иконками
$sc = Join-Path $utils 'shortcuts.ps1'
if (Test-Path $sc) {
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $sc -Quiet 2>$null
    if (Test-Path (Join-Path $root 'shortcuts')) { Ok 'Ярлыки с иконками — в папке shortcuts\' }
}

# 6c. значок сборки на все .bat (откат: BAT-ICONS.bat -> 2)
$off = Join-Path $utils 'baticons.off'
$ico = Join-Path $root 'icons\zapret.ico'
if (-not (Test-Path $off) -and (Test-Path $ico)) {
    try {
        New-Item -Path 'HKCU:\Software\Classes\batfile' -Force -ErrorAction SilentlyContinue | Out-Null
        New-ItemProperty -Path 'HKCU:\Software\Classes\batfile\DefaultIcon' -Name '(default)' `
                         -Value $ico -PropertyType ExpandString -Force -ErrorAction Stop | Out-Null
        Ok 'Значок сборки поставлен на все .bat (откат: BAT-ICONS.bat → 2)'
    } catch { Warn 'Значок для .bat не поставился — не критично' }
}

# 7. обновления обёртки
# автообновление апстрима не включаем: оно заменило бы файлы сборки
# (проверка версии доступна в service.bat → 11)
Info 'Проверка версии ядра — вручную: service.bat → 11 (автообновление выключено, чтобы не затереть сборку)'

Write-Host (' ' + ('-' * 62))
Write-Host ' Готово. Что дальше:' -ForegroundColor Yellow
Write-Host '   1. Запусти START.bat → 1 (включить обход) — проверить YouTube/Discord'
Write-Host '   2. Не помогло? START.bat → 2 (автоподбор под вашего провайдера)'
Write-Host '   3. Всё работает? START.bat → 5 (поставить в службу)'
Write-Host ''
if (-not $NoPause) { Write-Host ' Нажми Enter, чтобы закрыть.' -ForegroundColor Green; Read-Host | Out-Null }
