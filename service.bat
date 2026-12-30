@echo off
:: (c) 2026 ZAPRET ULTRA contributors. MIT License - see LICENSE.txt. Modified build of zapret-discord-youtube.
:: Version of this build (ZAPRET ULTRA). Single source of truth: CI checks all
:: consumers (START.bat, GUI, ULTRA strategies, docs, README) against it.
set "LOCAL_VERSION=2.4.1"
:: Version of the Flowseal package this build is based on (its release tag).
set "BASE_VERSION=2.0.0"
:: Version of the zapret2 engine in bin\winws2.exe (bol-van releases, vX.Y.Z).
set "CORE_VERSION=1.0.9"

:: External commands
if "%~1"=="status_zapret" (
    call :test_service zapret soft
    call :tcp_enable
    exit /b
)

if "%~1"=="check_updates" (
    if defined NO_UPDATE_CHECK exit /b

    :: Detached on purpose: a slow or dead network must not delay the bypass start.
    :: Path is explicit - "start /b service ..." relied on PATHEXT lookup.
    :: Soft mode itself no longer clears the window or switches the code page.
    if exist "%~dp0utils\check_updates.enabled" (
        start "" /b "%~dp0service.bat" check_updates soft
    )

    exit /b
)

if "%~1"=="load_game_filter" (
    call :game_switch_status
    exit /b
)

if "%~1"=="load_youtube_ws" (
    call :youtube_ws_status
    exit /b
)

if "%~1"=="load_user_lists" (
    call :load_user_lists
    exit /b
)

if "%~1"=="preflight" (
    call :preflight
    exit /b %errorlevel%
)

if "%1"=="admin" (
    call :check_command chcp
    call :check_command find
    call :check_command findstr
    call :check_command netsh
    
    call :load_user_lists

    echo Started with admin rights
) else (
    call :check_extracted
    call :check_command powershell

    echo Requesting admin rights...
    powershell -NoProfile -Command "Start-Process 'cmd.exe' -ArgumentList '/c \"\"%~f0\" admin\"' -Verb RunAs"
    exit
)


:: MENU ================================
setlocal EnableDelayedExpansion
title ZAPRET SERVICE MANAGER v!LOCAL_VERSION!
:menu

cls

call :ipset_switch_status
call :game_switch_status
call :youtube_ws_status
call :check_updates_switch_status
call :get_strategy_name

set "menu_choice=null"

echo.
echo   ZAPRET SERVICE MANAGER v!LOCAL_VERSION!
echo.  !CurrentStrategy!
echo   ----------------------------------------
echo.
echo   :: SERVICE
sc query "zapret" >nul 2>&1
if errorlevel 1 (
    echo      1. Install Service
) else (
    echo      1. Reinstall Service
)
echo      2. Remove Services
echo      3. Check Status
echo.
echo   :: SETTINGS
echo      4. Game Filter            [!GameFilterStatus!]
echo      5. IPSet Filter           [!IPsetStatus!]
echo      6. Auto-Update Check      [!CheckUpdatesStatus!]
echo      7. YouTube WS             [!YoutubeWSMode!]
echo      8. Replace Active Fakes
echo.
echo   :: UPDATES
echo      9. Update IPSet List
echo      10. Update Hosts File
echo      11. Check for Updates
echo.
echo   :: TOOLS
echo      12. Run Diagnostics
echo      13. Run Tests
echo.
echo   ----------------------------------------
echo      0. Exit
echo.

set /p "menu_choice=   Select option (0-13): "
:: Ввод проверяем до перехода: пустая строка, пробелы и мусор вроде "1 плюс 2"
:: раньше уводили в случайную ветку, а "13x" молча ничего не делал.
:: Теперь всё, кроме цифр, просто возвращает в меню.
for /f "delims=0123456789" %%A in ("!menu_choice!") do set "menu_choice="
if not defined menu_choice goto menu


if "%menu_choice%"=="1" goto service_install
if "%menu_choice%"=="2" goto service_remove
if "%menu_choice%"=="3" goto service_status
if "%menu_choice%"=="4" goto game_switch
if "%menu_choice%"=="5" goto ipset_switch
if "%menu_choice%"=="6" goto check_updates_switch
if "%menu_choice%"=="7" goto youtube_ws_switch
if "%menu_choice%"=="8" goto replace_active_fakes
if "%menu_choice%"=="9" goto ipset_update
if "%menu_choice%"=="10" goto hosts_update
if "%menu_choice%"=="11" goto service_check_updates
if "%menu_choice%"=="12" goto service_diagnostics
if "%menu_choice%"=="13" goto run_tests
if "%menu_choice%"=="0" exit /b
goto menu


:: LOAD USER LISTS =====================
:load_user_lists
set "LISTS_PATH=%~dp0lists\"

if not exist "%LISTS_PATH%ipset-exclude-user.txt" (
    echo 203.0.113.113/32>"%LISTS_PATH%ipset-exclude-user.txt"
)
if not exist "%LISTS_PATH%list-general-user.txt" (
    echo # Never leave this file empty>"%LISTS_PATH%list-general-user.txt"
    echo domain.example.abc>>"%LISTS_PATH%list-general-user.txt"
)
if not exist "%LISTS_PATH%list-exclude-user.txt" (
    echo domain.example.abc>"%LISTS_PATH%list-exclude-user.txt"
)

exit /b


:: TCP ENABLE ==========================
:tcp_enable
chcp 437 > nul
netsh interface tcp show global | findstr /i "timestamps" | findstr /i "enabled" > nul || netsh interface tcp set global timestamps=enabled > nul 2>&1
exit /b


:: STATUS ==============================
:service_status
cls
chcp 437 > nul

sc query "zapret" >nul 2>&1
if !errorlevel!==0 (
    for /f "tokens=2*" %%A in ('reg query "HKLM\System\CurrentControlSet\Services\zapret" /v zapret-discord-youtube 2^>nul') do echo Service strategy installed from "%%B"
)

call :test_service zapret
call :test_service WinDivert

set "BIN_PATH=%~dp0bin\"
if not exist "%BIN_PATH%\*.sys" (
    call :PrintRed "WinDivert64.sys file NOT found."
)
echo:

tasklist /FI "IMAGENAME eq winws2.exe" | find /I "winws2.exe" > nul
if !errorlevel!==0 (
    call :PrintGreen "Bypass (winws2.exe) is RUNNING."
) else (
    call :PrintRed "Bypass (winws2.exe) is NOT running."
)

pause
goto menu

:test_service
set "ServiceName=%~1"
set "ServiceStatus="

for /f "tokens=3 delims=: " %%A in ('sc query "%ServiceName%" ^| findstr /i "STATE"') do set "ServiceStatus=%%A"
set "ServiceStatus=%ServiceStatus: =%"

if "%ServiceStatus%"=="RUNNING" (
    if "%~2"=="soft" (
        echo "%ServiceName%" is ALREADY RUNNING as service, use "service.bat" and choose "Remove Services" first if you want to run standalone bat.
        pause
        exit /b
    ) else (
        echo "%ServiceName%" service is RUNNING.
    )
) else if "%ServiceStatus%"=="STOP_PENDING" (
    call :PrintYellow "!ServiceName! is STOP_PENDING, that may be caused by a conflict with another bypass. Run Diagnostics to try to fix conflicts"
) else if not "%~2"=="soft" (
    echo "%ServiceName%" service is NOT running.
)

exit /b


:: REMOVE ==============================
:service_remove
cls
chcp 65001 > nul

