#!/usr/bin/env bash
# 票 03：安裝 ETL 的 systemd service 與兩支 timer（morning 09:00、evening 17:30，台灣時間）。
# 可重複執行。並把 phobos 加進 systemd-journal 群組，讓部署帳號不用 sudo 就能讀批次紀錄。
#
# 用法（batu 在外部終端機執行，會要求輸入 sudo 密碼）：
#   ssh -t phobos@<IP> 'cd ~/phobos && git pull -q && sudo bash deploy/install-etl-timers.sh'
set -euo pipefail

APP_DIR=/home/phobos/phobos

if [[ $EUID -ne 0 ]]; then
  echo "請以 sudo 執行。" >&2
  exit 1
fi

install -m 644 "$APP_DIR/deploy/phobos-etl@.service" /etc/systemd/system/phobos-etl@.service
install -m 644 "$APP_DIR/deploy/phobos-etl-morning.timer" /etc/systemd/system/phobos-etl-morning.timer
install -m 644 "$APP_DIR/deploy/phobos-etl-evening.timer" /etc/systemd/system/phobos-etl-evening.timer
systemd-analyze verify /etc/systemd/system/phobos-etl@morning.service \
  /etc/systemd/system/phobos-etl-morning.timer /etc/systemd/system/phobos-etl-evening.timer
systemctl daemon-reload
systemctl enable --now phobos-etl-morning.timer phobos-etl-evening.timer

usermod -aG systemd-journal phobos

systemctl list-timers 'phobos-etl-*' --no-pager
echo "install-etl-timers 完成。"
