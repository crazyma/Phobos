#!/usr/bin/env bash
# 票 05：讓一鍵部署可用。可重複執行。
#   1. 開放 phobos 免密碼執行「重啟網站服務」這一個動作（只有這個指令，其他 sudo 仍要密碼）。
#   2. 網站與 ETL 的執行目錄改成 ~/current（symlink）；第一次先指向現有的 ~/phobos，
#      之後由 deploy.sh 切換到新的 release。
#
# 用法（batu 在外部終端機執行，會要求輸入 sudo 密碼）：
#   ssh -t phobos@<IP> 'cd ~/phobos && git pull -q && sudo bash deploy/install-redeploy.sh'
set -euo pipefail

APP_DIR=/home/phobos/phobos
CURRENT=/home/phobos/current
SUDOERS=/etc/sudoers.d/phobos-web-restart

if [[ $EUID -ne 0 ]]; then
  echo "請以 sudo 執行。" >&2
  exit 1
fi
if [[ "$(command -v systemctl)" != "/usr/bin/systemctl" ]]; then
  echo "systemctl 不在 /usr/bin，sudoers 規則需要調整。" >&2
  exit 1
fi

# 1) 免密碼只開放這一條完整指令（參數必須完全相同）
tmp=$(mktemp)
echo "phobos ALL=(root) NOPASSWD: /usr/bin/systemctl restart phobos-web.service" > "$tmp"
visudo -cf "$tmp"
install -m 440 -o root -g root "$tmp" "$SUDOERS"
rm -f "$tmp"

# 2) 執行目錄改為 ~/current
if [[ ! -e "$CURRENT" ]]; then
  ln -s "$APP_DIR" "$CURRENT"
  chown -h phobos:phobos "$CURRENT"
fi
install -m 644 "$APP_DIR/deploy/phobos-web.service" /etc/systemd/system/phobos-web.service
install -m 644 "$APP_DIR/deploy/phobos-etl@.service" /etc/systemd/system/phobos-etl@.service
systemd-analyze verify /etc/systemd/system/phobos-web.service /etc/systemd/system/phobos-etl@morning.service
systemctl daemon-reload
systemctl restart phobos-web.service

echo "== phobos 的 sudo 權限："
sudo -l -U phobos | sed -n '/may run/,$p'
echo "install-redeploy 完成：網站由 $(readlink -f "$CURRENT") 服務。"
