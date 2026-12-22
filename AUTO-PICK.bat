@echo off
chcp 65001 > nul
:: 65001 - UTF-8
:: (c) 2026 ZAPRET ULTRA contributors | MIT License - see LICENSE.txt | modified build of zapret-discord-youtube
:: ============================================================
::  ZAPRET ULTRA :: AUTO-PICK
::  Автоматически подбирает лучшую стратегию под вашего провайдера:
::  проверяет доступность + замеряет РЕАЛЬНУЮ СКОРОСТЬ через каждую стратегию.
::  Запускать от имени администратора (или просто двойным щелчком -
::  UAC запросится сам).
:: ============================================================
setlocal EnableDelayedExpansion
cd /d "%~dp0"

set PS=powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0utils\auto-pick.ps1"

echo.
echo   ZAPRET ULTRA :: AUTO-PICK
echo   ----------------------------------------
echo   1. Быстрый подбор   (7 ULTRA-стратегий + замер скорости, ~4 мин)
echo   2. Полный подбор    (все 30 стратегий + скорость, ~15 мин)
echo   3. Точный подбор    (все, 2 раунда, ~25 мин)
echo   4. Только рейтинг   (ничего не запускать)
echo   5. Быстро без замера скорости (только доступность, ~6 мин)
echo   0. Выход
echo.
set "c="
set /p "c=Выбор (0-5, по умолчанию 1): "
if not defined c set "c=1"
:: ввод пропускаем только из цифр: защита от & | < > " и мусора
for /f "delims=0123456789" %%A in ("!c!") do set "c=1"

if "!c!"=="0" exit /b
if "!c!"=="1" (
    %PS% -Only "*ULTRA*" -Warmup 7
) else if "!c!"=="2" (
    %PS% -Warmup 8
) else if "!c!"=="3" (
    %PS% -Warmup 8 -Round 2
) else if "!c!"=="4" (
    %PS% -Warmup 7 -NoLaunch
) else if "!c!"=="5" (
    %PS% -Warmup 7 -NoSpeed
) else (
    echo Неверный выбор.
)

echo.
pause
