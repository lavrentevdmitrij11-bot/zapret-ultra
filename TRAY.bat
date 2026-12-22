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
:: Launch through the hidden VBS launcher: wscript returns immediately, so this
:: console closes at once instead of sitting open behind the tray icon.
wscript //B //Nologo "%~dp0utils\run-hidden.vbs" "powershell -NoProfile -ExecutionPolicy Bypass -File ""%~dp0utils\tray.ps1"""
