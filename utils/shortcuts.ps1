<#
    (c) 2026 ZAPRET ULTRA contributors | MIT License - see LICENSE.txt
    ZAPRET ULTRA :: SHORTCUTS — красивые ярлыки с иконками

    Что делает:
      • берёт папку icons\ (40 оригинальных .ico)
      • создаёт папку shortcuts\ с ярлыками на каждый .bat
      • каждому ярлыку — своя иконка, рабочая папка и запуск от администратора
      • у ярлыка START.bat — иконка zapret.ico

    Запуск: START.bat → 13   (или powershell -File utils\shortcuts.ps1)
    Ничего не удаляет и не меняет в системных настройках.
#>
[CmdletBinding()]
param(
    [switch]$NoPause,
    [switch]$OpenFolder,
    [switch]$Quiet,         # без вывода и без ожидания Enter (для авто-запуска)
    [switch]$NoDesktop      # не трогать рабочий стол
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}

$utils = $PSScriptRoot
$root  = Split-Path -Parent $utils
$icons = Join-Path $root 'icons'
$out   = Join-Path $root 'shortcuts'

function Line([string]$t, [string]$c = 'Gray') {
    Write-Host $t -ForegroundColor $c
}

if (-not $Quiet) {
    Line ''
    Line ' ZAPRET ULTRA :: ЯРЛЫКИ С ИКОНКАМИ' 'Cyan'
    Line (' ' + ('-' * 66)) 'Cyan'
}

if (-not (Test-Path -LiteralPath $icons)) {
    Line " [!] Папка icons\ не найдена рядом с $root" 'Red'
    Line '     Распакуйте архив целиком, не по частям.' 'Yellow'
    if (-not $Quiet -and -not $NoPause) { Read-Host ' Нажмите Enter' | Out-Null }
    exit 1
}

# ---- соответствие «файл .bat → иконка» ----
$map = @{
    'START.bat'                        = 'zapret.ico'
    'AUTO-PICK.bat'                    = 'auto-pick.ico'
    'SPEEDTEST.bat'                    = 'speedtest.ico'
    'TOOLS.bat'                        = 'tools.ico'
    'GUI.bat'                          = 'gui.ico'
    'TRAY.bat'                         = 'tray.ico'
    'ICONS.bat'                        = 'icons.ico'
    'BAT-ICONS.bat'                    = 'icons.ico'
    'service.bat'                      = 'service.ico'
}

function Get-IconFor([string]$file) {
    $n = [IO.Path]::GetFileNameWithoutExtension($file)
    if ($map.ContainsKey($file)) { return $map[$file] }
    if ($n -like 'general*') {
        # general (ULTRA MAX).bat → general-ultra-max.ico
        $slug = $n.ToLower() -replace '[()]', '' -replace '\s+', '-' -replace '-+', '-'
        $slug = $slug.Trim('-')
        $cand = Join-Path $icons ($slug + '.ico')
        if (Test-Path -LiteralPath $cand) { return $slug + '.ico' }
        return 'zapret.ico'
    }
    return 'zapret.ico'
}

# ---- собираем список целей ----
$targets = @()
$targets += Get-ChildItem -LiteralPath $root -Filter '*.bat' -File |
            Sort-Object @{ Expression = { if ($_.Name -eq 'START.bat') { 0 } elseif ($_.Name -like 'general*') { 2 } else { 1 } } }, Name

if (-not $Quiet) { Write-Host (" Целей найдено: {0}" -f $targets.Count) }

if (-not (Test-Path -LiteralPath $out)) { New-Item -ItemType Directory -Path $out -Force | Out-Null }
# чистим старые ярлыки, чтобы не оставалось дублей
Get-ChildItem -LiteralPath $out -Filter '*.lnk' -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue

$wsh = New-Object -ComObject WScript.Shell
$made = 0; $skip = 0
$names = @{}

foreach ($f in $targets) {
    $ico = Get-IconFor $f.Name
    $icoPath = Join-Path $icons $ico
    # имя ярлыка = имя файла: так готовые ярлыки из архива и пересозданные не дублируются
    $base = if ($f.Name -eq 'START.bat') { 'ZAPRET ULTRA' } else { [IO.Path]::GetFileNameWithoutExtension($f.Name) }
    $lnkPath = Join-Path $out ($base + '.lnk')
    if ($names.ContainsKey($lnkPath)) { $skip++; continue }
    $names[$lnkPath] = 1

    $lnk = $wsh.CreateShortcut($lnkPath)
    $lnk.TargetPath       = $f.FullName
    $lnk.WorkingDirectory = $root
    $lnk.IconLocation     = "$icoPath,0"
    $lnk.Description      = "ZAPRET ULTRA — $($f.Name)"
    $lnk.WindowStyle      = 1            # обычное окно консоли
    $lnk.Save()

    # флаг «запуск от имени администратора» (бит 0x20 в байте 0x15 файла .lnk)
    try {
        $b = [IO.File]::ReadAllBytes($lnkPath)
        if ($b.Length -gt 0x15) {
            $b[0x15] = $b[0x15] -bor 0x20
            [IO.File]::WriteAllBytes($lnkPath, $b)
        }
    } catch {}

    $made++
    if (-not $Quiet) { Write-Host ("   + {0,-38} → {1}" -f $base, $ico) -ForegroundColor DarkGray }
}

