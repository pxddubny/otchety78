#import "../lib/stp2024.typ"

#stp2024.appendix(type:[обязательное], title:[Схема базы данных на языке SQL])[
  #stp2024.listing[Структура серверной базы данных (schema.sql)][
```
-- ============================================================================
-- ЗПОК: защищённая платформа оперативных коммуникаций
-- Физическая модель БД, PostgreSQL 14+ (gen_random_uuid() встроен с 13)
--
-- Источник истины для диаграмм: gen_diagrams.py разбирает этот файл.
-- Соглашения (их использует и разборщик диаграмм):
--   * PK, UNIQUE, FOREIGN KEY, CHECK -- только табличными ограничениями;
--   * один столбец на строку;
--   * сообщения, вложения и ключи хранятся только в виде шифртекста.
-- ============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Перечисляемые типы
-- ---------------------------------------------------------------------------
CREATE TYPE user_state          AS ENUM ('pending', 'active', 'frozen', 'blocked', 'rejected');
CREATE TYPE user_creation_method AS ENUM ('invite', 'direct', 'break_glass');
CREATE TYPE invite_type         AS ENUM ('individual', 'department');
CREATE TYPE invite_state        AS ENUM ('active', 'revoked', 'exhausted', 'expired');
CREATE TYPE request_state       AS ENUM ('pending', 'approved', 'rejected', 'expired', 'cancelled', 'completed');
CREATE TYPE device_state        AS ENUM ('pending', 'active', 'revoked');
CREATE TYPE session_state       AS ENUM ('pending', 'active', 'ended');
CREATE TYPE session_end_reason  AS ENUM ('expired', 'logout', 'password_changed', 'role_changed',
                                         'admin_terminated', 'device_revoked', 'user_blocked');
CREATE TYPE admin_action_type   AS ENUM ('admin_device_transfer', 'admin_membership_change',
                                         'admin_password_reset', 'security_policy_change');
CREATE TYPE chat_type           AS ENUM ('direct', 'group');
CREATE TYPE key_version_state   AS ENUM ('active', 'retired');
CREATE TYPE notification_event  AS ENUM ('new_message', 'registration_request', 'transfer_request',
                                         'transfer_decision', 'group_rights_changed', 'role_changed',
                                         'registration_approved', 'device_revoked', 'account_frozen',
                                         'correspondent_key_changed');
CREATE TYPE journal_actor_kind  AS ENUM ('user', 'break_glass', 'system');
CREATE TYPE journal_action      AS ENUM ('registration_decision', 'transfer_decision', 'account_created',
                                         'account_state_changed', 'role_or_limit_changed',
                                         'invite_created', 'invite_revoked', 'login', 'logout',
                                         'login_failed', 'password_changed', 'recovery_phrase_changed',
                                         'sudo_activated', 'sudo_ended', 'device_bound', 'device_revoked',
                                         'session_terminated', 'ip_allowlist_changed',
                                         'chat_members_changed', 'group_rights_changed',
                                         'chat_archived', 'chat_restored', 'group_owner_transferred',
                                         'message_deleted', 'correspondent_key_changed',
                                         'security_policy_changed', 'admin_confirmation',
                                         'break_glass_action');
CREATE TYPE event_severity      AS ENUM ('debug', 'info', 'warning', 'error', 'critical');

-- ---------------------------------------------------------------------------
-- 2. Учётные записи, роли, настройки
-- ---------------------------------------------------------------------------
CREATE TABLE roles (
    id          smallint    GENERATED ALWAYS AS IDENTITY,
    code        text        NOT NULL,
    title       text        NOT NULL,
    rank        integer     NOT NULL,
    is_admin    boolean     NOT NULL DEFAULT false,
    CONSTRAINT pk_roles      PRIMARY KEY (id),
    CONSTRAINT uq_roles_code UNIQUE (code),
    CONSTRAINT ck_roles_rank CHECK (rank >= 1)
);

CREATE TABLE users (
    id                uuid                  NOT NULL DEFAULT gen_random_uuid(),
    role_id           smallint,
    login             text                  NOT NULL,
    last_name         text                  NOT NULL,
    first_name        text                  NOT NULL,
    middle_name       text,
    department        text                  NOT NULL,
    job_title         text                  NOT NULL,
    email             text,
    password_hash     text                  NOT NULL,
    individual_limit  integer,
    can_invite        boolean               NOT NULL DEFAULT false,
    state             user_state            NOT NULL DEFAULT 'pending',
    creation_method   user_creation_method  NOT NULL DEFAULT 'invite',
    created_at        timestamptz           NOT NULL DEFAULT now(),
    activated_at      timestamptz,
    CONSTRAINT pk_users PRIMARY KEY (id),
    CONSTRAINT fk_users_role FOREIGN KEY (role_id) REFERENCES roles (id),
    CONSTRAINT ck_users_login CHECK (login ~ '^[A-Za-z0-9_.-]{3,64}$'),
    CONSTRAINT ck_users_limit CHECK (individual_limit IS NULL OR individual_limit >= 0),
    CONSTRAINT ck_users_role_required CHECK (state IN ('pending', 'rejected')
                                             OR (role_id IS NOT NULL AND individual_limit IS NOT NULL))
);

CREATE TABLE ip_allowlist (
    id           uuid         NOT NULL DEFAULT gen_random_uuid(),
    network      cidr         NOT NULL,
    description  text,
    created_by   uuid         NOT NULL,
    created_at   timestamptz  NOT NULL DEFAULT now(),
    CONSTRAINT pk_ip_allowlist PRIMARY KEY (id),
    CONSTRAINT uq_ip_allowlist_network UNIQUE (network),
    CONSTRAINT fk_ip_allowlist_creator FOREIGN KEY (created_by) REFERENCES users (id)
);

CREATE TABLE security_settings (
    name            text         NOT NULL,
    setting_value   jsonb        NOT NULL,
    description     text,
    updated_by      uuid,
    confirmed_by    uuid,
    updated_at      timestamptz  NOT NULL DEFAULT now(),
    CONSTRAINT pk_security_settings PRIMARY KEY (name),
    CONSTRAINT fk_security_settings_updater FOREIGN KEY (updated_by) REFERENCES users (id),
    CONSTRAINT fk_security_settings_confirmer FOREIGN KEY (confirmed_by) REFERENCES users (id),
    CONSTRAINT ck_security_settings_two_admins CHECK (confirmed_by IS NULL OR confirmed_by <> updated_by)
);

-- ---------------------------------------------------------------------------
-- 3. Приглашения и заявки на регистрацию
-- ---------------------------------------------------------------------------
CREATE TABLE invites (
    id                  uuid          NOT NULL DEFAULT gen_random_uuid(),
    token_hash          bytea         NOT NULL,
    type                invite_type   NOT NULL,
    state               invite_state  NOT NULL DEFAULT 'active',
    department          text          NOT NULL,
    last_name           text,
    first_name          text,
    middle_name         text,
    job_title           text,
    email               text,
    max_registrations   integer       NOT NULL DEFAULT 1,
    used_registrations  integer       NOT NULL DEFAULT 0,
    expires_at          timestamptz   NOT NULL,
    author_id           uuid          NOT NULL,
    created_at          timestamptz   NOT NULL DEFAULT now(),
    revoked_at          timestamptz,
    CONSTRAINT pk_invites PRIMARY KEY (id),
    CONSTRAINT uq_invites_token UNIQUE (token_hash),
    CONSTRAINT fk_invites_author FOREIGN KEY (author_id) REFERENCES users (id),
    CONSTRAINT ck_invites_counts CHECK (max_registrations >= 1
                                        AND used_registrations BETWEEN 0 AND max_registrations),
    CONSTRAINT ck_invites_individual CHECK (type <> 'individual'
                                            OR (max_registrations = 1
                                                AND last_name IS NOT NULL AND first_name IS NOT NULL)),
    CONSTRAINT ck_invites_revoked CHECK ((state = 'revoked') = (revoked_at IS NOT NULL))
);

-- Заявитель создаётся в users со статусом 'pending'; ФИО, логин, подразделение
-- и должность хранятся там, а не дублируются в заявке.
CREATE TABLE registration_requests (
    id                     uuid           NOT NULL DEFAULT gen_random_uuid(),
    invite_id              uuid           NOT NULL,
    user_id                uuid           NOT NULL,
    claimed_qualification  text,
    ip                     inet           NOT NULL,
    client_info            text           NOT NULL,
    state                  request_state  NOT NULL DEFAULT 'pending',
    submitted_at           timestamptz    NOT NULL DEFAULT now(),
    reviewer_id            uuid,
    reviewed_at            timestamptz,
    reject_reason          text,
    CONSTRAINT pk_registration_requests PRIMARY KEY (id),
    CONSTRAINT uq_registration_requests_user UNIQUE (user_id),
    CONSTRAINT fk_regreq_invite FOREIGN KEY (invite_id) REFERENCES invites (id),
    CONSTRAINT fk_regreq_user FOREIGN KEY (user_id) REFERENCES users (id),
    CONSTRAINT fk_regreq_reviewer FOREIGN KEY (reviewer_id) REFERENCES users (id),
    CONSTRAINT ck_regreq_state CHECK (state IN ('pending', 'approved', 'rejected')),
    CONSTRAINT ck_regreq_review_pair CHECK ((reviewer_id IS NULL) = (reviewed_at IS NULL)),
    CONSTRAINT ck_regreq_no_self_approval CHECK (reviewer_id IS NULL OR reviewer_id <> user_id)
);

-- ---------------------------------------------------------------------------
-- 4. Устройства, ключи личности, сессии, вход
-- ---------------------------------------------------------------------------
CREATE TABLE devices (
    id               uuid          NOT NULL,
    user_id          uuid          NOT NULL,
    ik_enc_pub       bytea         NOT NULL,
    ik_sig_pub       bytea         NOT NULL,
    ik_auth_pub      bytea         NOT NULL,
    key_fingerprint  bytea         NOT NULL,
    client_version   text          NOT NULL,
    state            device_state  NOT NULL DEFAULT 'pending',
    bound_at         timestamptz,
    last_seen_at     timestamptz,
    revoked_at       timestamptz,
    created_at       timestamptz   NOT NULL DEFAULT now(),
    CONSTRAINT pk_devices PRIMARY KEY (id),
    CONSTRAINT fk_devices_user FOREIGN KEY (user_id) REFERENCES users (id),
    CONSTRAINT ck_devices_bound CHECK (state = 'pending' OR bound_at IS NOT NULL),
    CONSTRAINT ck_devices_revoked CHECK ((state = 'revoked') = (revoked_at IS NOT NULL))
);

CREATE TABLE device_transfer_requests (
    id                   uuid           NOT NULL DEFAULT gen_random_uuid(),
    user_id              uuid           NOT NULL,
    new_device_id        uuid           NOT NULL,
    state                request_state  NOT NULL DEFAULT 'pending',
    ip                   inet           NOT NULL,
    requested_at         timestamptz    NOT NULL DEFAULT now(),
    reviewer_id          uuid,
    reviewed_at          timestamptz,
    approval_expires_at  timestamptz,
    CONSTRAINT pk_device_transfer_requests PRIMARY KEY (id),
    CONSTRAINT uq_device_transfer_new_device UNIQUE (new_device_id),
    CONSTRAINT fk_transfer_user FOREIGN KEY (user_id) REFERENCES users (id),
    CONSTRAINT fk_transfer_new_device FOREIGN KEY (new_device_id) REFERENCES devices (id),
    CONSTRAINT fk_transfer_reviewer FOREIGN KEY (reviewer_id) REFERENCES users (id),
    CONSTRAINT ck_transfer_review_pair CHECK ((reviewer_id IS NULL) = (reviewed_at IS NULL)),
    CONSTRAINT ck_transfer_no_self_approval CHECK (reviewer_id IS NULL OR reviewer_id <> user_id),
    CONSTRAINT ck_transfer_approval_term CHECK (state <> 'approved' OR approval_expires_at IS NOT NULL)
);

CREATE TABLE key_backups (
    user_id      uuid         NOT NULL,
    version      integer      NOT NULL,
    kdf_salt     bytea        NOT NULL,
    kdf_params   jsonb        NOT NULL,
    ciphertext   bytea        NOT NULL,
    mac          bytea        NOT NULL,
    uploaded_at  timestamptz  NOT NULL DEFAULT now(),
    CONSTRAINT pk_key_backups PRIMARY KEY (user_id, version),
    CONSTRAINT fk_key_backups_user FOREIGN KEY (user_id) REFERENCES users (id) ON DELETE CASCADE,
    CONSTRAINT ck_key_backups_version CHECK (version >= 1)
);

CREATE TABLE sessions (
    id                   uuid           NOT NULL DEFAULT gen_random_uuid(),
    user_id              uuid           NOT NULL,
    device_id            uuid           NOT NULL,
    token_hash           bytea,
    state                session_state  NOT NULL DEFAULT 'pending',
    started_at           timestamptz    NOT NULL DEFAULT now(),
    last_activity_at     timestamptz    NOT NULL DEFAULT now(),
    idle_expires_at      timestamptz    NOT NULL,
    absolute_expires_at  timestamptz    NOT NULL,
    sudo_until           timestamptz,
    ended_at             timestamptz,
    end_reason           session_end_reason,
    CONSTRAINT pk_sessions PRIMARY KEY (id),
    CONSTRAINT uq_sessions_token UNIQUE (token_hash),
    CONSTRAINT fk_sessions_user FOREIGN KEY (user_id) REFERENCES users (id),
    CONSTRAINT fk_sessions_device FOREIGN KEY (device_id) REFERENCES devices (id),
    CONSTRAINT ck_sessions_token CHECK (state = 'pending' OR token_hash IS NOT NULL),
    CONSTRAINT ck_sessions_end_reason CHECK ((state = 'ended') = (end_reason IS NOT NULL)),
    CONSTRAINT ck_sessions_ended_at CHECK ((state = 'ended') = (ended_at IS NOT NULL))
);

CREATE TABLE login_challenges (
    id          uuid         NOT NULL DEFAULT gen_random_uuid(),
    user_id     uuid         NOT NULL,
    device_id   uuid         NOT NULL,
    session_id  uuid         NOT NULL,
    nonce       bytea        NOT NULL,
    issued_at   timestamptz  NOT NULL DEFAULT now(),
    expires_at  timestamptz  NOT NULL,
    used_at     timestamptz,
    CONSTRAINT pk_login_challenges PRIMARY KEY (id),
    CONSTRAINT uq_login_challenges_nonce UNIQUE (nonce),
    CONSTRAINT fk_challenges_user FOREIGN KEY (user_id) REFERENCES users (id),
    CONSTRAINT fk_challenges_device FOREIGN KEY (device_id) REFERENCES devices (id),
    CONSTRAINT fk_challenges_session FOREIGN KEY (session_id) REFERENCES sessions (id)
);

CREATE TABLE login_attempts (
    id             bigint       GENERATED ALWAYS AS IDENTITY,
    user_id        uuid,
    login_entered  text         NOT NULL,
    device_id      uuid,
    ip             inet         NOT NULL,
    success        boolean      NOT NULL,
    attempted_at   timestamptz  NOT NULL DEFAULT now(),
    CONSTRAINT pk_login_attempts PRIMARY KEY (id),
    CONSTRAINT fk_attempts_user FOREIGN KEY (user_id) REFERENCES users (id),
    CONSTRAINT fk_attempts_device FOREIGN KEY (device_id) REFERENCES devices (id)
);

CREATE TABLE password_reset_tokens (
    id          uuid         NOT NULL DEFAULT gen_random_uuid(),
    user_id     uuid         NOT NULL,
    issued_by   uuid         NOT NULL,
    token_hash  bytea        NOT NULL,
    issued_at   timestamptz  NOT NULL DEFAULT now(),
    expires_at  timestamptz  NOT NULL,
    used_at     timestamptz,
    CONSTRAINT pk_password_reset_tokens PRIMARY KEY (id),
    CONSTRAINT uq_password_reset_token UNIQUE (token_hash),
    CONSTRAINT fk_reset_user FOREIGN KEY (user_id) REFERENCES users (id),
    CONSTRAINT fk_reset_issuer FOREIGN KEY (issued_by) REFERENCES users (id)
);

-- Подтверждения административных действий по матрице Б.2 (второй администратор)
CREATE TABLE admin_confirmations (
    id               uuid               NOT NULL DEFAULT gen_random_uuid(),
    action_type      admin_action_type  NOT NULL,
    initiator_id     uuid               NOT NULL,
    subject_user_id  uuid,
    confirmer_id     uuid,
    state            request_state      NOT NULL DEFAULT 'pending',
    payload          jsonb,
    created_at       timestamptz        NOT NULL DEFAULT now(),
    resolved_at      timestamptz,
    CONSTRAINT pk_admin_confirmations PRIMARY KEY (id),
    CONSTRAINT fk_admconf_initiator FOREIGN KEY (initiator_id) REFERENCES users (id),
    CONSTRAINT fk_admconf_subject FOREIGN KEY (subject_user_id) REFERENCES users (id),
    CONSTRAINT fk_admconf_confirmer FOREIGN KEY (confirmer_id) REFERENCES users (id),
    CONSTRAINT ck_admconf_distinct CHECK (confirmer_id IS NULL
                                          OR (confirmer_id <> initiator_id
                                              AND confirmer_id IS DISTINCT FROM subject_user_id)),
    CONSTRAINT ck_admconf_resolved CHECK (state = 'pending' OR resolved_at IS NOT NULL)
);

-- ---------------------------------------------------------------------------
-- 5. Чаты, участники, ключи чата
-- ---------------------------------------------------------------------------
CREATE TABLE chats (
    id                         uuid         NOT NULL DEFAULT gen_random_uuid(),
    type                       chat_type    NOT NULL,
    title                      text,
    direct_user_low            uuid,
    direct_user_high           uuid,
    current_key_version        integer,
    default_can_send           boolean      NOT NULL DEFAULT false,
    default_can_react          boolean      NOT NULL DEFAULT false,
    default_can_manage_rights  boolean      NOT NULL DEFAULT false,
    default_can_delete_others  boolean      NOT NULL DEFAULT false,
    created_by                 uuid         NOT NULL,
    created_at                 timestamptz  NOT NULL DEFAULT now(),
    CONSTRAINT pk_chats PRIMARY KEY (id),
    CONSTRAINT uq_chats_direct_pair UNIQUE (direct_user_low, direct_user_high),
    CONSTRAINT fk_chats_creator FOREIGN KEY (created_by) REFERENCES users (id),
    CONSTRAINT fk_chats_direct_low FOREIGN KEY (direct_user_low) REFERENCES users (id),
    CONSTRAINT fk_chats_direct_high FOREIGN KEY (direct_user_high) REFERENCES users (id),
    CONSTRAINT ck_chats_shape CHECK (
        (type = 'group' AND title IS NOT NULL
                        AND direct_user_low IS NULL AND direct_user_high IS NULL)
        OR
        (type = 'direct' AND title IS NULL
                         AND direct_user_low IS NOT NULL AND direct_user_high IS NOT NULL
                         AND direct_user_low < direct_user_high))
);

CREATE TABLE chat_key_versions (
    chat_id     uuid               NOT NULL,
    version     integer            NOT NULL,
    state       key_version_state  NOT NULL DEFAULT 'active',
    created_by  uuid               NOT NULL,
    created_at  timestamptz        NOT NULL DEFAULT now(),
    CONSTRAINT pk_chat_key_versions PRIMARY KEY (chat_id, version),
    CONSTRAINT fk_ckv_chat FOREIGN KEY (chat_id) REFERENCES chats (id) ON DELETE CASCADE,
    CONSTRAINT fk_ckv_creator FOREIGN KEY (created_by) REFERENCES users (id),
    CONSTRAINT ck_ckv_version CHECK (version >= 1)
);

-- Циклическая ссылка chats <-> chat_key_versions: проверяется в конце транзакции
ALTER TABLE chats
    ADD CONSTRAINT fk_chats_current_key FOREIGN KEY (id, current_key_version)
    REFERENCES chat_key_versions (chat_id, version) DEFERRABLE INITIALLY DEFERRED;

CREATE TABLE chat_key_envelopes (
    chat_id              uuid         NOT NULL,
    key_version          integer      NOT NULL,
    recipient_device_id  uuid         NOT NULL,
    recipient_id         uuid         NOT NULL,
    wrapped_key          bytea        NOT NULL,
    revoked              boolean      NOT NULL DEFAULT false,
    created_at           timestamptz  NOT NULL DEFAULT now(),
    CONSTRAINT pk_chat_key_envelopes PRIMARY KEY (chat_id, key_version, recipient_device_id),
    CONSTRAINT fk_envelopes_version FOREIGN KEY (chat_id, key_version)
        REFERENCES chat_key_versions (chat_id, version) ON DELETE CASCADE,
    CONSTRAINT fk_envelopes_device FOREIGN KEY (recipient_device_id) REFERENCES devices (id),
    CONSTRAINT fk_envelopes_user FOREIGN KEY (recipient_id) REFERENCES users (id)
);

CREATE TABLE chat_members (
    chat_id            uuid         NOT NULL,
    user_id            uuid         NOT NULL,
    is_owner           boolean      NOT NULL DEFAULT false,
    can_send           boolean      NOT NULL DEFAULT false,
    can_react          boolean      NOT NULL DEFAULT false,
    can_manage_rights  boolean      NOT NULL DEFAULT false,
    can_delete_others  boolean      NOT NULL DEFAULT false,
    unread_count       integer      NOT NULL DEFAULT 0,
    archived           boolean      NOT NULL DEFAULT false,
    joined_at          timestamptz  NOT NULL DEFAULT now(),
    CONSTRAINT pk_chat_members PRIMARY KEY (chat_id, user_id),
    CONSTRAINT fk_members_chat FOREIGN KEY (chat_id) REFERENCES chats (id) ON DELETE CASCADE,
    CONSTRAINT fk_members_user FOREIGN KEY (user_id) REFERENCES users (id),
    CONSTRAINT ck_members_unread CHECK (unread_count >= 0),
    CONSTRAINT ck_members_owner_rights CHECK (NOT is_owner OR (can_send AND can_react
                                              AND can_manage_rights AND can_delete_others))
);

-- ---------------------------------------------------------------------------
-- 6. Сообщения, вложения, отметки доставки и прочтения, реакции
-- ---------------------------------------------------------------------------
CREATE TABLE messages (
    id                uuid         NOT NULL DEFAULT gen_random_uuid(),
    seq               bigint       GENERATED ALWAYS AS IDENTITY,
    chat_id           uuid         NOT NULL,
    author_id         uuid         NOT NULL,
    signer_device_id  uuid         NOT NULL,
    key_version       integer      NOT NULL,
    ciphertext        bytea,
    mac               bytea,
    signature         bytea,
    is_forwarded      boolean      NOT NULL DEFAULT false,
    sent_at           timestamptz  NOT NULL DEFAULT now(),
    deleted_at        timestamptz,
    deleted_by        uuid,
    CONSTRAINT pk_messages PRIMARY KEY (id),
    CONSTRAINT uq_messages_seq UNIQUE (seq),
    CONSTRAINT fk_messages_chat FOREIGN KEY (chat_id) REFERENCES chats (id),
    CONSTRAINT fk_messages_author FOREIGN KEY (author_id) REFERENCES users (id),
    CONSTRAINT fk_messages_signer FOREIGN KEY (signer_device_id) REFERENCES devices (id),
    CONSTRAINT fk_messages_key_version FOREIGN KEY (chat_id, key_version)
        REFERENCES chat_key_versions (chat_id, version),
    CONSTRAINT fk_messages_deleted_by FOREIGN KEY (deleted_by) REFERENCES users (id),
    CONSTRAINT ck_messages_deleted_pair CHECK ((deleted_at IS NULL) = (deleted_by IS NULL)),
    CONSTRAINT ck_messages_payload CHECK (deleted_at IS NOT NULL
        OR (ciphertext IS NOT NULL AND mac IS NOT NULL AND signature IS NOT NULL))
);

-- Удаление сообщения из своей истории (ТЗ 4.2.2): история остальных участников не меняется.
-- Удаление для всех участников хранится в messages (deleted_at, deleted_by).
CREATE TABLE message_self_deletions (
    message_id  uuid         NOT NULL,
    user_id     uuid         NOT NULL,
    deleted_at  timestamptz  NOT NULL DEFAULT now(),
    CONSTRAINT pk_message_self_deletions PRIMARY KEY (message_id, user_id),
    CONSTRAINT fk_self_deletions_message FOREIGN KEY (message_id) REFERENCES messages (id) ON DELETE CASCADE,
    CONSTRAINT fk_self_deletions_user FOREIGN KEY (user_id) REFERENCES users (id)
);

CREATE TABLE attachments (
    id                    uuid         NOT NULL DEFAULT gen_random_uuid(),
    message_id            uuid         NOT NULL,
    file_name_ciphertext  bytea        NOT NULL,
    content_type          text         NOT NULL,
    size_bytes            bigint       NOT NULL,
    wrapped_key           bytea        NOT NULL,
    mac                   bytea        NOT NULL,
    storage_path          text         NOT NULL,
    uploaded_at           timestamptz  NOT NULL DEFAULT now(),
    CONSTRAINT pk_attachments PRIMARY KEY (id),
    CONSTRAINT uq_attachments_path UNIQUE (storage_path),
    CONSTRAINT fk_attachments_message FOREIGN KEY (message_id) REFERENCES messages (id) ON DELETE CASCADE,
    CONSTRAINT ck_attachments_size CHECK (size_bytes > 0)
);

CREATE TABLE message_receipts (
    message_id    uuid         NOT NULL,
    user_id       uuid         NOT NULL,
    delivered_at  timestamptz,
    read_at       timestamptz,
    CONSTRAINT pk_message_receipts PRIMARY KEY (message_id, user_id),
    CONSTRAINT fk_receipts_message FOREIGN KEY (message_id) REFERENCES messages (id) ON DELETE CASCADE,
    CONSTRAINT fk_receipts_user FOREIGN KEY (user_id) REFERENCES users (id),
    CONSTRAINT ck_receipts_order CHECK (read_at IS NULL OR delivered_at IS NOT NULL)
);

CREATE TABLE message_reactions (
    message_id  uuid         NOT NULL,
    user_id     uuid         NOT NULL,
    reaction    text         NOT NULL,
    created_at  timestamptz  NOT NULL DEFAULT now(),
    CONSTRAINT pk_message_reactions PRIMARY KEY (message_id, user_id, reaction),
    CONSTRAINT fk_reactions_message FOREIGN KEY (message_id) REFERENCES messages (id) ON DELETE CASCADE,
    CONSTRAINT fk_reactions_user FOREIGN KEY (user_id) REFERENCES users (id),
    CONSTRAINT ck_reactions_length CHECK (char_length(reaction) BETWEEN 1 AND 16)
);

-- ---------------------------------------------------------------------------
-- 7. Уведомления, журналы
-- ---------------------------------------------------------------------------
CREATE TABLE notifications (
    id                 uuid                NOT NULL DEFAULT gen_random_uuid(),
    recipient_id       uuid                NOT NULL,
    event_type         notification_event  NOT NULL,
    related_chat_id    uuid,
    related_object_id  uuid,
    created_at         timestamptz         NOT NULL DEFAULT now(),
    delivered_at       timestamptz,
    CONSTRAINT pk_notifications PRIMARY KEY (id),
    CONSTRAINT fk_notifications_recipient FOREIGN KEY (recipient_id) REFERENCES users (id),
    CONSTRAINT fk_notifications_chat FOREIGN KEY (related_chat_id) REFERENCES chats (id)
);

-- Журнал действий: только добавление (см. триггеры ниже). Цепочка хэшей
-- prev_hash -> entry_hash считается приложением (belt-hash).
CREATE TABLE journal_events (
    id               bigint               GENERATED ALWAYS AS IDENTITY,
    occurred_at      timestamptz          NOT NULL DEFAULT now(),
    actor_kind       journal_actor_kind   NOT NULL DEFAULT 'user',
    actor_id         uuid,
    action           journal_action       NOT NULL,
    subject_user_id  uuid,
    object_type      text,
    object_id        uuid,
    session_id       uuid,
    ip               inet,
    details          jsonb,
    prev_hash        bytea,
    entry_hash       bytea                NOT NULL,
    CONSTRAINT pk_journal_events PRIMARY KEY (id),
    CONSTRAINT fk_journal_actor FOREIGN KEY (actor_id) REFERENCES users (id),
    CONSTRAINT fk_journal_subject FOREIGN KEY (subject_user_id) REFERENCES users (id),
    CONSTRAINT fk_journal_session FOREIGN KEY (session_id) REFERENCES sessions (id),
    CONSTRAINT ck_journal_actor CHECK (actor_kind <> 'user' OR actor_id IS NOT NULL)
);

CREATE TABLE technical_events (
    id           bigint          GENERATED ALWAYS AS IDENTITY,
    occurred_at  timestamptz     NOT NULL DEFAULT now(),
    component    text            NOT NULL,
    severity     event_severity  NOT NULL,
    message      text            NOT NULL,
    details      jsonb,
    CONSTRAINT pk_technical_events PRIMARY KEY (id)
);

-- ---------------------------------------------------------------------------
-- 8. Индексы
-- ---------------------------------------------------------------------------
CREATE UNIQUE INDEX ux_users_login            ON users (lower(login)) WHERE state <> 'rejected';
CREATE INDEX        ix_users_role             ON users (role_id);
-- Поиск пользователей по началу логина или фамилии/имени (без учёта регистра).
-- text_pattern_ops нужен, чтобы LIKE 'иван%' использовал индекс при любой локали.
-- Запрос должен содержать условие state = 'active' (индексы частичные).
CREATE INDEX        ix_users_search_login     ON users (lower(login) text_pattern_ops) WHERE state = 'active';
CREATE INDEX        ix_users_search_name      ON users (lower(last_name) text_pattern_ops, lower(first_name) text_pattern_ops) WHERE state = 'active';
CREATE UNIQUE INDEX ux_devices_one_active     ON devices (user_id) WHERE state = 'active';
CREATE INDEX        ix_devices_user           ON devices (user_id);
CREATE INDEX        ix_sessions_user_live     ON sessions (user_id) WHERE state <> 'ended';
CREATE INDEX        ix_sessions_device        ON sessions (device_id);
CREATE INDEX        ix_challenges_session     ON login_challenges (session_id);
CREATE INDEX        ix_attempts_user_time     ON login_attempts (user_id, attempted_at DESC);
CREATE INDEX        ix_attempts_ip_time       ON login_attempts (ip, attempted_at DESC);
CREATE INDEX        ix_regreq_pending         ON registration_requests (submitted_at) WHERE state = 'pending';
CREATE INDEX        ix_transfer_pending       ON device_transfer_requests (requested_at) WHERE state = 'pending';
CREATE INDEX        ix_invites_author         ON invites (author_id);
CREATE UNIQUE INDEX ux_chat_members_one_owner ON chat_members (chat_id) WHERE is_owner;
CREATE INDEX        ix_chat_members_user      ON chat_members (user_id);
CREATE INDEX        ix_envelopes_recipient    ON chat_key_envelopes (recipient_id, chat_id, key_version);
CREATE INDEX        ix_messages_chat_seq      ON messages (chat_id, seq);
CREATE INDEX        ix_attachments_message    ON attachments (message_id);
CREATE INDEX        ix_receipts_unread        ON message_receipts (user_id) WHERE read_at IS NULL;
CREATE INDEX        ix_notifications_pending  ON notifications (recipient_id, created_at) WHERE delivered_at IS NULL;
CREATE INDEX        ix_journal_time           ON journal_events (occurred_at);
CREATE INDEX        ix_journal_actor          ON journal_events (actor_id);
CREATE INDEX        ix_journal_subject        ON journal_events (subject_user_id);
CREATE INDEX        ix_technical_time         ON technical_events (occurred_at);

-- ---------------------------------------------------------------------------
-- 9. Триггеры
-- ---------------------------------------------------------------------------
-- 9.1. Индивидуальный предел по умолчанию = ранг роли - 1; сбрасывается при смене роли
CREATE FUNCTION trg_users_default_limit() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    role_rank integer;
BEGIN
    IF NEW.role_id IS NULL THEN
        RETURN NEW;
    END IF;
    IF TG_OP = 'INSERT' THEN
        IF NEW.individual_limit IS NULL THEN
            SELECT rank INTO role_rank FROM roles WHERE id = NEW.role_id;
            NEW.individual_limit := role_rank - 1;
        END IF;
    ELSIF NEW.role_id IS DISTINCT FROM OLD.role_id
          AND NEW.individual_limit IS NOT DISTINCT FROM OLD.individual_limit THEN
        SELECT rank INTO role_rank FROM roles WHERE id = NEW.role_id;
        NEW.individual_limit := role_rank - 1;
    END IF;
    RETURN NEW;
END
$$;

CREATE TRIGGER users_default_limit
    BEFORE INSERT OR UPDATE OF role_id ON users
    FOR EACH ROW EXECUTE FUNCTION trg_users_default_limit();

-- 9.2. Журнал действий неизменяем: UPDATE, DELETE и TRUNCATE запрещены
CREATE FUNCTION trg_journal_append_only() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'journal_events is append-only: % is forbidden', TG_OP
        USING ERRCODE = 'integrity_constraint_violation';
END
$$;

CREATE TRIGGER journal_no_update_delete
    BEFORE UPDATE OR DELETE ON journal_events
    FOR EACH ROW EXECUTE FUNCTION trg_journal_append_only();

CREATE TRIGGER journal_no_truncate
    BEFORE TRUNCATE ON journal_events
    FOR EACH STATEMENT EXECUTE FUNCTION trg_journal_append_only();

-- ---------------------------------------------------------------------------
-- 10. Комментарии к таблицам
-- ---------------------------------------------------------------------------
COMMENT ON TABLE roles                    IS 'Роли и их ранги (ранг 1 = высшая должность)';
COMMENT ON TABLE users                    IS 'Учётные записи; заявитель хранится со статусом pending до решения администратора';
COMMENT ON TABLE ip_allowlist             IS 'Белый список IP-подсетей для административных действий и приглашений';
COMMENT ON TABLE security_settings        IS 'Параметры политики безопасности; изменение подтверждает второй администратор';
COMMENT ON TABLE invites                  IS 'Приглашения (хранится только хэш токена)';
COMMENT ON TABLE registration_requests    IS 'Заявки на регистрацию, подаваемые по приглашению';
COMMENT ON TABLE devices                  IS 'Устройства и открытые ключи личности; активное устройство одно на пользователя';
COMMENT ON TABLE device_transfer_requests IS 'Заявки на перенос учётной записи на новое устройство';
COMMENT ON TABLE key_backups              IS 'Зашифрованный резервный набор ключей личности (версии)';
COMMENT ON TABLE sessions                 IS 'Серверные сессии (хранится хэш непрозрачного токена), sudo-режим';
COMMENT ON TABLE login_challenges         IS 'Одноразовые запросы подтверждения владения ключом личности';
COMMENT ON TABLE login_attempts           IS 'Попытки входа для ограничения частоты и блокировки';
COMMENT ON TABLE password_reset_tokens    IS 'Одноразовые токены сброса пароля, выпускаемые администратором';
COMMENT ON TABLE admin_confirmations      IS 'Подтверждения административных действий вторым администратором (матрица Б.2)';
COMMENT ON TABLE chats                    IS 'Личные чаты и группы';
COMMENT ON TABLE chat_key_versions        IS 'Версии ключа чата (смена при изменении состава)';
COMMENT ON TABLE chat_key_envelopes       IS 'Ключ чата, завёрнутый открытым ключом устройства получателя';
COMMENT ON TABLE chat_members             IS 'Участники чата и их права';
COMMENT ON TABLE messages                 IS 'Сообщения: на сервере только шифртекст, имитовставка и подпись';
COMMENT ON TABLE message_self_deletions   IS 'Удаление сообщения из своей истории (у остальных участников сообщение остаётся)';
COMMENT ON TABLE attachments              IS 'Вложения: метаданные, ключ вложения и путь к зашифрованному файлу';
COMMENT ON TABLE message_receipts         IS 'Квитанции доставки и прочтения по каждому получателю';
COMMENT ON TABLE message_reactions        IS 'Реакции участников на сообщения';
COMMENT ON TABLE notifications            IS 'Уведомления пользователям и администраторам';
COMMENT ON TABLE journal_events           IS 'Неизменяемый журнал действий с цепочкой хэшей';
COMMENT ON TABLE technical_events         IS 'Журнал технических событий и ошибок компонентов';

COMMIT;
```
  ]
]

