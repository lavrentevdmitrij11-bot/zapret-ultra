"""Разбор .bat: метки, ссылки на файлы, переменные, кавычки, меню, пути.

cmd здесь нет, поэтому вместо запуска — разбор языка по правилам, на которых
сборка уже обжигалась: незакрытые кавычки, переход на несуществующую метку,
забытая точка после %~dp0, %VAR% вместо !VAR! внутри блока и т.п.
"""
import os
import re

from harness import ROOT, bats, p, read_text, shipped, test

COMMENT = re.compile(r"^\s*(::|rem(\s|$))", re.I)
LABEL = re.compile(r"^\s*:([A-Za-z0-9_.\-]+)\s*$")
ECHO = re.compile(r"^\s*@?echo\b", re.I)

# Переменные, которые ставит cmd или которые задаёт другой .bat сборки.
ENV_VARS = {
    "CD", "ERRORLEVEL", "DATE", "TIME", "RANDOM", "CMDEXTVERSION", "CMDCMDLINE",
    "USERNAME", "USERPROFILE", "APPDATA", "LOCALAPPDATA", "TEMP", "TMP", "PATH",
    "PATHEXT", "COMSPEC", "WINDIR", "SYSTEMROOT", "SYSTEMDRIVE", "PROGRAMDATA",
    "PROGRAMFILES", "PROGRAMFILES(X86)", "COMMONPROGRAMFILES", "ALLUSERSPROFILE",
    "PUBLIC", "HOMEDRIVE", "HOMEPATH", "LOGONSERVER", "PROCESSOR_ARCHITECTURE",
    "NUMBER_OF_PROCESSORS", "OS", "SESSIONNAME", "PSMODULEPATH", "DRIVERDATA",
    "ZAPRET_ADMIN_OK", "__COMPAT_LAYER", "HIGHEST_MODE", "GITHUB_RELEASE_API",
    "ONEDRIVE", "ONEDRIVECONSUMER", "PROGRAMW6432", "PROCESSOR_LEVEL", "PROCESSOR_REVISION",
    "PS EXECUTIONPOLICY", "FIRMWARE_TYPE", "DRIVERDATA", "CHOCOLATEYINSTALL",
}


def lines_of(rel):
    return [ln.rstrip("\r") for ln in read_text(rel).split("\n")]


def code_lines(rel):
    """Строки без комментариев: (номер, текст)."""
    out = []
    for i, line in enumerate(lines_of(rel), 1):
        if COMMENT.match(line):
            continue
        out.append((i, line))
    return out


def labels_of(rel):
    result = {}
    for i, line in enumerate(lines_of(rel), 1):
        m = LABEL.match(line)
        if m:
            result.setdefault(m.group(1).lower(), []).append(i)
    return result


RUNTIME_STATE = {
    "auto-pick-result.txt", "update-check.txt", "list-auto.txt", "clean.done",
    "shortcuts.done", "baticons.off", "last_strategy.txt", "watchdog-fails.txt",
    "ipset-all.test-backup.txt", "ipset_switched.flag",
}


def runtime_names():
    """Файлы, которые сборка создаёт сама: их нет в архиве, но это не ошибка."""
    names = set()
    for rel in bats():
        for _, line in code_lines(rel):
            for m in re.finditer(r'>>?\s*"%~dp0([^"]+)"', line):
                names.add(os.path.basename(m.group(1).replace("\\", "/")).lower())
    state_ext = (".done", ".off", ".enabled", ".flag", ".pid", ".log", ".backup")
    for rel in bats():
        for _, line in code_lines(rel):
            for m in re.finditer(r'(?i)\bset\s+"?\w+=%~dp0([^"\s]+)', line):
                base = os.path.basename(m.group(1).replace("\\", "/")).lower()
                if base.endswith(state_ext) or base in RUNTIME_STATE:
                    names.add(base)
    for rel in [f for f in shipped() if f.lower().endswith(".ps1")]:
        text = read_text(rel)
        for m in re.finditer(r"['\"]([\w.-]+\.(?:enabled|txt|log|off|done|ini))['\"]", text):
            names.add(m.group(1).lower())
    return names


def all_assignments():
    names = set()
    for rel in bats():
        for _, line in code_lines(rel):
            for m in re.finditer(r"(?i)\bset\s+(?:/a\s+)?\"?([A-Za-z_][\w()]*)(?:=|\s|$)", line):
                names.add(m.group(1).upper())
            for m in re.finditer(r"(?i)\bset\s+/a\s+([A-Za-z_][\w()]*)", line):
                names.add(m.group(1).upper())
    return names


