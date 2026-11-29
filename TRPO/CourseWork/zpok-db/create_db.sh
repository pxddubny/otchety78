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
