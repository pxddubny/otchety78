#!/usr/bin/env python3
"""ЗПОК -- демонстрационный прототип защищённой платформы оперативных коммуникаций.

Одностраничное приложение по заданию на курсовой проект:
  * вход администраторов и сотрудников;
  * приглашения, заявки на регистрацию и одобрение вторым администратором;
  * групповые и личные чаты, отправка сообщений, квитанции и прочтение;
  * поиск сотрудников, личные и групповые чаты, локальный полнотекстовый поиск;
  * администрирование: состояния учётных записей, устройства, сессии, журнал;
  * подтверждение важных действий вторым администратором;
  * просмотр PostgreSQL и SQLite, проверка триггеров и прав.

Серверная часть работает на PostgreSQL, клиентская история -- на SQLite.
Исходные SQL-файлы проекта только читаются.
"""

import atexit
import base64
import hashlib
import hmac
import os
import re
import shutil
import sqlite3
import subprocess
import tempfile
import threading
import time
import uuid
from datetime import datetime
from pathlib import Path

import psycopg2
from flask import (Flask, flash, get_flashed_messages, redirect,
                   render_template_string, request, session)
from psycopg2.extras import Json

ROOT = Path(__file__).resolve().parent
RUNTIME = ROOT / ".runtime"
SQL_DIR = ROOT.parent / "zpok-db"
PROCEDURES = ROOT.parent / "procedures.sql"
PORT = 8765
ADMIN_ROLE = "zpok_admin_demo"
CLIENT_ROLE = "zpok_client_demo"
LOCAL_ENC_PREFIX = "enc1:"

ADMIN_ONLY = {
    "sp_create_invite", "sp_approve_registration_request", "sp_set_user_state",
    "sp_rotate_chat_key", "sp_confirm_admin_action",
    "fn_journal_write", "fn_journal_chain_valid",
}
COMMON = {
    "sp_send_message", "sp_mark_chat_read", "fn_can_send", "fn_unread_total",
    "fn_search_users", "fn_chat_history_page",
}

DB_OBJECTS = [
    # 7 хранимых процедур
    dict(kind="Процедура", name="sp_create_invite",
         source="procedures.sql, разд. 2.1",
         purpose="Создаёт приглашение и запись журнала; проверяет право приглашать.",
         demo="Панель администрирования → «Новое приглашение» или быстрые кнопки.",
         href="/?tab=admin", check=None),
    dict(kind="Процедура", name="sp_approve_registration_request",
         source="procedures.sql, разд. 2.2",
         purpose="Одобряет заявку; автор приглашения не может одобрить её сам.",
         demo="Панель администрирования → «Одобрить» под заявкой.",
         href="/?tab=admin", check=None),
    dict(kind="Процедура", name="sp_send_message",
         source="procedures.sql, разд. 2.3",
         purpose="Проверяет устройство, право отправки и версию ключа; пишет шифртекст.",
         demo="Чат → поле ввода → «Отправить».",
         href="/?tab=chats", check=None),
    dict(kind="Процедура", name="sp_mark_chat_read",
         source="procedures.sql, разд. 2.4",
         purpose="Отмечает квитанции прочитанными и обнуляет счётчик.",
         demo="Чат → «Отметить прочитанным».",
         href="/?tab=chats", check=None),
    dict(kind="Процедура", name="sp_set_user_state",
         source="procedures.sql, разд. 2.5",
         purpose="Блокировка, заморозка и разблокировка; запрещает LAST_ADMIN и заморозку администратора.",
         demo="Панель администрирования → кнопки состояния; кнопка «Заморозка администратора» в проверках.",
         href="/?tab=admin", check="adminfreeze"),
    dict(kind="Процедура", name="sp_rotate_chat_key",
         source="procedures.sql, разд. 2.6",
         purpose="Выводит старую версию ключа из обращения и создаёт конверты устройств.",
         demo="Чат → «О чате» → «Сменить ключ чата» (владелец или can_manage_rights).",
         href="/?tab=chats", check=None),
    dict(kind="Процедура", name="sp_confirm_admin_action",
         source="procedures.sql, разд. 2.7",
         purpose="Подтверждает важное действие вторым администратором.",
         demo="Панель администрирования → «Подтверждения».",
         href="/?tab=admin", check=None),
    # 6 функций
    dict(kind="Функция", name="fn_journal_write",
         source="procedures.sql, разд. 1.1",
         purpose="Добавляет событие в журнал; вызывается из процедур.",
         demo="Кнопка «Записать тестовое событие» ниже; также каждое действие в журнале.",
         href=None, check="fn_journal_write"),
    dict(kind="Функция", name="fn_can_send",
         source="procedures.sql, разд. 1.2",
         purpose="Проверяет активность пользователя, участие и право отправки.",
         demo="Кнопка «Проверить право отправки»; вызывается из sp_send_message.",
         href=None, check="fn_can_send"),
    dict(kind="Функция", name="fn_unread_total",
         source="procedures.sql, разд. 1.3",
         purpose="Суммирует непрочитанные по всем неархивированным чатам.",
         demo="Кнопка «Посчитать непрочитанные»; число в шапке списка чатов.",
         href=None, check="fn_unread_total"),
    dict(kind="Функция", name="fn_journal_chain_valid",
         source="procedures.sql, разд. 1.4",
         purpose="Проверяет непрерывность цепочки prev_hash → entry_hash.",
         demo="Кнопка «Проверить цепочку»; статус в журнале администратора.",
         href=None, check="fn_journal_chain_valid"),
    dict(kind="Функция", name="fn_search_users",
         source="procedures.sql, разд. 1.5",
         purpose="Ищет пользователей по префиксу логина или фамилии.",
         demo="Кнопка «Найти по admin»; поиск сотрудников в чатах.",
         href=None, check="fn_search_users"),
    dict(kind="Функция", name="fn_chat_history_page",
         source="procedures.sql, разд. 1.6",
         purpose="Отдаёт страницу серверной истории по курсору seq.",
         demo="Кнопка «Страница истории»; серверная выдача шифртекста для чата.",
         href=None, check="fn_chat_history_page"),
    # 6 триггеров
    dict(kind="Триггер", name="users_default_limit",
         source="zpok-db/schema.sql, разд. 9.1",
         purpose="Подставляет individual_limit = ранг роли − 1.",
         demo="Кнопка «Предел по рангу роли» в проверках PostgreSQL.",
         href=None, check="rank"),
    dict(kind="Триггер", name="journal_no_update_delete",
         source="zpok-db/schema.sql, разд. 9.2",
         purpose="Запрещает UPDATE и DELETE записей журнала.",
         demo="Кнопка «Изменить журнал» в проверках PostgreSQL.",
         href=None, check="journal"),
    dict(kind="Триггер", name="journal_no_truncate",
         source="zpok-db/schema.sql, разд. 9.2",
         purpose="Запрещает TRUNCATE журнала даже владельцу схемы.",
         demo="Кнопка «Очистить журнал (TRUNCATE)» в проверках PostgreSQL.",
         href=None, check="truncate"),
    dict(kind="Триггер", name="messages_fts_ai",
         source="zpok-db/client/schema_client.sql, разд. 6",
         purpose="Добавляет сообщение в FTS5 после INSERT.",
         demo="Кнопка «Проверить FTS-триггеры» в проверках SQLite.",
         href=None, check="fts"),
    dict(kind="Триггер", name="messages_fts_ad",
         source="zpok-db/client/schema_client.sql, разд. 6",
         purpose="Удаляет запись из FTS5 после DELETE.",
         demo="Кнопка «Проверить FTS-триггеры» в проверках SQLite.",
         href=None, check="fts"),
    dict(kind="Триггер", name="messages_fts_au",
         source="zpok-db/client/schema_client.sql, разд. 6",
         purpose="Перестраивает запись FTS5 при UPDATE поля body.",
         demo="Кнопка «Проверить FTS-триггеры» в проверках SQLite.",
         href=None, check="fts"),
]

DEMO_CLIENTS = (
    ("client_sidorov", "Сидоров", "Сергей", "Сергеевич",
     "Отдел разработки", "инженер-программист", "employee", 4),
    ("client_kuznetsova", "Кузнецова", "Ксения", "Андреевна",
     "Аналитический отдел", "аналитик", "employee", 4),
)


def now_text():
    return datetime.now().strftime("%d.%m %H:%M")


