<#
    (c) 2026 ZAPRET ULTRA contributors | MIT License - see LICENSE.txt
    ZAPRET ULTRA :: TRAY
    Иконка в системном трее + глобальная горячая клавиша Ctrl+Alt+Z (вкл/выкл обход).

    Меню: статус, запустить, остановить, перезапустить, выбрать стратегию,
          автоподбор, инструменты, выход.
    Уведомления: сбои и остановки — всплывающие, обычные действия — тоже
    показываются, но их можно заглушить (см. VerboseTips ниже).

    Запуск: START.bat -> 6 (иконка в трее + Ctrl+Alt+Z)
    Автозапуск при входе в систему: START.bat -> 8 -> 10
#>

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$utils = $PSScriptRoot
$root  = Split-Path -Parent $utils

# ---------- один экземпляр ----------
# Вторая иконка - это второй хук клавиатуры и второй набор обработчиков.
# Держим ровно одну.
$script:trayMutex = $null
try {
    $script:trayMutex = New-Object System.Threading.Mutex($false, 'Local\ZapretUltraTray')
    if (-not $script:trayMutex.WaitOne(0)) { exit }
} catch { $script:trayMutex = $null }

# ---------- глобальная горячая клавиша ----------
$hkCode = @'
using System;
using System.Runtime.InteropServices;
using System.Windows.Forms;

public class ZapretHotKey : Form
{
    [DllImport("user32.dll")] static extern bool RegisterHotKey(IntPtr hWnd, int id, uint mods, uint vk);
    [DllImport("user32.dll")] static extern bool UnregisterHotKey(IntPtr hWnd, int id);

    public const int WM_HOTKEY = 0x0312;
    public event Action<int> Pressed;

    public ZapretHotKey()
    {
        ShowInTaskbar = false;
        WindowState = FormWindowState.Minimized;
        FormBorderStyle = FormBorderStyle.None;
        Opacity = 0;
        Size = new System.Drawing.Size(1, 1);
        Show();
    }
    // Ctrl+Alt+Z может быть уже занят другой программой. Раньше результат
    // RegisterHotKey не проверялся, и клавиша просто молча не работала.
    public bool HotKeyOk = false;

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        HotKeyOk = RegisterHotKey(Handle, 1, 0x0002 | 0x0001, 0x5A); // Ctrl+Alt+Z
    }
    protected override void WndProc(ref Message m)
    {
        if (m.Msg == WM_HOTKEY && Pressed != null) Pressed(m.WParam.ToInt32());
        base.WndProc(ref m);
    }
    public void Unhook() { try { UnregisterHotKey(Handle, 1); } catch {} }
}
'@
if (-not ('ZapretHotKey' -as [type])) { Add-Type -TypeDefinition $hkCode -ReferencedAssemblies System.Windows.Forms, System.Drawing }

# ---------- утилиты ----------
function Get-Winws { Get-Process -Name 'winws2','winws' -ErrorAction SilentlyContinue }
function Get-Svc { Get-Service -Name 'zapret' -ErrorAction SilentlyContinue }

<#
    Стратегия по умолчанию - та же, что у GUI и START.bat: ULTRA MAX, а если
    её нет в папке - ULTRA, затем general.bat. Раньше трей молча предлагал
    general (ULTRA).bat, и три точки входа запускали разные стратегии.
#>
function Get-CurrentStrategy {
    $f = Join-Path $utils 'last_strategy.txt'
    if (Test-Path $f) {
        $v = ''
        try { $v = ((Get-Content $f -Raw) -split "`r?`n")[0].Trim() } catch {}
        if ($v -and (Test-Path -LiteralPath (Join-Path $root $v))) { return $v }
    }
    foreach ($pref in @('general (ULTRA MAX).bat', 'general (ULTRA).bat', 'general.bat')) {
        if (Test-Path -LiteralPath (Join-Path $root $pref)) { return $pref }
    }
    return 'general (ULTRA).bat'
}

function Set-CurrentStrategy([string]$name) {
    Set-Content -LiteralPath (Join-Path $utils 'last_strategy.txt') -Value $name -Encoding UTF8
}