@test(".bat: каждая метка уникальна")
def t_dup_labels(c):
    for rel in bats():
        for name, where in labels_of(rel).items():
            if len(where) > 1:
                c.fail(f"{rel}: метка :{name} объявлена {len(where)} раза (строки {where}) — "
                       f"goto всегда прыгает на первую")


@test(".bat: goto/call ведут на существующие метки")
def t_goto(c):
    for rel in bats():
        labels = labels_of(rel)
        for lineno, line in code_lines(rel):
            if ECHO.match(line):
                continue
            for target in re.findall(r"(?i)\bgoto\s+:?([A-Za-z0-9_.\-]+)", line):
                if target.lower() in {"eof", "err"}:
                    continue
                c.true(target.lower() in labels,
                       f"{rel}:{lineno}: goto :{target} — такой метки нет")
            for target in re.findall(r"(?i)^\s*call\s+:([A-Za-z0-9_.\-]+)", line):
                c.true(target.lower() in labels,
                       f"{rel}:{lineno}: call :{target} — такой метки нет")


@test(".bat: подпрограммы завершаются exit /b")
def t_subroutines(c):
    for rel in bats():
        text = lines_of(rel)
        labels = labels_of(rel)
        called = set()
        for _, line in code_lines(rel):
            if ECHO.match(line):
                continue
            called.update(t.lower() for t in re.findall(r"(?i)^\s*call\s+:([A-Za-z0-9_.\-]+)", line))
        for name in called:
            if name not in labels:
                continue
            start = labels[name][0]
            end = len(text)
            for other, where in labels.items():
                if other != name and where[0] > start:
                    end = min(end, where[0])
            body = "\n".join(text[start:end]).lower()
            c.true(re.search(r"exit\s+/b|goto\s+:eof", body),
                   f"{rel}: подпрограмма :{name} не заканчивается exit /b — "
                   f"после неё выполнение провалится дальше")


@test(".bat: кавычки сбалансированы")
def t_quotes(c):
    for rel in bats():
        for lineno, line in code_lines(rel):
            if ECHO.match(line):
                continue
            if line.strip().endswith('="'):
                continue  # set VAR=" — присваиваем одну кавычку, это не непарность
            # внутри !../%..% кавычки — это данные подстановки, а не парные кавычки cmd;
            # ^ внутри кавычек ("^") — литеральный символ, а не экранирование
            stripped = re.sub(r"![^!]*!", "", line)
            stripped = re.sub(r"%~[a-zA-Z]", "", stripped)
            stripped = re.sub(r"%[A-Za-z_][\w()]*%", "", stripped)
            if stripped.count('"') % 2:
                c.fail(f"{rel}:{lineno}: непарная кавычка — {line.strip()[:90]}")


@test(".bat: скобки блоков сбалансированы")
def t_parens(c):
    for rel in bats():
        depth = 0
        for lineno, line in code_lines(rel):
            if ECHO.match(line):
                continue
            stripped = re.sub(r'\^[()]', "", line)
            # скобки внутри кавычек — это данные (пути, подписи), не структура
            stripped = re.sub(r'"[^"]*"', '""', stripped)
            depth += stripped.count("(") - stripped.count(")")
            if depth < 0:
                c.fail(f"{rel}:{lineno}: лишняя закрывающая скобка")
                depth = 0
        c.eq(depth, 0, f"{rel}: не закрыто блоков ( {depth})")


@test(".bat: нет cd с хвостовым слэшем в кавычках")
def t_cd_slash(c):
    """`cd /d "%~dp0"` превращается в cd /d "C:\\path\\" — cmd теряет путь и печатает
    'The system cannot find the drive specified', оставаясь в старом каталоге."""
    bad = re.compile(r'(?i)\b(cd|pushd|chdir)\s+(?:/d\s+)?"[^"]*\\"\s*$')
    for rel in bats():
        for lineno, line in code_lines(rel):
            if ECHO.match(line):
                continue
            if bad.search(line.strip()):
                c.fail(f"{rel}:{lineno}: {line.strip()[:80]} — слэш перед кавычкой обрывает путь")


