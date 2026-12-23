"""Двоичные файлы сборки: ярлыки, иконки, exe/dll/sys, блобы ядра."""
import os
import re
import struct

from harness import bats, p, read_bytes, shipped, test

ICON_PREFIX = "C:\\zapret\\icons\\"
ALLOWED_LNK_FLAGS = (
    0x00000004  # HasName
    | 0x00000040  # HasIconLocation
    | 0x00000008  # HasRelativePath
    | 0x00000010  # HasWorkingDir (не обязательно)
    | 0x00000080  # IsUnicode
    | 0x00002000  # RunAsUser: запуск от администратора
)


def lnks():
    return [f for f in shipped() if f.lower().endswith(".lnk")]


@test("ярлыки: формат Shell Link корректен")
def t_lnk_format(c):
    for rel in lnks():
        raw = read_bytes(rel)
        c.true(len(raw) >= 80, f"{rel}: короче минимального ярлыка")
        if len(raw) < 80:
            continue
        c.eq(struct.unpack("<I", raw[:4])[0], 0x4C, f"{rel}: неверный размер заголовка")
        c.eq(raw[4:20].hex(), "0114020000000000c000000000000046", f"{rel}: неверный CLSID Shell Link")
        flags = struct.unpack("<I", raw[0x14:0x18])[0]
        c.true(flags & ~ALLOWED_LNK_FLAGS == 0, f"{rel}: лишние флаги 0x{flags:08x}")
        c.true(not flags & 0x00000002, f"{rel}: выставлен HasLinkInfo, но блока LinkInfo в файле нет")
        c.true(flags & 0x00002000, f"{rel}: нет флага запуска от администратора")
        c.eq(raw[-4:], b"\x00\x00\x00\x00", f"{rel}: нет завершающих нулей")
        c.eq(struct.unpack("<I", raw[0x3C:0x40])[0], 1, f"{rel}: ShowCommand не SW_SHOWNORMAL")


@test("ярлыки: ведут на существующий .bat и на существующую иконку")
def t_lnk_targets(c):
    import pylnk3
    for rel in lnks():
        link = pylnk3.parse(p(rel))
        folder = os.path.dirname(rel)
        c.true(bool(link.relative_path), f"{rel}: нет относительного пути — ярлык не переносим")
        if link.relative_path:
            target = os.path.normpath(os.path.join(folder, link.relative_path.replace("\\", "/")))
            c.true(os.path.exists(p(target)), f"{rel}: относительный путь {link.relative_path} никуда не ведёт")
            c.true(target.lower().endswith(".bat"), f"{rel}: ведёт не на .bat ({target})")
        c.true(bool(link.icon), f"{rel}: не задана иконка")
        if link.icon:
            path = link.icon.split(",")[0]
            c.true(path.lower().startswith(ICON_PREFIX.lower()),
                   f"{rel}: иконка '{path}' вне C:\\zapret\\icons — значок пропадёт после распаковки")
            ino = path[len(ICON_PREFIX):].replace("\\", "/")
            c.true(os.path.exists(p("icons/" + ino)), f"{rel}: файла иконки {ino} нет в icons/")
            c.eq(str(link.icon_index), "0", f"{rel}: индекс иконки не 0")
        c.true("Telegram" not in (link.description or ""), f"{rel}: в описании убранная Telegram-стратегия")


@test("ярлыки: по одному на каждый .bat, иконки не сироты")
def t_lnk_coverage(c):
    have = {rel.split("/")[-1] for rel in lnks() if rel.startswith("shortcuts/")}
    expected = set()
    for rel in bats():
        name = "ZAPRET ULTRA" if rel == "START.bat" else rel.rsplit(".", 1)[0]
        expected.add(name + ".lnk")
    c.eq(sorted(expected - have), [], "нет ярлыков для .bat из корня")
    c.eq(sorted(have - expected), [], "ярлыки на несуществующие .bat")
    c.true("ZAPRET ULTRA.lnk" in lnks(), "нет ярлыка ZAPRET ULTRA.lnk в корне")

    used = set()
    import pylnk3
    for rel in lnks():
        icon = pylnk3.parse(p(rel)).icon
        if icon:
            used.add(icon.split(",")[0][len(ICON_PREFIX):].lower())
    # иконки, которые скрипты назначают ярлыкам на рабочем столе
    for rel in [f for f in shipped() if f.lower().endswith(".ps1")]:
        for name in re.findall(r"i\s*=\s*'([\w.-]+\.ico)'", read_bytes(rel).decode("utf-8-sig")):
            used.add(name.lower())
    icons = {f.split("/")[-1].lower() for f in shipped() if f.lower().endswith(".ico")}
    c.eq(sorted(icons - used), [], "иконки, на которые не ссылается ни один ярлык")


