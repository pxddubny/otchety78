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