#stp2024.appendix(type:[обязательное], title:[Схема локальной базы данных клиента])[
  #stp2024.listing[Структура локальной базы данных (schema\_client.sql)][
```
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
```
  ]
]

#stp2024.appendix(type:[обязательное], title:[Хранимые процедуры и функции])[
  #stp2024.listing[Серверная логика (procedures.sql)][
```
-- ============================================================================
-- ЗПОК: серверная логика на языке PL/pgSQL (PostgreSQL 14+)
--
-- Дополнение к zpok-db/schema.sql. Применяется ПОСЛЕ schema.sql и seed.sql:
--   psql -v ON_ERROR_STOP=1 -d zpok -f procedures.sql
--
-- Соглашения:
--   * хэши токенов, цепочка хэшей журнала и шифртексты передаёт клиент --
--     база данных не вычисляет криптографические функции сама;
--   * каждая процедура рассчитана на вызов внутри транзакции приложения;
--   * проверки прав продублированы в процедурах, чтобы обойти их нельзя было
--     даже при прямом достухе прикладной роли к таблицам.
-- ============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. Вспомогательные функции
-- ---------------------------------------------------------------------------

-- Запись события в неизменяемый журнал. Хэши prev_hash и entry_hash
-- вычисляются приложением (belt-hash), БД только проверяет их наличие.
CREATE OR REPLACE FUNCTION fn_journal_write(
    p_actor_kind  journal_actor_kind,
    p_actor_id    uuid,
    p_action      journal_action,
    p_subject_id  uuid,
    p_object_type text,
    p_object_id   uuid,
    p_ip          inet,
    p_details     jsonb,
    p_prev_hash   bytea,
    p_entry_hash  bytea
) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO journal_events (
        actor_kind, actor_id, action, subject_user_id, object_type, object_id,
        ip, details, prev_hash, entry_hash
    ) VALUES (
        p_actor_kind, p_actor_id, p_action, p_subject_id, p_object_type, p_object_id,
        p_ip, p_details, p_prev_hash, p_entry_hash
    );
END
$$;

-- Проверка прав на отправку сообщения: активный пользователь --
 участник чата с правом can_send и неархивированный чат.
CREATE OR REPLACE FUNCTION fn_can_send(p_chat uuid, p_user uuid)
RETURNS boolean
LANGUAGE sql STABLE AS $$
    SELECT EXISTS (
        SELECT 1
        FROM chat_members m
        JOIN users u ON u.id = m.user_id
        WHERE m.chat_id = p_chat
          AND m.user_id = p_user
          AND m.can_send
          AND NOT m.archived
          AND u.state = 'active'
    );
$$;

-- Суммарное число непрочитанных сообщений пользователя
-- (счётчики поддерживаются приложением, функция -- удобная точка чтения).
CREATE OR REPLACE FUNCTION fn_unread_total(p_user uuid)
RETURNS integer
LANGUAGE sql STABLE AS $$
    SELECT COALESCE(sum(unread_count), 0)::integer
    FROM chat_members
    WHERE user_id = p_user AND NOT archived;
$$;

-- Проверка непрерывности цепочки хэшей журнала:
-- prev_hash каждой записи должен совпадать с entry_hash предыдущей.
CREATE OR REPLACE FUNCTION fn_journal_chain_valid()
RETURNS boolean
LANGUAGE sql STABLE AS $$
    SELECT COALESCE(bool_and(ok), true)
    FROM (
        SELECT (prev_hash IS NOT DISTINCT FROM lag(entry_hash) OVER (ORDER BY id)) AS ok
        FROM journal_events
    ) s;
$$;

-- Поиск пользователей по началу логина или фамилии. Обязательное условие
-- state = 'active' позволяет использовать частичные индексы schema.sql.
CREATE OR REPLACE FUNCTION fn_search_users(p_prefix text, p_limit integer DEFAULT 20)
RETURNS TABLE (user_id uuid, login text, display_name text, job_title text)
LANGUAGE sql STABLE AS $$
    SELECT u.id, u.login, u.last_name || ' ' || u.first_name, u.job_title
    FROM users u
    WHERE u.state = 'active'
      AND char_length(p_prefix) >= 2
      AND (lower(u.login) LIKE lower(p_prefix) || '%'
           OR lower(u.last_name) LIKE lower(p_prefix) || '%')
    ORDER BY u.login
    LIMIT least(greatest(p_limit, 1), 20);
$$;

-- Страница истории чата с курсором по seq (вместо OFFSET).
-- Удалённые для всех сообщения остаются как «заглушки»; сообщения,
-- скрытые только у данного пользователя, из выдачи исключаются.
CREATE OR REPLACE FUNCTION fn_chat_history_page(
    p_chat       uuid,
    p_user       uuid,
    p_before_seq bigint DEFAULT NULL,
    p_limit      integer DEFAULT 20
)
RETURNS TABLE (
    message_id  uuid,
    seq         bigint,
    author_id   uuid,
    key_version integer,
    ciphertext  bytea,
    mac         bytea,
    signature   bytea,
    sent_at     timestamptz
)
LANGUAGE sql STABLE AS $$
    SELECT m.id, m.seq, m.author_id, m.key_version,
           m.ciphertext, m.mac, m.signature, m.sent_at
    FROM messages m
    WHERE m.chat_id = p_chat
      AND (p_before_seq IS NULL OR m.seq < p_before_seq)
      AND NOT EXISTS (
          SELECT 1 FROM message_self_deletions d
          WHERE d.message_id = m.id AND d.user_id = p_user
      )
    ORDER BY m.seq DESC
    LIMIT least(greatest(p_limit, 1), 100);
$$;

-- ---------------------------------------------------------------------------
-- 2. Хранимые процедуры
-- ---------------------------------------------------------------------------

-- 2.1. Создание приглашения. В базе хранится только хэш токена.
CREATE OR REPLACE PROCEDURE sp_create_invite(
    p_author            uuid,
    p_token_hash        bytea,
    p_type              invite_type,
    p_department        text,
    p_max_registrations integer DEFAULT 1,
    p_ttl_hours         integer DEFAULT 72,
    p_last_name         text DEFAULT NULL,
    p_first_name        text DEFAULT NULL,
    p_middle_name       text DEFAULT NULL,
    p_job_title         text DEFAULT NULL,
    p_email             text DEFAULT NULL,
    p_ip                inet DEFAULT NULL,
    p_prev_hash         bytea DEFAULT NULL,
    p_entry_hash        bytea DEFAULT '\x00'
)
LANGUAGE plpgsql AS $$
DECLARE
    v_can_invite boolean;
    v_invite_id  uuid;
BEGIN
    SELECT u.can_invite OR r.is_admin INTO v_can_invite
    FROM users u LEFT JOIN roles r ON r.id = u.role_id
    WHERE u.id = p_author AND u.state = 'active';

    IF NOT COALESCE(v_can_invite, false) THEN
        RAISE EXCEPTION 'пользователь % не может создавать приглашения', p_author
            USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF p_max_registrations < 1 OR p_ttl_hours < 1 THEN
        RAISE EXCEPTION 'некорректные параметры приглашения'
            USING ERRCODE = 'check_violation';
    END IF;
    IF p_type = 'individual' AND (p_last_name IS NULL OR p_first_name IS NULL) THEN
        RAISE EXCEPTION 'персональное приглашение требует фамилии и имени'
            USING ERRCODE = 'check_violation';
    END IF;

    INSERT INTO invites (
        token_hash, type, state, department, last_name, first_name, middle_name,
        job_title, email, max_registrations, used_registrations, expires_at, author_id
    ) VALUES (
        p_token_hash, p_type, 'active', p_department, p_last_name, p_first_name,
        p_middle_name, p_job_title, p_email, p_max_registrations, 0,
        now() + make_interval(hours => p_ttl_hours), p_author
    ) RETURNING id INTO v_invite_id;

    PERFORM fn_journal_write('user', p_author, 'invite_created', NULL,
                          'invites', v_invite_id, p_ip,
                          jsonb_build_object('type', p_type, 'max', p_max_registrations),
                          p_prev_hash, p_entry_hash);
END
$$;

-- 2.2. Одобрение заявки на регистрацию: заявитель становится активным,
-- счётчик использованных регистраций увеличивается, уведомление -- заявителю.
CREATE OR REPLACE PROCEDURE sp_approve_registration_request(
    p_request   uuid,
    p_reviewer  uuid,
    p_role_id   smallint,
    p_limit     integer,
    p_prev_hash bytea DEFAULT NULL,
    p_entry_hash bytea DEFAULT '\x00'
)
LANGUAGE plpgsql AS $$
DECLARE
    v_user_id  uuid;
    v_invite   uuid;
    v_is_admin boolean;
BEGIN
    SELECT r.user_id, r.invite_id INTO v_user_id, v_invite
    FROM registration_requests r
    WHERE r.id = p_request AND r.state = 'pending'
    FOR UPDATE;

    IF v_user_id IS NULL THEN
        RAISE EXCEPTION 'заявка % не найдена или уже рассмотрена', p_request
            USING ERRCODE = 'no_data_found';
    END IF;
    IF v_user_id = p_reviewer THEN
        RAISE EXCEPTION 'самоподтверждение заявки запрещено'
            USING ERRCODE = 'check_violation';
    END IF;

    SELECT r.is_admin INTO v_is_admin
    FROM users u JOIN roles r ON r.id = u.role_id
    WHERE u.id = p_reviewer AND u.state = 'active';

    IF NOT COALESCE(v_is_admin, false) THEN
        RAISE EXCEPTION 'решение по заявке принимает только администратор'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    UPDATE registration_requests
    SET state = 'approved', reviewer_id = p_reviewer, reviewed_at = now()
    WHERE id = p_request;

    UPDATE users
    SET state = 'active', role_id = p_role_id, individual_limit = p_limit,
        activated_at = now()
    WHERE id = v_user_id;

    UPDATE invites
    SET used_registrations = used_registrations + 1,
        state = CASE WHEN used_registrations + 1 >= max_registrations
                     THEN 'exhausted'::invite_state ELSE state END
    WHERE id = v_invite;

    INSERT INTO notifications (recipient_id, event_type, related_object_id)
    VALUES (v_user_id, 'registration_approved', p_request);

    PERFORM fn_journal_write('user', p_reviewer, 'registration_decision', v_user_id,
                          'registration_requests', p_request, NULL,
                          jsonb_build_object('decision', 'approved'),
                          p_prev_hash, p_entry_hash);
END
$$;

-- 2.3. Отправка сообщения: проверка прав, вставка шифртекста, квитанции,
-- счётчики непрочитанных и уведомления остальных участников.
CREATE OR REPLACE PROCEDURE sp_send_message(
    p_chat        uuid,
    p_author      uuid,
    p_device      uuid,
    p_key_version integer,
    p_ciphertext  bytea,
    p_mac         bytea,
    p_signature   bytea,
    p_forwarded   boolean DEFAULT false,
    p_entry_hash  bytea DEFAULT '\x00'
)
LANGUAGE plpgsql AS $$
DECLARE
    v_message_id uuid;
    v_recipient  uuid;
BEGIN
    IF NOT fn_can_send(p_chat, p_author) THEN
        RAISE EXCEPTION 'пользователь % не может писать в чат %', p_author, p_chat
            USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM devices
        WHERE id = p_device AND user_id = p_author AND state = 'active'
    ) THEN
        RAISE EXCEPTION 'устройство % не привязано к пользователю', p_device
            USING ERRCODE = 'check_violation';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM chat_key_versions
        WHERE chat_id = p_chat AND version = p_key_version AND state = 'active'
    ) THEN
        RAISE EXCEPTION 'версия ключа чата не активна'
            USING ERRCODE = 'check_violation';
    END IF;

    INSERT INTO messages (
        chat_id, author_id, signer_device_id, key_version,
        ciphertext, mac, signature, is_forwarded
    ) VALUES (
        p_chat, p_author, p_device, p_key_version,
        p_ciphertext, p_mac, p_signature, p_forwarded
    ) RETURNING id INTO v_message_id;

    FOR v_recipient IN
        SELECT user_id FROM chat_members WHERE chat_id = p_chat AND user_id <> p_author
    LOOP
        INSERT INTO message_receipts (message_id, user_id)
        VALUES (v_message_id, v_recipient);
        UPDATE chat_members
        SET unread_count = unread_count + 1
        WHERE chat_id = p_chat AND user_id = v_recipient;
        INSERT INTO notifications (recipient_id, event_type, related_chat_id, related_object_id)
        VALUES (v_recipient, 'new_message', p_chat, v_message_id);
    END LOOP;
END
$$;

-- 2.4. Отметка чата прочитанным: квитанции и счётчик непрочитанных.
CREATE OR REPLACE PROCEDURE sp_mark_chat_read(p_chat uuid, p_user uuid)
LANGUAGE plpgsql AS $$
DECLARE
    v_count integer;
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM chat_members WHERE chat_id = p_chat AND user_id = p_user
    ) THEN
        RAISE EXCEPTION 'пользователь не является участником чата'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    WITH updated AS (
        UPDATE message_receipts r
        SET read_at = now()
        FROM messages m
        WHERE r.message_id = m.id
          AND m.chat_id = p_chat
          AND r.user_id = p_user
          AND r.read_at IS NULL
        RETURNING 1
    )
    SELECT count(*) INTO v_count FROM updated;

    UPDATE chat_members SET unread_count = 0
    WHERE chat_id = p_chat AND user_id = p_user;
END
$$;

-- 2.5. Изменение состояния учётной записи администратором с прекращением
-- активных сессий и отзывом устройства.
CREATE OR REPLACE PROCEDURE sp_set_user_state(
    p_user       uuid,
    p_new_state  user_state,
    p_admin      uuid,
    p_reason     text DEFAULT NULL,
    p_prev_hash  bytea DEFAULT NULL,
    p_entry_hash bytea DEFAULT '\x00'
)
LANGUAGE plpgsql AS $$
DECLARE
    v_is_admin boolean;
    v_end_reason session_end_reason;
BEGIN
    SELECT r.is_admin INTO v_is_admin
    FROM users u JOIN roles r ON r.id = u.role_id
    WHERE u.id = p_admin AND u.state = 'active';

    IF NOT COALESCE(v_is_admin, false) OR p_admin = p_user THEN
        RAISE EXCEPTION 'изменять состояние может только другой администратор'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    v_end_reason := CASE p_new_state
        WHEN 'frozen'  THEN 'admin_terminated'::session_end_reason
        WHEN 'blocked' THEN 'user_blocked'::session_end_reason
        WHEN 'rejected' THEN 'role_changed'::session_end_reason
        ELSE 'logout'::session_end_reason
    END;

    UPDATE users SET state = p_new_state WHERE id = p_user;

    IF p_new_state IN ('frozen', 'blocked', 'rejected') THEN
        UPDATE sessions
        SET state = 'ended', ended_at = now(), end_reason = v_end_reason
        WHERE user_id = p_user AND state <> 'ended';

        UPDATE devices
        SET state = 'revoked', revoked_at = now()
        WHERE user_id = p_user AND state = 'active';

        INSERT INTO notifications (recipient_id, event_type)
        VALUES (p_user, CASE p_new_state
                          WHEN 'frozen' THEN 'account_frozen'::notification_event
                          ELSE 'device_revoked'::notification_event END);
    END IF;

    PERFORM fn_journal_write('user', p_admin, 'account_state_changed', p_user,
                          'users', p_user, NULL,
                          jsonb_build_object('state', p_new_state, 'reason', p_reason),
                          p_prev_hash, p_entry_hash);
END
$$;

-- 2.6. Смена ключа чата. Конверты для устройств получателей передаются
-- jsonb-массивом: [{"device":"...", "user":"...", "wrapped":"hex..."}].
CREATE OR REPLACE PROCEDURE sp_rotate_chat_key(
    p_chat       uuid,
    p_creator    uuid,
    p_new_version integer,
    p_wrapped    jsonb
)
LANGUAGE plpgsql AS $$
BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM chat_members
        WHERE chat_id = p_chat AND user_id = p_creator AND can_manage_rights
    ) THEN
        RAISE EXCEPTION 'сменять ключ чата может только управомоченный участник'
            USING ERRCODE = 'insufficient_privilege';
    END IF;
    IF EXISTS (
        SELECT 1 FROM chat_key_versions
        WHERE chat_id = p_chat AND version = p_new_version
    ) THEN
        RAISE EXCEPTION 'версия ключа уже существует'
            USING ERRCODE = 'unique_violation';
    END IF;

    UPDATE chat_key_versions
    SET state = 'retired'
    WHERE chat_id = p_chat AND state = 'active';

    INSERT INTO chat_key_versions (chat_id, version, state, created_by)
    VALUES (p_chat, p_new_version, 'active', p_creator);

    INSERT INTO chat_key_envelopes (
        chat_id, key_version, recipient_device_id, recipient_id, wrapped_key
    )
    SELECT p_chat, p_new_version,
           (e.value ->> 'device')::uuid,
           (e.value ->> 'user')::uuid,
           decode(e.value ->> 'wrapped', 'hex')
    FROM jsonb_array_elements(p_wrapped) AS e(value);

    UPDATE chats SET current_key_version = p_new_version WHERE id = p_chat;
END
$$;

-- 2.7. Подтверждение административного действия вторым администратором.
CREATE OR REPLACE PROCEDURE sp_confirm_admin_action(
    p_confirmation uuid,
    p_confirmer    uuid,
    p_prev_hash    bytea DEFAULT NULL,
    p_entry_hash   bytea DEFAULT '\x00'
)
LANGUAGE plpgsql AS $$
DECLARE
    v_type    admin_action_type;
    v_target  uuid;
BEGIN
    SELECT action_type, subject_user_id INTO v_type, v_target
    FROM admin_confirmations
    WHERE id = p_confirmation AND state = 'pending'
    FOR UPDATE;

    IF v_type IS NULL THEN
        RAISE EXCEPTION 'подтверждение не найдено или уже обработано'
            USING ERRCODE = 'no_data_found';
    END IF;
    IF NOT EXISTS (
        SELECT 1 FROM users u JOIN roles r ON r.id = u.role_id
        WHERE u.id = p_confirmer AND u.state = 'active' AND r.is_admin
    ) THEN
        RAISE EXCEPTION 'подтвердить действие может только администратор'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    UPDATE admin_confirmations
    SET state = 'approved', confirmer_id = p_confirmer, resolved_at = now()
    WHERE id = p_confirmation;

    PERFORM fn_journal_write('user', p_confirmer, 'admin_confirmation', v_target,
                          'admin_confirmations', p_confirmation, NULL,
                          jsonb_build_object('action', v_type),
                          p_prev_hash, p_entry_hash);
END
$$;

COMMIT;
```
  ]
]

