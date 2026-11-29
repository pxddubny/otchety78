#!/usr/bin/env python3
"""Создание локальной БД клиента ЗПОК и проверка её работы.

  python3 create_client_db.py [путь_к_файлу]      (по умолчанию zpok_client.db)

1. Создаёт файл БД из schema_client.sql (база не должна существовать).
2. Прогоняет проверки на копии в памяти: ограничения, каскады, полнотекстовый
   поиск по-русски, обновление индекса при скрытии сообщения.

Файл создаётся обычным SQLite. В приложении тот же файл schema_client.sql
выполняют на соединении SQLCipher после `PRAGMA key` (см. заголовок схемы).
"""
import pathlib
import sqlite3
import sys

HERE = pathlib.Path(__file__).parent
SCHEMA = (HERE / "schema_client.sql").read_text(encoding="utf-8")


def must_fail(conn, sql, params=(), kind=sqlite3.IntegrityError):
    try:
        conn.execute(sql, params)
    except kind:
        return
    raise AssertionError(f"ожидалась ошибка: {sql[:60]}")


def self_test():
    c = sqlite3.connect(":memory:")
    c.executescript(SCHEMA)
    c.execute("PRAGMA foreign_keys = ON")

    tables = [r[0] for r in c.execute(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' "
        "AND name NOT LIKE 'messages_fts%' ORDER BY name")]
    print(f"таблиц: {len(tables)} (+ виртуальная messages_fts)")

    def add_user(uid, name):
        c.execute("INSERT INTO known_users (user_id, login, display_name) VALUES (?, ?, ?)", (uid, uid, name))

    # учётная запись установки: профиль пользователя берётся из known_users
    must_fail(c, "INSERT INTO account (id, user_id, device_id, server_url) "
                 "VALUES (1, 'u-me', 'dev-1', 'https://zpok.local')")
    print("OK: учётная запись требует профиль пользователя в known_users")
    add_user("u-me", "Иван")
    c.execute("INSERT INTO account (id, user_id, device_id, server_url) "
              "VALUES (1, 'u-me', 'dev-1', 'https://zpok.local')")
    add_user("u-anna", "Анна")
    must_fail(c, "INSERT INTO account (id, user_id, device_id, server_url) "
                 "VALUES (2, 'u-anna', 'dev-2', 'https://zpok.local')")
    print("OK: в account допускается одна строка")

    # чат: права и собеседник лежат в chat_members
    c.execute("INSERT INTO chats (chat_id, type, current_key_version, joined_at) "
              "VALUES ('c1', 'direct', 1, '2026-11-26T10:00:00Z')")
    must_fail(c, "INSERT INTO chats (chat_id, type, joined_at) VALUES ('c2', 'group', '2026-11-26T10:00:00Z')")
    print("OK: у группы обязательно название, у личного чата его нет")
    for uid in ("u-me", "u-anna"):
        c.execute("INSERT INTO chat_members (chat_id, user_id, can_send, can_react, joined_at) "
                  "VALUES ('c1', ?, 1, 1, '2026-11-26T10:00:00Z')", (uid,))
    c.execute("INSERT INTO chat_keys (chat_id, version, chat_key) VALUES ('c1', 1, x'00')")

    def add_message(mid, author, body):
        c.execute("INSERT INTO messages (message_id, chat_id, author_id, key_version, body, sent_at) "
                  "VALUES (?, 'c1', ?, 1, ?, '2026-11-26T10:01:00Z')", (mid, author, body))

    add_message("m1", "u-anna", "Привет, коллеги! Отчёт по проекту готов.")
    add_message("m2", "u-anna", "Встреча перенесена на завтра")
    must_fail(c, "INSERT INTO messages (message_id, chat_id, author_id, key_version, body, sent_at) "
                 "VALUES ('m3', 'c1', 'u-anna', 7, 'x', '2026-11-26T10:02:00Z')")
    print("OK: сообщение требует существующую версию ключа чата")

    # человек не в «контактах»: профиль создаётся автоматически при первой встрече
    must_fail(c, "INSERT INTO messages (message_id, chat_id, author_id, key_version, body, sent_at) "
                 "VALUES ('m4', 'c1', 'u-new', 1, 'x', '2026-11-26T10:03:00Z')")
    add_user("u-new", "Новый коллега")
    add_message("m4", "u-new", "Добрый день")
    print("OK: автор сообщения должен быть в known_users, профиль добавляется при первой встрече")

    def found(q):
        return [r[0] for r in c.execute(
            "SELECT m.message_id FROM messages_fts f JOIN messages m ON m.local_id = f.rowid "
            "WHERE messages_fts MATCH ? ORDER BY m.local_id", (q,))]
    assert found("привет") == ["m1"], found("привет")
    assert found("отчёт") == ["m1"] and found("встреча") == ["m2"]
    assert found("проект*") == ["m1"]
    print("OK: полнотекстовый поиск по-русски (регистр не важен, префиксы работают)")

    c.execute("UPDATE messages SET body = NULL, self_deleted_at = '2026-11-26T11:00:00Z' WHERE message_id = 'm1'")
    assert found("привет") == []
    print("OK: сообщение, удалённое из своей истории, исчезает из поискового индекса")
    must_fail(c, "UPDATE messages SET self_deleted_at = NULL WHERE message_id = 'm1'")
    print("OK: body = NULL допустим только у удалённых сообщений")

    c.execute("INSERT INTO attachments (attachment_id, message_id, file_name, content_type, size_bytes, attachment_key) "
              "VALUES ('a1', 'm2', 'отчёт.pdf', 'application/pdf', 1024, x'01')")
    c.execute("INSERT INTO outbox (kind, message_id, payload) VALUES ('message', 'm2', x'02')")
    c.execute("DELETE FROM messages WHERE message_id = 'm2'")
    assert c.execute("SELECT count(*) FROM attachments").fetchone()[0] == 0
    assert c.execute("SELECT count(*) FROM outbox").fetchone()[0] == 0
    assert found("встреча") == []
    print("OK: удаление сообщения каскадом убирает вложения, очередь и запись индекса")

    assert c.execute("PRAGMA integrity_check").fetchone()[0] == "ok"
    assert c.execute("PRAGMA foreign_key_check").fetchall() == []
    print("OK: integrity_check и foreign_key_check")


def main():
    path = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "zpok_client.db")
    if path.exists():
        sys.exit(f"{path} уже существует, удалите файл или укажите другой путь")
    conn = sqlite3.connect(path)
    conn.executescript(SCHEMA)
    conn.close()
    print(f"создана локальная БД: {path}")
    self_test()
    print("все проверки пройдены")


if __name__ == "__main__":
    main()
