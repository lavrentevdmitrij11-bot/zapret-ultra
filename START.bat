@echo off
chcp 65001 > nul
:: 65001 - UTF-8
:: (c) 2026 ZAPRET ULTRA contributors | MIT License - see LICENSE.txt | modified build of zapret-discord-youtube
:: ============================================================
::  ZAPRET ULTRA :: ГЛАВНОЕ МЕНЮ
::  Один вход на всю сборку: включить, подобрать, настроить,
::  инструменты, скорость, исследование.
::  Отдельные TOOLS / AUTO-PICK / SPEEDTEST / TRAY / ICONS
::  больше не нужны - всё здесь, в пунктах 2 и 8-10.
:: ============================================================
setlocal EnableDelayedExpansion

:: ---- права администратора ------------------------------------------------
:: WinDivert - это драйвер, без администратора обход не запустится в принципе.
:: Поднимаем права один раз здесь, чтобы дальше не было UAC на каждое действие.
if defined ZAPRET_ADMIN_OK goto have_admin
fltmc >nul 2>&1 && goto have_admin
net session >nul 2>&1 && goto have_admin
echo.
echo   Нужны права администратора - запрашиваю UAC.
echo   Без них драйвер WinDivert не сможет перехватывать пакеты.
set "ZAPRET_ADMIN_OK=1"
powershell -NoProfile -Command "Start-Process 'cmd.exe' -ArgumentList '/c \"\"%~f0\"\"' -Verb RunAs"
exit /b
:have_admin
set "ZAPRET_ADMIN_OK=1"

cd /d "%~dp0." 2>nul
if /i not "%CD%\"=="%~dp0" goto :fix_dir
goto :dir_ready

:fix_dir
pushd "%~dp0." 2>nul
if /i "%CD%\"=="%~dp0" goto :dir_ready
echo.
echo   Не удалось открыть папку сборки:
echo   %~dp0
echo   Распакуйте архив в C:\zapret и запустите START.bat оттуда.
echo.
pause
exit /b 1

:dir_ready
title ZAPRET ULTRA 2.4.1

:: Отчёты прошлых версий писались внутрь сборки. Теперь они живут во временной папке,
:: а старые файлы убираем молча - иначе папка снова обрастёт мусором.
if exist "%~dp0utils\research-report.txt" del /f /q "%~dp0utils\research-report.txt" >nul 2>&1
if exist "%~dp0utils\test results" rd /s /q "%~dp0utils\test results" >nul 2>&1
if exist "%~dp0ipset_switched.flag" del /f /q "%~dp0ipset_switched.flag" >nul 2>&1

set "PS=powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0utils\tools.ps1" -Action"
set "NET=powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0utils\net-autostart.ps1" -Action"
set "SHORT=powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0utils\shortcuts.ps1""
set "SPEED=powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0utils\speedtest.ps1""
set "AUTO=powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0utils\auto-pick.ps1""

:: ---- уборка наследия прошлых версий --------------------------------------
:: До этой версии сборка писала логи и бэкапы. Теперь они не создаются, но у тех,
:: кто обновляется, старые файлы уже лежат - убираем один раз.
if not exist "%~dp0utils\clean.done" call :clean_legacy

:: ярлыки с иконками: в архиве они уже есть (абсолютные пути C:\zapret\...)
:: при первом запуске пересобираем под фактический путь - так иконки не отваливаются
if not exist "%~dp0utils\shortcuts.done" (
    echo.
    echo   Первый запуск: готовлю ярлыки и значки, это несколько секунд...
    %SHORT% -Quiet
    if not errorlevel 1 echo. > "%~dp0utils\shortcuts.done"
)

:: значок сборки на ВСЕ .bat (только текущий пользователь, без админа)
:: откат: меню -> 8 -> 16. Если путь к папке сменился - значок переприменится
if not exist "%~dp0utils\baticons.off" (
    set "CURICO="
    for /f "tokens=2,*" %%A in ('reg query "HKCU\Software\Classes\batfile\DefaultIcon" /ve 2^>nul ^| findstr /i "REG_"') do set "CURICO=%%B"
    if /i not "!CURICO!"=="%~dp0icons\zapret.ico" (
        reg add "HKCU\Software\Classes\batfile\DefaultIcon" /ve /t REG_EXPAND_SZ /d "%~dp0icons\zapret.ico" /f >nul 2>&1
        ie4uinit.exe -show >nul 2>&1
    )
)

