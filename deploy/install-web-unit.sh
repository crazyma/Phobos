#!/usr/bin/env bash
# 票 02／03：安裝網站的 systemd 服務定義。可重複執行。
# 只安裝、設為開機啟動；不 start。網站由 deploy.sh 第一次切換 current 之後才會真正跑起來。
#
# 用法（batu 在外部終端機執行，會要求輸入 sudo 密碼）：
#   ssh -t abbc-deploy@<IP> 'cd /srv/phobos/repo && git pull -q && sudo bash deploy/install-web-unit.sh'
set -euo pipefail

REPO_DIR=/srv/phobos/repo
UNIT_SRC="$REPO_DIR/deploy/phobos-web.service"
UNIT_DST=/etc/systemd/system/phobos-web.service

if [[ $EUID -ne 0 ]]; then
  echo "請以 sudo 執行。" >&2
  exit 1
fi
if [[ ! -f "$UNIT_SRC" ]]; then
  echo "找不到 ${UNIT_SRC}，請先 clone repo 到 ${REPO_DIR}。" >&2
  exit 1
fi

install -m 644 "$UNIT_SRC" "$UNIT_DST"
systemd-analyze verify "$UNIT_DST"   # 有錯誤就中止（set -e），不會裝一份壞掉的設定
systemctl daemon-reload
systemctl enable phobos-web.service

echo "install-web-unit 完成：phobos-web 已啟用（尚未啟動，等部署腳本切換 current 後啟動）。"
