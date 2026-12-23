"""Мини-каркас тестов: без pytest, чтобы работало где угодно.

Печатает строку на каждый тест, в конце — сводку. Проверка обязана либо пройти,
либо упасть с конкретикой: файл, строка, что не так.
"""
import os
import re
import sys
import traceback

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

TESTS = []
FAILS = []
SKIPS = []
_counts = {"ok": 0}


def test(name):
    def deco(fn):
        TESTS.append((name, fn))
        return fn
    return deco


def skip(reason):
    raise SkipTest(reason)


class SkipTest(Exception):
    pass


class Check:
    """Собирает ошибки внутри одного теста, чтобы видеть все сразу, а не первую."""

    def __init__(self, name):
        self.name = name
        self.errors = []

    def true(self, cond, msg):
        if not cond:
            self.errors.append(msg)
        return bool(cond)

    def eq(self, got, want, msg):
        if got != want:
            self.errors.append(f"{msg}: получено {got!r}, ожидалось {want!r}")
        return got == want

    def contains(self, haystack, needle, msg):
        if needle not in haystack:
            self.errors.append(f"{msg}: нет {needle!r}")
        return needle in haystack

    def fail(self, msg):
        self.errors.append(msg)


def run(verbose=False):
    for name, fn in TESTS:
        c = Check(name)
        try:
            fn(c)
        except SkipTest as exc:
            SKIPS.append((name, str(exc)))
            print(f"  [--] {name}: пропущено ({exc})")
            continue
        except Exception:  # noqa: BLE001 — падение теста и есть результат
            FAILS.append((name, "исключение:\n" + traceback.format_exc()))
            print(f"  [FAIL] {name}: исключение")
            if verbose:
                traceback.print_exc()
            continue
        if c.errors:
            FAILS.append((name, "\n".join(c.errors)))
            print(f"  [FAIL] {name}")
            for e in c.errors[:12]:
                print(f"         - {e}")
            if len(c.errors) > 12:
                print(f"         ... ещё {len(c.errors) - 12}")
        else:
            _counts["ok"] += 1
            print(f"  [ok] {name}")

    print()
    print(f"Проверок: {len(TESTS)}, пройдено: {_counts['ok']}, "
          f"провалено: {len(FAILS)}, пропущено: {len(SKIPS)}")
    if FAILS:
        print("\nПровалы:")
        for name, err in FAILS:
            first = err.strip().splitlines()[0] if err.strip() else ""
            print(f"  - {name}: {first}")
        return 1
    return 0


# ------------------------------------------------------------------ утилиты
def rel(path):
    return os.path.relpath(path, ROOT).replace(os.sep, "/")


def p(*parts):
    return os.path.join(ROOT, *parts)


def read_bytes(relpath):
    with open(p(relpath), "rb") as fh:
        return fh.read()


def read_text(relpath, encoding="utf-8-sig"):
    return read_bytes(relpath).decode(encoding)


def shipped():
    """Файлы, которые попадают в архив: как в release.yml — git ls-files минус служебное."""
    import subprocess
    out = subprocess.run(["git", "-c", "core.quotepath=false", "ls-files"],
                         cwd=ROOT, capture_output=True, text=True, check=True).stdout
    files = [line.strip() for line in out.splitlines() if line.strip()]
    skip = {".gitattributes", ".gitignore"}
    return sorted(
        f for f in files
        if f not in skip and not f.startswith(".github/") and not f.startswith("release/")
    )


def bats():
    return [f for f in shipped() if f.lower().endswith(".bat")]


def ps1s():
    return [f for f in shipped() if f.lower().endswith(".ps1")]


def lua():
    return [f for f in shipped() if f.lower().endswith(".lua")]


def executable_files():
    return [f for f in shipped() if f.lower().rsplit(".", 1)[-1] in {"exe", "dll", "sys"}]
