@echo off
chcp 65001 > nul
:: 65001 - UTF-8
:: (c) 2026 ZAPRET ULTRA contributors | MIT License - see LICENSE.txt | modified build of zapret-discord-youtube
:: ============================================================
::  ZAPRET ULTRA :: SPEEDTEST
::  Замер реальной скорости через текущую стратегию:
::  канал, страница YouTube, статика, ключевые узлы.
::  Запускайте ДО и ПОСЛЕ включения обхода - видно разницу.
:: ============================================================
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0utils\speedtest.ps1" %*
echo.
pause
