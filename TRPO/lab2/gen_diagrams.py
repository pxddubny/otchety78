#!/usr/bin/env python3
"""Диаграммы баз данных ЗПОК. ERD и IDEF1X строятся из DDL, DFD описаны данными ниже.

  python3 gen_diagrams.py        (нужен graphviz: команда `dot` в PATH)

Итог в diagrams/ -- шесть основных картинок (PNG и SVG):
  server-dfd, server-erd, server-idef1x   серверная БД (schema.sql, PostgreSQL)
  client-dfd, client-erd, client-idef1x   локальная БД клиента (client/schema_client.sql, SQLite)
В diagrams/code/ -- те же схемы в виде кода для онлайн-сервисов (редактируемые):
  *-erd.dbml (dbdiagram.io), *-idef1x.puml (PlantUML), *-dfd.mmd (Mermaid).
В diagrams/parts/ -- те же ERD и IDEF1X серверной БД, разбитые по группам таблиц
(для печати в отчёте, если общая схема мелковата).

Перед построением схема проверяется: цели внешних ключей существуют и являются
PK или UNIQUE, типы столбцов в связях совпадают.
"""
import pathlib
import re
import shutil
import subprocess
import sys

HERE = pathlib.Path(__file__).parent
OUT = HERE / "diagrams"
PARTS = OUT / "parts"
CODE = OUT / "code"
FONT = "DejaVu Sans"


# ============================================================================
# Разбор DDL (PostgreSQL и SQLite)
# ============================================================================
class Table:
    def __init__(self, name):
        self.name = name
        self.cols = {}      # имя -> {"type", "not_null"}
        self.pk = []
        self.uniques = []
        self.fks = []       # {"name", "cols", "ref", "ref_cols"}

    def nullable(self, col):
        return not (self.cols[col]["not_null"] or col in self.pk)


def strip_comments(sql):
    sql = re.sub(r"/\*.*?\*/", "", sql, flags=re.S)
    return re.sub(r"--[^\n]*", "", sql)


def balanced(text, start):
    depth, quote = 0, False
    for i in range(start, len(text)):
        ch = text[i]
        if ch == "'":
            quote = not quote
        elif not quote:
            if ch == "(":
                depth += 1
            elif ch == ")":
                depth -= 1
                if depth == 0:
                    return i
    raise ValueError("не закрыта скобка")


def split_top(body):
    parts, depth, quote, cur = [], 0, False, []
    for ch in body:
        if ch == "'":
            quote = not quote
        if not quote:
            if ch == "(":
                depth += 1
            elif ch == ")":
                depth -= 1
            elif ch == "," and depth == 0:
                parts.append("".join(cur).strip())
                cur = []
                continue
        cur.append(ch)
    if "".join(cur).strip():
        parts.append("".join(cur).strip())
    return parts


def cols_of(text):
    return [c.strip() for c in text.split(",") if c.strip()]


FK_RE = re.compile(r"FOREIGN\s+KEY\s*\(([^)]*)\)\s*REFERENCES\s+(\w+)\s*\(([^)]*)\)", re.I)


def parse(sql):
    sql = strip_comments(sql)
    tables = {}
    for m in re.finditer(r"CREATE\s+TABLE\s+(\w+)\s*\(", sql, re.I):
        t = Table(m.group(1))
        end = balanced(sql, m.end() - 1)
        for item in split_top(sql[m.end():end]):
            cm = re.match(r"CONSTRAINT\s+(\w+)\s+(.*)", item, re.I | re.S)
            cname, rest = (cm.group(1), cm.group(2)) if cm else (None, item)
            up = rest.upper()
            if up.startswith("PRIMARY KEY"):
                t.pk = cols_of(re.search(r"\(([^)]*)\)", rest).group(1))
            elif up.startswith("UNIQUE"):
                t.uniques.append(cols_of(re.search(r"\(([^)]*)\)", rest).group(1)))
            elif up.startswith("FOREIGN KEY"):
                f = FK_RE.search(rest)
                t.fks.append({"name": cname, "cols": cols_of(f.group(1)),
                              "ref": f.group(2), "ref_cols": cols_of(f.group(3))})
            elif up.startswith("CHECK"):
                pass
            else:
                name, tail = rest.split(None, 1)
                tm = re.match(r"(\w+(?:\s*\([^)]*\))?(?:\[\])?)", tail)
                tail_up = tail.upper()
                if "PRIMARY KEY" in tail_up:
                    t.pk = [name]
                t.cols[name] = {
                    "type": tm.group(1).replace(" ", ""),
                    "not_null": ("NOT NULL" in tail_up or "GENERATED" in tail_up
                                 or "PRIMARY KEY" in tail_up),
                }
        tables[t.name] = t
    for m in re.finditer(r"ALTER\s+TABLE\s+(\w+)\s+ADD\s+CONSTRAINT\s+(\w+)\s+(FOREIGN\s+KEY[^;]*);",
                         sql, re.I | re.S):
        f = FK_RE.search(m.group(3))
        tables[m.group(1)].fks.append({"name": m.group(2), "cols": cols_of(f.group(1)),
                                       "ref": f.group(2), "ref_cols": cols_of(f.group(3))})
    return tables