set SRVCNAME=zapret
sc query "!SRVCNAME!" >nul 2>&1
if !errorlevel!==0 (
    net stop %SRVCNAME%
    sc delete %SRVCNAME%
) else (
    echo Service "%SRVCNAME%" is not installed.
)

tasklist | findstr /I /L /C:"winws.exe" /C:"winws2.exe" > nul
if !errorlevel!==0 (
    taskkill /IM winws.exe /IM winws2.exe /F > nul 2>&1
)

sc query "WinDivert" >nul 2>&1
if !errorlevel!==0 (
    net stop "WinDivert"

    sc query "WinDivert" >nul 2>&1
    if !errorlevel!==0 (
        sc delete "WinDivert"
    )
)
net stop "WinDivert14" >nul 2>&1
sc delete "WinDivert14" >nul 2>&1

pause
goto menu


:: INSTALL =============================
:service_install
cls

:: Path first, codepage second. chcp 437 before touching "%~dp0" broke any
:: path with non-ASCII characters ("The system cannot find the drive specified").
cd /d "%~dp0"
chcp 437 > nul
set "BIN_PATH=%~dp0bin\"
set "LISTS_PATH=%~dp0lists\"

:: Searching for .bat files in current folder, except files that start with "service"
echo Pick one of the options:
set "count=0"
for /f "delims=" %%F in ('powershell -NoProfile -Command "Get-ChildItem -LiteralPath '.' -Filter '*.bat' | Where-Object { $_.Name -notlike 'service*' -and $_.Name -notlike '!*' -and (Select-String -LiteralPath $_.FullName -Pattern '--wf-tcp-out' -Quiet) } | Sort-Object { [Regex]::Replace($_.Name, '(\d+)', { $args[0].Value.PadLeft(8, '0') }) } | ForEach-Object { $_.Name }"') do (
    set /a count+=1
    echo   !count!. %%F
    set "file!count!=%%F"
)

echo   0. Back

echo.

:: Choosing file
set "choice="
set /p "choice=Select option (0-!count!, default: 0): "
if "!choice!"=="" (
    set "choice=0"
)

if "!choice!"=="0" (
    goto menu
)

set "selectedFile=!file%choice%!"
if not defined selectedFile (
    echo Invalid option. Returning to the main menu.
    pause
    goto menu
)

:: Parsing args
call :youtube_ws_status
set "args=--chdir"
set "capture=0"
set QUOTE="

for /f "usebackq tokens=*" %%a in ("!selectedFile!") do (
    set "line=%%a"
    if !capture!==0 if /i "!line:~0,6!"=="start " (
        set "tail=!line:*winws2.exe"=!"
        if not "!tail!"=="!line!" (
            set "line=!tail!"
            set "capture=1"
        )
    )

    if !capture!==1 (
        if "!line:~-1!"=="^" (
            set "line=!line:~0,-1!"
        ) else (
            set "capture=2"
        )
        if "!line:~0,1!"==" " set "line=!line:~1!"
        if "!line:~-1!"==" " set "line=!line:~0,-1!"

        set "line=!line:%%BIN%%=.\!"
        :: Значения, которые уже содержат абсолютную папку сборки (WS-опции),
        :: для службы переводим в относительные: служба стартует из bin\, а
        :: кириллица в аргументах sc create не нужна никому.
        set "line=!line:%~dp0=..\!"
        set "line=!line:%%LISTS%%=..\lists\!"
        set "line=!line:%%LUA%%=..\lua\!"
        set "line=!line:%%GameFilter%%=%GameFilter%!"
        set "line=!line:%%GameFilterTCP%%=%GameFilterTCP%!"
        set "line=!line:%%GameFilterUDP%%=%GameFilterUDP%!"
        set "line=!line:%%YoutubeWSOptions%%=%YoutubeWSOptions%!"
        set "line=!line:%%YoutubeWSLua%%=%YoutubeWSLua%!"
        set "line=!line:%%YoutubeWSProfile%%=%YoutubeWSProfile%!"
        set "args=!args! !line!"
    )
)

if not !capture!==2 (
    echo Could not read the winws2 command from "!selectedFile!".
    pause
    goto menu
)
set "ARGS=!args:%QUOTE%=\%QUOTE%!"

:: Creating service with parsed args
call :tcp_enable

echo Final args: !ARGS!
set SRVCNAME=zapret

net stop %SRVCNAME% >nul 2>&1
sc delete %SRVCNAME% >nul 2>&1
sc create %SRVCNAME% binPath= "\"!BIN_PATH!winws2.exe\" !ARGS!" DisplayName= "zapret" start= auto
if errorlevel 1 (
    echo.
    echo   [X] Service was not created. Run service.bat as Administrator.
    pause
    goto menu
)
sc description %SRVCNAME% "Zapret DPI bypass software"
sc start %SRVCNAME%
if errorlevel 1 (
    echo.
    echo   [!] Service created but did not start. Check Windows Event Log,
    echo       antivirus exclusions and that no other winws2 is running.
)
for %%F in ("!file%choice%!") do (
    set "filename=%%~nF"
    rem Panel, tray and watchdog read the strategy from utils\last_strategy.txt.
    rem Service install never touched it: bypass worked, panel said "unknown".
    > "%~dp0utils\last_strategy.txt" echo %%~nxF
)
reg add "HKLM\System\CurrentControlSet\Services\zapret" /v zapret-discord-youtube /t REG_SZ /d "!filename!" /f

pause
goto menu


:: CHECK UPDATES =======================
:service_check_updates
:: Called two ways: from menu (interactive) and from strategies (soft).
:: In soft mode nothing may block or clear the caller's window.
if /i not "%~1"=="soft" (
    chcp 437 > nul
    cls
)

:: Updates come from the fork repository, never from the upstream project.
:: The ipset and hosts data files below are a separate matter: those are
:: maintained upstream by Flowseal and are pulled from there on purpose.
set "GITHUB_RELEASE_API=https://api.github.com/repos/lavrentevdmitrij11-bot/zapret-ultra/releases/latest"
set "GITHUB_RELEASE_URL=https://github.com/lavrentevdmitrij11-bot/zapret-ultra/releases/latest"
set "LATEST_VERSION="

:: A strategy start must not wait 8 seconds for GitHub when the network is
:: down: in soft mode the answer from the last 24 hours is good enough.
:: "forfiles /D -1" matches files older than a day - no date parsing needed.
set "ucFile=%~dp0utils\update-check.txt"
set "ucFresh="
if /i "%~1"=="soft" if exist "%ucFile%" (
    forfiles /P "%~dp0utils" /M "update-check.txt" /D -1 >nul 2>&1
    if errorlevel 1 (
        set "ucFresh=1"
        for /f "usebackq delims=" %%V in ("%ucFile%") do if not defined LATEST_VERSION set "LATEST_VERSION=%%V"
    )
)

if not defined LATEST_VERSION for /f "delims=" %%A in ('powershell -NoProfile -Command "try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072 -bor 12288 } catch { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072 }; try { (Invoke-RestMethod -Uri \"%GITHUB_RELEASE_API%\" -TimeoutSec 8).tag_name.Substring(1) } catch { exit 1 }" 2^>nul') do set "LATEST_VERSION=%%A"

:: Error handling - a dead network must never stop the bypass from starting.
if not defined LATEST_VERSION (
    echo Warning: failed to check for updates. This does not affect zapret itself.
    if /i "%~1"=="soft" exit /b
    pause
    goto menu
)

:: Remember the answer for a day: the next strategy start reuses it instead
:: of calling api.github.com again (60 requests per hour per IP).
if defined LATEST_VERSION if not defined ucFresh >"%ucFile%" echo %LATEST_VERSION%

