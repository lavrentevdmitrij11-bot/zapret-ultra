"""Разбор PowerShell-скриптов: совместимость с 5.1, действия (-Action), циклы, файлы."""
import os
import re

from harness import ROOT, bats, ps1s, read_text, shipped, test

# Конструкции, которых нет в Windows PowerShell 5.1 (а он стоит на любой Windows
# по умолчанию). Такие места на Windows 11 с PowerShell 7 работают, у пользователя — нет.
PS7_ONLY = {
    r"\?\?": "оператор ?? (только PowerShell 7)",
    r"\?\.\w": "оператор ?. (только PowerShell 7)",
    r"ForEach-Object\s+-Parallel": "ForEach-Object -Parallel (только PowerShell 7)",
    r"Get-ChildItem[^\n|]*-Depth\s+\d": "Get-ChildItem -Depth (нет в 5.1)",
    r"Set-Content[^\n]*-NoNewline": "Set-Content -NoNewline (нет в 5.1)",
    r"Get-Content[^\n]*-AsByteStream": "Get-Content -AsByteStream (только PowerShell 7)",
    r"Join-Path[^\n]*-AdditionalChildPath": "Join-Path -AdditionalChildPath (только PowerShell 7)",
    r"ConvertFrom-Json[^\n]*-AsHashtable": "ConvertFrom-Json -AsHashtable (только PowerShell 7)",
    r"\bTest-Json\b": "Test-Json (только PowerShell 7)",
    r"Get-Process[^\n]*-OperationTimeoutSec": "Get-Process -OperationTimeoutSec (нет в 5.1)",
    r"Start-ThreadJob": "Start-ThreadJob (нет в 5.1)",
    r"Set-ItemProperty[^\n]*-SkipCertificateCheck": "-SkipCertificateCheck (только PowerShell 7)",
    r"\bGet-FileHash[^\n]*-Algorithm\s+SHA3": "SHA3 в Get-FileHash (нет в 5.1)",
    r"\[System\.IO\.Path\]::GetRelativePath": "Path::GetRelativePath (только .NET Core)",
    r"\[System\.Text\.Json": "System.Text.Json (только .NET Core)",
    r"\bConvertTo-Json[^\n]*-AsArray": "ConvertTo-Json -AsArray (только PowerShell 7)",
}


def code_only(text):
    """Убирает комментарии и содержимое строк, чтобы ключевые слова не ловились в тексте."""
    text = re.sub(r"<#.*?#>", "", text, flags=re.S)
    text = re.sub(r"(?m)(^|\s)#.*$", r"\1", text)
    text = re.sub(r'"(?:[^"`]|`.)*"', '""', text)
    text = re.sub(r"'(?:[^']|'')*'", "''", text)
    return text


def validate_set(text):
    m = re.search(r"\[ValidateSet\(([^)]*)\)\]", text, re.S)
    if not m:
        return None
    return {v.strip().strip("'\"") for v in m.group(1).split(",") if v.strip()}


def switch_cases(text):
    """Значения из switch ($Action) { 'x' { ... } }."""
    m = re.search(r"switch\s*\(\s*\$Action\s*\)\s*\{", text)
    if not m:
        return None
    depth, i, out = 0, m.end() - 1, set()
    while i < len(text):
        ch = text[i]
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                break
        i += 1
    body = text[m.end():i]
    out.update(re.findall(r"(?m)^\s*'([\w-]+)'\s*\{", body))
    out.update(re.findall(r"(?m)^\s*\"([\w-]+)\"\s*\{", body))
    return out


@test(".ps1: есть параметр -Action и он описан через ValidateSet")
def t_action_param(c):
    for rel in ps1s():
        text = read_text(rel)
        if "$Action" not in text:
            continue
        vs = validate_set(text)
        c.true(vs is not None, f"{rel}: использует $Action без ValidateSet — опечатка в ключе не отловится")
        cases = switch_cases(text)
        if vs is not None and cases is not None:
            c.eq(sorted(cases - vs), [], f"{rel}: в switch есть ветки вне ValidateSet")
            c.eq(sorted(vs - cases), [], f"{rel}: в ValidateSet есть действия без ветки switch")


@test(".ps1: все -Action из .bat существуют в скрипте")
def t_action_wiring(c):
    # переменные-обёртки из .bat: set "PS=powershell ... -File "%~dp0utils\tools.ps1" -Action"
    wrappers = {}
    for rel in bats():
        for line in read_text(rel).split("\n"):
            m = re.search(r'set\s+"(\w+)=.*?%~dp0([\w\\ .-]+\.ps1)"?\s*-Action', line)
            if m:
                wrappers[m.group(1)] = m.group(2).replace("\\", "/")
    c.true(wrappers, "не найдено ни одной переменной-обёртки вокруг .ps1")
    actions = {rel: validate_set(read_text(rel)) or set() for rel in ps1s()}
    for rel in bats():
        for line in read_text(rel).split("\n"):
            for var, value in re.findall(r"%(\w+)%\s+([\w-]+)", line):
                if var not in wrappers:
                    continue
                target = wrappers[var]
                c.true(value in actions.get(target, set()),
                       f"{rel}: %{var}% {value} — в {target} такого действия нет")