def validate(tables):
    errors = []
    for t in tables.values():
        if not t.pk:
            errors.append(f"{t.name}: нет первичного ключа")
        for c in t.pk:
            if c not in t.cols:
                errors.append(f"{t.name}: PK содержит неизвестный столбец {c}")
        for f in t.fks:
            ref = tables.get(f["ref"])
            if ref is None:
                errors.append(f"{t.name}.{f['name']}: нет таблицы {f['ref']}")
                continue
            if len(f["cols"]) != len(f["ref_cols"]):
                errors.append(f"{t.name}.{f['name']}: разное число столбцов")
                continue
            if set(f["ref_cols"]) != set(ref.pk) and not any(
                    set(f["ref_cols"]) == set(u) for u in ref.uniques):
                errors.append(f"{t.name}.{f['name']}: {f['ref']}({', '.join(f['ref_cols'])}) "
                              f"не PK и не UNIQUE")
            for lc, rc in zip(f["cols"], f["ref_cols"]):
                if lc not in t.cols or rc not in ref.cols:
                    errors.append(f"{t.name}.{f['name']}: неизвестный столбец {lc}/{rc}")
                elif t.cols[lc]["type"].upper() != ref.cols[rc]["type"].upper():
                    errors.append(f"{t.name}.{f['name']}: тип {t.cols[lc]['type']} "
                                  f"≠ {ref.cols[rc]['type']} ({f['ref']}.{rc})")
    return errors


def fts_table():
    """Виртуальная таблица FTS5 клиента: в DDL это CREATE VIRTUAL TABLE, добавляем вручную."""
    t = Table("messages_fts")
    t.cols = {"rowid": {"type": "INTEGER", "not_null": True},
              "body": {"type": "TEXT", "not_null": False}}
    t.pk = ["rowid"]
    t.fks = [{"name": "fts_content", "cols": ["rowid"], "ref": "messages", "ref_cols": ["local_id"]}]
    return t


# ============================================================================
# Свойства связей
# ============================================================================
def is_optional(t, fk):
    return any(t.nullable(c) for c in fk["cols"])


def is_identifying(t, fk):
    return all(c in t.pk for c in fk["cols"]) and fk["ref"] != t.name


def is_one_to_one(t, fk):
    s = set(fk["cols"])
    return s == set(t.pk) or any(s == set(u) for u in t.uniques)


def is_dependent(t):
    return any(is_identifying(t, f) for f in t.fks)


def stubs_for(tables, names):
    out = []
    for n in names:
        for f in tables[n].fks:
            if f["ref"] not in names and f["ref"] not in out:
                out.append(f["ref"])
    return out


def esc(s):
    return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


def clusters(groups, node_fmt):
    L = []
    for i, (g, names) in enumerate(groups.items()):
        L.append(f'  subgraph "cluster_{i}" {{ label="{g}"; labeljust=l; style="rounded,dashed"; '
                 f'color="#a9b4c0"; fontname="{FONT}"; fontsize=13; fontcolor="#44515f"; margin=16;')
        for n in names:
            L.append("    " + node_fmt(n))
        L.append("  }")
    return L


# ============================================================================
# ERD: физическая модель, стиль «dbdiagram», «воронья лапка»
# ============================================================================
def erd_node(t, stub=False):
    fk_cols = {c for f in t.fks for c in f["cols"]}
    uq_cols = {u[0] for u in t.uniques if len(u) == 1}
    names = t.pk if stub else list(t.cols)
    rows = []
    for c in names:
        pk = c in t.pk
        marks = (["PK"] if pk else []) + (["FK"] if c in fk_cols and not stub else []) \
            + (["UQ"] if c in uq_cols and not pk else [])
        tag = (f' <FONT COLOR="#8aa0b5" POINT-SIZE="8">{",".join(marks)}</FONT>' if marks else "")
        nn = ('<FONT COLOR="#b4b4b4" POINT-SIZE="8">NN</FONT>'
              if (not t.nullable(c) and not pk) else " ")
        rows.append(f'<TR><TD ALIGN="LEFT">{"<B>" + c + "</B>" if pk else c}{tag}</TD>'
                    f'<TD ALIGN="RIGHT"><FONT COLOR="#555555" POINT-SIZE="8">{esc(t.cols[c]["type"])}</FONT></TD>'
                    f'<TD>{nn}</TD></TR>')
    head = "#8798ab" if stub else "#336699"
    style = "DASHED" if stub else "SOLID"
    return (f'<<TABLE BORDER="1" COLOR="#b8c4d0" STYLE="{style}" CELLBORDER="0" CELLSPACING="0" '
            f'CELLPADDING="3" BGCOLOR="#fafafa">'
            f'<TR><TD COLSPAN="3" BGCOLOR="{head}" ALIGN="LEFT"><FONT COLOR="white"><B>{t.name}</B></FONT></TD></TR>'
            + "".join(rows) + "</TABLE>>")


def erd_dot(tables, names, title, groups=None, labels=True, fs=10, rankdir="LR", splines="spline"):
    L = ["digraph ERD {",
         f"  rankdir={rankdir}; dpi=130; bgcolor=white; splines={splines}; nodesep=0.35; ranksep=1.0; pad=0.3;",
         f'  node [shape=plaintext, fontname="{FONT}", fontsize={fs}];',
         f'  edge [color="#8a97a5", dir=both, arrowsize=0.7, fontname="{FONT}", fontsize=7, fontcolor="#555555"];',
         f'  label="ERD (физическая модель): {title}\\n'
         f'PK – первичный ключ, FK – внешний, UQ – уникальный, NN – NOT NULL; '
         f'кружок у «лапки» – необязательная связь"; labelloc=t; fontsize=14;']
    if groups:
        L += clusters(groups, lambda n: f'"{n}" [label={erd_node(tables[n])}];')
    else:
        for n in names:
            L.append(f'  "{n}" [label={erd_node(tables[n])}];')
    for n in stubs_for(tables, names):
        L.append(f'  "{n}" [label={erd_node(tables[n], True)}];')
    for n in names:
        t = tables[n]
        for f in t.fks:
            tail = "teeodot" if is_optional(t, f) else "teetee"
            head = "teeodot" if is_one_to_one(t, f) else "crowodot"
            style = "dashed" if f["name"] == "fk_chats_current_key" else "solid"
            lab = f', label=" {", ".join(f["cols"])} "' if labels else ""
            L.append(f'  "{f["ref"]}" -> "{n}" [arrowtail={tail}, arrowhead={head}, style={style}{lab}];')
    L.append("}")
    return "\n".join(L)