if (-not $Quiet) {
    Line ''
    Line (" Готово: создано ярлыков {0}{1}" -f $made, $(if ($skip) { ", пропущено $skip" } else { '' })) 'Green'
    Line (" Папка: {0}" -f $out)
    Line ''
    Line ' Откройте папку shortcuts\ — там всё с иконками и запуском от админа.' 'DarkGray'
    Line ' Закрепить на панели задач: правый клик по ярлыку → «Закрепить».' 'DarkGray'
    Line ''
}
# ярлык-точка входа в корне папки (START.bat)
$startBat = Join-Path $root 'START.bat'
if (Test-Path -LiteralPath $startBat) {
    $rootLnk = Join-Path $root 'ZAPRET ULTRA.lnk'
    $rl = $wsh.CreateShortcut($rootLnk)
    $rl.TargetPath       = $startBat
    $rl.WorkingDirectory = $root
    $rl.IconLocation     = "$(Join-Path $icons 'zapret.ico'),0"
    $rl.Description      = 'ZAPRET ULTRA - menu'
    $rl.WindowStyle      = 1
    $rl.Save()
}

# ---- ярлыки на рабочем столе ----
# Windows не умеет давать отдельную иконку каждому .bat: значок назначается
# расширению целиком, и один .ico приходится делить на все батники сразу.
# Поэтому готовые ярлыки кладутся туда, где их видно сразу: папка
# ZAPRET ULTRA на рабочем столе. У каждого ярлыка своя иконка, рабочая
# папка и запуск от администратора.
function Install-DesktopSet {
    $count = 0
    try {
        $desktop = [Environment]::GetFolderPath('Desktop')
        if ([string]::IsNullOrWhiteSpace($desktop)) { return 0 }
        $dir = Join-Path $desktop 'ZAPRET ULTRA'
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }

        $items = @(
            @{ n = 'ZAPRET ULTRA';                 f = 'START.bat';   i = 'zapret.ico'  },
            @{ n = 'Панель (GUI)';                 f = 'GUI.bat';     i = 'gui.ico'     },
            @{ n = 'Иконка в трее (Ctrl+Alt+Z)';   f = 'TRAY.bat';    i = 'tray.ico'    },
            @{ n = 'Служба и диагностика';         f = 'service.bat'; i = 'service.ico' }
        )

        foreach ($it in $items) {
            $target = Join-Path $root $it.f
            $icoPath = Join-Path $icons $it.i
            if (-not (Test-Path -LiteralPath $target)) { continue }
            if (-not (Test-Path -LiteralPath $icoPath)) { continue }
            $link = Join-Path $dir ($it.n + '.lnk')
            $s = $wsh.CreateShortcut($link)
            $s.TargetPath       = $target
            $s.WorkingDirectory = $root
            $s.IconLocation     = "$icoPath,0"
            $s.Description      = 'ZAPRET ULTRA - ' + $it.f
            $s.WindowStyle      = 1
            $s.Save()
            # тот же приём, что и для папки shortcuts: бит 0x20 = «от администратора»
            try {
                $b = [IO.File]::ReadAllBytes($link)
                if ($b.Length -gt 0x15) {
                    $b[0x15] = $b[0x15] -bor 0x20
                    [IO.File]::WriteAllBytes($link, $b)
                }
            } catch {}
            $count++
        }

        # инструкция открывается браузером, поэтому ярлык - на .html, без прав админа
        $doc = Join-Path $root 'docs\ИНСТРУКЦИЯ.html'
        if ((Test-Path -LiteralPath $doc) -and (Test-Path -LiteralPath (Join-Path $icons 'zapret.ico'))) {
            $link = Join-Path $dir 'Инструкция.lnk'
            $s = $wsh.CreateShortcut($link)
            $s.TargetPath   = $doc
            $s.IconLocation = "$(Join-Path $icons 'zapret.ico'),0"
            $s.Description  = 'ZAPRET ULTRA - инструкция'
            $s.Save()
            $count++
        }
    } catch { }
    return $count
}

$desktopMade = 0
if (-not $NoDesktop) { $desktopMade = Install-DesktopSet }

if ($made -eq 0 -and $Quiet) { exit 1 }

if (-not $Quiet -and $desktopMade -gt 0) {
    Line ''
    Line (" Ярлыки с иконками уже на рабочем столе: папка ZAPRET ULTRA ({0})" -f $desktopMade) 'Green'
}

if ($OpenFolder) { Start-Process -FilePath $out }

if (-not $Quiet -and -not $NoPause) { Read-Host ' Нажмите Enter, чтобы закрыть' | Out-Null }