#stp2024.appendix(type:[обязательное], title:[Листинг программного кода])[
  #stp2024.listing[Начальные данные (seed.sql)][
```
-- Начальные данные ЗПОК. Изменение политики безопасности требует второго администратора.
BEGIN;

-- Пример иерархии ролей; ранг 1 -- высшая должность. Ранг роли администратора
-- администратор затем устанавливает сам (в sudo-режиме).
INSERT INTO roles (code, title, rank, is_admin) VALUES
    ('admin',    'Администратор системы',      1, true),
    ('head',     'Руководитель подразделения', 2, false),
    ('manager',  'Менеджер',                   3, false),
    ('employee', 'Сотрудник',                  4, false);

-- Значения из таблицы 4.2 ТЗ (количественные ограничения) помечены «ТЗ 4.2»;
-- остальные -- предложения, их нужно согласовать.
INSERT INTO security_settings (name, setting_value, description) VALUES
    ('max_message_chars',            '16384',     'ТЗ 4.2: максимальная длина текста сообщения, символов (проверяет клиент)'),
    ('max_message_ciphertext_bytes', '65792',     'Предел размера шифртекста сообщения, байт: 16384 символа x 4 байта UTF-8 + служебные данные'),
    ('max_attachment_bytes',         '104857600', 'ТЗ 4.2: максимальный размер вложения, байт (100 МБ)'),
    ('allowed_attachment_types',     '["application/pdf","image/png","image/jpeg","text/plain","application/zip"]',
                                                  'Допустимые типы вложений (предложение)'),
    ('login_max_failures_pair',      '5',         'ТЗ 4.2: неудачных попыток входа на пару «пользователь - устройство» за окно'),
    ('login_max_failures_ip',        '20',        'ТЗ 4.2: неудачных попыток входа с одного IP за окно'),
    ('login_window_minutes',         '15',        'ТЗ 4.2: окно подсчёта неудачных попыток, минут'),
    ('login_lock_minutes',           '[1,5,15,60]', 'ТЗ 4.2: длительности временного ограничения входа, минут (нарастающие)'),
    ('transfer_approval_minutes',    '30',        'ТЗ 4.2: срок действия подтверждения переноса устройства, минут'),
    ('session_absolute_days',        '30',        'ТЗ 4.2: абсолютный срок сессии, суток'),
    ('session_idle_days',            '7',         'ТЗ 4.2: срок сессии при неактивности, суток'),
    ('sudo_minutes',                 '10',        'ТЗ 4.2.1: срок действия sudo-режима, минут'),
    ('user_search_min_chars',        '2',         'Минимальная длина запроса поиска пользователей, символов (предложение)'),
    ('user_search_max_results',      '20',        'Максимум результатов поиска пользователей за один запрос (предложение)'),
    ('user_search_rate_per_minute',  '30',        'Предел запросов поиска пользователей в минуту на одну сессию (предложение)'),
    ('max_group_members',            '200',       'Максимальное число участников группы (предложение)'),
    ('invite_default_ttl_hours',     '72',        'Срок действия приглашения по умолчанию, часов (предложение)'),
    ('journal_retention_days',       '1825',      'Срок хранения журнала действий, суток (предложение)'),
    ('backup_interval_hours',        '24',        'ТЗ 4.1.8: периодичность резервного копирования, часов');

COMMIT;
```
  ]

  #stp2024.listing[Проверка схемы (verify.sql)][
