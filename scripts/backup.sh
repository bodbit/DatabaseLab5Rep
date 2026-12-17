#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

set -a
source .env
set +a

BACKUP_DIR="${BACKUP_DIR:-./backups}"
KEEP_DAYS="${KEEP_DAYS:-7}"
DB="${MYSQL_DATABASE:-streamingdb}"
STAMP="$(date +%F_%H%M%S)"
FILE="$BACKUP_DIR/${DB}_${STAMP}.sql.gz"
mkdir -p "$BACKUP_DIR"

read -ra DUMP_CMD <<< "${DUMP_CMD:-docker compose exec -T -e MYSQL_PWD=${BACKUP_PASSWORD} primary mysqldump -u${BACKUP_USER}}"

"${DUMP_CMD[@]}" --single-transaction --routines --triggers --events \
                 --source-data=2 --set-gtid-purged=OFF "$DB" | gzip > "$FILE"

gzip -t "$FILE"
echo "OK  $FILE  $(du -h "$FILE" | cut -f1)"

find "$BACKUP_DIR" -name "${DB}_*.sql.gz" -mtime +"$KEEP_DAYS" -print -delete