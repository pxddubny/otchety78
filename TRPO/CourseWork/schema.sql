-- ============================================================
-- База данных защищённой платформы оперативных коммуникаций
-- СУБД: PostgreSQL 16
-- Файл: schema.sql
-- ============================================================

BEGIN;

-- ------------------------------------------------------------
-- 1. Перечисляемые типы
-- ------------------------------------------------------------
CREATE TYPE user_role AS ENUM ('user', 'admin');
CREATE TYPE user_state AS ENUM ('active', 'blocked');
CREATE TYPE chat_type AS ENUM ('direct', 'group');
CREATE TYPE member_role AS ENUM ('owner', 'member');
CREATE TYPE request_status AS ENUM ('pending', 'approved', 'rejected');
CREATE TYPE message_type AS ENUM ('text', 'file', 'system');
CREATE TYPE notification_type AS ENUM (
  'new_message',
  'registration_request',
  'rights_changed'
);
CREATE TYPE journal_event_type AS ENUM (
  'request_approved',
  'request_rejected',
  'user_created',
  'user_blocked',
  'user_unblocked',
  'membership_changed',
  'rights_changed',
  'message_deleted',
  'session_revoked',
  'technical'
);

-- ------------------------------------------------------------
-- 2. Таблицы
-- ------------------------------------------------------------

