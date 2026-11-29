#!/usr/bin/env python3
"""Генерация диаграмм ERD (crow's foot) и IDEF1X из одного описания схемы.

Источник истины -- schema.sql; здесь только имена таблиц, ключи и связи,
чтобы диаграммы не расходились с DDL.
Запуск: python3 gen_diagrams.py   (нужен graphviz `dot` в PATH)
"""
import subprocess
import pathlib
import shutil
import base64
import zlib
import urllib.request

HERE = pathlib.Path(__file__).parent

# Таблица: (атрибуты, [(целевая таблица, [(локальные колонки, целевые колонки)])])
T = {
    # --- доступ и учётные записи ---
    "roles": (["id PK", "code", "title", "rank"], []),
    "users": (["id PK", "role_id FK", "login", "password_hash", "individual_limit", "state"],
              [("roles", (["role_id"], ["id"]))]),
    "invites": (["id PK", "token_hash", "type", "state", "expires_at", "author_id FK"],
                [("users", (["author_id"], ["id"]))]),
    "registration_requests": (["id PK", "invite_id FK", "login", "state", "reviewer_id FK", "created_user_id FK"],
                              [("invites", (["invite_id"], ["id"])),
                               ("users", (["reviewer_id", "created_user_id"], ["id", "id"]))]),
    "devices": (["id PK", "user_id FK", "ik_enc_pub", "ik_sig_pub", "ik_auth_pub", "state", "revoked_at"],
                [("users", (["user_id"], ["id"]))]),
    "device_transfer_requests": (["id PK", "user_id FK", "new_device_id FK", "reviewer_id FK", "state"],
                                 [("users", (["user_id"], ["id"])),
                                  ("devices", (["new_device_id"], ["id"])),
                                  ("users", (["reviewer_id"], ["id"]))]),
    "sessions": (["id PK", "user_id FK", "device_id FK", "token_hash", "expires_at", "sudo_until", "state"],
                 [("users", (["user_id"], ["id"])), ("devices", (["device_id"], ["id"]))]),
    "login_challenges": (["id PK", "user_id FK", "device_id FK", "session_id FK", "nonce", "used_at"],
                         [("users", (["user_id"], ["id"])), ("devices", (["device_id"], ["id"])),
                          ("sessions", (["session_id"], ["id"]))]),
    "login_attempts": (["id PK", "user_id FK", "device_id FK", "ip", "success"],
                       [("users", (["user_id"], ["id"])), ("devices", (["device_id"], ["id"]))]),
    "ip_allowlist": (["id PK", "network", "created_by FK"], [("users", (["created_by"], ["id"]))]),
    "key_backups": (["user_id PK,FK", "version PK", "ciphertext", "mac"],
                    [("users", (["user_id"], ["id"]))]),

    # --- чаты и сообщения ---
    "chats": (["id PK", "type", "title", "current_key_version", "default_rights"], []),
    "chat_key_versions": (["chat_id PK,FK", "version PK", "state"],
                          [("chats", (["chat_id"], ["id"]))]),
    "chat_key_envelopes": (["chat_id PK,FK", "key_version PK,FK", "recipient_id PK,FK", "wrapped_key"],
                           [("chat_key_versions", (["chat_id", "key_version"], ["chat_id", "version"])),
                            ("users", (["recipient_id"], ["id"]))]),
    "chat_members": (["chat_id PK,FK", "user_id PK,FK", "is_owner", "can_send", "unread_count", "archived"],
                     [("chats", (["chat_id"], ["id"])), ("users", (["user_id"], ["id"]))]),
    "messages": (["id PK", "chat_id FK", "author_id FK", "key_version", "ciphertext", "signature", "sent_at"],
                 [("chats", (["chat_id"], ["id"])), ("users", (["author_id"], ["id"])),
                  ("chat_key_versions", (["chat_id", "key_version"], ["chat_id", "version"]))]),
    "attachments": (["id PK", "message_id FK", "file_name", "size_bytes", "storage_path"],
                    [("messages", (["message_id"], ["id"]))]),
    "message_receipts": (["message_id PK,FK", "user_id PK,FK", "read_at"],
                         [("messages", (["message_id"], ["id"])), ("users", (["user_id"], ["id"]))]),
    "message_reactions": (["message_id PK,FK", "user_id PK,FK", "reaction PK"],
                          [("messages", (["message_id"], ["id"])), ("users", (["user_id"], ["id"]))]),
    "notifications": (["id PK", "recipient_id FK", "event_type", "related_chat_id FK", "state"],
                      [("users", (["recipient_id"], ["id"])), ("chats", (["related_chat_id"], ["id"]))]),
    "journal_events": (["id PK", "actor_id FK", "action", "subject_id", "ip"],
                       [("users", (["actor_id"], ["id"]))]),
}

GROUP_ACCOUNTS = ["roles", "users", "invites", "registration_requests"]
GROUP_ACCESS = ["devices", "device_transfer_requests", "sessions", "login_challenges",
                "login_attempts", "ip_allowlist", "key_backups"]