# ============================================================================
# IDEF1X: логическая модель
# ============================================================================
def idef_node(t, stub=False):
    fk_cols = {c for f in t.fks for c in f["cols"]}
    ak = {}
    for i, u in enumerate(t.uniques, 1):
        for c in u:
            ak.setdefault(c, []).append(f"AK{i}")

    def label(c):
        tags = (["FK"] if c in fk_cols and not stub else []) + ak.get(c, [])
        return c + (f" ({','.join(tags)})" if tags else "")

    pk_rows = "".join(f'<TR><TD ALIGN="LEFT">{label(c)}</TD></TR>' for c in t.pk)
    rest = [c for c in t.cols if c not in t.pk]
    rest_rows = "" if stub else "".join(f'<TR><TD ALIGN="LEFT">{label(c)}</TD></TR>' for c in rest)
    style = ("ROUNDED," if is_dependent(t) else "") + ("DASHED" if stub else "SOLID")
    inner = (f'<TABLE BORDER="1" STYLE="{style}" CELLBORDER="0" CELLSPACING="0" CELLPADDING="2">'
             f'{pk_rows}{"<HR/>" + rest_rows if rest_rows else ""}</TABLE>')
    return ('<<TABLE BORDER="0" CELLBORDER="0" CELLSPACING="0" CELLPADDING="0">'
            f'<TR><TD ALIGN="LEFT"><B>{t.name}</B></TD></TR><TR><TD>{inner}</TD></TR></TABLE>>')


def idef_dot(tables, names, title, groups=None, labels=True, fs=10, rankdir="LR", splines="spline"):
    L = ["digraph IDEF1X {",
         f"  rankdir={rankdir}; dpi=130; bgcolor=white; splines={splines}; nodesep=0.3; ranksep=1.0; pad=0.3;",
         f'  node [shape=plaintext, fontname="{FONT}", fontsize={fs}];',
         f'  edge [color="#333333", fontname="{FONT}", fontsize=7, arrowsize=0.6];',
         f'  label="IDEF1X (логическая модель): {title}\\n'
         f'сплошная линия – идентифицирующая связь, штриховая – неидентифицирующая, '
         f'ромб – необязательная; скруглённые углы – зависимая сущность; AK – альтернативный ключ"; '
         f'labelloc=t; fontsize=14;']
    if groups:
        L += clusters(groups, lambda n: f'"{n}" [label={idef_node(tables[n])}];')
    else:
        for n in names:
            L.append(f'  "{n}" [label={idef_node(tables[n])}];')
    for n in stubs_for(tables, names):
        L.append(f'  "{n}" [label={idef_node(tables[n], True)}];')
    for n in names:
        t = tables[n]
        for f in t.fks:
            ident = is_identifying(t, f)
            tail = "odiamond" if (is_optional(t, f) and not ident) else "none"
            lab = ", ".join(f["cols"]) + (" (1:1)" if is_one_to_one(t, f) else "")
            lab = f', label=" {lab} "' if labels else ""
            L.append(f'  "{f["ref"]}" -> "{n}" [dir=both, arrowtail={tail}, arrowhead=dot, '
                     f'style={"solid" if ident else "dashed"}{lab}];')
    L.append("}")
    return "\n".join(L)


# ============================================================================
# DFD: цвета и формы как в образце (внешние сущности, сервисы-процессы, хранилища)
# ============================================================================
def dfd_dot(spec):
    def lab(text):
        return "<br/>".join(esc(x) for x in text.split("\n")).replace("<br/>", "<BR/>")

    L = ["digraph DFD {",
         "  rankdir=LR; dpi=130; bgcolor=white; splines=spline; nodesep=0.3; ranksep=1.4; pad=0.3;",
         f'  node [fontname="{FONT}", fontsize=11, margin="0.14,0.08"];',
         f'  edge [color="#333333", arrowsize=0.8, fontname="{FONT}", fontsize=9];',
         f'  label="{spec["title"]}"; labelloc=t; fontsize=15;']
    kinds = {}
    for rank in spec["ranks"]:
        L.append("  { rank=same;")
        for nid in rank:
            for kind in ("entities", "processes", "stores"):
                if nid in spec[kind]:
                    kinds[nid] = kind
                    text = lab(spec[kind][nid])
                    if kind == "entities":
                        L.append(f'    {nid} [label=<{text}>, shape=box, style=filled, '
                                 f'fillcolor="#E1F5FE", color="#0288D1", penwidth=1.8];')
                    elif kind == "processes":
                        L.append(f'    {nid} [label=<{text}>, shape=box, style=filled, '
                                 f'fillcolor="#FFF3E0", color="#EF6C00", penwidth=1.8];')
                    else:
                        L.append(f'    {nid} [label=<{text}>, shape=cylinder, style=filled, '
                                 f'fillcolor="#E8F5E9", color="#2E7D32", penwidth=1.8];')
        L.append("  }")
    for src, dst, text in spec["flows"]:
        both = text.startswith("<>")
        text = text[2:] if both else text
        html = ('<<TABLE BORDER="0" CELLBORDER="0" CELLSPACING="0" CELLPADDING="2" BGCOLOR="#F2F2F2">'
                f'<TR><TD>{lab(text)}</TD></TR></TABLE>>')
        extra = ", dir=both" if both else ""
        L.append(f'  {src} -> {dst} [label={html}{extra}];')
    L.append("}")
    return "\n".join(L)