```
-- Проверка созданной БД: структура и несколько бизнес-ограничений.
-- Запуск: psql -v ON_ERROR_STOP=1 -d zpok -f verify.sql
-- Тестовые данные откатываются (ROLLBACK).

\echo '--- 1. Объекты схемы ---'
SELECT count(*) AS tables FROM information_schema.tables
 WHERE table_schema = 'public' AND table_type = 'BASE TABLE';
SELECT count(*) AS foreign_keys FROM pg_constraint c
 JOIN pg_namespace n ON n.oid = c.connamespace
 WHERE c.contype = 'f' AND n.nspname = 'public';
SELECT count(*) AS enum_types FROM pg_type t
 JOIN pg_namespace n ON n.oid = t.typnamespace
 WHERE t.typtype = 'e' AND n.nspname = 'public';
SELECT count(*) AS triggers FROM pg_trigger WHERE NOT tgisinternal;

\echo '--- 2. Начальные данные ---'
SELECT code, rank, is_admin FROM roles ORDER BY id;
SELECT count(*) AS settings FROM security_settings;

\echo '--- 3. Ограничения (ошибки внутри блока перехватываются и ожидаемы) ---'
BEGIN;
DO $$
DECLARE
    r_id  smallint;
    u1    uuid;
    d1    uuid := gen_random_uuid();
    d2    uuid := gen_random_uuid();
BEGIN
    SELECT id INTO r_id FROM roles WHERE code = 'employee';

    INSERT INTO users (role_id, login, last_name, first_name, department, job_title,
                       password_hash, state, creation_method)
    VALUES (r_id, 'test_user_1', 'Тестов', 'Тест', 'ОТ', 'тестировщик', 'x', 'active', 'direct')
    RETURNING id INTO u1;

    -- (а) предел по умолчанию = ранг роли - 1
    ASSERT (SELECT individual_limit FROM users WHERE id = u1)
         = (SELECT rank - 1 FROM roles WHERE id = r_id),
           'individual_limit must default to rank - 1';
    RAISE NOTICE 'OK: individual_limit = rank - 1';

    -- (б) журнал только на добавление
    INSERT INTO journal_events (actor_kind, actor_id, action, entry_hash)
    VALUES ('user', u1, 'login', '\x00');
    BEGIN
        UPDATE journal_events SET ip = '10.0.0.1' WHERE actor_id = u1;
        RAISE EXCEPTION 'journal UPDATE unexpectedly succeeded';
    EXCEPTION WHEN integrity_constraint_violation THEN
        RAISE NOTICE 'OK: journal_events is append-only';
    END;

    -- (в) одно активное устройство на пользователя
    INSERT INTO devices (id, user_id, ik_enc_pub, ik_sig_pub, ik_auth_pub,
                         key_fingerprint, client_version, state, bound_at)
    VALUES (d1, u1, '\x01', '\x01', '\x01', '\x01', '1.0', 'active', now());
    BEGIN
        INSERT INTO devices (id, user_id, ik_enc_pub, ik_sig_pub, ik_auth_pub,
                             key_fingerprint, client_version, state, bound_at)
        VALUES (gen_random_uuid(), u1, '\x01', '\x01', '\x01', '\x01', '1.0', 'active', now());
        RAISE EXCEPTION 'second active device unexpectedly accepted';
    EXCEPTION WHEN unique_violation THEN
        RAISE NOTICE 'OK: one active device per user';
    END;

    -- (г) самоподтверждение переноса устройства запрещено
    INSERT INTO devices (id, user_id, ik_enc_pub, ik_sig_pub, ik_auth_pub,
                         key_fingerprint, client_version, state)
    VALUES (d2, u1, '\x02', '\x02', '\x02', '\x02', '1.0', 'pending');
    BEGIN
        INSERT INTO device_transfer_requests (user_id, new_device_id, ip, reviewer_id, reviewed_at)
        VALUES (u1, d2, '10.0.0.1', u1, now());
        RAISE EXCEPTION 'self-approval unexpectedly accepted';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'OK: self-approval is forbidden';
    END;
END
$$;
ROLLBACK;
```
  ]

  #stp2024.listing[Создание базы данных (create\_db.sh)][