GROUP_CHATS = ["chats", "chat_key_versions", "chat_key_envelopes", "chat_members"]
GROUP_MESSAGES = ["messages", "attachments", "message_receipts", "message_reactions",
                  "notifications", "journal_events"]

# ERD дробится мельче IDEF1X: с атрибутами сущности шире, и в один лист
# помещается меньше таблиц без потери читаемости.
ERD_GROUPS = [
    ("roles", ["roles", "users"], "роли и учётные записи"),
    ("invites", ["invites", "registration_requests"], "приглашения и заявки"),
    ("devices", ["devices", "device_transfer_requests", "login_attempts", "ip_allowlist"],
     "устройства и попытки входа"),
    ("sessions", ["sessions", "login_challenges", "key_backups"], "сессии и ключи"),
    ("chats", GROUP_CHATS, "чаты, участники и ключи чата"),
    ("messages", GROUP_MESSAGES, "сообщения, уведомления, журнал"),
]



def _pk_attrs(name):
    """Первичный ключ сущности -- для сокращённых узлов-заглушек."""
    out = []
    for a in T[name][0]:
        if a.endswith("PK,FK"):
            out.append(("PK,FK", a[:-5].strip()))
        elif a.endswith(" PK"):
            out.append(("PK", a[:-3].strip()))
    return out


def _stub_nodes(tables):
    """Таблицы, на которые ссылаются связи группы, но которых нет в группе."""
    refs = []
    for name in tables:
        for target, _ in T[name][1]:
            if target not in tables and target not in refs:
                refs.append(target)
    return refs

def erd_dot(tables, title, rankdir="LR"):
    lines = [
        "digraph ERD {",
        f'  rankdir={rankdir}; dpi=200; bgcolor="white"; splines=spline;',
        '  nodesep=0.28; ranksep=0.75; pad=0.15;',
        '  node [shape=plaintext, fontname="DejaVu Sans", fontsize=8];',
        '  edge [color="#444444", arrowtail=tee, arrowhead=crow, dir=both, penwidth=1.0];',
        f'  label="{title}"; labelloc=t; fontsize=11; fontname="DejaVu Sans";',
    ]
    for name in tables:
        attrs, _ = T[name]
        rows = []
        for a in attrs:
            if a.endswith("PK,FK"):
                mark, body = "PK,FK", a[:-5].strip()
            elif a.endswith(" PK"):
                mark, body = "PK", a[:-3].strip()
            elif a.endswith(" FK"):
                mark, body = "FK", a[:-3].strip()
            else:
                mark, body = "", a
            cell = f'<FONT COLOR="#888888">{mark}</FONT>' if mark else " "
            rows.append(
                f'<TR><TD ALIGN="LEFT">{cell}</TD>'
                f'<TD ALIGN="LEFT">{body}</TD></TR>'
            )
        label = (
            '<<TABLE BORDER="1" CELLBORDER="0" CELLSPACING="0" CELLPADDING="2">'
            f'<TR><TD COLSPAN="2" BGCOLOR="#e6e6e6"><B>{name}</B></TD></TR>'
            '<HR/>'
            + "".join(rows)
            + "</TABLE>>"
        )
        lines.append(f'  "{name}" [label={label}];')

    for name in _stub_nodes(tables):
        rows = "".join(
            f'<TR><TD ALIGN="LEFT"><FONT COLOR="#888888">{mark}</FONT></TD>'
            f'<TD ALIGN="LEFT">{body}</TD></TR>'
            for mark, body in _pk_attrs(name)
        )
        label = (
            '<<TABLE BORDER="1" CELLBORDER="0" CELLSPACING="0" CELLPADDING="2">'
            f'<TR><TD COLSPAN="2" BGCOLOR="#f0f0f0"><B>{name}</B></TD></TR>'
            f'<HR/>{rows}</TABLE>>'
        )
        lines.append(f'  "{name}" [label={label}, style=dashed];')

    seen = set()
    for name in tables:
        _, fks = T[name]
        for target, (local, remote) in fks:
            key = (name, target, tuple(local))
            if key in seen:
                continue
            seen.add(key)
            label = ", ".join(local)
            lines.append(f'  "{target}" -> "{name}" [label=" {label} ", fontsize=7];')
    lines.append("}")
    return "\n".join(lines)


