#!/usr/bin/env bash
# 票 01：新機器（abbc-web）上的一次性設定——建立 Phobos 專屬的 Postgres 角色與資料庫，
# 並在 /srv/phobos/shared/ 產生網站與 ETL 共用的 .env。可重複執行：
#   - 角色與 .env 都已存在 → 什麼都不改（不換密碼、不動資料）
#   - 只有其中一個存在 → 中止（狀態不一致，需要人工判斷，不會硬蓋）
#
# 用法（batu 在外部終端機執行，會要求輸入 sudo 密碼）：
#   ssh -t abbc-deploy@<IP> 'sudo bash /srv/phobos/repo/deploy/setup-db-and-env.sh [網站 origin]'
# 網站 origin 預設 https://next.abbc-space.tw（測試期間）；W06 切正式網域時改 .env 並重新 build。
#
# 資料庫密碼由本腳本隨機產生，只寫進 shared/.env（權限 600），不輸出、不經過任何人。
set -euo pipefail

SITE_ORIGIN="${1:-https://next.abbc-space.tw}"
APP_USER=abbc-deploy
SHARED_DIR=/srv/phobos/shared
ENV_FILE="$SHARED_DIR/.env"
DB_ROLE=phobos_app
DB_NAME=phobos

if [[ $EUID -ne 0 ]]; then
  echo "請以 sudo 執行。" >&2
  exit 1
fi
if [[ ! "$SITE_ORIGIN" =~ ^https://[a-z0-9]([a-z0-9.-]*[a-z0-9])?$ ]]; then
  echo "用法：setup-db-and-env.sh [網站 origin，例如 https://next.abbc-space.tw]" >&2
  exit 1
fi
if [[ ! -d "$SHARED_DIR" ]]; then
  echo "找不到 ${SHARED_DIR}，請先確認 WebDevOps 已建立 /srv/phobos 目錄。" >&2
  exit 1
fi

role_exists() {
  runuser -u postgres -- psql -tAc "select 1 from pg_roles where rolname='${DB_ROLE}'" | grep -q 1
}

role_present=0; env_present=0
role_exists && role_present=1
[[ -e "$ENV_FILE" ]] && env_present=1

if (( role_present == 1 && env_present == 1 )); then
  echo "角色 ${DB_ROLE} 與 $ENV_FILE 都已存在，沒有任何變更（既有密碼與資料保留）。"
  exit 0
fi
if (( role_present == 1 || env_present == 1 )); then
  echo "狀態不一致：角色存在=${role_present}、.env 存在=${env_present}。" >&2
  echo "為避免覆蓋既有密碼，中止。請先人工確認後再處理。" >&2
  exit 1
fi

# 1) Postgres 角色與資料庫（密碼經 stdin 傳入，不出現在 process 參數裡）
DB_PW="$(openssl rand -hex 24)"
runuser -u postgres -- psql -v ON_ERROR_STOP=1 <<SQL
CREATE ROLE ${DB_ROLE} LOGIN PASSWORD '${DB_PW}';
CREATE DATABASE ${DB_NAME} OWNER ${DB_ROLE} ENCODING 'UTF8' TEMPLATE template0;
SQL

# 2) .env（權限 600，擁有者為部署帳號）
umask 077
cat > "$ENV_FILE" <<ENV
DATABASE_URL=postgres://${DB_ROLE}:${DB_PW}@127.0.0.1:5432/${DB_NAME}
NEXT_PUBLIC_SITE_URL=${SITE_ORIGIN}
ENV
chown "$APP_USER:$APP_USER" "$ENV_FILE"
chmod 600 "$ENV_FILE"

# 3) 驗證新角色能連上資料庫（密碼經環境變數傳入）
PGPASSWORD="$DB_PW" psql -h 127.0.0.1 -U "$DB_ROLE" -d "$DB_NAME" -tAc 'select 1' >/dev/null
unset DB_PW

echo "setup-db-and-env 完成：角色 ${DB_ROLE}、資料庫 ${DB_NAME}、${ENV_FILE}（600）已建立，連線驗證通過。"