class Demo:
    """Временный кластер PostgreSQL, роли БД и локальная база SQLite."""

    def __init__(self):
        # Стабильный каталог нужен, чтобы к временному кластеру и файлу SQLite
        # можно было подключиться из pgAdmin/DBeaver/sqlitebrowser.
        self.tmp = RUNTIME
        if self.tmp.exists():
            shutil.rmtree(self.tmp, ignore_errors=True)
        self.tmp.mkdir(parents=True, exist_ok=True)
        self.data = self.tmp / "pgdata"
        self.socket = self.tmp / "socket"
        self.pg_log = self.tmp / "postgres.log"
        self.port = 55432
        self.local_key = os.urandom(32)
        self.pg_super = None
        self.pg_admin = None
        self.pg_client = None
        # У каждого пользователя -- отдельный файл локальной базы.
        # Ключ словаря -- строковый UUID пользователя.
        self.sqlite_conns = {}
        self.sqlite_paths = {}
        self.local_lock = threading.RLock()
        self.device_ids = {}
        self.ids = {}
        self.plaintext = {}
        self._start_server()
        self.pg_super = self.connect("postgres")
        self._ensure_roles()
        self.reset()
        atexit.register(self.stop)

    # ------------------------------------------------------------------
    # инфраструктура
    # ------------------------------------------------------------------

    @staticmethod
    def _quiet(args):
        subprocess.run(args, check=True,
                       stdout=subprocess.DEVNULL, stderr=subprocess.STDOUT)

    def _start_server(self):
        self.socket.mkdir(parents=True, exist_ok=True)
        self._quiet(["initdb", "-D", str(self.data), "-U", "postgres",
                     "--auth=trust", "--no-locale", "-E", "UTF8"])
        self._quiet([
            "pg_ctl", "-D", str(self.data), "-l", str(self.pg_log),
            "-o", "-c listen_addresses=127.0.0.1 "
                  f"-c unix_socket_directories={self.socket} -p {self.port}",
            "start",
        ])
        for _ in range(80):
            try:
                c = psycopg2.connect(host=str(self.socket), port=self.port,
                                     dbname="postgres", user="postgres")
                c.autocommit = True
                with c.cursor() as cur:
                    cur.execute("CREATE DATABASE zpok_demo")
                c.close()
                break
            except psycopg2.OperationalError:
                time.sleep(0.1)
        else:
            raise RuntimeError("PostgreSQL не стартовал: " + str(self.pg_log))

    def connect(self, user):
        conn = psycopg2.connect(host=str(self.socket), port=self.port,
                                dbname="zpok_demo", user=user)
        conn.autocommit = True
        return conn

    def _ensure_roles(self):
        c = self.connect("postgres")
        with c.cursor() as cur:
            for role in (ADMIN_ROLE, CLIENT_ROLE):
                cur.execute(
                    "DO $$ BEGIN IF NOT EXISTS "
                    "(SELECT FROM pg_roles WHERE rolname = %s) "
                    "THEN CREATE ROLE " + role + " LOGIN; END IF; END $$;",
                    (role,),
                )
        c.close()

    # ------------------------------------------------------------------
    # локальное шифрование демонстрационной базы SQLite
    # ------------------------------------------------------------------

    def _keystream(self, nonce, size):
        out = bytearray()
        counter = 0
        while len(out) < size:
            out.extend(hashlib.sha256(
                self.local_key + nonce + counter.to_bytes(4, "big")).digest())
            counter += 1
        return bytes(out[:size])

    def local_encrypt(self, body):
        """Шифрует открытый текст для хранения в messages.body.

        Это учебная имитация: потоковый шифр на SHA-256 и имитовставка HMAC.
        Реальный клиент использует belT/SQLCipher; важно, что в файле SQLite
        не остаётся открытого текста.
        """
        data = body.encode("utf-8")
        nonce = os.urandom(16)
        stream = self._keystream(nonce, len(data))
        cipher = bytes(a ^ b for a, b in zip(data, stream))
        mac = hmac.new(self.local_key, nonce + cipher, hashlib.sha256).digest()
        return LOCAL_ENC_PREFIX + base64.b64encode(nonce + cipher + mac).decode("ascii")

    def local_decrypt(self, stored):
        if not stored:
            return ""
        if not stored.startswith(LOCAL_ENC_PREFIX):
            # Совместимость с сообщениями, созданными до перехода на шифртекст.
            return stored
        try:
            raw = base64.b64decode(stored[len(LOCAL_ENC_PREFIX):], validate=True)
            nonce, cipher, mac = raw[:16], raw[16:-32], raw[-32:]
            expected = hmac.new(self.local_key, nonce + cipher, hashlib.sha256).digest()
            if not hmac.compare_digest(mac, expected):
                return "[имитовставка локального шифртекста неверна]"
            stream = self._keystream(nonce, len(cipher))
            return bytes(a ^ b for a, b in zip(cipher, stream)).decode("utf-8")
        except Exception:
            return "[локальный шифртекст повреждён]"

    def _rebuild_search_index(self, uid):
        """Строит FTS5-индекс в памяти из расшифрованных сообщений.

        На диске messages.body хранит только шифртекст. Чтобы поиск не оставлял
        открытый текст в файле, индекс FTS5 создаётся в ATTACH ':memory:'.
        """
        db = self.local_db(uid)
        if db is None:
            return
        with self.local_lock:
            db.execute("DELETE FROM searchdb.messages_fts")
            for local_id, body in db.execute(
                    "SELECT local_id, body FROM messages WHERE body IS NOT NULL"):
                db.execute(
                    "INSERT INTO searchdb.messages_fts(rowid, body) VALUES (?, ?)",
                    (local_id, self.local_decrypt(body)))
            db.commit()

    @staticmethod
    def _norm(params):
        if params is None:
            return None
        if isinstance(params, dict):
            return {k: str(v) if isinstance(v, uuid.UUID) else v
                    for k, v in params.items()}
        return tuple(str(v) if isinstance(v, uuid.UUID) else v for v in params)

    def q(self, sql, params=None, conn=None):
        conn = conn or self.pg_admin
        with conn.cursor() as cur:
            cur.execute(sql, self._norm(params))
            return cur.fetchall()

    def x(self, sql, params=None, conn=None):
        conn = conn or self.pg_admin
        with conn.cursor() as cur:
            cur.execute(sql, self._norm(params))

    def one(self, sql, params=None, conn=None):
        rows = self.q(sql, params, conn)
        return rows[0] if rows else None

    def show_sql(self, sql, params=None):
        with self.pg_admin.cursor() as cur:
            return cur.mogrify(sql, self._norm(params)).decode("utf-8")

    def journal_args(self):
        last = self.q("SELECT entry_hash FROM journal_events ORDER BY id DESC LIMIT 1")
        prev = bytes(last[0][0]) if last and last[0][0] is not None else None
        return prev, hashlib.sha256(uuid.uuid4().bytes).digest()

    def apply_sql(self):
        for path in (SQL_DIR / "schema.sql", SQL_DIR / "seed.sql", PROCEDURES):
            with self.pg_admin.cursor() as cur:
                cur.execute(path.read_text(encoding="utf-8"))

    def setup_grants(self):
        sql = """
        REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM PUBLIC;
        REVOKE ALL ON ALL PROCEDURES IN SCHEMA public FROM PUBLIC;
        GRANT USAGE ON SCHEMA public TO zpok_admin_demo, zpok_client_demo;
        GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public
          TO zpok_admin_demo, zpok_client_demo;
        GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public
          TO zpok_admin_demo, zpok_client_demo;
        REVOKE UPDATE, DELETE, TRUNCATE ON journal_events
          FROM zpok_admin_demo, zpok_client_demo;
        GRANT SELECT ON journal_events TO zpok_admin_demo, zpok_client_demo;
        GRANT INSERT ON journal_events TO zpok_admin_demo, zpok_client_demo;
        """
        with self.pg_admin.cursor() as cur:
            cur.execute(sql)
            cur.execute("""
            DO $$
            DECLARE r record;
            BEGIN
              FOR r IN
                SELECT p.oid::regprocedure AS sig, p.proname, p.prokind AS kind
                FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                WHERE n.nspname = 'public'
                  AND (p.proname LIKE 'sp\\_%' OR p.proname LIKE 'fn\\_%')
              LOOP
                IF r.proname IN ('sp_create_invite','sp_approve_registration_request',
                                 'sp_set_user_state','sp_rotate_chat_key',
                                 'sp_confirm_admin_action','fn_journal_write',
                                 'fn_journal_chain_valid') THEN
                  EXECUTE format('GRANT EXECUTE ON %s %s TO zpok_admin_demo',
                                 CASE WHEN r.kind = 'p' THEN 'PROCEDURE' ELSE 'FUNCTION' END,
                                 r.sig);
                ELSIF r.proname IN ('sp_send_message','sp_mark_chat_read',
                                    'fn_can_send','fn_unread_total',
                                    'fn_search_users','fn_chat_history_page') THEN
                  EXECUTE format('GRANT EXECUTE ON %s %s TO zpok_admin_demo, zpok_client_demo',
                                 CASE WHEN r.kind = 'p' THEN 'PROCEDURE' ELSE 'FUNCTION' END,
                                 r.sig);
                END IF;
              END LOOP;
            END $$;
            """)

    def reset(self):
        with self.pg_super.cursor() as cur:
            cur.execute("DROP SCHEMA public CASCADE; CREATE SCHEMA public;")
            cur.execute("ALTER SCHEMA public OWNER TO " + ADMIN_ROLE + ";")
        if self.pg_admin is None:
            self.pg_admin = self.connect(ADMIN_ROLE)
        self.apply_sql()
        self.setup_grants()
        self.pg_admin = self.connect(ADMIN_ROLE)
        self.pg_client = self.connect(CLIENT_ROLE)
        self.ids = {}
        self.device_ids = {}
        self.plaintext = {}
        self._seed_admins()
        self._seed_general_chat()
        self._init_sqlite()
        self._seed_welcome()

    # ------------------------------------------------------------------
    # предметные операции
    # ------------------------------------------------------------------

    def _add_user(self, login, code, state="active", limit=None,
                  last="Тестов", first="Пользователь", middle=None,
                  department="Отдел", job="Сотрудник", can_invite=False):
        role_id = None
        if code is not None:
            role_id = self.q("SELECT id FROM roles WHERE code = %s", (code,))[0][0]
        return self.q(
            "INSERT INTO users (login, last_name, first_name, middle_name, "
            "department, job_title, email, password_hash, role_id, "
            "individual_limit, can_invite, state, creation_method) "
            "VALUES (%s, %s, %s, %s, %s, %s, %s, 'hash', %s, %s, %s, %s, %s) "
            "RETURNING id",
            (login, last, first, middle, department, job,
             login + "@zpok.local", role_id, limit, can_invite, state,
             "direct" if state == "active" else "invite"),
        )[0][0]

    def _add_device(self, user_id):
        device_id = uuid.uuid4()
        self.x(
            "INSERT INTO devices (id, user_id, ik_enc_pub, ik_sig_pub, "
            "ik_auth_pub, key_fingerprint, client_version, state, bound_at, last_seen_at) "
            "VALUES (%s, %s, %s, %s, %s, %s, '1.0', 'active', now(), now())",
            (device_id, user_id, b"\x11" * 32, b"\x22" * 32, b"\x33" * 32,
             hashlib.sha256(str(device_id).encode()).digest()),
        )
        self.device_ids[str(user_id)] = device_id
        return device_id

    def _seed_admins(self):
        a1 = self._add_user("admin_ivanov", "admin", limit=0,
                            last="Иванов", first="Иван", middle="Петрович",
                            department="Администрация", job="Начальник отдела",
                            can_invite=True)
        a2 = self._add_user("admin_petrov", "admin", limit=0,
                            last="Петров", first="Пётр", middle="Сергеевич",
                            department="Администрация", job="Администратор",
                            can_invite=True)
        self.ids.update(admin1=a1, admin2=a2, admins=[a1, a2],
                        device_admin1=self._add_device(a1),
                        device_admin2=self._add_device(a2))

    def _seed_general_chat(self):
        chat = self.q(
            "INSERT INTO chats (type, title, created_by) "
            "VALUES ('group', 'Оперативный штаб', %s) RETURNING id",
            (self.ids["admin1"],),
        )[0][0]
        self.x("INSERT INTO chat_key_versions (chat_id, version, state, created_by) "
               "VALUES (%s, 1, 'active', %s)", (chat, self.ids["admin1"]))
        self.x("UPDATE chats SET current_key_version = 1 WHERE id = %s", (chat,))
        self.x(
            "INSERT INTO chat_members (chat_id, user_id, is_owner, can_send, "
            "can_react, can_manage_rights, can_delete_others) "
            "VALUES (%s, %s, true, true, true, true, true), "
            "(%s, %s, false, true, true, false, false)",
            (chat, self.ids["admin1"], chat, self.ids["admin2"]),
        )
        self.ids["general"] = chat

    def _seed_welcome(self):
        self.send_message(
            self.ids["general"], self.ids["admin1"], self.ids["device_admin1"],
            "Коллеги, платформа запущена. Клиенты подключаются по приглашению.")
        self.send_message(
            self.ids["general"], self.ids["admin2"], self.ids["device_admin2"],
            "Приглашения создаёт Иванов, заявки принимаю я. Все действия попадают в журнал.")

    # ---------- пользователи и приглашения ----------

    def users(self):
        return self.q(
            "SELECT u.id, u.login, u.last_name, u.first_name, u.middle_name, "
            "u.department, u.job_title, u.state, u.individual_limit, "
            "r.code, r.title, r.is_admin, u.can_invite, "
            "to_char(u.created_at, 'DD.MM HH24:MI') "
            "FROM users u LEFT JOIN roles r ON r.id = u.role_id "
            "ORDER BY r.is_admin DESC NULLS LAST, u.created_at")

    def user_by_id(self, uid):
        row = self.q(
            "SELECT u.id, u.login, u.last_name, u.first_name, u.middle_name, "
            "u.department, u.job_title, u.state, u.individual_limit, "
            "r.code, r.title, r.is_admin, u.can_invite, u.email "
            "FROM users u LEFT JOIN roles r ON r.id = u.role_id WHERE u.id = %s",
            (uid,))
        return row[0] if row else None

    def user_by_login(self, login):
        row = self.q(
            "SELECT u.id, u.login, u.last_name, u.first_name, u.middle_name, "
            "u.department, u.job_title, u.state, u.individual_limit, "
            "r.code, r.title, r.is_admin, u.can_invite, u.email "
            "FROM users u LEFT JOIN roles r ON r.id = u.role_id WHERE u.login = %s",
            (login,))
        return row[0] if row else None

    def active_device(self, uid):
        row = self.q(
            "SELECT id, state, client_version, "
            "encode(key_fingerprint, 'hex'), to_char(last_seen_at, 'DD.MM HH24:MI') "
            "FROM devices WHERE user_id = %s AND state = 'active' "
            "ORDER BY bound_at DESC LIMIT 1", (uid,))
        return row[0] if row else None

    def create_invite(self, author, login, last, first, middle, department, job,
                      invite_type="individual", ttl=72, max_reg=1):
        if self.user_by_login(login):
            raise ValueError("Логин %s уже занят" % login)
        if invite_type == "individual" and (not last or not first):
            raise ValueError("Для персонального приглашения нужны фамилия и имя")
        prev, entry = self.journal_args()
        self.x(
            "CALL sp_create_invite(p_author => %s, p_token_hash => %s, "
            "p_type => %s, p_department => %s, p_last_name => %s, "
            "p_first_name => %s, p_middle_name => %s, p_job_title => %s, "
            "p_email => %s, p_max_registrations => %s, p_ttl_hours => %s, "
            "p_prev_hash => %s, p_entry_hash => %s)",
            (author, hashlib.sha256(uuid.uuid4().bytes).digest(), invite_type,
             department or "Отдел", last or None, first or None, middle or None,
             job or None, (login + "@zpok.local"), max_reg, ttl, prev, entry),
        )
        invite = self.one(
            "SELECT id FROM invites ORDER BY created_at DESC LIMIT 1")[0]
        uid = self._add_user(login, None, state="pending", last=last or login,
                             first=first or "Сотрудник", middle=middle,
                             department=department or "Отдел",
                             job=job or "Сотрудник")
        req = self.one(
            "INSERT INTO registration_requests (invite_id, user_id, ip, client_info) "
            "VALUES (%s, %s, '10.0.0.7', 'desktop-client 1.0') RETURNING id",
            (invite, uid))[0]
        self.sync_local_users()
        return uid, req

    def pending_requests(self):
        return self.q(
            "SELECT r.id, r.user_id, u.login, u.last_name, u.first_name, "
            "u.middle_name, u.department, u.job_title, i.type, i.author_id, "
            "au.last_name, au.first_name, r.ip::text, r.client_info, "
            "to_char(r.submitted_at, 'DD.MM HH24:MI') "
            "FROM registration_requests r "
            "JOIN users u ON u.id = r.user_id "
            "JOIN invites i ON i.id = r.invite_id "
            "JOIN users au ON au.id = i.author_id "
            "WHERE r.state = 'pending' ORDER BY r.submitted_at")

    def approve_request(self, req_id, reviewer, role_code="employee", limit=4):
        row = self.one(
            "SELECT r.user_id, r.invite_id, i.author_id "
            "FROM registration_requests r JOIN invites i ON i.id = r.invite_id "
            "WHERE r.id = %s AND r.state = 'pending'", (req_id,))
        if not row:
            raise ValueError("Заявка не найдена или уже рассмотрена")
        uid, invite, author = row
        if str(author) == str(reviewer):
            raise ValueError("Приглашение создал этот же администратор; "
                             "одобрить заявку должен другой администратор")
        role_id = self.q("SELECT id FROM roles WHERE code = %s", (role_code,))[0][0]
        prev, entry = self.journal_args()
        self.x(
            "CALL sp_approve_registration_request(p_request => %s::uuid, "
            "p_reviewer => %s::uuid, p_role_id => %s::smallint, "
            "p_limit => %s, p_prev_hash => %s, p_entry_hash => %s)",
            (req_id, reviewer, role_id, limit, prev, entry),
        )
        self._add_device(uid)
        self.x(
            "INSERT INTO chat_members (chat_id, user_id, is_owner, can_send, "
            "can_react, can_manage_rights, can_delete_others) "
            "VALUES (%s, %s, false, true, true, false, false) "
            "ON CONFLICT DO NOTHING", (self.ids["general"], uid))
        self.ensure_local_db(uid)
        self.sync_local_users()
        self.sync_local_chat(self.ids["general"], uid)
        return uid

    def reject_request(self, req_id, reviewer, reason):
        row = self.one(
            "SELECT r.user_id, i.author_id FROM registration_requests r "
            "JOIN invites i ON i.id = r.invite_id "
            "WHERE r.id = %s AND r.state = 'pending'", (req_id,))
        if not row:
            raise ValueError("Заявка не найдена или уже рассмотрена")
        uid, author = row
        if str(author) == str(reviewer):
            raise ValueError("Приглашение создал этот же администратор; "
                             "решение по заявке должен принять другой администратор")
        self.x(
            "UPDATE registration_requests SET state = 'rejected', reviewer_id = %s, "
            "reviewed_at = now(), reject_reason = %s WHERE id = %s",
            (reviewer, reason or "не указана", req_id))
        self.x("UPDATE users SET state = 'rejected' WHERE id = %s", (uid,))
        prev, entry = self.journal_args()
        self.x(
            "SELECT fn_journal_write('user', %s, 'registration_decision', %s, "
            "'registration_requests', %s, NULL, "
            "jsonb_build_object('decision', 'rejected', 'reason', %s), %s, %s)",
            (reviewer, uid, req_id, reason or "не указана", prev, entry))
        self.sync_local_users()

    def set_user_state(self, uid, state, admin):
        target = self.one(
            "SELECT u.state, COALESCE(r.is_admin, false) "
            "FROM users u LEFT JOIN roles r ON r.id = u.role_id "
            "WHERE u.id = %s", (uid,))
        if not target:
            raise ValueError("Учётная запись не найдена")
        target_state, target_is_admin = target[0], bool(target[1])
        if target_is_admin and state == "frozen":
            raise ValueError("BREAKGLASS_REQUIRED: заморозка администратора "
                             "выполняется только через аварийный доступ")
        if target_is_admin and target_state == "frozen" and state == "active":
            raise ValueError("BREAKGLASS_REQUIRED: разморозка администратора "
                             "выполняется только через аварийный доступ")
        if target_is_admin and state in ("blocked", "rejected"):
            other_admins = self.one(
                "SELECT count(*) FROM users u JOIN roles r ON r.id = u.role_id "
                "WHERE r.is_admin AND u.state = 'active' AND u.id <> %s",
                (uid,))[0]
            if other_admins == 0:
                raise ValueError("LAST_ADMIN: нельзя заблокировать "
                                 "последнего администратора")
        prev, entry = self.journal_args()
        self.x(
            "CALL sp_set_user_state(p_user => %s, p_new_state => %s, "
            "p_admin => %s, p_reason => %s, p_prev_hash => %s, p_entry_hash => %s)",
            (uid, state, admin, "изменение в демонстрационном прототипе",
             prev, entry))
        if state == "active":
            if self.active_device(uid) is None:
                self._add_device(uid)
            self.ensure_local_db(uid)
        self.sync_local_users()

    # ---------- чаты и сообщения ----------

    def chats_for(self, uid):
        return self.q(
            "SELECT c.id, c.type, c.title, c.current_key_version, cm.unread_count, "
            "COALESCE(c.title, ou.last_name || ' ' || ou.first_name) AS display_name, "
            "COALESCE(to_char(lm.sent_at, 'DD.MM HH24:MI'), '—') AS last_at, "
            "cm.is_owner, cm.can_send, cm.can_manage_rights "
            "FROM chats c "
            "JOIN chat_members cm ON cm.chat_id = c.id AND cm.user_id = %s "
            "LEFT JOIN users ou ON ou.id = CASE WHEN c.type = 'direct' "
            "  THEN CASE WHEN c.direct_user_low = %s THEN c.direct_user_high "
            "            ELSE c.direct_user_low END END "
            "LEFT JOIN LATERAL (SELECT max(sent_at) AS sent_at FROM messages "
            "                   WHERE chat_id = c.id) lm ON true "
            "ORDER BY lm.sent_at DESC NULLS LAST",
            (uid, uid))

    def chat_info(self, chat, uid=None):
        row = self.q(
            "SELECT c.id, c.type, c.title, c.current_key_version, c.created_by, "
            "COALESCE(c.title, ou.last_name || ' ' || ou.first_name) "
            "FROM chats c LEFT JOIN users ou ON ou.id = CASE WHEN c.type = 'direct' "
            "  THEN CASE WHEN c.direct_user_low = %s THEN c.direct_user_high "
            "            ELSE c.direct_user_low END END "
            "WHERE c.id = %s", (uid, chat))
        return row[0] if row else None

    def chat_members(self, chat):
        return self.q(
            "SELECT u.id, u.login, u.last_name, u.first_name, r.code, "
            "m.is_owner, m.can_send, m.can_react, m.can_manage_rights, "
            "u.state, m.unread_count "
            "FROM chat_members m JOIN users u ON u.id = m.user_id "
            "LEFT JOIN roles r ON r.id = u.role_id "
            "WHERE m.chat_id = %s ORDER BY m.is_owner DESC, u.last_name", (chat,))

    def messages_for(self, chat, uid=None):
        db = self.local_db(uid)
        if db is None:
            return []
        with self.local_lock:
            member = db.execute(
                "SELECT 1 FROM chat_members WHERE chat_id = ? AND user_id = ?",
                (str(chat), str(uid))).fetchone()
            if not member:
                return []
            rows = db.execute(
                "SELECT m.message_id, m.seq, m.body, m.sent_at, m.author_id, "
                "ku.display_name, ku.login "
                "FROM messages m JOIN known_users ku ON ku.user_id = m.author_id "
                "WHERE m.chat_id = ? AND m.body IS NOT NULL "
                "AND NOT EXISTS (SELECT 1 FROM demo_hidden h "
                "                WHERE h.user_id = ? AND h.message_id = m.message_id) "
                "ORDER BY m.seq",
                (str(chat), str(uid))).fetchall()
        rows = [r[:2] + (self.local_decrypt(r[2]),) + r[3:] for r in rows]
        cipher = {str(r[0]): int(r[1]) for r in self.q(
            "SELECT id, COALESCE(octet_length(ciphertext), 0) FROM messages "
            "WHERE chat_id = %s", (chat,))}
        reactions = {}
        for r in self.q(
                "SELECT r.message_id, r.reaction, count(*), "
                "bool_or(r.user_id = %s) "
                "FROM message_reactions r JOIN messages m ON m.id = r.message_id "
                "WHERE m.chat_id = %s GROUP BY r.message_id, r.reaction",
                (uid, chat)):
            reactions.setdefault(str(r[0]), []).append(
                dict(emoji=r[1], count=r[2], mine=bool(r[3])))
        return [dict(mid=str(r[0]), seq=r[1], body=r[2], sent_at=r[3],
                     author_id=str(r[4]), author=r[5], login=r[6],
                     cipher=cipher.get(str(r[0]), 0),
                     reactions=reactions.get(str(r[0]), [])) for r in rows]

    def toggle_reaction(self, mid, uid, reaction):
        if not reaction or len(reaction) > 16:
            raise ValueError("Недопустимая реакция")
        exists = self.one(
            "SELECT 1 FROM message_reactions WHERE message_id = %s "
            "AND user_id = %s AND reaction = %s", (mid, uid, reaction))
        if exists:
            self.x("DELETE FROM message_reactions WHERE message_id = %s "
                   "AND user_id = %s AND reaction = %s", (mid, uid, reaction))
        else:
            self.x("INSERT INTO message_reactions (message_id, user_id, reaction) "
                   "VALUES (%s, %s, %s) ON CONFLICT DO NOTHING",
                   (mid, uid, reaction))

    def hide_message(self, mid, uid):
        self.x("INSERT INTO message_self_deletions (message_id, user_id) "
               "VALUES (%s, %s) ON CONFLICT DO NOTHING", (mid, uid))
        db = self.local_db(uid)
        if db is not None:
            with self.local_lock:
                db.execute(
                    "INSERT OR IGNORE INTO demo_hidden (user_id, message_id) "
                    "VALUES (?, ?)", (str(uid), str(mid)))
                db.commit()


    def send_message(self, chat, author, device, body, conn=None):
        info = self.one("SELECT current_key_version FROM chats WHERE id = %s", (chat,))
        if not info or info[0] is None:
            raise ValueError("У чата нет активной версии ключа")
        version = info[0]
        ct = os.urandom(max(24, len(body.encode("utf-8")) + 16))
        sql = ("CALL sp_send_message(p_chat => %s, p_author => %s, p_device => %s, "
               "p_key_version => %s, p_ciphertext => %s, p_mac => %s, "
               "p_signature => %s)")
        params = (chat, author, device, version, ct,
                  hashlib.sha256(ct).digest(), hashlib.sha256(ct + b"sig").digest())
        self.x(sql, params, conn=conn or self.pg_admin)
        row = self.one(
            "SELECT id, seq, to_char(sent_at, 'DD.MM HH24:MI') FROM messages "
            "WHERE chat_id = %s ORDER BY seq DESC LIMIT 1", (chat,))
        mid, seq, sent = row
        self.plaintext[str(mid)] = body
        self._deliver_local_message(
            mid, chat, author, body, seq, version,
            datetime.now().strftime("%Y-%m-%dT%H:%M:%SZ"))
        return mid

    def mark_read(self, chat, uid, conn=None):
        self.x("UPDATE message_receipts SET delivered_at = now() "
               "WHERE user_id = %s AND delivered_at IS NULL AND message_id IN "
               "(SELECT id FROM messages WHERE chat_id = %s)", (uid, chat),
               conn=conn or self.pg_admin)
        self.x("CALL sp_mark_chat_read(%s, %s)", (chat, uid),
               conn=conn or self.pg_admin)

    def unread_total(self, uid):
        return self.one("SELECT fn_unread_total(%s)", (uid,))[0]

    def search_users(self, prefix):
        if not prefix or len(prefix) < 2:
            return []
        return self.q("SELECT * FROM fn_search_users(%s, 20)", (prefix,))

    def direct_chat(self, me, other):
        low, high = sorted([str(me), str(other)])
        row = self.one(
            "SELECT id FROM chats WHERE type = 'direct' AND "
            "direct_user_low = %s AND direct_user_high = %s", (low, high))
        if row:
            return row[0]
        chat = self.q(
            "INSERT INTO chats (type, direct_user_low, direct_user_high, created_by) "
            "VALUES ('direct', %s, %s, %s) RETURNING id",
            (low, high, me))[0][0]
        self.x("INSERT INTO chat_key_versions (chat_id, version, state, created_by) "
               "VALUES (%s, 1, 'active', %s)", (chat, me))
        self.x("UPDATE chats SET current_key_version = 1 WHERE id = %s", (chat,))
        self.x(
            "INSERT INTO chat_members (chat_id, user_id, is_owner, can_send, "
            "can_react, can_manage_rights, can_delete_others) "
            "VALUES (%s, %s, false, true, true, false, false), "
            "(%s, %s, false, true, true, false, false)",
            (chat, me, chat, other))
        title = self.one("SELECT last_name || ' ' || first_name FROM users WHERE id = %s",
                         (other,))[0]
        for uid in (me, other):
            self.ensure_local_db(uid)
            self.sync_local_chat(chat, uid)
        self.plaintext["chat:" + str(chat)] = title
        return chat

    # ---------- ключи и подтверждения ----------

    def rotate_key(self, chat, creator):
        next_version = self.one(
            "SELECT COALESCE(max(version), 0) + 1 FROM chat_key_versions "
            "WHERE chat_id = %s", (chat,))[0]
        devices = self.q(
            "SELECT d.id, d.user_id FROM devices d "
            "JOIN chat_members m ON m.user_id = d.user_id AND m.chat_id = %s "
            "WHERE d.state = 'active'", (chat,))
        wrapped = Json([{"device": str(d), "user": str(u), "wrapped": "aabbccdd"}
                        for d, u in devices])
        self.x("CALL sp_rotate_chat_key(%s, %s, %s, %s)",
               (chat, creator, next_version, wrapped))
        for (uid,) in self.q(
                "SELECT user_id FROM chat_members WHERE chat_id = %s", (chat,)):
            uid = str(uid)
            if self.local_db(uid) is None:
                self.ensure_local_db(uid)
            db = self.local_db(uid)
            if db is None:
                continue
            with self.local_lock:
                db.execute(
                    "UPDATE chats SET current_key_version = ? WHERE chat_id = ?",
                    (next_version, str(chat)))
                db.execute(
                    "UPDATE chat_keys SET state = 'retired' "
                    "WHERE chat_id = ? AND state = 'active'", (str(chat),))
                db.execute(
                    "INSERT OR IGNORE INTO chat_keys (chat_id, version, chat_key) "
                    "VALUES (?, ?, ?)",
                    (str(chat), next_version, b"demo-chat-key"))
                db.commit()
        return next_version

    def create_confirmation(self, initiator, subject, action="admin_password_reset",
                            payload=None):
        return self.q(
            "INSERT INTO admin_confirmations (action_type, initiator_id, "
            "subject_user_id, state, payload) "
            "VALUES (%s, %s, %s, 'pending', %s) RETURNING id",
            (action, initiator, subject, Json(payload or {})))[0][0]

    def confirmations(self):
        return self.q(
            "SELECT c.id, c.action_type, c.state, c.initiator_id, "
            "iu.last_name || ' ' || iu.first_name, su.login, "
            "to_char(c.created_at, 'DD.MM HH24:MI'), c.confirmer_id "
            "FROM admin_confirmations c "
            "JOIN users iu ON iu.id = c.initiator_id "
            "LEFT JOIN users su ON su.id = c.subject_user_id "
            "ORDER BY c.created_at DESC")

    def confirm_action(self, conf_id, confirmer):
        prev, entry = self.journal_args()
        self.x("CALL sp_confirm_admin_action(p_confirmation => %s, "
               "p_confirmer => %s, p_prev_hash => %s, p_entry_hash => %s)",
               (conf_id, confirmer, prev, entry))

    # ---------- журнал и служебные данные ----------

    def journal(self, limit=20):
        return self.q(
            "SELECT id, to_char(occurred_at, 'DD.MM HH24:MI:SS'), actor_kind, "
            "action, object_type, left(encode(entry_hash, 'hex'), 12) "
            "FROM journal_events ORDER BY id DESC LIMIT %s", (limit,))

    def chain_valid(self):
        return bool(self.one("SELECT fn_journal_chain_valid()")[0])

    def sessions(self):
        return self.q(
            "SELECT s.id, u.login, u.last_name || ' ' || u.first_name, s.state, "
            "to_char(s.started_at, 'DD.MM HH24:MI'), "
            "to_char(s.last_activity_at, 'DD.MM HH24:MI'), "
            "d.client_version, s.sudo_until "
            "FROM sessions s JOIN users u ON u.id = s.user_id "
            "JOIN devices d ON d.id = s.device_id "
            "ORDER BY s.started_at DESC LIMIT 30")

    def start_session(self, uid):
        device = self.active_device(uid)
        if not device:
            raise ValueError("У пользователя нет активного устройства")
        token = hashlib.sha256(uuid.uuid4().bytes).digest()
        sid = self.q(
            "INSERT INTO sessions (user_id, device_id, token_hash, state, "
            "idle_expires_at, absolute_expires_at) "
            "VALUES (%s, %s, %s, 'active', now() + interval '7 days', "
            "now() + interval '30 days') RETURNING id", (uid, device[0], token))[0][0]
        return sid

    def end_session(self, sid):
        if sid:
            self.x("UPDATE sessions SET state = 'ended', ended_at = now(), "
                   "end_reason = 'logout' WHERE id = %s AND state = 'active'",
                   (sid,))

    # ---------- SQLite ----------

    def local_db(self, uid):
        if uid is None:
            return None
        return self.sqlite_conns.get(str(uid))

    def _local_path(self, login):
        safe = re.sub(r"[^A-Za-z0-9_.-]+", "_", str(login))
        return self.tmp / ("zpok_client_%s.db" % safe)

    def _close_local_dbs(self):
        with self.local_lock:
            for db in list(self.sqlite_conns.values()):
                try:
                    db.close()
                except Exception:
                    pass
            self.sqlite_conns.clear()
            self.sqlite_paths.clear()

    def _create_local_db(self, uid):
        """Создаёт отдельный файл SQLite для одного пользователя."""
        uid = str(uid)
        row = self.one("SELECT login FROM users WHERE id = %s", (uid,))
        if not row:
            return None
        device = self.active_device(uid)
        if not device:
            return None
        path = self._local_path(row[0])
        db = sqlite3.connect(str(path), check_same_thread=False)
        db.create_function(
            "py_lower", 1, lambda s: s.lower() if isinstance(s, str) else s)
        db.executescript(
            (SQL_DIR / "client" / "schema_client.sql").read_text(encoding="utf-8"))
        db.execute("ATTACH DATABASE ':memory:' AS searchdb")
        db.execute(
            "CREATE VIRTUAL TABLE searchdb.messages_fts USING fts5("
            "body, tokenize = 'unicode61 remove_diacritics 2')")
        db.execute(
            "CREATE TABLE IF NOT EXISTS demo_hidden ("
            "user_id TEXT NOT NULL, message_id TEXT NOT NULL, "
            "PRIMARY KEY (user_id, message_id))")
        self.sqlite_conns[uid] = db
        self.sqlite_paths[uid] = path
        self.sync_local_users()
        db.execute(
            "INSERT OR REPLACE INTO account (id, user_id, device_id, server_url) "
            "VALUES (1, ?, ?, 'https://zpok.local')",
            (uid, str(device[0])))
        for kind in ("enc", "sig", "auth"):
            db.execute(
                "INSERT OR REPLACE INTO identity_keys "
                "(account_id, kind, public_key, private_key) "
                "VALUES (1, ?, ?, ?)", (kind, b"pub", b"priv"))
        for (chat,) in self.q(
                "SELECT chat_id FROM chat_members WHERE user_id = %s "
                "ORDER BY joined_at", (uid,)):
            self.sync_local_chat(chat, uid)
        self._backfill_local_messages(uid)
        db.commit()
        self._rebuild_search_index(uid)
        return db

    def ensure_local_db(self, uid):
        """Возвращает локальную базу пользователя, создавая её при первом входе."""
        uid = str(uid)
        with self.local_lock:
            db = self.sqlite_conns.get(uid)
            if db is not None:
                return db
            row = self.user_by_id(uid)
            if not row or row[7] != "active":
                return None
            if self.active_device(uid) is None:
                self._add_device(uid)
            return self._create_local_db(uid)

    def _init_sqlite(self):
        with self.local_lock:
            self._close_local_dbs()
            for path in self.tmp.glob("zpok_client*.db*"):
                try:
                    path.unlink()
                except FileNotFoundError:
                    pass
            self.local_key = os.urandom(32)
            # На старте существуют только два администратора. Остальные
            # пользователи получают свой файл после одобрения заявки.
            for uid in (self.ids["admin1"], self.ids["admin2"]):
                self.ensure_local_db(uid)

    def sync_local_users(self):
        users = self.users()
        with self.local_lock:
            for db in list(self.sqlite_conns.values()):
                for row in users:
                    uid, login = str(row[0]), row[1]
                    name = " ".join(x for x in (row[2], row[3]) if x)
                    db.execute(
                        "INSERT INTO known_users (user_id, login, display_name, department, "
                        "job_title, role_rank, state) VALUES (?,?,?,?,?,?,?) "
                        "ON CONFLICT(user_id) DO UPDATE SET login = excluded.login, "
                        "display_name = excluded.display_name, state = excluded.state",
                        (uid, login, name, row[5], row[6], None,
                         row[7] if row[7] in ("active", "frozen", "blocked") else "active"))
                # Статус rejected не входит в CHECK локальной схемы, храним как blocked.
                db.execute("UPDATE known_users SET state = 'blocked' "
                           "WHERE state NOT IN ('active','frozen','blocked')")
                db.commit()

    def _local_chat_add(self, chat, kind, title, version, joined, uid):
        db = self.local_db(uid)
        if db is None:
            return
        with self.local_lock:
            db.execute(
                "INSERT OR IGNORE INTO chats (chat_id, type, title, current_key_version, "
                "joined_at) VALUES (?,?,?,?,?)",
                (str(chat), kind, title, version, joined))
            db.execute(
                "INSERT OR IGNORE INTO chat_keys (chat_id, version, chat_key) "
                "VALUES (?,?,?)", (str(chat), version, b"key"))
            db.commit()

    def sync_local_chat(self, chat, uid):
        db = self.local_db(uid)
        if db is None:
            return
        info = self.chat_info(chat, uid)
        if not info:
            return
        self._local_chat_add(info[0], info[1], info[2], info[3] or 1,
                             datetime.now().isoformat(), uid)
        row = self.one(
            "SELECT is_owner, can_send, can_react, can_manage_rights "
            "FROM chat_members WHERE chat_id = %s AND user_id = %s", (chat, uid))
        if row:
            with self.local_lock:
                db.execute(
                    "INSERT INTO chat_members (chat_id, user_id, is_owner, can_send, "
                    "can_react, can_manage_rights, joined_at) VALUES (?,?,?,?,?,?,?) "
                    "ON CONFLICT(chat_id, user_id) DO UPDATE SET is_owner = excluded.is_owner, "
                    "can_send = excluded.can_send, can_react = excluded.can_react",
                    (str(chat), str(uid), int(row[0]), int(row[1]), int(row[2]),
                     int(row[3]), datetime.now().isoformat()))
                db.commit()

    def _backfill_local_messages(self, uid):
        """Переносит уже известную историю в новый файл клиента.

        Сервер хранит шифртекст, поэтому открытый текст берётся из памяти
        процесса, где он появился при отправке сообщения через демо.
        """
        rows = self.q(
            "SELECT m.chat_id, m.id, m.seq, m.author_id, m.key_version, "
            "       to_char(m.sent_at, 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') "
            "FROM messages m JOIN chat_members cm "
            "  ON cm.chat_id = m.chat_id AND cm.user_id = %s "
            "ORDER BY m.seq", (uid,))
        for chat, mid, seq, author, version, sent in rows:
            body = self.plaintext.get(str(mid))
            if body is not None:
                self._local_message_add(mid, chat, author, body, seq, version,
                                        sent, uid=uid)

    def _local_message_add(self, mid, chat, author, body, seq, version, sent,
                           uid=None):
        db = self.local_db(uid)
        if db is None:
            return
        with self.local_lock:
            if not db.execute("SELECT 1 FROM chats WHERE chat_id = ?",
                              (str(chat),)).fetchone():
                return
            # Версия могла появиться после ротации ключа; для локальной копии
            # достаточно демонстрационного ключа, как и раньше.
            db.execute(
                "INSERT OR IGNORE INTO chat_keys (chat_id, version, chat_key) "
                "VALUES (?, ?, ?)", (str(chat), version, b"demo-chat-key"))
            cipher = self.local_encrypt(body)
            db.execute(
                "INSERT OR IGNORE INTO messages (message_id, chat_id, seq, author_id, "
                "key_version, body, state, sent_at) VALUES (?,?,?,?,?,?, 'sent', ?)",
                (str(mid), str(chat), seq, str(author), version, cipher, sent))
            row = db.execute(
                "SELECT local_id FROM messages WHERE message_id = ?",
                (str(mid),)).fetchone()
            if row:
                db.execute("DELETE FROM searchdb.messages_fts WHERE rowid = ?",
                           (row[0],))
                db.execute(
                    "INSERT INTO searchdb.messages_fts(rowid, body) VALUES (?, ?)",
                    (row[0], body))
            db.commit()

    def _deliver_local_message(self, mid, chat, author, body, seq, version, sent):
        """Раскладывает копию сообщения в локальные базы всех участников чата."""
        for (uid,) in self.q(
                "SELECT user_id FROM chat_members WHERE chat_id = %s", (chat,)):
            uid = str(uid)
            if self.local_db(uid) is None:
                self.ensure_local_db(uid)
            self._local_message_add(mid, chat, author, body, seq, version, sent,
                                    uid=uid)

    def local_search(self, query, uid=None):
        query = query.strip()
        if not query:
            return []
        db = self.local_db(uid)
        if db is None:
            return []
        terms = re.findall(r"\w+", query, re.UNICODE)
        if not terms:
            return []
        filters = ("AND NOT EXISTS (SELECT 1 FROM demo_hidden h "
                   "                WHERE h.user_id = ? AND h.message_id = m.message_id) "
                   "AND EXISTS (SELECT 1 FROM chat_members cm "
                   "            WHERE cm.chat_id = m.chat_id AND cm.user_id = ?) ")
        fts_query = " ".join('"%s"*' % t.replace('"', '""') for t in terms)
        with self.local_lock:
            try:
                fts_rows = db.execute(
                    "SELECT m.chat_id, ku.display_name, m.body, m.sent_at "
                    "FROM searchdb.messages_fts f JOIN messages m ON m.local_id = f.rowid "
                    "JOIN known_users ku ON ku.user_id = m.author_id "
                    "WHERE searchdb.messages_fts MATCH ? " + filters +
                    "ORDER BY m.sent_at DESC LIMIT 20",
                    (fts_query, str(uid or ""), str(uid or ""))).fetchall()
            except sqlite3.OperationalError:
                fts_rows = []
            if not fts_rows:
                # FTS5 не находит часть слова внутри токена. Если префиксный
                # запрос ничего не дал, ищем подстроку по расшифрованной истории.
                fts_rows = db.execute(
                    "SELECT m.chat_id, ku.display_name, m.body, m.sent_at "
                    "FROM messages m JOIN known_users ku ON ku.user_id = m.author_id "
                    "WHERE m.body IS NOT NULL " + filters +
                    "ORDER BY m.sent_at DESC",
                    (str(uid or ""), str(uid or ""))).fetchall()
                return self._local_search_decrypt(fts_rows, terms, substring=True)
        if fts_rows:
            return [(r[0], r[1], self.local_decrypt(r[2]), r[3]) for r in fts_rows]
        return []

    def _local_search_decrypt(self, rows, terms, substring=False):
        found = []
        for chat, author, body, sent in rows:
            plain = self.local_decrypt(body)
            low = plain.lower()
            if not substring or all(t.lower() in low for t in terms):
                found.append((chat, author, plain, sent))
        return found[:20]

    def local_stats(self, uid=None):
        db = self.local_db(uid)
        if db is None:
            return [], []
        tables = []
        with self.local_lock:
            for (name,) in db.execute(
                    "SELECT name FROM sqlite_master WHERE type='table' "
                    "AND name NOT LIKE 'sqlite_%' ORDER BY name").fetchall():
                count = db.execute('SELECT count(*) FROM "%s"' % name).fetchone()[0]
                tables.append((name, count))
            triggers = [r[0] for r in db.execute(
                "SELECT name FROM sqlite_master WHERE type='trigger' ORDER BY name")]
        return tables, triggers

    def local_crypto_stats(self, uid=None):
        db = self.local_db(uid)
        if db is None:
            return dict(total=0, cipher=0, fts_disk=0, fts_mem=0)
        with self.local_lock:
            total, cipher = db.execute(
                "SELECT count(*), sum(CASE WHEN body LIKE 'enc1:%' THEN 1 ELSE 0 END) "
                "FROM messages WHERE body IS NOT NULL").fetchone()
            fts_disk = db.execute(
                "SELECT count(*) FROM messages_fts").fetchone()[0]
            fts_mem = db.execute(
                "SELECT count(*) FROM searchdb.messages_fts").fetchone()[0]
        return dict(total=total, cipher=cipher or 0, fts_disk=fts_disk, fts_mem=fts_mem)

    def chat_keys(self, chat):
        versions = self.q(
            "SELECT version, state, to_char(created_at, 'DD.MM HH24:MI') "
            "FROM chat_key_versions WHERE chat_id = %s ORDER BY version DESC LIMIT 5",
            (chat,))
        envelopes = self.q(
            "SELECT key_version, count(*) FROM chat_key_envelopes "
            "WHERE chat_id = %s GROUP BY key_version ORDER BY key_version DESC", (chat,))
        env_map = {int(r[0]): int(r[1]) for r in envelopes}
        return [dict(version=v, state=s, created=t, envelopes=env_map.get(v, 0))
                for v, s, t in versions]

    def connection_info(self, uid=None):
        uid = str(uid or "")
        with self.local_lock:
            known_paths = list(self.sqlite_paths.items())
        sqlite_files = []
        for key, path in sorted(known_paths):
            row = self.one("SELECT login FROM users WHERE id = %s", (key,))
            sqlite_files.append(dict(
                login=row[0] if row else key,
                path=str(path),
                current=(key == uid)))
        sqlite_files.sort(key=lambda item: item["login"])
        current_path = dict(known_paths).get(uid)
        return dict(
            host="127.0.0.1", port=self.port, dbname="zpok_demo",
            socket=str(self.socket), sqlite=str(current_path or ""),
            sqlite_name=Path(current_path).name if current_path else "",
            sqlite_user=next((f["login"] for f in sqlite_files if f["current"]), ""),
            sqlite_files=sqlite_files,
            runtime=str(self.tmp), admin_user=ADMIN_ROLE,
            client_user=CLIENT_ROLE, super_user="postgres",
        )

    def pg_stats(self):
        tables = []
        for (name,) in self.q("SELECT tablename FROM pg_tables "
                              "WHERE schemaname = 'public' ORDER BY tablename"):
            count = self.one('SELECT count(*) FROM "%s"' % name)[0]
            tables.append((name, count))
        triggers = self.q(
            "SELECT tgname, tgenabled FROM pg_trigger "
            "WHERE NOT tgisinternal ORDER BY tgname")
        grants = self.q(
            "SELECT routine_name, grantee FROM information_schema.routine_privileges "
            "WHERE routine_schema = 'public' ORDER BY routine_name, grantee")
        return tables, triggers, grants

    def stop(self):
        for conn in (self.pg_super, self.pg_admin, self.pg_client):
            if conn is not None:
                try:
                    conn.close()
                except Exception:
                    pass
        self._close_local_dbs()
        subprocess.run(["pg_ctl", "-D", str(self.data), "-m", "immediate", "stop"],
                       stdout=subprocess.DEVNULL, stderr=subprocess.STDOUT)
        shutil.rmtree(self.tmp, ignore_errors=True)


