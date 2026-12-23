"""Документация: HTML, README, CHANGELOG и текст релиза должны совпадать со сборкой."""
import os
import re
from html.parser import HTMLParser

from harness import ROOT, p, read_text, shipped, test

VERSION_RE = re.compile(r"\b(\d+\.\d+\.\d+)\b")


def current_version():
    m = re.search(r'set "LOCAL_VERSION=(\d+\.\d+\.\d+)"', read_text("service.bat"))
    return m.group(1) if m else ""


class Balance(HTMLParser):
    VOID = {"area", "base", "br", "col", "embed", "hr", "img", "input", "link",
            "meta", "param", "source", "track", "wbr"}

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.stack, self.errors, self.links, self.ids = [], [], [], set()
        self.tags = 0

    def handle_starttag(self, tag, attrs):
        self.tags += 1
        d = dict(attrs)
        if "id" in d:
            self.ids.add(d["id"])
        if tag == "a" and d.get("href"):
            self.links.append(d["href"])
        if tag in ("img", "script", "link") and (d.get("src") or d.get("href")):
            self.links.append(d.get("src") or d.get("href"))
        if tag not in self.VOID:
            self.stack.append((tag, self.getpos()[0]))

    def handle_endtag(self, tag):
        if tag in self.VOID:
            return
        if not self.stack:
            self.errors.append(f"строка {self.getpos()[0]}: закрывающий </{tag}> без открывающего")
            return
        open_tag, line = self.stack.pop()
        if open_tag != tag:
            self.errors.append(f"строка {self.getpos()[0]}: </{tag}> закрывает <{open_tag}> (строка {line})")


@test("HTML: теги закрыты, кодировка объявлена")
def t_html(c):
    for rel in [f for f in shipped() if f.lower().endswith(".html")]:
        text = read_text(rel)
        c.true(re.search(r'(?i)<meta[^>]+charset=["\']?utf-8', text),
               f"{rel}: нет <meta charset=utf-8> — кириллица превратится в кракозябры")
        parser = Balance()
        parser.feed(text)
        parser.close()
        for err in parser.errors[:5]:
            c.fail(f"{rel}: {err}")
        for tag, line in parser.stack:
            c.fail(f"{rel}: не закрыт <{tag}> (строка {line})")
        c.true(parser.tags > 20, f"{rel}: подозрительно пустой документ")


@test("HTML: внутренние ссылки и картинки существуют")
def t_html_links(c):
    for rel in [f for f in shipped() if f.lower().endswith(".html")]:
        parser = Balance()
        parser.feed(read_text(rel))
        folder = os.path.dirname(rel)
        for link in parser.links:
            if link.startswith(("http://", "https://", "mailto:", "#", "data:")):
                if link.startswith("#") and link[1:] and link[1:] not in parser.ids:
                    c.fail(f"{rel}: якорь {link} никуда не ведёт")
                continue
            target = link.split("#")[0]
            if not target:
                continue
            full = os.path.normpath(os.path.join(folder, target.replace("\\", "/")))
            c.true(os.path.exists(p(full)), f"{rel}: ссылка '{link}' никуда не ведёт")


@test("README: локальные ссылки живые, версия актуальная")
def t_readme(c):
    version = current_version()
    text = read_text("README.md")
    c.contains(text, version, f"README.md: нет версии {version}")
    for link in re.findall(r"\]\(([^)]+)\)", text):
        if link.startswith(("http://", "https://", "#", "mailto:", "../")):
            continue  # ссылки вида ../../releases/latest работают на GitHub, не в архиве
        target = link.split("#")[0]
        c.true(os.path.exists(p(target)), f"README.md: ссылка '{link}' никуда не ведёт")
    c.true("C:\\zapret" in text, "README.md: не сказано, куда распаковывать")


@test("CHANGELOG: разделы по версиям идут по убыванию")
def t_changelog(c):
    text = read_text("CHANGELOG.md")
    version = current_version()
    heads = re.findall(r"(?m)^## (\d+\.\d+\.\d+) — (\d{4}-\d{2}-\d{2})", text)
    c.true(heads, "CHANGELOG.md: нет разделов вида '## X.Y.Z — дата'")
    c.eq(heads[0][0] if heads else "", version, "CHANGELOG.md: верхний раздел не про текущую версию")

    def key(v):
        return tuple(int(x) for x in v.split("."))

    for (a, da), (b, db) in zip(heads, heads[1:]):
        c.true(key(a) > key(b), f"CHANGELOG.md: {a} стоит выше {b}")
        c.true(da >= db, f"CHANGELOG.md: дата {da} раньше {db} при версии ниже")


@test("текст релиза: подстановки и числа совпадают со сборкой")
def t_release_notes(c):
    text = read_text(".github/release-notes.md")
    known = {"{{VERSION}}", "{{TAG}}", "{{SIZE}}", "{{SIZE_MB}}", "{{SHA256}}", "{{ZIP}}",
             "{{FILES}}", "{{DATE}}", "{{MANIFEST_FILES}}"}
    found = set(re.findall(r"\{\{[A-Z_]+\}\}", text))
    c.eq(sorted(found - known), [], "release-notes.md: неизвестные подстановки")

    files = shipped()
    real = {
        "bat": sum(1 for f in files if f.lower().endswith(".bat")),
        "ps1": sum(1 for f in files if f.lower().endswith(".ps1")),
        "lnk": sum(1 for f in files if f.lower().endswith(".lnk")),
        "ico": sum(1 for f in files if f.lower().endswith(".ico")),
    }
    patterns = {
        "bat": r"(\d+)\s+`?\.bat`?(?![\w-])",
        "ps1": r"(\d+)\s+PowerShell-скрипт",
        "lnk": r"(\d+)\s+ярлык",
        "ico": r"(\d+)\s+икон",
    }
    for key, pattern in patterns.items():
        for match in re.finditer(pattern, text):
            got = int(match.group(1))
            c.eq(got, real[key], f"release-notes.md: написано {got}, в сборке {real[key]} ({key})")
    # Отдельного обхода Telegram в сборке нет: не должно быть ни файла, ни стратегии
    for word in ("TELEGRAM).bat", "Telegram-стратег", "обход Telegram"):
        c.true(word not in text, f"release-notes.md: упоминание убранного обхода Telegram ({word})")
    c.true("C:\\zapret" in text, "release-notes.md: не сказано, куда распаковывать")


@test("документы: лицензии и дисклеймер на месте")
def t_licenses(c):
    lic = read_text("licenses/zapret-LICENSE.txt") + read_text("licenses/WinDivert-LICENSE.txt")
    c.true("MIT" in lic or "GNU" in lic or "GPL" in lic, "в licenses/ нет текста лицензии")
    c.true(len(read_text("licenses/README.md")) > 100, "licenses/README.md пустой")
    dis = read_text("DISCLAIMER.md").lower()
    for word in ("не связан", "официальн"):
        c.true(word in dis, f"DISCLAIMER.md: нет формулировки про '{word}'")


@test("тексты: никаких личных имён и путей")
def t_personal(c):
    for rel in [f for f in shipped() if f.lower().endswith((".md", ".html", ".txt"))]:
        text = read_text(rel)
        c.true("C:\\Users\\" not in text, f"{rel}: путь пользователя Windows")
        for bad in ("@gmail.com", "t.me/", "vk.com/"):
            c.true(bad not in text.lower(), f"{rel}: личный контакт {bad}")