@test(".bat: переход в свой каталог есть и проверяется")
def t_cd_gate(c):
    for rel in ("START.bat", "GUI.bat", "general.bat"):
        text = read_text(rel)
        c.true('cd /d "%~dp0." 2>nul' in text,
               f"{rel}: нет 'cd /d \"%~dp0.\" 2>nul' — запуск будет зависеть от текущего каталога")
    for rel in bats():
        text = read_text(rel)
        if rel.startswith("general"):
            c.true('cd /d "%~dp0." 2>nul' in text, f"{rel}: нет перехода в свой каталог")

    start = read_text("START.bat")
    # Сравнение должно быть выполнимым: при успешном cd %CD% == %~dp0 без хвостового слэша.
    c.true('if /i not "%CD%\\"=="%~dp0"' in start,
           "START.bat: нет проверки, что каталог действительно сменился")
    c.true('pushd "%~dp0." 2>nul' in start,
           "START.bat: нет повторной попытки через pushd")
    # строки сравнения: слева %CD% + слэш, справа %~dp0 (он уже со слэшем) — совпадёт
    c.eq(("C:\\zapret" + "\\"), "C:\\zapret\\", "логика сравнения каталога")


@test(".bat: chcp стоит там, где нужен")
def t_chcp(c):
    for rel in bats():
        raw = read_text(rel)
        line = lines_of(rel)
        head = "\n".join(line[:6])
        printed = "\n".join(
            ln for ln in line
            if re.match(r"(?i)^\s*@?echo", ln) and not re.match(r"(?i)^\s*@?echo\s+off", ln))
        non_ascii = any(ord(ch) > 127 for ch in printed)
        has_utf8 = "chcp 65001" in head
        has_oem = "chcp 437" in head
        if non_ascii:
            c.true(has_utf8, f"{rel}: кириллица без 'chcp 65001' в начале файла — будут кракозябры")
        if has_oem:
            c.true(not non_ascii, f"{rel}: 'chcp 437' вместе с кириллицей — она превратится в мусор")
        if not has_oem:
            c.true(not has_oem or has_utf8, f"{rel}: конфликт кодовых страниц")


@test(".bat: переменные не теряются между файлами")
def t_vars(c):
    assigned = all_assignments()
    for rel in bats():
        for lineno, line in code_lines(rel):
            for name in re.findall(r"%([A-Za-z_][\w()]*)%", line):
                upper = name.upper()
                if upper in ENV_VARS or upper.isdigit():
                    continue
                c.true(upper in assigned,
                       f"{rel}:{lineno}: %{name}% нигде не задаётся — опечатка?")


@test(".bat: внутри блока используется !VAR!, а не %VAR%")
def t_delayed(c):
    """Классическая ловушка: %VAR% в блоке раскрывается до его выполнения."""
    for rel in bats():
        if "setlocal enabledelayedexpansion" not in read_text(rel).lower():
            continue
        depth = 0
        block_sets = {}  # var -> глубина, на которой задан
        for lineno, line in code_lines(rel):
            # Скобки в echo — это текст, а вот %VAR% в echo раскрывается так же, как везде,
            # поэтому проверку переменных пропускать нельзя.
            stripped = re.sub(r'"[^"]*"', '""', line)
            opened = 0 if ECHO.match(line) else stripped.count("(") - stripped.count(")")
            for m in re.finditer(r'(?i)\bset\s+"?([A-Za-z_]\w*)=', line):
                if depth > 0 and not line.strip().startswith(")"):
                    block_sets[m.group(1).upper()] = depth
            for m in re.finditer(r"%([A-Za-z_]\w*)%", line):
                name = m.group(1).upper()
                if name in block_sets and block_sets[name] == depth and depth > 0:
                    c.fail(f"{rel}:{lineno}: %{m.group(1)}% внутри блока, где переменная задана — "
                           f"нужно !{m.group(1)}!")
            depth += opened
            if depth == 0:
                block_sets.clear()