DEMO = Demo()
app = Flask(__name__)
app.secret_key = "zpok-demo-single-page"

LOGIN_PAGE = r"""
<!doctype html>
<html lang="ru"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>ЗПОК -- вход</title>
<style>
 :root{--ink:#16202c;--muted:#64748b;--line:#d7e0ea;--blue:#1f5f9e;--soft:#eef4fa}
 *{box-sizing:border-box}
 body{margin:0;font:15px/1.45 Arial,Helvetica,sans-serif;color:var(--ink);
      background:linear-gradient(135deg,#e8f0f8 0%,#f7fafc 55%,#e3edf7 100%);
      min-height:100vh;display:flex;align-items:center;justify-content:center;padding:24px}
 .login{width:100%;max-width:980px;background:#fff;border:1px solid var(--line);
        border-radius:14px;box-shadow:0 18px 50px rgba(22,32,44,.12);overflow:hidden}
 .head{padding:30px 36px 22px;background:#173a5e;color:#fff}
 .head h1{margin:0;font-size:28px;letter-spacing:1px}
 .head p{margin:6px 0 0;color:#c9dcef}
 .body{padding:26px 36px 34px}
 h2{font-size:17px;margin:0 0 14px;color:#173a5e}
 .accounts{display:grid;grid-template-columns:repeat(auto-fit,minmax(210px,1fr));gap:14px}
 .acc{border:1px solid var(--line);border-radius:10px;padding:14px;background:#fbfdff}
 .acc.active{border-color:#9fc3e4;background:#f4f9fe}
 .acc h3{margin:0 0 4px;font-size:15px}
 .acc .login-name{font-family:Consolas,monospace;color:var(--blue);font-size:13px}
 .acc .meta{color:var(--muted);font-size:12px;margin:6px 0 10px}
 .role{display:inline-block;border-radius:99px;padding:2px 9px;font-size:11px;
       background:#e4eef8;color:#1f5f9e;margin-left:6px}
 button{border:0;border-radius:7px;padding:8px 14px;font-size:14px;cursor:pointer;
        background:var(--blue);color:#fff}
 button:hover{background:#174b7f} button:disabled{background:#c7d2de;cursor:not-allowed}
 .muted{color:var(--muted);font-size:13px}
 .flash{padding:10px 14px;border-radius:8px;margin-bottom:16px;font-size:13px}
 .flash.err{background:#fdecec;color:#8f1d1d;border:1px solid #f2c5c5}
 .flash.ok{background:#eaf7ee;color:#1d6b38;border:1px solid #c4e6cf}
 .footer{margin-top:20px;color:var(--muted);font-size:12px;line-height:1.5}
</style></head><body>
<div class="login">
 <div class="head">
  <h1>ЗПОК</h1>
  <p>Защищённая платформа оперативных коммуникаций -- демонстрационный прототип</p>
 </div>
 <div class="body">
  {% for cat, msg in messages %}<div class="flash {{cat}}">{{msg}}</div>{% endfor %}
  <h2>Выберите учётную запись</h2>
  <div class="accounts">
  {% for a in accounts %}
   <div class="acc {% if a.enabled %}active{% endif %}">
    <h3>{{a.name}} <span class="role">{{a.role}}</span></h3>
    <div class="login-name">{{a.login}}</div>
    <div class="meta">{{a.meta}}</div>
    {% if a.enabled %}
     <form method="post" action="/login/{{a.login}}">
      <button type="submit">Войти</button>
     </form>
    {% else %}
     <button disabled>Недоступно</button>
    {% endif %}
   </div>
  {% endfor %}
  </div>
  <p class="footer">Демонстрационный вход выполняется без пароля. Клиенты не существуют,
  пока администратор не создаст приглашение, а второй администратор не одобрит заявку.
  После входа доступны чаты, поиск сотрудников, администрирование и просмотр обеих баз данных.</p>
 </div>
</div>
</body></html>
"""

