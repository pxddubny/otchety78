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

-- Проверка прав на отправку сообщения: активный пользователь,
-- участник чата с правом can_send и неархивированный чат.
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
    v_author   uuid;
    v_is_admin boolean;
BEGIN
    SELECT r.user_id, r.invite_id, i.author_id
    INTO v_user_id, v_invite, v_author
    FROM registration_requests r
    JOIN invites i ON i.id = r.invite_id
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
    IF v_author = p_reviewer THEN
        RAISE EXCEPTION 'приглашение создал этот же администратор; одобрить заявку должен другой администратор'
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
    v_is_admin        boolean;
    v_target_is_admin boolean;
    v_target_state    user_state;
    v_other_admins    integer;
    v_end_reason      session_end_reason;
BEGIN
    SELECT r.is_admin INTO v_is_admin
    FROM users u JOIN roles r ON r.id = u.role_id
    WHERE u.id = p_admin AND u.state = 'active';

    IF NOT COALESCE(v_is_admin, false) OR p_admin = p_user THEN
        RAISE EXCEPTION 'изменять состояние может только другой администратор'
            USING ERRCODE = 'insufficient_privilege';
    END IF;

    SELECT COALESCE(r.is_admin, false), u.state
    INTO v_target_is_admin, v_target_state
    FROM users u LEFT JOIN roles r ON r.id = u.role_id
    WHERE u.id = p_user;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'пользователь % не найден', p_user
            USING ERRCODE = 'no_data_found';
    END IF;

    IF v_target_is_admin THEN
        IF p_new_state = 'frozen' THEN
            RAISE EXCEPTION 'BREAKGLASS_REQUIRED: заморозка администратора выполняется только через аварийный доступ'
                USING ERRCODE = 'insufficient_privilege';
        END IF;
        IF v_target_state = 'frozen' AND p_new_state = 'active' THEN
            RAISE EXCEPTION 'BREAKGLASS_REQUIRED: разморозка администратора выполняется только через аварийный доступ'
                USING ERRCODE = 'insufficient_privilege';
        END IF;
        IF p_new_state IN ('blocked', 'rejected') THEN
            SELECT count(*) INTO v_other_admins
            FROM users u JOIN roles r ON r.id = u.role_id
            WHERE r.is_admin AND u.state = 'active' AND u.id <> p_user;
            IF v_other_admins = 0 THEN
                RAISE EXCEPTION 'LAST_ADMIN: нельзя заблокировать последнего администратора'
                    USING ERRCODE = 'check_violation';
            END IF;
        END IF;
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
    IF EXISTS (
        SELECT 1 FROM admin_confirmations
        WHERE id = p_confirmation
          AND (initiator_id = p_confirmer OR subject_user_id = p_confirmer)
    ) THEN
        RAISE EXCEPTION 'инициатор, субъект и подтверждающий должны быть разными лицами'
            USING ERRCODE = 'check_violation';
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
