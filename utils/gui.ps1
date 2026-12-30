<#
    (c) 2026 ZAPRET ULTRA contributors | MIT License - see LICENSE.txt
    ZAPRET ULTRA :: GUI — графическая панель

    Тёмное окно, всё управление мышью:
      • большая кнопка ВКЛЮЧИТЬ / ВЫКЛЮЧИТЬ обход
      • статус движка и службы обновляется каждые 3 секунды
      • выбор любой из 30 стратегий списком
      • переключатели: YouTube WS, IPSet, Game Filter
      • быстрые кнопки: автоподбор, скорость, исследование, инструменты, служба, ярлыки, инструкция
      • журнал действий

    Запуск: GUI.bat  (права администратора запрашиваются сами)
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()

$utils = $PSScriptRoot
$root  = Split-Path -Parent $utils

# ---------- права администратора ----------
function Test-Admin {
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        $pr = New-Object Security.Principal.WindowsPrincipal($id)
        return $pr.IsInRole([Security.Principal.WindowsBuiltinRole]::Administrator)
    } catch { return $false }
}
# ---------- один экземпляр ----------
# Каждый экземпляр держит таймер и опрашивает процессы. Две панели сразу -
# это лишний расход на слабом ноутбуке, поэтому вторая просто закрывается.
# Проверка идёт ДО запроса прав: иначе второй запуск успевал показать ещё одно
# окно UAC и только после повышения понимал, что панель уже открыта.
# Метка целостности Low нужна, чтобы обычный (не повышенный) запуск увидел
# мьютекс панели, уже работающей от администратора: иначе он его просто не
# откроет и покажет лишнее окно UAC.
$script:guiMutex = $null
try {
    $created = $false
    try {
        $sec = New-Object System.Security.AccessControl.MutexSecurity
        $sec.SetSecurityDescriptorSddlForm('D:(A;;0x1F0001;;;WD)S:(ML;;NW;;;LW)')
        $script:guiMutex = New-Object System.Threading.Mutex($false, 'Local\ZapretUltraGui', [ref]$created, $sec)
    } catch {
        $script:guiMutex = New-Object System.Threading.Mutex($false, 'Local\ZapretUltraGui')
    }
    if (-not $script:guiMutex.WaitOne(0)) { exit }
} catch { $script:guiMutex = $null }

if (-not (Test-Admin)) {
    # Мьютекс освобождаем до повышения прав: его должен взять уже новый,
    # административный экземпляр.
    try { if ($script:guiMutex) { $script:guiMutex.ReleaseMutex(); $script:guiMutex.Dispose(); $script:guiMutex = $null } } catch {}
    try {
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList @(
            '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $PSCommandPath + '"')
        ) | Out-Null
    } catch {}
    exit
}

# ---------- версия сборки ----------
# Единственный источник правды - service.bat. Раньше номер был вписан в трёх
# местах этого файла и расходился с остальной сборкой после релиза.
function Get-BuildVersion {
    try {
        foreach ($l in [IO.File]::ReadAllLines((Join-Path $root 'service.bat'))) {
            if ($l -match '^\s*set\s+"LOCAL_VERSION=([0-9][0-9.]*)"') { return $Matches[1] }
        }
    } catch {}
    return ''
}
$ver = Get-BuildVersion
$verText = if ($ver) { "v$ver" } else { '' }

# ---------- палитра ----------
$C = @{
    bg      = [Drawing.Color]::FromArgb(18, 19, 26)
    panel   = [Drawing.Color]::FromArgb(28, 30, 42)
    panel2  = [Drawing.Color]::FromArgb(36, 39, 55)
    line    = [Drawing.Color]::FromArgb(52, 56, 78)
    txt     = [Drawing.Color]::FromArgb(232, 234, 242)
    dim     = [Drawing.Color]::FromArgb(150, 156, 178)
    accent  = [Drawing.Color]::FromArgb(122, 91, 255)
    accent2 = [Drawing.Color]::FromArgb(55, 214, 122)
    warn    = [Drawing.Color]::FromArgb(255, 176, 31)
    danger  = [Drawing.Color]::FromArgb(255, 92, 92)
}