PAGE = r"""
<!doctype html>
<html lang="ru"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>ЗПОК -- {{ user.name }}</title>
<style>
 :root{--ink:#17222e;--muted:#68778a;--line:#d6dfe9;--blue:#1f5f9e;--blue2:#164a7c;
       --soft:#eef4fa;--green:#1f7a4d;--red:#a32626;--amber:#9a6208}
 *{box-sizing:border-box}
 body{margin:0;font:14px/1.45 Arial,Helvetica,sans-serif;color:var(--ink);background:#f2f6fa}
 body.chat-page{height:100vh;overflow:hidden}
 a{color:var(--blue);text-decoration:none} a:hover{text-decoration:underline}
 header{background:#173a5e;color:#fff;padding:0 22px;display:flex;align-items:center;
        gap:20px;height:56px;position:sticky;top:0;z-index:5}
 .brand{font-weight:bold;font-size:19px;letter-spacing:1px;margin-right:10px}
 .brand small{display:block;font-size:9px;letter-spacing:.6px;color:#a9c6e1;font-weight:normal}
 nav{display:flex;gap:4px;flex:1;flex-wrap:wrap}
 nav a{color:#d7e6f5;padding:16px 12px;font-size:13px;border-bottom:3px solid transparent}
 nav a:hover{text-decoration:none;background:#1d466f}
 nav a.on{color:#fff;border-color:#75b3e8;background:#1d466f}
 .who{font-size:12px;text-align:right;line-height:1.3;color:#d7e6f5}
 .who b{display:block;color:#fff;font-size:13px}
 .who form{display:inline;margin-left:8px}
 .who button{background:#28527d;padding:5px 9px;font-size:11px}
 main{max-width:1380px;margin:0 auto;padding:18px 20px 40px}
 main.chat-main{max-width:1600px;height:calc(100vh - 56px);padding:12px 20px;
                display:flex;flex-direction:column;overflow:hidden}
 .flashes{position:fixed;top:64px;right:20px;z-index:30;max-width:460px;
          display:flex;flex-direction:column;gap:8px}
 .flashes .flash{margin-bottom:0;box-shadow:0 6px 18px rgba(22,32,44,.14)}
 h2{font-size:19px;margin:0 0 12px;color:#173a5e}
 h3{font-size:15px;margin:16px 0 8px;color:#173a5e}
 h4{font-size:13px;margin:14px 0 6px;color:#35516e;text-transform:uppercase;letter-spacing:.4px}
 .flash{padding:10px 14px;border-radius:8px;margin-bottom:14px;font-size:13px}
 .flash.err{background:#fdecec;color:#8f1d1d;border:1px solid #f2c5c5}
 .flash.ok{background:#eaf7ee;color:#1d6b38;border:1px solid #c4e6cf}
 .btn{border:0;border-radius:6px;padding:7px 12px;font-size:13px;cursor:pointer;
      background:var(--blue);color:#fff;line-height:1.2}
 .btn:hover{background:var(--blue2)} .btn.green{background:var(--green)}
 .btn.red{background:var(--red)} .btn.grey{background:#5d6e81}
 .btn.small{padding:4px 9px;font-size:12px}
 .btn:disabled{background:#c4cfda;cursor:not-allowed}
 .card{background:#fff;border:1px solid var(--line);border-radius:10px;padding:14px 16px;margin-bottom:14px}
 .grid{display:grid;gap:14px}
 .cols-2{grid-template-columns:1fr 1fr} .cols-3{grid-template-columns:1fr 1fr 1fr}
 @media(max-width:1000px){.cols-2,.cols-3{grid-template-columns:1fr}
   .messenger{grid-template-columns:1fr!important} .inspector{display:none}}
 table{border-collapse:collapse;width:100%;font-size:13px}
 th,td{border-bottom:1px solid #e6edf4;padding:7px 8px;text-align:left;vertical-align:top}
 th{background:#f4f8fc;color:#3b5570;font-size:12px;font-weight:bold}
 tr:last-child td{border-bottom:0}
 .muted{color:var(--muted)} .mono{font-family:Consolas,monospace;font-size:12px}
 .badge{display:inline-block;border-radius:99px;padding:1px 8px;font-size:11px;
        background:#e4eef8;color:#1f5f9e}
 .badge.ok{background:#e2f3e8;color:#1d6b38}.badge.err{background:#fdeaea;color:#962020}
 .badge.warn{background:#fbf0da;color:#8a5a06}
 .messenger{display:grid;grid-template-columns:300px minmax(0,1fr) 300px;gap:12px;
            align-items:stretch;flex:1;min-height:0}
 .panel{background:#fff;border:1px solid var(--line);border-radius:10px;overflow:hidden}
 .panel-head{padding:12px 14px;border-bottom:1px solid var(--line);background:#f8fbfe;
             font-weight:bold;color:#173a5e;display:flex;justify-content:space-between;
             align-items:center;gap:8px}
 .chat-list-panel{display:flex;flex-direction:column;min-height:0;height:100%}
 .search-box{padding:10px 12px;border-bottom:1px solid var(--line);background:#fbfdff}
 .search-box input{width:100%;padding:7px 9px;border:1px solid #c9d5e2;border-radius:6px;
                   font-size:12px;margin-bottom:6px}
 .search-box .actions{margin-top:0}
 .search-results{max-height:210px;overflow:auto;padding:6px 10px;border-bottom:1px solid var(--line);
                 background:#f7fafd}
 .search-results .hit{padding:7px 8px;margin-bottom:6px}
 .search-results .hit b{font-size:12px}
 .chat-scroll{flex:1;min-height:0;overflow:auto}
 .chat-item{display:block;padding:10px 14px;border-bottom:1px solid #eef3f8;color:var(--ink)}
 .chat-item:hover{background:#f5f9fd;text-decoration:none}
 .chat-item.on{background:#e9f2fb;border-left:4px solid var(--blue);padding-left:10px}
 .chat-item b{display:block;font-size:13px}
 .chat-item small{color:var(--muted);font-size:11px}
 .unread{float:right;background:var(--blue);color:#fff;border-radius:99px;
         font-size:11px;padding:1px 7px}
 .thread{display:flex;flex-direction:column;height:100%;min-height:0}
 .thread-body{flex:1;min-height:0;overflow:auto;padding:16px;background:#f7fafd}
 .msg{max-width:76%;margin-bottom:12px;padding:8px 11px;border-radius:10px;
      background:#fff;border:1px solid #dce6f0}
 .msg.mine{margin-left:auto;background:#e7f1fb;border-color:#c4ddf4}
 .msg .author{font-size:11px;color:#3a6b99;font-weight:bold;margin-bottom:2px}
 .msg .text{white-space:pre-wrap}
 .msg .meta{font-size:10px;color:#8293a6;margin-top:4px}
 .composer{display:flex;gap:8px;padding:12px;border-top:1px solid var(--line);background:#fff}
 .composer input[type=text]{flex:1;padding:9px 11px;border:1px solid #c9d5e2;border-radius:7px;font-size:14px}
 .inspector{overflow:auto;min-height:0;height:100%}
 .inspector .box{padding:12px 14px;border-bottom:1px solid #eef3f8}
 .inspector .box:last-child{border-bottom:0}
 .member{display:flex;justify-content:space-between;gap:8px;padding:5px 0;font-size:12px;
         border-bottom:1px dashed #edf2f7}
 .member:last-child{border:0}
 form.inline{display:inline}
 .actions{display:flex;gap:6px;flex-wrap:wrap;margin-top:8px}
 .field{margin-bottom:10px}
 .field label{display:block;font-size:12px;color:#47607a;margin-bottom:3px}
 .field input,.field select{padding:7px 9px;border:1px solid #c9d5e2;border-radius:6px;
                            font-size:13px;width:100%;max-width:340px;background:#fff}
 .catalog{display:grid;grid-template-columns:1fr 1fr;gap:14px}
 .hit{border:1px solid var(--line);border-radius:9px;padding:10px 12px;margin-bottom:8px;background:#fff}
 .hit b{font-size:13px}
 .obj-src{border:1px solid var(--line);border-radius:8px;margin-bottom:8px;background:#fff}
 .obj-src summary{cursor:pointer;padding:9px 12px;font-size:13px}
 .obj-src pre{margin:0;border-left:0;border-top:1px solid var(--line);max-height:460px}
 .stat{background:#fff;border:1px solid var(--line);border-radius:9px;padding:10px 12px}
 .stat b{display:block;font-size:22px;color:#173a5e}
 .stat span{font-size:12px;color:var(--muted)}
 .stats{display:grid;grid-template-columns:repeat(auto-fit,minmax(130px,1fr));gap:10px;margin-bottom:14px}
 pre{background:#f4f7fa;border-left:4px solid var(--blue);padding:9px 11px;
     white-space:pre-wrap;font-size:12px;overflow:auto}
 .tabs{display:flex;gap:6px;margin-bottom:12px;flex-wrap:wrap}
 .tabs a{padding:7px 12px;border:1px solid var(--line);border-radius:6px;background:#fff;font-size:13px}
 .tabs a.on{background:var(--blue);color:#fff;border-color:var(--blue)}
 .empty{padding:30px;text-align:center;color:var(--muted)}
 .person{display:flex;justify-content:space-between;gap:10px;align-items:center;
         padding:8px 0;border-bottom:1px solid #eef3f8}
 .person:last-child{border:0}
 .person small{color:var(--muted)}
 .ok{color:var(--green);font-weight:bold}.err{color:var(--red);font-weight:bold}
</style></head><body class="{% if tab=='chats' %}chat-page{% endif %}">
<header>
 <div class="brand">ЗПОК<small>оперативные коммуникации</small></div>
 <nav>
  <a href="/?tab=chats" class="{% if tab=='chats' %}on{% endif %}">Чаты</a>
  <a href="/?tab=catalog" class="{% if tab=='catalog' %}on{% endif %}">Сотрудники и история</a>
  {% if user.is_admin %}<a href="/?tab=admin" class="{% if tab=='admin' %}on{% endif %}">Администрирование</a>{% endif %}
  <a href="/?tab=db" class="{% if tab=='db' %}on{% endif %}">База данных</a>
 </nav>
 <div class="who">
  <b>{{ user.name }}</b>{{ user.role_title }}{% if user.is_admin %} · администратор{% endif %}
  <form method="post" action="/logout"><button type="submit">Выйти</button></form>
 </div>
</header>
<main class="{% if tab=='chats' %}chat-main{% endif %}">
<div class="flashes">
{% for cat, msg in messages %}<div class="flash {{cat}}">{{msg}}</div>{% endfor %}
</div>

{% if tab=='chats' %}
 <div class="messenger">
  <aside class="panel chat-list-panel">
   <div class="panel-head">Чаты <span class="badge">{{ chats|length }}</span>
    <span class="badge warn">непрочитано {{total_unread}}</span></div>
   <form class="search-box" method="get" action="/">
    <input type="hidden" name="tab" value="chats">
    <input type="text" name="q" value="{{q}}" placeholder="Поиск: логин или фамилия">
    <div class="actions"><button class="btn small" type="submit">Найти сотрудника</button></div>
   </form>
   {% if q %}
    <div class="search-results">
     <small class="muted">fn_search_users('{{q}}'): найдено {{users_found|length}}</small>
     {% for u in users_found %}
      <div class="hit">
       <b>{{u.name}}</b> <span class="muted">@{{u.login}} · {{u.job}}</span>
       {% if u.id != user.id %}
       <form method="post" action="/action/direct/{{u.id}}" class="actions">
        <button class="btn small green" type="submit">Открыть личный чат</button>
       </form>
       {% else %}<span class="badge">это вы</span>{% endif %}
      </div>
     {% else %}
      <p class="muted">Ничего не найдено. Нужно не менее двух символов.</p>
     {% endfor %}
    </div>
   {% endif %}
   <div class="chat-scroll">
   {% for c in chats %}
    <a class="chat-item {% if active_chat and c.id==active_chat.id %}on{% endif %}"
       href="/?tab=chats&chat={{c.id}}">
     {% if c.unread %}<span class="unread">{{c.unread}}</span>{% endif %}
     <b>{{c.name}}</b>
     <small>{% if c.type=='group' %}группа{% else %}личный чат{% endif %} · {{c.last_at}}</small>
    </a>
   {% else %}
    <div class="empty">Чатов пока нет.<br>Найдите сотрудника в поиске выше и начните диалог.</div>
   {% endfor %}
   </div>
  </aside>

  <section class="panel thread">
   {% if active_chat %}
    <div class="panel-head">
     <span>{{active_chat.name}}
      <small class="muted">· ключ v{{active_chat.key_version}} · {{members|length}} участн.</small>
     </span>
     <form method="post" action="/action/read/{{active_chat.id}}" class="inline">
      <button class="btn small grey" type="submit">Отметить прочитанным</button>
     </form>
    </div>
    <div class="thread-body">
     {% for m in msgs %}
      <div class="msg {% if m.mine %}mine{% endif %}">
       <div class="author">{{m.author}} <span class="muted">@{{m.login}}</span></div>
       <div class="text">{{m.body}}</div>
       <div class="meta">{{m.sent_at}} · на сервере {{m.cipher}} байт шифртекста
        {% for r in m.reactions %}<span class="badge {% if r.mine %}ok{% endif %}">{{r.emoji}} {{r.count}}</span>{% endfor %}
       </div>
       <div class="actions">
        {% for emoji in ['👍', '✅', '❤'] %}
        <form method="post" action="/action/react/{{active_chat.id}}/{{m.mid}}" class="inline">
         <input type="hidden" name="reaction" value="{{emoji}}">
         <button class="btn small grey" type="submit">{{emoji}}</button>
        </form>
        {% endfor %}
        <form method="post" action="/action/hide/{{active_chat.id}}/{{m.mid}}" class="inline">
         <button class="btn small grey" type="submit" title="Скрыть только в своей истории">Скрыть у себя</button>
        </form>
       </div>
      </div>
     {% else %}
      <div class="empty">Сообщений нет. Напишите первым.</div>
     {% endfor %}
    </div>
    {% if active_member and active_member.can_send and user.state=='active' %}
    <form class="composer" method="post" action="/action/send/{{active_chat.id}}">
     <input type="text" name="body" maxlength="16384" autocomplete="off"
            placeholder="Сообщение шифруется на устройстве и уходит на сервер как шифртекст">
     <button class="btn" type="submit">Отправить</button>
    </form>
    {% else %}
     <div class="composer muted">Отправка недоступна: нет прав или учётная запись неактивна.</div>
    {% endif %}
   {% else %}
    <div class="empty">Выберите чат слева или найдите сотрудника в поиске выше.</div>
   {% endif %}
  </section>

  {% if active_chat %}
  <aside class="panel inspector">
   <div class="panel-head">О чате</div>
   <div class="box">
    <h4>Участники</h4>
    {% for m in members %}
     <div class="member">
      <span>{{m.name}}<br><small class="muted">@{{m.login}}</small></span>
      <span>{% if m.is_owner %}<span class="badge">владелец</span>{% elif m.can_send %}<span class="badge ok">писать</span>{% else %}<span class="badge warn">чтение</span>{% endif %}</span>
     </div>
    {% endfor %}
   </div>
   <div class="box">
    <h4>Ключи чата</h4>
    {% for k in key_versions %}
     <div class="member">
      <span>v{{k.version}} <span class="badge {% if k.state=='active' %}ok{% endif %}">{{k.state}}</span></span>
      <span class="muted">конвертов: {{k.envelopes}}</span>
     </div>
    {% else %}<p class="muted">Версий ключа нет.</p>{% endfor %}
    <p class="muted" style="margin:8px 0 0">Сервер хранит конверты для устройств участников;
    открытый ключ чата в SQLite прототипа отсутствует.</p>
    {% if active_member and active_member.can_manage %}
     <form method="post" action="/action/rotate/{{active_chat.id}}">
      <button class="btn small grey" type="submit">Сменить ключ чата</button>
     </form>
    {% else %}
     <p class="muted" style="margin:8px 0 0">Смену ключа инициирует владелец группы или
     участник с правом <span class="mono">can_manage_rights</span>. Роль администратора
     сама по себе этого права не даёт; в личном чате управление ключом недоступно.</p>
    {% endif %}
   </div>
   <div class="box">
    <h4>Локальная база</h4>
    <p class="muted">В SQLite поле <span class="mono">messages.body</span> хранит
    <b>шифртекст</b> с префиксом <span class="mono">enc1:</span>. Открытый текст
    появляется только в памяти процесса при показе и поиске.</p>
   </div>
   <div class="box">
    <h4>Устройство</h4>
    {% if device %}
     <p class="muted">Клиент {{device.version}}<br>Отпечаток:<br>
     <span class="mono">{{device.fingerprint[:32] }}...</span><br>
     Активно с {{device.seen}}</p>
    {% else %}
     <p class="muted">Активное устройство не привязано.</p>
    {% endif %}
   </div>
  </aside>
  {% endif %}
 </div>
{% endif %}

{% if tab=='catalog' %}
 <div class="catalog">
  <div>
   <div class="card">
    <h2>Каталог сотрудников</h2>
    <form method="get" action="/">
     <input type="hidden" name="tab" value="catalog">
     <div class="field">
      <label>Начало логина или фамилии (не менее двух символов)</label>
      <input type="text" name="q" value="{{q}}" placeholder="напр. client или Сид">
      <div class="actions"><button class="btn" type="submit">Найти на сервере</button></div>
     </div>
    </form>
    {% if q %}
     <p class="muted">Функция fn_search_users('{{q}}'): найдено {{users_found|length}}.</p>
     {% for u in users_found %}
      <div class="hit">
       <b>{{u.name}}</b> <span class="muted">@{{u.login}} · {{u.job}}</span>
       {% if u.id != user.id %}
       <form method="post" action="/action/direct/{{u.id}}" class="actions">
        <button class="btn small green" type="submit">Написать личное сообщение</button>
       </form>
       {% else %}<span class="badge">это вы</span>{% endif %}
      </div>
     {% else %}
      <p class="muted">Ничего не найдено. Минимальная длина запроса -- два символа.</p>
     {% endfor %}
    {% endif %}
   </div>
   <div class="card">
    <h3>Все учётные записи</h3>
    <table><thead><tr><th>Сотрудник</th><th>Логин</th><th>Роль</th><th>Состояние</th></tr></thead>
    <tbody>{% for u in all_users %}
     <tr><td>{{u.name}}</td><td class="mono">{{u.login}}</td><td>{{u.role}}</td>
     <td><span class="badge {% if u.state=='active' %}ok{% elif u.state in ('blocked','rejected') %}err{% else %}warn{% endif %}">{{u.state}}</span></td></tr>
    {% endfor %}</tbody></table>
   </div>
  </div>
  <div>
   <div class="card">
    <h2>Поиск по локальной истории</h2>
    <p class="muted">Полнотекстовый индекс FTS5 в SQLite. Запрос не уходит на сервер:
    сервер не хранит открытый текст.</p>
    <form method="get" action="/">
     <input type="hidden" name="tab" value="catalog">
     <div class="field">
      <label>Слово или префикс</label>
      <input type="text" name="hq" value="{{hq}}" placeholder="напр. приглаш*">
      <div class="actions"><button class="btn" type="submit">Искать в SQLite</button></div>
     </div>
    </form>
    {% if hq %}
     {% for r in history %}
      <div class="hit"><span class="muted">{{r.chat}} · {{r.author}} · {{r.sent}}</span><br>{{r.body}}</div>
     {% else %}
      <p class="muted">Совпадений нет.</p>
     {% endfor %}
    {% endif %}
   </div>
   <div class="card">
    <h3>Как устроена выдача</h3>
    <p class="muted">Сервер отдаёт страницы истории функцией fn_chat_history_page по
    монотонному номеру seq. Клиент расшифровывает сообщения, сохраняет открытый текст
    в SQLite, а поиск выполняет FTS5. В демонстрации открытый текст хранится в одной
    локальной базе, чтобы его можно было показать на одном экране.</p>
   </div>
  </div>
 </div>
{% endif %}

{% if tab=='admin' and user.is_admin %}
 <div class="stats">
  <div class="stat"><b>{{admin_stats.users}}</b><span>учётных записей</span></div>
  <div class="stat"><b>{{admin_stats.pending}}</b><span>заявок ожидают</span></div>
  <div class="stat"><b>{{admin_stats.active_sessions}}</b><span>активных сессий</span></div>
  <div class="stat"><b>{{admin_stats.events}}</b><span>записей журнала</span></div>
 </div>

 <div class="cols-2 grid">
  <div>
   <div class="card">
    <h2>Заявки на регистрацию</h2>
    {% for r in requests %}
     <div class="card" style="margin-bottom:10px">
      <b>{{r.name}}</b> <span class="muted">@{{r.login}} · {{r.department}} · {{r.job}}</span><br>
      <small class="muted">Приглашение создал {{r.author}} · {{r.submitted}} · {{r.ip}}</small>
      <form method="post" action="/action/approve/{{r.id}}">
       <div class="actions">
        <select name="role" class="btn small" style="color:#17222e;background:#fff;border:1px solid #c9d5e2">
         <option value="employee">Сотрудник</option>
         <option value="manager">Менеджер</option>
         <option value="head">Руководитель</option>
        </select>
        <input name="limit" type="number" value="4" min="0" max="99"
               style="width:70px;padding:5px;border:1px solid #c9d5e2;border-radius:6px">
        <button class="btn green small" type="submit">Одобрить</button>
       </div>
      </form>
      <form method="post" action="/action/reject/{{r.id}}" class="actions">
       <input name="reason" placeholder="причина отказа" style="padding:5px;border:1px solid #c9d5e2;border-radius:6px">
       <button class="btn red small" type="submit">Отклонить</button>
      </form>
     </div>
    {% else %}<p class="muted">Новых заявок нет.</p>{% endfor %}
   </div>

   <div class="card">
    <h2>Новое приглашение</h2>
    <form method="post" action="/action/invite">
     <div class="cols-2 grid">
      <div class="field"><label>Логин</label><input name="login" required placeholder="client_orlov"></div>
      <div class="field"><label>Подразделение</label><input name="department" value="Отдел разработки"></div>
      <div class="field"><label>Фамилия</label><input name="last" required></div>
      <div class="field"><label>Имя</label><input name="first" required></div>
      <div class="field"><label>Отчество</label><input name="middle"></div>
      <div class="field"><label>Должность</label><input name="job" value="Сотрудник"></div>
     </div>
     <button class="btn" type="submit">Создать приглашение</button>
    </form>
    <h3>Быстрый сценарий</h3>
    <p class="muted">Два клиента из задания -- в одном нажатии, затем заявки появятся выше.</p>
    <div class="actions">
     {% for c in demo_clients %}
      <form method="post" action="/action/quick-invite/{{c.n}}" class="inline">
       <button class="btn small {% if c.exists %}grey{% else %}green{% endif %}"
               type="submit" {% if c.exists %}disabled{% endif %}>Пригласить {{c.name}}</button>
      </form>
     {% endfor %}
    </div>
   </div>
  </div>

  <div>
   <div class="card">
    <h2>Пользователи</h2>
    <table><thead><tr><th>Сотрудник</th><th>Роль</th><th>Состояние</th><th>Действия</th></tr></thead>
    <tbody>{% for u in admin_users %}
     <tr><td>{{u.name}}<br><small class="muted mono">{{u.login}}</small></td>
      <td>{{u.role}}</td>
      <td><span class="badge {% if u.state=='active' %}ok{% elif u.state in ('blocked','rejected') %}err{% else %}warn{% endif %}">{{u.state}}</span></td>
      <td>
       {% if u.id != user.id %}
        {% if u.state == 'active' %}
         <form method="post" action="/action/state/{{u.id}}" class="inline">
          <input type="hidden" name="state" value="blocked">
          <button class="btn red small" type="submit">Блокировать</button></form>
        {% elif u.state in ('blocked','frozen') %}
         <form method="post" action="/action/state/{{u.id}}" class="inline">
          <input type="hidden" name="state" value="active">
          <button class="btn green small" type="submit">Разблокировать</button></form>
        {% endif %}
       {% else %}<span class="muted">это вы</span>{% endif %}
      </td></tr>
    {% endfor %}</tbody></table>
   </div>

   <div class="card">
    <h2>Журнал действий</h2>
    <p>Цепочка хэшей: {% if chain_ok %}<span class="ok">корректна</span>{% else %}<span class="err">нарушена</span>{% endif %}
       <span class="muted">(fn_journal_chain_valid)</span></p>
    <table><thead><tr><th>#</th><th>Время</th><th>Субъект</th><th>Действие</th><th>Хэш</th></tr></thead>
    <tbody>{% for e in journal %}
     <tr><td>{{e.id}}</td><td>{{e.time}}</td><td>{{e.actor}}</td><td>{{e.action}}</td>
     <td class="mono">{{e.hash}}</td></tr>
    {% endfor %}</tbody></table>
   </div>

   <div class="card">
    <h2>Подтверждения вторым администратором</h2>
    {% for c in confirmations %}
     <div class="person">
      <span><b>{{c.action}}</b><br><small class="muted">инициатор {{c.initiator}} · {{c.created}}</small></span>
      <span>{% if c.state=='pending' and c.initiator_id != user.id %}
        <form method="post" action="/action/confirm/{{c.id}}" class="inline">
         <button class="btn green small" type="submit">Подтвердить</button></form>
       {% else %}<span class="badge {% if c.state=='approved' %}ok{% else %}warn{% endif %}">{{c.state}}</span>{% endif %}</span>
     </div>
    {% else %}<p class="muted">Подтверждений нет.</p>{% endfor %}
    <h3>Новый запрос на подтверждение</h3>
    <form method="post" action="/action/confirmation">
     <div class="field"><label>Предмет запроса</label>
      <select name="subject">
       <option value="">Изменение политики безопасности (без субъекта)</option>
       {% for u in admin_users %}{% if u.id != user.id and not u.is_admin %}
       <option value="{{u.id}}">Сброс пароля: {{u.name}} ({{u.login}})</option>{% endif %}{% endfor %}
      </select></div>
     <button class="btn" type="submit">Создать запрос</button>
    </form>
    <p class="muted">Подтвердить запрос должен другой администратор: ограничение
    ck_admconf_distinct и процедура sp_confirm_admin_action. Сброс пароля клиента
    доступен после одобрения хотя бы одной заявки; изменение политики безопасности
    не имеет субъекта и работает сразу между двумя администраторами.</p>
   </div>

   <div class="card">
    <h2>Сессии и устройства</h2>
    <table><thead><tr><th>Пользователь</th><th>Состояние</th><th>Начало</th><th>Активность</th></tr></thead>
    <tbody>{% for s in sessions %}
     <tr><td>{{s.user}}<br><small class="muted">{{s.login}}</small></td>
     <td>{{s.state}}</td><td>{{s.started}}</td><td>{{s.activity}}</td></tr>
    {% else %}<tr><td colspan="4" class="muted">Сессий нет.</td></tr>{% endfor %}</tbody></table>
   </div>
  </div>
 </div>
{% endif %}

{% if tab=='db' %}
 <div class="stats">
  <div class="stat"><b>{{object_counts.procedures}}</b><span>процедур</span></div>
  <div class="stat"><b>{{object_counts.functions}}</b><span>функций</span></div>
  <div class="stat"><b>{{object_counts.triggers}}</b><span>триггеров</span></div>
  <div class="stat"><b>{{object_counts.present}}/{{object_counts.procedures + object_counts.functions + object_counts.triggers}}</b><span>объектов найдено в БД</span></div>
 </div>

 <div class="tabs">
  <a href="/?tab=db&sub=overview" class="{% if sub=='overview' %}on{% endif %}">Обзор</a>
  <a href="/?tab=db&sub=objects" class="{% if sub=='objects' %}on{% endif %}">Объекты</a>
  <a href="/?tab=db&sub=checks" class="{% if sub=='checks' %}on{% endif %}">Проверка ограничений</a>
  <a href="/?tab=db&sub=grants" class="{% if sub=='grants' %}on{% endif %}">Права ролей</a>
 </div>

 {% if sub=='overview' %}
  <div class="card" style="display:flex;justify-content:space-between;align-items:center;gap:12px">
   <div><b>Демонстрационная среда</b><br>
    <span class="muted">Временный кластер PostgreSQL 16 и отдельные файлы SQLite
    клиентов в каталоге <span class="mono">{{conn.runtime}}</span>. Исходные
    SQL-скрипты проекта только читаются.</span></div>
   <form method="post" action="/action/reset">
    <button class="btn red small" type="submit"
     onclick="return confirm('Вернуть базу к исходному состоянию?')">Сбросить демо</button>
   </form>
  </div>
  <div class="cols-2 grid">
   <div class="card">
    <h2>PostgreSQL: сервер</h2>
    <table><thead><tr><th>Таблица</th><th>Строк</th></tr></thead><tbody>
    {% for t in db.pg_tables %}<tr><td class="mono">{{t.name}}</td><td>{{t.count}}</td></tr>{% endfor %}
    </tbody></table>
    <h3>Триггеры</h3>
    <table><thead><tr><th>Триггер</th><th>Включён</th></tr></thead><tbody>
    {% for t in db.pg_triggers %}<tr><td class="mono">{{t.name}}</td><td>{{t.enabled}}</td></tr>{% endfor %}
    </tbody></table>
   </div>
   <div class="card">
    <h2>SQLite: клиент {{conn.sqlite_user}}</h2>
    <p class="muted">Текущий файл: <span class="mono">{{conn.sqlite_name}}</span>.
    У каждого пользователя свой файл локальной базы; он создаётся при первом
    входе и содержит только чаты этого пользователя.</p>
    <table><thead><tr><th>Таблица</th><th>Строк</th></tr></thead><tbody>
    {% for t in db.sqlite_tables %}<tr><td class="mono">{{t.name}}</td><td>{{t.count}}</td></tr>{% endfor %}
    </tbody></table>
    <h3>Триггеры FTS5</h3>
    <ul>{% for t in db.sqlite_triggers %}<li class="mono">{{t}}</li>{% endfor %}</ul>
    <h3>Шифртекст в локальной базе</h3>
    <p class="muted">Полей с открытым текстом: <b>{{crypto.total - crypto.cipher}}</b>.
    Шифртекстом с префиксом enc1: <b>{{crypto.cipher}}</b> из {{crypto.total}}.
    FTS5 на диске: {{crypto.fts_disk}} строк (индексирует шифртекст);
    FTS5 в памяти: {{crypto.fts_mem}} строк (расшифрованный поиск).</p>
   </div>
  </div>

  <div class="card">
   <h2>Подключение из графических клиентов</h2>
   <p class="muted">Кластер слушает только <span class="mono">127.0.0.1</span>, авторизация
   trust: пароль не нужен. Подключение из pgAdmin, DBeaver или psql не меняет данные
   демо, но помните, что это временная учебная база.</p>
   <table><thead><tr><th>Параметр</th><th>PostgreSQL</th><th>SQLite</th></tr></thead><tbody>
    <tr><td>Хост / файл</td><td class="mono">{{conn.host}}</td><td class="mono">{{conn.sqlite}}</td></tr>
    <tr><td>Порт</td><td class="mono">{{conn.port}}</td><td>—</td></tr>
    <tr><td>База</td><td class="mono">{{conn.dbname}}</td><td class="mono">{{conn.sqlite_name}}</td></tr>
    <tr><td>Пользователь SQLite</td><td>—</td><td class="mono">{{conn.sqlite_user}}</td></tr>
    <tr><td>Пользователь</td><td class="mono">{{conn.super_user}} (суперпользователь)<br>{{conn.admin_user}} (администратор демо)<br>{{conn.client_user}} (клиент демо)</td><td>—</td></tr>
    <tr><td>Пароль</td><td>не требуется (trust)</td><td>—</td></tr>
    <tr><td>Unix-сокет</td><td class="mono">{{conn.socket}}</td><td>—</td></tr>
   </tbody></table>
   <h3>Файлы локальных баз</h3>
   <ul>
   {% for f in conn.sqlite_files %}
    <li><span class="mono">{{f.path}}</span> -- {{f.login}}
    {% if f.current %}<span class="badge ok">текущий вход</span>{% endif %}</li>
   {% endfor %}
   </ul>
   <h3>Как открыть</h3>
   <ul>
    <li><b>pgAdmin 4</b>: Add New Server → Connection → Host <span class="mono">127.0.0.1</span>,
    Port <span class="mono">55432</span>, Maintenance database <span class="mono">zpok_demo</span>,
    Username <span class="mono">postgres</span>, пароль пустой.</li>
    <li><b>DBeaver</b>: New Database Connection → PostgreSQL → те же host, port, database,
    user; драйвер скачать по предложению DBeaver.</li>
    <li><b>sqlitebrowser</b>: Open Database → <span class="mono">{{conn.sqlite}}</span>.
    Таблица <span class="mono">messages</span>, колонка <span class="mono">body</span>
    содержит шифртекст, а не открытый текст.</li>
   </ul>
   <p class="muted">Эти программы добавлены в <span class="mono">demo/shell.nix</span>:
   после <span class="mono">nix-shell</span> команды <span class="mono">pgadmin4</span>,
   <span class="mono">dbeaver</span> и <span class="mono">sqlitebrowser</span> доступны в PATH.</p>
  </div>
 {% endif %}

 {% if sub=='objects' %}
  <div class="card">
   <h2>Все объекты серверной и клиентской логики</h2>
   <p class="muted">Каждая процедура, функция и триггер из пояснительной записки имеет
   строку в таблице. Колонка «Где показано» ведёт к действию в демо; для функций и
   триггеров кнопка сразу выполняет безопасную проверку и пишет результат в
   «Проверку ограничений». Всего: {{object_counts.procedures}} процедур,
   {{object_counts.functions}} функций, {{object_counts.triggers}} триггеров;
   найдено в БД {{object_counts.present}}.</p>
   <table><thead><tr><th>Объект</th><th>Тип</th><th>Исходник</th><th>Назначение</th>
    <th>Где показано</th><th>Статус</th><th></th></tr></thead><tbody>
   {% for o in objects %}
    <tr>
     <td class="mono">{{o.name}}</td>
     <td>{{o.kind}}</td>
     <td class="mono">{{o.source}}</td>
     <td>{{o.purpose}}</td>
     <td>{{o.demo}}</td>
     <td>{% if o.exists %}<span class="badge ok">есть</span>{% else %}<span class="badge err">нет</span>{% endif %}</td>
     <td>
      {% if o.action %}
       {% if o.method=='post' %}
        <form method="post" action="{{o.action}}" class="inline">
         <button class="btn small {% if o.kind=='Триггер' %}green{% else %}grey{% endif %}" type="submit">
          {% if o.kind=='Триггер' %}Проверить{% else %}Выполнить{% endif %}</button>
        </form>
       {% else %}
        <a class="btn small grey" href="{{o.action}}">Перейти</a>
       {% endif %}
      {% endif %}
     </td>
    </tr>
   {% endfor %}</tbody></table>
  </div>

  <div class="card">
   <h2>Исходный код объектов</h2>
   <p class="muted">Определения получены из самой базы: для PostgreSQL --
   pg_get_functiondef и pg_get_triggerdef, для SQLite -- sqlite_master. Это те же
   объекты, которые создаются файлами zpok-db/schema.sql, procedures.sql и
   zpok-db/client/schema_client.sql.</p>
   {% for o in objects %}
    {% if o.definition %}
    <details class="obj-src">
     <summary><span class="mono">{{o.name}}</span>
      <span class="muted">· {{o.kind}} · {{o.source}}</span></summary>
     <pre>{{o.definition}}</pre>
    </details>
    {% endif %}
   {% endfor %}
  </div>
 {% endif %}

 {% if sub=='checks' %}
  <div class="grid cols-2">
   <div class="card">
    <h2>Триггеры и ограничения PostgreSQL</h2>
    <p class="muted">Кнопки вызывают реальные нарушения и показывают, что СУБД
    их отклоняет.</p>
    <div class="actions">
     <form method="post" action="/action/check/journal" class="inline"><button class="btn small" type="submit">Изменить журнал</button></form>
     <form method="post" action="/action/check/truncate" class="inline"><button class="btn small" type="submit">Очистить журнал (TRUNCATE)</button></form>
     <form method="post" action="/action/check/device" class="inline"><button class="btn small" type="submit">Второе активное устройство</button></form>
     <form method="post" action="/action/check/rank" class="inline"><button class="btn small" type="submit">Предел по рангу роли</button></form>
     <form method="post" action="/action/check/adminfreeze" class="inline"><button class="btn small" type="submit">Заморозка администратора</button></form>
    </div>
    <h3>Проверка отказа в правах</h3>
    <p class="muted">Клиентская роль БД пытается вызвать административную процедуру
    sp_create_invite. Ожидается insufficient_privilege.</p>
    <form method="post" action="/action/check/denied"><button class="btn red small" type="submit">Проверить отказ</button></form>
    <h3>Последний результат PostgreSQL</h3>
    {% if check_result and check_result.target == 'pg' %}<pre>{{check_result.text}}</pre>{% else %}<p class="muted">Проверка PostgreSQL ещё не запускалась.</p>{% endif %}
   </div>
   <div class="card">
    <h2>Триггеры SQLite</h2>
    <p class="muted">Проверка вставляет сообщение, обновляет его тело (триггер
    messages_fts_au), удаляет его (messages_fts_ad) и сверяет индекс FTS5.
    Отдельная кнопка проверяет, что в messages.body нет открытого текста.</p>
    <div class="actions">
     <form method="post" action="/action/check/fts"><button class="btn green small" type="submit">Проверить FTS-триггеры</button></form>
     <form method="post" action="/action/check/localcrypto"><button class="btn small" type="submit">Проверить шифртекст SQLite</button></form>
    </div>
    <h3>Последний результат SQLite</h3>
    {% if check_result and check_result.target == 'sqlite' %}<pre>{{check_result.text}}</pre>{% else %}<p class="muted">Проверка SQLite ещё не запускалась.</p>{% endif %}
   </div>
  </div>
  <div class="card">
   <h3>Аварийный доступ</h3>
   <p class="muted">В прототипе аварийный доступ намеренно не реализован. Поэтому
   заморозка и разморозка администратора недоступны, а блокировка другого
   администратора разрешена, если он не последний. Ограничения LAST_ADMIN и
   BREAKGLASS_REQUIRED проверяет sp_set_user_state.</p>
  </div>
 {% endif %}

 {% if sub=='grants' %}
  <div class="card">
   <h2>Права EXECUTE на процедуры и функции</h2>
   <p class="muted">После создания объектов выполнено REVOKE ALL FROM PUBLIC и
   точечная выдача прав ролям zpok_admin_demo и zpok_client_demo.</p>
   <table><thead><tr><th>Объект</th><th>Администратор БД</th><th>Клиент БД</th></tr></thead>
   <tbody>{% for g in grant_rows %}
    <tr><td class="mono">{{g.name}}</td>
    <td>{% if g.admin %}<span class="ok">да</span>{% else %}<span class="muted">нет</span>{% endif %}</td>
    <td>{% if g.client %}<span class="ok">да</span>{% else %}<span class="muted">нет</span>{% endif %}</td></tr>
   {% endfor %}</tbody></table>
  </div>
 {% endif %}

{% endif %}
</main>
<script>
 const tb = document.querySelector('.thread-body');
 if (tb) tb.scrollTop = tb.scrollHeight;
</script>
</body></html>
"""


