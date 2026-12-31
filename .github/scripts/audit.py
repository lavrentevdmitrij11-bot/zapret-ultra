#!/usr/bin/env python3
"""Статический аудит сборки ZAPRET ULTRA.

Запуск из корня репозитория:

    python .github/scripts/audit.py

Код возврата 0 — всё в порядке, 1 — есть находки (они печатаются как
::error:: для аннотаций GitHub Actions).

Что проверяется:
  1. версии во всех файлах-потребителях совпадают с LOCAL_VERSION из service.bat;
  2. .bat: переводы строк, кодировка, метки goto/call, баланс скобок;
  3. .ps1: BOM, переводы строк, структура (строки, here-strings, комментарии, скобки);
  4. .lua: синтаксис и отсутствие опасных вызовов (os.execute, io.popen, dofile...);
  5. ярлыки .lnk: структура и существование цели;
  6. иконки .ico: заголовок и записи;
  7. бинарники: PE-подпись, разрядность;
  8. правило EOL в .gitattributes задано для каждого поставляемого файла;
  9. SHA256SUM.txt сходится и покрывает все поставляемые файлы;
 10. в скриптах нет конструкций вида iex/DownloadString/-EncodedCommand/certutil -urlcache.
"""

from __future__ import annotations

import fnmatch
import hashlib
import os
import re
import struct
import sys

# Консоль Windows-раннера по умолчанию не в UTF-8, и первый же print с кириллицей
# падает с UnicodeEncodeError. Вывод аудита всегда UTF-8, независимо от локали.
for _stream in (sys.stdout, sys.stderr):
    if hasattr(_stream, "reconfigure"):
        _stream.reconfigure(encoding="utf-8", errors="replace")

def _resolve_root() -> str:
    """Корень сборки: по умолчанию — каталог репозитория, либо путь из argv.

    argv нужен релизному workflow: скрипт лежит в ветке по умолчанию, а проверять
    надо дерево тега, выложенное в соседнюю папку.
    """
    if len(sys.argv) > 1 and not sys.argv[1].startswith("-"):
        return os.path.abspath(sys.argv[1])
    return os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


ROOT = _resolve_root()
PROBLEMS: list[str] = []

TEXT_EXT = {".bat", ".ps1", ".md", ".txt", ".lua", ".html", ".json", ".yml", ".yaml", ""}
BINARY_EXT = {".png", ".ico", ".lnk", ".exe", ".dll", ".sys", ".bin"}
REPO_ONLY = {".gitattributes", ".gitignore", "SHA256SUM.txt"}
MANIFEST = "SHA256SUM.txt"


def shipped_files() -> list[str]:
    """Файлы, попадающие в архив: всё, кроме служебного мусора репозитория."""
    out = []
    for base, dirs, names in os.walk(ROOT):
        dirs[:] = [d for d in dirs if d not in {".git", ".github", "release", "dist", "__pycache__"}]
        for n in names:
            rel = os.path.relpath(os.path.join(base, n), ROOT).replace(os.sep, "/")
            if rel in REPO_ONLY:
                continue
            out.append(rel)
    return sorted(out, key=str.lower)


def read_bytes(rel: str) -> bytes:
    with open(os.path.join(ROOT, rel), "rb") as fh:
        return fh.read()


def read_text(rel: str) -> str:
    return read_bytes(rel).decode("utf-8-sig", errors="replace")


def fail(msg: str) -> None:
    PROBLEMS.append(msg)
    print(f"::error::{msg}")


# ---------------------------------------------------------------- 1. версии
def canonical_version() -> str:
    text = read_text("service.bat")
    m = re.search(r'set "LOCAL_VERSION=(\d+\.\d+\.\d+)"', text)
    if not m:
        fail("service.bat: не найден LOCAL_VERSION")
        return ""
    return m.group(1)


def read_version_var(name: str) -> str:
    """Читает строку set "<name>=X.Y.Z" из service.bat."""
    match = re.search(rf'set "{name}=([0-9]+\.[0-9]+\.[0-9]+)"', read_text("service.bat"))
    return match.group(1) if match else ""