@test(".ps1: только возможности Windows PowerShell 5.1")
def t_ps51(c):
    for rel in ps1s():
        text = code_only(read_text(rel))
        for pattern, what in PS7_ONLY.items():
            if re.search(pattern, text):
                c.fail(f"{rel}: {what} — на Windows 10/11 в комплекте PS 5.1 это упадёт")


@test(".ps1: запись файлов с явной кодировкой")
def t_encoding_on_write(c):
    """В 5.1 `>`/Out-File по умолчанию пишут UTF-16LE: такой файл потом не читается
    ни cmd, ни lua, ни Lua-ядром."""
    for rel in ps1s():
        text = read_text(rel)
        for lineno, line in enumerate(text.split("\n"), 1):
            if re.search(r"(?i)\b(Out-File|Set-Content|Add-Content)\b", line) and "-Encoding" not in line:
                if re.search(r"(?i)-Append|>\s*\$", line) or True:
                    c.fail(f"{rel}:{lineno}: запись без -Encoding — получится UTF-16LE")
            if re.search(r"(?<![<>|])>\s*\"?[^&|]*(\.txt|\.log|\.ini)\"?\s*$", line):
                c.fail(f"{rel}:{lineno}: перенаправление в файл без -Encoding/Set-Content")


@test(".ps1: имена функций уникальны и не теряются")
def t_functions(c):
    for rel in ps1s():
        text = read_text(rel)
        names = re.findall(r"(?mi)^\s*function\s+([A-Za-z][\w-]*)", text)
        dupes = {n for n in names if names.count(n) > 1}
        c.eq(sorted(dupes), [], f"{rel}: функции объявлены дважды")
        body = re.sub(r"(?mi)^\s*function\s+[A-Za-z][\w-]*.*$", "", text)
        for name in names:
            used = len(re.findall(rf"(?i)(?<![\w-]){re.escape(name)}(?![\w-])", body))
            c.true(used >= 1, f"{rel}: функция {name} объявлена, но нигде не вызывается")


@test(".ps1: тяжёлые циклы спят и не жгут процессор")
def t_loops(c):
    for rel in ps1s():
        text = read_text(rel)
        for m in re.finditer(r"(?i)(while\s*\(\s*\$true\s*\)|while\s*\(\s*1\s*\)|for\s*\(\s*;\s*;\s*\))", text):
            tail = text[m.start(): m.start() + 4000]
            blocking = re.search(r"(?i)Start-Sleep|Read-Host|Read-|ReadKey|ReadLine|WaitForExit|Wait-Process|Wait-Event", tail)
            c.true(blocking, f"{rel}: бесконечный цикл без ожидания — одно ядро в 100%")
        for value in re.findall(r"(?i)Start-Sleep\s+-Milliseconds\s+(\d+)", text):
            c.true(int(value) >= 50, f"{rel}: Start-Sleep -Milliseconds {value} — слишком частый опрос")


@test(".ps1: один экземпляр на процесс")
def t_single_instance(c):
    for rel in ("utils/gui.ps1", "utils/tray.ps1", "utils/watchdog.ps1"):
        text = read_text(rel)
        c.true("System.Threading.Mutex" in text, f"{rel}: нет мьютекса — можно запустить второй экземпляр")
        c.true("WaitOne(0)" in text, f"{rel}: мьютекс не проверяется без ожидания")


@test(".ps1: пути считаются от собственного каталога")
def t_paths(c):
    for rel in ps1s():
        text = read_text(rel)
        code = code_only(text)
        touches_build = re.search(r"(?i)Join-Path[^\n]*(lists|utils|bin|lua|icons|shortcuts)|\\b(lists|bin|lua|icons)\\\\", text)
        if touches_build:
            c.true("$PSScriptRoot" in text or "$PSCommandPath" in text,
                   f"{rel}: работает с файлами сборки, но не берёт путь от $PSScriptRoot")
        for hard in re.findall(r"[A-Za-z]:\\\\?(?:[A-Za-z0-9_. -]+)", code):
            c.true(hard.lower().startswith("c:\\zapret"), f"{rel}: жёсткий путь '{hard}' в коде")
        c.true("C:\\Users\\" not in text, f"{rel}: личный путь пользователя в файле")



@test(".ps1: обработка ошибок задана явно")
def t_errors(c):
    for rel in ps1s():
        text = read_text(rel)
        c.true(re.search(r"\$ErrorActionPreference\s*=", text),
               f"{rel}: не задан $ErrorActionPreference — ошибки пройдут молча")



