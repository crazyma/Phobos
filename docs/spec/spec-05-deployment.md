# Spec 05 — 部署 runbook（Linode）

<!--badges: 平台=Linode（Akamai Cloud）; 區域=jp-tyo-3; OS=Ubuntu 26.04; 上游=adr 部署、plan/linode-cli-->

> 照著做就能把 Phobos 部署到 Linode、並維運它的步驟。決策理由見 `adr/decisions.md` §2 與 `plan/deploy-platforms-comparison-2026-12-09.md`；linode-cli 的用法見 `plan/linode-cli-2026-12-09.md`。實作票在 `.scratch/linode-deploy/issues/`，每張票完成時把自己的段落補進本文。
>
> ⚠️ **repo 是公開的**：IP、root 密碼、sudo 密碼、token **一律不寫進本文或 repo**，以 `<IP>` 等佔位符代替。

---

## 0. 資源清單

| 資源 | 識別 | 備註 |
|---|---|---|
| SSH key | `batu-mac`（id 693416） | 本機 `~/.ssh/id_ed25519.pub` |
| Cloud Firewall | `phobos-fw`（id 234227907） | 入站預設 DROP，只允許 TCP 22／80／443（IPv4＋IPv6）；出站 ACCEPT |
| VM | `phobos-web`（id 113039340） | `jp-tyo-3`／`g6-standard-1`／`linode/ubuntu26.04`／swap 2 GB／Backups 啟用／tag `phobos` |
| 部署帳號 | `phobos` | 只能用金鑰 SSH；sudo 要輸入密碼 |
| 程式碼 | `/home/phobos/phobos` | 以 HTTPS clone 公開 repo；正式 `.env` 在此目錄（權限 600，不進版控） |
| 資料庫 | 角色 `phobos_app`、資料庫 `phobos` | Postgres 16，只聽 `127.0.0.1`／`::1`；密碼由 `host-setup.sh` 隨機產生，只存在 VM 的 `.env` |
| 網站服務 | `phobos-web.service` | `next start` 聽 `127.0.0.1:3000`，以 `phobos` 執行；掛掉自動重啟、開機自動啟動 |
| 反向代理 | Caddy（`/etc/caddy/Caddyfile`） | `https://<IP>` → `127.0.0.1:3000`；Let's Encrypt IP 憑證（shortlived，效期約 6 天，自動續期）；HTTP 308 轉 HTTPS |

秘密的存放位置：root 密碼、`phobos` 的 sudo 密碼都存在 batu 的密碼管理器；linode-cli token 存在 `~/.config/linode-cli`。

查 IP：`linode-cli linodes view 113039340 --format ipv4 --text --no-headers`

---

## 1. 建立 VM 與加固（票 01）

基礎設施檔案：

- `deploy/cloud-init.yaml`：開機時的安全基線（部署帳號、SSH 加固、時區 `Asia/Taipei`、自動安全更新與 04:00 自動重開）。
- `deploy/provision.sh`：套件安裝（Postgres 16／Node 24＋corepack／Caddy／uv），可重複執行。

### 1.1 一次性：SSH key 與防火牆

```bash
linode-cli sshkeys create --label batu-mac --ssh_key "$(cat ~/.ssh/id_ed25519.pub)"

linode-cli firewalls create --label phobos-fw \
  --rules.inbound_policy DROP --rules.outbound_policy ACCEPT \
  --rules.inbound '[{"label":"ssh","action":"ACCEPT","protocol":"TCP","ports":"22","addresses":{"ipv4":["0.0.0.0/0"],"ipv6":["::/0"]}},{"label":"web","action":"ACCEPT","protocol":"TCP","ports":"80,443","addresses":{"ipv4":["0.0.0.0/0"],"ipv6":["::/0"]}}]'
```

### 1.2 建立 VM

```bash
# 公鑰的註解含個人資訊，所以在本機代入，不寫進 repo
sed "s|__SSH_PUBKEY__|$(cat ~/.ssh/id_ed25519.pub)|" deploy/cloud-init.yaml > /tmp/user-data.yaml

# root 密碼：隨機產生到權限 600 的檔案，建立後存進密碼管理器、刪除檔案
umask 077; openssl rand -base64 33 | tr -d '\n' > /tmp/root_pass.txt

linode-cli linodes create --no-defaults \
  --label phobos-web --region jp-tyo-3 --type g6-standard-1 \
  --image linode/ubuntu26.04 \
  --root_pass "$(cat /tmp/root_pass.txt)" \
  --swap_size 2048 \
  --firewall_id <FIREWALL_ID> \
  --backups_enabled true \
  --metadata.user_data "$(base64 -i /tmp/user-data.yaml | tr -d '\n')" \
  --tags phobos
```

### 1.3 安裝套件與鎖定 sudo

```bash
scp deploy/provision.sh phobos@<IP>:
ssh phobos@<IP> 'bash provision.sh'

# batu 在自己的終端機執行（互動輸入密碼，密碼不經過任何人）
ssh -t phobos@<IP> 'sudo passwd phobos'

ssh phobos@<IP> 'bash provision.sh lock-sudo'
```

### 1.4 驗證

2026-12-09 票 01 完成時實測（IP 以 `<IP>` 代替）：