def check_versions() -> None:
    version = canonical_version()
    if not version:
        return

    ipv4 = re.compile(r"\b\d{1,3}(?:\.\d{1,3}){3}(?:/\d{1,2})?\b")
    triple = re.compile(r"\b[vV]?(\d+\.\d+\.\d+)\b")

    consumers = ["START.bat", "service.bat", "utils/gui.ps1",
                 "docs/ИНСТРУКЦИЯ.html", "README.md"]
    consumers += sorted(f for f in os.listdir(ROOT)
                        if f.startswith("general (ULTRA") and f.endswith(".bat"))

    # Версии базы (Flowseal) и ядра (zapret2) живут отдельно от версии сборки
    # и по делу упоминаются в README и диагностике — их не считаем «чужими».
    allowed_extra = set()
    for var in ("BASE_VERSION", "CORE_VERSION"):
        value = read_version_var(var)
        if not value:
            fail(f"service.bat: не задана {var}")
        elif value != version:
            allowed_extra.add(value)
    allowed = {rel: set(allowed_extra) for rel in consumers}

    for rel in consumers:
        if not os.path.exists(os.path.join(ROOT, rel)):
            fail(f"{rel}: файл-потребитель версии не найден")
            continue
        text = ipv4.sub("", read_text(rel))
        hits = set(triple.findall(text))
        # Потребитель имеет право не хранить номер вовсе, а читать LOCAL_VERSION
        # из service.bat: панель так и делает с 2.3.2, и это лучше, чем ещё одна
        # копия номера, которую забудут обновить.
        derives = "LOCAL_VERSION" in text
        if version not in hits and not derives:
            fail(f"{rel}: нет версии {version} и она не читается из service.bat")
        extra = hits - {version} - allowed.get(rel, set())
        if extra:
            fail(f"{rel}: чужие версии {sorted(extra)} (ожидалась только {version})")

    changelog = read_text("CHANGELOG.md")
    if not re.search(rf"^## {re.escape(version)}\b", changelog, re.M):
        fail(f"CHANGELOG.md: нет раздела '## {version}'")