```
#!/usr/bin/env bash
# Создание БД ЗПОК на существующем сервере PostgreSQL 14+.
#
# Что делает: создаёт роли (владелец и прикладная) и БД, применяет schema.sql
# и seed.sql, выдаёт права прикладной роли, запускает verify.sql.
# Скрипт можно запускать повторно: роли и БД не пересоздаются, а schema.sql
# применяется только к пустой БД.
#
# Пример:
#   export PGHOST=localhost PGPORT=5432 PGUSER=postgres PGPASSWORD=<пароль суперпользователя>
#   export DB_OWNER_PASSWORD=<пароль владельца> DB_APP_PASSWORD=<пароль приложения>
#   ./create_db.sh
set -euo pipefail

cd "$(dirname "$0")"

DB_NAME="${DB_NAME:-zpok}"
DB_OWNER="${DB_OWNER:-zpok_owner}"
DB_APP_USER="${DB_APP_USER:-zpok_app}"
: "${DB_OWNER_PASSWORD:?задайте DB_OWNER_PASSWORD}"
: "${DB_APP_PASSWORD:?задайте DB_APP_PASSWORD}"

ADMIN_PSQL=(psql -v ON_ERROR_STOP=1 -X -d postgres)
OWNER_PSQL=(env "PGPASSWORD=${DB_OWNER_PASSWORD}" psql -v ON_ERROR_STOP=1 -X -U "${DB_OWNER}" -d "${DB_NAME}")

echo "==> Роли и база данных"
"${ADMIN_PSQL[@]}" \
    -v owner="${DB_OWNER}" -v owner_pass="${DB_OWNER_PASSWORD}" \
    -v app="${DB_APP_USER}" -v app_pass="${DB_APP_PASSWORD}" \
    -v db="${DB_NAME}" <<'SQL'
SELECT format('CREATE ROLE %I LOGIN PASSWORD %L', :'owner', :'owner_pass')
 WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = :'owner') \gexec
SELECT format('CREATE ROLE %I LOGIN PASSWORD %L', :'app', :'app_pass')
 WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = :'app') \gexec
SELECT format('CREATE DATABASE %I OWNER %I', :'db', :'owner')
 WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = :'db') \gexec
SQL

echo "==> Схема (schema.sql)"
TABLES=$("${OWNER_PSQL[@]}" -At -c "SELECT count(*) FROM information_schema.tables WHERE table_schema='public'")
if [ "${TABLES}" = "0" ]; then
    "${OWNER_PSQL[@]}" -f schema.sql
    echo "==> Начальные данные (seed.sql)"
    "${OWNER_PSQL[@]}" -f seed.sql
else
    echo "    В БД уже есть объекты (${TABLES}), schema.sql и seed.sql пропущены"
fi

echo "==> Права прикладной роли ${DB_APP_USER}"
"${OWNER_PSQL[@]}" -v app="${DB_APP_USER}" <<'SQL'
GRANT USAGE ON SCHEMA public TO :"app";
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO :"app";
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO :"app";
-- журнал действий: только добавление и чтение
REVOKE UPDATE, DELETE, TRUNCATE ON journal_events FROM :"app";
SQL

echo "==> Проверка (verify.sql)"
"${OWNER_PSQL[@]}" -f verify.sql
echo "Готово: база ${DB_NAME} создана."
```
  ]

  #stp2024.listing[Конфигурация Docker Compose (docker-compose.yml)][