-- Пользователи системы.
CREATE TABLE users (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  last_name varchar(100) NOT NULL
    CHECK (length(btrim(last_name)) > 0),
  first_name varchar(100) NOT NULL
    CHECK (length(btrim(first_name)) > 0),
  middle_name varchar(100),
  username varchar(64) NOT NULL UNIQUE
    CHECK (username = lower(username)
      AND username ~ '^[a-z0-9_.-]{3,64}$'),
  department varchar(200) NOT NULL
    CHECK (length(btrim(department)) > 0),
  job_title varchar(200) NOT NULL
    CHECK (length(btrim(job_title)) > 0),
  role user_role NOT NULL DEFAULT 'user',
  state user_state NOT NULL DEFAULT 'active',
  can_create_invites boolean NOT NULL DEFAULT false,
  invite_limit integer NOT NULL DEFAULT 0
    CHECK (invite_limit >= 0),
  password_hash bytea NOT NULL
    CHECK (octet_length(password_hash) > 0),
  password_salt bytea NOT NULL
    CHECK (octet_length(password_salt) > 0),
  password_changed_at timestamptz,
  failed_login_attempts integer NOT NULL DEFAULT 0
    CHECK (failed_login_attempts >= 0),
  locked_until timestamptz,
  last_login_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- Приглашения на регистрацию. В базе хранится только хэш токена.
CREATE TABLE invites (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  token_hash bytea NOT NULL UNIQUE
    CHECK (octet_length(token_hash) = 32),
  created_by uuid NOT NULL
    REFERENCES users (id) ON DELETE RESTRICT,
  expires_at timestamptz NOT NULL,
  max_registrations integer NOT NULL
    CHECK (max_registrations > 0),
  used_count integer NOT NULL DEFAULT 0
    CHECK (used_count >= 0),
  revoked_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (expires_at > created_at),
  CHECK (used_count <= max_registrations),
  CHECK (revoked_at IS NULL OR revoked_at >= created_at)
);

-- Заявки на регистрацию по приглашению.
CREATE TABLE registration_requests (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  invite_id uuid NOT NULL
    REFERENCES invites (id) ON DELETE RESTRICT,
  last_name varchar(100) NOT NULL
    CHECK (length(btrim(last_name)) > 0),
  first_name varchar(100) NOT NULL
    CHECK (length(btrim(first_name)) > 0),
  middle_name varchar(100),
  username varchar(64) NOT NULL
    CHECK (username = lower(username)
      AND username ~ '^[a-z0-9_.-]{3,64}$'),
  department varchar(200) NOT NULL
    CHECK (length(btrim(department)) > 0),
  job_title varchar(200) NOT NULL
    CHECK (length(btrim(job_title)) > 0),
  ip_address inet,
  user_agent text,
  status request_status NOT NULL DEFAULT 'pending',
  submitted_at timestamptz NOT NULL DEFAULT now(),
  reviewed_at timestamptz,
  reviewed_by uuid
    REFERENCES users (id) ON DELETE RESTRICT,
  created_user_id uuid UNIQUE
    REFERENCES users (id) ON DELETE RESTRICT,
  CHECK (reviewed_at IS NULL OR reviewed_at >= submitted_at),
  CHECK (
    (status = 'pending'
      AND reviewed_at IS NULL
      AND reviewed_by IS NULL
      AND created_user_id IS NULL)
    OR (status = 'approved'
      AND reviewed_at IS NOT NULL
      AND reviewed_by IS NOT NULL
      AND created_user_id IS NOT NULL)
    OR (status = 'rejected'
      AND reviewed_at IS NOT NULL
      AND reviewed_by IS NOT NULL
      AND created_user_id IS NULL)
  )
);

-- Чаты: личные и групповые.
CREATE TABLE chats (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  type chat_type NOT NULL,
  title varchar(255),
  created_by uuid NOT NULL
    REFERENCES users (id) ON DELETE RESTRICT,
  direct_key text UNIQUE,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (
    (type = 'group'
      AND title IS NOT NULL
      AND length(btrim(title)) > 0
      AND direct_key IS NULL)
    OR (type = 'direct'
      AND title IS NULL
      AND direct_key IS NOT NULL)
  )
);

-- Участники чата. Права и состояние задаются для пары
-- «пользователь -- чат».
CREATE TABLE chat_members (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  chat_id uuid NOT NULL
    REFERENCES chats (id) ON DELETE CASCADE,
  user_id uuid NOT NULL
    REFERENCES users (id) ON DELETE RESTRICT,
  role member_role NOT NULL DEFAULT 'member',
  can_send_messages boolean NOT NULL DEFAULT false,
  can_react boolean NOT NULL DEFAULT false,
  unread_count integer NOT NULL DEFAULT 0
    CHECK (unread_count >= 0),
  is_archived boolean NOT NULL DEFAULT false,
  last_read_message_id uuid,
  joined_at timestamptz NOT NULL DEFAULT now(),
  left_at timestamptz,
  CHECK (left_at IS NULL OR left_at >= joined_at),
  CHECK (role <> 'owner'
    OR (can_send_messages AND can_react))
);

-- Сообщения. Текст и вложения хранятся в зашифрованном виде;
-- ключи находятся вне базы данных.
CREATE TABLE messages (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  chat_id uuid NOT NULL
    REFERENCES chats (id) ON DELETE CASCADE,
  sender_id uuid NOT NULL
    REFERENCES users (id) ON DELETE RESTRICT,
  message_type message_type NOT NULL DEFAULT 'text',
  ciphertext bytea NOT NULL
    CHECK (octet_length(ciphertext) > 0),
  nonce bytea NOT NULL
    CHECK (octet_length(nonce) > 0),
  mac bytea NOT NULL
    CHECK (octet_length(mac) > 0),
  key_version integer NOT NULL DEFAULT 1
    CHECK (key_version > 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  deleted_at timestamptz,
  deleted_by uuid
    REFERENCES users (id) ON DELETE RESTRICT,
  CHECK (
    (deleted_at IS NULL AND deleted_by IS NULL)
    OR (deleted_at IS NOT NULL AND deleted_by IS NOT NULL)
  )
);

-- Вложения сообщений: метаданные; содержимое — в файловом
-- хранилище в зашифрованном виде.
CREATE TABLE attachments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  message_id uuid NOT NULL
    REFERENCES messages (id) ON DELETE CASCADE,
  original_filename varchar(500) NOT NULL
    CHECK (length(btrim(original_filename)) > 0),
  mime_type varchar(255) NOT NULL
    CHECK (length(btrim(mime_type)) > 0),
  size_bytes bigint NOT NULL
    CHECK (size_bytes > 0),
  storage_path varchar(1000) NOT NULL
    CHECK (length(btrim(storage_path)) > 0),
  nonce bytea NOT NULL
    CHECK (octet_length(nonce) > 0),
  mac bytea NOT NULL
    CHECK (octet_length(mac) > 0),
  key_version integer NOT NULL DEFAULT 1
    CHECK (key_version > 0),
  created_at timestamptz NOT NULL DEFAULT now()
);

-- Подтверждения доставки и прочтения сообщений.
CREATE TABLE message_receipts (
  message_id uuid NOT NULL
    REFERENCES messages (id) ON DELETE CASCADE,
  user_id uuid NOT NULL
    REFERENCES users (id) ON DELETE CASCADE,
  delivered_at timestamptz,
  read_at timestamptz,
  PRIMARY KEY (message_id, user_id),
  CHECK (delivered_at IS NOT NULL OR read_at IS NULL),
  CHECK (read_at IS NULL OR read_at >= delivered_at)
);

-- Реакции участников на сообщения: одна реакция на пользователя.
CREATE TABLE message_reactions (
  message_id uuid NOT NULL
    REFERENCES messages (id) ON DELETE CASCADE,
  user_id uuid NOT NULL
    REFERENCES users (id) ON DELETE CASCADE,
  reaction varchar(32) NOT NULL
    CHECK (length(btrim(reaction)) > 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (message_id, user_id)
);

-- Уведомления пользователей.
CREATE TABLE notifications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL
    REFERENCES users (id) ON DELETE CASCADE,
  event_type notification_type NOT NULL,
  chat_id uuid
    REFERENCES chats (id) ON DELETE CASCADE,
  message_id uuid
    REFERENCES messages (id) ON DELETE CASCADE,
  request_id uuid
    REFERENCES registration_requests (id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  read_at timestamptz,
  CHECK (read_at IS NULL OR read_at >= created_at),
  CHECK (
    (event_type = 'new_message'
      AND message_id IS NOT NULL
      AND chat_id IS NOT NULL
      AND request_id IS NULL)
    OR (event_type = 'registration_request'
      AND request_id IS NOT NULL
      AND chat_id IS NULL
      AND message_id IS NULL)
    OR (event_type = 'rights_changed'
      AND chat_id IS NOT NULL
      AND message_id IS NULL
      AND request_id IS NULL)
  )
);

-- Сессии пользователей: хранится хэш токена обновления.
CREATE TABLE user_sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL
    REFERENCES users (id) ON DELETE CASCADE,
  refresh_token_hash bytea NOT NULL UNIQUE
    CHECK (octet_length(refresh_token_hash) = 32),
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL,
  last_activity_at timestamptz,
  revoked_at timestamptz,
  ip_address inet,
  user_agent text,
  CHECK (expires_at > created_at),
  CHECK (revoked_at IS NULL OR revoked_at >= created_at)
);

-- Журнал действий и технических событий. Записи неизменяемы.
CREATE TABLE journal_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  event_type journal_event_type NOT NULL,
  actor_user_id uuid
    REFERENCES users (id) ON DELETE RESTRICT,
  details jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- Внешний ключ на последнее прочитанное сообщение добавляется
-- после создания таблицы messages (циклическая ссылка).
ALTER TABLE chat_members
  ADD CONSTRAINT chat_members_last_read_fk
  FOREIGN KEY (last_read_message_id)
  REFERENCES messages (id) ON DELETE SET NULL;

-- ------------------------------------------------------------
-- 3. Индексы
-- ------------------------------------------------------------
CREATE INDEX users_role_idx ON users (role);
CREATE INDEX users_state_idx ON users (state);

CREATE INDEX invites_created_by_idx ON invites (created_by);
CREATE INDEX invites_expires_at_idx ON invites (expires_at);

CREATE UNIQUE INDEX registration_requests_pending_username_uq
  ON registration_requests (lower(username))
  WHERE status = 'pending';
CREATE INDEX registration_requests_invite_idx
  ON registration_requests (invite_id);
CREATE INDEX registration_requests_status_idx
  ON registration_requests (status);

CREATE INDEX chats_type_idx ON chats (type);
CREATE INDEX chats_updated_at_idx ON chats (updated_at DESC);

CREATE UNIQUE INDEX chat_members_active_uq
  ON chat_members (chat_id, user_id)
  WHERE left_at IS NULL;
CREATE UNIQUE INDEX chat_members_one_owner_uq
  ON chat_members (chat_id)
  WHERE role = 'owner' AND left_at IS NULL;
CREATE INDEX chat_members_user_idx
  ON chat_members (user_id)
  WHERE left_at IS NULL;

CREATE INDEX messages_chat_created_idx
  ON messages (chat_id, created_at DESC, id DESC);
CREATE INDEX messages_sender_created_idx
  ON messages (sender_id, created_at DESC);

CREATE INDEX attachments_message_idx ON attachments (message_id);

CREATE INDEX message_receipts_user_read_idx
  ON message_receipts (user_id, read_at);

CREATE INDEX message_reactions_message_idx
  ON message_reactions (message_id);

CREATE INDEX notifications_user_created_idx
  ON notifications (user_id, created_at DESC);
CREATE INDEX notifications_unread_idx
  ON notifications (user_id)
  WHERE read_at IS NULL;

CREATE INDEX user_sessions_user_idx ON user_sessions (user_id);
CREATE INDEX user_sessions_active_idx
  ON user_sessions (user_id)
  WHERE revoked_at IS NULL;

CREATE INDEX journal_events_created_idx
  ON journal_events (created_at DESC);
CREATE INDEX journal_events_actor_idx
  ON journal_events (actor_user_id);
CREATE INDEX journal_events_type_idx
  ON journal_events (event_type);

-- ------------------------------------------------------------
-- 4. Представления
-- ------------------------------------------------------------

-- Состояние приглашений: действует, отозвано, истекло,
-- исчерпано.
CREATE VIEW v_invite_status AS
SELECT
  i.id,
  i.created_by,
  u.username AS author_username,
  i.created_at,
  i.expires_at,
  i.max_registrations,
  i.used_count,
  i.revoked_at,
  CASE
    WHEN i.revoked_at IS NOT NULL THEN 'revoked'
    WHEN i.expires_at <= now() THEN 'expired'
    WHEN i.used_count >= i.max_registrations THEN 'exhausted'
    ELSE 'active'
  END AS state
FROM invites i
JOIN users u ON u.id = i.created_by;

-- Список чатов пользователя с отображаемым названием,
-- числом непрочитанных и признаком архивации.
CREATE VIEW v_chat_list AS
SELECT
  cm.user_id,
  c.id AS chat_id,
  c.type,
  c.title,
  COALESCE(
    c.title,
    (
      SELECT btrim(
        u2.last_name || ' ' || u2.first_name ||
        COALESCE(' ' || u2.middle_name, '')
      )
      FROM chat_members cm2
      JOIN users u2 ON u2.id = cm2.user_id
      WHERE cm2.chat_id = c.id
        AND cm2.user_id <> cm.user_id
        AND cm2.left_at IS NULL
      ORDER BY cm2.joined_at
      LIMIT 1
    )
  ) AS display_title,
  c.updated_at AS last_activity_at,
  cm.unread_count,
  cm.is_archived,
  cm.role,
  cm.can_send_messages,
  cm.can_react
FROM chat_members cm
JOIN chats c ON c.id = cm.chat_id
WHERE cm.left_at IS NULL;

-- Активные сессии для панели администрирования.
CREATE VIEW v_active_sessions AS
SELECT
  s.id,
  s.user_id,
  u.username,
  s.created_at,
  s.expires_at,
  s.last_activity_at,
  s.ip_address,
  s.user_agent
FROM user_sessions s
JOIN users u ON u.id = s.user_id
WHERE s.revoked_at IS NULL AND s.expires_at > now();

-- ------------------------------------------------------------
-- 5. Триггерные функции
-- ------------------------------------------------------------

-- Автоматическое обновление отметки updated_at.
CREATE OR REPLACE FUNCTION fn_set_updated_at()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

-- Проверка права отправки сообщения.
CREATE OR REPLACE FUNCTION fn_message_before_insert()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  v_state user_state;
  v_member chat_members%ROWTYPE;
BEGIN
  SELECT state INTO v_state
  FROM users
  WHERE id = NEW.sender_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'USER_NOT_FOUND';
  END IF;

  IF v_state <> 'active' THEN
    RAISE EXCEPTION 'ACCOUNT_BLOCKED';
  END IF;

  SELECT * INTO v_member
  FROM chat_members
  WHERE chat_id = NEW.chat_id
    AND user_id = NEW.sender_id
    AND left_at IS NULL;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'NOT_A_MEMBER';
  END IF;

  IF NOT (v_member.role = 'owner'
      OR v_member.can_send_messages) THEN
    RAISE EXCEPTION 'SEND_FORBIDDEN';
  END IF;

  RETURN NEW;
END;
$$;

-- Увеличение счётчика непрочитанных и обновление
-- времени активности чата.
CREATE OR REPLACE FUNCTION fn_message_after_insert()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF NEW.message_type <> 'system' THEN
    UPDATE chat_members
    SET unread_count = unread_count + 1
    WHERE chat_id = NEW.chat_id
      AND user_id <> NEW.sender_id
      AND left_at IS NULL;
  END IF;

  UPDATE chats
  SET updated_at = NEW.created_at
  WHERE id = NEW.chat_id;

  RETURN NEW;
END;
$$;

-- Корректировка счётчика при удалении сообщения.
CREATE OR REPLACE FUNCTION fn_message_deleted_unread()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF OLD.deleted_at IS NULL AND NEW.deleted_at IS NOT NULL THEN
    UPDATE chat_members cm
    SET unread_count = GREATEST(cm.unread_count - 1, 0)
    WHERE cm.chat_id = NEW.chat_id
      AND cm.user_id <> NEW.sender_id
      AND cm.left_at IS NULL
      AND NOT EXISTS (
        SELECT 1
        FROM message_receipts r
        WHERE r.message_id = NEW.id
          AND r.user_id = cm.user_id
          AND r.read_at IS NOT NULL
      );
  END IF;

  RETURN NEW;
END;
$$;

-- Права по умолчанию при добавлении участника.
CREATE OR REPLACE FUNCTION fn_member_defaults()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  v_chat chats%ROWTYPE;
BEGIN
  SELECT * INTO v_chat FROM chats WHERE id = NEW.chat_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'CHAT_NOT_FOUND';
  END IF;

  IF v_chat.type = 'direct' THEN
    NEW.role := 'member';
    NEW.can_send_messages := true;
    NEW.can_react := true;
  ELSIF NEW.role = 'owner' THEN
    NEW.can_send_messages := true;
    NEW.can_react := true;
  ELSE
    NEW.can_send_messages := false;
    NEW.can_react := false;
  END IF;

  RETURN NEW;
END;
$$;

-- Уменьшение счётчика непрочитанных при прочтении.
CREATE OR REPLACE FUNCTION fn_receipt_read()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  v_message messages%ROWTYPE;
BEGIN
  IF NEW.read_at IS NULL THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    IF OLD.read_at IS NOT NULL THEN
      RETURN NEW;
    END IF;
  END IF;

  SELECT * INTO v_message
  FROM messages
  WHERE id = NEW.message_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'MESSAGE_NOT_FOUND';
  END IF;

  IF v_message.sender_id = NEW.user_id THEN
    RETURN NEW;
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM chat_members
    WHERE chat_id = v_message.chat_id
      AND user_id = NEW.user_id
      AND left_at IS NULL
  ) THEN
    RAISE EXCEPTION 'NOT_A_MEMBER';
  END IF;

  UPDATE chat_members
  SET unread_count = GREATEST(unread_count - 1, 0),
      last_read_message_id = CASE
        WHEN last_read_message_id IS NULL THEN NEW.message_id
        WHEN (
          SELECT created_at
          FROM messages
          WHERE id = last_read_message_id
        ) < v_message.created_at THEN NEW.message_id
        ELSE last_read_message_id
      END
  WHERE chat_id = v_message.chat_id
    AND user_id = NEW.user_id
    AND left_at IS NULL;

  RETURN NEW;
