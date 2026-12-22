# ============================================================
#  ZAPRET ULTRA :: disk-usage.ps1
#  Одна строка про то, сколько занимает папка сборки и что из этого
#  выросло само: логи и бэкапы. Вывод читает service.bat (диагностика).
# ============================================================
$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference    = 'SilentlyContinue'

$root  = Split-Path -Parent $PSScriptRoot

function Get-Size([string]$path) {
    $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
    if (-not $item) { return 0 }
    if (-not $item.PSIsContainer) { return $item.Length }
    $sum = 0
    Get-ChildItem -LiteralPath $path -Recurse -File -Force -ErrorAction SilentlyContinue |
        ForEach-Object { $sum += $_.Length }
    return $sum
}

$all  = Get-Size $root
$logs = (Get-Size (Join-Path $root 'utils\auto-pick.log')) +
        (Get-Size (Join-Path $root 'utils\watchdog.log')) +
        (Get-Size (Join-Path $root 'lists\list-auto.log'))
$backups = Get-Size (Join-Path $root 'backup')
$backupCount = @(Get-ChildItem -LiteralPath (Join-Path $root 'backup') -Directory -Force -ErrorAction SilentlyContinue).Count

'{0:N1} MB total, {1:N0} KB logs, {2:N1} MB backups ({3})' -f `
    ($all / 1MB), ($logs / 1KB), ($backups / 1MB), $backupCount