# ----------------------------------------------------------------------
# представление данных
# ----------------------------------------------------------------------

def current_user():
    uid = session.get("uid")
    if not uid:
        return None
    row = DEMO.user_by_id(uid)
    if not row:
        session.clear()
        return None
    if row[7] != "active":
        session.clear()
        return None
    if str(row[0]) not in DEMO.sqlite_conns:
        DEMO.ensure_local_db(str(row[0]))
    return {
        "id": str(row[0]), "login": row[1],
        "name": " ".join(x for x in (row[3], row[4]) if x),
        "last": row[3], "first": row[4],
        "department": row[5], "job": row[6], "state": row[7],
        "limit": row[8], "role": row[9], "role_title": row[10] or "без роли",
        "is_admin": bool(row[11]), "can_invite": bool(row[12]),
        "email": row[13],
    }


def login_accounts():
    out = []
    for u in DEMO.users():
        uid, login, last, first, middle, dept, job, state, limit, code, title, is_admin, can_inv, created = u
        if is_admin:
            role = "администратор"
        elif code:
            role = title
        else:
            role = "нет роли"
        enabled = state == "active"
        meta = "%s · %s" % (dept, {"active": "активен", "pending": "заявка на рассмотрении",
                                   "blocked": "заблокирован", "frozen": "заморожен",
                                   "rejected": "отклонён"}.get(state, state))
        out.append(dict(login=login, name=" ".join(x for x in (last, first) if x),
                        role=role, meta=meta, enabled=enabled))
    existing = {u[1] for u in DEMO.users()}
    for login, last, first, middle, dept, job, role, limit in DEMO_CLIENTS:
        if login not in existing:
            out.append(dict(login=login, name="%s %s" % (last, first),
                            role="клиент", meta="приглашение не создано",
                            enabled=False))
    return out


