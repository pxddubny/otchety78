-- ============================================================================
-- ЗПОК: локальная база данных клиентского приложения (Wails + Go)
-- СУБД: SQLite 3.37+ (таблицы STRICT, полнотекстовый индекс FTS5).
--
-- Шифрование: в ТЗ (4.1.4) -- встроенными средствами встраиваемой СУБД, AES-256.
-- Для SQLite это SQLCipher: ключ базы приложение берёт из защищённого хранилища ОС
-- и передаёт в `PRAGMA key` сразу после открытия соединения, до выполнения этого файла.
-- Требования СТБ 34.101.31 на локальную базу не распространяются (ТЗ 4.1.4).
--
-- Здесь хранится то, что сервер хранит только в виде шифртекста: расшифрованные
-- сообщения и вложения, ключи чатов, ключи личности устройства, отпечатки ключей
-- корреспондентов. Поиск по истории выполняется только здесь (ТЗ 4.2.2).
--
-- Соглашения: идентификаторы -- UUID в TEXT; время -- ISO 8601 UTC в TEXT;
-- логические значения -- INTEGER 0/1. Разборщик диаграмм gen_diagrams.py читает этот файл.
-- ============================================================================

PRAGMA foreign_keys = ON;
PRAGMA user_version = 1;

-- ---------------------------------------------------------------------------
-- 1. Известные пользователи и контроль неизменности ключей корреспондентов
-- ---------------------------------------------------------------------------
-- Локальный кэш профилей всех пользователей, о которых клиент знает: участники чатов,
-- авторы сообщений, найденные в каталоге, он сам. Это не «список контактов»:
-- добавлять собеседника в какой-либо список не нужно. Запись создаётся автоматически,
-- когда клиент впервые встречает пользователя (получил список участников чата или
-- сообщение), поэтому любой автор и участник всегда есть в таблице.
CREATE TABLE known_users (
    user_id       TEXT    NOT NULL,
    login         TEXT    NOT NULL,
    display_name  TEXT    NOT NULL,
    department    TEXT,
    job_title     TEXT,
    role_rank     INTEGER,
    state         TEXT    NOT NULL DEFAULT 'active',
    updated_at    TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    CONSTRAINT pk_known_users PRIMARY KEY (user_id),
    CONSTRAINT ck_known_users_state CHECK (state IN ('active', 'frozen', 'blocked'))
) STRICT;

-- Отпечатки ключей корреспондентов: основа предупреждения «ключ изменился»
CREATE TABLE known_user_keys (
    user_id        TEXT    NOT NULL,
    device_id      TEXT    NOT NULL,
    ik_enc_pub     BLOB    NOT NULL,
    ik_sig_pub     BLOB    NOT NULL,
    fingerprint    BLOB    NOT NULL,
    state          TEXT    NOT NULL DEFAULT 'trusted',
    first_seen_at  TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    verified_at    TEXT,
    CONSTRAINT pk_known_user_keys PRIMARY KEY (user_id, device_id),
    CONSTRAINT fk_known_user_keys_user FOREIGN KEY (user_id) REFERENCES known_users (user_id) ON DELETE CASCADE,
    CONSTRAINT ck_known_user_keys_state CHECK (state IN ('trusted', 'changed', 'revoked'))
) STRICT;

CREATE TABLE key_change_alerts (
    id               INTEGER PRIMARY KEY,
    user_id          TEXT    NOT NULL,
    old_fingerprint  BLOB,
    new_fingerprint  BLOB    NOT NULL,
    detected_at      TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    acknowledged_at  TEXT,
    CONSTRAINT fk_key_alerts_user FOREIGN KEY (user_id) REFERENCES known_users (user_id) ON DELETE CASCADE
) STRICT;

