"""Lua ядра: синтаксис настоящим парсером (luaparse через node) и запрещённые вызовы."""
import json
import os
import re
import subprocess

from harness import bats, lua, p, read_text, shipped, test
from harness import SkipTest

NODE_MODULES = [
    os.path.join(os.environ.get("LUA_PARSE_DIR", "/tmp/jslibs"), "node_modules", "luaparse"),
    "luaparse",
]

JS = r"""
const fs = require('fs');
let luaparse;
for (const path of [process.argv[2]]) {
  try { luaparse = require(path); break; } catch (e) {}
}
if (!luaparse) { console.log(JSON.stringify({error: 'luaparse not found'})); process.exit(0); }
const files = process.argv.slice(3);
const out = {};
for (const f of files) {
  const src = fs.readFileSync(f, 'utf8').replace(/^\uFEFF/, '');
  const res = {};
  for (const v of ['5.3', '5.1', '5.2']) {
    try { luaparse.parse(src, {luaVersion: v}); res[v] = 'ok'; }
    catch (e) { res[v] = String(e.message || e); }
  }
  out[f] = res;
}
console.log(JSON.stringify(out));
"""


def parse_lua(files):
    script = os.path.join("/tmp", "lua_check.js")
    with open(script, "w", encoding="utf-8") as fh:
        fh.write(JS)
    args = ["node", script, NODE_MODULES[0]] + [p(f) for f in files]
    out = subprocess.run(args, capture_output=True, text=True, timeout=180)
    if out.returncode != 0:
        return None, out.stderr[:300]
    data = json.loads(out.stdout.strip().splitlines()[-1])
    if isinstance(data, dict) and "error" in data and len(data) == 1:
        return None, data["error"]
    return data, ""


def parse_with_luaparser(files):
    """luaparser — тот же парсер, что и в аудите: один инструмент, одна правда."""
    from luaparser import ast  # noqa: PLC0415
    problems = []
    for rel in files:
        try:
            ast.parse(read_text(rel))
        except Exception as exc:  # noqa: BLE001 — нужна любая ошибка парсера
            problems.append(f"{rel}: {exc}")
    return problems


@test("Lua: синтаксис проверен парсером")
def t_syntax(c):
    files = lua()
    c.true(len(files) >= 4, f"Lua-файлов только {len(files)}")
    try:
        problems = parse_with_luaparser(files)
    except ImportError:
        data, err = parse_lua(files)
        if data is None:
            raise SkipTest("нет ни luaparser (pip), ни luaparse (npm)") from None
        for rel, versions in data.items():
            if not [v for v, msg in versions.items() if msg == "ok"]:
                c.fail(f"{rel}: синтаксическая ошибка Lua — {versions}")
        return
    for problem in problems:
        c.fail(problem)


@test("Lua: нет опасных вызовов")
def t_dangerous(c):
    bad = {
        r"\bos\.execute\b": "запуск процессов из Lua",
        r"\bos\.remove\b": "удаление файлов",
        r"\bio\.popen\b": "запуск процессов",
        r"\bdofile\b": "подгрузка чужого файла",
        r"\bloadstring\b": "сборка кода из строки",
        r"\bos\.exit\b": "выход из процесса движка",
        r"require\s*\(?\s*['\"]socket": "сетевой доступ из Lua",
    }
    for rel in lua():
        text = read_text(rel)
        for pattern, what in bad.items():
            if re.search(pattern, text):
                c.fail(f"{rel}: {what} ({pattern})")


@test("Lua: файлы целиком на месте")
def t_headers(c):
    for rel in lua():
        raw = p(rel)
        import os as _os
        size = _os.path.getsize(raw)
        c.true(size > 200, f"{rel}: подозрительно маленький ({size} байт)")
        c.true(size < 200 * 1024, f"{rel}: слишком большой")
        c.true(not read_text(rel).startswith("\ufeff"), f"{rel}: BOM (ядро читает файл как есть)")


@test("Lua: --lua-init из стратегий указывает на существующие файлы")
def t_init(c):
    shipped_lower = {f.lower() for f in shipped()}
    used = set()
    for rel in bats():
        text = read_text(rel)
        refs = re.findall(r'--lua-init=@"?(?:%LUA%|%~dp0lua\\)([^"]+)"?', text)
        for ref in refs:
            used.add(ref.lower())
            c.true("lua/" + ref.lower() in shipped_lower, f"{rel}: --lua-init {ref} — файла нет в lua/")
        for ref in re.findall(r'--lua-desync=([\w_]+)', text):
            used.add("desync:" + ref)
    c.true(used, "ни одна стратегия не подключает Lua — ядро работает без скриптов?")
    # все файлы lua/, кроме библиотечных, должны кем-то подключаться
    for rel in lua():
        name = rel.split("/")[-1].lower()
        if name in {"zapret-lib.lua", "zapret-antidiff.lua"}:
            continue
        c.true(name in used, f"{rel}: файл не подключается ни одной стратегией")
