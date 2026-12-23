"""Релизный конвейер: манифест, архив, workflow, версии."""
import hashlib
import io
import json
import os
import re
import subprocess
import zipfile

from harness import ROOT, SkipTest, p, read_bytes, read_text, shipped, test


def node_json(script, *args):
    out = subprocess.run(["node", "-e", script, *args], capture_output=True, text=True, timeout=120)
    if out.returncode != 0:
        return None, out.stderr[:400]
    return json.loads(out.stdout), ""


@test("манифест: покрывает ровно файлы сборки")
def t_manifest(c):
    lines = [l for l in read_text("SHA256SUM.txt").split("\n") if l.strip()]
    listed, dupes = {}, []
    for line in lines:
        m = re.match(r"^([0-9a-f]{64})  (.+)$", line.rstrip("\r"))
        if not m:
            c.fail(f"SHA256SUM.txt: неверная строка '{line[:60]}'")
            continue
        name = m.group(2)
        if name in listed:
            dupes.append(name)
        listed[name] = m.group(1)
    c.eq(dupes, [], "SHA256SUM.txt: повторяющиеся записи")
    files = [f for f in shipped() if f != "SHA256SUM.txt"]
    c.eq(sorted(set(files) - set(listed)), [], "SHA256SUM.txt: файлы не учтены")
    c.eq(sorted(set(listed) - set(files)), [], "SHA256SUM.txt: записи о несуществующих файлах")
    c.eq(list(listed), sorted(listed, key=str.casefold), "SHA256SUM.txt: записи не отсортированы")
    for name, digest in listed.items():
        actual = hashlib.sha256(read_bytes(name)).hexdigest()
        if actual != digest:
            c.fail(f"SHA256SUM.txt: сумма не совпала — {name}")
    c.true(b"\r\n" not in read_bytes("SHA256SUM.txt"),
           "SHA256SUM.txt: CRLF — на Linux/macOS 'sha256sum -c' споткнётся об \\r")


@test("архив: собирается детерминированно и без лишнего")
def t_zip(c):
    files = shipped()
    stamp = subprocess.run(["git", "log", "-1", "--format=%cI"], cwd=ROOT,
                           capture_output=True, text=True).stdout.strip()
    date = tuple(int(x) for x in re.match(r"(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})", stamp).groups())

    def build():
        buf = io.BytesIO()
        with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
            for rel in files:
                info = zipfile.ZipInfo(rel, date_time=date)
                info.compress_type = zipfile.ZIP_DEFLATED
                info.external_attr = 0
                zf.writestr(info, read_bytes(rel))
        return buf.getvalue()

    first, second = build(), build()
    c.eq(len(first), len(second), "архив собирается по-разному от запуска к запуску")
    with zipfile.ZipFile(io.BytesIO(first)) as zf:
        names = zf.namelist()
        c.eq(len(names), len(files), "файлов в архиве не столько, сколько в сборке")
        c.eq(sorted(names), sorted(files), "состав архива не совпадает с git ls-files")
        bad = [n for n in names if n.startswith("/") or "\\" in n or ".." in n.split("/")]
        c.eq(bad, [], "в архиве кривые имена записей")
        c.eq([n for n in names if n.startswith(".github/")], [], "в архив попал .github")
        c.eq([n for n in names if n.startswith("release/")], [], "в архив попала папка release")
        c.true("SHA256SUM.txt" in names, "в архиве нет SHA256SUM.txt")
        c.true("START.bat" in names, "в архиве нет START.bat в корне (вложенная папка?)")
        for name in names:
            if not name.isascii():
                info = zf.getinfo(name)
                c.true(info.flag_bits & 0x800,
                       f"{name}: не выставлен флаг UTF-8 — Windows распакует имя кракозябрами")
        broken = zf.testzip()
        c.eq(broken, None, "архив повреждён")
    c.true(len(first) < 12 * 1024 * 1024, f"архив {len(first)} байт — распух")


def load_workflows(files):
    """PyYAML, а если его нет — js-yaml через node. Второй путь только для локальных прогонов."""
    try:
        import yaml  # noqa: PLC0415
    except ImportError:
        script = ("const yaml=require(process.argv[1]);const fs=require('fs');"
                  "const out={};"
                  "for (const f of process.argv.slice(2)) { try { out[f]=yaml.load(fs.readFileSync(f,'utf8')); }"
                  " catch(e) { out[f]={ERROR:String(e.message)}; } }"
                  "console.log(JSON.stringify(out));")
        path = os.path.join(os.environ.get("YAML_DIR", "/tmp/jslibs"), "node_modules", "js-yaml")
        data, err = node_json(script, path, *[p(f) for f in files])
        if data is None:
            raise SkipTest(f"нет ни PyYAML (pip), ни js-yaml (npm): {err}") from None
        return {os.path.relpath(k, ROOT).replace(os.sep, "/"): v for k, v in data.items()}
    result = {}
    for rel in files:
        try:
            result[rel] = yaml.safe_load(read_text(rel))
        except Exception as exc:  # noqa: BLE001 — любая ошибка разбора и есть находка
            result[rel] = {"ERROR": str(exc)}
    return result