-- ---------------------------------------------------------------------------
-- 2. Учётная запись установки, настройки, ключи личности
-- ---------------------------------------------------------------------------
-- Ровно одна строка: пользователь и устройство, к которым привязана эта установка.
-- Профиль пользователя (логин, ФИО, должность) берётся из known_users.
CREATE TABLE account (
    id                       INTEGER NOT NULL,
    user_id                  TEXT    NOT NULL,
    device_id                TEXT    NOT NULL,
    server_url               TEXT    NOT NULL,
    server_cert_fingerprint  BLOB,
    last_event_id            INTEGER NOT NULL DEFAULT 0,
    created_at               TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    CONSTRAINT pk_account PRIMARY KEY (id),
    CONSTRAINT uq_account_user UNIQUE (user_id),
    CONSTRAINT uq_account_device UNIQUE (device_id),
    CONSTRAINT fk_account_user FOREIGN KEY (user_id) REFERENCES known_users (user_id),
    CONSTRAINT ck_account_single CHECK (id = 1)
) STRICT;

CREATE TABLE account_settings (
    account_id     INTEGER NOT NULL,
    name           TEXT    NOT NULL,
    setting_value  TEXT    NOT NULL,
    CONSTRAINT pk_account_settings PRIMARY KEY (account_id, name),
    CONSTRAINT fk_settings_account FOREIGN KEY (account_id) REFERENCES account (id) ON DELETE CASCADE
) STRICT;

-- Ключи личности этого устройства: шифрования, подписи, аутентификации
CREATE TABLE identity_keys (
    account_id   INTEGER NOT NULL,
    kind         TEXT    NOT NULL,
    public_key   BLOB    NOT NULL,
    private_key  BLOB    NOT NULL,
    created_at   TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    CONSTRAINT pk_identity_keys PRIMARY KEY (account_id, kind),
    CONSTRAINT fk_identity_account FOREIGN KEY (account_id) REFERENCES account (id) ON DELETE CASCADE,
    CONSTRAINT ck_identity_kind CHECK (kind IN ('enc', 'sig', 'auth'))
) STRICT;

-- ---------------------------------------------------------------------------
-- 3. Чаты, участники, ключи чатов
-- ---------------------------------------------------------------------------
-- Права пользователя в чате (в том числе свои) лежат в chat_members; здесь только
-- локальное состояние: счётчик непрочитанных, архив, курсор синхронизации.
-- Собеседник личного чата -- второй участник в chat_members.
CREATE TABLE chats (
    chat_id              TEXT    NOT NULL,
    type                 TEXT    NOT NULL,
    title                TEXT,
    current_key_version  INTEGER,
    unread_count         INTEGER NOT NULL DEFAULT 0,
    archived             INTEGER NOT NULL DEFAULT 0,
    last_seq             INTEGER NOT NULL DEFAULT 0,
    last_message_at      TEXT,
    joined_at            TEXT    NOT NULL,
    CONSTRAINT pk_chats PRIMARY KEY (chat_id),
    CONSTRAINT ck_chats_type CHECK (type IN ('direct', 'group')),
    CONSTRAINT ck_chats_shape CHECK ((type = 'direct' AND title IS NULL)
                                     OR (type = 'group' AND title IS NOT NULL)),
    CONSTRAINT ck_chats_flags CHECK (archived IN (0, 1) AND unread_count >= 0)
) STRICT;

-- Ключ чата, полученный из конверта (на сервере: chat_key_envelopes) и расшифрованный
-- ключом этого устройства
CREATE TABLE chat_keys (
    chat_id      TEXT    NOT NULL,
    version      INTEGER NOT NULL,
    chat_key     BLOB    NOT NULL,
    state        TEXT    NOT NULL DEFAULT 'active',
    received_at  TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    CONSTRAINT pk_chat_keys PRIMARY KEY (chat_id, version),
    CONSTRAINT fk_chat_keys_chat FOREIGN KEY (chat_id) REFERENCES chats (chat_id) ON DELETE CASCADE,
    CONSTRAINT ck_chat_keys_state CHECK (state IN ('active', 'retired')),
    CONSTRAINT ck_chat_keys_version CHECK (version >= 1)
) STRICT;