END;
$$;

-- Проверка права на реакцию.
CREATE OR REPLACE FUNCTION fn_reaction_check()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  v_message messages%ROWTYPE;
  v_member chat_members%ROWTYPE;
BEGIN
  SELECT * INTO v_message
  FROM messages
  WHERE id = NEW.message_id;

  IF NOT FOUND OR v_message.deleted_at IS NOT NULL THEN
    RAISE EXCEPTION 'MESSAGE_NOT_FOUND';
  END IF;

  SELECT * INTO v_member
  FROM chat_members
  WHERE chat_id = v_message.chat_id
    AND user_id = NEW.user_id
    AND left_at IS NULL;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'NOT_A_MEMBER';
  END IF;

  IF NOT (v_member.role = 'owner' OR v_member.can_react) THEN
    RAISE EXCEPTION 'REACTION_FORBIDDEN';
  END IF;

  RETURN NEW;
END;
$$;

-- Учёт выполненных регистраций по приглашению.
CREATE OR REPLACE FUNCTION fn_invite_usage()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF NEW.status = 'approved'
      AND OLD.status IS DISTINCT FROM 'approved' THEN
    UPDATE invites
    SET used_count = used_count + 1
    WHERE id = NEW.invite_id
      AND used_count < max_registrations;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'INVITE_EXHAUSTED';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

