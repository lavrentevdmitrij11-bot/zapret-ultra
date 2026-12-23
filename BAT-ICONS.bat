@echo off
chcp 65001 > nul
:: 65001 - UTF-8
:: (c) 2026 ZAPRET ULTRA contributors | MIT License - see LICENSE.txt
:: ============================================================
::  ZAPRET ULTRA :: ICON FOR ALL .BAT FILES
::  Меняет значок класса "batfile" в профиле пользователя:
::  все .bat на этом ПК начинают рисоваться с иконкой сборки.
::  Права администратора не нужны (пишем в HKCU, не в HKLM).
::  Пункт 2 возвращает стандартный значок Windows.
:: ============================================================
setlocal EnableDelayedExpansion
cd /d "%~dp0"

set "KEY=HKCU\Software\Classes\batfile\DefaultIcon"
set "ICO=%~dp0icons\zapret.ico"

if not exist "%ICO%" (
    echo.
    echo   [!] Не найден icons\zapret.ico - распакуйте архив целиком.
    echo.
    pause
    exit /b 1
)

:menu
cls
echo.
echo   ZAPRET ULTRA :: ИКОНКИ ДЛЯ ВСЕХ .BAT
echo   ----------------------------------------
echo   Сейчас: 
call :state
echo.
echo      1. Поставить иконку сборки на все .bat
echo      2. Вернуть стандартный значок Windows
echo      3. Обновить кэш иконок (если значок не сменился)
echo      0. Выход
echo.
set "c="
set /p "c=   Выбор (0-3): "
if not defined c goto menu
for /f "delims=0123456789" %%A in ("!c!") do goto menu

if "!c!"=="1" goto apply
if "!c!"=="2" goto reset
if "!c!"=="3" goto refresh
if "!c!"=="0" exit /b
goto menu

:apply
if exist "%~dp0utils\baticons.off" del "%~dp0utils\baticons.off" >nul 2>&1
reg add "%KEY%" /ve /t REG_EXPAND_SZ /d "%ICO%" /f >nul 2>&1
if errorlevel 1 (
    echo   [!] Не удалось записать в реестр.
) else (
    echo   [OK] Значок применён: %ICO%
    echo        Все .bat на этом ПК теперь с иконкой сборки.
    echo        Значок у каждого .bat будет ОДИН и тот же -
    echo        свой собственный бывает только у ярлыка или .exe.
)
call :refresh_quiet
echo.
pause
goto menu

:reset
reg delete "%KEY%" /f >nul 2>&1
:: ставим отметку: больше не применять автоматически
if not exist "%~dp0utils" md "%~dp0utils" >nul 2>&1
echo. > "%~dp0utils\baticons.off"
echo   [OK] Возвращён стандартный значок Windows.
call :refresh_quiet
echo.
pause
goto menu

:refresh
echo   Обновляю кэш иконок (Проводник будет перезапущен)...
call :refresh_quiet
call :restart_explorer
echo   [OK] Готово. Если не помогло - выйдите и войдите в систему.
echo.
pause
goto menu

:refresh_quiet
:: мягкое обновление кэша - Проводник не трогаем
ie4uinit.exe -show >nul 2>&1
if errorlevel 1 ie4uinit.exe -ClearIconCache >nul 2>&1
exit /b

:restart_explorer
:: жёсткое обновление: перезапуск Проводника (иконки точно перечитываются).
:: Вызывается только из пункта 3 - окна Проводника при этом закроются.
taskkill /f /im explorer.exe >nul 2>&1
timeout /t 1 >nul
start "" explorer.exe
exit /b

:state
reg query "%KEY%" /ve >nul 2>&1
if errorlevel 1 (
    echo          стандартный значок Windows
) else (
    for /f "tokens=2,*" %%A in ('reg query "%KEY%" /ve 2^>nul ^| findstr /i "REG_"') do echo          иконка сборки: %%B
)
exit /b
