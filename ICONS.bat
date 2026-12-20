@echo off
chcp 65001 > nul
:: 65001 - UTF-8
:: (c) 2026 ZAPRET ULTRA contributors | MIT License - see LICENSE.txt
:: ============================================================
::  ZAPRET ULTRA :: ICONS
::  Создаёт папку shortcuts\ с красивыми ярлыками:
::  у каждой стратегии и утилиты - своя оригинальная иконка,
::  запуск от имени администратора, правильная рабочая папка.
:: ============================================================
cd /d "%~dp0"

if not exist "%~dp0icons\" (
    echo.
    echo   [!] Папка icons\ не найдена. Распакуйте архив целиком.
    echo.
    pause
    exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0utils\shortcuts.ps1" -OpenFolder
echo   Подсказка: значок на сами .bat (один на все) ставит BAT-ICONS.bat
timeout /t 3 >nul