function Stop-Engine {
    Get-Winws | ForEach-Object { try { $_.Kill() } catch {} }
    $svc = Get-Svc
    if ($svc -and $svc.Status -eq 'Running') { Stop-Service -Name zapret -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Milliseconds 500
}

function Start-Strategy([string]$name) {
    Stop-Engine
    $f = Join-Path $root $name
    if (-not (Test-Path $f)) { Notify 'Не найдено' "Файл стратегии не найден: $name" 'Error'; return }
    Set-CurrentStrategy $name
    Start-Process -FilePath "$env:ComSpec" -ArgumentList '/c', "`"$f`"" -WorkingDirectory $root -WindowStyle Hidden
    Start-Sleep -Seconds 3
    if (Get-Winws) { Notify 'Обход включён' (Get-StrategyShort) 'Info' }
    else { Notify 'Не запустилось' 'Проверь права администратора и антивирус' 'Error' }
    Update-Tip
}

function Restart-Engine {
    $name = Get-CurrentStrategy
    Stop-Engine; Start-Sleep -Milliseconds 400
    Start-Strategy $name
}

# ---------- трей ----------
$notify = New-Object Windows.Forms.NotifyIcon
$notify.Icon = [Drawing.SystemIcons]::Shield
$notify.Text = 'ZAPRET ULTRA'
$notify.Visible = $true

function Notify([string]$title, [string]$text, [string]$kind) {
    $ico = switch ($kind) {
        'Error' { [Windows.Forms.ToolTipIcon]::Error }
        'Warning' { [Windows.Forms.ToolTipIcon]::Warning }
        default { [Windows.Forms.ToolTipIcon]::Info }
    }
    # критические показываем всегда, обычные — тихо
    if ($kind -ne 'Info' -or $script:VerboseTips) {
        $notify.ShowBalloonTip(4000, $title, $text, $ico)
    }
}
$script:VerboseTips = $true

# Всплывающее уведомление NotifyIcon.Text ограничено 63 символами. Windows
# не обрезает длинную строку, а выбрасывает исключение — и скрипт трея
# молча падает вместе с иконкой. Поэтому подпись собираем короткой,
# а перед записью ещё раз проверяем длину.
function Set-Tip([string]$text) {
    if ($null -eq $text) { $text = 'ZAPRET ULTRA' }
    if ($text.Length -gt 63) { $text = $text.Substring(0, 60) + '...' }
    $notify.Text = $text
}

function Get-StrategyShort {
    $n = Get-CurrentStrategy
    $n = $n -replace '\.bat$', ''
    $n = $n -replace '^general\s*\(?', ''
    $n = $n -replace '\)?\s*$', ''
    if ([string]::IsNullOrWhiteSpace($n)) { return 'default' }
    return $n.Trim()
}

function Update-Tip {
    try {
        $p = Get-Winws
        $s = Get-Svc
        $st = if ($p) { 'включён' } else { 'выключен' }
        $svc = if ($s) { ' · служба' } else { '' }
        Set-Tip "ZAPRET ULTRA: $st$svc`n$(Get-StrategyShort)"
        $menu.Items[0].Text = "Статус: $st"
    } catch { }
}

$menu = New-Object Windows.Forms.ContextMenuStrip
$menu.BackColor = [Drawing.Color]::FromArgb(26, 30, 38)
$menu.ForeColor = [Drawing.Color]::FromArgb(232, 236, 244)

$miStatus = New-Object Windows.Forms.ToolStripMenuItem 'Статус: —'
$miStatus.Enabled = $false

$miStart = New-Object Windows.Forms.ToolStripMenuItem '▶ Запустить обход'
$miStart.Add_Click({ Start-Strategy (Get-CurrentStrategy); Update-Tip })

$miStop = New-Object Windows.Forms.ToolStripMenuItem '■ Остановить'
$miStop.Add_Click({ Stop-Engine; Notify 'Обход остановлен' 'Трафик идёт без обработки' 'Warning'; Update-Tip })

$miRestart = New-Object Windows.Forms.ToolStripMenuItem '↻ Перезапустить'
$miRestart.Add_Click({ Restart-Engine; Update-Tip })

$miPick = New-Object Windows.Forms.ToolStripMenuItem 'Выбрать стратегию'
$strategies = Get-ChildItem -LiteralPath $root -Filter '*.bat' -File |
    Where-Object { $_.Name -like 'general*' -and
                   (Select-String -LiteralPath $_.FullName -Pattern '--wf-tcp-out' -Quiet) } | Sort-Object Name
