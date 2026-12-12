-- Контрольные проверки схемы ЗПОК: структура и бизнес-ограничения.
-- Запуск: psql -v ON_ERROR_STOP=1 -d zpok -f tests.sql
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

\echo '--- 2. Начальные данные ---'
SELECT code, rank, is_admin FROM roles ORDER BY id;
SELECT count(*) AS settings FROM security_settings;

\echo '--- 3. Ограничения (ошибки внутри блоков перехватываются и ожидаемы) ---'
BEGIN;
DO $$
DECLARE
    r_id  smallint;
    u1    uuid;
    u2    uuid;
    c1    uuid;
    d1    uuid := gen_random_uuid();
    d2    uuid := gen_random_uuid();
BEGIN
    SELECT id INTO r_id FROM roles WHERE code = 'employee';

    INSERT INTO users (role_id, login, last_name, first_name, department, job_title,
                       password_hash, state, creation_method)
    VALUES (r_id, 'test_user_1', 'Тестов', 'Тест', 'ОТ', 'тестировщик', 'x', 'active', 'direct')
    RETURNING id INTO u1;

    INSERT INTO users (role_id, login, last_name, first_name, department, job_title,
                       password_hash, state, creation_method)
    VALUES (r_id, 'test_user_2', 'Второй', 'Тест', 'ОТ', 'тестировщик', 'x', 'active', 'direct')
    RETURNING id INTO u2;

    -- 2. предел по умолчанию = ранг роли - 1
    ASSERT (SELECT individual_limit FROM users WHERE id = u1)
         = (SELECT rank - 1 FROM roles WHERE id = r_id),
           'individual_limit must default to rank - 1';
    RAISE NOTICE 'OK 2: individual_limit = rank - 1';

    -- 3. журнал только на добавление
    INSERT INTO journal_events (actor_kind, actor_id, action, entry_hash)
    VALUES ('user', u1, 'login', '\x00');
    BEGIN
        UPDATE journal_events SET ip = '10.0.0.1' WHERE actor_id = u1;
        RAISE EXCEPTION 'journal UPDATE unexpectedly succeeded';
    EXCEPTION WHEN integrity_constraint_violation THEN
        RAISE NOTICE 'OK 3: journal_events is append-only';
    END;

    -- 4. одно активное устройство на пользователя
    INSERT INTO devices (id, user_id, ik_enc_pub, ik_sig_pub, ik_auth_pub,
                         key_fingerprint, client_version, state, bound_at)
    VALUES (d1, u1, '\x01', '\x01', '\x01', '\x01', '1.0', 'active', now());
    BEGIN
        INSERT INTO devices (id, user_id, ik_enc_pub, ik_sig_pub, ik_auth_pub,
                             key_fingerprint, client_version, state, bound_at)
        VALUES (gen_random_uuid(), u1, '\x01', '\x01', '\x01', '\x01', '1.0', 'active', now());
        RAISE EXCEPTION 'second active device unexpectedly accepted';
    EXCEPTION WHEN unique_violation THEN
        RAISE NOTICE 'OK 4: one active device per user';
    END;

    -- 5. самоподтверждение административного действия запрещено
    INSERT INTO devices (id, user_id, ik_enc_pub, ik_sig_pub, ik_auth_pub,
                         key_fingerprint, client_version, state)
    VALUES (d2, u1, '\x02', '\x02', '\x02', '\x02', '1.0', 'pending');
    BEGIN
        INSERT INTO device_transfer_requests (user_id, new_device_id, ip, reviewer_id, reviewed_at)
        VALUES (u1, d2, '10.0.0.1', u1, now());
        RAISE EXCEPTION 'self-approval of transfer unexpectedly accepted';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'OK 5: self-approval of transfer is forbidden';
    END;
    BEGIN
        INSERT INTO admin_confirmations (action_type, initiator_id, subject_user_id,
                                         confirmer_id, state, resolved_at)
        VALUES ('security_policy_change', u1, u2, u1, 'approved', now());
        RAISE EXCEPTION 'admin self-confirmation unexpectedly accepted';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'OK 5: admin self-confirmation is forbidden';
    END;

    -- 6. сообщение без шифртекста, подписи и имитовставки отклонено
    INSERT INTO chats (type, title, created_by) VALUES ('group', 'тестовый чат', u1)
    RETURNING id INTO c1;
    INSERT INTO chat_key_versions (chat_id, version, created_by) VALUES (c1, 1, u1);
    BEGIN
        INSERT INTO messages (chat_id, author_id, signer_device_id, key_version, ciphertext)
        VALUES (c1, u1, d1, 1, NULL);
        RAISE EXCEPTION 'message without payload unexpectedly accepted';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'OK 6: message payload is mandatory';
    END;

    -- 7. отрицательное число непрочитанных отклонено
    BEGIN
        INSERT INTO chat_members (chat_id, user_id, unread_count) VALUES (c1, u1, -1);
        RAISE EXCEPTION 'negative unread_count unexpectedly accepted';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'OK 7: unread_count is non-negative';
    END;

    -- 8. запись журнала пользователя без идентификатора отклонена
    BEGIN
        INSERT INTO journal_events (actor_kind, actor_id, action, entry_hash)
        VALUES ('user', NULL, 'login', '\x01');
        RAISE EXCEPTION 'journal record without actor unexpectedly accepted';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'OK 8: journal actor is mandatory for user';
    END;

    -- 9. дублирование логина отклонено
    BEGIN
        INSERT INTO users (role_id, login, last_name, first_name, department, job_title,
                           password_hash, state, creation_method)
        VALUES (r_id, 'test_user_1', 'Дубль', 'Тест', 'ОТ', 'тестировщик', 'x', 'active', 'direct');
        RAISE EXCEPTION 'duplicate login unexpectedly accepted';
    EXCEPTION WHEN unique_violation THEN
        RAISE NOTICE 'OK 9: login is unique';
    END;

    -- 10. личный чат на ту же пару пользователей не создаётся дважды
    INSERT INTO chats (type, direct_user_low, direct_user_high, created_by)
    VALUES ('direct', least(u1, u2), greatest(u1, u2), u1);
    BEGIN
        INSERT INTO chats (type, direct_user_low, direct_user_high, created_by)
        VALUES ('direct', least(u1, u2), greatest(u1, u2), u1);
        RAISE EXCEPTION 'duplicate direct chat unexpectedly accepted';
    EXCEPTION WHEN unique_violation THEN
        RAISE NOTICE 'OK 10: one direct chat per pair';
    END;
END
$$;
ROLLBACK;
