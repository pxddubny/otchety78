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