# ---------------------------------------------------------------- 2. .bat
def check_bat(rel: str) -> None:
    raw = read_bytes(rel)
    # BOM в .bat - лотерея: часть версий cmd.exe проглатывает его молча, часть
    # пытается выполнить "<BOM>@echo off" как команду, и тогда эхо остаётся
    # включённым, а экран заливает служебными строками. В .bat он не нужен.
    if raw.startswith(b"\xef\xbb\xbf"):
        fail(f"{rel}: BOM в начале файла — cmd.exe может не выполнить первую строку")

    # Внутри скобочного блока "::" перестаёт быть меткой: cmd пытается выполнить
    # её как путь и отвечает "The system cannot find the drive specified".
    # Комментарии внутри if/for пишутся только через rem, и без скобок в тексте -
    # скобка в комментарии закрывает блок раньше времени.
    depth = 0
    for num, line in enumerate(raw.decode("utf-8", errors="replace").splitlines(), 1):
        stripped = line.strip()
        if stripped.startswith(")"):
            depth = max(0, depth - 1)
        if depth > 0:
            if stripped.startswith("::"):
                fail(f"{rel}:{num}: '::' внутри блока if/for — cmd выполнит строку "
                     f"как команду; внутри блоков только rem")
            elif re.match(r"(?i)^rem(\s|$)", stripped) and re.search(r"[()]", stripped):
                fail(f"{rel}:{num}: скобка в rem внутри блока — блок закроется раньше времени")
        if stripped.endswith("("):
            depth += 1

    # Комментарий - это не текст, а строка, которую cmd всё равно разбирает.
    # "| " делит её на конвейер: левую часть запускает дочерний cmd, где "::"
    # уже не метка, а команда, и пользователь видит "The system cannot find the
    # drive specified". "&" точно так же выполняет всё, что стоит справа.
    for num, line in enumerate(raw.decode("utf-8", errors="replace").splitlines(), 1):
        stripped = line.strip()
        is_comment = stripped.startswith("::") or re.match(r"(?i)^rem(\s|$)", stripped)
        if is_comment and re.search(r"[|&]", stripped):
            fail(f"{rel}:{num}: '|' или '&' в комментарии — cmd разберёт строку "
                 f"как конвейер и выполнит её хвост")

    if raw.count(b"\n") != raw.count(b"\r\n"):
        fail(f"{rel}: переводы строк не CRLF")
    text = raw.decode("utf-8-sig", errors="replace")

    has_utf8 = "chcp 65001" in text
    has_oem = "chcp 437" in text
    if has_oem and not has_utf8:
        bad = [i for i, ch in enumerate(raw) if ch > 127]
        if bad:
            fail(f"{rel}: chcp 437 требует ASCII, найдено {len(bad)} не-ASCII байт")

    labels = {m.group(1).lower() for m in re.finditer(r"(?m)^[ \t]*:([A-Za-z0-9_.\-]+)", text)}
    for lineno, line in enumerate(text.split("\r\n"), 1):
        if line.strip().lower().startswith("echo"):
            continue  # эхо с текстом — не команда
        for kind, pattern in (("goto", r"\bgoto\s+:?([A-Za-z0-9_.\-]+)"),
                              ("call", r"(?m)^[ \t]*call\s+:([A-Za-z0-9_.\-]+)")):
            for target in re.findall(pattern, line, re.I):
                if target.lower() in {"eof", "err"}:
                    continue
                if target.lower() not in labels:
                    fail(f"{rel}:{lineno}: {kind} на несуществующую метку :{target}")


# ---------------------------------------------------------------- 3. .ps1
def check_ps1(rel: str) -> None:
    raw = read_bytes(rel)
    if not raw.startswith(b"\xef\xbb\xbf"):
        fail(f"{rel}: нет BOM (Windows PowerShell 5.1 иначе читает как ANSI)")
    if raw.count(b"\n") != raw.count(b"\r\n"):
        fail(f"{rel}: переводы строк не CRLF")

    text = raw.decode("utf-8-sig", errors="replace")
    depth_brace = depth_paren = 0
    i, n = 0, len(text)
    mode = None
    line = 1
    while i < n:
        c = text[i]
        if mode is None:
            if text.startswith("<#", i):
                mode = "bc"
                i += 2
                continue
            if c == "#":
                mode = "lc"
                i += 1
                continue
            if text.startswith("@'", i) or text.startswith('@"', i):
                mode = "here"
                quote = text[i + 1]
                i += 2
                continue
            if c == "'":
                mode = "sq"
                i += 1
                continue
            if c == '"':
                mode = "dq"
                i += 1
                continue
            if c == "{":
                depth_brace += 1
            elif c == "}":
                depth_brace -= 1
            elif c == "(":
                depth_paren += 1
            elif c == ")":
                depth_paren -= 1
            if c == "\n":
                line += 1
            i += 1
        elif mode == "lc":
            if c == "\n":
                mode = None
                line += 1
            i += 1
        elif mode == "bc":
            if text.startswith("#>", i):
                mode = None
                i += 2
                continue
            if c == "\n":
                line += 1
            i += 1
        elif mode == "sq":
            if c == "'" and i + 1 < n and text[i + 1] == "'":
                i += 2
                continue
            if c == "'":
                mode = None
            if c == "\n":
                line += 1
            i += 1
        elif mode == "dq":
            if c == "`":
                i += 2
                continue
            if c == '"':
                mode = None
            if c == "\n":
                line += 1
            i += 1
        elif mode == "here":
            if c == "\n":
                line += 1
                if text[i + 1:i + 3].startswith(quote + "@"):
                    mode = None
                    i += 3
                    continue
            i += 1

    if mode:
        fail(f"{rel}: не закрыт блок ({mode}) — файл обрывается внутри строки/комментария")
    if depth_brace:
        fail(f"{rel}: дисбаланс фигурных скобок ({depth_brace})")
    if depth_paren:
        fail(f"{rel}: дисбаланс круглых скобок ({depth_paren})")


