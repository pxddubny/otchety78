-- =====================================================================
--  Проверка схемы ЗПОК: наполнение и контрольные сценарии.
--  Запуск: psql -U postgres -d zpok -v ON_ERROR_STOP=1 -f seed.sql
-- =====================================================================
BEGIN;

INSERT INTO roles (code, title, rank) VALUES
  ('ceo',       'Генеральный директор', 1),
  ('director',  'Начальник управления', 2),
  ('head',      'Начальник отдела',     3),
  ('employee',  'Специалист',           4),
  ('admin',     'Администратор системы', 1);

-- Индивидуальный предел не задан: триггер ставит ранг роли минус один.
INSERT INTO users (last_name, first_name, login, department, position, role_id,
                   password_hash, password_salt)
VALUES
  ('Поддерегин', 'Иван',    'podderegin', 'Управление ИТ', 'Начальник отдела', 3,
     decode(repeat('ab', 32), 'hex'), decode(repeat('01', 16), 'hex')),
  ('Иванов',     'Пётр',    'ivanov',     'Управление ИТ', 'Специалист',       4,
     decode(repeat('cd', 32), 'hex'), decode(repeat('02', 16), 'hex')),
  ('Сидорова',   'Анна',    'sidorova',   'Бухгалтерия',   'Генеральный директор', 1,
     decode(repeat('ef', 32), 'hex'), decode(repeat('03', 16), 'hex'));

INSERT INTO invites (token_hash, type, department, full_name, expires_at, max_registrations, author_id)
SELECT decode(repeat('11', 32), 'hex'), 'individual', 'Управление ИТ', 'Петров Пётр',
       now() + interval '7 days', 2, id
  FROM users WHERE login = 'podderegin';

INSERT INTO registration_requests (full_name, login, department, position, declared_qualification,
                                   invite_id, ip, client_info)
SELECT 'Петров Пётр Петрович', 'petrov', 'Управление ИТ', 'Специалист', 'высшее',
       i.id, '10.10.1.15', 'ЗПОК 1.0.0, Windows 11'
  FROM invites i;

-- Устройства: первое активно, попытка привязать второе активное должна упасть.
INSERT INTO devices (id, user_id, platform, app_version, ik_enc_pub, ik_sig_pub, ik_auth_pub, auth_key_id)
SELECT '11111111-1111-1111-1111-111111111111'::uuid, id, 'windows', '1.0.0',
       decode(repeat('21', 32), 'hex'), decode(repeat('31', 32), 'hex'),
       decode(repeat('41', 32), 'hex'), 'ik_auth:01H1'
  FROM users WHERE login = 'podderegin';

INSERT INTO sessions (user_id, device_id, auth_key_id, token_hash, expires_at, idle_expires_at, ip)
SELECT u.id, d.id, d.auth_key_id, decode(repeat('51', 32), 'hex'),
       now() + interval '30 days', now() + interval '7 days', '10.10.1.20'
  FROM users u JOIN devices d ON d.user_id = u.id WHERE u.login = 'podderegin';

INSERT INTO ip_allowlist (network, comment)
VALUES ('10.10.0.0/16', 'корпоративная сеть'), ('192.168.100.0/24', 'резервный канал');

-- Личный чат с проверкой иерархии: специалист (ранг 4) пишет начальнику отдела (ранг 3).
DO $$
DECLARE
  v_chat uuid;
  v_bad  boolean := false;
BEGIN
  v_chat := fn_create_direct_chat(
    (SELECT id FROM users WHERE login = 'ivanov'),
    (SELECT id FROM users WHERE login = 'podderegin'));
  RAISE NOTICE 'личный чат создан: %', v_chat;

  -- Обратное направление допустимо тоже: у начальника предел = 4 >= ранг специалиста 4.
  PERFORM fn_create_direct_chat(
    (SELECT id FROM users WHERE login = 'podderegin'),
    (SELECT id FROM users WHERE login = 'ivanov'));

  -- Нарушение: специалист (предел 4) не может писать генеральному директору (ранг 1).
  BEGIN
    PERFORM fn_create_direct_chat(
      (SELECT id FROM users WHERE login = 'ivanov'),
      (SELECT id FROM users WHERE login = 'sidorova'));
  EXCEPTION WHEN check_violation THEN
    v_bad := true;
  END;
  IF NOT v_bad THEN
    RAISE EXCEPTION 'иерархия не проверена';
  END IF;
  RAISE NOTICE 'проверка иерархии пройдена';