# ---------- окно ----------
$form = New-Object Windows.Forms.Form
$form.Text = ('ZAPRET ULTRA ' + $ver).Trim()
$form.ClientSize = New-Object Drawing.Size(940, 660)
$form.StartPosition = 'CenterScreen'
$form.BackColor = $C.bg
$form.ForeColor = $C.txt
$form.Font = New-Object Drawing.Font('Segoe UI', 9.5)
$form.FormBorderStyle = 'FixedSingle'
$form.MaximizeBox = $false
try {
    $ico = Join-Path $root 'icons\zapret.ico'
    if (Test-Path -LiteralPath $ico) { $form.Icon = New-Object Drawing.Icon($ico) }
} catch {}

# ---------- шапка ----------
$head = New-Object Windows.Forms.Panel
$head.SetBounds(0, 0, 940, 92)
$head.BackColor = $C.panel

$logo = New-Object Windows.Forms.Label
$logo.Text = 'ZAPRET ULTRA'
$logo.Font = New-Object Drawing.Font('Segoe UI Semibold', 22, [Drawing.FontStyle]::Bold)
$logo.ForeColor = $C.txt
$logo.SetBounds(24, 16, 340, 40)

$sub = New-Object Windows.Forms.Label
$sub.Text = (@('обход DPI для YouTube и Discord', $verText, 'MIT') | Where-Object { $_ }) -join '   ·   '
$sub.ForeColor = $C.dim
$sub.SetBounds(26, 56, 520, 20)

$pill = New-Object Windows.Forms.Label
$pill.Text = 'проверка…'
$pill.TextAlign = 'MiddleCenter'
$pill.Font = New-Object Drawing.Font('Segoe UI Semibold', 11, [Drawing.FontStyle]::Bold)
$pill.SetBounds(720, 24, 190, 44)
$pill.BackColor = $C.panel2
$pill.ForeColor = $C.dim

$head.Controls.AddRange(@($logo, $sub, $pill))

# ---------- главный переключатель ----------
$btnPower = New-Object Windows.Forms.Button
$btnPower.Text = 'ВКЛЮЧИТЬ ОБХОД'
$btnPower.Font = New-Object Drawing.Font('Segoe UI Semibold', 15, [Drawing.FontStyle]::Bold)
$btnPower.FlatStyle = 'Flat'
$btnPower.FlatAppearance.BorderSize = 0
$btnPower.BackColor = $C.accent
$btnPower.ForeColor = [Drawing.Color]::White
$btnPower.SetBounds(24, 112, 420, 74)
$btnPower.Cursor = 'Hand'

# ---------- стратегия ----------
$lblStrat = New-Object Windows.Forms.Label
$lblStrat.Text = 'Стратегия'
$lblStrat.ForeColor = $C.dim
$lblStrat.SetBounds(470, 106, 200, 18)

$cmbStrat = New-Object Windows.Forms.ComboBox
$cmbStrat.DropDownStyle = 'DropDownList'
$cmbStrat.FlatStyle = 'Flat'
$cmbStrat.BackColor = $C.panel2
$cmbStrat.ForeColor = $C.txt
$cmbStrat.SetBounds(470, 126, 330, 26)

$btnApply = New-Object Windows.Forms.Button
$btnApply.Text = 'Применить'
$btnApply.FlatStyle = 'Flat'
$btnApply.FlatAppearance.BorderColor = $C.line
$btnApply.BackColor = $C.panel2
$btnApply.ForeColor = $C.txt
$btnApply.SetBounds(812, 125, 104, 28)
$btnApply.Cursor = 'Hand'

$lblHint = New-Object Windows.Forms.Label
$lblHint.Text = 'Если не работает — сначала автоподбор'
$lblHint.ForeColor = $C.dim
# Текст был длиннее плашки и обрывался на «под вашего прова»: под подсказку
# отведено 446 px, а прежняя строка в них не влезала. Формулировка сокращена до
# сути, ширина зафиксирована, высота с запасом на две строки — так подсказка
# читается целиком и при другом системном шрифте.
$lblHint.AutoSize = $false
$lblHint.SetBounds(470, 150, 446, 40)

# ---------- переключатели ----------
$boxWs = New-Object Windows.Forms.CheckBox
$boxWs.Text = 'YouTube WS (против 144p)'
$boxWs.ForeColor = $C.txt
$boxWs.SetBounds(24, 208, 250, 24)

$boxIp = New-Object Windows.Forms.CheckBox
$boxIp.Text = 'IPSet (обход по IP)'
$boxIp.ForeColor = $C.txt
$boxIp.SetBounds(290, 208, 220, 24)

$boxGame = New-Object Windows.Forms.CheckBox
$boxGame.Text = 'Game Filter'
$boxGame.ForeColor = $C.txt
$boxGame.SetBounds(524, 208, 160, 24)