```
# Быстрый запуск БД в Docker: схема и начальные данные применяются при первом старте.
#   docker compose up -d
#   docker compose exec db psql -U zpok_owner -d zpok -f /verify.sql
services:
  db:
    image: postgres:16
    container_name: zpok-db
    environment:
      POSTGRES_DB: zpok
      POSTGRES_USER: zpok_owner
      POSTGRES_PASSWORD: change_me
    ports:
      - "5432:5432"
    volumes:
      - pgdata:/var/lib/postgresql/data
      - ./schema.sql:/docker-entrypoint-initdb.d/01_schema.sql:ro
      - ./seed.sql:/docker-entrypoint-initdb.d/02_seed.sql:ro
      - ./verify.sql:/verify.sql:ro
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U zpok_owner -d zpok"]
      interval: 5s
      timeout: 3s
      retries: 10
volumes:
  pgdata:
```
  ]

  #stp2024.listing[Создание и проверка клиентской базы (create\_client\_db.py)][
```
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
```
  ]
]

#pagebreak()

#stp2024.appendix(type:[обязательное], title:[Схема базы данных])[]

#pagebreak()

#stp2024.appendix(type:[обязательное], title:[UML usecase диаграмма])[]

#pagebreak()

#stp2024.appendix(type:[обязательное], title:[Схема алгоритма обработки данных])[]
