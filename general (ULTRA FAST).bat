@echo off
chcp 65001 > nul
:: 65001 - UTF-8
:: (c) 2026 ZAPRET ULTRA contributors | MIT License - see LICENSE.txt | modified build of zapret-discord-youtube
:: ============================================================
::  ZAPRET ULTRA FAST v2.4.0
::  Minimal overhead, max speed. For gaming / low ping.
::  - Single fake per profile, repeats=6
::  - No multidisorder/multisplit (less CPU, less latency)
::  - QUIC upgrade + YouTube WS still ON
::  - Best for: CS2, Dota, Valorant, Discord voice
:: ============================================================

cd /d "%~dp0." 2>nul
call "%~dp0service.bat" status_zapret
call "%~dp0service.bat" check_updates
call "%~dp0service.bat" load_game_filter
call "%~dp0service.bat" load_youtube_ws
call "%~dp0service.bat" load_user_lists
call "%~dp0service.bat" preflight
if errorlevel 1 exit /b 1
echo:

:: Remember the running strategy: utils\watchdog.ps1 restarts exactly this file
:: after a failure, and the tray icon shows its name.
> "%~dp0utils\last_strategy.txt" echo %~nx0

set "BIN=%~dp0bin\"
set "LISTS=%~dp0lists\"
set "LUA=%~dp0lua\"

start "zapret: %~n0" /min "%BIN%winws2.exe" --wf-tcp-out=80,443,2053,2083,2087,2096,8443,%GameFilterTCP% --wf-udp-out=443,19294-19344,50000-50100,%GameFilterUDP% --wf-tcp-empty=1 --ipcache-hostname=1 --lua-gc=120 %YoutubeWSLua% ^

--lua-init=@"%LUA%blobs.lua" ^
--lua-init=@"%LUA%zapret-lib.lua" ^
--lua-init=@"%LUA%zapret-antidpi.lua" ^
--lua-init=@"%LUA%quic-upgrade.lua" ^

--template=i ^
--ipset-exclude="%LISTS%ipset-exclude.txt" --ipset-exclude="%LISTS%ipset-exclude-user.txt" ^
--new ^

--template=h ^
--hostlist-exclude="%LISTS%list-exclude.txt" --hostlist-exclude="%LISTS%list-exclude-user.txt" ^
--import=i ^
--new ^

%YoutubeWSProfile% ^
--name="Domain Quic" ^
--filter-udp=443 ^
--hostlist="%LISTS%list-general.txt"         --hostlist="%LISTS%list-general-user.txt" ^
--import=h ^
--payload=quic_initial ^
--lua-desync=quic_upgrade ^
--lua-desync=fake:blob=quic_google:repeats=6 ^
--new ^

--name="Discord Voice" ^
--filter-udp=19294-19344,50000-50100 ^
--filter-l7=discord,stun ^
--payload=discord_ip_discovery,stun ^
--lua-desync=fake:blob=ACTIVE_DISCORD:repeats=6 ^
--new ^

--name="Discord Media" ^
--filter-tcp=2053,2083,2087,2096,8443 ^
--hostlist-domains=discord.media ^
--payload=tls_client_hello ^
--lua-desync=fake:blob=tls_google:tcp_ts=-600000:repeats=6 ^
--new ^

--name="Youtube" ^
--filter-tcp=443 ^
--hostlist="%LISTS%list-google.txt" ^
--payload=tls_client_hello ^
--lua-desync=hostfakesplit:host=www.google.com:tcp_ts=-600000:ip_id=zero ^
--new ^

--name="Domain TLS" ^
--filter-tcp=80,443 ^
--hostlist="%LISTS%list-general.txt"         --hostlist="%LISTS%list-general-user.txt" ^
--import=h ^
--payload=tls_client_hello ^
--lua-desync=fake:blob=tls_google:tcp_ts=-600000:repeats=6 ^
--payload=http_req ^
--lua-desync=fake:blob=tls_sferum:tcp_ts=-600000:repeats=6 ^
--new ^

--name="IP Quic" ^
--filter-udp=443 ^
--ipset="%LISTS%ipset-all.txt" ^
--import=h ^
--payload=quic_initial ^
--lua-desync=quic_upgrade ^
--lua-desync=fake:blob=quic_google:repeats=6 ^
--new ^

--name="IP TLS" ^
--filter-tcp=80,443,8443 ^
--ipset="%LISTS%ipset-all.txt" ^
--import=h ^
--payload=tls_client_hello ^
--lua-desync=fake:blob=tls_google:tcp_ts=-600000:repeats=6 ^
--payload=http_req ^
--lua-desync=fake:blob=tls_sferum:tcp_ts=-600000:repeats=6 ^
--new ^

--name="GameFilter TCP" ^
--filter-tcp=%GameFilterTCP% ^
--ipset="%LISTS%ipset-all.txt" ^
--import=i ^
--out-range=-n3 ^
--payload=tls_client_hello ^
--lua-desync=fake:blob=tls_google:tcp_ts=-600000:repeats=6 ^
--payload=http_req ^
--lua-desync=fake:blob=tls_sferum:tcp_ts=-600000:repeats=6 ^
--payload=unknown ^
--lua-desync=fake:blob=stun2:tcp_ts=-600000:repeats=6:payload=all ^
--lua-desync=fake:blob=tls_google:tcp_ts=-600000:repeats=6:payload=all ^
--new ^

--name="GameFilter UDP" ^
--filter-udp=%GameFilterUDP% ^
--ipset="%LISTS%ipset-all.txt" ^
--import=i ^
--out-range=-n3 ^
--payload=all ^
--lua-desync=fake:blob=ACTIVE_GAME:repeats=8:payload=all
