<#
    (c) 2026 ZAPRET ULTRA contributors | MIT License - see LICENSE.txt
    ZAPRET ULTRA :: FIRST RUN (универсальная настройка «всё за меня»)

    Подходит любому пользователю и любому провайдеру:
      1. YouTube WS = ws-disorder2 (лечит падение качества googlevideo)
      2. IPSet: если файл пустой — грузим полный набор диапазонов
      3. Secure DNS (DoH) Cloudflare — блокировки по DNS больше не мешают
      4. сторожевой таймер (проверка каждые 5 минут, 2 сбоя подряд → перезапуск)
      5. автозапуск при подключении к сети и при входе в Windows
      6. по желанию — установка службы (пункт 7 меню START.bat)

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

# 1. YouTube WS
"mode=$WsMode" | Set-Content -LiteralPath (Join-Path $utils 'youtube_ws.enabled') -Encoding ASCII
Ok "YouTube WS = $WsMode (против буферизации и падения на 144p)"

# 2. IPSet
$ipset  = Join-Path $lists 'ipset-all.txt'
$lines = 0
if (Test-Path $ipset) { $lines = (Get-Content $ipset | Measure-Object -Line).Lines }
if ($lines -gt 100) { Ok "IPSet уже загружен ($lines диапазонов)" }
else { Warn 'IPSet пуст. Позже: service.bat → 9. Update IPSet List (нужен интернет)' }

# 3. DoH
if (-not $SkipDoh) {
    Info 'Включаю Secure DNS (Cloudflare 1.1.1.1)...'
    try { & (Join-Path $utils 'tools.ps1') -Action doh-cloudflare | Out-Null; Ok 'DoH включён' }
    catch { Warn 'DoH не включился — сделай вручную: START.bat → 8 → 1' }
}

# 5. сторож
# Команда schtasks была скопирована из tools.ps1, и два места расходились при
# правках. Теперь установку делает сам tools.ps1 - единственный владелец задачи.
$wd = Join-Path $utils 'watchdog.ps1'
if (Test-Path $wd) {
    try {
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $utils 'tools.ps1') -Action watchdog-install | Out-Null
        if (Get-ScheduledTask -TaskName 'ZapretUltraWatchdog' -ErrorAction SilentlyContinue) {
            Ok 'Сторожевой таймер: проверка каждые 5 минут'
        } else {
            Warn 'Задача сторожа не создана'
        }
    } catch { Warn 'Задача сторожа не создана' }
}

# 6. автозапуск по сети
try { & (Join-Path $utils 'net-autostart.ps1') -Action install | Out-Null; Ok 'Автозапуск при подключении к сети / входе в Windows' }
catch { Warn 'Автозапуск по сети не установился' }

# 6b. ярлыки с иконками
# Папка shortcuts\ есть в архиве всегда, поэтому её наличие ничего не доказывало
# и [OK] печатался даже после провала. Считаем сами ярлыки.
$sc = Join-Path $utils 'shortcuts.ps1'
if (Test-Path $sc) {
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $sc -Quiet -OnlyIfMissing 2>$null
    $lnkDir = Join-Path $root 'shortcuts'
    $lnkCount = 0
    if (Test-Path $lnkDir) { $lnkCount = @(Get-ChildItem -LiteralPath $lnkDir -Filter '*.lnk' -File -ErrorAction SilentlyContinue).Count }
    if ($lnkCount -gt 0) { Ok "Ярлыки с иконками: $lnkCount шт. в папке shortcuts\" }
    else { Warn 'Ярлыки не создались — запустите вручную: START.bat → 8 → 14' }
}

# 6c. значок сборки на все .bat (откат: START.bat -> 8 -> 16)
# Это меняет вид ВСЕХ .bat в системе, а не только файлов сборки, поэтому
# молча так делать нельзя - спрашиваем (в тихом режиме не трогаем).
$off = Join-Path $utils 'baticons.off'
$ico = Join-Path $root 'icons\zapret.ico'
$wantBatIcons = $false
if (-not (Test-Path $off) -and (Test-Path $ico)) {
    if ($NoPause) {
        Info 'Значок для .bat не меняем (тихий режим)'
    } else {
        Write-Host ''
        Write-Host '  Поставить значок ZAPRET ULTRA на ВСЕ файлы .bat в системе?' -ForegroundColor Yellow
        Write-Host '  (касается не только этой папки; откат: START.bat → 8 → 16)' -ForegroundColor DarkGray
        $wantBatIcons = ((Read-Host '  Поставить? (y/N)') -match '^[YyДд]')
    }
}
if ($wantBatIcons) {
    try {
        New-Item -Path 'HKCU:\Software\Classes\batfile' -Force -ErrorAction SilentlyContinue | Out-Null
        New-ItemProperty -Path 'HKCU:\Software\Classes\batfile\DefaultIcon' -Name '(default)' `
                         -Value $ico -PropertyType ExpandString -Force -ErrorAction Stop | Out-Null
        Ok 'Значок сборки поставлен на все .bat (откат: START.bat → 8 → 16)'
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
Write-Host '   3. Всё работает? START.bat → 7 → 1 (поставить в службу)'
Write-Host ''
if (-not $NoPause) { Write-Host ' Нажми Enter, чтобы закрыть.' -ForegroundColor Green; Read-Host | Out-Null }