CREATE TABLE chat_members (
    chat_id            TEXT    NOT NULL,
    user_id            TEXT    NOT NULL,
    is_owner           INTEGER NOT NULL DEFAULT 0,
    can_send           INTEGER NOT NULL DEFAULT 0,
    can_react          INTEGER NOT NULL DEFAULT 0,
    can_manage_rights  INTEGER NOT NULL DEFAULT 0,
    can_delete_others  INTEGER NOT NULL DEFAULT 0,
    joined_at          TEXT    NOT NULL,
    CONSTRAINT pk_chat_members PRIMARY KEY (chat_id, user_id),
    CONSTRAINT fk_members_chat FOREIGN KEY (chat_id) REFERENCES chats (chat_id) ON DELETE CASCADE,
    CONSTRAINT fk_members_user FOREIGN KEY (user_id) REFERENCES known_users (user_id),
    CONSTRAINT ck_members_flags CHECK (is_owner IN (0, 1) AND can_send IN (0, 1) AND can_react IN (0, 1)
                                       AND can_manage_rights IN (0, 1) AND can_delete_others IN (0, 1))
) STRICT;

-- ---------------------------------------------------------------------------
-- 4. Сообщения, вложения, отметки доставки и прочтения, реакции
-- ---------------------------------------------------------------------------
-- local_id -- устойчивый rowid для внешнего содержимого FTS5; message_id генерирует
-- клиент, он же уходит на сервер (повторная отправка не создаёт дубликатов).
-- body = NULL, если сообщение удалено для всех (deleted_at) или из своей истории (self_deleted_at).
CREATE TABLE messages (
    local_id         INTEGER PRIMARY KEY,
    message_id       TEXT    NOT NULL,
    chat_id          TEXT    NOT NULL,
    seq              INTEGER,
    author_id        TEXT    NOT NULL,
    key_version      INTEGER NOT NULL,
    body             TEXT,
    state            TEXT    NOT NULL DEFAULT 'sending',
    is_forwarded     INTEGER NOT NULL DEFAULT 0,
    signature_valid  INTEGER,
    sent_at          TEXT    NOT NULL,
    deleted_at       TEXT,
    self_deleted_at        TEXT,
    CONSTRAINT uq_messages_id UNIQUE (message_id),
    CONSTRAINT uq_messages_chat_seq UNIQUE (chat_id, seq),
    CONSTRAINT fk_messages_chat FOREIGN KEY (chat_id) REFERENCES chats (chat_id) ON DELETE CASCADE,
    CONSTRAINT fk_messages_author FOREIGN KEY (author_id) REFERENCES known_users (user_id),
    CONSTRAINT fk_messages_key FOREIGN KEY (chat_id, key_version) REFERENCES chat_keys (chat_id, version),
    CONSTRAINT ck_messages_state CHECK (state IN ('sending', 'sent', 'delivered', 'read', 'failed')),
    CONSTRAINT ck_messages_flags CHECK (is_forwarded IN (0, 1) AND (signature_valid IS NULL OR signature_valid IN (0, 1))),
    CONSTRAINT ck_messages_body CHECK (body IS NOT NULL OR deleted_at IS NOT NULL OR self_deleted_at IS NOT NULL)
) STRICT;

CREATE TABLE attachments (
    attachment_id   TEXT    NOT NULL,
    message_id      TEXT    NOT NULL,
    file_name       TEXT    NOT NULL,
    content_type    TEXT    NOT NULL,
    size_bytes      INTEGER NOT NULL,
    attachment_key  BLOB    NOT NULL,
    local_path      TEXT,
    download_state  TEXT    NOT NULL DEFAULT 'remote',
    mac_valid       INTEGER,
    created_at      TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    CONSTRAINT pk_attachments PRIMARY KEY (attachment_id),
    CONSTRAINT fk_attachments_message FOREIGN KEY (message_id) REFERENCES messages (message_id) ON DELETE CASCADE,
    CONSTRAINT ck_attachments_size CHECK (size_bytes > 0),
    CONSTRAINT ck_attachments_state CHECK (download_state IN ('remote', 'downloading', 'ready', 'failed')),
    CONSTRAINT ck_attachments_mac CHECK (mac_valid IS NULL OR mac_valid IN (0, 1))
) STRICT;

CREATE TABLE message_receipts (
    message_id    TEXT NOT NULL,
    user_id       TEXT NOT NULL,
    delivered_at  TEXT,
    read_at       TEXT,
    CONSTRAINT pk_message_receipts PRIMARY KEY (message_id, user_id),
    CONSTRAINT fk_receipts_message FOREIGN KEY (message_id) REFERENCES messages (message_id) ON DELETE CASCADE,
    CONSTRAINT fk_receipts_user FOREIGN KEY (user_id) REFERENCES known_users (user_id)
) STRICT;

