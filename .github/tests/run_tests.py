#!/usr/bin/env python3
"""Полный прогон проверок сборки перед релизом.

    python .github/tests/run_tests.py            # обычный прогон
    python .github/tests/run_tests.py -v         # с трейсбеками

Часть проверок нуждается в библиотеках (Pillow, pefile, pylnk3, luaparser).
Если чего-то нет — тест помечается «пропущено», а не падает.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import harness  # noqa: E402

MODULES = ["t_files", "t_batch", "t_ps1", "t_lua", "t_binary", "t_docs", "t_release"]


def main(argv):
    verbose = "-v" in argv or "--verbose" in argv
    print(f"Корень сборки: {harness.ROOT}")
    for name in MODULES:
        try:
            __import__(name)
        except ImportError as exc:
            print(f"  [--] модуль {name} не загружен: {exc}")
    print()
    return harness.run(verbose)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