@test("workflow: YAML разбирается и шаги на месте")
def t_workflows(c):
    files = [f for f in subprocess.run(["git", "ls-files", ".github/workflows"], cwd=ROOT,
                                      capture_output=True, text=True).stdout.split("\n") if f.strip()]
    c.true(len(files) >= 2, f"workflow-файлов найдено {len(files)}")
    data = load_workflows(files)
    for rel, doc in data.items():
        c.true(isinstance(doc, dict) and "ERROR" not in doc, f"{rel}: YAML не разбирается — {doc}")
        if not isinstance(doc, dict) or "ERROR" in doc:
            continue
        c.true("jobs" in doc, f"{rel}: нет секции jobs")
        for job, body in (doc.get("jobs") or {}).items():
            c.true("steps" in body, f"{rel}: в job {job} нет steps")
            for step in body.get("steps", []):
                if "uses" not in step:
                    c.true("run" in step, f"{rel}: шаг '{step.get('name')}' без run/uses")
                c.true("name" in step, f"{rel}: у шага без имени не видно, что упало")
                if step.get("shell") == "pwsh":
                    code = step.get("run", "")
                    c.eq(code.count("{"), code.count("}"), f"{rel}: в шаге '{step.get('name')}' не сходятся скобки")


@test("workflow: релиз не перебивает Latest, пока идёт обкатка")
def t_prerelease_flag(c):
    text = read_text(".github/workflows/release.yml")
    c.true(re.search(r"(?m)^env:\s*$", text) and "PRERELEASE:" in text,
           "release.yml: нет флага PRERELEASE в env")
    # Пока сборка не подтверждена пользователем, она обязана оставаться предварительной:
    # релиз, помеченный как основной, уводит Latest со стабильной версии.
    c.true(re.search(r"(?m)^\s*PRERELEASE:\s*'true'", text),
           "release.yml: PRERELEASE не 'true' — предварительная сборка станет основной")
    c.true("--prerelease" in text and "--latest=false" in text,
           "release.yml: предварительный релиз не помечается как prerelease")
    c.true(re.search(r"if \(\$env:PRERELEASE -eq 'true'\)", text),
           "release.yml: флаг PRERELEASE не используется в шаге публикации")
    body = text.split("Публикую $env:TAG как основной", 1)
    c.true(len(body) == 2 and "--latest" in body[1].split("2>&1")[0],
           "release.yml: --latest должен остаться только в ветке стабильного релиза")


@test("workflow: берёт аудит и текст из тега, а не с main")
def t_workflow_paths(c):
    text = read_text(".github/workflows/release.yml")
    c.contains(text, "src/.github/scripts/audit.py", "release.yml: аудит должен браться из src/")
    c.contains(text, "src/.github/release-notes.md", "release.yml: текст релиза должен браться из src/")
    for rel in (".github/scripts/audit.py", ".github/release-notes.md"):
        c.true(os.path.exists(p(rel)), f"нет файла {rel}")
    audit = read_text(".github/workflows/audit.yml")
    c.contains(audit, "run_tests.py", "audit.yml: полный прогон тестов не подключён к CI")


@test("версия: одна на всю сборку")
def t_version(c):
    version = re.search(r'set "LOCAL_VERSION=(\d+\.\d+\.\d+)"', read_text("service.bat")).group(1)
    c.true(re.match(r"^\d+\.\d+\.\d+$", version), f"service.bat: странная версия {version}")
    consumers = {
        "START.bat": [f"ZAPRET ULTRA {version}"],
        "utils/gui.ps1": [f"ZAPRET ULTRA {version}"],
        "docs/ИНСТРУКЦИЯ.html": [version],
        "README.md": [version],
    }
    for rel, needles in consumers.items():
        text = read_text(rel)
        for needle in needles:
            c.contains(text, needle, f"{rel}: нет строки '{needle}'")
    # Версии в тексте для пользователя (заголовок, панель, титул окна) должны совпадать.
    # Исторические упоминания в комментариях и CHANGELOG — это нормально.
    shown = re.compile(r"(?:ZAPRET ULTRA|zapret-ultra[ _-]|верс\w*\s+)(\d+\.\d+\.\d+)", re.I)
    for rel in [f for f in shipped()
                if f.lower().endswith((".bat", ".ps1", ".md", ".html", ".txt")) and f != "CHANGELOG.md"]:
        text = read_text(rel)
        for found in shown.findall(text):
            c.eq(found, version, f"{rel}: в тексте версия {found}, а в сборке {version}")