foreach ($s in $strategies) {
    $item = New-Object Windows.Forms.ToolStripMenuItem $s.Name
    $item.Tag = $s.Name
    $item.Add_Click({
        param($sender, $e)
        Start-Strategy $sender.Tag
        Update-Tip
    })
    [void]$miPick.DropDownItems.Add($item)
}

# Отдельных AUTO-PICK.bat / TOOLS.bat с 2.3.0 нет: автоподбор — это скрипт,
# а инструменты живут в главном меню.
$miAuto = New-Object Windows.Forms.ToolStripMenuItem 'Автоподбор стратегии'
$miAuto.Add_Click({
    Start-Process -FilePath 'powershell.exe' -ArgumentList @(
        '-NoProfile','-ExecutionPolicy','Bypass','-File',
        ('"' + (Join-Path $utils 'auto-pick.ps1') + '"'), '-Only','*ULTRA*','-Warmup','7') | Out-Null
})

$miTools = New-Object Windows.Forms.ToolStripMenuItem 'Главное меню (START)'
$miTools.Add_Click({ Start-Process -FilePath (Join-Path $root 'START.bat') -WorkingDirectory $root })

$miGui = New-Object Windows.Forms.ToolStripMenuItem 'Панель (GUI)'
$miGui.Add_Click({ Start-Process -FilePath (Join-Path $root 'GUI.bat') })

$miExit = New-Object Windows.Forms.ToolStripMenuItem 'Выход'
# Обработчик выхода навешивается ниже, после создания цикла сообщений.

[void]$menu.Items.Add($miStatus)
[void]$menu.Items.Add((New-Object Windows.Forms.ToolStripSeparator))
[void]$menu.Items.Add($miStart)
[void]$menu.Items.Add($miStop)
[void]$menu.Items.Add($miRestart)
[void]$menu.Items.Add($miPick)
[void]$menu.Items.Add((New-Object Windows.Forms.ToolStripSeparator))
[void]$menu.Items.Add($miAuto)
[void]$menu.Items.Add($miTools)
[void]$menu.Items.Add($miGui)
[void]$menu.Items.Add((New-Object Windows.Forms.ToolStripSeparator))
[void]$menu.Items.Add($miExit)

$notify.ContextMenuStrip = $menu
$notify.Add_MouseDoubleClick({ Start-Process -FilePath (Join-Path $root 'GUI.bat') })

# ---------- горячая клавиша ----------
$hk = New-Object ZapretHotKey
if (-not $hk.HotKeyOk) {
    Notify 'Ctrl+Alt+Z недоступна' 'Сочетание занято другой программой. Меню трея работает как обычно.' 'Warning'
}
$hk.add_Pressed({
    param($id)
    if (Get-Winws) {
        Stop-Engine
        Notify 'Обход выключен' 'Ctrl+Alt+Z — включить обратно' 'Warning'
    } else {
        Start-Strategy (Get-CurrentStrategy)
    }
    Update-Tip
})

Update-Tip
$notify.ShowBalloonTip(3000, 'ZAPRET ULTRA', 'Работает в трее. Ctrl+Alt+Z — вкл/выкл обход. Двойной клик — панель.', [Windows.Forms.ToolTipIcon]::Info)

<#
    Раньше здесь крутился while + DoEvents + Start-Sleep: поток просыпался
    пять раз в секунду, грел процессор и всё равно обрабатывал сообщения с
    задержкой. Теперь обычный цикл сообщений Windows Forms, а обновление
    подписи делает таймер.
#>
$timer = New-Object Windows.Forms.Timer
$timer.Interval = 5000
$timer.Add_Tick({ Update-Tip })
$timer.Start()

$miExit.Add_Click({ [Windows.Forms.Application]::ExitThread() })

try {
    [Windows.Forms.Application]::Run()
} finally {
    $timer.Stop()
    $timer.Dispose()
    $hk.Unhook()
    $hk.Dispose()
    $notify.Visible = $false
    $notify.Dispose()
    try { if ($script:trayMutex) { $script:trayMutex.ReleaseMutex(); $script:trayMutex.Dispose() } } catch {}
}
