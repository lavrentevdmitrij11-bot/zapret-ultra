#!/usr/bin/env python3
"""Собирает ярлыки (.lnk) для архива — те самые, что лежат в shortcuts\\ и в корне.

Ярлык по формату MS-SHLLINK:
    заголовок 76 байт
    NAME_STRING        — описание (то, что видно в подсказке)
    RELATIVE_PATH      — имя .bat рядом с ярлыком: работает и в C:\\zapret, и в любой другой папке
    ICON_LOCATION      — C:\\zapret\\icons\\<файл>,0 (Windows не умеет относительный путь к иконке)
    терминатор         — 4 нулевых байта

Ни IDList, ни LinkInfo не пишем: с относительным путём ярлык не ломается, если сборку
распаковали не в C:\\zapret. Флаг RunAsUser (0x2000) в LinkFlags даёт запрос UAC.

Запуск: python .github/tools/make_shortcuts.py
"""
import os
import struct
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

CLSID = bytes.fromhex("0114020000000000c000000000000046")
HAS_NAME = 0x00000004
HAS_RELATIVE_PATH = 0x00000008
HAS_ICON = 0x00000040
IS_UNICODE = 0x00000080
RUN_AS_USER = 0x00002000
ICON_PREFIX = "C:\\zapret\\icons\\"

ICON_MAP = {
    "START.bat": "zapret.ico",
    "GUI.bat": "gui.ico",
    "service.bat": "service.ico",
}


def icon_for(name: str) -> str:
    if name in ICON_MAP:
        return ICON_MAP[name]
    if name.lower().startswith("general"):
        slug = name.rsplit(".", 1)[0].lower()
        slug = slug.replace("(", "").replace(")", "")
        slug = "-".join(part for part in slug.split() if part)
        while "--" in slug:
            slug = slug.replace("--", "-")
        slug = slug.strip("-")
        if os.path.exists(os.path.join(ROOT, "icons", slug + ".ico")):
            return slug + ".ico"
    return "zapret.ico"


def write_lnk(path: str, description: str, relative: str, icon: str, workdir: str = "") -> None:
    flags = HAS_NAME | HAS_RELATIVE_PATH | HAS_ICON | IS_UNICODE | RUN_AS_USER
    if workdir:
        flags |= 0x00000010  # HasWorkingDir
    strings = [description, relative]
    if workdir:
        strings.append(workdir)
    strings.append(ICON_PREFIX + icon + ",0")

    header = struct.pack("<I", 0x4C) + CLSID
    header += struct.pack("<I", flags)
    header += struct.pack("<I", 0x00000020)      # FILE_ATTRIBUTE_ARCHIVE
    header += b"\x00" * 24                       # время создания/доступа/записи — нули
    header += struct.pack("<I", 0)               # размер файла
    header += struct.pack("<i", 0)               # индекс иконки (берём из строки)
    header += struct.pack("<I", 1)               # SW_SHOWNORMAL
    header += struct.pack("<H", 0)               # горячая клавиша
    header += struct.pack("<H", 0)               # Reserved
    header += struct.pack("<I", 0)               # Reserved2
    header += struct.pack("<I", 0)               # Reserved3
    assert len(header) == 76, len(header)

    body = b""
    for value in strings:
        encoded = value.encode("utf-16-le")
        body += struct.pack("<H", len(value)) + encoded
    body += b"\x00" * 4

    with open(path, "wb") as fh:
        fh.write(header + body)


def main() -> int:
    bats = sorted(f for f in os.listdir(ROOT)
                  if f.lower().endswith(".bat") and os.path.isfile(os.path.join(ROOT, f)))
    out = os.path.join(ROOT, "shortcuts")
    os.makedirs(out, exist_ok=True)
    for stale in os.listdir(out):
        if stale.lower().endswith(".lnk"):
            os.remove(os.path.join(out, stale))

    made = []
    for name in bats:
        base = "ZAPRET ULTRA" if name == "START.bat" else name.rsplit(".", 1)[0]
        icon = icon_for(name)
        target = os.path.join(out, base + ".lnk")
        # Ярлык лежит на уровень глубже .bat: относительный путь идёт через ..\
        write_lnk(target, f"ZAPRET ULTRA — {name}", "..\\" + name, icon)
        made.append((base + ".lnk", name, icon))

    # ярлык в корне: лежит рядом со START.bat, поэтому относительный путь указывает на него
    write_lnk(os.path.join(ROOT, "ZAPRET ULTRA.lnk"),
              "ZAPRET ULTRA — меню сборки", "START.bat", "zapret.ico")

    print(f"ярлыков в shortcuts\\: {len(made)}, плюс ZAPRET ULTRA.lnk в корне")
    for name, target, icon in made:
        print(f"  {name:38} -> {target:32} {icon}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