SERVER_DFD = {
    "title": "DFD уровня 1: серверная часть ЗПОК – подсистемы, хранилища D1–D9 и потоки данных",
    "entities": {
        "E1": "Сотрудник\n(клиент Wails)",
        "E2": "Администратор\n(панель)",
        "E3": "Держатель\nаварийного доступа",
    },
    "processes": {
        "P1": "1  Аутентификация\nи авторизация",
        "P2": "2  Обмен\nсообщениями",
        "P3": "3  Управление\nчатами",
        "P6": "6  Администрирование",
        "P4": "4  Уведомления",
        "P5": "5  Защита информации\nи журналирование",
    },
    "stores": {
        "D1": "D1 – Пользователи, роли,\nбелый список IP, политика",
        "D2": "D2 – Приглашения, заявки,\nподтверждения",
        "D3": "D3 – Устройства, сессии,\nрезервные ключи, вход",
        "D4": "D4 – Чаты, участники",
        "D5": "D5 – Версии ключей чата\nи конверты",
        "D6": "D6 – Сообщения, вложения,\nотметки доставки, реакции",
        "D7": "D7 – Уведомления",
        "D8": "D8 – Журнал действий,\nтехнические события",
        "D9": "D9 – Файловое хранилище\n(шифртекст вложений)",
    },
    "ranks": [["E1", "E2", "E3"], ["P1", "P2", "P3", "P6"], ["P4", "P5"],
              ["D1", "D2", "D3", "D4", "D5", "D6", "D7", "D8", "D9"]],
    "flows": [
        ("E1", "P1", "заявка, логин, пароль,\nподпись запроса, заявка на перенос"),
        ("P1", "E1", "запрос подтверждения,\nтокен сессии"),
        ("P1", "D2", "заявка на регистрацию"),
        ("P1", "D1", "учётная запись, роль,\nпредел, белый список"),
        ("P1", "D3", "устройство, сессия,\nпопытка входа"),
        ("P1", "P4", "сведения о новой заявке"),
        ("P1", "P5", "событие входа"),
        ("E1", "P2", "шифртекст, подпись,\nвложение"),
        ("P2", "E1", "история (шифртекст),\nвложение"),
        ("P2", "D6", "запись сообщения,\nотметки доставки, реакции"),
        ("P2", "D4", "проверка прав\nучастника"),
        ("P2", "D5", "проверка версии\nключа"),
        ("P2", "D9", "шифртекст файла"),
        ("P2", "P4", "сведения о новом сообщении"),
        ("P2", "P5", "событие отправки"),
        ("E1", "P3", "создание чата, состав,\nправа участников"),
        ("E1", "P3", "поиск пользователя\n(логин или ФИО)"),
        ("P3", "E1", "найденные пользователи,\nпризнак «можно написать»"),
        ("P3", "D1", "поиск пользователей,\nпроверка ранга и предела"),
        ("P3", "D4", "чат, участники, права"),
        ("P3", "D5", "новая версия ключа,\nконверты"),
        ("P3", "P4", "сведения о создании чата"),
        ("P3", "P5", "событие чата"),
        ("P4", "D7", "уведомление"),
        ("P4", "E1", "событие WebSocket,\nсистемное уведомление"),
        ("P4", "E2", "уведомление о новой заявке"),
        ("E3", "P5", "аварийная\nоперация"),
        ("P5", "D8", "запись журнала\n(цепочка хэшей)"),
        ("P5", "P4", "уведомление о\nсмене ключа"),
        ("E2", "P6", "решения по заявкам, роли,\nприглашения, подтверждения"),
        ("P6", "D2", "решение, приглашение,\nподтверждение"),
        ("P6", "D1", "роль, предел,\nблокировка, белый список"),
        ("P6", "D3", "отзыв устройства,\nзавершение сессии"),
        ("P6", "P4", "решение по заявке"),
        ("P6", "P5", "событие администрирования"),
        ("D8", "P6", "журнал"),
        ("P6", "E2", "журнал, состояние\nсервера"),
    ],
}