END $$;

INSERT INTO chats (type, title) VALUES ('group', 'Проект ЗПОК');

INSERT INTO chat_key_versions (chat_id, version)
SELECT id, 1 FROM chats WHERE type = 'group';

INSERT INTO chat_members (chat_id, user_id, is_owner, can_send, can_react, can_manage_rights, can_delete_others)
SELECT c.id, u.id, u.login = 'podderegin', true, true, u.login = 'podderegin', u.login = 'podderegin'
  FROM chats c, users u
 WHERE c.type = 'group' AND u.login IN ('podderegin', 'ivanov', 'sidorova');

INSERT INTO chat_key_envelopes (chat_id, key_version, recipient_id, recipient_key_id, wrapped_key)
SELECT c.id, 1, d.user_id, d.auth_key_id, decode(repeat('61', 24), 'hex')
  FROM chats c JOIN devices d ON d.state = 'active'
 WHERE c.type = 'group';

-- Сообщение: только шифртекст, автор -- специалист; счётчик непрочитанных растёт у остальных.
INSERT INTO messages (chat_id, author_id, key_version, ciphertext, iv, mac, sig_key_id, signature)
SELECT c.id, u.id, 1, decode(repeat('71', 40), 'hex'), decode(repeat('81', 16), 'hex'),
       decode(repeat('91', 8), 'hex'), 'ik_sig:01H1', decode(repeat('a1', 40), 'hex')
  FROM chats c, users u WHERE c.type = 'group' AND u.login = 'ivanov';

INSERT INTO attachments (message_id, file_name, content_type, size_bytes, wrapped_key, mac, storage_path)
SELECT msg.id, 'протокол.pdf', 'application/pdf', 245760,
       decode(repeat('b1', 24), 'hex'), decode(repeat('c1', 8), 'hex'),
       '/var/lib/zpok/att/2026/11/protokol.enc'
  FROM messages msg;

INSERT INTO message_receipts (message_id, user_id, delivered_at)
SELECT msg.id, u.id, now() FROM messages msg, users u WHERE u.login = 'podderegin';

INSERT INTO message_reactions (message_id, user_id, reaction)
SELECT msg.id, u.id, 'ok' FROM messages msg, users u WHERE u.login = 'podderegin';

-- Чтение чата обнуляет счётчик.
UPDATE chat_members m SET unread_count = 0
 WHERE m.chat_id = (SELECT id FROM chats WHERE type = 'group')
   AND m.user_id = (SELECT id FROM users WHERE login = 'sidorova');

INSERT INTO notifications (recipient_id, event_type, related_chat_id, related_message_id)
SELECT m.user_id, 'message.new', m.chat_id, msg.id
  FROM chat_members m
  JOIN messages msg ON msg.chat_id = m.chat_id
 WHERE m.user_id <> msg.author_id;

-- Заявка на перенос устройства: администратор не может подтвердить свою заявку.
INSERT INTO devices (id, user_id, platform, app_version, ik_enc_pub, ik_sig_pub, ik_auth_pub, auth_key_id, state)
SELECT '22222222-2222-2222-2222-222222222222'::uuid, id, 'linux', '1.0.0',
       decode(repeat('d1', 32), 'hex'), decode(repeat('e1', 32), 'hex'),
       decode(repeat('f1', 32), 'hex'), 'ik_auth:01H2', 'pending_transfer'
  FROM users WHERE login = 'podderegin';

INSERT INTO device_transfer_requests (user_id, new_device_id, ip, reviewer_id, confirm_expires_at, state)
VALUES
  ((SELECT id FROM users WHERE login = 'ivanov'),
   '22222222-2222-2222-2222-222222222222'::uuid, '10.10.1.35', NULL, NULL, 'pending');

INSERT INTO key_backups (user_id, version, salt, kdf_params, ciphertext, mac)
SELECT id, 1, decode(repeat('a5', 16), 'hex'), '{"iterations": 100000}'::jsonb,
       decode(repeat('b5', 64), 'hex'), decode(repeat('c5', 8), 'hex')
  FROM users WHERE login = 'podderegin';

INSERT INTO journal_events (actor_kind, actor_id, action, subject_type, subject_id, ip, details)
SELECT 'admin', u.id, 'user.role.changed', 'user',
       (SELECT id FROM users WHERE login = 'ivanov'), '10.10.1.20',
       jsonb_build_object('from', 'employee', 'to', 'head')
  FROM users u WHERE u.login = 'podderegin';

COMMIT;