-- Уведомление администраторов о новой заявке.
CREATE OR REPLACE FUNCTION fn_request_notify_admins()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  INSERT INTO notifications (user_id, event_type, request_id)
  SELECT u.id, 'registration_request', NEW.id
  FROM users u
  WHERE u.role = 'admin' AND u.state = 'active';

  RETURN NEW;
END;
$$;

-- Уведомление участника об изменении его прав.
CREATE OR REPLACE FUNCTION fn_rights_notify()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF NEW.can_send_messages IS DISTINCT FROM OLD.can_send_messages
      OR NEW.can_react IS DISTINCT FROM OLD.can_react THEN
    INSERT INTO notifications (user_id, event_type, chat_id)
    VALUES (NEW.user_id, 'rights_changed', NEW.chat_id);
  END IF;

  RETURN NEW;
END;
$$;

-- Запрет изменения записей журнала.
CREATE OR REPLACE FUNCTION fn_journal_immutable()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  RAISE EXCEPTION 'JOURNAL_IS_IMMUTABLE';
  RETURN NULL;
END;
$$;

-- ------------------------------------------------------------
-- 6. Триггеры
-- ------------------------------------------------------------
CREATE TRIGGER trg_users_updated_at
  BEFORE UPDATE ON users
  FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

CREATE TRIGGER trg_chats_updated_at
  BEFORE UPDATE ON chats
  FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

CREATE TRIGGER trg_message_before_insert
  BEFORE INSERT ON messages
  FOR EACH ROW EXECUTE FUNCTION fn_message_before_insert();

CREATE TRIGGER trg_message_after_insert
  AFTER INSERT ON messages
  FOR EACH ROW EXECUTE FUNCTION fn_message_after_insert();

CREATE TRIGGER trg_message_deleted_unread
  AFTER UPDATE OF deleted_at ON messages
  FOR EACH ROW EXECUTE FUNCTION fn_message_deleted_unread();

CREATE TRIGGER trg_member_defaults
  BEFORE INSERT ON chat_members
  FOR EACH ROW EXECUTE FUNCTION fn_member_defaults();

CREATE TRIGGER trg_receipt_read
  AFTER INSERT OR UPDATE ON message_receipts
  FOR EACH ROW EXECUTE FUNCTION fn_receipt_read();

CREATE TRIGGER trg_reaction_check
  BEFORE INSERT OR UPDATE ON message_reactions
  FOR EACH ROW EXECUTE FUNCTION fn_reaction_check();