CREATE TABLE message_reactions (
    message_id  TEXT NOT NULL,
    user_id     TEXT NOT NULL,
    reaction    TEXT NOT NULL,
    CONSTRAINT pk_message_reactions PRIMARY KEY (message_id, user_id, reaction),
    CONSTRAINT fk_reactions_message FOREIGN KEY (message_id) REFERENCES messages (message_id) ON DELETE CASCADE,
    CONSTRAINT fk_reactions_user FOREIGN KEY (user_id) REFERENCES known_users (user_id),
    CONSTRAINT ck_reactions_len CHECK (length(reaction) BETWEEN 1 AND 16)
) STRICT;

-- ---------------------------------------------------------------------------
-- 5. Очередь отправки и локальные уведомления
-- ---------------------------------------------------------------------------
-- Действия, не отправленные на сервер из-за потери связи (ТЗ 4.1.3)
CREATE TABLE outbox (
    id                INTEGER PRIMARY KEY,
    kind              TEXT    NOT NULL,
    message_id        TEXT,
    payload           BLOB    NOT NULL,
    attempts          INTEGER NOT NULL DEFAULT 0,
    next_attempt_at   TEXT,
    last_error        TEXT,
    created_at        TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    CONSTRAINT fk_outbox_message FOREIGN KEY (message_id) REFERENCES messages (message_id) ON DELETE CASCADE,
    CONSTRAINT ck_outbox_kind CHECK (kind IN ('message', 'attachment', 'receipt', 'reaction', 'delete')),
    CONSTRAINT ck_outbox_attempts CHECK (attempts >= 0)
) STRICT;

CREATE TABLE local_notifications (
    id          INTEGER PRIMARY KEY,
    event_type  TEXT    NOT NULL,
    chat_id     TEXT,
    message_id  TEXT,
    title       TEXT    NOT NULL,
    created_at  TEXT    NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    shown_at    TEXT,
    read_at     TEXT,
    CONSTRAINT fk_notif_chat FOREIGN KEY (chat_id) REFERENCES chats (chat_id) ON DELETE CASCADE,
    CONSTRAINT fk_notif_message FOREIGN KEY (message_id) REFERENCES messages (message_id) ON DELETE CASCADE
) STRICT;

-- ---------------------------------------------------------------------------
-- 6. Полнотекстовый индекс по истории сообщений (локальный поиск)
-- ---------------------------------------------------------------------------
CREATE VIRTUAL TABLE messages_fts USING fts5(
    body,
    content = 'messages',
    content_rowid = 'local_id',
    tokenize = 'unicode61 remove_diacritics 2'
);

CREATE TRIGGER messages_fts_ai AFTER INSERT ON messages BEGIN
    INSERT INTO messages_fts (rowid, body) VALUES (new.local_id, new.body);
END;

CREATE TRIGGER messages_fts_ad AFTER DELETE ON messages BEGIN
    INSERT INTO messages_fts (messages_fts, rowid, body) VALUES ('delete', old.local_id, old.body);
END;

CREATE TRIGGER messages_fts_au AFTER UPDATE OF body ON messages BEGIN
    INSERT INTO messages_fts (messages_fts, rowid, body) VALUES ('delete', old.local_id, old.body);
    INSERT INTO messages_fts (rowid, body) VALUES (new.local_id, new.body);
END;

-- ---------------------------------------------------------------------------
-- 7. Индексы
-- ---------------------------------------------------------------------------
CREATE INDEX ix_messages_chat_time   ON messages (chat_id, sent_at);
CREATE INDEX ix_messages_unsent      ON messages (state) WHERE state IN ('sending', 'failed');
CREATE INDEX ix_attachments_message  ON attachments (message_id);
CREATE INDEX ix_members_user         ON chat_members (user_id);
CREATE INDEX ix_outbox_next          ON outbox (next_attempt_at);
CREATE INDEX ix_notifications_unread ON local_notifications (created_at) WHERE read_at IS NULL;
CREATE INDEX ix_key_alerts_open      ON key_change_alerts (user_id) WHERE acknowledged_at IS NULL;