# ---------------------------------------------------------------- 4. .lua
def check_lua(rel: str) -> None:
    text = read_text(rel)
    # load() намеренно не в списке: ядро zapret2 использует его для разбора
    # --lua-desync аргументов, а blobs.lua объявляет собственную локальную load().
    for pattern in (r"\bos\.execute\b", r"\bio\.popen\b", r"\bdofile\b", r"\bloadstring\b",
                    r"require\s*\(?\s*['\"]socket"):
        if re.search(pattern, text):
            fail(f"{rel}: запрещённая конструкция {pattern}")

    try:
        from luaparser import ast  # type: ignore
    except ImportError:
        print(f"::notice::{rel}: luaparser не установлен, синтаксис Lua не проверен")
        return
    try:
        ast.parse(text)
    except Exception as exc:  # noqa: BLE001 — нужен любой сбой парсера
        fail(f"{rel}: синтаксическая ошибка Lua: {exc}")


# ---------------------------------------------------------------- 5. .lnk
def check_lnk(rel: str) -> None:
    """Формат этих ярлыков простой: 76-байтовый заголовок, затем строки
    [u16 длина][UTF-16LE], затем 4 нулевых байта. Разбираем строго по длинам —
    иначе путь к иконке склеивается с рабочим каталогом и проверка врёт."""
    raw = read_bytes(rel)
    if len(raw) < 80:
        fail(f"{rel}: файл короче минимального размера ярлыка")
        return
    if struct.unpack("<I", raw[:4])[0] != 0x4C:
        fail(f"{rel}: неверный заголовок Shell Link")
        return
    if raw[4:20] != bytes.fromhex("0114020000000000c000000000000046"):
        fail(f"{rel}: неверный CLSID Shell Link")
        return

    pos, strings = 76, []
    while True:
        if pos + 2 > len(raw):
            fail(f"{rel}: строки не закрыты — файл обрезан")
            return
        length = struct.unpack_from("<H", raw, pos)[0]
        if length == 0:
            break
        end_pos = pos + 2 + length * 2
        if end_pos > len(raw):
            fail(f"{rel}: строка выходит за границы файла")
            return
        strings.append(raw[pos + 2:end_pos].decode("utf-16-le", errors="replace"))
        pos = end_pos

    if len(raw) - pos != 4 or raw[pos:] != b"\x00\x00\x00\x00":
        fail(f"{rel}: неверный хвост файла (ожидались 4 нулевых байта)")

    if not strings:
        fail(f"{rel}: в ярлыке нет ни одной строки")
        return

    # Бит RunAsUser (0x2000 в LinkFlags): без него ярлык стартует без прав,
    # WinDivert не ставит драйвер, и пользователь видит «ничего не произошло».
    flags = struct.unpack_from("<I", raw, 20)[0]
    if not flags & 0x2000:
        fail(f"{rel}: нет флага запуска от администратора (LinkFlags 0x{flags:08X})")

    directory = os.path.dirname(rel)
    has_target = False
    for value in strings:
        stripped = value.strip()
        if re.match(r"^[A-Za-z]:\\|^\\\\", stripped):
            # Абсолютный путь ломается при переносе папки и при распаковке
            # архива в другое место. В сборке все ярлыки относительные.
            fail(f"{rel}: абсолютный путь '{stripped}' — ярлык переживёт только эту папку")
            continue
        if "\\" in stripped:
            candidate = os.path.normpath(os.path.join(directory, stripped.replace("\\", "/")))
            if os.path.exists(os.path.join(ROOT, candidate)):
                has_target = True
            else:
                fail(f"{rel}: путь '{stripped}' не существует в сборке")
        else:
            version = canonical_version()
            found = re.findall(r"\b\d+\.\d+\.\d+\b", stripped)
            stale = [v for v in found if version and v != version]
            if stale:
                fail(f"{rel}: в описании устаревшая версия {stale}: '{stripped}'")

    if not has_target:
        fail(f"{rel}: нет ни одного существующего пути — ярлык никуда не ведёт")