:menu
cls
echo.
echo   ███████╗ █████╗ ██████╗ ██████╗ ███████╗████████╗
echo   ╚══███╔╝██╔══██╗██╔══██╗██╔══██╗██╔════╝╚══██╔══╝
echo     ███╔╝ ███████║██████╔╝██████╔╝█████╗     ██║
echo    ███╔╝  ██╔══██║██╔═══╝ ██╔══██╗██╔══╝     ██║
echo   ███████╗██║  ██║██║     ██║  ██║███████╗   ██║
echo   ╚══════╝╚═╝  ╚═╝╚═╝     ╚═╝  ╚═╝╚══════╝   ╚═╝   U L T R A
echo   2.4.1  ·  обход DPI для YouTube и Discord  ·  MIT
echo   ----------------------------------------
echo.
echo   БЫСТРО
echo      1. Включить обход             (лучшая универсальная стратегия)
echo      2. Подобрать под провайдера     (автоподбор, 4-15 минут)
echo      3. Настроить всё за меня        (DNS + IPSet + автозапуск)
echo.
echo   УПРАВЛЕНИЕ
echo      4. Выбрать стратегию            (30 вариантов)
echo      5. Панель мышью                 (графический интерфейс)
echo      6. Иконка в трее + Ctrl+Alt+Z
echo      7. Служба и диагностика         (service.bat)
echo.
echo   ЕЩЁ
echo      8. Инструменты                  (DNS, TCP, сторож, автозапуск, ярлыки)
echo      9. Замер скорости
echo     10. Исследование блокировок
echo     11. Инструкция
echo     12. Выключить обход            (остановить движок и службу)
echo.
echo      0. Выход
echo.
set "c="
set /p "c=   Ваш выбор (0-12, по умолчанию 1): "
if not defined c set "c=1"
:: ввод пропускаем только из цифр: защита от & | < > " и мусора
for /f "delims=0123456789" %%A in ("!c!") do set "c=1"

if "!c!"=="1"  goto run_best
if "!c!"=="2"  goto autopick_menu
if "!c!"=="3"  goto firstrun
if "!c!"=="4"  goto pick_strategy
if "!c!"=="5"  goto gui
if "!c!"=="6"  goto tray
if "!c!"=="7"  goto service
if "!c!"=="8"  goto tools_menu
if "!c!"=="9"  goto speedtest
if "!c!"=="10" goto research
if "!c!"=="11" goto docs
if "!c!"=="12" goto stop_all
if "!c!"=="0"  exit /b
goto menu

:: ------------------------------------------------------------
:run_best
call :stop_engine
:: Своя стратегия важнее "лучшей универсальной": если автоподбор или GUI уже
:: запомнили рабочую у вашего провайдера - стартуем её.
set "best="
set "lastFile=%~dp0utils\last_strategy.txt"
if exist "!lastFile!" for /f "usebackq delims=" %%S in ("!lastFile!") do if not defined best set "best=%~dp0%%S"
if defined best if not exist "!best!" set "best="
if not defined best set "best=%~dp0general (ULTRA MAX).bat"
if not exist "!best!" set "best=%~dp0general (ULTRA).bat"
if not exist "!best!" set "best=%~dp0general.bat"
echo.
echo   Запускаю !best! ...
start "zapret ULTRA" /min "!best!"
timeout /t 4 >nul
tasklist /FI "IMAGENAME eq winws2.exe" 2>nul | findstr /I "winws2.exe" >nul
if errorlevel 1 (
    echo   [!] Движок не запустился. Проверь: антивирус, права администратора.
) else (
    echo   [OK] Движок запущен. Проверяю доступ к YouTube, Discord и Telegram...
    %PS% net-check
)
echo.
echo   Не помогло? Пункт 2 - автоподбор под вашего провайдера.
pause
goto menu

:: ------------------------------------------------------------
:autopick_menu
cls
echo.
echo   ПОДБОР СТРАТЕГИИ
echo   ----------------------------------------
echo      1. Быстрый      (только ULTRA + скорость, ~4 мин)
echo      2. Полный       (все 30 + скорость, ~15 мин)
echo      3. Точный       (все, два раунда, ~25 мин)
echo      4. Только рейтинг  (ничего не запускать)
echo      5. Без замера скорости (только доступность, ~6 мин)
echo      0. Назад
echo.
set "a="
set /p "a=   Выбор (0-5, по умолчанию 1): "
if not defined a set "a=1"
for /f "delims=0123456789" %%A in ("!a!") do set "a=1"