CLIENT_DFD = {
    "title": "DFD уровня 1: клиентское приложение ЗПОК – подсистемы, локальные хранилища L1–L8 и потоки данных",
    "entities": {
        "E1": "Пользователь\n(сотрудник)",
        "E2": "Сервер ЗПОК\n(REST API, WebSocket)",
        "E3": "Операционная система\n(защищённое хранилище,\nсистемные уведомления)",
    },
    "processes": {
        "P1": "1  Вход, регистрация,\nперенос устройства",
        "P2": "2  Шифрование, подпись\nи проверка (belT, СТБ)",
        "P3": "3  Отправка и приём\nсообщений",
        "P4": "4  Синхронизация\nс сервером",
        "P5": "5  Управление чатами\nи участниками",
        "P6": "6  Локальный поиск\nпо истории",
        "P7": "7  Контроль ключей\nкорреспондентов",
        "P8": "8  Уведомления",
    },
    "stores": {
        "L1": "L1 – Учётная запись\nи настройки",
        "L2": "L2 – Ключи личности\nи ключи чатов",
        "L3": "L3 – Известные пользователи,\nотпечатки ключей, предупреждения",
        "L4": "L4 – Чаты и участники",
        "L5": "L5 – Сообщения, отметки доставки,\nреакции, FTS-индекс",
        "L6": "L6 – Вложения\n(метаданные и файлы)",
        "L7": "L7 – Очередь отправки",
        "L8": "L8 – Локальные\nуведомления",
    },
    "ranks": [["E1", "E2", "E3"], ["P1", "P5", "P6", "P3"], ["P2", "P4", "P7", "P8"],
              ["L1", "L2", "L3", "L4", "L5", "L6", "L7", "L8"]],
    "flows": [
        ("E1", "P1", "логин, пароль,\nфраза восстановления"),
        ("P1", "E1", "результат входа"),
        ("E3", "P1", "ключ локальной БД"),
        ("P1", "E3", "токен сессии\n(в хранилище ОС)"),
        ("P1", "E2", "вход, подпись запроса,\nоткрытые ключи, заявка"),
        ("E2", "P1", "токен сессии,\nрезервный набор ключей"),
        ("P1", "L1", "учётная запись,\nотпечаток сертификата"),
        ("P1", "L2", "ключи личности"),
        ("P1", "L3", "профиль\nпользователя"),
        ("E1", "P3", "текст, вложение"),
        ("P3", "E1", "история, статусы"),
        ("P3", "P2", "открытый текст,\nвложение"),
        ("P2", "P3", "шифртекст, имитовставка,\nподпись; результат проверки"),
        ("L2", "P2", "<>ключи чатов\nи личности"),
        ("P3", "L5", "сообщение, статус"),
        ("P3", "L6", "вложение"),
        ("P3", "L7", "неотправленное\nдействие"),
        ("P3", "P8", "новое сообщение"),
        ("L7", "P4", "очередь"),
        ("P4", "L7", "результат, ошибка"),
        ("P4", "E2", "REST: отправка, история,\nуправление чатами, конверты"),
        ("E2", "P4", "события WebSocket,\nшифртекст, конверты"),
        ("P4", "P2", "шифртекст, конверты\nключа чата"),
        ("P4", "L5", "отметки доставки\nи прочтения, порядок"),
        ("P4", "L4", "состав чатов"),
        ("P4", "L3", "профили\nпользователей"),
        ("P4", "P7", "ключи устройств\nкорреспондентов"),
        ("E1", "P5", "поиск пользователя,\nсоздать чат, состав, права"),
        ("P5", "E1", "найденные пользователи"),
        ("P5", "L4", "чаты, участники"),
        ("P5", "P2", "ключ нового чата,\nоткрытые ключи участников"),
        ("P2", "P5", "конверты ключа чата\n(по одному на участника)"),
        ("P5", "P4", "поиск, команда, конверты"),
        ("E1", "P6", "поисковый запрос"),
        ("L5", "P6", "FTS-индекс"),
        ("P6", "E1", "результаты поиска"),
        ("P7", "L3", "отпечатки ключей"),
        ("L3", "P7", "известные отпечатки"),
        ("P7", "E1", "предупреждение:\nключ изменился"),
        ("P7", "P8", "ключ изменился"),
        ("P8", "L8", "уведомление"),
        ("P8", "E3", "системное\nуведомление"),
        ("P8", "E1", "счётчики\nнепрочитанного"),
    ],
}

# ============================================================================
# Группы таблиц
# ============================================================================
SERVER_GROUPS = {
    "Учётные записи и доступ": ["roles", "users", "ip_allowlist", "security_settings",
                                "invites", "registration_requests", "password_reset_tokens",
                                "admin_confirmations"],
    "Устройства и сессии": ["devices", "device_transfer_requests", "key_backups", "sessions",
                            "login_challenges", "login_attempts"],
    "Чаты и ключи": ["chats", "chat_members", "chat_key_versions", "chat_key_envelopes"],
    "Сообщения": ["messages", "message_self_deletions", "attachments", "message_receipts",
                  "message_reactions", "notifications"],
    "Журналы": ["journal_events", "technical_events"],
}
CLIENT_GROUPS = {
    "Известные пользователи": ["known_users", "known_user_keys", "key_change_alerts"],
    "Учётная запись и ключи личности": ["account", "account_settings", "identity_keys"],
    "Чаты": ["chats", "chat_members", "chat_keys"],
    "Сообщения": ["messages", "messages_fts", "attachments", "message_receipts", "message_reactions"],
    "Очередь и уведомления": ["outbox", "local_notifications"],
}
SERVER_PARTS_ERD = [
    ("accounts", ["roles", "users", "ip_allowlist", "security_settings",
                  "password_reset_tokens", "admin_confirmations"], "роли, учётные записи, настройки"),
    ("invites", ["invites", "registration_requests"], "приглашения и заявки"),
    ("devices", ["devices", "device_transfer_requests", "key_backups"], "устройства и ключи личности"),
    ("sessions", ["sessions", "login_challenges", "login_attempts"], "сессии и вход"),
    ("chats", ["chats", "chat_key_versions", "chat_key_envelopes", "chat_members"],
     "чаты, участники и ключи чата"),
    ("messages", ["messages", "message_self_deletions", "attachments", "message_receipts",
                  "message_reactions"], "сообщения"),
    ("journals", ["notifications", "journal_events", "technical_events"], "уведомления и журналы"),
]
SERVER_PARTS_IDEF = [
    ("access", SERVER_GROUPS["Учётные записи и доступ"], "учётные записи и доступ"),
    ("devices", SERVER_GROUPS["Устройства и сессии"], "устройства и сессии"),
    ("chats", SERVER_GROUPS["Чаты и ключи"], "чаты и ключи"),
    ("messages", SERVER_GROUPS["Сообщения"] + SERVER_GROUPS["Журналы"],
     "сообщения, уведомления, журналы"),
]


# ============================================================================
# Выгрузка в редактируемые форматы онлайн-сервисов
#   DBML     -> https://dbdiagram.io/d       (ERD)
#   PlantUML -> https://www.plantuml.com/plantuml/uml (IDEF1X)
#   Mermaid  -> https://mermaid.live         (DFD)
# ============================================================================
def table_notes(sql):
    return {m.group(1): m.group(2).replace("'", "’")
            for m in re.finditer(r"COMMENT\s+ON\s+TABLE\s+(\w+)\s+IS\s+'([^']*)'", sql)}