| 項目 | 方法 | 結果 |
|---|---|---|
| 金鑰登入 | `ssh phobos@<IP>` | 成功 |
| root 登入 | `ssh root@<IP>` | 被拒（publickey） |
| 密碼登入 | 強制只用密碼認證 | 被拒（publickey） |
| sshd 生效設定 | `sshd -T` | `permitrootlogin no`、`passwordauthentication no`、`kbdinteractiveauthentication no`、`allowusers phobos` |
| 暴力破解防護 | OpenSSH 10.2 內建 `PerSourcePenalties` | 生效 |
| sudo | `sudo -n true` | 失敗（要求密碼）；`lock-sudo` 回報已移除免密碼 sudo |
| 防火牆 | `linode-cli firewalls view` | inbound DROP；22、80/443 ACCEPT（IPv4/IPv6）；掛在 phobos-web |
| 外部掃描 port | 從外部連線 | 22、80 有回應；21、25、3000、5432、8080 關閉；443 關閉（02 才會啟動服務，預期如此） |
| 自動更新 | `unattended-upgrades` | 已啟用；自動重開 04:00 |
| 時區 | `timedatectl` | Asia/Taipei |
| swap | `free -h` | 2 GB |
| OS | `/etc/os-release` | Ubuntu 26.04.1 LTS，kernel 7.0.0-43 |
| 執行環境 | 各工具版本 | Node v24.23.0、corepack 0.36.0、pnpm 11.15.1、uv 0.13.13、PostgreSQL 16.16（cluster 16/main，只聽 127.0.0.1 與 ::1）、Caddy 2.11.9（active，:80） |
| 備份 | `linode-cli linodes view` | Backups 已啟用 |

> `/etc/sudoers.d/` 對 phobos 不可讀，無法直接確認免密碼檔已刪；由 `lock-sudo` 在刪除後才輸出成功訊息來判定。直接確認需要 sudo 密碼（`sudo ls /etc/sudoers.d/`）。

### 1.5 被鎖在外面時

用 Linode 的 **Lish 網頁主控台**（Cloud Manager → phobos-web → Launch LISH Console），以 root 和密碼管理器裡的 root 密碼登入。Lish 不經過 SSH，所以 sshd 設定錯誤時也能進去。


---

## 2. 網站上線（票 02）

基礎設施檔案：

- `deploy/host-setup.sh`：需要 root 的一次性設定——建 DB 角色與資料庫、寫 `.env`、安裝 Caddy 設定與 `phobos-web.service`。角色已存在時會中止，不覆蓋密碼。
- `deploy/Caddyfile`：Caddy 設定範本（站名用佔位符，由 `host-setup.sh` 代入 IP）。
- `deploy/phobos-web.service`：網站的 systemd unit。

### 2.1 程式碼與相依套件（phobos，不需 sudo）

```bash
ssh phobos@<IP> 'git clone https://github.com/crazyma/Phobos.git ~/phobos'
ssh phobos@<IP> 'bash -lc "cd ~/phobos && pnpm install --frozen-lockfile && cd etl && uv sync"'
```

非登入的 ssh 指令讀不到 `~/.local/bin`，所以用 `bash -lc` 或寫 `~/.local/bin/uv` 全路徑。

### 2.2 root 設定（batu 在外部終端機執行，輸入 sudo 密碼）

```bash
ssh -t phobos@<IP> 'sudo bash /home/phobos/phobos/deploy/host-setup.sh <IP>'
```

執行完 Caddy 就會申請 IP 憑證；網站服務已設為開機啟動，但先不啟動。

### 2.3 灌資料（phobos）

順序有相依：球隊列由 ETL 建立，seed 只補中文隊名，所以 seed 要跑兩次。

```bash
cd ~/phobos && pnpm db:migrate && pnpm db:seed      # 第一次 seed：中文隊名 0/30，屬預期
cd etl && uv run python -m etl.sync evening
cd .. && pnpm db:seed                               # 中文隊名 30/30
cd etl && uv run python -m etl.sync morning
uv run etl add-event --player-id 656413 --type assign --date 2026-08-08 --announced 2026-08-08 \
  --to-team-id 529 --description "人工補錄：對齊上游名單（Tacoma Rainiers）。…"   # 對應本機 manual event #6153
uv run python -m etl.sync manual
```

新資料庫的事件 id 會和本機不同（本機 #6153 在 VM 上是 #523），內容相同即可。

### 2.4 build 與啟動

```bash
ssh phobos@<IP> 'bash -lc "cd ~/phobos && pnpm build"'          # .env 的 NEXT_PUBLIC_SITE_URL 會在這時寫死
ssh -t phobos@<IP> 'sudo systemctl start phobos-web'           # batu 執行
```

### 2.5 驗證

2026-12-09 票 02 完成時實測：

| 項目 | 結果 |
|---|---|
| IP 憑證 | 簽發者 Let's Encrypt（YE1），SAN 為 IP，效期 12-09～12-16；curl 驗證通過 |
| HTTP → HTTPS | `http://<IP>/` 回 308 轉 `https://<IP>/` |
| 頁面 | `/`、`/players`、`/players/701678`、`/glossary`、`/glossary/babip`、`/sitemap.xml`、`/robots.txt` 皆 200；名冊頁有中文隊名與 3A 分區 |
| 網址 | sitemap 32 筆 `<loc>`、robots 的 Sitemap、首頁與球員頁的 `og:url`／`og:image` 都是 `https://<IP>`；全站 0 處 `phobos.tw` |
| 資料與本機一致 | 球員 5、中文隊名 30、statsapi 事件 261、manual 1；5 名球員投影逐欄相同、事件逐筆相同 |
| 對帳 | 2 筆 mismatch（656413、691907），與本機 2026-12-08 批次相同，已判定為上游快照落差（DEVLOG 2026-12-08） |
| 自動重啟 | `kill -9` 網站程序後 systemd 數秒內重啟（`NRestarts=1`），網站回 200 |
| 重開機 | `linode-cli linodes reboot` 後開機約 16 秒，postgresql／caddy／phobos-web 皆 active，`/players` 回 200 |
| 監聽 port | 對外只有 22、80、443；3000、5432、2019（Caddy admin）只聽本機 |

---

_文件位置慣例見 `CLAUDE.md`；本文屬 `spec/`（照著能建）。_