# ---------- быстрые действия ----------
$actions = @(
    @{ t = 'Автоподбор';        x = 24;  y = 248; f = 'autopick';   c = $C.panel2 },
    @{ t = 'Замер скорости';    x = 260; y = 248; f = 'speedtest';  c = $C.panel2 },
    @{ t = 'Исследование';      x = 496; y = 248; f = 'research';   c = $C.panel2 },
    @{ t = 'Инструменты';       x = 732; y = 248; f = 'tools';      c = $C.panel2 }
)
$actionButtons = @()
foreach ($a in $actions) {
    $b = New-Object Windows.Forms.Button
    $b.Text = $a.t
    $b.Tag = $a.f
    $b.FlatStyle = 'Flat'
    $b.FlatAppearance.BorderColor = $C.line
    $b.BackColor = $a.c
    $b.ForeColor = $C.txt
    $b.SetBounds($a.x, $a.y, 184, 40)
    $b.Cursor = 'Hand'
    $actionButtons += $b
}

$actions2 = @(
    @{ t = 'Служба и IPSet'; x = 24;  f = 'service.bat' },
    @{ t = 'Ярлыки с иконками'; x = 260; f = 'shortcuts' },
    @{ t = 'Инструкция'; x = 496; f = 'docs' },
    @{ t = 'Открыть папку'; x = 732; f = 'folder' }
)
foreach ($a in $actions2) {
    $b = New-Object Windows.Forms.Button
    $b.Text = $a.t
    $b.Tag = $a.f
    $b.FlatStyle = 'Flat'
    $b.FlatAppearance.BorderColor = $C.line
    $b.BackColor = $C.panel2
    $b.ForeColor = $C.txt
    $b.SetBounds($a.x, 296, 184, 40)
    $b.Cursor = 'Hand'
    $actionButtons += $b
}

# ---------- журнал ----------
$lblLog = New-Object Windows.Forms.Label
$lblLog.Text = 'Журнал'
$lblLog.ForeColor = $C.dim
$lblLog.SetBounds(24, 350, 200, 18)

# RichTextBox вместо TextBox: обычное поле не умеет раскрашивать строки,
# из-за чего ошибки терялись в общем потоке журнала.
$log = New-Object Windows.Forms.RichTextBox
$log.Multiline = $true
$log.ReadOnly = $true
$log.DetectUrls = $false
$log.ScrollBars = 'Vertical'
$log.BackColor = $C.panel
$log.ForeColor = $C.txt
$log.BorderStyle = 'FixedSingle'
$log.Font = New-Object Drawing.Font('Consolas', 9.5)
$log.SetBounds(24, 370, 892, 226)

$footer = New-Object Windows.Forms.Label
$footer.Text = 'Нужны права администратора: без них перехват пакетов невозможен. Антивирус: добавьте папку в исключения.'
$footer.ForeColor = $C.dim
$footer.AutoSize = $false
$footer.SetBounds(24, 610, 892, 20)

$form.Controls.AddRange(@($head, $btnPower, $lblStrat, $cmbStrat, $btnApply, $lblHint,
                         $boxWs, $boxIp, $boxGame, $lblLog, $log, $footer))
foreach ($b in $actionButtons) { $form.Controls.Add($b) }

# ---------- состояние ----------
$script:enginePid = 0

function Say([string]$text, [string]$kind = 'info') {
    $stamp = (Get-Date).ToString('HH:mm:ss')
    $mark = switch ($kind) { 'err' { '[X]' } 'warn' { '[!]' } 'ok' { '[+]' } default { '   ' } }
    $color = switch ($kind) { 'err' { $C.danger } 'warn' { $C.warn } 'ok' { $C.accent2 } default { $C.txt } }
    $log.SelectionStart = $log.TextLength
    $log.SelectionLength = 0
    $log.SelectionColor = $color
    $log.AppendText("[$stamp] $mark $text" + [Environment]::NewLine)
    $log.SelectionColor = $C.txt
    $log.SelectionStart = $log.TextLength
    $log.ScrollToCaret()
}

function Get-EngineState {
    $p = Get-Process -Name winws2, winws -ErrorAction SilentlyContinue
    if ($p) { $script:enginePid = ($p | Select-Object -First 1).Id; return $true }
    $script:enginePid = 0
    return $false
}