def dbml_export(tables, groups, notes, title, how):
    L = [f"// {title}", f"// {how}", ""]
    for t in tables.values():
        L.append(f"Table {t.name} {{")
        for c, info in t.cols.items():
            attrs = []
            if len(t.pk) == 1 and c in t.pk:
                attrs.append("pk")
            elif not t.nullable(c):
                attrs.append("not null")
            if any(len(u) == 1 and u[0] == c for u in t.uniques):
                attrs.append("unique")
            L.append(f"  {c} {info['type'].lower()}" + (f" [{', '.join(attrs)}]" if attrs else ""))
        idx = []
        if len(t.pk) > 1:
            idx.append(f"({', '.join(t.pk)}) [pk]")
        idx += [f"({', '.join(u)}) [unique]" for u in t.uniques if len(u) > 1]
        if idx:
            L.append("  indexes {")
            L += [f"    {i}" for i in idx]
            L.append("  }")
        if notes.get(t.name):
            L.append(f"  Note: '{notes[t.name]}'")
        L.append("}")
        L.append("")
    for t in tables.values():
        for f in t.fks:
            rel = "-" if is_one_to_one(t, f) else ">"
            left = f"{t.name}.{f['cols'][0]}" if len(f["cols"]) == 1 else f"{t.name}.({', '.join(f['cols'])})"
            right = (f"{f['ref']}.{f['ref_cols'][0]}" if len(f["ref_cols"]) == 1
                     else f"{f['ref']}.({', '.join(f['ref_cols'])})")
            L.append(f"Ref: {left} {rel} {right}")
    L.append("")
    for g, names in groups.items():
        L.append(f'TableGroup "{g}" {{')
        L += [f"  {n}" for n in names]
        L.append("}")
    return "\n".join(L) + "\n"


def puml_export(tables, groups, title, how):
    L = [f"' {title}", f"' {how}", "@startuml", f"title IDEF1X: {title}", "hide circle",
         "skinparam linetype ortho", "skinparam shadowing false", "skinparam packageStyle rectangle",
         "skinparam defaultFontName DejaVu Sans", "left to right direction", ""]
    for g, names in groups.items():
        L.append(f'package "{g}" {{')
        for n in names:
            t = tables[n]
            fk_cols = {c for f in t.fks for c in f["cols"]}
            st = " <<зависимая>> #E8F0FA" if is_dependent(t) else ""
            L.append(f"  entity {n}{st} {{")

            def attr(c):
                tags = (["PK"] if c in t.pk else []) + (["FK"] if c in fk_cols else [])
                mark = "* " if not t.nullable(c) else ""
                return f"    {mark}{c} : {t.cols[c]['type'].lower()}" + (f" <<{','.join(tags)}>>" if tags else "")

            L += [attr(c) for c in t.pk]
            rest = [c for c in t.cols if c not in t.pk]
            if rest:
                L.append("    --")
                L += [attr(c) for c in rest]
            L.append("  }")
        L.append("}")
        L.append("")
    for t in tables.values():
        for f in t.fks:
            ident = is_identifying(t, f)
            parent = "|o" if (is_optional(t, f) and not ident) else "||"
            child = "o|" if is_one_to_one(t, f) else "o{"
            line = "--" if ident else ".."
            L.append(f"{f['ref']} {parent}{line}{child} {t.name} : {', '.join(f['cols'])}")
    L.append("@enduml")
    return "\n".join(L) + "\n"


def mermaid_export(spec, how):
    def lab(text):
        return text.replace("\n", "<br/>").replace('"', "'")

    L = [f"%% {spec['title']}", f"%% {how}", "flowchart LR"]
    for nid, text in spec["entities"].items():
        L.append(f'    {nid}["{lab(text)}"]:::ext')
    for nid, text in spec["processes"].items():
        L.append(f'    {nid}["{lab(text)}"]:::proc')
    for nid, text in spec["stores"].items():
        L.append(f'    {nid}[("{lab(text)}")]:::store')
    for src, dst, text in spec["flows"]:
        both = text.startswith("<>")
        text = text[2:] if both else text
        arrow = "<-->" if both else "-->"
        L.append(f'    {src} {arrow}|"{lab(text)}"| {dst}')
    L += ["    classDef ext fill:#E1F5FE,stroke:#0288D1,stroke-width:2px,color:#000",
          "    classDef proc fill:#FFF3E0,stroke:#EF6C00,stroke-width:2px,color:#000",
          "    classDef store fill:#E8F5E9,stroke:#2E7D32,stroke-width:2px,color:#000"]
    return "\n".join(L) + "\n"


def render(directory, name, src):
    dot = directory / f"{name}.dot"
    dot.write_text(src, encoding="utf-8")
    for fmt in ("png", "svg"):
        subprocess.run(["dot", f"-T{fmt}", str(dot), "-o", str(directory / f"{name}.{fmt}")], check=True)
    print("ok", directory.name + "/" + name)