:: Version comparison
if /i "%LATEST_VERSION%"=="%LOCAL_VERSION%" (
    call :PrintGreen "You have the latest build: %LOCAL_VERSION%"
    if /i "%~1"=="soft" exit /b
    pause
    goto menu
)

call :PrintYellow "New build available: %LATEST_VERSION% (you have %LOCAL_VERSION%)"
echo   Download: %GITHUB_RELEASE_URL%
echo   Unpack the archive over this folder - strategies, lists and settings are kept.
echo.
echo [!] Do NOT replace this folder with the upstream zapret-discord-youtube release:
echo     it has no ULTRA strategies, no icons, no tools, no docs.
echo     This build is a fork; updates come only from the URL above.
echo.

if /i "%~1"=="soft" exit /b
pause
goto menu


:: DIAGNOSTICS =========================
:service_diagnostics
chcp 437 > nul
cls

:: Build and core versions (first thing support needs)
call :PrintGreen "Zapret is installed in: '%~dp0'"
echo   Build: %LOCAL_VERSION%   Base (Flowseal): %BASE_VERSION%   Core zapret2: %CORE_VERSION%
echo:

:: Base Filtering Engine
sc query BFE | findstr /I "RUNNING" > nul
if !errorlevel!==0 (
    call :PrintGreen "Base Filtering Engine check passed"
) else (
    call :PrintRed "[X] Base Filtering Engine is not running. This service is required for zapret to work"
)
echo:

:: Proxy check
set "proxyEnabled=0"
set "proxyServer="

for /f "tokens=2*" %%A in ('reg query "HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings" /v ProxyEnable 2^>nul ^| findstr /i "ProxyEnable"') do (
    if "%%B"=="0x1" set "proxyEnabled=1"
)

if !proxyEnabled!==1 (
    for /f "tokens=2*" %%A in ('reg query "HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings" /v ProxyServer 2^>nul ^| findstr /i "ProxyServer"') do (
        set "proxyServer=%%B"
    )
    
    call :PrintYellow "[?] System proxy is enabled: !proxyServer!"
    call :PrintYellow "Make sure it's valid or disable it if you don't use a proxy"
) else (
    call :PrintGreen "Proxy check passed"
)
echo:

:: TCP timestamps check
netsh interface tcp show global | findstr /i "timestamps" | findstr /i "enabled" > nul
if !errorlevel!==0 (
    call :PrintGreen "TCP timestamps check passed"
) else (
    call :PrintYellow "[?] TCP timestamps are disabled. Enabling timestamps..."
    netsh interface tcp set global timestamps=enabled > nul 2>&1
    if !errorlevel!==0 (
        call :PrintGreen "TCP timestamps successfully enabled"
    ) else (
        call :PrintRed "[X] Failed to enable TCP timestamps"
    )
)
echo:

:: AdguardSvc.exe
tasklist /FI "IMAGENAME eq AdguardSvc.exe" | find /I "AdguardSvc.exe" > nul
if !errorlevel!==0 (
    call :PrintRed "[X] Adguard process found. Adguard may cause problems with Discord"
    call :PrintRed "https://github.com/Flowseal/zapret-discord-youtube/issues/417"
) else (
    call :PrintGreen "Adguard check passed"
)
echo:

:: Killer
sc query | findstr /I "Killer" > nul
if !errorlevel!==0 (
    call :PrintRed "[X] Killer services found. Killer conflicts with zapret"
    call :PrintRed "https://github.com/Flowseal/zapret-discord-youtube/issues/2512#issuecomment-2821119513"
) else (
    call :PrintGreen "Killer check passed"
)
echo:

:: Intel Connectivity Network Service
sc query | findstr /I "Intel" | findstr /I "Connectivity" | findstr /I "Network" > nul
if !errorlevel!==0 (
    call :PrintRed "[X] Intel Connectivity Network Service found. It conflicts with zapret"
    call :PrintRed "https://github.com/ValdikSS/GoodbyeDPI/issues/541#issuecomment-2661670982"
) else (
    call :PrintGreen "Intel Connectivity check passed"
)
echo:

:: Check Point
set "checkpointFound=0"
sc query | findstr /I "TracSrvWrapper" > nul
if !errorlevel!==0 (
    set "checkpointFound=1"
)

sc query | findstr /I "EPWD" > nul
if !errorlevel!==0 (
    set "checkpointFound=1"
)

if !checkpointFound!==1 (
    call :PrintRed "[X] Check Point services found. Check Point conflicts with zapret"
    call :PrintRed "Try to uninstall Check Point"
) else (
    call :PrintGreen "Check Point check passed"
)
echo:

:: SmartByte
sc query | findstr /I "SmartByte" > nul
if !errorlevel!==0 (
    call :PrintRed "[X] SmartByte services found. SmartByte conflicts with zapret"
    call :PrintRed "Try to uninstall or disable SmartByte through services.msc"
) else (
    call :PrintGreen "SmartByte check passed"
)
echo:

:: Cyrillic path
powershell -NoProfile -Command "if ('%~dp0' -match '[\u0430-\u044F\u0410-\u042F\u0451\u0401]') { exit 0 } else { exit 1 }"
if !errorlevel!==0 (
    :: С версии 2.3 сборка с такими путями работает: все пути в стратегиях абсолютные,
    :: а переход в рабочий каталог не может прервать запуск. Поэтому это справка,
    :: а не предупреждение.
    call :PrintGreen "[i] The path contains Cyrillic characters - supported since v2.3"
    call :PrintGreen "    If something still fails, move the folder to C:\zapret and retry"
) else (
    call :PrintGreen "Cyrillic path check passed"
)
echo:

:: OneDrive
:: %~dp0 already ends with a backslash, so the old "echo plus findstr" pair
:: compared ...\zapret\\ against ...\OneDrive\\ and never matched - the check always
:: reported "passed". A plain substring test does the job and needs no escaping.
if defined OneDrive (
    set "pfOdPath=%~dp0"
    set "pfOdRest=!pfOdPath:%OneDrive%=!"
    if not "!pfOdRest!"=="!pfOdPath!" (
        call :PrintRed "[X] Zapret is installed in a OneDrive folder"
        call :PrintRed "If bypass doesn't work, try to move Zapret to another directory, for example in C:\zapret"
    ) else (
        call :PrintGreen "OneDrive check passed"
    )
) else (
    call :PrintGreen "OneDrive check passed"
)
echo:

:: WinDivert64.sys file
set "BIN_PATH=%~dp0bin\"
if not exist "%BIN_PATH%\*.sys" (
    call :PrintRed "WinDivert64.sys file NOT found."
    echo:
)

:: VPN
set "VPN_SERVICES="
sc query | findstr /I "VPN HappService" > nul
if !errorlevel!==0 (
    for /f "tokens=2 delims=:" %%A in ('sc query ^| findstr /I "VPN HappService"') do (
        if not defined VPN_SERVICES (
            set "VPN_SERVICES=!VPN_SERVICES!%%A"
        ) else (
            set "VPN_SERVICES=!VPN_SERVICES!,%%A"
        )
    )
    call :PrintYellow "[?] VPN services found:!VPN_SERVICES!. Some VPNs can conflict with zapret"
    call :PrintYellow "Make sure that all VPNs are disabled"
) else (
    call :PrintGreen "VPN check passed"
)
echo:

