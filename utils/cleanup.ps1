# ============================================================
#  ZAPRET ULTRA :: cleanup.ps1
#  Уборка того, что накапливается на диске за месяцы работы:
#    * backup\config-*        — по ~0,6 МБ за каждый бэкап;
#    * utils\auto-pick.log    — дописывается каждым автоподбором;
#    * utils\watchdog.log     — уже обрезается сам, но проверим;
#    * lists\list-auto.log    — пишет движок в режиме AUTO;
#    * %TEMP%\zapret_*        — остатки от обновления hosts.
#
#  Ничего не удаляется молча: сначала показываем размеры, потом чистим.
#  Параметр -DryRun показывает, что было бы удалено, и ничего не трогает.
# ============================================================

[CmdletBinding()]
param(
    [switch]$DryRun,
    [int]$KeepBackups = 5,
    [int]$LogLimitKb  = 256
)

$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'

$utils = $PSScriptRoot
$root  = Split-Path -Parent $utils

function Size([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return 0 }
    $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    if ($item -and -not $item.PSIsContainer) { return $item.Length }
    if ($item) {
        $sum = 0
        Get-ChildItem -LiteralPath $path -Recurse -File -Force -ErrorAction SilentlyContinue |
            ForEach-Object { $sum += $_.Length }
        return $sum
    }
    return 0
}

function Mb([long]$bytes) {
    if ($bytes -lt 1024) { return "$bytes Б" }
    if ($bytes -lt 1048576) { return ('{0:N0} КБ' -f ($bytes / 1KB)) }
    return ('{0:N1} МБ' -f ($bytes / 1MB))
}

function Trim-Log([string]$path, [int]$limitKb) {
    if (-not (Test-Path -LiteralPath $path)) { return 0 }
    $len = (Get-Item -LiteralPath $path).Length
    if ($len -le ($limitKb * 1KB)) { return 0 }
    $tail = Get-Content -LiteralPath $path -Tail 200 -Encoding UTF8 -ErrorAction SilentlyContinue
    if (-not $tail) { $tail = @() }
    if (-not $DryRun) {
        $header = "# ZAPRET ULTRA: лог обрезан $((Get-Date).ToString('yyyy-MM-dd HH:mm')), оставлены последние 200 строк"
        Set-Content -LiteralPath $path -Value (@($header) + $tail) -Encoding UTF8
    }
    return ($len - (Size $path))
}

$backupDir = Join-Path $root 'backup'
$logs = @(
    (Join-Path $utils 'auto-pick.log'),
    (Join-Path $utils 'watchdog.log'),
    (Join-Path $root  'lists\list-auto.log')
)

Write-Host ''
Write-Host '  ZAPRET ULTRA :: очистка логов и бэкапов' -ForegroundColor Cyan
if ($DryRun) { Write-Host '  режим проверки: ничего не удаляется' -ForegroundColor DarkGray }
Write-Host '  ----------------------------------------'

# ---------- 1. логи ----------
$logsBefore = 0
foreach ($log in $logs) { $logsBefore += (Size $log) }
Write-Host ("  Логи: {0}" -f (Mb $logsBefore))

$freed = 0
foreach ($log in $logs) {
    if (-not (Test-Path -LiteralPath $log)) { continue }
    $before = Size $log
    $delta = Trim-Log $log $LogLimitKb
    if ($before -gt ($LogLimitKb * 1KB)) {
        $freed += $delta
        $what = if ($DryRun) { 'будет обрезан' } else { 'обрезан' }
        Write-Host ("    {0} — {1} ({2}, было {3})" -f (Split-Path $log -Leaf), $what, (Mb (Size $log)), (Mb $before)) -ForegroundColor DarkGray
    }
}

# Мусорный лог автоподбора, если он разросся до мегабайт, проще убрать целиком.
$autoPick = Join-Path $utils 'auto-pick.log'
if ((Test-Path -LiteralPath $autoPick) -and (Size $autoPick) -gt 4MB) {
    if (-not $DryRun) { Remove-Item -LiteralPath $autoPick -Force -ErrorAction SilentlyContinue }
    Write-Host '    auto-pick.log больше 4 МБ — удалён полностью' -ForegroundColor DarkGray
}

# ---------- 2. бэкапы ----------
if (Test-Path -LiteralPath $backupDir) {
    $all = @(Get-ChildItem -LiteralPath $backupDir -Directory -Force -ErrorAction SilentlyContinue |
             Sort-Object Name -Descending)
    $total = Size $backupDir
    Write-Host ("  Бэкапы: {0}, папок {1}" -f (Mb $total), $all.Count)

    if ($all.Count -gt $KeepBackups) {
        $extra = $all[$KeepBackups..($all.Count - 1)]
        foreach ($old in $extra) {
            $sz = Size $old.FullName
            $freed += $sz
            if ($DryRun) {
                Write-Host ("    {0} — будет удалён ({1})" -f $old.Name, (Mb $sz)) -ForegroundColor DarkGray
            } else {
                Remove-Item -LiteralPath $old.FullName -Recurse -Force -ErrorAction SilentlyContinue
                Write-Host ("    {0} — удалён ({1})" -f $old.Name, (Mb $sz)) -ForegroundColor DarkGray
            }
        }
        Write-Host ("    оставлено последних: {0}" -f $KeepBackups) -ForegroundColor DarkGray
    } else {
        Write-Host ("    в пределах лимита ({0}) — трогать нечего" -f $KeepBackups) -ForegroundColor DarkGray
    }
} else {
    Write-Host '  Бэкапы: нет'
}

# ---------- 3. временные файлы ----------
$tempFiles = @(Get-ChildItem -LiteralPath $env:TEMP -Filter 'zapret_*' -File -Force -ErrorAction SilentlyContinue)
if ($tempFiles.Count -gt 0) {
    $tempSize = 0
    foreach ($f in $tempFiles) { $tempSize += $f.Length }
    Write-Host ("  Временные файлы: {0}, {1}" -f $tempFiles.Count, (Mb $tempSize))
    foreach ($f in $tempFiles) {
        $freed += $f.Length
        if (-not $DryRun) { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue }
        Write-Host ("    {0} — {1}" -f $f.Name, $(if ($DryRun) { 'будет удалён' } else { 'удалён' })) -ForegroundColor DarkGray
    }
}

# ---------- 4. итог ----------
Write-Host '  ----------------------------------------'
$after = (Size $root)
Write-Host ("  Освобождено: {0}" -f (Mb $freed)) -ForegroundColor Green
Write-Host ("  Папка сборки сейчас: {0}" -f (Mb $after)) -ForegroundColor DarkGray
Write-Host ''