RUNTIME_FILES = {
    "game_filter.enabled", "youtube_ws.enabled", "last_strategy.txt", "clean.done",
    "shortcuts.done", "baticons.off", "list-auto.txt", "update-check.txt",
    "watchdog-fails.txt", "watchdog-last.txt", "tray.pid", "gui.log",
    "ipset-all.txt.backup", "ipset-all.test-backup.txt", "research-report.txt",
}


@test(".ps1: ярлыки из таблиц ведут на существующие файлы и иконки")
def t_shortcut_tables(c):
    shipped_lower = {f.lower() for f in shipped()}
    checked = 0
    for rel in ps1s():
        text = read_text(rel)
        for m in re.finditer(r"@\{\s*n\s*=\s*'([^']+)'\s*;\s*f\s*=\s*'([^']+)'\s*;\s*i\s*=\s*'([^']+)'", text):
            name, target, icon = m.groups()
            checked += 1
            c.true(target.lower() in shipped_lower,
                   f"{rel}: ярлык «{name}» ведёт на {target}, а такого файла в сборке нет")
            c.true(("icons/" + icon.lower()) in shipped_lower,
                   f"{rel}: ярлык «{name}» — иконки {icon} нет")
    c.true(checked >= 4, f"таблица ярлыков на рабочем столе не найдена (проверено {checked})")


@test(".ps1: пути Join-Path указывают на существующие файлы")
def t_joinpath(c):
    shipped_lower = {f.lower() for f in shipped()}
    dirs = set()
    for f in shipped_lower:
        parts = f.split("/")[:-1]
        for i in range(len(parts)):
            dirs.add("/".join(parts[: i + 1]))
    prefixes = {"root": "", "utils": "utils/", "icons": "icons/", "lists": "lists/", "docs": "docs/"}
    for rel in ps1s():
        text = read_text(rel)
        for m in re.finditer(r"Join-Path\s+\$(root|utils|icons|lists|docs)\s+'([^']+)'", text):
            base, name = m.groups()
            target = (prefixes[base] + name.replace("\\", "/")).lower()
            if target.rsplit("/", 1)[-1] in RUNTIME_FILES:
                continue
            ok = target in shipped_lower or target in dirs or os.path.isdir(os.path.join(ROOT, target))
            c.true(ok, f"{rel}: Join-Path ${base} '{name}' — такого файла/папки нет")


@test(".ps1: каждый скрипт кто-то запускает")
def t_referenced(c):
    blob = "\n".join(read_text(rel) for rel in bats() + ps1s()) + "\n" + read_text("utils/run-hidden.vbs")
    for rel in ps1s():
        name = rel.split("/")[-1]
        c.true(name in blob or rel.replace("utils/", "") in blob,
               f"{rel}: на скрипт никто не ссылается — мёртвый файл в архиве")
    # внутри .bat имя с пробелом обязано быть в кавычках
    for rel in bats():
        for lineno, line in enumerate(read_text(rel).split("\n"), 1):
            if "test zapret.ps1" in line and not re.search(r'"%~dp0utils\\\\?test zapret\.ps1"', line):
                c.fail(f"{rel}:{lineno}: путь с пробелом без кавычек")


@test(".ps1: проверка доступа net-check реальна и не висит")
def t_net_check(c):
    text = read_text("utils/tools.ps1")
    c.contains(text, "'net-check'", "действие net-check не объявлено")
    c.contains(text, "function Test-Net", "нет функции Test-Net")
    for host in ("www.youtube.com", "discord.com", "web.telegram.org"):
        c.contains(text, host, f"нет проверки {host}")
    c.contains(text, "-TimeoutSec 6", "нет короткого таймаута — проверка может висеть минутами")
    c.contains(text, "exit $bad", "результат не возвращается кодом выхода")
    c.true(text.index("function Test-Net") < text.index("switch ($Action)"),
           "Test-Net объявлена после switch — PowerShell её не увидит")


@test("автоподбор запоминает победителя в формате, который читает batch")
def t_autopick_remembers(c):
    text = read_text("utils/auto-pick.ps1")
    c.contains(text, "last_strategy.txt", "победитель не запоминается — пункт 1 забудет его")
    c.contains(text, "-Encoding ASCII", "файл пишется не в ASCII: batch прочитает BOM как часть пути")
    c.true("Split-Path $best.Strategy -Leaf" in text,
           "в файл попадает полный путь вместо имени файла")


@test("gui/tray пишут last_strategy.txt без BOM")
def t_last_strategy_ascii(c):
    for rel in ("utils/gui.ps1", "utils/tray.ps1"):
        text = read_text(rel)
        c.true("last_strategy.txt" in text, f"{rel}: не пишет last_strategy.txt")
        for line in text.split("\n"):
            if "last_strategy.txt" in line and "Set-Content" in line:
                c.true("-Encoding ASCII" in line, f"{rel}: last_strategy.txt пишется не в ASCII")