:: DNS
set "dohfound=0"
for /f "delims=" %%a in ('powershell -NoProfile -Command "Get-ChildItem -Recurse -Path 'HKLM:System\CurrentControlSet\Services\Dnscache\InterfaceSpecificParameters\' | Get-ItemProperty | Where-Object { $_.DohFlags -gt 0 } | Measure-Object | Select-Object -ExpandProperty Count"') do (
    if %%a gtr 0 (
        set "dohfound=1"
    )
)
if !dohfound!==0 (
    call :PrintYellow "[?] Make sure you have configured secure DNS in a browser with some non-default DNS service provider,"
    call :PrintYellow "If you use Windows 11 you can configure encrypted DNS in the Settings to hide this warning"
) else (
    call :PrintGreen "Secure DNS check passed"
)
echo:

:: Hosts file check
set "hostsFile=%SystemRoot%\System32\drivers\etc\hosts"
if exist "%hostsFile%" (
    set "yt_found=0"
    >nul 2>&1 findstr /I "youtube.com" "%hostsFile%" && set "yt_found=1"
    >nul 2>&1 findstr /I "youtu.be" "%hostsFile%" && set "yt_found=1"
    if !yt_found!==1 (
        call :PrintYellow "[?] Your hosts file contains entries for youtube.com or youtu.be. This may cause problems with YouTube access"
    )
)

:: WinDivert conflict
tasklist /FI "IMAGENAME eq winws2.exe" | find /I "winws2.exe" > nul
set "winws_running=!errorlevel!"

sc query "WinDivert" | findstr /I "RUNNING STOP_PENDING" > nul
set "windivert_running=!errorlevel!"

if !winws_running! neq 0 if !windivert_running!==0 (
    call :PrintYellow "[?] winws2.exe is not running but WinDivert service is active. Attempting to delete WinDivert..."
    
    net stop "WinDivert" >nul 2>&1
    sc delete "WinDivert" >nul 2>&1
    sc query "WinDivert" >nul 2>&1
    if !errorlevel!==0 (
        call :PrintRed "[X] Failed to delete WinDivert. Checking for conflicting services..."
        
        set "conflicting_services=GoodbyeDPI"
        set "found_conflict=0"
        
        for %%s in (!conflicting_services!) do (
            sc query "%%s" >nul 2>&1
            if !errorlevel!==0 (
                call :PrintYellow "[?] Found conflicting service: %%s. Stopping and removing..."
                net stop "%%s" >nul 2>&1
                sc delete "%%s" >nul 2>&1
                if !errorlevel!==0 (
                    call :PrintGreen "Successfully removed service: %%s"
                ) else (
                    call :PrintRed "[X] Failed to remove service: %%s"
                )
                set "found_conflict=1"
            )
        )
        
        if !found_conflict!==0 (
            call :PrintRed "[X] No conflicting services found. Check manually if any other bypass is using WinDivert."
        ) else (
            call :PrintYellow "[?] Attempting to delete WinDivert again..."

            net stop "WinDivert" >nul 2>&1
            sc delete "WinDivert" >nul 2>&1
            sc query "WinDivert" >nul 2>&1
            if !errorlevel! neq 0 (
                call :PrintGreen "WinDivert successfully deleted after removing conflicting services"
            ) else (
                call :PrintRed "[X] WinDivert still cannot be deleted. Check manually if any other bypass is using WinDivert."
            )
        )
    ) else (
        call :PrintGreen "WinDivert successfully removed"
    )
    
    echo:
)

:: Conflicting bypasses
set "conflicting_services=GoodbyeDPI discordfix_zapret winws1 winws2"
set "found_any_conflict=0"
set "found_conflicts="

for %%s in (!conflicting_services!) do (
    sc query "%%s" >nul 2>&1
    if !errorlevel!==0 (
        if "!found_conflicts!"=="" (
            set "found_conflicts=%%s"
        ) else (
            set "found_conflicts=!found_conflicts! %%s"
        )
        set "found_any_conflict=1"
    )
)

if !found_any_conflict!==1 (
    call :PrintRed "[X] Conflicting bypass services found: !found_conflicts!"
    
    set "CHOICE="
    set /p "CHOICE=Do you want to remove these conflicting services? (Y/N) (default: N) "
    if "!CHOICE!"=="" set "CHOICE=N"
    if "!CHOICE!"=="y" set "CHOICE=Y"
    
    if /i "!CHOICE!"=="Y" (
        for %%s in (!found_conflicts!) do (
            call :PrintYellow "Stopping and removing service: %%s"
            net stop "%%s" >nul 2>&1
            sc delete "%%s" >nul 2>&1
            if !errorlevel!==0 (
                call :PrintGreen "Successfully removed service: %%s"
            ) else (
                call :PrintRed "[X] Failed to remove service: %%s"
            )
        )

        net stop "WinDivert" >nul 2>&1
        sc delete "WinDivert" >nul 2>&1
        net stop "WinDivert14" >nul 2>&1
        sc delete "WinDivert14" >nul 2>&1
    )
    
    echo:
)

:: Discord cache clearing
set "CHOICE="
set /p "CHOICE=Do you want to clear the Discord cache (Stable, PTB, Canary, Development)? (Y/N) (default: Y) "
if "!CHOICE!"=="" set "CHOICE=Y"
if "!CHOICE!"=="y" set "CHOICE=Y"

if /i "!CHOICE!"=="Y" (
    set "discordFound=0"
    if exist "%APPDATA%\discord\" (
        set "discordFound=1"
        call :clear_discord_cache "Discord.exe" "Discord" "%APPDATA%\discord"
    )
    if exist "%APPDATA%\discordptb\" (
        set "discordFound=1"
        call :clear_discord_cache "DiscordPTB.exe" "Discord PTB" "%APPDATA%\discordptb"
    )
    if exist "%APPDATA%\discordcanary\" (
        set "discordFound=1"
        call :clear_discord_cache "DiscordCanary.exe" "Discord Canary" "%APPDATA%\discordcanary"
    )
    if exist "%APPDATA%\discorddevelopment\" (
        set "discordFound=1"
        call :clear_discord_cache "DiscordDevelopment.exe" "Discord Development" "%APPDATA%\discorddevelopment"
    )
    if !discordFound! equ 0 call :PrintRed "Discord installations were not found"
    set "discordFound="
)
echo:

pause
goto menu


:: GAME SWITCH ========================
:game_switch_status
chcp 437 > nul

set "gameFlagFile=%~dp0utils\game_filter.enabled"
set "GameFilterMode=disabled"
set "GameFilterTCPRange=1024-65535"
set "GameFilterUDPRange=1024-65535"
set "GameFilterStatus=disabled"
:: "12" is not a real target: the strategies inline these variables into
:: --wf-tcp-out=...,%GameFilterTCP% and the list must stay syntactically valid
:: when the game filter is off. Port 12 carries no traffic, so nothing is hooked.
set "GameFilter=12"
set "GameFilterTCP=12"
set "GameFilterUDP=12"

if not exist "%gameFlagFile%" exit /b

set "GameFilterTCPCandidate="
set "GameFilterUDPCandidate="
for /f "usebackq tokens=1,* delims==" %%A in ("%gameFlagFile%") do (
    if /i "%%A"=="mode" set "GameFilterMode=%%B"
    if /i "%%A"=="all" set "GameFilterMode=all"
    if /i "%%A"=="udp" (
        if "%%B"=="" (set "GameFilterMode=udp") else set "GameFilterUDPCandidate=%%B"
    )
    if /i "%%A"=="tcp" (
        if "%%B"=="" (set "GameFilterMode=tcp") else set "GameFilterTCPCandidate=%%B"
    )
)

call :validate_game_filter_range "%GameFilterTCPCandidate%"
if defined ValidatedGameFilterRange set "GameFilterTCPRange=%ValidatedGameFilterRange%"
call :validate_game_filter_range "%GameFilterUDPCandidate%"
if defined ValidatedGameFilterRange set "GameFilterUDPRange=%ValidatedGameFilterRange%"

