#!/usr/bin/env bash
# 票 03／05：安裝 ETL 的 systemd service 與兩支 timer（morning 09:00、evening 17:30，台灣時間）。
# 可重複執行。帳號與 journal 權限由 WebDevOps 處理，本腳本不再改使用者群組。
#
# 用法（batu 在外部終端機執行，會要求輸入 sudo 密碼）：
#   ssh -t abbc-deploy@<IP> 'cd /srv/phobos/repo && git pull -q && sudo bash deploy/install-etl-timers.sh'
set -euo pipefail

REPO_DIR=/srv/phobos/repo
DEPLOY_DIR="$REPO_DIR/deploy"

if [[ $EUID -ne 0 ]]; then
  echo "請以 sudo 執行。" >&2
  exit 1
fi
if [[ ! -d "$DEPLOY_DIR" ]]; then
  echo "找不到 ${DEPLOY_DIR}，請先 clone repo 到 ${REPO_DIR}。" >&2
  exit 1
fi

install -m 644 "$DEPLOY_DIR/phobos-etl@.service" /etc/systemd/system/phobos-etl@.service
install -m 644 "$DEPLOY_DIR/phobos-etl-morning.timer" /etc/systemd/system/phobos-etl-morning.timer
install -m 644 "$DEPLOY_DIR/phobos-etl-evening.timer" /etc/systemd/system/phobos-etl-evening.timer
systemd-analyze verify /etc/systemd/system/phobos-etl@morning.service \
  /etc/systemd/system/phobos-etl-morning.timer /etc/systemd/system/phobos-etl-evening.timer
systemctl daemon-reload
systemctl enable --now phobos-etl-morning.timer phobos-etl-evening.timer

systemctl list-timers 'phobos-etl-*' --no-pager
echo "install-etl-timers 完成。"
