#import "../lib/stp2024.typ"

#stp2024.appendix(type:[обязательное], title:[Схема базы данных на языке SQL])[
  #stp2024.listing[Структура серверной базы данных][
```
CREATE TYPE user_state          AS ENUM ('pending', 'active', 'frozen', 'blocked', 'rejected');
CREATE TYPE user_creation_method AS ENUM ('invite', 'direct', 'break_glass');
CREATE TYPE invite_type         AS ENUM ('individual', 'department');
CREATE TYPE invite_state        AS ENUM ('active', 'revoked', 'exhausted', 'expired');
CREATE TYPE request_state       AS ENUM ('pending', 'approved', 'rejected', 'expired', 'cancelled', 'completed');
CREATE TYPE device_state        AS ENUM ('pending', 'active', 'revoked');
CREATE TYPE session_state       AS ENUM ('pending', 'active', 'ended');
CREATE TYPE session_end_reason  AS ENUM ('expired', 'logout', 'password_changed', 'role_changed',
CREATE TYPE admin_action_type   AS ENUM ('admin_device_transfer', 'admin_membership_change',
CREATE TYPE chat_type           AS ENUM ('direct', 'group');
CREATE TYPE key_version_state   AS ENUM ('active', 'retired');
CREATE TYPE notification_event  AS ENUM ('new_message', 'registration_request', 'transfer_request',
CREATE TYPE journal_actor_kind  AS ENUM ('user', 'break_glass', 'system');
CREATE TYPE journal_action      AS ENUM ('registration_decision', 'transfer_decision', 'account_created',
CREATE TYPE event_severity      AS ENUM ('debug', 'info', 'warning', 'error', 'critical');
CREATE TABLE roles (
    id          smallint    GENERATED ALWAYS AS IDENTITY,
    code        text        NOT NULL,
    title       text        NOT NULL,
    rank        integer     NOT NULL,
    is_admin    boolean     NOT NULL DEFAULT false,
    CONSTRAINT pk_roles      PRIMARY KEY (id),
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
);
CREATE TABLE ip_allowlist (
    id           uuid         NOT NULL DEFAULT gen_random_uuid(),
    network      cidr         NOT NULL,
    description  text,
    created_by   uuid         NOT NULL,
    created_at   timestamptz  NOT NULL DEFAULT now(),
    CONSTRAINT pk_ip_allowlist PRIMARY KEY (id),
);
CREATE TABLE security_settings (
    name            text         NOT NULL,
    setting_value   jsonb        NOT NULL,
    description     text,
    updated_by      uuid,
    confirmed_by    uuid,
    updated_at      timestamptz  NOT NULL DEFAULT now(),
    CONSTRAINT pk_security_settings PRIMARY KEY (name),
);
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
);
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
);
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
);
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
);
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
);
CREATE TABLE chat_key_versions (
    chat_id     uuid               NOT NULL,
    version     integer            NOT NULL,
    state       key_version_state  NOT NULL DEFAULT 'active',
    created_by  uuid               NOT NULL,
    created_at  timestamptz        NOT NULL DEFAULT now(),
    CONSTRAINT pk_chat_key_versions PRIMARY KEY (chat_id, version),
);
CREATE TABLE chat_key_envelopes (
    chat_id              uuid         NOT NULL,
    key_version          integer      NOT NULL,
    recipient_device_id  uuid         NOT NULL,
    recipient_id         uuid         NOT NULL,
    wrapped_key          bytea        NOT NULL,
    revoked              boolean      NOT NULL DEFAULT false,
    created_at           timestamptz  NOT NULL DEFAULT now(),
    CONSTRAINT pk_chat_key_envelopes PRIMARY KEY (chat_id, key_version, recipient_device_id),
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
);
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
);
CREATE TABLE message_self_deletions (
    message_id  uuid         NOT NULL,
    user_id     uuid         NOT NULL,
    deleted_at  timestamptz  NOT NULL DEFAULT now(),
    CONSTRAINT pk_message_self_deletions PRIMARY KEY (message_id, user_id),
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
);
CREATE TABLE message_receipts (
    message_id    uuid         NOT NULL,
    user_id       uuid         NOT NULL,
    delivered_at  timestamptz,
    read_at       timestamptz,
    CONSTRAINT pk_message_receipts PRIMARY KEY (message_id, user_id),
);
CREATE TABLE message_reactions (
    message_id  uuid         NOT NULL,
    user_id     uuid         NOT NULL,
    reaction    text         NOT NULL,
    created_at  timestamptz  NOT NULL DEFAULT now(),
    CONSTRAINT pk_message_reactions PRIMARY KEY (message_id, user_id, reaction),
);
CREATE TABLE notifications (
    id                 uuid                NOT NULL DEFAULT gen_random_uuid(),
    recipient_id       uuid                NOT NULL,
    event_type         notification_event  NOT NULL,
    related_chat_id    uuid,
    related_object_id  uuid,
    created_at         timestamptz         NOT NULL DEFAULT now(),
    delivered_at       timestamptz,
    CONSTRAINT pk_notifications PRIMARY KEY (id),
);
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
```
  ]
]

#stp2024.appendix(type:[обязательное], title:[Хранимые процедуры и функции])[
  #stp2024.listing[Процедура отправки сообщения][
```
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
```
  ]
]

#stp2024.appendix(type:[обязательное], title:[Листинг программного кода])[
  #stp2024.listing[Конфигурация Docker Compose][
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
]

#pagebreak()

#stp2024.appendix(type:[обязательное], title:[Схема базы данных])[]

#pagebreak()

#stp2024.appendix(type:[обязательное], title:[UML usecase диаграмма])[]

#pagebreak()

#stp2024.appendix(type:[обязательное], title:[Схема алгоритма обработки данных])[]