def idef1x_dot(tables, title, rankdir="LR", dense=False):
    """IDEF1X: сущности только с ключами; идентифицирующая связь -- сплошная
    линия с закрашенной точкой у потомка, неидентифицирующая -- штриховая."""
    own = {
        "roles": ["id"], "users": ["id"], "invites": ["id"],
        "registration_requests": ["id"], "devices": ["id"],
        "device_transfer_requests": ["id"], "sessions": ["id"],
        "login_challenges": ["id"], "login_attempts": ["id"], "ip_allowlist": ["id"],
        "key_backups": ["user_id", "version"],
        "chats": ["id"], "chat_key_versions": ["chat_id", "version"],
        "chat_key_envelopes": ["chat_id", "key_version", "recipient_id"],
        "chat_members": ["chat_id", "user_id"], "messages": ["id"],
        "attachments": ["id"], "message_receipts": ["message_id", "user_id"],
        "message_reactions": ["message_id", "user_id", "reaction"],
        "notifications": ["id"], "journal_events": ["id"],
    }
    # Идентифицирующая связь: ключ родителя входит в первичный ключ потомка.
    ident = [
        ("users", "key_backups"),
        ("chats", "chat_key_versions"), ("chat_key_versions", "chat_key_envelopes"),
        ("chats", "chat_members"), ("users", "chat_members"),
        ("messages", "message_receipts"), ("messages", "message_reactions"),
    ]
    nonident = [
        ("roles", "users"), ("users", "invites"), ("invites", "registration_requests"),
        ("users", "registration_requests"), ("users", "devices"),
        ("devices", "device_transfer_requests"), ("messages", "attachments"),
        ("users", "sessions"), ("devices", "sessions"), ("users", "login_challenges"),
        ("devices", "login_challenges"), ("users", "login_attempts"),
        ("devices", "login_attempts"), ("users", "ip_allowlist"),
        ("chats", "messages"), ("users", "messages"), ("chat_key_versions", "messages"),
        ("users", "notifications"),
        ("chats", "notifications"), ("users", "journal_events"),
    ]
    lines = [
        "digraph IDEF1X {",
        f'  rankdir={rankdir}; dpi=200; bgcolor="white"; splines=spline;',
        ('  nodesep=0.18; ranksep=0.45; pad=0.15;' if dense
         else '  nodesep=0.35; ranksep=0.9; pad=0.15;'),
        '  node [shape=plaintext, fontname="DejaVu Sans", fontsize=8, margin="-0.06,-0.06"];',
        '  edge [color="#333333", penwidth=1.0, fontname="DejaVu Sans", fontsize=7, arrowsize=0.45];',
        f'  label="{title}"; labelloc=t; fontsize=11; fontname="DejaVu Sans";',
    ]
    for name in tables:
        rows = "".join(
            f'<TR><TD ALIGN="LEFT">{k.replace("_id", "_id (FK)") if k.endswith("_id") else k}</TD></TR>'
            for k in own[name]
        )
        label = (
            '<<TABLE BORDER="1" CELLBORDER="0" CELLSPACING="0" CELLPADDING="3">'
            f'<TR><TD BGCOLOR="#e6e6e6"><B>{name}</B></TD></TR>'
            f'<HR/>{rows}</TABLE>>'
        )
        lines.append(f'  "{name}" [label={label}];')

    for name in _stub_nodes(tables):
        rows = "".join(
            f'<TR><TD ALIGN="LEFT">{k.replace("_id", "_id (FK)") if k.endswith("_id") else k}</TD></TR>'
            for _, k in _pk_attrs(name)
        )
        label = (
            '<<TABLE BORDER="1" CELLBORDER="0" CELLSPACING="0" CELLPADDING="3">'
            f'<TR><TD BGCOLOR="#f0f0f0"><B>{name}</B></TD></TR>'
            f'<HR/>{rows}</TABLE>>'
        )
        lines.append(f'  "{name}" [label={label}, style=dashed];')

    known = set(tables) | set(_stub_nodes(tables))
    seen = set()
    for parent, child in ident:
        if parent in known and child in known and (parent, child) not in seen:
            seen.add((parent, child))
            lines.append(f'  "{parent}" -> "{child}" [arrowhead=dot, style=solid, label=" 1:N "];')
    for parent, child in nonident:
        if parent in known and child in known and (parent, child) not in seen:
            seen.add((parent, child))
            lines.append(f'  "{parent}" -> "{child}" [arrowhead=none, style=dashed, label=" 1:N "];')
    lines.append("}")
    return "\n".join(lines)


def render(name, src):
    dot = HERE / f"{name}.dot"
    dot.write_text(src, encoding="utf-8")
    if shutil.which("dot"):
        subprocess.run(["dot", "-Tsvg", str(dot), "-o", str(HERE / f"{name}.svg")], check=True)
        subprocess.run(["dot", "-Tpng", str(dot), "-o", str(HERE / f"{name}.png")], check=True)
    else:
        data = base64.urlsafe_b64encode(zlib.compress(src.encode(), 9)).decode()
        for fmt in ("svg", "png"):
            req = urllib.request.Request(f"https://kroki.io/graphviz/{fmt}/{data}",
                                         headers={"User-Agent": "Mozilla/5.0"})
            (HERE / f"{name}.{fmt}").write_bytes(urllib.request.urlopen(req, timeout=60).read())
    print("ok", name)


if __name__ == "__main__":
    for slug, tables, title in ERD_GROUPS:
        render(f"erd-{slug}", erd_dot(tables, f"ERD: {title}"))
    render("idef1x-access",
           idef1x_dot(GROUP_ACCOUNTS + GROUP_ACCESS, "IDEF1X: доступ, устройства, сессии", dense=True))
    render("idef1x-chats",
           idef1x_dot(GROUP_CHATS + GROUP_MESSAGES, "IDEF1X: чаты, сообщения, уведомления", dense=True))