CREATE TRIGGER trg_invite_usage
  AFTER UPDATE OF status ON registration_requests
  FOR EACH ROW EXECUTE FUNCTION fn_invite_usage();

CREATE TRIGGER trg_request_notify_admins
  AFTER INSERT ON registration_requests
  FOR EACH ROW EXECUTE FUNCTION fn_request_notify_admins();

CREATE TRIGGER trg_rights_notify
  AFTER UPDATE OF can_send_messages, can_react ON chat_members
  FOR EACH ROW EXECUTE FUNCTION fn_rights_notify();

CREATE TRIGGER trg_journal_immutable
  BEFORE UPDATE OR DELETE ON journal_events
  FOR EACH ROW EXECUTE FUNCTION fn_journal_immutable();

-- ------------------------------------------------------------
-- 7. Хранимые процедуры и функции
-- ------------------------------------------------------------

-- Создание приглашения. Проверяются роль автора и лимит
-- активных приглашений.
CREATE OR REPLACE PROCEDURE sp_create_invite(
  p_author_id uuid,
  p_token_hash bytea,
  p_expires_at timestamptz,
  p_max_registrations integer,
  INOUT p_invite_id uuid
)
LANGUAGE plpgsql
AS $$
DECLARE
  v_author users%ROWTYPE;
  v_active integer;
BEGIN
  SELECT * INTO v_author FROM users WHERE id = p_author_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'USER_NOT_FOUND';
  END IF;

  IF v_author.state <> 'active' THEN
    RAISE EXCEPTION 'ACCOUNT_BLOCKED';
  END IF;

  IF p_expires_at <= now() THEN
    RAISE EXCEPTION 'INVALID_EXPIRY';
  END IF;

  IF v_author.role <> 'admin' THEN
    IF NOT v_author.can_create_invites THEN
      RAISE EXCEPTION 'INVITE_FORBIDDEN';
    END IF;

    SELECT count(*) INTO v_active
    FROM invites
    WHERE created_by = p_author_id
      AND revoked_at IS NULL
      AND expires_at > now()
      AND used_count < max_registrations;

    IF v_active >= v_author.invite_limit THEN
      RAISE EXCEPTION 'INVITE_LIMIT_REACHED';
    END IF;
  END IF;

  INSERT INTO invites (
    token_hash, created_by, expires_at, max_registrations
  )
  VALUES (
    p_token_hash, p_author_id, p_expires_at, p_max_registrations
  )
  RETURNING id INTO p_invite_id;
END;
$$;

-- Подтверждение заявки: создание учётной записи и фиксация
-- решения администратора.
CREATE OR REPLACE PROCEDURE sp_approve_registration_request(
  p_request_id uuid,
  p_admin_id uuid,
  p_password_hash bytea,
  p_password_salt bytea,
  INOUT p_user_id uuid
)
LANGUAGE plpgsql
AS $$
DECLARE
  v_admin users%ROWTYPE;
  v_request registration_requests%ROWTYPE;
BEGIN
  SELECT * INTO v_admin FROM users WHERE id = p_admin_id;

  IF NOT FOUND OR v_admin.role <> 'admin'
      OR v_admin.state <> 'active' THEN
    RAISE EXCEPTION 'ACCESS_DENIED';
  END IF;

  SELECT * INTO v_request
  FROM registration_requests
  WHERE id = p_request_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'REQUEST_NOT_FOUND';
  END IF;

  IF v_request.status <> 'pending' THEN
    RAISE EXCEPTION 'REQUEST_ALREADY_REVIEWED';
  END IF;

  IF EXISTS (
    SELECT 1 FROM users
    WHERE lower(username) = lower(v_request.username)
  ) THEN
    RAISE EXCEPTION 'LOGIN_TAKEN';
  END IF;

  INSERT INTO users (
    last_name, first_name, middle_name, username,
    department, job_title, password_hash, password_salt,
    password_changed_at
  )
  VALUES (
    v_request.last_name, v_request.first_name,
    v_request.middle_name, v_request.username,
    v_request.department, v_request.job_title,
    p_password_hash, p_password_salt, now()
  )
  RETURNING id INTO p_user_id;

  UPDATE registration_requests
  SET status = 'approved',
      reviewed_at = now(),
      reviewed_by = p_admin_id,
      created_user_id = p_user_id
  WHERE id = p_request_id;

  INSERT INTO journal_events (event_type, actor_user_id, details)
  VALUES (
    'request_approved',
    p_admin_id,
    jsonb_build_object(
      'request_id', p_request_id,
      'invite_id', v_request.invite_id,
      'user_id', p_user_id
    )
  );

  INSERT INTO journal_events (event_type, actor_user_id, details)
  VALUES (
    'user_created',
    p_admin_id,
    jsonb_build_object('user_id', p_user_id)
  );
END;
$$;

-- Отклонение заявки.
CREATE OR REPLACE PROCEDURE sp_reject_registration_request(
  p_request_id uuid,
  p_admin_id uuid
)
LANGUAGE plpgsql
AS $$
DECLARE
  v_admin users%ROWTYPE;
  v_request registration_requests%ROWTYPE;
BEGIN
  SELECT * INTO v_admin FROM users WHERE id = p_admin_id;

  IF NOT FOUND OR v_admin.role <> 'admin'
      OR v_admin.state <> 'active' THEN
    RAISE EXCEPTION 'ACCESS_DENIED';
  END IF;

  SELECT * INTO v_request
  FROM registration_requests
  WHERE id = p_request_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'REQUEST_NOT_FOUND';
  END IF;

  IF v_request.status <> 'pending' THEN
    RAISE EXCEPTION 'REQUEST_ALREADY_REVIEWED';
  END IF;

  UPDATE registration_requests
  SET status = 'rejected',
      reviewed_at = now(),
      reviewed_by = p_admin_id
  WHERE id = p_request_id;

  INSERT INTO journal_events (event_type, actor_user_id, details)
  VALUES (
    'request_rejected',
    p_admin_id,
    jsonb_build_object('request_id', p_request_id)
  );
END;
$$;