# ---------------------------------------------------------------- 6. .ico
def check_ico(rel: str) -> None:
    raw = read_bytes(rel)
    if len(raw) < 22:
        fail(f"{rel}: файл короче заголовка ICO")
        return
    reserved, kind, count = struct.unpack("<HHH", raw[:6])
    if reserved != 0 or kind != 1:
        fail(f"{rel}: неверный заголовок ICO (reserved={reserved}, type={kind})")
        return
    if count == 0:
        fail(f"{rel}: в ICO нет изображений")
        return
    need = 6 + 16 * count
    if len(raw) < need:
        fail(f"{rel}: таблица изображений обрезана")
        return
    for idx in range(count):
        entry = raw[6 + 16 * idx: 6 + 16 * (idx + 1)]
        size, offset = struct.unpack("<II", entry[8:16])
        if offset + size > len(raw):
            fail(f"{rel}: изображение {idx} выходит за границы файла")


# ---------------------------------------------------------------- 7. PE
def check_pe(rel: str) -> None:
    raw = read_bytes(rel)
    if len(raw) < 0x40 or raw[:2] != b"MZ":
        fail(f"{rel}: нет сигнатуры MZ")
        return
    e_lfanew = struct.unpack("<I", raw[0x3C:0x40])[0]
    if raw[e_lfanew:e_lfanew + 4] != b"PE\0\0":
        fail(f"{rel}: нет сигнатуры PE")
        return
    machine = struct.unpack("<H", raw[e_lfanew + 4:e_lfanew + 6])[0]
    if rel.endswith(".exe") and machine != 0x8664:
        fail(f"{rel}: собран не под x64 (machine=0x{machine:04x})")


def check_core_version() -> None:
    """CORE_VERSION в диагностике должен совпадать с тем, что лежит в bin/winws2.exe.

    Ровно на этом мы уже обожглись: в поле «Core zapret2» стояла версия пакета,
    а не движка, и поддержка шла не по тому адресу.
    """
    core = read_version_var("CORE_VERSION")
    if not core:
        return
    raw = read_bytes("bin/winws2.exe")
    tokens = {m.group(1).decode() for m in re.finditer(rb"v?(\d+\.\d+\.\d+)", raw)}
    if core not in tokens:
        fail(f"bin/winws2.exe: внутри не найдена версия {core} из CORE_VERSION")


# ---------------------------------------------------------------- 8. EOL
def check_eol_policy(files: list[str]) -> None:
    rules = []
    for line in read_text(".gitattributes").splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        parts = line.split()
        if len(parts) < 2:
            continue
        rules.append((parts[0], parts[1:]))

    for rel in files:
        ext = os.path.splitext(rel)[1].lower()
        if ext in BINARY_EXT:
            continue
        name = os.path.basename(rel)
        matched_eol = False
        for pattern, attrs in rules:
            if fnmatch.fnmatch(name.lower(), pattern.lower()):
                if any(a.startswith("eol=") for a in attrs):
                    matched_eol = True
                elif any(a in {"binary", "-text"} for a in attrs):
                    matched_eol = True
        if not matched_eol:
            fail(f"{rel}: нет правила eol= в .gitattributes — на Windows файл поедет в CRLF")


