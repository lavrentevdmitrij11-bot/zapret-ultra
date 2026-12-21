# ZAPRET ULTRA

**Обход DPI-блокировок для YouTube, Discord и Telegram на Windows 10/11 — без VPN, без потери скорости.**
31 стратегия, автоподбор под вашего провайдера, графическая панель, готовые ярлыки с иконками.

> Это **модифицированная сборка**. Оригинальный Windows-пакет — [zapret-discord-youtube](https://github.com/Flowseal/zapret-discord-youtube) (Flowseal), ядро — [zapret2](https://github.com/bol-van/zapret2) (bol-van). Проект не связан с авторами оригиналов и не является их официальным релизом. Изменения — в [CHANGELOG.md](CHANGELOG.md).

**Лицензия MIT.** Это не VPN: трафик идёт напрямую, IP не скрывается, скорость не режется туннелем.

*Версия сборки: **2.1.4** — что изменилось, см. [CHANGELOG.md](CHANGELOG.md).*

---

## Что умеет

- **YouTube** — обход TLS/SNI-фильтрации и дросселя googlevideo (режим WS против падения до 144p)
- **Discord** — сайт, голос, вложения; обход по IP-диапазонам через IPSet
- **Telegram** — работа без MTProxy при блокировке по SNI
- **Автоподбор стратегии** — перебирает профили, замеряет доступность **и реальную скорость**, запускает победителя
- **Графическая панель** — включить/выключить одной кнопкой, выбор стратегии, переключатели, журнал
- **Работает само** — служба с автозапуском, сторожевой таймер (перезапуск после 3 сбоев), автозапуск при подключении к Wi-Fi
- **Диагностика** — исследование блокировок (DNS / IP / TCP / SNI / HTTP / MTU) с вердиктом по каждому узлу

---

## Установка (3 шага, 3 минуты)

1. Скачайте архив из [Releases](../../releases/latest) и распакуйте в папку **без русских букв** в пути — например `C:\zapret`.
2. Добавьте папку в исключения антивируса (Защита Windows → Исключения) — иначе Defender удалит `bin\WinDivert64.sys`.
3. Запустите `START.bat` → Enter (пункт **1** «Включить обход»). Права администратора обязательны.

Если не заработало — `START.bat` → **2** (автоподбор под вашего провайдера, 2–15 минут).

Чтобы работало всегда: `START.bat` → **3** (настроить всё) → **5** (поставить в службу).

**Путь для ленивых:** `shortcuts\` — готовые ярлыки с иконками и запуском от администратора. `ZAPRET ULTRA.lnk` в корне — точка входа.

---

## Графическая панель

`GUI.bat` — тёмное окно, всё мышью: большая кнопка ВКЛ/ВЫКЛ, живой статус движка, выбор из 31 стратегии,
переключатели YouTube WS / IPSet / Game Filter, быстрые кнопки (автоподбор, скорость, исследование,
инструменты, служба, ярлыки), журнал действий.

![Панель управления](docs/GUI-preview.png)

---

## Стратегии

| Ситуация | Файл |
|---|---|
| Универсально, «просто чтобы работало» | `general (ULTRA).bat` |
| YouTube + Discord + всё остальное | `general (ULTRA MAX).bat` |
| Ростелеком, SNI-фильтрация | `general (ULTRA ROSTELECOM).bat` |
| Видео падает на 144p, душат QUIC | `general (ULTRA NOQUIC).bat` |
| Игры, слабый ПК, низкий пинг | `general (ULTRA FAST).bat` |
| Telegram виснет на «Обновление…» | `general (ULTRA TELEGRAM).bat` |
| Ничего не помогло | `general (ALT*)`, `general (EXP)`, `general (FAKE TLS AUTO*)` — 24 варианта |

Запускать **только одну** стратегию одновременно: `winws2` должен быть один.

---

## Что внутри

```
START.bat            главное меню
GUI.bat              графическая панель
AUTO-PICK.bat        автоподбор стратегии + замер скорости
SPEEDTEST.bat        замер скорости и проверка узлов
TOOLS.bat            DoH, тюнинг TCP, сторож, автозапуск, бэкап
TRAY.bat             трей + Ctrl+Alt+Z
BAT-ICONS.bat        иконка сборки на все .bat (с откатом)
ICONS.bat            пересоздать ярлыки с иконками
service.bat          служба, YouTube WS, Game Filter, IPSet, диагностика
general*.bat         31 стратегия (7 ULTRA + 24 классических)
shortcuts/           40 готовых ярлыков с иконками и запуском от админа
icons/               40 оригинальных иконок (.ico, 16–256 px)
bin/                 winws2.exe (zapret2), WinDivert, фейк-пакеты
lua/                 скрипты desync: fake, split, wssize, quic-upgrade
lists/               домены, IP-диапазоны, исключения
utils/               движки: автоподбор, тесты, исследование, сторож
docs/                инструкция, галерея иконок, скриншот панели
licenses/            тексты лицензий zapret, Flowseal, WinDivert
```

---

## Проверка целостности

В архив входит `SHA256SUM.txt` — контрольные суммы всех файлов сборки. После распаковки:

```powershell
# Windows PowerShell, из папки сборки
Get-Content -LiteralPath SHA256SUM.txt -Encoding UTF8 | ForEach-Object {
    $hash, $file = $_ -split '  ', 2
    $real = (Get-FileHash -Algorithm SHA256 -LiteralPath $file).Hash
    if ($real -ne $hash.ToUpper()) { "НЕ СОВПАЛО: $file" }
}
```

Linux/macOS: `sha256sum -c SHA256SUM.txt` из папки сборки.

---

## Частые проблемы

| Симптом | Решение |
|---|---|
| Видео буферизуется / 144p | `service.bat → 7 → ws-disorder2`, затем `general (ULTRA NOQUIC).bat` |
| YouTube вообще не открывается | `START.bat → 2` (автоподбор), проверить DoH: `TOOLS.bat → 1` |
| Discord не открывается | `service.bat → 9` (обновить IPSet), затем `general (ULTRA MAX).bat` |
| Голос в Discord «робот» | `general (SIMPLE FAKE).bat` + `service.bat → 4 → udp` |
| Служба не стартует | `service.bat → 12` (Run Diagnostics) — 15 проверок системы |
| Всё сломалось | `TOOLS.bat → 15` (восстановить бэкап), затем `service.bat → 1` |
| У `.bat` стандартные значки | свой значок у `.bat` в Windows невозможен: персональные — в `shortcuts/`, общий на все `.bat` — `BAT-ICONS.bat` |

**Чего это не умеет:** обходить блокировки по IP целиком и «белые списки» — для этого нужен прокси/VPN.
Здесь ломается распознавание трафика (SNI, TLS, QUIC), а не маршрут.

---

## Лицензии и благодарности

| Компонент | Автор | Лицензия |
|---|---|---|
| zapret2 (`bin/winws2.exe`, `lua/`) | [bol-van](https://github.com/bol-van/zapret2) | MIT © 2016–2024 |
| zapret-discord-youtube (обвязка, стратегии) | [Flowseal](https://github.com/Flowseal/zapret-discord-youtube) | MIT |
| WinDivert (`bin/WinDivert*.dll/.sys`) | [Basil00](https://github.com/basil00/WinDivert) | LGPLv3 / GPLv2 |
| ULTRA-надстройка: панель, автоподбор, диагностика, иконки | ZAPRET ULTRA contributors | MIT © 2026 |

При перепубликации сохраняйте `LICENSE.txt`, `DISCLAIMER.md` и папку `licenses/`.
Сборка не связана с Discord, Google, Telegram и провайдерами; логотипы сервисов не используются.

**Программа предоставляется «как есть», без гарантий. Ответственность за использование — на пользователе.**