-- Создание личного чата. Повторный вызов возвращает
-- существующий чат.
CREATE OR REPLACE PROCEDURE sp_create_direct_chat(
  p_user1_id uuid,
  p_user2_id uuid,
  INOUT p_chat_id uuid
)
LANGUAGE plpgsql
AS $$
DECLARE
  v_key text;
BEGIN
  IF p_user1_id = p_user2_id THEN
    RAISE EXCEPTION 'SAME_USER';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM users
    WHERE id = p_user1_id AND state = 'active'
  ) OR NOT EXISTS (
    SELECT 1 FROM users
    WHERE id = p_user2_id AND state = 'active'
  ) THEN
    RAISE EXCEPTION 'USER_NOT_FOUND';
  END IF;

  v_key := least(p_user1_id::text, p_user2_id::text)
    || ':' || greatest(p_user1_id::text, p_user2_id::text);

  p_chat_id := NULL;

  INSERT INTO chats (type, created_by, direct_key)
  VALUES ('direct', p_user1_id, v_key)
  ON CONFLICT (direct_key) DO NOTHING
  RETURNING id INTO p_chat_id;

  IF p_chat_id IS NULL THEN
    SELECT id INTO p_chat_id
    FROM chats
    WHERE direct_key = v_key;
    RETURN;
  END IF;

  INSERT INTO chat_members (chat_id, user_id, role)
  VALUES
    (p_chat_id, p_user1_id, 'member'),
    (p_chat_id, p_user2_id, 'member');
END;
$$;

-- Создание группового чата.
CREATE OR REPLACE PROCEDURE sp_create_group_chat(
  p_owner_id uuid,
  p_title varchar,
  p_member_ids uuid[],
  INOUT p_chat_id uuid
)
LANGUAGE plpgsql
AS $$
DECLARE
  v_member uuid;
BEGIN
  IF p_title IS NULL OR length(btrim(p_title)) = 0 THEN
    RAISE EXCEPTION 'EMPTY_TITLE';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM users
    WHERE id = p_owner_id AND state = 'active'
  ) THEN
    RAISE EXCEPTION 'USER_NOT_FOUND';
  END IF;

  p_chat_id := NULL;

  INSERT INTO chats (type, title, created_by)
  VALUES ('group', p_title, p_owner_id)
  RETURNING id INTO p_chat_id;

  INSERT INTO chat_members (chat_id, user_id, role)
  VALUES (p_chat_id, p_owner_id, 'owner');

  IF p_member_ids IS NOT NULL THEN
    FOREACH v_member IN ARRAY p_member_ids LOOP
      CONTINUE WHEN v_member IS NULL OR v_member = p_owner_id;

      IF NOT EXISTS (
        SELECT 1 FROM users
        WHERE id = v_member AND state = 'active'
      ) THEN
        RAISE EXCEPTION 'USER_NOT_FOUND';
      END IF;

      IF NOT EXISTS (
        SELECT 1 FROM chat_members
        WHERE chat_id = p_chat_id
          AND user_id = v_member
          AND left_at IS NULL
      ) THEN
        INSERT INTO chat_members (chat_id, user_id, role)
        VALUES (p_chat_id, v_member, 'member');
      END IF;
    END LOOP;
  END IF;

  INSERT INTO journal_events (event_type, actor_user_id, details)
  VALUES (
    'membership_changed',
    p_owner_id,
    jsonb_build_object(
      'chat_id', p_chat_id,
      'owner_id', p_owner_id,
      'members', to_jsonb(p_member_ids)
    )
  );
END;
$$;

-- Добавление участника группы.
CREATE OR REPLACE PROCEDURE sp_add_chat_member(
  p_chat_id uuid,
  p_actor_id uuid,
  p_user_id uuid
)
LANGUAGE plpgsql
AS $$
DECLARE
  v_chat chats%ROWTYPE;
BEGIN
  SELECT * INTO v_chat FROM chats WHERE id = p_chat_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'CHAT_NOT_FOUND';
  END IF;

  IF v_chat.type <> 'group' THEN
    RAISE EXCEPTION 'DIRECT_CHAT_FIXED';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM chat_members
    WHERE chat_id = p_chat_id
      AND user_id = p_actor_id
      AND role = 'owner'
      AND left_at IS NULL
  ) THEN
    RAISE EXCEPTION 'ACCESS_DENIED';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM users
    WHERE id = p_user_id AND state = 'active'
  ) THEN
    RAISE EXCEPTION 'USER_NOT_FOUND';
  END IF;

  IF EXISTS (
    SELECT 1 FROM chat_members
    WHERE chat_id = p_chat_id
      AND user_id = p_user_id
      AND left_at IS NULL
  ) THEN
    RAISE EXCEPTION 'ALREADY_MEMBER';
  END IF;

  INSERT INTO chat_members (chat_id, user_id, role)
  VALUES (p_chat_id, p_user_id, 'member');

  INSERT INTO journal_events (event_type, actor_user_id, details)
  VALUES (
    'membership_changed',
    p_actor_id,
    jsonb_build_object(
      'chat_id', p_chat_id,
      'user_id', p_user_id,
      'action', 'added'
    )
  );
END;
$$;

-- Удаление участника группы (мягкое: фиксируется left_at).
CREATE OR REPLACE PROCEDURE sp_remove_chat_member(
  p_chat_id uuid,
  p_actor_id uuid,
  p_user_id uuid
)
LANGUAGE plpgsql
AS $$
DECLARE
  v_member chat_members%ROWTYPE;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM chat_members
    WHERE chat_id = p_chat_id
      AND user_id = p_actor_id
      AND role = 'owner'
      AND left_at IS NULL
  ) THEN
    RAISE EXCEPTION 'ACCESS_DENIED';
  END IF;

  SELECT * INTO v_member
  FROM chat_members
  WHERE chat_id = p_chat_id
    AND user_id = p_user_id
    AND left_at IS NULL
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'NOT_A_MEMBER';
  END IF;

  IF v_member.role = 'owner' THEN
    RAISE EXCEPTION 'CANNOT_REMOVE_OWNER';
  END IF;

  UPDATE chat_members
  SET left_at = now()
  WHERE id = v_member.id;

  INSERT INTO journal_events (event_type, actor_user_id, details)
  VALUES (
    'membership_changed',
    p_actor_id,
    jsonb_build_object(
      'chat_id', p_chat_id,
      'user_id', p_user_id,
      'action', 'removed'
    )
  );
