@echo off
chcp 65001 > nul
:: 65001 - UTF-8
:: (c) 2026 ZAPRET ULTRA contributors | MIT License - see LICENSE.txt | modified build of zapret-discord-youtube
:: ============================================================
::  ZAPRET ULTRA :: TOOLS v2.3.0
::  DNS-over-HTTPS, тюнинг TCP, автозапуск по Wi-Fi, сторожа,
::  бэкап настроек, авто-список доменов, замер скорости.
:: ============================================================
setlocal EnableDelayedExpansion
cd /d "%~dp0"
set PS=powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0utils\tools.ps1" -Action
set NET=powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0utils\net-autostart.ps1" -Action
set SPD=powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0utils\speedtest.ps1"
set CLEAN=powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0utils\cleanup.ps1"

:menu
cls
echo.
echo   ZAPRET ULTRA :: TOOLS
echo   ----------------------------------------
echo   :: DNS / DoH   (лечит блокировки на уровне DNS)
echo      1. Secure DNS: Cloudflare (1.1.1.1)
echo      2. Secure DNS: Google (8.8.8.8)
echo      3. Secure DNS: Quad9 (9.9.9.9)
echo      4. Вернуть DNS провайдера (отключить DoH)
echo      5. Сбросить DNS-кэш
echo.
echo   :: СЕТЬ / СКОРОСТЬ
echo      6. Тюнинг TCP под стриминг и обход DPI
echo      7. Сброс сетевых настроек к умолчанию
echo      8. Замер скорости (YouTube + канал + узлы)
echo.
echo   :: АВТОМАТИКА
echo      9. Сторожевой таймер (проверка каждые 5 мин)
echo      10. Убрать сторожевой таймер
echo      11. Автозапуск при подключении к Wi-Fi / сети
echo      12. Убрать автозапуск по сети
echo      13. Состояние всей системы
echo.
echo   :: ДАННЫЕ
echo      14. Бэкап настроек и списков
echo      15. Восстановить последний бэкап
echo      16. Показать авто-список заблокированных доменов
echo      17. Показать лог авто-определения
echo.
echo   :: ОБСЛУЖИВАНИЕ
echo      18. Очистить логи и бэкапы   (показывает, сколько освободит)
echo.
echo      0. Назад
echo.
set "c="
set /p "c=Выбор (0-17): "
if not defined c goto menu
:: ввод пропускаем только из цифр: защита от & | < > " и мусора
for /f "delims=0123456789" %%A in ("!c!") do goto menu

if "!c!"=="1"  (%PS% doh-cloudflare   & goto done)
if "!c!"=="2"  (%PS% doh-google       & goto done)
if "!c!"=="3"  (%PS% doh-quad9        & goto done)
if "!c!"=="4"  (%PS% doh-off          & goto done)
if "!c!"=="5"  (%PS% dns-flush        & goto done)
if "!c!"=="6"  (%PS% tcp-optimize     & goto done)
if "!c!"=="7"  (%PS% tcp-default      & goto done)
if "!c!"=="8"  (%SPD%                 & goto done)
if "!c!"=="9"  (%PS% watchdog-install & goto done)
if "!c!"=="10" (%PS% watchdog-remove  & goto done)
if "!c!"=="11" (%NET% install         & goto done)
if "!c!"=="12" (%NET% remove          & goto done)
if "!c!"=="13" (%PS% status           & %NET% status & goto done)
if "!c!"=="14" (%PS% backup           & goto done)
if "!c!"=="15" (%PS% restore          & goto done)
if "!c!"=="16" (%PS% auto-hosts       & goto done)
if "!c!"=="17" (%PS% auto-log         & goto done)
if "!c!"=="18" (%CLEAN%               & goto done)
if "!c!"=="0"  exit /b
goto menu

:done
echo.
pause
goto menu