def main():
    if not shutil.which("dot"):
        sys.exit("нужен graphviz (команда dot)")
    shutil.rmtree(OUT, ignore_errors=True)
    PARTS.mkdir(parents=True)
    CODE.mkdir()

    configs = [
        ("server", HERE / "schema.sql", "серверная БД ЗПОК (PostgreSQL)", SERVER_GROUPS, SERVER_DFD, False),
        ("client", HERE / "client" / "schema_client.sql", "локальная БД клиента ЗПОК (SQLite)",
         CLIENT_GROUPS, CLIENT_DFD, True),
    ]
    for slug, path, title, groups, dfd, with_fts in configs:
        tables = parse(path.read_text(encoding="utf-8"))
        if with_fts:
            tables["messages_fts"] = fts_table()
        errors = validate(tables)
        if errors:
            sys.exit(f"Ошибки схемы {path.name}:\n  " + "\n  ".join(errors))
        grouped = [n for g in groups.values() for n in g]
        if set(grouped) != set(tables):
            sys.exit(f"{path.name}: таблицы и группы не совпадают: {sorted(set(tables) ^ set(grouped))}")
        nfk = sum(len(t.fks) for t in tables.values())
        print(f"{slug}: таблиц {len(tables)}, внешних ключей {nfk}, проверка схемы пройдена")

        sql_text = path.read_text(encoding="utf-8")
        notes = table_notes(sql_text)
        if with_fts:
            notes["messages_fts"] = "Виртуальная таблица FTS5: полнотекстовый индекс по messages.body"
            notes["known_users"] = "Локальный кэш профилей всех встреченных пользователей, не список контактов"
        (CODE / f"{slug}-erd.dbml").write_text(
            dbml_export(tables, groups, notes, f"ERD: {title}", "Вставьте на https://dbdiagram.io/d"),
            encoding="utf-8")
        (CODE / f"{slug}-idef1x.puml").write_text(
            puml_export(tables, groups, title, "Вставьте на https://www.plantuml.com/plantuml/uml"),
            encoding="utf-8")
        (CODE / f"{slug}-dfd.mmd").write_text(
            mermaid_export(dfd, "Вставьте на https://mermaid.live"), encoding="utf-8")
        render(OUT, f"{slug}-dfd", dfd_dot(dfd))
        render(OUT, f"{slug}-erd", erd_dot(tables, grouped, title, None, labels=False,
                                         rankdir="TB", splines="polyline"))
        render(OUT, f"{slug}-idef1x", idef_dot(tables, grouped, title, None, labels=False,
                                             rankdir="TB", splines="polyline"))

        for name, fspec in decompose_dfd_groups(dfd, f"{slug}-dfd", DFD_GROUPS[slug]):
            render(OUT, name, dfd_dot(fspec))
        for name, fspec in decompose_dfd(dfd, f"{slug}-dfd")[1:]:
            render(OUT, name.replace(f"{slug}-dfd-", f"{slug}-dfd-l2-"), dfd_dot(fspec))
        if slug == "server":
            for part, names, ptitle in SERVER_PARTS_ERD:
                render(PARTS, f"erd-{part}", erd_dot(tables, names, ptitle))
            for part, names, ptitle in SERVER_PARTS_IDEF:
                render(PARTS, f"idef1x-{part}", idef_dot(tables, names, ptitle))
            render(OUT, "server-erd-grouped",
                   grouped_dot(tables, "erd", "ERD (физическая модель): серверная база ЗПОК"))
            render(OUT, "server-idef1x-grouped",
                   grouped_dot(tables, "idef", "IDEF1X (логическая модель): серверная база ЗПОК"))


# ============================================================================
# Декомпозиция DFD: контекстная диаграмма и фрагмент на каждый процесс.
# Каждый исходный поток сохраняется ровно в одном фрагменте (по процессу-
# источнику, либо по процессу-получателю).
# ============================================================================
def decompose_dfd(spec, prefix):
    out = []
    ctx_flows = {}
    for src, dst, text in spec["flows"]:
        if src in spec["entities"] or dst in spec["entities"]:
            if src in spec["entities"]:
                ctx_flows.setdefault(src, []).append(text)
            if dst in spec["entities"]:
                ctx_flows.setdefault(("@in", dst), []).append(text)
    ctx = {
        "title": f"DFD контекстная диаграмма: {prefix.split('-')[0]} часть ЗПОК",
        "entities": {e: t for e, t in spec["entities"].items()},
        "processes": {"P0": "ЗПОК\n(сервер)" if prefix.startswith("server") else "Клиент ЗПОК"},
        "stores": {},
        "ranks": [list(spec["entities"]), ["P0"]],
        "flows": [],
    }
    for e in spec["entities"]:
        if e in ctx_flows:
            ctx["flows"].append((e, "P0", "; ".join(x.replace("\n", " ") for x in ctx_flows[e])))
        if ("@in", e) in ctx_flows:
            ctx["flows"].append(("P0", e, "; ".join(x.replace("\n", " ") for x in ctx_flows[("@in", e)])))
    out.append((f"{prefix}-context", ctx))

    for pid, ptext in spec["processes"].items():
        ents, procs, stor = {}, {}, {}
        flows = []
        for src, dst, text in spec["flows"]:
            if src == pid or dst == pid:
                flows.append((src, dst, text))
                for node in (src, dst):
                    if node in spec["entities"]: ents[node] = spec["entities"][node]
                    elif node in spec["processes"]: procs[node] = spec["processes"][node]
                    elif node in spec["stores"]: stor[node] = spec["stores"][node]
        procs[pid] = ptext
        frag = {
            "title": f"DFD уровня 1: фрагмент {pid} -- {ptext.replace(chr(10), ' ')}",
            "entities": ents,
            "processes": procs,
            "stores": stor,
            "ranks": [list(ents), list(procs), list(stor)],
            "flows": flows,
        }
        out.append((f"{prefix}-{pid.lower()}", frag))
    return out


# Крупные фрагменты уровня 1: контекст + два контура, как в образце отчёта.
DFD_GROUPS = {
    "server": [
        ("l1a", ["P1", "P2", "P4", "P5"], "обмен сообщениями, уведомления и защита"),
        ("l1b", ["P3", "P6"], "управление чатами и администрирование"),
    ],
    "client": [
        ("l1a", ["P1", "P2", "P4"], "вход, шифрование и синхронизация"),
        ("l1b", ["P3", "P5", "P6", "P7", "P8"], "сообщения, чаты и уведомления"),
    ],
}