if "!a!"=="0" goto menu
if "!a!"=="1" ( %AUTO% -Only "*ULTRA*" -Warmup 7 & goto after_action )
if "!a!"=="2" ( %AUTO% -Warmup 8 & goto after_action )
if "!a!"=="3" ( %AUTO% -Warmup 8 -Round 2 & goto after_action )
if "!a!"=="4" ( %AUTO% -Warmup 7 -NoLaunch & goto after_action )
if "!a!"=="5" ( %AUTO% -Warmup 7 -NoSpeed & goto after_action )
goto autopick_menu

:firstrun
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0utils\firstrun.ps1"
pause
goto menu

:pick_strategy
call :stop_engine
cls
echo.
echo   Выбор стратегии. Рекомендации:
echo     universal      - general (ULTRA).bat
echo     для Discord    - general (ULTRA MAX).bat
echo     слабый ПК/игры - general (ULTRA FAST).bat
echo     видео 144p     - general (ULTRA NOQUIC).bat
echo     Ростелеком     - general (ULTRA ROSTELECOM).bat
echo.
set "n=0"
for /f "delims=" %%F in ('powershell -NoProfile -Command "Get-ChildItem -LiteralPath '.' -Filter '*.bat' ^| Where-Object { $_.Name -like 'general*' } ^| Sort-Object Name ^| ForEach-Object { $_.Name }"') do (
    set /a n+=1
    echo   !n!. %%F
    set "file!n!=%%F"
)
echo.
echo   0. Назад
echo.
set "pick="
set /p "pick=   Номер стратегии (0-!n!): "
if not defined pick goto menu
for /f "delims=0123456789" %%A in ("!pick!") do goto menu
if "!pick!"=="0" goto menu
set "chosen=!file%pick%!"
if not defined chosen goto menu
echo.
echo   Запускаю !chosen!
start "zapret: !chosen!" /min "%~dp0!chosen!"
timeout /t 4 >nul
tasklist /FI "IMAGENAME eq winws2.exe" 2>nul | findstr /I "winws2.exe" >nul
if errorlevel 1 (echo   [!] Не запустилось. Смени стратегию или запусти пункт 2.) else (echo   [OK] Работает.)
pause
goto menu

:: ------------------------------------------------------------
:gui
start "" "%~dp0GUI.bat"
goto menu

:tray
wscript //B //Nologo "%~dp0utils\run-hidden.vbs" "powershell -NoProfile -ExecutionPolicy Bypass -File ""%~dp0utils\tray.ps1"""
echo.
timeout /t 3 >nul
:: иконка могла не подняться (политика PowerShell, антивирус): проверяем процесс,
:: иначе [OK] печатался даже когда в трее ничего не появилось
powershell -NoProfile -Command "if (Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -like '*tray.ps1*' }) { exit 0 } else { exit 1 }" >nul 2>&1
if errorlevel 1 (
    echo   [!] Иконка не появилась. Что делать:
    echo       1. Запустите пункт 6 ещё раз - второй экземпляр просто закрывается.
    echo       2. Проверьте политику PowerShell: powershell -Command "Get-ExecutionPolicy"
    echo       3. Добавьте папку сборки в исключения антивируса.
    pause
    goto menu
)
echo   [OK] Иконка в трее запущена.
echo        Двойной клик - панель, Ctrl+Alt+Z - включить/выключить.
pause
goto menu

:service
call "%~dp0service.bat"
chcp 65001 >nul
goto menu

:speedtest
%SPEED%
pause
goto menu

:research
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0utils\research.ps1"
goto menu

:docs
start "" "%~dp0docs\ИНСТРУКЦИЯ.html"
goto menu