END;
$$;

-- Управление индивидуальными правами участника группы.
CREATE OR REPLACE PROCEDURE sp_set_member_rights(
  p_chat_id uuid,
  p_actor_id uuid,
  p_user_id uuid,
  p_can_send boolean,
  p_can_react boolean
)
LANGUAGE plpgsql
AS $$
DECLARE
  v_member chat_members%ROWTYPE;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM chat_members
    WHERE chat_id = p_chat_id
      AND user_id = p_actor_id
      AND role = 'owner'
      AND left_at IS NULL
  ) THEN
    RAISE EXCEPTION 'ACCESS_DENIED';
  END IF;

  SELECT * INTO v_member
  FROM chat_members
  WHERE chat_id = p_chat_id
    AND user_id = p_user_id
    AND left_at IS NULL
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'NOT_A_MEMBER';
  END IF;

  IF v_member.role = 'owner' THEN
    RAISE EXCEPTION 'OWNER_RIGHTS_FIXED';
  END IF;

  UPDATE chat_members
  SET can_send_messages = p_can_send,
      can_react = p_can_react
  WHERE id = v_member.id;

  INSERT INTO journal_events (event_type, actor_user_id, details)
  VALUES (
    'rights_changed',
    p_actor_id,
    jsonb_build_object(
      'chat_id', p_chat_id,
      'user_id', p_user_id,
      'can_send_messages', p_can_send,
      'can_react', p_can_react
    )
  );
END;
$$;

-- Отправка сообщения и создание уведомлений получателям.
CREATE OR REPLACE PROCEDURE sp_send_message(
  p_chat_id uuid,
  p_sender_id uuid,
  p_message_type message_type,
  p_ciphertext bytea,
  p_nonce bytea,
  p_mac bytea,
  p_key_version integer,
  INOUT p_message_id uuid
)
LANGUAGE plpgsql
AS $$
BEGIN
  INSERT INTO messages (
    chat_id, sender_id, message_type,
    ciphertext, nonce, mac, key_version
  )
  VALUES (
    p_chat_id, p_sender_id, p_message_type,
    p_ciphertext, p_nonce, p_mac, p_key_version
  )
  RETURNING id INTO p_message_id;

  IF p_message_type <> 'system' THEN
    INSERT INTO notifications (
      user_id, event_type, chat_id, message_id
    )
    SELECT
      cm.user_id, 'new_message', p_chat_id, p_message_id
    FROM chat_members cm
    WHERE cm.chat_id = p_chat_id
      AND cm.user_id <> p_sender_id
      AND cm.left_at IS NULL;
  END IF;
END;
$$;

-- Подтверждение доставки сообщения.
CREATE OR REPLACE PROCEDURE sp_mark_delivered(
  p_message_id uuid,
  p_user_id uuid
)
LANGUAGE plpgsql
AS $$
DECLARE
  v_message messages%ROWTYPE;
BEGIN
  SELECT * INTO v_message FROM messages WHERE id = p_message_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'MESSAGE_NOT_FOUND';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM chat_members
    WHERE chat_id = v_message.chat_id
      AND user_id = p_user_id
      AND left_at IS NULL
  ) THEN
    RAISE EXCEPTION 'NOT_A_MEMBER';
  END IF;

  INSERT INTO message_receipts (
    message_id, user_id, delivered_at
  )
  VALUES (p_message_id, p_user_id, now())
  ON CONFLICT (message_id, user_id) DO UPDATE
  SET delivered_at = COALESCE(
    message_receipts.delivered_at,
    EXCLUDED.delivered_at
  );
END;
$$;

-- Отметка всех доступных сообщений чата как прочитанных.
CREATE OR REPLACE PROCEDURE sp_mark_chat_read(
  p_chat_id uuid,
  p_user_id uuid
)
LANGUAGE plpgsql
AS $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM chat_members
    WHERE chat_id = p_chat_id
      AND user_id = p_user_id
      AND left_at IS NULL
  ) THEN
    RAISE EXCEPTION 'NOT_A_MEMBER';
  END IF;

  INSERT INTO message_receipts (
    message_id, user_id, delivered_at, read_at
  )
  SELECT
    m.id, p_user_id, now(), now()
  FROM messages m
  WHERE m.chat_id = p_chat_id
    AND m.sender_id <> p_user_id
    AND m.deleted_at IS NULL
    AND NOT EXISTS (
      SELECT 1 FROM message_receipts r
      WHERE r.message_id = m.id
        AND r.user_id = p_user_id
        AND r.read_at IS NOT NULL
    )
  ON CONFLICT (message_id, user_id) DO UPDATE
  SET delivered_at = COALESCE(
        message_receipts.delivered_at,
        EXCLUDED.delivered_at
      ),
      read_at = COALESCE(
        message_receipts.read_at,
        EXCLUDED.read_at
      );
END;
$$;

-- Мягкое удаление сообщения. Автор удаляет своё сообщение,
-- администратор системы -- любое.
CREATE OR REPLACE PROCEDURE sp_delete_message(
  p_message_id uuid,
  p_actor_id uuid
)
LANGUAGE plpgsql
AS $$
DECLARE
  v_message messages%ROWTYPE;
  v_actor users%ROWTYPE;