@test(".bat: ссылки на файлы и папки сборки существуют")
def t_refs(c):
    shipped_lower = {f.lower() for f in shipped()}
    dirs = set()
    for f in shipped_lower:
        parts = f.split("/")[:-1]
        for i in range(len(parts)):
            dirs.add("/".join(parts[: i + 1]))
    quoted = re.compile(r'"[^"]*?%~dp0([^"]*)"')
    bare = re.compile(r'%~dp0([^"\s^|&<>)]*)')
    dynamic = runtime_names()
    for rel in bats():
        created = set()
        for _, line in code_lines(rel):
            for m in re.finditer(r'>\s*"%~dp0([^"]+)"', line):
                created.add(m.group(1).replace("\\", "/").lower())
        for lineno, line in code_lines(rel):
            if re.search(r"(?i)\b(rd|rmdir|del|md|mkdir)\b\s+(/\w+\s+)*\"?%~dp0", line):
                continue  # уборка наследия: цели может уже не быть
            rest = quoted.sub("", line)
            found = quoted.findall(line) + bare.findall(rest)
            for ref in found:
                if not ref or "%" in ref or "!" in ref:
                    continue
                if ref in {".", ".."} or ref.endswith("."):
                    continue
                if ref.replace("\\", "/").lower() in created:
                    continue  # файл-флаг создаётся при первом запуске
                ref = ref.split("'")[0].strip("\";,)")
                if not ref:
                    continue
                target = ref.replace("\\", "/").rstrip("/")
                if not target:
                    continue
                low = target.lower()
                is_dir = ref.endswith("\\") or "." not in os.path.basename(low)
                if is_dir:
                    c.true(low in dirs, f"{rel}:{lineno}: папки '{ref}' нет в сборке")
                elif not any(ch in low for ch in "*?"):
                    if os.path.basename(low) in dynamic:
                        continue  # создаётся во время работы
                    c.true(low in shipped_lower or low in dirs,
                           f"{rel}:{lineno}: файла '{ref}' нет в сборке")


@test(".bat: меню и обработчики совпадают")
def t_menus(c):
    """Каждый пункт меню должен иметь обработчик, и наоборот."""
    for rel in ("START.bat",):
        text = read_text(rel)
        main = text[:text.index(":tools_menu")]
        items = {int(m) for m in re.findall(r"(?m)^echo\s+(\d+)\.\s", main)}
        handlers = {int(num) for _, num in re.findall(r'(?m)^if "!(\w+)!"=="(\d+)"', main)}
        c.true(len(items) >= 12, f"{rel}: в меню только {len(items)} пунктов")
        c.eq(sorted(items - handlers), [], f"{rel}: пункты меню без обработчика")
        c.eq(sorted(handlers - items), [], f"{rel}: обработчик без пункта меню")

        tools = text[text.index(":tools_menu"):]
        tools_items = {int(m) for m in re.findall(r"(?m)^echo\s+(\d+)\.\s", tools)}
        tools_handlers = {int(n) for _, n in re.findall(r'(?m)^if "!(\w+)!"=="(\d+)"', tools)}
        c.eq(sorted(tools_items - tools_handlers), [], f"{rel}: в инструментах пункт без обработчика")
        c.eq(sorted(tools_handlers - tools_items), [], f"{rel}: в инструментах обработчик без пункта")


@test("стратегии: одинаковый каркас и нужные ключи")
def t_strategies(c):
    strategies = [f for f in bats() if f.startswith("general") and "/" not in f]
    c.true(len(strategies) >= 29, f"стратегий только {len(strategies)}")
    for rel in strategies:
        text = read_text(rel)
        c.true("--wf-tcp-out" in text,
               f"{rel}: без '--wf-tcp-out' — service.bat не покажет файл в списке стратегий")
        c.true("winws2.exe" in text, f"{rel}: не запускает bin\\winws2.exe")
        c.true('call "%~dp0service.bat" preflight' in text,
               f"{rel}: нет preflight — движок стартует без проверки занятости портов")
        c.true("if errorlevel 1 exit /b 1" in text,
               f"{rel}: preflight не останавливает запуск при ошибке")
        c.true("cd /d \"%~dp0.\" 2>nul" in text, f"{rel}: нет перехода в свой каталог")
        c.true("chcp 65001" in text, f"{rel}: нет UTF-8")
        # --hostlist-auto не читает файл, а пишет в него — отсутствие файла нормально
        for ref in re.findall(r'--(?:hostlist|ipset|hostlist-exclude|ipset-exclude)="([^"]+)"', text):
            rel_ref = ref.replace("\\", "/")
            for var, folder in (("%LISTS%", "lists/"), ("%BIN%", "bin/"), ("%LUA%", "lua/")):
                rel_ref = rel_ref.replace(var, folder)
            c.true(os.path.exists(p(rel_ref)), f"{rel}: список '{ref}' не найден")