if /i "%GameFilterMode%"=="all" (
    set "GameFilterStatus=enabled (TCP and UDP)"
    set "GameFilter=%GameFilterTCPRange%"
    set "GameFilterTCP=%GameFilterTCPRange%"
    set "GameFilterUDP=%GameFilterUDPRange%"
) else if /i "%GameFilterMode%"=="tcp" (
    set "GameFilterStatus=enabled (TCP)"
    set "GameFilter=%GameFilterTCPRange%"
    set "GameFilterTCP=%GameFilterTCPRange%"
    set "GameFilterUDP=12"
) else if /i "%GameFilterMode%"=="udp" (
    set "GameFilterStatus=enabled (UDP)"
    set "GameFilter=%GameFilterUDPRange%"
    set "GameFilterTCP=12"
    set "GameFilterUDP=%GameFilterUDPRange%"
) else (
    set "GameFilterMode=disabled"
)
exit /b


:game_switch
chcp 437 > nul
cls
call :game_switch_status

echo Select game filter option:
if "%GameFilterMode%"=="disabled"   (echo   1. * Disable) else      echo   1.   Disable
if "%GameFilterMode%"=="all"        (echo   2. * TCP and UDP) else  echo   2.   TCP and UDP
if "%GameFilterMode%"=="tcp"        (echo   3. * TCP) else          echo   3.   TCP
if "%GameFilterMode%"=="udp"        (echo   4. * UDP) else          echo   4.   UDP
echo.
echo   5. Change TCP port range (current: %GameFilterTCPRange%)
echo   6. Change UDP port range (current: %GameFilterUDPRange%)
echo   7. Change TCP and UDP port ranges
echo.
echo   0. Back
echo.
set "GameFilterChoice=0"
set /p "GameFilterChoice=Select option (0-7, default: 0): "
if "%GameFilterChoice%"=="" set "GameFilterChoice=0"

if "%GameFilterChoice%"=="1" (
    set "GameFilterMode=disabled"
) else if "%GameFilterChoice%"=="2" (
    set "GameFilterMode=all"
) else if "%GameFilterChoice%"=="3" (
    set "GameFilterMode=tcp"
) else if "%GameFilterChoice%"=="4" (
    set "GameFilterMode=udp"
) else if "%GameFilterChoice%"=="5" (
    call :change_game_filter_range tcp
) else if "%GameFilterChoice%"=="6" (
    call :change_game_filter_range udp
) else if "%GameFilterChoice%"=="7" (
    call :change_game_filter_range all
) else (
    goto menu
)

echo.
call :save_game_filter_settings
call :PrintYellow "Restart the zapret to apply the changes"
pause
goto game_switch


:change_game_filter_range
set "GameFilterRangeInput="

echo.
echo Changing ports for %~1 (example: 1024-1934,1936-65535, default: 1024-65535)
set /p "GameFilterRangeInput=Enter ports/ranges: "
call :validate_game_filter_range "%GameFilterRangeInput%"
if not defined ValidatedGameFilterRange (
    call :PrintRed "Invalid input. Please enter valid ports/ranges."
    pause
    goto game_switch
)

if /i "%~1"=="tcp" set "GameFilterTCPRange=%ValidatedGameFilterRange%"
if /i "%~1"=="udp" set "GameFilterUDPRange=%ValidatedGameFilterRange%"
if /i "%~1"=="all" (
    set "GameFilterTCPRange=%ValidatedGameFilterRange%"
    set "GameFilterUDPRange=%ValidatedGameFilterRange%"
)
exit /b


:validate_game_filter_range
set "ValidatedGameFilterRange="
setlocal EnableDelayedExpansion
set "GameFilterRangeToValidate=%~1"
set "GameFilterRangeToValidate=!GameFilterRangeToValidate: =!"
if not defined GameFilterRangeToValidate exit /b
for %%A in ("!GameFilterRangeToValidate:,=" "!") do (
    call :gf_validate_item "%%~A"
    if not defined GameFilterRangeItemValid exit /b
)
endlocal & set "ValidatedGameFilterRange=%GameFilterRangeToValidate%"
exit /b


:gf_validate_item
set "GameFilterRangeItemValid="
setlocal EnableDelayedExpansion
set "GameFilterRangeItem=%~1"

