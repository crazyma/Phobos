#!/usr/bin/env bash
# 票 04：安裝每日 DB 備份的 systemd service 與 timer（01:30，台灣時間），
# 並建立還原演練用的空資料庫 phobos_restore_drill（擁有者 phobos_app，演練完由 phobos_app 自行刪除）。
# 可重複執行；之後每次要做還原演練，再跑一次本腳本就會重建演練庫。
#
# 用法（batu 在外部終端機執行，會要求輸入 sudo 密碼）：
#   ssh -t phobos@<IP> 'cd ~/phobos && git pull -q && sudo bash deploy/install-backup-timer.sh'
set -euo pipefail

APP_DIR=/home/phobos/phobos

if [[ $EUID -ne 0 ]]; then
  echo "請以 sudo 執行。" >&2
  exit 1
fi

install -m 644 "$APP_DIR/deploy/phobos-db-backup.service" /etc/systemd/system/phobos-db-backup.service
install -m 644 "$APP_DIR/deploy/phobos-db-backup.timer" /etc/systemd/system/phobos-db-backup.timer
systemd-analyze verify /etc/systemd/system/phobos-db-backup.service /etc/systemd/system/phobos-db-backup.timer
systemctl daemon-reload
systemctl enable --now phobos-db-backup.timer

if ! runuser -u postgres -- psql -tAc "select 1 from pg_database where datname='phobos_restore_drill'" | grep -q 1; then
  runuser -u postgres -- createdb --owner=phobos_app phobos_restore_drill
fi

systemctl list-timers phobos-db-backup.timer --no-pager
echo "install-backup-timer 完成（演練庫 phobos_restore_drill 已就緒）。"