# ---------------------------------------------------------------- 9. манифест
def check_manifest(files: list[str]) -> None:
    if not os.path.exists(os.path.join(ROOT, MANIFEST)):
        fail("SHA256SUM.txt отсутствует")
        return
    listed = {}
    for line in read_text(MANIFEST).splitlines():
        if not line.strip():
            continue
        m = re.match(r"^([0-9a-f]{64})  (.+)$", line)
        if not m:
            fail(f"SHA256SUM.txt: неверная строка '{line[:60]}'")
            continue
        listed[m.group(2)] = m.group(1)

    for rel, expected in listed.items():
        path = os.path.join(ROOT, rel)
        if not os.path.exists(path):
            fail(f"SHA256SUM.txt: файла нет в сборке — {rel}")
            continue
        actual = hashlib.sha256(read_bytes(rel)).hexdigest()
        if actual != expected:
            fail(f"SHA256SUM.txt: сумма не совпала — {rel}")

    missing = [f for f in files if f not in listed]
    if missing:
        for rel in missing[:10]:
            fail(f"SHA256SUM.txt: файл не учтён — {rel}")


# ---------------------------------------------------------------- 10. гигиена
DANGEROUS = ("iex ", "iex(", "Invoke-Expression", "DownloadString", "-EncodedCommand",
             "bitsadmin", "certutil -urlcache", "certutil.exe -urlcache")

# Проверку сертификата отключать нельзя: все замеры сборки решают, «работает ли
# сайт», и ответ DPI-заглушки с чужим сертификатом не должен считаться успехом.
# Ловим именно callback, тело которого сводится к безусловному $true. Честная
# проверка (`$errors -eq 0`, запись причины в переменную) мешать не должна,
# поэтому тело разбирается со скобками, а не регулярным выражением.
TLS_CALLBACK = re.compile(
    r"(?:RemoteCertificateValidationCallback|ServerCertificateCustomValidationCallback)"
)


def _tls_callback_always_true(text: str) -> list[int]:
    """Номера строк, где callback проверки сертификата всегда возвращает $true."""
    hits = []
    for match in TLS_CALLBACK.finditer(text):
        open_at = text.find("{", match.end(), match.end() + 200)
        if open_at == -1:
            continue
        depth, close_at = 0, -1
        for i in range(open_at, min(len(text), open_at + 4000)):
            if text[i] == "{":
                depth += 1
            elif text[i] == "}":
                depth -= 1
                if depth == 0:
                    close_at = i
                    break
        if close_at == -1:
            continue
        body = text[open_at + 1:close_at]
        body = re.sub(r"#[^\n]*", " ", body)              # комментарии
        body = re.sub(r"param\s*\([^)]*\)", " ", body, flags=re.I)  # список параметров
        body = body.replace("return", " ").strip(" \t\r\n;")
        if body.lower() == "$true":
            hits.append(text[:match.start()].count("\n") + 1)
    return hits

# Жёсткое присваивание SecurityProtocol отключает уже разрешённый TLS 1.3.
TLS_OVERWRITE = re.compile(r"SecurityProtocol\s*=\s*\[Net\.SecurityProtocolType\]::\w+\s*$", re.M)


def check_hygiene(files: list[str]) -> None:
    for rel in files:
        if os.path.splitext(rel)[1].lower() not in {".bat", ".ps1"}:
            continue
        text = read_text(rel)
        for token in DANGEROUS:
            if token in text:
                fail(f"{rel}: подозрительная конструкция '{token}'")
        for line in _tls_callback_always_true(text):
            fail(f"{rel}:{line}: проверка TLS-сертификата отключена (callback всегда true)")
        for match in TLS_OVERWRITE.finditer(text):
            line = text[:match.start()].count("\n") + 1
            fail(f"{rel}:{line}: SecurityProtocol перезаписан целиком — "
                 f"добавляйте через -bor, иначе выключается TLS 1.3")


def check_no_junk(files: list[str]) -> None:
    """С 2.3.0 сборка не пишет логи и бэкапы.

    Раньше в архиве и рядом с ним копились `*.log`, `backup\config-*` и копии
    списков. Теперь такие файлы — признак того, что кто-то снова начал писать
    журнал или положил мусор в архив вручную.
    """
    junk_suffix = (".log", ".backup", ".bak", ".old", ".tmp")
    junk_dirs = {"backup", "logs", "log", "temp", "tmp"}
    for rel in files:
        parts = rel.split("/")
        if any(part.lower() in junk_dirs for part in parts[:-1]):
            fail(f"{rel}: файл в папке для логов/бэкапов — сборка их не создаёт")
        if rel.lower().endswith(junk_suffix):
            fail(f"{rel}: файл лога/бэкапа в сборке")