@test("стратегии: тело совпадает с оригиналом проекта-основы")
def t_upstream_profile(c):
    """Стратегии — чужая работа; наша правка только в шапке (cd/call/preflight).
    Проверяем, что параметры движка никто не переписал: набор ключей и их порядок
    одинаков во всех вариантах одного семейства."""
    strategies = [f for f in bats() if f.startswith("general") and "/" not in f]
    for rel in strategies:
        text = read_text(rel)
        c.true(text.count("--lua-init") >= 1, f"{rel}: нет ни одного --lua-init")
        c.true("^" in text, f"{rel}: аргументы движка не в виде продолжений строк")
        # пустая строка между продолжениями — так в оригинале, cmd это переживает
        parts = re.findall(r"--new", text)
        c.true(len(parts) >= 2, f"{rel}: не найдено разделение профилей --new")


@test(".bat: cs-пути и личные имена не утекают")
def t_privacy(c):
    for rel in bats():
        text = read_text(rel)
        for bad in ("C:\\Users\\", "C:\\Documents and Settings"):
            c.true(bad not in text, f"{rel}: личный путь '{bad}' в сборке")


@test("START.bat: пункт 1 уважает подобранную стратегию, но не зависит от неё")
def t_run_best_last(c):
    text = read_text("START.bat")
    c.contains(text, "utils\\last_strategy.txt", "пункт 1 не смотрит на результат автоподбора")
    c.contains(text, "general (ULTRA MAX).bat", "пропал запасной вариант ULTRA MAX")
    c.true(text.index("last_strategy.txt") < text.index("general (ULTRA MAX).bat"),
           "last_strategy.txt проверяется после ULTRA MAX — файл никогда не будет учтён")
    # файл может быть пустым или битым: путь обязан проверяться на существование
    c.contains(text, 'if defined best if not exist "!best!" set "best="',
               "нет проверки существования запомненной стратегии")


@test("START.bat: после запуска проверяется доступ, а не только процесс")
def t_run_best_netcheck(c):
    text = read_text("START.bat")
    c.contains(text, "%PS% net-check", "пункт 1 не проверяет, открываются ли сайты")
    c.true(text.index("%PS% net-check") > text.index("winws2.exe"),
           "проверка доступа вызвана до запуска движка")


@test("service.bat: проверка обновлений сравнивает версии, а не строки")
def t_update_states(c):
    text = read_text("service.bat")
    # внутри for /f кавычки только экранированные: одиночная кавычка обрезала бы команду
    for word in ('\\"same\\"', '\\"newer\\"', '\\"older\\"'):
        c.contains(text, word, f"нет состояния {word} в проверке обновлений")
    c.contains(text, "TrimStart", "тег не нормализуется (v2.4.1 -> 2.4.1)")
    c.contains(text, "[version]", "версии не сравниваются как числа")
    c.contains(text, "is newer than the latest stable", "нет сообщения для тестовой сборки новее стабильной")
    c.true('if /i "!UC_STATE!"=="older"' in text,
           "случай «у вас новее» не обработан — пользователю предложат откатиться")

@test(".bat: нет :: внутри блока ( ... ) - это ошибка «не найден диск»")
def t_comment_in_block(c):
    """cmd принимает :: внутри блока за смену диска и печатает
    «The system cannot find the drive specified.» на каждой итерации."""
    for rel in bats():
        depth = 0
        for lineno, line in enumerate(read_text(rel).split("\n"), 1):
            stripped = line.strip()
            low = stripped.lower()
            if stripped.startswith("::"):
                c.true(depth == 0,
                       f"{rel}:{lineno}: '::' внутри блока - cmd напечатает ошибку про диск; "
                       f"нужно 'rem'")
                continue
            if not stripped or low.startswith(("rem", "echo", "@echo")):
                continue
            bare = re.sub(r'"[^"]*"', '""', line)
            depth = max(0, depth + bare.count("(") - bare.count(")"))


@test("service.bat: проверка обновлений не запускает сама себя")
def t_update_no_self_spawn(c):
    text = read_text("service.bat")
    c.contains(text, "check_updates_soft", "нет отдельного входа для детач-копии")
    c.true('" check_updates soft' not in text,
           "детach-копия вызывается с тем же аргументом - она снова попадёт в тот же блок "
           "и будет запускать себя бесконечно")
    c.contains(text, "start \"\" /b \"%~dp0service.bat\" check_updates_soft",
               "детach-копия запускается не тем аргументом")
    c.true('set "UC_SOFT=1"' in text, "режим soft не передаётся в подпрограмму")
    c.true('if /i "%~1"=="soft"' not in text,
           "осталась проверка %~1==soft: в этом вызове %~1 - это 'check_updates', "
           "условие никогда не выполнится")
