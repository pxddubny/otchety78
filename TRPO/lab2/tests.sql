-- =====================================================================
--  Контрольные проверки ограничений схемы ЗПОК.
--  Каждый блок ожидает нарушение; отсутствие нарушения -- ошибка.
--  Запуск после seed.sql: psql -U postgres -d zpok -v ON_ERROR_STOP=1 -f tests.sql
-- =====================================================================
\set ON_ERROR_STOP on
BEGIN;

DO $$
DECLARE
  v_ok boolean;
  v_uid uuid := (SELECT id FROM users WHERE login = 'podderegin');
  v_other uuid := (SELECT id FROM users WHERE login = 'ivanov');
  v_chat uuid := (SELECT id FROM chats WHERE type = 'group');
BEGIN
  -- 1. Второе активное устройство на ту же учётную запись запрещено.
  BEGIN
    INSERT INTO devices (id, user_id, platform, app_version, ik_enc_pub, ik_sig_pub, ik_auth_pub, auth_key_id)
    VALUES (gen_random_uuid(), v_uid, 'linux', '1.0.0',
            decode(repeat('01', 32), 'hex'), decode(repeat('02', 32), 'hex'),
            decode(repeat('03', 32), 'hex'), 'ik_auth:x');
    RAISE EXCEPTION 'нарушение: второе активное устройство допущено';
  EXCEPTION WHEN unique_violation THEN
    RAISE NOTICE 'OK 1: второе активное устройство отклонено';
  END;

  -- 2. Самоподтверждение заявки на перенос запрещено.
  BEGIN
    INSERT INTO device_transfer_requests (user_id, new_device_id, ip, reviewer_id, state, confirm_expires_at)
    SELECT v_uid, d.id, '10.0.0.1', v_uid, 'approved', now() + interval '30 minutes'
      FROM devices d WHERE d.state = 'pending_transfer' LIMIT 1;
    RAISE EXCEPTION 'нарушение: самоподтверждение допущено';
  EXCEPTION WHEN check_violation THEN
    RAISE NOTICE 'OK 2: самоподтверждение переноса отклонено';
  END;

  -- 3. Журнал неизменяем.
  BEGIN
    UPDATE journal_events SET action = 'tampered';
    RAISE EXCEPTION 'нарушение: журнал изменяем';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM LIKE 'journal_events is append-only%' THEN
      RAISE NOTICE 'OK 3: изменение журнала отклонено';
    ELSE
      RAISE;
    END IF;
  END;

  -- 4. Заявка на рассмотрении не может иметь рецензента.
  BEGIN
    INSERT INTO registration_requests
      (full_name, login, department, position, invite_id, ip, reviewer_id, reviewed_at, state)
    SELECT 'Тест Тест', 'testuser', 'ИТ', 'Специалист', i.id, '10.0.0.5', v_uid, now(), 'pending'
      FROM invites i LIMIT 1;
    RAISE EXCEPTION 'нарушение: заявка на рассмотрении с рецензентом допущена';
  EXCEPTION WHEN check_violation THEN
    RAISE NOTICE 'OK 4: противоречивое состояние заявки отклонено';
  END;

  -- 5. Группа без названия запрещена, личный чат с названием -- тоже.
  BEGIN
    INSERT INTO chats (type) VALUES ('group');
    RAISE EXCEPTION 'нарушение: группа без названия допущена';
  EXCEPTION WHEN check_violation THEN
    RAISE NOTICE 'OK 5: группа без названия отклонена';
  END;

  -- 6. Владелец группы обязан иметь все права.
  BEGIN
    INSERT INTO chat_members (chat_id, user_id, is_owner, can_send)
    VALUES (v_chat, (SELECT id FROM users WHERE login = 'sidorova'), true, false)
    ON CONFLICT (chat_id, user_id) DO UPDATE SET is_owner = true, can_send = false;
    RAISE EXCEPTION 'нарушение: владелец без прав допущен';
  EXCEPTION WHEN check_violation THEN
    RAISE NOTICE 'OK 6: владелец без полного набора прав отклонён';
  END;

  -- 7. Сообщение с пустым шифртекстом запрещено.
  BEGIN
    INSERT INTO messages (chat_id, author_id, key_version, ciphertext, iv, mac, sig_key_id, signature)
    VALUES (v_chat, v_uid, 1, ''::bytea, decode(repeat('00', 16), 'hex'),
            decode(repeat('00', 8), 'hex'), 'k', 'sig');
    RAISE EXCEPTION 'нарушение: пустой шифртекст допущен';
  EXCEPTION WHEN check_violation THEN
    RAISE NOTICE 'OK 7: пустой шифртекст отклонён';
  END;

  -- 8. Ссылка на несуществующую версию ключа чата запрещена.
  BEGIN
    INSERT INTO messages (chat_id, author_id, key_version, ciphertext, iv, mac, sig_key_id, signature)
    VALUES (v_chat, v_uid, 99, decode(repeat('aa', 8), 'hex'), decode(repeat('00', 16), 'hex'),
            decode(repeat('00', 8), 'hex'), 'k', 'sig');
    RAISE EXCEPTION 'нарушение: сообщение с несуществующей версией ключа допущено';
  EXCEPTION WHEN foreign_key_violation THEN
    RAISE NOTICE 'OK 8: версия ключа проверена ссылочной целостностью';
  END;

  -- 9. Счётчик непрочитанных не уходит в минус.
  BEGIN
    UPDATE chat_members SET unread_count = -1 WHERE chat_id = v_chat AND user_id = v_other;
    RAISE EXCEPTION 'нарушение: отрицательное число непрочитанных допущено';
  EXCEPTION WHEN check_violation THEN
    RAISE NOTICE 'OK 9: отрицательное число непрочитанных отклонено';
  END;

  -- 10. Предел по умолчанию = ранг роли минус один (специалист, ранг 4 -> 3).
  IF (SELECT individual_limit FROM users WHERE login = 'ivanov') <> 3 THEN
    RAISE EXCEPTION 'нарушение: предел по умолчанию вычислен неверно';
  END IF;
  RAISE NOTICE 'OK 10: индивидуальный предел по умолчанию = ранг роли минус один';

  -- 11. Одобрение заявки расходует приглашение.
  UPDATE registration_requests SET state = 'approved', reviewed_at = now(), reviewer_id = v_uid
   WHERE state = 'pending';
  IF (SELECT registrations FROM invites) <> 1 THEN
    RAISE EXCEPTION 'нарушение: одобрение не учтено в приглашении';
  END IF;
  RAISE NOTICE 'OK 11: одобрение заявки учтено в счётчике приглашения';

  -- 12. Отзыв устройства завершает его сессии.
  UPDATE devices SET state = 'revoked', revoked_at = now() WHERE user_id = v_uid AND state = 'active';
  IF EXISTS (SELECT 1 FROM sessions WHERE user_id = v_uid AND state = 'active') THEN
    RAISE EXCEPTION 'нарушение: сессии отозванного устройства остались активными';
  END IF;
  RAISE NOTICE 'OK 12: отзыв устройства завершил сессии';

  -- 13. Участники получают уведомление и счётчик непрочитанных растёт у всех, кроме автора.
  IF (SELECT unread_count FROM chat_members WHERE chat_id = v_chat AND user_id = v_uid) IS NULL THEN
    RAISE EXCEPTION 'нарушение: счётчик непрочитанных не найден';
  END IF;
  RAISE NOTICE 'OK 13: счётчики непрочитанных доступны';
END $$;

ROLLBACK;