# Рабочий список IPSet - это файл с реальными подсетями. Заглушка
# 203.0.113.113/32 и пустой файл означают "фильтр по IP выключен".
# Порог в 4096 байт врал в обе стороны: короткий рабочий список считался
# выключенным, а большой файл из одних комментариев - включённым. Считаем
# реальные адреса и останавливаемся, как только их набралось достаточно.
function Test-IpsetReal([string]$path) {
    if (-not $path) { return $false }
    if (-not (Test-Path -LiteralPath $path)) { return $false }
    try {
        $seen = 0
        foreach ($line in [IO.File]::ReadLines($path)) {
            $t = $line.Trim()
            if (-not $t -or $t.StartsWith('#') -or $t.StartsWith(';')) { continue }
            if ($t -eq '203.0.113.113/32') { continue }   # заглушка "выключено"
            if ($t -match '^[0-9a-fA-F:.]+(/\d{1,3})?$') {
                $seen++
                if ($seen -ge 2) { return $true }
            }
        }
        return $false
    } catch { return $false }
}

# Файлы-флаги (youtube_ws.enabled, game_filter.enabled) - это "mode=значение"
# плюс необязательные строки настроек. Отсутствие файла означает режим по
# умолчанию, который задаёт вызывающая сторона.
function Get-FlagMode([string]$path, [string]$default) {
    if (-not (Test-Path -LiteralPath $path)) { return $default }
    try {
        foreach ($line in Get-Content -LiteralPath $path -ErrorAction Stop) {
            if ($line -match '^\s*mode\s*=\s*([A-Za-z0-9-]+)\s*$') { return $Matches[1].ToLower() }
            if ($line -match '^\s*(all|tcp|udp)\s*$') { return $Matches[1].ToLower() }
        }
    } catch {}
    return $default
}

function Get-StrategyList {
    $items = @()
    try {
        $files = Get-ChildItem -LiteralPath $root -Filter '*.bat' -File -ErrorAction SilentlyContinue |
                 Where-Object {
                     $_.Name -notlike 'service*' -and
                     $_.Name -notlike '!*' -and
                     $_.Name -like 'general*'
                 } | Sort-Object Name
        foreach ($f in $files) { $items += $f.Name }
    } catch {}
    return $items
}

function Start-Bat([string]$name) {
    $path = Join-Path $root $name
    if (-not (Test-Path -LiteralPath $path)) { Say "Не найден файл: $name" 'err'; return }
    try {
        # Start-Process по .bat идёт через ShellExecute — не ломается на пробелах и скобках в имени
        Start-Process -FilePath $path -WorkingDirectory $root -WindowStyle Minimized | Out-Null
        Say "Запуск: $name"
    } catch {
        Say "Ошибка запуска ${name}: $($_.Exception.Message)" 'err'
    }
}

function Stop-Engine {
    try {
        & taskkill /IM winws2.exe /F 2>$null | Out-Null
        & taskkill /IM winws.exe /F 2>$null | Out-Null
        $svc = Get-Service -Name 'zapret' -ErrorAction SilentlyContinue
        if ($svc -and $svc.Status -eq 'Running') { Stop-Service -Name 'zapret' -Force -ErrorAction SilentlyContinue }
        Say 'Обход выключен.'
    } catch { Say 'Не удалось остановить движок.' 'err' }
}

# Start-Sleep в обработчике кнопки блокирует поток интерфейса: окно 4 секунды
# висит "не отвечает", и это выглядит как зависшая программа. Ждём движок
# циклом с DoEvents - окно продолжает перерисовываться и успевает обновиться.
function Wait-Engine([int]$timeoutSec = 8) {
    $deadline = (Get-Date).AddSeconds($timeoutSec)
    while ((Get-Date) -lt $deadline) {
        [Windows.Forms.Application]::DoEvents()
        if (Get-EngineState) { return $true }
        Start-Sleep -Milliseconds 200
    }
    return [bool](Get-EngineState)
}

