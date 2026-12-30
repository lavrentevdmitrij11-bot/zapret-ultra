@echo off
chcp 65001 > nul
:: 65001 - UTF-8
:: (c) 2026 ZAPRET ULTRA contributors | MIT License - see LICENSE.txt | modified build of zapret-discord-youtube
:: ============================================================
::  ZAPRET ULTRA v2.4.0
::  ГЛАВНОЕ: QUIC к Google/YouTube отбрасывается (drop), видео идёт по TCP
::  - профиль "No QUIC (force TCP)": QUIC Initial только к list-google.txt
::  - остальным хостам QUIC не трогаем: профиль "Domain Quic" ниже работает
::    по list-general.txt, иначе Discord и прочие теряли бы UDP 443 без нужды
::  - YouTube WS (wssize fixer/retry) - ON by default
::  - ipcache-hostname + wf-tcp-empty for googlevideo speed
::  - Balanced repeats: speed vs stability
::  - fake_default_tls with tls_mod rnd,dupsid,sni + multidisorder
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

--blob=zero4:0x00000000 ^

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

--name="No QUIC (force TCP)" ^
--filter-udp=443 ^
--hostlist="%LISTS%list-google.txt" ^
--payload=quic_initial ^
--lua-desync=drop ^
--new ^

%YoutubeWSProfile% ^
--name="Domain Quic" ^
--filter-udp=443 ^
--hostlist="%LISTS%list-general.txt"         --hostlist="%LISTS%list-general-user.txt" ^
--import=h ^
--payload=quic_initial ^
--lua-desync=quic_upgrade ^
--lua-desync=fake:blob=quic_google2:repeats=2 ^
--lua-desync=fake:blob=quic_google3:repeats=1 ^
--lua-desync=udplen:increment=32:pattern=zero4:min=1200:max=1300 ^
--new ^

--name="Discord Voice" ^
--filter-udp=19294-19344,50000-50100 ^
--filter-l7=discord,stun ^
--payload=discord_ip_discovery,stun ^
--lua-desync=fake:blob=ACTIVE_DISCORD:repeats=6 ^
--lua-desync=fake:blob=quic_google2:repeats=3 ^
--new ^

--name="Discord Media" ^
--filter-tcp=2053,2083,2087,2096,8443 ^
--hostlist-domains=discord.media ^
--payload=tls_client_hello ^
--lua-desync=fake:blob=zero4:tcp_seq=-10000:tcp_ack=-66000:repeats=8 ^
--lua-desync=fake:blob=fake_default_tls:tls_mod=rnd,dupsid,sni=www.google.com:tcp_seq=-10000:tcp_ack=-66000:repeats=8 ^
--lua-desync=multidisorder:pos=1,midsld ^
--new ^

--name="Youtube" ^
--filter-tcp=443 ^
--hostlist="%LISTS%list-google.txt" ^
--payload=tls_client_hello ^
--lua-desync=fake:blob=zero4:tcp_seq=-10000:tcp_ack=-66000:ip_id=zero:repeats=8 ^
--lua-desync=fake:blob=fake_default_tls:tls_mod=rnd,dupsid,sni=www.google.com:tcp_seq=-10000:tcp_ack=-66000:ip_id=zero:repeats=8 ^
--lua-desync=multidisorder:pos=1,midsld:ip_id=zero ^
--new ^

--name="Domain TLS" ^
--filter-tcp=80,443 ^
--hostlist="%LISTS%list-general.txt"         --hostlist="%LISTS%list-general-user.txt" ^
--import=h ^
--payload=tls_client_hello ^
--lua-desync=fake:blob=zero4:tcp_seq=-10000:tcp_ack=-66000:repeats=8 ^
--lua-desync=fake:blob=fake_default_tls:tls_mod=rnd,dupsid,sni=www.google.com:tcp_seq=-10000:tcp_ack=-66000:repeats=8 ^
--lua-desync=multidisorder:pos=1,midsld ^
--payload=http_req ^
--lua-desync=fake:blob=tls_sferum:tcp_seq=-10000:tcp_ack=-66000:repeats=8 ^
--lua-desync=multidisorder:pos=1,midsld ^
--new ^

--name="IP Quic" ^
--filter-udp=443 ^
--ipset="%LISTS%ipset-all.txt" ^
--import=h ^
--payload=quic_initial ^
--lua-desync=quic_upgrade ^
--lua-desync=fake:blob=quic_google:repeats=6 ^
--lua-desync=fake:blob=quic_google2:repeats=2 ^
--new ^

--name="IP TLS" ^
--filter-tcp=80,443,8443 ^
--ipset="%LISTS%ipset-all.txt" ^
--import=h ^
--payload=tls_client_hello ^
--lua-desync=fake:blob=zero4:tcp_seq=-10000:tcp_ack=-66000:repeats=8 ^
--lua-desync=fake:blob=fake_default_tls:tls_mod=rnd,dupsid,sni=www.google.com:tcp_seq=-10000:tcp_ack=-66000:repeats=8 ^
--lua-desync=multidisorder:pos=1,midsld ^
--payload=http_req ^
--lua-desync=fake:blob=tls_sferum:tcp_seq=-10000:tcp_ack=-66000:repeats=8 ^
--lua-desync=multidisorder:pos=1,midsld ^
--new ^

--name="GameFilter TCP" ^
--filter-tcp=%GameFilterTCP% ^
--ipset="%LISTS%ipset-all.txt" ^
--import=i ^
--out-range=-n3 ^
--payload=tls_client_hello ^
--lua-desync=fake:blob=zero4:tcp_seq=-10000:tcp_ack=-66000:repeats=8 ^
--lua-desync=fake:blob=fake_default_tls:tls_mod=rnd,dupsid,sni=www.google.com:tcp_seq=-10000:tcp_ack=-66000:repeats=8 ^
--lua-desync=multidisorder:pos=1,midsld ^
--payload=http_req ^
--lua-desync=fake:blob=tls_sferum:tcp_seq=-10000:tcp_ack=-66000:repeats=8 ^
--lua-desync=multidisorder:pos=1,midsld ^
--payload=unknown ^
--lua-desync=fake:blob=zero4:tcp_seq=-10000:tcp_ack=-66000:repeats=8:payload=all ^
--lua-desync=fake:blob=tls_sferum:tls_mod=rnd,sni=www.google.com:tcp_seq=-10000:tcp_ack=-66000:repeats=8:payload=all ^
--lua-desync=multidisorder:pos=1,midsld:payload=all ^
--new ^

--name="GameFilter UDP" ^
--filter-udp=%GameFilterUDP% ^
--ipset="%LISTS%ipset-all.txt" ^
--import=i ^
--out-range=-n3 ^
--payload=all ^
--lua-desync=fake:blob=ACTIVE_GAME:repeats=8:payload=all
