@echo off
chcp 65001 > nul
:: 65001 - UTF-8
:: (c) 2026 ZAPRET ULTRA contributors | MIT License - see LICENSE.txt | modified build of zapret-discord-youtube
:: ============================================================
::  ZAPRET ULTRA :: MAX v2.4.0
::  Максимальный обход: YouTube + Discord + «всё заблокированное»
::   - Discord вынесен в отдельные профили (домены + IP + голос UDP)
::   - Резервный hostfakesplit для Discord и YouTube на случай усиления фильтра
::   - IPSet-профили обходят вообще всё, что попало в lists\ipset-all.txt
::   - YouTube: QUIC v1->v2, ws-disorder2 обязателен
::  Профиль под жёсткий DPI (SNI-фильтрация + дроссель googlevideo):
::   - QUIC v1->v2 upgrade (РТ душит QUIC - апгрейд на v2 проходит)
::   - fake x2 + multidisorder по 1,sld+2,midsld+2 (рвёт SNI и ALPN)
::   - tcp_ts + ip_id=zero  (фейк не доходит до сервера, DPI верит)
::   - udplen 1200-1300 (маскирует размер QUIC Initial)
::   - резервный профиль hostfakesplit на случай усиления фильтра
::   ВАЖНО: в service.bat -^> 7. YouTube WS поставьте ws-disorder2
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

%YoutubeWSProfile% ^
--name="Domain Quic" ^
--filter-udp=443 ^
--hostlist="%LISTS%list-general.txt"         --hostlist="%LISTS%list-general-user.txt" ^
--import=h ^
--payload=quic_initial ^
--lua-desync=quic_upgrade ^
--lua-desync=fake:blob=quic_google2:repeats=3 ^
--lua-desync=fake:blob=quic_google3:repeats=2 ^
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
--lua-desync=multidisorder:pos=1,sld+2,midsld+2 ^
--new ^

--name="Youtube RT" ^
--filter-tcp=443 ^
--hostlist="%LISTS%list-google.txt" ^
--payload=tls_client_hello ^
--lua-desync=fake:blob=zero4:tcp_seq=-10000:tcp_ack=-66000:ip_id=zero:tcp_ts=-600000:repeats=6 ^
--lua-desync=fake:blob=fake_default_tls:tls_mod=rnd,dupsid,sni=www.google.com:tcp_seq=-10000:tcp_ack=-66000:ip_id=zero:tcp_ts=-600000:repeats=6 ^
--lua-desync=fake:blob=tls_google2:tcp_seq=-10000:tcp_ack=-66000:ip_id=zero:repeats=3 ^
--lua-desync=multidisorder:pos=1,sld+2,midsld+2:ip_id=zero ^
--new ^

--name="Youtube RT fallback" ^
--filter-tcp=443 ^
--hostlist="%LISTS%list-google.txt" ^
--payload=tls_client_hello ^
--lua-desync=hostfakesplit:host=www.google.com:tcp_ts=-600000:ip_id=zero ^
--new ^

--name="Discord TLS" ^
--filter-tcp=443,2053,2083,2087,2096,8443 ^
--hostlist-domains=discord.com,discord.gg,discordapp.com,discordapp.net,discord.media,discordcdn.com,gateway.discord.gg,updates.discord.com,discordstatus.com ^
--payload=tls_client_hello ^
--lua-desync=fake:blob=zero4:tcp_seq=-10000:tcp_ack=-66000:repeats=6 ^
--lua-desync=fake:blob=fake_default_tls:tls_mod=rnd,dupsid,sni=www.google.com:tcp_seq=-10000:tcp_ack=-66000:repeats=6 ^
--lua-desync=multidisorder:pos=1,midsld ^
--new ^

--name="Discord TLS fallback" ^
--filter-tcp=443,2053,2083,2087,2096,8443 ^
--hostlist-domains=discord.com,discord.gg,discordapp.com,discordapp.net,discord.media,discordcdn.com,gateway.discord.gg ^
--payload=tls_client_hello ^
--lua-desync=hostfakesplit:host=www.google.com:tcp_ts=-600000 ^
--new ^

--name="Domain TLS RT" ^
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