def decompose_dfd_groups(spec, prefix, groups):
    out = [decompose_dfd(spec, prefix)[0]]  # контекстная диаграмма
    for suffix, pids, label in groups:
        ents, procs, stor, flows = {}, {}, {}, []
        for src, dst, text in spec["flows"]:
            if src in pids or dst in pids:
                flows.append((src, dst, text))
                for node in (src, dst):
                    if node in spec["entities"]: ents[node] = spec["entities"][node]
                    elif node in spec["processes"]: procs[node] = spec["processes"][node]
                    elif node in spec["stores"]: stor[node] = spec["stores"][node]
        for pid in pids:
            procs[pid] = spec["processes"][pid]
        out.append((f"{prefix}-{suffix}", {
            "title": f"DFD уровня 1: {label}",
            "entities": ents, "processes": procs, "stores": stor,
            "ranks": [list(ents), list(procs), list(stor)],
            "flows": flows,
        }))
    return out


# ============================================================================
# users-центричные схемы: radial layout через neato, users закреплён в центре.
# ============================================================================
import math

CENTER_NEIGHBORS = ["roles", "invites", "registration_requests", "devices",
                    "sessions", "chats", "messages", "notifications", "journal_events"]


def centered_dot(tables, title, mode, center="users", neighbors=None):
    neighbors = neighbors or CENTER_NEIGHBORS
    nodes = [center] + [n for n in neighbors if n != center]
    R = 780
    pos = {center: (0.0, 0.0)}
    for i, n in enumerate(nodes[1:]):
        ang = 2 * math.pi * i / (len(nodes) - 1)
        pos[n] = (R * math.cos(ang), R * math.sin(ang))
    node_fn = erd_node if mode == "erd" else idef_node
    L = ['digraph Center {', '  layout=neato; dpi=110; bgcolor=white; overlap=false;',
         '  node [shape=plaintext, fontname="' + FONT + '", fontsize=9, pin=true];',
         f'  label="{title}"; labelloc=t; fontsize=14;']
    for n in nodes:
        x, y = pos[n]
        L.append(f'  "{n}" [pos="{x:.1f},{y:.1f}", label={node_fn(tables[n])}];')
    for n in nodes:
        t = tables[n]
        for f in t.fks:
            if f["ref"] not in pos or n not in pos:
                continue
            lab = f', label=" {", ".join(f["cols"])} "' 
            if mode == "erd":
                tail = "teeodot" if is_optional(t, f) else "teetee"
                head = "teeodot" if is_one_to_one(t, f) else "crowodot"
                L.append(f'  "{f["ref"]}" -> "{n}" [dir=both, arrowtail={tail}, arrowhead={head}, '
                         f'color="#8a97a5"{lab}];')
            else:
                ident = is_identifying(t, f)
                tail = "odiamond" if (is_optional(t, f) and not ident) else "none"
                L.append(f'  "{f["ref"]}" -> "{n}" [dir=both, arrowtail={tail}, arrowhead=dot, '
                         f'style={"solid" if ident else "dashed"}{lab}];')
    L.append("}")
    return "\n".join(L) + "\n"


def render_neato(directory, name, src):
    dot = directory / f"{name}.dot"
    dot.write_text(src, encoding="utf-8")
    subprocess.run(["neato", "-Tpng", str(dot), "-o", str(directory / f"{name}.png")], check=True)
    subprocess.run(["neato", "-Tsvg", str(dot), "-o", str(directory / f"{name}.svg")], check=True)
    print("ok", directory.name + "/" + name)




# ============================================================================
# Сводные серверные схемы без «паутины» у users: таблицы разнесены по
# кластерам, а сущности из других кластеров показываются копиями (stub),
# поэтому каждая связь рисуется рядом с таблицей-потомком и не идёт через
# десятки других сущностей.
# ============================================================================
def grouped_dot(tables, mode, title):
    node_fn = erd_node if mode == "erd" else idef_node
    L = [f'digraph Grouped_{mode} {{',
         '  rankdir=TB; dpi=130; bgcolor=white; splines=polyline; nodesep=0.35; ranksep=1.0; pad=0.3;',
         f'  node [shape=plaintext, fontname="{FONT}", fontsize=9];',
         f'  label="{title}"; labelloc=t; fontsize=14;']

    def edge(parent, child, t, f):
        if mode == "erd":
            tail = "teeodot" if is_optional(t, f) else "teetee"
            head = "teeodot" if is_one_to_one(t, f) else "crowodot"
            style = "dashed" if f["name"] == "fk_chats_current_key" else "solid"
            L.append(f'  "{parent}" -> "{child}" [dir=both, arrowtail={tail}, arrowhead={head}, '
                     f'style={style}, color="#8a97a5"];')
        else:
            ident = is_identifying(t, f)
            tail = "odiamond" if (is_optional(t, f) and not ident) else "none"
            L.append(f'  "{parent}" -> "{child}" [dir=both, arrowtail={tail}, arrowhead=dot, '
                     f'style={"solid" if ident else "dashed"}, color="#333333"];')

    for gi, (gname, names) in enumerate(SERVER_GROUPS.items()):
        L.append(f'  subgraph "cluster_{gi}" {{ label="{gname}"; labeljust=l; '
                 f'style="rounded,dashed"; color="#a9b4c0"; fontname="{FONT}"; '
                 f'fontsize=12; fontcolor="#44515f"; margin=16;')
        for n in names:
            L.append(f'    "{n}" [label={node_fn(tables[n])}];')
        copies = set()
        for n in names:
            for f in tables[n].fks:
                ref = f["ref"]
                if ref in names:
                    parent = ref
                else:
                    parent = f"{ref}__c{gi}"
                    if parent not in copies:
                        L.append(f'    "{parent}" [label={node_fn(tables[ref], True)}];')
                        copies.add(parent)
                edge(parent, n, tables[n], f)
        L.append("  }")
    L.append("}")
    return "\n".join(L) + "\n"


if __name__ == "__main__":
    main()
