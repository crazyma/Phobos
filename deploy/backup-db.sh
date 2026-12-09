#!/usr/bin/env bash
# 每日 DB 備份：pg_dump（custom format）到 ~/backups，保留最新 14 份。
# 以 phobos 執行（由 phobos-db-backup.timer 觸發，也可手動執行，不需 sudo）：
#   bash ~/phobos/deploy/backup-db.sh
# 保留規則以「份數」計：就算連續好幾天備份失敗，也不會把舊備份刪光。
set -euo pipefail

APP_DIR=/home/phobos/phobos
BACKUP_DIR=/home/phobos/backups
KEEP=14

set -a
# shellcheck disable=SC1091
. "$APP_DIR/.env"
set +a

umask 077
mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"
out="$BACKUP_DIR/phobos-$(date +%Y%m%d-%H%M%S).dump"

# 先寫成 .partial，完整寫完、確認能讀之後才改名，避免留下半份備份被當成有效備份。
pg_dump --format=custom --no-owner --file="$out.partial" "$DATABASE_URL"
pg_restore --list "$out.partial" > /dev/null
mv "$out.partial" "$out"
echo "backup: wrote $out ($(du -h "$out" | cut -f1))"

ls -1t "$BACKUP_DIR"/phobos-*.dump | tail -n +$((KEEP + 1)) | xargs -r rm -f --
find "$BACKUP_DIR" -maxdepth 1 -name '*.partial' -mmin +60 -delete
echo "backup: keeping $(ls -1 "$BACKUP_DIR"/phobos-*.dump | wc -l) dump(s)"
