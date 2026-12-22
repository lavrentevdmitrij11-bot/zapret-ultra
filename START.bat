@echo off
chcp 65001 > nul
:: 65001 - UTF-8
:: (c) 2026 ZAPRET ULTRA contributors | MIT License - see LICENSE.txt
:: ============================================================
::  ZAPRET ULTRA :: ГЛАВНОЕ МЕНЮ
::  Всё управление — отсюда. Пункты 1-3 подходят любому
::  пользователю и любому провайдеру.
:: ============================================================
setlocal EnableDelayedExpansion

:: ---- права администратора ------------------------------------------------
:: WinDivert — это драйвер, без администратора обход не запустится в принципе.
:: Поднимаем права один раз здесь, чтобы дальше не было UAC на каждое действие.
if defined ZAPRET_ADMIN_OK goto have_admin
fltmc >nul 2>&1 && goto have_admin
net session >nul 2>&1 && goto have_admin
echo.
echo   Нужны права администратора — запрашиваю UAC.
echo   Без них драйвер WinDivert не сможет перехватывать пакеты.
set "ZAPRET_ADMIN_OK=1"
powershell -NoProfile -Command "Start-Process 'cmd.exe' -ArgumentList '/c \"\"%~f0\"\"' -Verb RunAs"
exit /b
:have_admin
set "ZAPRET_ADMIN_OK=1"

cd /d "%~dp0"
title ZAPRET ULTRA 2.3.0

:: ярлыки с иконками: в архиве они уже есть (относительные пути),
:: при первом запуске пересобираем с абсолютными — так иконки гарантированно видны
if not exist "%~dp0utils\shortcuts.done" (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0utils\shortcuts.ps1" -Quiet
    if not errorlevel 1 echo. > "%~dp0utils\shortcuts.done"
)

:: значок сборки на ВСЕ .bat (только текущий пользователь, без админа).
:: откат: BAT-ICONS.bat -> 2. Если путь к папке сменился — значок переставится сам.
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
echo   2.3.0  ·  обход DPI для YouTube и Discord  ·  MIT
echo   ----------------------------------------
echo.
echo   БЫСТРЫЙ СТАРТ
echo      1. Включить обход сейчас      (лучшая универсальная стратегия)
echo      2. Подобрать под провайдера     (автоподбор, 2-15 минут)
echo      3. Настроить всё за меня       (DNS + IPSet + автозапуск)
echo.
echo   РАСШИРЕННОЕ
echo      4. Выбрать стратегию           (30 вариантов)
echo      5. Поставить в службу          (автозапуск с Windows)
echo      6. Скорость и тесты            (замер + проверка узлов)
echo      7. Инструменты                 (DNS, TCP, сторож, бэкап)
echo      8. Панель управления           (графический интерфейс - мышью)
echo      9. Трей + горячая клавиша      (Ctrl+Alt+Z)
echo      10. Служба и диагностика        (service.bat)
echo      11. Инструкция                  (открыть руководство)
echo      12. Исследование блокировок     (что именно режет провайдер)
echo      13. Ярлыки с иконками          (обновить папку shortcuts - иконки уже в архиве)
echo.
echo      0. Выход
echo.
set "c="
set /p "c=   Ваш выбор (0-13, по умолчанию 1): "
if not defined c set "c=1"
:: ввод пропускаем только из цифр: защита от & | < > " и мусора
for /f "delims=0123456789" %%A in ("!c!") do set "c=1"

if "!c!"=="1"  goto run_best
if "!c!"=="2"  goto autopick
if "!c!"=="3"  goto firstrun
if "!c!"=="4"  goto pick_strategy
if "!c!"=="5"  goto service
if "!c!"=="6"  goto speedtest
if "!c!"=="7"  goto tools
if "!c!"=="8"  ( start "" "%~dp0GUI.bat" & goto menu )
if "!c!"=="9"  ( start "" "%~dp0TRAY.bat" & goto menu )
if "!c!"=="10" ( start "" "%~dp0service.bat" & goto menu )
if "!c!"=="11" ( start "" "%~dp0docs\ИНСТРУКЦИЯ.html" & goto menu )
if "!c!"=="12" goto research
if "!c!"=="13" goto icons
if "!c!"=="0"  exit /b
goto menu

:: ------------------------------------------------------------
:run_best
call :stop_engine
set "best=%~dp0general (ULTRA MAX).bat"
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
    echo   [OK] Обход включён. Проверь YouTube и Discord.
)
echo.
echo   Не помогло? Пункт 2 - автоподбор под вашего провайдера.
pause
goto menu

:autopick
start "" "%~dp0AUTO-PICK.bat"
goto menu

:firstrun
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0utils\firstrun.ps1"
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

:speedtest
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0utils\speedtest.ps1"
pause
goto menu

:tools
call "%~dp0TOOLS.bat"
goto menu

:research
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0utils\research.ps1"
goto menu

:icons
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0utils\shortcuts.ps1"
goto menu

:service
call "%~dp0service.bat"
chcp 65001 >nul
goto menu

:stop_engine
taskkill /IM winws2.exe /F >nul 2>&1
taskkill /IM winws.exe /F >nul 2>&1
sc query zapret >nul 2>&1 && (net stop zapret >nul 2>&1)
timeout /t 1 >nul
exit /b