def check_release_counts(files: list[str]) -> None:
    """Числа в тексте релиза должны совпадать с тем, что лежит в репозитории.

    Ровно на этом мы уже попадались: после удаления Telegram-стратегии в
    описании остались «40 ярлыков» и «11 PowerShell-скриптов». Текст релиза
    публикуется автоматически, поэтому проверять его должен аудит, а не память.
    """
    rel = ".github/release-notes.md"
    # .github не попадает в манифест, поэтому ищем файл напрямую. В релизном
    # workflow дерево тега лежит в src/, а сам скрипт и заметки — в ci/, то есть
    # рядом с этим файлом, а не в ROOT. Раньше проверка там просто молчала.
    candidates = [
        os.path.join(ROOT, rel),
        os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), rel),
    ]
    env_notes = os.environ.get("RELEASE_NOTES")
    if env_notes:
        candidates.insert(0, env_notes)

    path = next((p for p in candidates if os.path.exists(p)), "")
    if not path:
        fail(f"{rel}: файл с текстом релиза не найден — числа не проверены")
        return
    with open(path, "rb") as fh:
        text = fh.read().decode("utf-8-sig", errors="replace")

    real = {
        "bat": sum(1 for f in files if f.lower().endswith(".bat")),
        "ps1": sum(1 for f in files if f.lower().endswith(".ps1")),
        "lnk": sum(1 for f in files if f.lower().endswith(".lnk")),
        "ico": sum(1 for f in files if f.lower().endswith(".ico")),
        "ultra": sum(1 for f in files
                     if os.path.dirname(f) == "" and f.lower().startswith("general")
                     and "ultra" in f.lower() and f.lower().endswith(".bat")),
        "strategies": sum(1 for f in files
                          if os.path.dirname(f) == "" and f.lower().startswith("general")
                          and f.lower().endswith(".bat")),
    }

    # Что искать и с чем сравнивать. Шаблон намеренно строгий: «13 PowerShell-скриптов»
    # и «39 ярлыков», а не любое число рядом со словом.
    patterns = {
        "bat": r"(\d+)\s+`?\.bat`?(?![\w-])",
        "ps1": r"(\d+)\s+PowerShell-скрипт",
        "lnk": r"(\d+)\s+ярлык",
        "ico": r"(\d+)\s+икон",
        "strategies": r"(\d+)\s+стратеги",
    }
    for key, pattern in patterns.items():
        for match in re.finditer(pattern, text):
            got = int(match.group(1))
            if got != real[key]:
                line = text[:match.start()].count("\n") + 1
                fail(f"{rel}:{line}: написано {got}, а в сборке {real[key]} "
                     f"({key})")


def main() -> int:
    files = shipped_files()
    print(f"Файлов под манифестом: {len(files)} (плюс сам SHA256SUM.txt в архиве)")

    check_versions()
    check_core_version()

    for rel in files:
        ext = os.path.splitext(rel)[1].lower()
        if ext == ".bat":
            check_bat(rel)
        elif ext == ".ps1":
            check_ps1(rel)
        elif ext == ".lua":
            check_lua(rel)
        elif ext == ".lnk":
            check_lnk(rel)
        elif ext == ".ico":
            check_ico(rel)
        elif ext in {".exe", ".dll", ".sys"}:
            check_pe(rel)

    check_eol_policy(files)
    check_release_counts(files)
    check_no_junk(files)
    check_manifest(files)
    check_hygiene(files)

    print()
    if PROBLEMS:
        print(f"Находок: {len(PROBLEMS)}")
        return 1
    print("Аудит пройден: находок нет.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
