#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

set -a
source .env
set +a

DB="${MYSQL_DATABASE:-${DB_NAME:-streamingdb}}"
VERIFY_DB="${DB}_verify"
BACKUP_FILE="${1:-$(ls -t backups/${DB}_*.sql.gz 2>/dev/null | head -n 1)}"

if [[ -z "$BACKUP_FILE" || ! -f "$BACKUP_FILE" ]]; then
  echo "Помилка: файл резервної копії не знайдено!"
  exit 1
fi

echo "Перевірка архіву: $BACKUP_FILE"

docker compose exec -T -e MYSQL_PWD="$MYSQL_ROOT_PASSWORD" primary mysql -uroot -e \
  "DROP DATABASE IF EXISTS \`${VERIFY_DB}\`; CREATE DATABASE \`${VERIFY_DB}\` CHARACTER SET utf8mb4;"

gunzip -c "$BACKUP_FILE" | docker compose exec -T -e MYSQL_PWD="$MYSQL_ROOT_PASSWORD" primary mysql -uroot "${VERIFY_DB}"

TABLES=$(docker compose exec -T -e MYSQL_PWD="$MYSQL_ROOT_PASSWORD" primary mysql -N -s -e \
  "SELECT table_name FROM information_schema.tables WHERE table_schema='${DB}' AND table_type='BASE TABLE' ORDER BY table_name;")

printf "%-22s %10s %10s  %s\n" "TABLE" "ORIGINAL" "RESTORED" "RESULT"
STATUS=0

for TBL in $TABLES; do
  ORIG_CNT=$(docker compose exec -T -e MYSQL_PWD="$MYSQL_ROOT_PASSWORD" primary mysql -N -s -e \
    "SELECT COUNT(*) FROM \`${DB}\`.\`${TBL}\`;")
  REST_CNT=$(docker compose exec -T -e MYSQL_PWD="$MYSQL_ROOT_PASSWORD" primary mysql -N -s -e \
    "SELECT COUNT(*) FROM \`${VERIFY_DB}\`.\`${TBL}\`;")

  if [[ "$ORIG_CNT" -eq "$REST_CNT" ]]; then
    RES="OK"
  else
    RES="MISMATCH"
    STATUS=1
  fi
  printf "%-22s %10s %10s  %s\n" "$TBL" "$ORIG_CNT" "$REST_CNT" "$RES"
done

docker compose exec -T -e MYSQL_PWD="$MYSQL_ROOT_PASSWORD" primary mysql -e \
  "DROP DATABASE IF EXISTS \`${VERIFY_DB}\`;"

if [[ "$STATUS" -eq 0 ]]; then
  echo "Копія придатна до відновлення."
else
  echo "Помилка: виявлено розбіжності при відновленні!"
fi

exit $STATUS