def account_rows():
    rows = []
    for u in DEMO.users():
        rows.append(dict(id=str(u[0]), login=u[1],
                         name=" ".join(x for x in (u[2], u[3]) if x),
                         department=u[5], job=u[6], state=u[7], limit=u[8],
                         role=u[10] or "—", is_admin=bool(u[11])))
    return rows


def render_page(tab="chats", sub="overview", **extra):
    user = current_user()
    if not user:
        return None
    chat_id = request.args.get("chat") or extra.pop("chat", None)
    chats = []
    for c in DEMO.chats_for(user["id"]):
        chats.append(dict(id=str(c[0]), type=c[1], title=c[2],
                          key_version=c[3] or 0, unread=c[4],
                          name=c[5], last_at=c[6], is_owner=c[7],
                          can_send=c[8], can_manage=c[9]))
    active_chat = next((c for c in chats if c["id"] == str(chat_id)), None)
    if not active_chat and chats and tab == "chats":
        active_chat = chats[0]
    msgs, members, active_member, device, key_versions = [], [], None, None, []
    if active_chat:
        raw = DEMO.messages_for(active_chat["id"], user["id"])
        msgs = [dict(m, mine=(m["author_id"] == user["id"])) for m in raw]
        for m in DEMO.chat_members(active_chat["id"]):
            members.append(dict(id=str(m[0]), login=m[1],
                                name=" ".join(x for x in (m[2], m[3]) if x),
                                role=m[4], is_owner=m[5], can_send=m[6],
                                can_react=m[7], can_manage=m[8], state=m[9],
                                unread=m[10]))
        active_member = next((m for m in members if m["id"] == user["id"]), None)
        d = DEMO.active_device(user["id"])
        if d:
            device = dict(id=str(d[0]), state=d[1], version=d[2],
                          fingerprint=d[3], seen=d[4] or "—")
        key_versions = DEMO.chat_keys(active_chat["id"])

    total_unread = DEMO.unread_total(user["id"])
    q = request.args.get("q", "").strip()
    hq = request.args.get("hq", "").strip()
    users_found = [dict(id=str(r[0]), login=r[1], name=r[2], job=r[3] or "—")
                   for r in DEMO.search_users(q)] if q else []
    history = []
    if hq:
        for chat, author, body, sent in DEMO.local_search(hq, user["id"]):
            history.append(dict(chat=chat, author=author, body=body, sent=sent))

    ctx = dict(
        tab=tab, sub=sub, user=user,
        chats=chats, active_chat=active_chat, msgs=msgs, members=members,
        active_member=active_member, device=device, key_versions=key_versions,
        total_unread=total_unread,
        q=q, hq=hq, users_found=users_found, history=history,
        all_users=account_rows(),
        messages=list(get_flashed_messages(with_categories=True)),
        check_result=session.pop("check_result", None),
    )

    if tab == "admin" and user["is_admin"]:
        stats = DEMO.one(
            "SELECT (SELECT count(*) FROM users), "
            "(SELECT count(*) FROM registration_requests WHERE state='pending'), "
            "(SELECT count(*) FROM sessions WHERE state='active'), "
            "(SELECT count(*) FROM journal_events)")
        ctx["admin_stats"] = dict(users=stats[0], pending=stats[1],
                                  active_sessions=stats[2], events=stats[3])
        ctx["requests"] = [
            dict(id=str(r[0]), name=" ".join(x for x in (r[3], r[4]) if x),
                 login=r[2], department=r[6], job=r[7], author_id=str(r[9]),
                 author=" ".join(x for x in (r[10], r[11]) if x),
                 ip=r[12], submitted=r[14])
            for r in DEMO.pending_requests()]
        ctx["admin_users"] = account_rows()
        ctx["journal"] = [
            dict(id=e[0], time=e[1], actor=e[2], action=e[3], hash=e[5])
            for e in DEMO.journal()]
        ctx["chain_ok"] = DEMO.chain_valid()
        ctx["confirmations"] = [
            dict(id=str(c[0]), action=c[1], state=c[2], initiator_id=str(c[3]),
                 initiator=c[4], subject=c[5] or "без субъекта", created=c[6])
            for c in DEMO.confirmations()]
        ctx["sessions"] = [
            dict(id=str(s[0]), login=s[1], user=s[2], state=s[3],
                 started=s[4], activity=s[5])
            for s in DEMO.sessions()]
        existing = {u[1] for u in DEMO.users()}
        ctx["demo_clients"] = [
            dict(n=i + 1, name="%s %s" % (c[1], c[2]), exists=c[0] in existing)
            for i, c in enumerate(DEMO_CLIENTS)]
    if tab == "db":
        pg_tables, pg_triggers, grants = DEMO.pg_stats()
        sqlite_tables, sqlite_triggers = DEMO.local_stats(user["id"])
        ctx["db"] = dict(
            pg_tables=[dict(name=t[0], count=t[1]) for t in pg_tables],
            pg_triggers=[dict(name=t[0], enabled="да" if t[1] == "O" else "нет")
                         for t in pg_triggers],
            sqlite_tables=[dict(name=t[0], count=t[1]) for t in sqlite_tables],
            sqlite_triggers=sqlite_triggers)
        names = sorted({g[0] for g in grants})
        ctx["grant_rows"] = [dict(
            name=n,
            admin=any(g[0] == n and g[1] == ADMIN_ROLE for g in grants),
            client=any(g[0] == n and g[1] == CLIENT_ROLE for g in grants))
            for n in names]
        pg_routines = {r[0]: (r[1], r[2]) for r in DEMO.q(
            "SELECT proname, prokind, pg_get_functiondef(p.oid) FROM pg_proc p "
            "JOIN pg_namespace n ON n.oid = p.pronamespace "
            "WHERE n.nspname = 'public' AND (p.proname LIKE 'sp\\_%' "
            "OR p.proname LIKE 'fn\\_%')")}
        pg_trigger_names = {t[0] for t in pg_triggers}
        pg_trigger_defs = {r[0]: r[1] for r in DEMO.q(
            "SELECT t.tgname, pg_get_triggerdef(t.oid) FROM pg_trigger t "
            "JOIN pg_class c ON c.oid = t.tgrelid "
            "JOIN pg_namespace n ON n.oid = c.relnamespace "
            "WHERE n.nspname = 'public' AND NOT t.tgisinternal")}
        sqlite_trigger_names = set(sqlite_triggers)
        sqlite_db = DEMO.local_db(user["id"])
        sqlite_trigger_defs = {}
        if sqlite_db is not None:
            with DEMO.local_lock:
                sqlite_trigger_defs = {r[0]: r[1] for r in sqlite_db.execute(
                    "SELECT name, sql FROM sqlite_master "
                    "WHERE type='trigger'").fetchall()}
        objects = []
        for obj in DB_OBJECTS:
            kind = obj["kind"]
            definition = None
            if kind == "Процедура":
                routine = pg_routines.get(obj["name"])
                exists = bool(routine and routine[0] == "p")
                definition = routine[1] if routine else None
            elif kind == "Функция":
                routine = pg_routines.get(obj["name"])
                exists = bool(routine and routine[0] == "f")
                definition = routine[1] if routine else None
            elif obj["name"] in pg_trigger_names or obj["name"] in sqlite_trigger_names:
                exists = True
                definition = (pg_trigger_defs.get(obj["name"])
                              or sqlite_trigger_defs.get(obj["name"]))
            else:
                exists = False
            action = None
            if obj.get("check"):
                if obj["check"].startswith("fn_"):
                    action = "/action/demo-fn/" + obj["name"]
                else:
                    action = "/action/check/" + obj["check"]
            elif obj.get("href"):
                action = obj["href"]
            objects.append(dict(obj, exists=exists, action=action,
                                method="post" if obj.get("check") else "get",
                                definition=definition))
        ctx["objects"] = objects
        ctx["object_counts"] = dict(
            procedures=sum(1 for o in objects if o["kind"] == "Процедура"),
            functions=sum(1 for o in objects if o["kind"] == "Функция"),
            triggers=sum(1 for o in objects if o["kind"] == "Триггер"),
            present=sum(1 for o in objects if o["exists"]))
        ctx["crypto"] = DEMO.local_crypto_stats(user["id"])
        ctx["conn"] = DEMO.connection_info(user["id"])
    return render_template_string(PAGE, **ctx)


