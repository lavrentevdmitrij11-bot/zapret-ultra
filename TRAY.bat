@echo off
chcp 65001 > nul
:: 65001 - UTF-8
:: (c) 2026 ZAPRET ULTRA contributors | MIT License - see LICENSE.txt
:: ============================================================
::  ZAPRET ULTRA :: TRAY
::  Иконка в трее + Ctrl+Alt+Z (вкл/выкл обход).
::  Двойной клик по иконке - графическая панель.
:: ============================================================
cd /d "%~dp0"
powershell -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0utils\tray.ps1"