:: ------------------------------------------------------------
:tools_menu
cls
echo.
echo   ИНСТРУМЕНТЫ
echo   ----------------------------------------
echo   :: DNS (лечит блокировки на уровне DNS)
echo      1. Secure DNS: Cloudflare (1.1.1.1)
echo      2. Secure DNS: Google (8.8.8.8)
echo      3. Secure DNS: Quad9 (9.9.9.9)
echo      4. Вернуть DNS провайдера
echo      5. Сбросить DNS-кэш
echo.
echo   :: СЕТЬ
echo      6. Тюнинг TCP под стриминг и обход DPI
echo      7. Сброс сетевых настроек к умолчанию
echo.
echo   :: АВТОМАТИКА
echo      8. Сторожевой таймер (проверка каждые 5 мин)
echo      9. Убрать сторожевой таймер
echo     10. Автозапуск при подключении к Wi-Fi / сети
echo     11. Убрать автозапуск по сети
echo     12. Состояние всей системы
echo.
echo   :: ПРОЧЕЕ
echo     13. Показать авто-список заблокированных доменов
echo     14. Пересоздать ярлыки с иконками
echo     15. Значок сборки на все .bat
echo     16. Вернуть стандартный значок .bat
echo     17. Проверить доступ: YouTube, Discord, Telegram
echo.
echo      0. Назад
echo.
set "t="
set /p "t=   Выбор (0-17): "
if not defined t goto menu
for /f "delims=0123456789" %%A in ("!t!") do goto menu

if "!t!"=="0"  goto menu
if "!t!"=="1"  ( %PS% doh-cloudflare   & goto after_action )
if "!t!"=="2"  ( %PS% doh-google       & goto after_action )
if "!t!"=="3"  ( %PS% doh-quad9        & goto after_action )
if "!t!"=="4"  ( %PS% doh-off          & goto after_action )
if "!t!"=="5"  ( %PS% dns-flush        & goto after_action )
if "!t!"=="6"  ( %PS% tcp-optimize     & goto after_action )
if "!t!"=="7"  ( %PS% tcp-default      & goto after_action )
if "!t!"=="8"  ( %PS% watchdog-install & goto after_action )
if "!t!"=="9"  ( %PS% watchdog-remove  & goto after_action )
if "!t!"=="10" ( %NET% install         & goto after_action )
if "!t!"=="11" ( %NET% remove          & goto after_action )
if "!t!"=="12" ( %PS% status & %NET% status & goto after_action )
if "!t!"=="13" ( %PS% auto-hosts       & goto after_action )
if "!t!"=="14" ( %SHORT% -OpenFolder   & goto after_action )
if "!t!"=="15" goto baticons_on
if "!t!"=="16" goto baticons_off
if "!t!"=="17" ( %PS% net-check       & goto after_action )
goto tools_menu

:baticons_on
if exist "%~dp0icons\zapret.ico" (
    if exist "%~dp0utils\baticons.off" del "%~dp0utils\baticons.off" >nul 2>&1
    reg add "HKCU\Software\Classes\batfile\DefaultIcon" /ve /t REG_EXPAND_SZ /d "%~dp0icons\zapret.ico" /f >nul 2>&1
    ie4uinit.exe -show >nul 2>&1
    echo.
    echo   [OK] Значок сборки стоит на всех .bat этого пользователя.
    echo        Свой значок у каждого .bat не бывает - только у ярлыков.
) else (
    echo.
    echo   [!] Нет icons\zapret.ico - распакуйте архив целиком.
)
goto after_action

:baticons_off
reg delete "HKCU\Software\Classes\batfile\DefaultIcon" /f >nul 2>&1
if not exist "%~dp0utils" md "%~dp0utils" >nul 2>&1
echo. > "%~dp0utils\baticons.off"
ie4uinit.exe -show >nul 2>&1
echo.
echo   [OK] Возвращён стандартный значок Windows.
goto after_action

:after_action
echo.
pause
goto menu

:: ------------------------------------------------------------
:stop_all
set "had_svc="
sc query zapret >nul 2>&1 && set "had_svc=1"
call :stop_engine
echo.
if defined had_svc (
    echo   [OK] Движок остановлен, служба zapret остановлена.
) else (
    echo   [OK] Движок остановлен. Служба zapret не установлена - останавливать нечего.
)
echo        Панель и иконку в трее закройте сами: крестик или "Выход" в меню иконки.
pause
goto menu

:: ------------------------------------------------------------
:clean_legacy
if exist "%~dp0backup" rd /s /q "%~dp0backup" >nul 2>&1
del /f /q "%~dp0utils\*.log" >nul 2>&1
del /f /q "%~dp0utils\auto-pick-result.txt" >nul 2>&1
del /f /q "%~dp0lists\list-auto.log" >nul 2>&1
echo. > "%~dp0utils\clean.done"
exit /b

:stop_engine
taskkill /IM winws2.exe /F >nul 2>&1
taskkill /IM winws.exe /F >nul 2>&1
sc query zapret >nul 2>&1 && (net stop zapret >nul 2>&1)
timeout /t 1 >nul
exit /b