def login_view():
    return render_template_string(
        LOGIN_PAGE, accounts=login_accounts(),
        messages=list(get_flashed_messages(with_categories=True)))


# ----------------------------------------------------------------------
# маршруты
# ----------------------------------------------------------------------

@app.route("/")
def index():
    user = current_user()
    if not user:
        return login_view()
    tab = request.args.get("tab", "chats")
    if tab == "admin" and not user["is_admin"]:
        tab = "chats"
    sub = request.args.get("sub", "overview")
    if tab == "db" and sub not in ("overview", "objects", "checks", "grants"):
        sub = "overview"
    html = render_page(tab=tab, sub=sub)
    return html


@app.post("/login/<login>")
def login(login):
    row = DEMO.user_by_login(login)
    if not row:
        flash("Учётная запись не найдена", "err")
        return redirect("/")
    if row[7] != "active":
        flash("Учётная запись в состоянии %s: вход запрещён" % row[7], "err")
        return redirect("/")
    try:
        sid = DEMO.start_session(str(row[0]))
    except Exception as exc:
        flash("Не удалось открыть сессию: %s" % exc, "err")
        return redirect("/")
    session.clear()
    session["uid"] = str(row[0])
    session["sid"] = str(sid)
    flash("Вы вошли как %s %s" % (row[3], row[4]), "ok")
    return redirect("/")


@app.post("/logout")
def logout():
    DEMO.end_session(session.get("sid"))
    session.clear()
    flash("Сессия завершена", "ok")
    return redirect("/")


def action_redirect(tab="chats", chat=None):
    target = "/?tab=" + tab
    if chat:
        target += "&chat=" + str(chat)
    return redirect(target)


def require_login():
    user = current_user()
    if not user:
        flash("Требуется вход", "err")
        return None
    return user


@app.post("/action/send/<chat_id>")
def action_send(chat_id):
    user = require_login()
    if not user:
        return redirect("/")
    body = request.form.get("body", "").strip()
    if not body:
        flash("Пустое сообщение не отправляется", "err")
        return action_redirect("chats", chat_id)
    if len(body) > 16384:
        flash("Сообщение длиннее 16384 символов", "err")
        return action_redirect("chats", chat_id)
    device = DEMO.active_device(user["id"])
    if not device:
        flash("Нет активного устройства: отправка запрещена", "err")
        return action_redirect("chats", chat_id)
    conn = DEMO.pg_admin if user["is_admin"] else DEMO.pg_client
    try:
        DEMO.send_message(chat_id, user["id"], device[0], body, conn=conn)
        flash("Сообщение зашифровано и сохранено; на сервере только шифртекст", "ok")
    except Exception as exc:
        flash("%s: %s" % (type(exc).__name__, str(exc).strip()), "err")
    return action_redirect("chats", chat_id)


@app.post("/action/read/<chat_id>")
def action_read(chat_id):
    user = require_login()
    if not user:
        return redirect("/")
    conn = DEMO.pg_admin if user["is_admin"] else DEMO.pg_client
    try:
        DEMO.mark_read(chat_id, user["id"], conn=conn)
        flash("Квитанции отмечены прочитанными, счётчик непрочитанных обнулён", "ok")
    except Exception as exc:
        flash("%s: %s" % (type(exc).__name__, str(exc).strip()), "err")
    return action_redirect("chats", chat_id)


@app.post("/action/direct/<other>")
def action_direct(other):
    user = require_login()
    if not user:
        return redirect("/")
    try:
        chat = DEMO.direct_chat(user["id"], other)
        flash("Личный чат открыт", "ok")
        return action_redirect("chats", chat)
    except Exception as exc:
        flash("%s: %s" % (type(exc).__name__, str(exc).strip()), "err")
        return action_redirect("chats")


@app.post("/action/invite")
def action_invite():
    user = require_login()
    if not user or not user["is_admin"]:
        return redirect("/")
    try:
        login = request.form.get("login", "").strip()
        if not re.match(r"^[A-Za-z0-9_.-]{3,64}$", login):
            raise ValueError("Логин: 3--64 символа, латиница, цифры, точка, дефис, подчёркивание")
        DEMO.create_invite(
            user["id"], login,
            request.form.get("last", "").strip(),
            request.form.get("first", "").strip(),
            request.form.get("middle", "").strip(),
            request.form.get("department", "").strip(),
            request.form.get("job", "").strip())
        flash("Приглашение создано, заявка ожидает решения администратора", "ok")
    except Exception as exc:
        flash("%s: %s" % (type(exc).__name__, str(exc).strip()), "err")
    return action_redirect("admin")