@test("иконки: наборы размеров и валидные кадры")
def t_icons(c):
    from PIL import Image
    for rel in [f for f in shipped() if f.lower().endswith(".ico")]:
        raw = read_bytes(rel)
        reserved, kind, count = struct.unpack("<HHH", raw[:6])
        c.eq((reserved, kind), (0, 1), f"{rel}: не ICO")
        sizes, offsets = set(), []
        for i in range(count):
            w, h, _c, _r, _p, _bpp, size, offset = struct.unpack("<BBBBHHII", raw[6 + 16 * i: 6 + 16 * (i + 1)])
            sizes.add(w or 256)
            c.true(offset + size <= len(raw), f"{rel}: кадр {w or 256} выходит за границы файла")
            offsets.append(offset)
        c.true({16, 32, 48, 256} <= sizes,
               f"{rel}: размеры {sorted(sizes)} — без 16/32/48/256 значок в проводнике будет мыльным")
        c.eq(len(offsets), len(set(offsets)), f"{rel}: кадры ссылаются на одни и те же данные")
        c.true(len(raw) < 200 * 1024, f"{rel}: {len(raw)} байт — слишком тяжёлая иконка")
        try:
            img = Image.open(p(rel))
            img.load()
            c.true(img.size[0] >= 256, f"{rel}: Pillow видит только {img.size}")
        except Exception as exc:  # noqa: BLE001
            c.fail(f"{rel}: Pillow не открывает — {exc}")


@test("exe/dll/sys: архитектура, подсистема, импорты")
def t_pe(c):
    import pefile
    expect = {
        "bin/winws2.exe": (0x8664, 3),
        "bin/WinDivert.dll": (0x8664, 3),
        "bin/cygwin1.dll": (0x8664, 3),
        "bin/WinDivert64.sys": (0x8664, 1),
    }
    for rel, (machine, subsystem) in expect.items():
        pe = pefile.PE(p(rel), fast_load=True)
        c.eq(pe.FILE_HEADER.Machine, machine, f"{rel}: не x64")
        c.eq(pe.OPTIONAL_HEADER.Subsystem, subsystem,
             f"{rel}: подсистема {pe.OPTIONAL_HEADER.Subsystem}, ожидалась {subsystem}")
        c.eq(pe.FILE_HEADER.SizeOfOptionalHeader, 240, f"{rel}: не PE32+")

    imports = {e.dll.decode().lower() for e in pefile.PE(p("bin/winws2.exe")).DIRECTORY_ENTRY_IMPORT}
    for needed in ("windivert.dll", "cygwin1.dll"):
        c.true(needed in imports, f"bin/winws2.exe: не импортирует {needed}")

    exports = {e.name.decode() for e in pefile.PE(p("bin/WinDivert.dll")).DIRECTORY_ENTRY_EXPORT.symbols if e.name}
    for needed in ("WinDivertOpen", "WinDivertRecv", "WinDivertSend", "WinDivertClose"):
        c.true(needed in exports, f"bin/WinDivert.dll: нет экспорта {needed}")

    # Драйвер обязан быть подписан, иначе Windows 10/11 x64 его не загрузит.
    pe = pefile.PE(p("bin/WinDivert64.sys"), fast_load=True)
    security = pe.OPTIONAL_HEADER.DATA_DIRECTORY[pefile.DIRECTORY_ENTRY["IMAGE_DIRECTORY_ENTRY_SECURITY"]]
    c.true(security.Size > 0, "bin/WinDivert64.sys: нет цифровой подписи — драйвер не загрузится")


@test("бинарники: никаких личных путей внутри")
def t_pe_privacy(c):
    for rel in [f for f in shipped() if f.lower().rsplit(".", 1)[-1] in {"exe", "dll", "sys"}]:
        raw = read_bytes(rel)
        for needle in (b"C:\\Users\\", b"Desktop\\"):
            c.true(needle not in raw, f"{rel}: внутри файла есть путь {needle!r}")


@test("блобы ядра: заголовки на месте")
def t_blobs(c):
    tls = [f for f in shipped() if f.startswith("bin/tls_clienthello")]
    c.true(len(tls) >= 10, f"TLS-блобов только {len(tls)}")
    for rel in tls:
        raw = read_bytes(rel)
        c.eq(raw[:2], b"\x16\x03", f"{rel}: это не TLS ClientHello (первые байты {raw[:2].hex()})")
        c.true(len(raw) > 200, f"{rel}: подозрительно короткий ClientHello")
    for rel in [f for f in shipped() if f.startswith("bin/quic_initial")]:
        c.true(len(read_bytes(rel)) >= 1200, f"{rel}: QUIC Initial короче 1200 байт")
    for rel in ("bin/stun.bin", "bin/stun2.bin"):
        raw = read_bytes(rel)
        c.eq(raw[:2], b"\x00\x01", f"{rel}: не STUN binding request")
        c.eq(struct.unpack(">H", raw[2:4])[0], len(raw) - 20,
             f"{rel}: длина в заголовке не совпадает с размером сообщения (файл минус 20 байт заголовка)")
