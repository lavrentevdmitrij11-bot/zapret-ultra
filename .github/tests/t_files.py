"""Состав сборки: что лежит в архиве, в какой кодировке и с какими переводами строк."""
import os
import re

from harness import ROOT, p, read_bytes, shipped, test

TEXT_EXT = {".bat", ".ps1", ".lua", ".md", ".txt", ".html", ".yml", ".yaml", ".vbs", ".json"}
CRLF_EXT = {".bat", ".ps1", ".vbs"}
LF_EXT = {".lua", ".md", ".yml", ".yaml", ".html", ".json"}
# Файлы-флаги: содержимое не важно, важно само существование.
FLAG_FILES = {"utils/check_updates.enabled"}


@test("состав: файлы на месте, пустых нет")
def t_inventory(c):
    files = shipped()
    c.true(len(files) > 150, f"в сборке подозрительно мало файлов: {len(files)}")
    for f in files:
        size = os.path.getsize(p(f))
        c.true(size > 0, f"{f}: пустой файл")
        c.true(size < 6 * 1024 * 1024, f"{f}: {size} байт — слишком большой для этой сборки")
    for must in ("START.bat", "GUI.bat", "service.bat", "SHA256SUM.txt", "README.md",
                 "LICENSE.txt", "DISCLAIMER.md", "CHANGELOG.md",
                 "docs/ИНСТРУКЦИЯ.html", "bin/winws2.exe", "bin/WinDivert64.sys",
                 "icons/zapret.ico", "utils/tools.ps1", "ZAPRET ULTRA.lnk"):
        c.true(must in files, f"нет обязательного файла {must}")


@test("кодировка: текстовые файлы читаются как UTF-8")
def t_utf8(c):
    for f in shipped():
        ext = os.path.splitext(f)[1].lower()
        if ext not in TEXT_EXT and os.path.basename(f) not in FLAG_FILES:
            continue
        raw = read_bytes(f)
        try:
            text = raw.decode("utf-8-sig")
        except UnicodeDecodeError as exc:
            c.fail(f"{f}: не UTF-8 — {exc}")
            continue
        c.true("\x00" not in text, f"{f}: внутри NUL-байт")
        c.true("\ufffd" not in text, f"{f}: битый символ (U+FFFD)")


@test("переводы строк: CRLF для .bat/.ps1, LF для остальных")
def t_eol(c):
    for f in shipped():
        ext = os.path.splitext(f)[1].lower()
        raw = read_bytes(f)
        lf, crlf = raw.count(b"\n"), raw.count(b"\r\n")
        if ext not in CRLF_EXT | LF_EXT:
            continue
        if ext in CRLF_EXT:
            if lf != crlf:
                c.fail(f"{f}: есть строки с одиночным LF ({lf} LF, {crlf} CRLF)")
        elif ext in LF_EXT:
            if crlf:
                c.fail(f"{f}: CRLF в файле, где по .gitattributes должен быть LF")
        c.true(raw.count(b"\r") == crlf, f"{f}: одиночный CR")


@test("BOM: обязателен в .ps1, запрещён в .bat")
def t_bom(c):
    for f in shipped():
        ext = os.path.splitext(f)[1].lower()
        raw = read_bytes(f)
        has = raw.startswith(b"\xef\xbb\xbf")
        if ext == ".ps1":
            c.true(has, f"{f}: нет BOM — Windows PowerShell 5.1 прочитает как ANSI и сломает кириллицу")
        elif ext == ".bat":
            c.true(not has, f"{f}: BOM в .bat — cmd выполнит 'я╗┐@echo off'")
        elif ext in {".cmd", ".vbs"}:
            c.true(not has, f"{f}: BOM в {ext}")


@test("гигиена: нет мусорных файлов и следов логов")
def t_junk(c):
    junk_ext = (".log", ".bak", ".old", ".tmp", ".backup", ".orig", ".rej", ".swp")
    junk_dirs = {"backup", "logs", "log", "temp", "tmp", ".idea", ".vscode", "node_modules"}
    for f in shipped():
        parts = f.split("/")
        c.true(not set(x.lower() for x in parts[:-1]) & junk_dirs, f"{f}: служебная папка в сборке")
        c.true(not f.lower().endswith(junk_ext), f"{f}: мусорный файл в сборке")
        c.true("~" not in os.path.basename(f), f"{f}: файл-копия")
    for extra in (".DS_Store", "Thumbs.db", "desktop.ini"):
        c.true(not os.path.exists(p(extra)), f"{extra} в корне сборки")


@test("имена: без пробелов в конце, без запрещённых символов")
def t_names(c):
    bad = re.compile(r'[<>:"|?*\x00-\x1f]')
    for f in shipped():
        name = os.path.basename(f)
        c.true(name == name.strip(), f"'{f}': пробел в начале/конце имени")
        c.true(not bad.search(name), f"'{f}': запрещённый в Windows символ")
        c.true(len(name) < 120, f"'{f}': слишком длинное имя")
    paths = [f for f in shipped() if len(f) > 150]
    c.eq(paths, [], "слишком длинные пути (ломаются при глубокой распаковке)")