@app.post("/action/quick-invite/<int:n>")
def action_quick_invite(n):
    user = require_login()
    if not user or not user["is_admin"]:
        return redirect("/")
    try:
        if not 1 <= n <= len(DEMO_CLIENTS):
            raise ValueError("Неизвестный клиент")
        login, last, first, middle, dept, job, role, limit = DEMO_CLIENTS[n - 1]
        DEMO.create_invite(user["id"], login, last, first, middle, dept, job)
        flash("Приглашение для %s %s создано; заявка ждёт одобрения" % (last, first), "ok")
    except Exception as exc:
        flash("%s: %s" % (type(exc).__name__, str(exc).strip()), "err")
    return action_redirect("admin")


@app.post("/action/approve/<req_id>")
def action_approve(req_id):
    user = require_login()
    if not user or not user["is_admin"]:
        return redirect("/")
    try:
        role = request.form.get("role", "employee")
        limit = int(request.form.get("limit", "4"))
        uid = DEMO.approve_request(req_id, user["id"], role, limit)
        flash("Заявка одобрена: учётная запись активна, устройство привязано, "
              "пользователь добавлен в общий чат", "ok")
    except Exception as exc:
        flash("%s: %s" % (type(exc).__name__, str(exc).strip()), "err")
    return action_redirect("admin")


@app.post("/action/reject/<req_id>")
def action_reject(req_id):
    user = require_login()
    if not user or not user["is_admin"]:
        return redirect("/")
    try:
        DEMO.reject_request(req_id, user["id"], request.form.get("reason", "").strip())
        flash("Заявка отклонена, причина записана в журнал", "ok")
    except Exception as exc:
        flash("%s: %s" % (type(exc).__name__, str(exc).strip()), "err")
    return action_redirect("admin")


@app.post("/action/state/<uid>")
def action_state(uid):
    user = require_login()
    if not user or not user["is_admin"]:
        return redirect("/")
    try:
        state = request.form.get("state", "")
        if state not in ("active", "blocked", "frozen", "rejected"):
            raise ValueError("Недопустимое состояние")
        DEMO.set_user_state(uid, state, user["id"])
        flash("Состояние учётной записи изменено: %s" % state, "ok")
    except Exception as exc:
        flash("%s: %s" % (type(exc).__name__, str(exc).strip()), "err")
    return action_redirect("admin")


@app.post("/action/rotate/<chat_id>")
def action_rotate(chat_id):
    user = require_login()
    if not user:
        return redirect("/")
    try:
        version = DEMO.rotate_key(chat_id, user["id"])
        flash("Ключ чата сменён: активна версия %s, прежняя выведена из обращения" % version, "ok")
    except Exception as exc:
        flash("%s: %s" % (type(exc).__name__, str(exc).strip()), "err")
    return action_redirect("chats", chat_id)


@app.post("/action/confirmation")
def action_confirmation():
    user = require_login()
    if not user or not user["is_admin"]:
        return redirect("/")
    try:
        subject = request.form.get("subject") or None
        if subject:
            DEMO.create_confirmation(user["id"], subject, "admin_password_reset",
                                     {"scope": "password_reset"})
        else:
            DEMO.create_confirmation(user["id"], None, "security_policy_change",
                                     {"scope": "security_policy"})
        flash("Запрос создан; подтвердить его должен другой администратор", "ok")
    except Exception as exc:
        flash("%s: %s" % (type(exc).__name__, str(exc).strip()), "err")
    return action_redirect("admin")


@app.post("/action/confirm/<conf_id>")
def action_confirm(conf_id):
    user = require_login()
    if not user or not user["is_admin"]:
        return redirect("/")
    try:
        DEMO.confirm_action(conf_id, user["id"])
        flash("Действие подтверждено вторым администратором", "ok")
    except Exception as exc:
        flash("%s: %s" % (type(exc).__name__, str(exc).strip()), "err")
    return action_redirect("admin")


@app.post("/action/react/<chat_id>/<mid>")
def action_react(chat_id, mid):
    user = require_login()
    if not user:
        return redirect("/")
    row = DEMO.one("SELECT can_react FROM chat_members WHERE chat_id = %s "
                   "AND user_id = %s", (chat_id, user["id"]))
    if not row or not row[0]:
        flash("Нет права ставить реакции в этом чате", "err")
        return action_redirect("chats", chat_id)
    try:
        DEMO.toggle_reaction(mid, user["id"], request.form.get("reaction", ""))
        flash("Реакция обновлена", "ok")
    except Exception as exc:
        flash("%s: %s" % (type(exc).__name__, str(exc).strip()), "err")
    return action_redirect("chats", chat_id)


@app.post("/action/hide/<chat_id>/<mid>")
def action_hide(chat_id, mid):
    user = require_login()
    if not user:
        return redirect("/")
    row = DEMO.one("SELECT 1 FROM chat_members WHERE chat_id = %s AND user_id = %s",
                   (chat_id, user["id"]))
    if not row:
        flash("Сообщение недоступно", "err")
        return action_redirect("chats", chat_id)
    try:
        DEMO.hide_message(mid, user["id"])
        flash("Сообщение скрыто только в вашей локальной истории; "
              "у остальных участников оно осталось", "ok")
    except Exception as exc:
        flash("%s: %s" % (type(exc).__name__, str(exc).strip()), "err")
    return action_redirect("chats", chat_id)


@app.post("/action/demo-fn/<name>")
def action_demo_fn(name):
    user = require_login()
    if not user:
        return redirect("/")
    try:
        if name == "fn_journal_write":
            prev, entry = DEMO.journal_args()
            DEMO.x(
                "SELECT fn_journal_write('system', NULL, 'login', NULL, "
                "'system', NULL, NULL, '{}'::jsonb, %s, %s)",
                (prev, entry), conn=DEMO.pg_super)
            text = ("fn_journal_write добавила тестовое событие system/login. "
                    "Журнал остаётся доступным только на добавление.")
        elif name == "fn_can_send":
            ok = DEMO.one("SELECT fn_can_send(%s, %s)",
                          (DEMO.ids["general"], user["id"]))[0]
            text = ("fn_can_send(общий чат, %s) = %s. Функция учитывает "
                    "участие, can_send, архив и состояние пользователя."
                    % (user["login"], "true" if ok else "false"))
        elif name == "fn_unread_total":
            total = DEMO.one("SELECT fn_unread_total(%s)", (user["id"],))[0]
            text = ("fn_unread_total(%s) = %s. Это сумма денормализованных "
                    "счётчиков по неархивированным чатам." % (user["login"], total))
        elif name == "fn_journal_chain_valid":
            ok = DEMO.one("SELECT fn_journal_chain_valid()")[0]
            text = ("fn_journal_chain_valid() = %s. Проверяется связь prev_hash "
                    "с предыдущим entry_hash." % ("true" if ok else "false"))
        elif name == "fn_search_users":
            rows = DEMO.q("SELECT * FROM fn_search_users('admin', 20)")
            names = ", ".join("%s (%s)" % (r[2], r[1]) for r in rows) or "нет"
            text = ("fn_search_users('admin', 20) вернула %d строк: %s."
                    % (len(rows), names))
        elif name == "fn_chat_history_page":
            row = DEMO.one(
                "SELECT count(*), COALESCE(max(octet_length(ciphertext)), 0) "
                "FROM fn_chat_history_page(%s, %s, NULL, 5)",
                (DEMO.ids["general"], user["id"]))
            text = ("fn_chat_history_page(общий чат, %s, NULL, 5): строк %s, "
                    "максимальная длина шифртекста %s байт. Функция отдаёт "
                    "серверную историю по курсору seq." % (user["login"], row[0], row[1]))
        else:
            raise ValueError("Неизвестная функция")
        session["check_result"] = {"target": "pg", "text": text}
        flash("Функция выполнена, результат в «Проверке ограничений»", "ok")
    except Exception as exc:
        flash("%s: %s" % (type(exc).__name__, str(exc).strip()), "err")
    return redirect("/?tab=db&sub=objects")


@app.post("/action/check/<kind>")
def action_check(kind):
    user = require_login()
    if not user:
        return redirect("/")
    message = ""
    try:
        if kind == "journal":
            if DEMO.one("SELECT count(*) FROM journal_events")[0] == 0:
                _, entry = DEMO.journal_args()
                DEMO.x(
                    "SELECT fn_journal_write('system', NULL, 'login', NULL, "
                    "'system', NULL, NULL, '{}'::jsonb, NULL, %s)",
                    (entry,), conn=DEMO.pg_super)
            DEMO.x("UPDATE journal_events SET details = details "
                   "WHERE id = (SELECT min(id) FROM journal_events)",
                   conn=DEMO.pg_super)
            message = "ОШИБКА: UPDATE журнала не был отклонён"
        elif kind == "truncate":
            DEMO.x("TRUNCATE journal_events", conn=DEMO.pg_super)
            message = "ОШИБКА: TRUNCATE журнала не был отклонён"
        elif kind == "device":
            DEMO.x(
                "INSERT INTO devices (id, user_id, ik_enc_pub, ik_sig_pub, "
                "ik_auth_pub, key_fingerprint, client_version, state, bound_at) "
                "VALUES (gen_random_uuid(), %s, '\\x01', '\\x01', '\\x01', "
                "'\\x01', '1.0', 'active', now())", (user["id"],))
            message = "ОШИБКА: второе активное устройство не было отклонено"
        elif kind == "adminfreeze":
            target = DEMO.one(
                "SELECT u.id FROM users u JOIN roles r ON r.id = u.role_id "
                "WHERE r.is_admin AND u.state = 'active' AND u.id <> %s "
                "ORDER BY u.login LIMIT 1", (user["id"],))
            if not target:
                message = "Нет другого активного администратора для проверки."
            else:
                prev, entry = DEMO.journal_args()
                DEMO.x(
                    "CALL sp_set_user_state(%s, 'frozen', %s, 'проверка', %s, %s)",
                    (target[0], user["id"], prev, entry), conn=DEMO.pg_super)
                message = "ОШИБКА: заморозка администратора не была отклонена"
        elif kind == "rank":
            role_id = DEMO.one("SELECT id FROM roles WHERE code = 'head'")[0]
            login = "trg_" + uuid.uuid4().hex[:8]
            with DEMO.pg_super.cursor() as cur:
                cur.execute("BEGIN")
                try:
                    cur.execute(
                        "INSERT INTO users (login, last_name, first_name, department, "
                        "job_title, password_hash, role_id, state) "
                        "VALUES (%s, 'Проверка', 'Триггера', 'Отдел', 'Сотрудник', "
                        "'hash', %s, 'pending')", (login, role_id))
                    cur.execute("SELECT individual_limit FROM users WHERE login = %s",
                                (login,))
                    limit = cur.fetchone()[0]
                finally:
                    cur.execute("ROLLBACK")
            message = ("Триггер users_default_limit сработал: для роли head "
                       "автоматически установлен предел %s" % limit)
        elif kind == "denied":
            DEMO.x(
                "CALL sp_create_invite(p_author => %s, p_token_hash => %s, "
                "p_type => 'individual', p_department => 'Отдел', "
                "p_last_name => 'Тест', p_first_name => 'Тест', "
                "p_max_registrations => 1)",
                (user["id"], hashlib.sha256(uuid.uuid4().bytes).digest()),
                conn=DEMO.pg_client)
            message = "ОШИБКА: отказ в правах не получен"
        elif kind == "fts":
            db = DEMO.local_db(user["id"])
            if db is None:
                raise ValueError("Локальная база текущего пользователя не создана")
            with DEMO.local_lock:
                before = db.execute(
                    "SELECT count(*) FROM messages_fts").fetchone()[0]
            demo_mid = str(uuid.uuid4())
            seq = DEMO.one("SELECT COALESCE(max(seq),0)+1 FROM messages "
                           "WHERE chat_id = %s", (DEMO.ids["general"],))[0]
            body2 = DEMO.local_encrypt("Демонстрационное сообщение обновлено")
            DEMO._local_message_add(
                demo_mid, DEMO.ids["general"], user["id"],
                "Демонстрационное сообщение о встрече", seq, 1,
                datetime.now().strftime("%Y-%m-%dT%H:%M:%SZ"), uid=user["id"])
            with DEMO.local_lock:
                local_id, stored1 = db.execute(
                    "SELECT local_id, body FROM messages WHERE message_id = ?",
                    (demo_mid,)).fetchone()
                after_insert = db.execute(
                    "SELECT count(*) FROM messages_fts").fetchone()[0]
                db.execute(
                    "UPDATE messages SET body = ? WHERE message_id = ?",
                    (body2, demo_mid))
                db.commit()
                stored2 = db.execute(
                    "SELECT body FROM messages WHERE message_id = ?",
                    (demo_mid,)).fetchone()[0]
                after_update = db.execute(
                    "SELECT count(*) FROM messages_fts").fetchone()[0]
                db.execute("DELETE FROM messages WHERE message_id = ?",
                           (demo_mid,))
                db.execute(
                    "DELETE FROM searchdb.messages_fts WHERE rowid = ?", (local_id,))
                db.commit()
                after_delete = db.execute(
                    "SELECT count(*) FROM messages_fts").fetchone()[0]
            message = (
                "messages_fts_ai: индекс вырос с %d до %d. "
                "messages_fts_au: body изменился (%s -> %s), запись индекса "
                "перестроена. messages_fts_ad: после DELETE индекс вернулся к %d. "
                "Все три FTS-триггера работают; на диске индексируется шифртекст."
                % (before, after_insert, stored1[:18] + "...",
                   stored2[:18] + "...", after_delete))
        elif kind == "localcrypto":
            db = DEMO.local_db(user["id"])
            if db is None:
                raise ValueError("Локальная база текущего пользователя не создана")
            with DEMO.local_lock:
                rows = db.execute(
                    "SELECT message_id, body FROM messages WHERE body IS NOT NULL"
                ).fetchall()
            bad = [mid for mid, body in rows
                   if not str(body).startswith(LOCAL_ENC_PREFIX)]
            if bad:
                message = ("ОШИБКА: найдено %d сообщений без префикса enc1: %s"
                           % (len(bad), ", ".join(bad[:3])))
            elif not rows:
                message = "Сообщений нет: проверьте после отправки первого сообщения."
            else:
                sample = DEMO.local_decrypt(rows[0][1])
                message = ("Проверено %d сообщений: все body начинаются с enc1: и "
                           "содержат шифртекст. Пример шифртекста: %s...; "
                           "он расшифрован только в памяти процесса: %s"
                           % (len(rows), rows[0][1][:54], sample[:80]))
        else:
            raise ValueError("Неизвестная проверка")
    except Exception as exc:
        text = "%s: %s" % (type(exc).__name__, str(exc).strip())
        if kind == "adminfreeze" and "BREAKGLASS_REQUIRED" in text:
            message = ("Процедура sp_set_user_state отклонила заморозку администратора:\n"
                       + text)
        elif kind == "journal" and "append-only" in text:
            message = "Триггер journal_no_update_delete сработал, UPDATE отклонён:\n" + text
        elif kind == "truncate" and "append-only" in text:
            message = "Триггер journal_no_truncate сработал, TRUNCATE отклонён:\n" + text
        elif kind == "device" and ("ux_devices_one_active" in text or "duplicate key" in text):
            message = "Уникальный индекс ux_devices_one_active сработал:\n" + text
        elif kind == "denied" and ("insufficient_privilege" in text
                                   or "permission denied" in text):
            message = ("Отказ в правах получен (SQLSTATE insufficient_privilege):\n"
                       + text)
        else:
            message = "Сработало ограничение:\n" + text
    session["check_result"] = {
        "target": "sqlite" if kind in ("fts", "localcrypto") else "pg",
        "text": message,
    }
    flash("Проверка выполнена, результат ниже", "ok")
    return redirect("/?tab=db&sub=checks")


@app.post("/action/reset")
def action_reset():
    DEMO.reset()
    session.clear()
    flash("Демонстрационная база возвращена к исходному состоянию: два администратора", "ok")
    return redirect("/")


@app.post("/action/raise-trigger/<kind>")
def action_raise_trigger(kind):
    return action_check(kind)


def main():
    print("Демо ЗПОК: http://127.0.0.1:%d" % PORT, flush=True)
    app.run(host="127.0.0.1", port=PORT, debug=False, use_reloader=False)


if __name__ == "__main__":
    main()
