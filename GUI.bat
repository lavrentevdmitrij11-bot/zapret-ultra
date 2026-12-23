@echo off
chcp 65001 > nul
:: 65001 - UTF-8
:: (c) 2026 ZAPRET ULTRA contributors | MIT License - see LICENSE.txt | modified build of zapret-discord-youtube
:: ZAPRET ULTRA :: GUI - графическая панель управления
cd /d "%~dp0." 2>nul
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0utils\gui.ps1"
