#!/usr/bin/env bash
# 票 02：VM 上需要 root 的一次性設定——建立 Postgres 角色與資料庫、寫入 .env、
# 安裝 Caddy 與 systemd 設定。只能跑一次（角色已存在會中止，不會覆蓋密碼）。
#
# 用法（batu 在外部終端機執行，會要求輸入 sudo 密碼）：
#   ssh -t phobos@<IP> 'sudo bash /home/phobos/phobos/deploy/host-setup.sh <網域>'
# 例：host-setup.sh abbc-space.tw（DNS 要先指到這台 VM，Caddy 才申請得到憑證）
#
# 資料庫密碼由本腳本隨機產生，只寫進 VM 上的 .env（權限 600），不輸出、不經過任何人。
set -euo pipefail

SITE_DOMAIN="${1:-}"
APP_USER=phobos
APP_DIR=/home/phobos/phobos
ENV_FILE="$APP_DIR/.env"

if [[ $EUID -ne 0 ]]; then
  echo "請以 sudo 執行。" >&2
  exit 1
fi
if [[ ! "$SITE_DOMAIN" =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$ ]]; then
  echo "用法：host-setup.sh <網域，例如 abbc-space.tw>" >&2
  exit 1
fi
if [[ ! -d "$APP_DIR" ]]; then
  echo "找不到 $APP_DIR，請先以 phobos 身分 clone repo。" >&2
  exit 1
fi

# 1) Postgres 角色與資料庫（密碼經 stdin 傳入，不出現在 process 參數裡）
if runuser -u postgres -- psql -tAc "select 1 from pg_roles where rolname='phobos_app'" | grep -q 1; then
  echo "角色 phobos_app 已存在，中止（不覆蓋既有密碼）。" >&2
  exit 1
fi
DB_PW="$(openssl rand -hex 24)"
runuser -u postgres -- psql -v ON_ERROR_STOP=1 <<SQL
CREATE ROLE phobos_app LOGIN PASSWORD '${DB_PW}';
CREATE DATABASE phobos OWNER phobos_app ENCODING 'UTF8' TEMPLATE template0;
SQL

# 2) 網站與 ETL 共用的 .env（repo 外的秘密不進版控；本檔被 .gitignore）
umask 077
cat > "$ENV_FILE" <<ENV
DATABASE_URL=postgres://phobos_app:${DB_PW}@127.0.0.1:5432/phobos
NEXT_PUBLIC_SITE_URL=https://${SITE_DOMAIN}
ENV
chown "$APP_USER:$APP_USER" "$ENV_FILE"
chmod 600 "$ENV_FILE"
unset DB_PW

# 3) Caddy：/phobos* 反向代理到 127.0.0.1:3000，其餘路由見 deploy/Caddyfile
sed "s|__SITE_DOMAIN__|${SITE_DOMAIN}|g" "$APP_DIR/deploy/Caddyfile" > /etc/caddy/Caddyfile
caddy validate --config /etc/caddy/Caddyfile
systemctl enable --now caddy
systemctl reload caddy

# 4) 網站服務：安裝並設為開機啟動；先不 start，要等 build 完成
install -m 644 "$APP_DIR/deploy/phobos-web.service" /etc/systemd/system/phobos-web.service
systemctl daemon-reload
systemctl enable phobos-web

echo "host-setup 完成：DB 角色、.env、Caddy、phobos-web（已啟用、尚未啟動）。"