function Set-Ui {
    $on = Get-EngineState
    if ($on) {
        $pill.Text = 'ОБХОД ВКЛЮЧЁН'
        $pill.BackColor = [Drawing.Color]::FromArgb(22, 60, 40)
        $pill.ForeColor = $C.accent2
        $btnPower.Text = 'ВЫКЛЮЧИТЬ ОБХОД'
        $btnPower.BackColor = [Drawing.Color]::FromArgb(120, 32, 40)
    } else {
        $pill.Text = 'ОБХОД ВЫКЛЮЧЕН'
        $pill.BackColor = $C.panel2
        $pill.ForeColor = $C.dim
        $btnPower.Text = 'ВКЛЮЧИТЬ ОБХОД'
        $btnPower.BackColor = $C.accent
    }
    # Переключатели читаем из файлов. Важно смотреть на режим внутри файла,
    # а не на его наличие: service.bat пишет туда mode=disabled.
    $boxWs.Checked   = (Get-FlagMode (Join-Path $utils 'youtube_ws.enabled') 'ws-disorder') -ne 'disabled'
    $boxIp.Checked   = Test-IpsetReal (Join-Path $root 'lists\ipset-all.txt')
    $boxGame.Checked = (Get-FlagMode (Join-Path $utils 'game_filter.enabled') 'disabled') -ne 'disabled'
}

# ---------- обработчики ----------
# Пока ждём движок, окно живо (DoEvents), значит кнопку можно нажать снова -
# второй запуск поверх первого. Поэтому на время работы кнопка выключается.
$btnPower.Add_Click({
    $btnPower.Enabled = $false
    try {
        if (Get-EngineState) {
            Stop-Engine
        } else {
            $pick = $cmbStrat.SelectedItem
            if (-not $pick) { $pick = 'general (ULTRA MAX).bat' }
            Start-Bat $pick
            Say "Запуск $pick — жду движок..."
            if (Wait-Engine 8) { Say "Обход включён: $pick" 'ok' } else { Say 'Движок не поднялся — проверьте антивирус и права.' 'err' }
        }
    } catch {
        Say "Ошибка: $($_.Exception.Message)" 'err'
    } finally {
        $btnPower.Enabled = $true
        Set-Ui
    }
})

$btnApply.Add_Click({
    $pick = $cmbStrat.SelectedItem
    if (-not $pick) { return }
    $btnApply.Enabled = $false
    Stop-Engine
    Start-Sleep -Milliseconds 600
    Start-Bat $pick
    if (Wait-Engine 8) {
        Say "Применена стратегия: $pick" 'ok'
        try { Set-Content -LiteralPath (Join-Path $utils 'last_strategy.txt') -Value $pick -Encoding UTF8 } catch {}
    } else {
        Say "Стратегия $pick не поднялась." 'err'
    }
    $btnApply.Enabled = $true
    Set-Ui
})

# service.bat считает ОТСУТСТВИЕ файла признаком "включено по умолчанию"
# и сам создаёт его заново с mode=ws-disorder. Поэтому удаление файла
# не выключало YouTube WS: галочка возвращалась при следующем запуске.
# Выключение теперь записывается явно - mode=disabled.
$boxWs.Add_Click({
    $f = Join-Path $utils 'youtube_ws.enabled'
    try {
        if ($boxWs.Checked) {
            Set-Content -LiteralPath $f -Value 'mode=ws-disorder2' -Encoding ASCII
            Say 'YouTube WS включён (ws-disorder2). Перезапустите стратегию.' 'ok'
        } else {
            Set-Content -LiteralPath $f -Value 'mode=disabled' -Encoding ASCII
            Say 'YouTube WS выключен. Перезапустите стратегию.'
        }
    } catch { Say 'Не удалось изменить YouTube WS.' 'err' }
    Set-Ui
})

$boxIp.Add_Click({
    $live = Join-Path $root 'lists\ipset-all.txt'
    $bak  = Join-Path $root 'lists\ipset-all.txt.backup'
    try {
        if ($boxIp.Checked) {
            # Список уже обновлён вручную или через service.bat -> его и оставляем,
            # старую копию не подсовываем: она вернула бы устаревшие подсети.
            if (Test-IpsetReal $live) {
                if (Test-Path -LiteralPath $bak) { Remove-Item -LiteralPath $bak -Force -ErrorAction SilentlyContinue }
                Say 'IPSet уже загружен — список на месте.'
            } elseif (Test-IpsetReal $bak) {
                if (Test-Path -LiteralPath $live) { Remove-Item -LiteralPath $live -Force -ErrorAction SilentlyContinue }
                Move-Item -LiteralPath $bak -Destination $live -Force
                Say 'IPSet включён (список восстановлен). Перезапустите стратегию.'
            } else {
                $boxIp.Checked = $false
                Say 'Нет сохранённого списка IPSet — обновите: Служба → 9.' 'err'
            }
        } else {
            if (Test-IpsetReal $live) {
                if (Test-Path -LiteralPath $bak) { Remove-Item -LiteralPath $bak -Force -ErrorAction SilentlyContinue }
                Copy-Item -LiteralPath $live -Destination $bak -Force
                Set-Content -LiteralPath $live -Value '203.0.113.113/32' -Encoding ASCII
                Say 'IPSet выключен (фильтр по IP снят). Перезапустите стратегию.'
            } else {
                Say 'IPSet уже выключен.'
            }
        }
    } catch { Say 'Не удалось переключить IPSet.' 'err' }
    Set-Ui
})

