#!/usr/bin/env bash
# Phobos — VM 套件安裝（.scratch/linode-deploy 票 01）
#
# 以部署帳號 phobos 在 VM 上執行，可以重複執行（冪等）：
#   bash provision.sh            # 安裝 Postgres 16、Node 24（含 corepack/pnpm）、Caddy、uv
#   bash provision.sh lock-sudo  # batu 設好 sudo 密碼之後：移除暫時的免密碼 sudo
#
# repo 是公開的：本檔不含任何秘密。
set -euo pipefail

lock_sudo() {
  # cloud-init 把暫時的免密碼 sudo 寫在 /etc/sudoers.d/90-cloud-init-users
  if sudo passwd -S phobos | awk '{exit !($2 == "P")}'; then
    sudo rm -f /etc/sudoers.d/90-cloud-init-users
    echo "已移除免密碼 sudo；之後 sudo 需要輸入密碼。"
  else
    echo "phobos 還沒有設定密碼，先執行 'sudo passwd phobos'，否則移除後會無法使用 sudo。" >&2
    exit 1
  fi
}

if [[ "${1:-}" == "lock-sudo" ]]; then
  lock_sudo
  exit 0
fi

CODENAME="$(. /etc/os-release && echo "$VERSION_CODENAME")"
sudo install -d -m 0755 /etc/apt/keyrings

# PostgreSQL 16（PGDG）：Ubuntu 內附的版本不一定是 16，正式環境要與本機開發一致
curl -fsSL https://www.postgresql.org/media/keys/ACCC4CF8.asc \
  | sudo gpg --dearmor --yes -o /etc/apt/keyrings/pgdg.gpg
echo "deb [signed-by=/etc/apt/keyrings/pgdg.gpg] https://apt.postgresql.org/pub/repos/apt ${CODENAME}-pgdg main" \
  | sudo tee /etc/apt/sources.list.d/pgdg.list >/dev/null

# Node.js 24（NodeSource），並優先於 Ubuntu 內附的 nodejs
curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key \
  | sudo gpg --dearmor --yes -o /etc/apt/keyrings/nodesource.gpg
echo "deb [signed-by=/etc/apt/keyrings/nodesource.gpg] https://deb.nodesource.com/node_24.x nodistro main" \
  | sudo tee /etc/apt/sources.list.d/nodesource.list >/dev/null
printf 'Package: nodejs\nPin: origin deb.nodesource.com\nPin-Priority: 600\n' \
  | sudo tee /etc/apt/preferences.d/nodejs >/dev/null

# Caddy（官方套件庫）：需要支援 Let's Encrypt IP 憑證的新版
curl -fsSL https://dl.cloudsmith.io/public/caddy/stable/gpg.key \
  | sudo gpg --dearmor --yes -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
curl -fsSL https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt \
  | sudo tee /etc/apt/sources.list.d/caddy-stable.list >/dev/null

sudo apt-get update
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y postgresql-16 nodejs caddy

# pnpm 經 corepack 提供，版本依 repo 的 packageManager 欄位
sudo corepack enable

# uv（裝在部署帳號底下）
if ! command -v uv >/dev/null 2>&1 && [[ ! -x "$HOME/.local/bin/uv" ]]; then
  curl -LsSf https://astral.sh/uv/install.sh | sh
fi

echo "provision 完成。"