echo(!GameFilterRangeItem!| findstr /r /x /c:"[1-9][0-9]*" /c:"[1-9][0-9]*-[1-9][0-9]*" > nul || exit /b
for /f "tokens=1,2 delims=-" %%A in ("!GameFilterRangeItem!") do (
    set "GameFilterRangeStart=%%A"
    set "GameFilterRangeEnd=%%B"
)
if not defined GameFilterRangeEnd set "GameFilterRangeEnd=!GameFilterRangeStart!"

if not "!GameFilterRangeStart:~5,1!"=="" exit /b
if not "!GameFilterRangeEnd:~5,1!"=="" exit /b
set /a GameFilterRangeStartNumber=GameFilterRangeStart, GameFilterRangeEndNumber=GameFilterRangeEnd
if !GameFilterRangeStartNumber! gtr 65535 exit /b
if !GameFilterRangeEndNumber! gtr 65535 exit /b
if !GameFilterRangeStartNumber! gtr !GameFilterRangeEndNumber! exit /b

endlocal & set "GameFilterRangeItemValid=1"
exit /b


:save_game_filter_settings
>"%gameFlagFile%" (
    echo mode=%GameFilterMode%
    echo tcp=%GameFilterTCPRange%
    echo udp=%GameFilterUDPRange%
)
exit /b


:: PREFLIGHT ============================
:: Checked at the start of every strategy. Catches the two failure modes that
:: used to surface as a window that closes instantly or as "cannot find the
:: drive specified" from a path with non-ASCII characters.
:preflight
setlocal EnableDelayedExpansion
set "pf_root=%~dp0"

if not exist "!pf_root!bin\winws2.exe" (
    echo.
    call :PrintRed "[X] bin\winws2.exe not found."
    echo     Folder: "!pf_root!"
    echo     The archive must be unpacked completely: bin\, lua\, lists\ all
    echo     next to service.bat. Do not run the .bat from inside the .zip.
    echo.
    pause
    endlocal & exit /b 1
)
if not exist "!pf_root!bin\WinDivert64.sys" (
    echo.
    call :PrintRed "[X] bin\WinDivert64.sys not found."
    echo     Antivirus may have removed it. Re-unpack the archive and add
    echo     an exclusion for this folder.
    echo.
    pause
    endlocal & exit /b 1
)

:: Administrator rights: WinDivert cannot install its driver without them.
:: fltmc is the fastest check, but it fails on systems without the filter
:: driver manager loaded, so fall back to net session before giving up.
set "pfAdmin="
fltmc >nul 2>&1 && set "pfAdmin=1"
if not defined pfAdmin net session >nul 2>&1 && set "pfAdmin=1"
if not defined pfAdmin (
    echo.
    call :PrintRed "[X] Administrator rights required."
    echo     Close this window, right-click the strategy (or START.bat) and
    echo     choose "Run as administrator".
    echo.
    pause
    endlocal & exit /b 1
)

:: A second engine on the same WinDivert filter breaks both of them.
sc query zapret >nul 2>&1 && sc query zapret | findstr /I "RUNNING" >nul && (
    echo.
    call :PrintRed "[X] The bypass is already running as a Windows service."
    echo     Run service.bat and stop the service first, then start a strategy.
    echo.
    pause
    endlocal & exit /b 1
)
taskkill /IM winws2.exe /F >nul 2>&1
taskkill /IM winws.exe /F >nul 2>&1
endlocal & exit /b 0


:: YOUTUBE WS ===========================
:youtube_ws_status
set "YoutubeWSFile=%~dp0utils\youtube_ws.enabled"
set "YoutubeWSRequestedMode="
set "YoutubeWSMode="
set "YoutubeWSModeCount=0"
set "YoutubeWSOptions="
set "YoutubeWSLua="
set "YoutubeWSProfile="

for /f "tokens=2 delims==" %%A in ('findstr /i /r /x /c:"mode=[a-z][a-z0-9-]*" "%YoutubeWSFile%" 2^>nul') do set "YoutubeWSRequestedMode=%%A"
if not exist "%YoutubeWSFile%" set "YoutubeWSRequestedMode=ws-disorder"

:: Mode name, ClientHello actions, optional global argument.
:: Важно: :youtube_ws_mode выбирает режим ТОЛЬКО при точном совпадении имени.
:: Раньше первый вызов (disabled) всегда ставил YoutubeWSMode, и чужой
:: или битый mode= тихо отключал YouTube WS вместо отката на ws-disorder.
call :youtube_ws_mode disabled
call :youtube_ws_mode ws-fake "--lua-desync=fake:blob=gz:tcp_seq=-10000:tcp_ack=-66000:ip_id=zero:repeats=5 --lua-desync=multidisorder:pos=1,midsld:ip_id=zero" "--blob=gz:0x00000000"
call :youtube_ws_mode ws-disorder "--lua-desync=multidisorder:pos=1,midsld-1:ip_id=zero"
call :youtube_ws_mode ws-disorder2 "--lua-desync=multidisorder:pos=1,sld+2,midsld+2,endhost-3:ip_id=zero"

:: An unknown mode name (a newer version wrote it, or a typo) used to leave
:: the profile without any ClientHello actions while the menu showed "[ ]".
:: Set the fallback directly: calling :youtube_ws_mode again would only add
:: a duplicate entry to the switch menu without selecting anything.
if not defined YoutubeWSMode (
    call :PrintYellow "[!] Unknown YouTube WS mode \"%YoutubeWSRequestedMode%\" - using ws-disorder"
    set "YoutubeWSMode=ws-disorder"
    set "YoutubeWSActions=--lua-desync=multidisorder:pos=1,midsld-1:ip_id=zero"
    set "YoutubeWSExtra="
)

if not exist "%YoutubeWSFile%" call :save_youtube_ws_settings
if /i "%YoutubeWSMode%"=="disabled" exit /b 0

:: Core v1.0.9 ships wssize_fixer: the custom compensation lua is gone,
:: the speed cure now comes from the engine itself.
:: Two variables on purpose:
::   YoutubeWSLua     - only what the WS profile itself needs (lua + blob);
::   YoutubeWSOptions - the same plus the two engine flags the profile relies on.
:: ULTRA strategies pass those flags themselves (they want them with WS off too),
:: so they use %YoutubeWSLua% and no flag is ever duplicated on a command line.
set "YoutubeWSLua=--lua-init=@"%~dp0lua\wssize-retry.lua""
if defined YoutubeWSExtra set "YoutubeWSLua=%YoutubeWSLua% %YoutubeWSExtra%"
set "YoutubeWSOptions=--wf-tcp-empty=1 --ipcache-hostname=1 %YoutubeWSLua%"
set "YoutubeWSProfile=--name=GooglevideoWS --filter-tcp=443 --hostlist-domains=googlevideo.com --payload=all --lua-desync=wssize_first_retry --lua-desync=wssize_fixer:wsize=1:scale=1 --payload=tls_client_hello %YoutubeWSActions% --new"
exit /b 0


:youtube_ws_mode
set /a YoutubeWSModeCount+=1
set "YoutubeWSMode%YoutubeWSModeCount%=%~1"
if /i not "%YoutubeWSRequestedMode%"=="%~1" exit /b 0
set "YoutubeWSMode=%~1"
set "YoutubeWSActions=%~2"
set "YoutubeWSExtra=%~3"
exit /b 0


:youtube_ws_switch
cls
echo.
echo   YouTube WS [!YoutubeWSMode!]
echo.
for /l %%N in (1,1,!YoutubeWSModeCount!) do echo   %%N. !YoutubeWSMode%%N!
echo   0. Back
echo.
set "YoutubeWSChoice="
set /p "YoutubeWSChoice=Select option (0-!YoutubeWSModeCount!, default: 0): "
set "YoutubeWSMode="
for /l %%N in (1,1,!YoutubeWSModeCount!) do if "!YoutubeWSChoice!"=="%%N" set "YoutubeWSMode=!YoutubeWSMode%%N!"
if not defined YoutubeWSMode goto menu
call :save_youtube_ws_settings
if errorlevel 1 (
    echo Could not save the YouTube WS setting
) else (
    echo Restart the strategy or reinstall the service to apply the change
)
pause
goto menu


:save_youtube_ws_settings
> "%YoutubeWSFile%" (echo mode=%YoutubeWSMode%) || exit /b 1
exit /b 0


:: CHECK UPDATES SWITCH =================
:check_updates_switch_status
chcp 437 > nul

set "checkUpdatesFlag=%~dp0utils\check_updates.enabled"

if exist "%checkUpdatesFlag%" (
    set "CheckUpdatesStatus=enabled"
) else (
    set "CheckUpdatesStatus=disabled"
)
exit /b


:check_updates_switch
chcp 437 > nul
cls

if not exist "%checkUpdatesFlag%" (
    echo Enabling check updates...
    echo ENABLED > "%checkUpdatesFlag%"
) else (
    echo Disabling check updates...
    del /f /q "%checkUpdatesFlag%"
)

pause
goto menu


:: REPLACE ACTIVE FAKES =================
:replace_active_fakes
cls

:: chcp after the path: the codepage switch must not happen before a
:: non-ASCII path is used (see the note in service_install).
cd /d "%~dp0"
chcp 437 > nul

set "BIN_PATH=%~dp0bin\"
set "fake_count=0"
set "fake_type="
set "fake_number="
set "discord_hash="
set "game_hash="
set "current_discord_fake=(not found)"
set "current_game_fake=(not found)"

if not exist "%BIN_PATH%" (
    echo Error: bin folder not found.
    pause
    goto menu
)

pushd "%BIN_PATH%"
for /f "tokens=1,2,3 delims=|" %%A in ('powershell -NoProfile -Command "foreach ($item in @(@{Name='ACTIVE_DISCORD_UDP.bin'; Label='ACTIVE_DISCORD'},@{Name='ACTIVE_GAME_UDP.bin'; Label='ACTIVE_GAME'})) { if (Test-Path -LiteralPath $item.Name) { Write-Output ($item.Label + [char]124 + $item.Label + [char]124 + (Get-FileHash -LiteralPath $item.Name -Algorithm SHA256).Hash) } }; $files = @(Get-ChildItem -LiteralPath . -File -Filter '*.bin'); foreach ($file in $files) { if ($file.BaseName -notlike 'ACTIVE_*') { Write-Output ('FAKE' + [char]124 + $file.BaseName + [char]124 + (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash) } }"') do (
    if "%%A"=="ACTIVE_DISCORD" (
        set "discord_hash=%%C"
    ) else if "%%A"=="ACTIVE_GAME" (
        set "game_hash=%%C"
    ) else if "%%A"=="FAKE" (
        set /a fake_count+=1
        set "fake_file!fake_count!=%BIN_PATH%%%B.bin"
        set "fake_name!fake_count!=%%B"
        set "fake_hash!fake_count!=%%C"
    )
)
popd

if !fake_count! EQU 0 (
    echo No .bin files were found in the bin folder.
    pause
    goto menu
)

for /l %%N in (1,1,!fake_count!) do (
    if defined discord_hash if /i "!fake_hash%%N!"=="!discord_hash!" set "current_discord_fake=!fake_name%%N!"
    if defined game_hash if /i "!fake_hash%%N!"=="!game_hash!" set "current_game_fake=!fake_name%%N!"
)

:replace_active_fakes_prompt
echo.
echo Enter the fake type number and the fake file number to replace it with.
echo Example: 1 4 (replaces Discord UDP with fake file under number 4)
echo          2 1 (replaces GameFilter UDP with fake file under number 1)
echo.
echo   ----------------------------------------
echo.
echo Fake types:
echo   1. Discord UDP     (current: !current_discord_fake!)
echo   2. GameFilter UDP  (current: !current_game_fake!)
echo.
echo Fake files:
for /l %%N in (1,1,!fake_count!) do echo   %%N. !fake_name%%N!
echo.
echo   0. Back (or press Enter)
echo.

set "replace_choice="
set /p "replace_choice=Enter choice: "
if not defined replace_choice goto menu
if "!replace_choice!"=="0" goto menu

set "active_file="
set "fake_type="
set "fake_number="
for /f "tokens=1,2" %%A in ("!replace_choice!") do (
    set "fake_type=%%A"
    set "fake_number=%%B"
)

if "!fake_type!"=="1" (
    set "active_file=%BIN_PATH%ACTIVE_DISCORD_UDP.bin"
) else if "!fake_type!"=="2" (
    set "active_file=%BIN_PATH%ACTIVE_GAME_UDP.bin"
) else (
    echo Invalid fake type.
    pause
    cls
    goto replace_active_fakes_prompt
)

set "source_file="
for /l %%N in (1,1,!fake_count!) do if "%%N"=="!fake_number!" set "source_file=!fake_file%%N!"
if not defined source_file (
    echo Invalid fake file number.
    pause
    cls
    goto replace_active_fakes_prompt
)

del /f /q "!active_file!" >nul 2>&1
copy /y "!source_file!" "!active_file!" >nul
if errorlevel 1 (
    echo Failed to replace the active fake file.
) else (
    echo Active fake file replaced successfully.
    for /l %%N in (1,1,!fake_count!) do if "%%N"=="!fake_number!" (
        if "!fake_type!"=="1" set "current_discord_fake=!fake_name%%N!"
        if "!fake_type!"=="2" set "current_game_fake=!fake_name%%N!"
    )
)
pause
cls
goto replace_active_fakes_prompt


:: IPSET SWITCH =======================
:ipset_switch_status
chcp 437 > nul

set "listFile=%~dp0lists\ipset-all.txt"
for /f %%i in ('type "%listFile%" 2^>nul ^| find /c /v ""') do set "lineCount=%%i"

if !lineCount!==0 (
    set "IPsetStatus=any"
) else (
    findstr /C:"203.0.113.113/32" "%listFile%" >nul
    if !errorlevel!==0 (
        set "IPsetStatus=none"
    ) else (
        set "IPsetStatus=loaded"
    )
)
exit /b


:ipset_switch
chcp 437 > nul
cls

set "listFile=%~dp0lists\ipset-all.txt"
set "backupFile=%listFile%.backup"

if "%IPsetStatus%"=="loaded" (
    echo Switching to none mode...
    
    if not exist "%backupFile%" (
        ren "%listFile%" "ipset-all.txt.backup"
    ) else (
        del /f /q "%backupFile%"
        ren "%listFile%" "ipset-all.txt.backup"
    )
    
    >"%listFile%" (
        echo 203.0.113.113/32
    )
    
) else if "%IPsetStatus%"=="none" (
    echo Switching to any mode...
    
    >"%listFile%" (
        rem Creating empty file
    )
    
) else if "%IPsetStatus%"=="any" (
    echo Switching to loaded mode...
    
    if exist "%backupFile%" (
        del /f /q "%listFile%"
        ren "%backupFile%" "ipset-all.txt"
    ) else (
        echo Error: no backup to restore. Update list from service menu first
        pause
        goto menu
    )
    
)

pause
goto menu


:: IPSET UPDATE =======================
:ipset_update
chcp 437 > nul
cls

set "listFile=%~dp0lists\ipset-all.txt"
set "tempFile=%TEMP%\zapret_ipset_new.txt"
set "url=https://raw.githubusercontent.com/Flowseal/zapret-discord-youtube/refs/heads/main/.service/ipset-service.txt"

call :ipset_switch_status
if /i not "!IPsetStatus!"=="loaded" (
    call :PrintYellow "[WARNING] A successful update will reset the IPSet filter from '!IPsetStatus!' to 'loaded'."
)

:: Download to a temp file first: a broken download must never destroy a working list.
if exist "%tempFile%" del /f /q "%tempFile%" >nul 2>&1
echo Downloading ipset list...

call :download_file "%url%" "%tempFile%"
if errorlevel 1 (
    if exist "%tempFile%" del /f /q "%tempFile%" >nul 2>&1
    call :PrintRed "Download failed. Your current ipset-all.txt was NOT touched."
    echo.
    pause
    goto menu
)

set "newCount="
for /f %%i in ('type "%tempFile%" 2^>nul ^| find /c /v ""') do set "newCount=%%i"
if not defined newCount set "newCount=0"
if !newCount! LSS 1000 (
    if exist "%tempFile%" del /f /q "%tempFile%" >nul 2>&1
    call :PrintRed "Downloaded file has only !newCount! lines - looks broken. Update cancelled, list NOT touched."
    echo.
    pause
    goto menu
)

findstr /R /C:"^[0-9]" "%tempFile%" >nul 2>&1
if errorlevel 1 (
    if exist "%tempFile%" del /f /q "%tempFile%" >nul 2>&1
    call :PrintRed "Downloaded file does not look like an IP list. Update cancelled, list NOT touched."
    echo.
    pause
    goto menu
)

:: Replace only after validation. No copy of the old file is kept: the download
:: already sits in TEMP, so a failed move leaves the working list untouched.
move /y "%tempFile%" "%listFile%" >nul 2>&1
if errorlevel 1 (
    call :PrintRed "Could not replace ipset-all.txt. Your previous list is still in place."
    if exist "%tempFile%" del /f /q "%tempFile%" >nul 2>&1
    echo.
    pause
    goto menu
)

:: A leftover .backup would restore a stale list when IPSet is toggled back on.
if exist "%listFile%.backup" del /f /q "%listFile%.backup" >nul 2>&1

call :PrintGreen "ipset-all updated: !newCount! lines."

pause
goto menu


:: HOSTS UPDATE =======================
:hosts_update
chcp 437 > nul
cls

set "hostsFile=%SystemRoot%\System32\drivers\etc\hosts"
set "hostsUrl=https://raw.githubusercontent.com/Flowseal/zapret-discord-youtube/refs/heads/main/.service/hosts"
set "tempFile=%TEMP%\zapret_hosts.txt"
set "needsUpdate=0"

set "cacheBuster=%RANDOM%%RANDOM%%RANDOM%"
set "requestUrl=%hostsUrl%?t=%cacheBuster%"

echo Checking hosts file...

:: Validate the download, not just its existence: curl -f still creates the output
:: file, so a failed request used to look like an empty but valid hosts list.
if exist "%tempFile%" del /f /q "%tempFile%" >nul 2>&1
if exist "%SystemRoot%\System32\curl.exe" (
    curl -L -s -f -o "%tempFile%" "%requestUrl%"
    if errorlevel 1 if exist "%tempFile%" del /f /q "%tempFile%" >nul 2>&1
) else (
    powershell -NoProfile -Command ^
        "$ProgressPreference = 'SilentlyContinue';" ^
        "try {" ^
        "  $res = Invoke-WebRequest -Uri '%requestUrl%' -TimeoutSec 10 -UseBasicParsing;" ^
        "  if ($res.StatusCode -ne 200) { exit 1 }" ^
        "  $text = ([string]$res.Content) -replace \"`r`n\", \"`n\";" ^
        "  [IO.File]::WriteAllText('%tempFile%', $text, (New-Object Text.UTF8Encoding($false)));" ^
        "} catch { exit 1 }"
)

set "hostsLines=0"
for /f %%i in ('type "%tempFile%" 2^>nul ^| find /c /v ""') do set "hostsLines=%%i"
if %hostsLines% LSS 10 (
    if exist "%tempFile%" del /f /q "%tempFile%" >nul 2>&1
    call :PrintRed "Failed to download hosts file from repository"
    call :PrintYellow "Copy hosts file manually from %hostsUrl%"
    pause
    goto menu
)

:: Сравниваем только содержательные строки: первая строка файла из репозитория —
:: комментарий, и его в системном hosts нет никогда, поэтому старая
:: проверка всегда требовала обновления.
set "firstLine="
set "lastLine="
for /f "usebackq delims=" %%a in (`findstr /r /v /c:"^#" /c:"^$" "%tempFile%"`) do (
    if not defined firstLine (
        set "firstLine=%%a"
    )
    set "lastLine=%%a"
)
if not defined firstLine (
    if exist "%tempFile%" del /f /q "%tempFile%" >nul 2>&1
    call :PrintRed "Downloaded hosts file has no entries"
    pause
    goto menu
)

findstr /C:"!firstLine!" "%hostsFile%" >nul 2>&1
if !errorlevel! neq 0 (
    echo First line from repository not found in hosts file
    set "needsUpdate=1"
)

findstr /C:"!lastLine!" "%hostsFile%" >nul 2>&1
if !errorlevel! neq 0 (
    echo Last line from repository not found in hosts file
    set "needsUpdate=1"
)

if "%needsUpdate%"=="1" (
    echo:
    call :PrintYellow "Hosts file needs to be updated"
    call :PrintYellow "Please manually copy the content from the downloaded file to your hosts file"
    
    start notepad "%tempFile%"
    explorer /select,"%hostsFile%"
) else (
    call :PrintGreen "Hosts file is up to date"
    if exist "%tempFile%" del /f /q "%tempFile%"
)

echo:
pause
goto menu


:: RUN TESTS =============================
:run_tests
chcp 437 >nul
cls

:: Require PowerShell 3.0+
powershell -NoProfile -Command "if ($PSVersionTable -and $PSVersionTable.PSVersion -and $PSVersionTable.PSVersion.Major -ge 3) { exit 0 } else { exit 1 }" >nul 2>&1
if %errorLevel% neq 0 (
    echo PowerShell 3.0 or newer is required.
    echo Please upgrade PowerShell and rerun this script.
    echo.
    pause
    goto menu
)

echo Starting configuration tests in PowerShell window...
echo.
start "" powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0utils\test zapret.ps1"
pause
goto menu


:: Get strategy name
:get_strategy_name
set "CurrentStrategy="
for /f "tokens=2*" %%A in ('reg query "HKLM\System\CurrentControlSet\Services\zapret" /v zapret-discord-youtube 2^>nul') do set "CurrentStrategy=Strategy: %%B"
exit /b


:: File download =======================
:: call :download_file "<url>" "<destination>" [minimum bytes, default 1024]
:: errorlevel 0 - success, 1 - failure. Writes raw bytes (no BOM, no EOL conversion),
:: so the result is identical whether curl.exe exists or PowerShell is used instead.
:: The size floor catches captive-portal and error pages served with code 200.
:download_file
setlocal EnableDelayedExpansion
set "dlUrl=%~1"
set "dlOut=%~2"
set "dlMin=%~3"
if not defined dlMin set "dlMin=1024"
if exist "%dlOut%" del /f /q "%dlOut%" >nul 2>&1

if exist "%SystemRoot%\System32\curl.exe" (
    curl --version | find "libcurl/7" >nul
    if errorlevel 1 (
        curl --ssl-revoke-best-effort -L -f -s -o "%dlOut%" "%dlUrl%"
    ) else (
        curl --ssl-no-revoke -L -f -s -o "%dlOut%" "%dlUrl%"
    )
) else (
    powershell -NoProfile -Command "try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072 -bor 12288 } catch { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor 3072 }; $ErrorActionPreference='Stop'; (New-Object Net.WebClient).DownloadFile('%dlUrl%','%dlOut%')" >nul 2>&1
)

:: curl -f still writes a partial file on some errors: trust the exit code, not
:: the presence of the file.
if errorlevel 1 (
    if exist "%dlOut%" del /f /q "%dlOut%" >nul 2>&1
    endlocal & exit /b 1
)
if not exist "%dlOut%" ( endlocal & exit /b 1 )
for %%F in ("%dlOut%") do if %%~zF LSS !dlMin! (
    del /f /q "%dlOut%" >nul 2>&1
    endlocal & exit /b 1
)
endlocal & exit /b 0


:: Utility functions

:clear_discord_cache
setlocal EnableDelayedExpansion
set "discordProcess=%~1"
set "discordName=%~2"
set "discordCacheDir=%~3"

tasklist /FI "IMAGENAME eq !discordProcess!" 2>nul | findstr /I /C:"!discordProcess!" >nul
if !errorlevel! equ 0 (
    echo !discordName! is running, closing...
    taskkill /IM "!discordProcess!" /F >nul 2>&1
    if !errorlevel! equ 0 (
        call :PrintGreen "!discordName! was successfully closed"
    ) else (
        call :PrintRed "Unable to close !discordName!"
    )
)

if exist "!discordCacheDir!\" (
    for %%d in ("Cache" "Code Cache" "GPUCache") do (
        set "dirPath=!discordCacheDir!\%%~d"
        if exist "!dirPath!\" (
            rd /s /q "!dirPath!" >nul 2>&1
            if exist "!dirPath!\" (
                call :PrintRed "Failed to delete !dirPath!"
            ) else (
                call :PrintGreen "Successfully deleted !dirPath!"
            )
        ) else (
            call :PrintRed "!dirPath! does not exist"
        )
    )
)

endlocal
exit /b

:PrintGreen
powershell -NoProfile -Command "Write-Host \"%~1\" -ForegroundColor Green"
exit /b

:PrintRed
powershell -NoProfile -Command "Write-Host \"%~1\" -ForegroundColor Red"
exit /b

:PrintYellow
powershell -NoProfile -Command "Write-Host \"%~1\" -ForegroundColor Yellow"
exit /b

:check_command
where %1 >nul 2>&1
if %errorLevel% neq 0 (
    echo [ERROR] %1 not found in PATH
    echo Fix your PATH variable with instructions here https://github.com/Flowseal/zapret-discord-youtube/issues/7490
    pause
    exit /b 1
)
exit /b 0

:check_extracted
set "extracted=1"

if not exist "%~dp0bin\" set "extracted=0"

if "%extracted%"=="0" (
    echo Zapret must be extracted from archive first or bin folder not found for some reason
    pause
    exit
)
exit /b 0
