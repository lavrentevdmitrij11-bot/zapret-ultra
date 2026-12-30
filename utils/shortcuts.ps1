<#
    (c) 2026 ZAPRET ULTRA contributors | MIT License - see LICENSE.txt
    ZAPRET ULTRA :: SHORTCUTS — красивые ярлыки с иконками

    Что делает:
      • берёт папку icons\ (34 оригинальных .ico)
      • создаёт папку shortcuts\ с ярлыками на каждый .bat
      • каждому ярлыку — своя иконка, рабочая папка и запуск от администратора
      • у ярлыка START.bat — иконка zapret.ico

    Ярлыки пишутся напрямую, без WScript.Shell, и содержат ТОЛЬКО относительные
    пути (..\GUI.bat, ..\icons\gui.ico). Поэтому:
      • папку со сборкой можно переносить и переименовывать — ярлыки живут;
      • результат побайтово совпадает с ярлыками из архива, и проверка
        целостности (SHA256SUM.txt) сходится после пересоздания.

    Запуск: START.bat → 8 → 14   (или powershell -File utils\shortcuts.ps1)
    Ничего не удаляет и не меняет в системных настройках.
#>
[CmdletBinding()]
param(
    [switch]$NoPause,
    [switch]$OpenFolder,
    [switch]$Quiet,         # без вывода и без ожидания Enter (для авто-запуска)
    [switch]$OnlyIfMissing  # не трогать уже существующие ярлыки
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

# Версия берётся из service.bat: единственный источник правды в сборке.
function Get-BuildVersion {
    $svc = Join-Path $root 'service.bat'
    if (Test-Path -LiteralPath $svc) {
        foreach ($l in [IO.File]::ReadAllLines($svc)) {
            if ($l -match '^\s*set\s+"LOCAL_VERSION=([0-9][0-9.]*)"') { return $Matches[1] }
        }
    }
    return ''
}

<#
    Пишет .lnk вручную (MS-SHLLINK, только заголовок + строки).

    Заголовок 76 байт: сигнатура, CLSID ярлыка, LinkFlags, атрибуты, нулевые
    отметки времени (чтобы файл был воспроизводим), ShowCommand = 1.
    LinkFlags 0x000020DC = HasName | HasRelativePath | HasWorkingDir |
    HasIconLocation | IsUnicode | RunAsUser (бит 0x2000 — «от администратора»).
    Раньше бит дописывался отдельно и только ярлыкам в shortcuts\, а ярлык в
    корне оставался без прав администратора.
#>
function Write-Lnk {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Description,
        [Parameter(Mandatory)][string]$RelativePath,
        [Parameter(Mandatory)][string]$WorkingDir,
        [Parameter(Mandatory)][string]$IconLocation
    )

    $ms = New-Object IO.MemoryStream
    $bw = New-Object IO.BinaryWriter($ms)
    try {
        $bw.Write([uint32]0x0000004C)                       # HeaderSize
        $bw.Write(([byte[]](0x01,0x14,0x02,0x00,0x00,0x00,0x00,0x00,
                            0xC0,0x00,0x00,0x00,0x00,0x00,0x00,0x46)))  # LinkCLSID
        $bw.Write([uint32]0x000020DC)                       # LinkFlags
        $bw.Write([uint32]0x00000020)                       # FileAttributes: ARCHIVE
        $bw.Write([uint64]0); $bw.Write([uint64]0); $bw.Write([uint64]0)  # times
        $bw.Write([uint32]0)                                # FileSize
        $bw.Write([uint32]0)                                # IconIndex
        $bw.Write([uint32]1)                                # ShowCommand: normal
        $bw.Write([uint16]0)                                # HotKey
        $bw.Write([uint16]0); $bw.Write([uint32]0); $bw.Write([uint32]0)  # reserved

        foreach ($s in @($Description, $RelativePath, $WorkingDir, $IconLocation)) {
            $bw.Write([uint16]$s.Length)
            $bw.Write([Text.Encoding]::Unicode.GetBytes($s))
        }
        $bw.Write([uint32]0)                                # TerminalBlock
        $bw.Flush()
        [IO.File]::WriteAllBytes($Path, $ms.ToArray())
    } finally {
        $bw.Dispose(); $ms.Dispose()
    }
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
# Ярлык в корне сборки остаётся с фирменной zapret.ico - это «лицо» папки.
# Ярлык в shortcuts\ получает start.ico: иконка рисовалась именно под него и
# до 2.4.0 просто лежала в наборе без применения.
$map = @{
    'START.bat'                        = 'start.ico'
    'GUI.bat'                          = 'gui.ico'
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

$made = 0; $skip = 0
$names = @{}

foreach ($f in $targets) {
    $ico = Get-IconFor $f.Name
    # имя ярлыка = имя файла: так готовые ярлыки из архива и пересозданные не дублируются
    $base = if ($f.Name -eq 'START.bat') { 'ZAPRET ULTRA' } else { [IO.Path]::GetFileNameWithoutExtension($f.Name) }
    $lnkPath = Join-Path $out ($base + '.lnk')
    if ($names.ContainsKey($lnkPath)) { $skip++; continue }
    $names[$lnkPath] = 1

    if ($OnlyIfMissing -and (Test-Path -LiteralPath $lnkPath)) { $skip++; continue }

    Write-Lnk -Path $lnkPath `
              -Description  ("ZAPRET ULTRA - {0}" -f $f.Name) `
              -RelativePath ("..\{0}" -f $f.Name) `
              -WorkingDir   '..' `
              -IconLocation ("..\icons\{0}" -f $ico)

    $made++
    if (-not $Quiet) { Write-Host ("   + {0,-38} → {1}" -f $base, $ico) -ForegroundColor DarkGray }
}

# чистим ярлыки на удалённые стратегии, но только когда пересобираем всё
if (-not $OnlyIfMissing) {
    Get-ChildItem -LiteralPath $out -Filter '*.lnk' -File -ErrorAction SilentlyContinue |
        Where-Object { -not $names.ContainsKey($_.FullName) } |
        ForEach-Object {
            if (-not $Quiet) { Write-Host ("   - {0} (нет такого .bat)" -f $_.Name) -ForegroundColor DarkYellow }
            Remove-Item -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue
        }
}

# ярлык-точка входа в корне папки (START.bat)
$startBat = Join-Path $root 'START.bat'
if (Test-Path -LiteralPath $startBat) {
    $rootLnk = Join-Path $root 'ZAPRET ULTRA.lnk'
    if (-not ($OnlyIfMissing -and (Test-Path -LiteralPath $rootLnk))) {
        $ver = Get-BuildVersion
        $desc = if ($ver) { "ZAPRET ULTRA $ver - menu" } else { 'ZAPRET ULTRA - menu' }
        Write-Lnk -Path $rootLnk `
                  -Description  $desc `
                  -RelativePath 'START.bat' `
                  -WorkingDir   '.' `
                  -IconLocation 'icons\zapret.ico'
        $made++
    }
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

if ($made -eq 0 -and $Quiet -and -not $OnlyIfMissing) { exit 1 }

if ($OpenFolder) { Start-Process -FilePath $out }

if (-not $Quiet -and -not $NoPause) { Read-Host ' Нажмите Enter, чтобы закрыть' | Out-Null }
