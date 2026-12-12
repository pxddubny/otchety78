#!/usr/bin/env bash
# Пересоздание базы ЗПОК в контейнере и проверка схемы.
# Запуск: ./run.sh
set -euo pipefail
cd "$(dirname "$0")"

DB=zpok-lab2-db
PORT=55432

if ! docker ps --format '{{.Names}}' | grep -qx "$DB"; then
  docker run -d --rm --name "$DB" -e POSTGRES_PASSWORD=lab2 -e POSTGRES_DB=zpok \
    -p "$PORT":5432 postgres:16-alpine >/dev/null
  until docker exec "$DB" pg_isready -U postgres -q; do sleep 1; done
fi

docker exec "$DB" psql -U postgres -q -c 'DROP DATABASE IF EXISTS zpok' -c 'CREATE DATABASE zpok'
docker exec -i "$DB" psql -U postgres -d zpok -v ON_ERROR_STOP=1 -q -f - < schema.sql
docker exec -i "$DB" psql -U postgres -d zpok -v ON_ERROR_STOP=1 -q -f - < procedures.sql
docker exec -i "$DB" psql -U postgres -d zpok -v ON_ERROR_STOP=1 -f - < seed.sql
docker exec -i "$DB" psql -U postgres -d zpok -v ON_ERROR_STOP=1 -f - < tests.sql