BEGIN
  SELECT * INTO v_actor FROM users WHERE id = p_actor_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'USER_NOT_FOUND';
  END IF;

  SELECT * INTO v_message
  FROM messages
  WHERE id = p_message_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'MESSAGE_NOT_FOUND';
  END IF;

  IF v_message.deleted_at IS NOT NULL THEN
    RAISE EXCEPTION 'MESSAGE_ALREADY_DELETED';
  END IF;

  IF v_actor.role <> 'admin'
      AND v_message.sender_id <> p_actor_id THEN
    RAISE EXCEPTION 'ACCESS_DENIED';
  END IF;

  UPDATE messages
  SET deleted_at = now(),
      deleted_by = p_actor_id
  WHERE id = p_message_id;

  INSERT INTO journal_events (event_type, actor_user_id, details)
  VALUES (
    'message_deleted',
    p_actor_id,
    jsonb_build_object(
      'chat_id', v_message.chat_id,
      'message_id', p_message_id
    )
  );
END;
$$;

-- Блокировка и разблокировка учётной записи.
CREATE OR REPLACE PROCEDURE sp_set_user_state(
  p_user_id uuid,
  p_admin_id uuid,
  p_state user_state
)
LANGUAGE plpgsql
AS $$
DECLARE
  v_admin users%ROWTYPE;
  v_target users%ROWTYPE;
BEGIN
  SELECT * INTO v_admin FROM users WHERE id = p_admin_id;

  IF NOT FOUND OR v_admin.role <> 'admin'
      OR v_admin.state <> 'active' THEN
    RAISE EXCEPTION 'ACCESS_DENIED';
  END IF;

  IF p_user_id = p_admin_id AND p_state = 'blocked' THEN
    RAISE EXCEPTION 'CANNOT_BLOCK_SELF';
  END IF;

  SELECT * INTO v_target
  FROM users
  WHERE id = p_user_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'USER_NOT_FOUND';
  END IF;

  IF v_target.role = 'admin'
      AND p_state = 'blocked'
      AND (
        SELECT count(*) FROM users
        WHERE role = 'admin' AND state = 'active'
      ) <= 1 THEN
    RAISE EXCEPTION 'LAST_ADMIN';
  END IF;

  UPDATE users SET state = p_state WHERE id = p_user_id;

  IF p_state = 'blocked' THEN
    UPDATE user_sessions
    SET revoked_at = now()
    WHERE user_id = p_user_id AND revoked_at IS NULL;

    INSERT INTO journal_events (
      event_type, actor_user_id, details
    )
    VALUES (
      'user_blocked',
      p_admin_id,
      jsonb_build_object('user_id', p_user_id)
    );
  ELSE
    INSERT INTO journal_events (
      event_type, actor_user_id, details
    )
    VALUES (
      'user_unblocked',
      p_admin_id,
      jsonb_build_object('user_id', p_user_id)
    );
  END IF;
END;
$$;

-- Принудительное завершение сессии администратором.
CREATE OR REPLACE PROCEDURE sp_revoke_session(
  p_session_id uuid,
  p_admin_id uuid
)
LANGUAGE plpgsql
AS $$
DECLARE
  v_admin users%ROWTYPE;
  v_session user_sessions%ROWTYPE;
BEGIN
  SELECT * INTO v_admin FROM users WHERE id = p_admin_id;

  IF NOT FOUND OR v_admin.role <> 'admin'
      OR v_admin.state <> 'active' THEN
    RAISE EXCEPTION 'ACCESS_DENIED';
  END IF;

  SELECT * INTO v_session
  FROM user_sessions
  WHERE id = p_session_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'SESSION_NOT_FOUND';
  END IF;

  IF v_session.revoked_at IS NOT NULL THEN
    RAISE EXCEPTION 'SESSION_ALREADY_REVOKED';
  END IF;

  UPDATE user_sessions
  SET revoked_at = now()
  WHERE id = p_session_id;

  INSERT INTO journal_events (event_type, actor_user_id, details)
  VALUES (
    'session_revoked',
    p_admin_id,
    jsonb_build_object(
      'session_id', p_session_id,
      'user_id', v_session.user_id
    )
  );
END;
$$;

-- Постраничная выдача истории сообщений с проверкой членства.
CREATE OR REPLACE FUNCTION fn_get_chat_history(
  p_chat_id uuid,
  p_user_id uuid,
  p_before timestamptz DEFAULT NULL,
  p_limit integer DEFAULT 50
)
RETURNS TABLE (
  id uuid,
  sender_id uuid,
  message_type message_type,
  ciphertext bytea,
  nonce bytea,
  mac bytea,
  key_version integer,
  created_at timestamptz,
  deleted_at timestamptz
)
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
  v_limit integer;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM chat_members
    WHERE chat_id = p_chat_id
      AND user_id = p_user_id
      AND left_at IS NULL
  ) THEN
    RAISE EXCEPTION 'NOT_A_MEMBER';
  END IF;

  v_limit := LEAST(GREATEST(COALESCE(p_limit, 50), 1), 100);

  RETURN QUERY
  SELECT
    m.id,
    m.sender_id,
    m.message_type,
    m.ciphertext,
    m.nonce,
    m.mac,
    m.key_version,
    m.created_at,
    m.deleted_at
  FROM messages m
  WHERE m.chat_id = p_chat_id
    AND (p_before IS NULL OR m.created_at < p_before)
  ORDER BY m.created_at DESC, m.id DESC
  LIMIT v_limit;
END;
$$;

COMMIT;

-- ------------------------------------------------------------
-- 8. Примечания по разграничению прав
-- ------------------------------------------------------------
-- Приложение подключается к базе данных отдельной ролью.
-- Пример (выполняется администратором СУБД):
--
-- CREATE ROLE zpok_app LOGIN PASSWORD '...';
-- GRANT CONNECT ON DATABASE zpok TO zpok_app;
-- GRANT USAGE ON SCHEMA public TO zpok_app;
-- GRANT SELECT ON ALL TABLES IN SCHEMA public TO zpok_app;
-- GRANT INSERT, UPDATE ON users, invites, registration_requests,
--   chats, chat_members, messages, attachments, message_receipts,
--   message_reactions, notifications, user_sessions,
--   journal_events TO zpok_app;
-- GRANT EXECUTE ON ALL PROCEDURES IN SCHEMA public TO zpok_app;
-- GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO zpok_app;
--
-- Для журнала допускаются только SELECT и INSERT; изменение и
-- удаление запрещены триггером trg_journal_immutable.