# В game_filter.enabled кроме mode= лежат заданные пользователем диапазоны
# портов (tcp=, udp=). Раньше галочка переписывала файл целиком и диапазоны
# пропадали - теперь меняется только строка режима.
$boxGame.Add_Click({
    $f = Join-Path $utils 'game_filter.enabled'
    try {
        $keep = @()
        if (Test-Path -LiteralPath $f) {
            $keep = @(Get-Content -LiteralPath $f -ErrorAction SilentlyContinue |
                      Where-Object { $_ -match '^\s*(tcp|udp)\s*=\s*\S' })
        }
        if ($boxGame.Checked) {
            Set-Content -LiteralPath $f -Value (@('mode=all') + $keep) -Encoding ASCII
            Say 'Game Filter включён (TCP и UDP). Перезапустите стратегию.' 'ok'
        } elseif ($keep.Count) {
            Set-Content -LiteralPath $f -Value (@('mode=disabled') + $keep) -Encoding ASCII
            Say 'Game Filter выключен, диапазоны портов сохранены. Перезапустите стратегию.'
        } else {
            Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue
            Say 'Game Filter выключен. Перезапустите стратегию.'
        }
    } catch { Say 'Не удалось изменить Game Filter.' 'err' }
    Set-Ui
})

function Start-Ps([string]$script, [string[]]$extra = @()) {
    $argv = @('-NoProfile','-ExecutionPolicy','Bypass','-File',('"' + (Join-Path $utils $script) + '"')) + $extra
    Start-Process -FilePath 'powershell.exe' -ArgumentList $argv | Out-Null
}

foreach ($b in $actionButtons) {
    $b.Add_Click({
        $tag = $this.Tag
        switch ($tag) {
            'research'  { Start-Ps 'research.ps1'; Say 'Открыто исследование блокировок.' }
            'autopick'  { Start-Ps 'auto-pick.ps1' @('-Only','*ULTRA*','-Warmup','7'); Say 'Автоподбор запущен в отдельном окне (~4 минуты).' }
            'speedtest' { Start-Ps 'speedtest.ps1'; Say 'Замер скорости запущен в отдельном окне.' }
            'shortcuts' { Start-Ps 'shortcuts.ps1'; Say 'Ярлыки пересоздаются — список появится в папке shortcuts.' }
            'tools'     { Start-Process -FilePath (Join-Path $root 'START.bat') -WorkingDirectory $root | Out-Null; Say 'Открыто меню ZAPRET ULTRA — раздел «Инструменты».' }
            'docs'      { $p = Join-Path $root 'docs\ИНСТРУКЦИЯ.html'; if (Test-Path -LiteralPath $p) { Start-Process $p }; Say 'Открыта инструкция.' }
            'folder'    { Start-Process -FilePath $root; Say 'Открыта папка сборки.' }
            default     { Start-Bat $tag }
        }
    })
}

# ---------- таймер ----------
$timer = New-Object Windows.Forms.Timer
$timer.Interval = 3000
$timer.Add_Tick({ Set-Ui })
$timer.Start()

# ---------- старт ----------
$form.Add_Shown({
    Say (('ZAPRET ULTRA ' + $ver).Trim() + ' — панель управления.')
    if (-not (Test-Admin)) { Say 'Нет прав администратора: запуск обхода будет недоступен.' 'err' }
    foreach ($s in Get-StrategyList) { [void]$cmbStrat.Items.Add($s) }
    foreach ($pref in @('general (ULTRA MAX).bat', 'general (ULTRA).bat', 'general.bat')) {
        if ($cmbStrat.Items.Contains($pref)) { $cmbStrat.SelectedItem = $pref; break }
    }
    if ($cmbStrat.SelectedIndex -lt 0 -and $cmbStrat.Items.Count -gt 0) { $cmbStrat.SelectedIndex = 0 }
    Say ('Найдено стратегий: ' + $cmbStrat.Items.Count + '.')
    Set-Ui
})

[void]$form.ShowDialog()
