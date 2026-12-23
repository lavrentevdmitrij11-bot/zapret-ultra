@echo off
chcp 65001 > nul
:: 65001 - UTF-8
:: (c) 2026 ZAPRET ULTRA contributors | MIT License - see LICENSE.txt | modified build of zapret-discord-youtube
:: ZAPRET ULTRA :: GUI - графическая панель управления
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
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0utils\gui.ps1"
