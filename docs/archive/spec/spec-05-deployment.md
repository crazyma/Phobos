# Spec 05 — 部署 runbook（Linode）

> ⚠️ **已封存（2026-12-14）**：本文描述的是舊機器（Linode 單機、phobos 帳號、伺服器層自管）。已被多專案架構下的 `docs/spec/spec-05-deployment.md` 取代，僅供查閱、不再維護。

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
| 程式碼（git） | `/home/phobos/phobos` | 以 HTTPS clone 公開 repo；正式 `.env` 在此目錄（權限 600，不進版控）；部署／備份腳本從這裡執行 |
| 線上版本 | `~/current` → `~/releases/<時間>-<sha>/` | 網站與 ETL 的執行目錄；每次部署一份 release，保留最新 3 份。線上 commit 見 `<meta name="phobos-build">` |
| 免密碼 sudo | `/etc/sudoers.d/phobos-web-restart` | **只有** `/usr/bin/systemctl restart phobos-web.service` 一條（參數須完全相同）；其他 sudo 都要密碼 |
| 資料庫 | 角色 `phobos_app`、資料庫 `phobos` | Postgres 16，只聽 `127.0.0.1`／`::1`；密碼由 `host-setup.sh` 隨機產生，只存在 VM 的 `.env` |
| 網站服務 | `phobos-web.service` | `next start` 聽 `127.0.0.1:3000`，以 `phobos` 執行；掛掉自動重啟、開機自動啟動 |
| 反向代理 | Caddy（`/etc/caddy/Caddyfile`） | `https://abbc-space.tw/phobos*` → `127.0.0.1:3000`；`/` 暫時 302 到 `/phobos`、`/robots.txt` 暫轉本站、`www` 永久導向主站；Let's Encrypt 網域憑證自動簽發／續期；HTTP 308 轉 HTTPS。路由細節見 §6 |
| ETL 排程 | `phobos-etl-morning.timer`（09:00）、`phobos-etl-evening.timer`（17:30） | 觸發 `phobos-etl@.service`，見 §3 |
| DB 備份 | `phobos-db-backup.timer`（01:30）→ `~/backups/phobos-*.dump` | `pg_dump` custom format，保留最新 14 份，目錄權限 700，見 §4 |
| Linode Backups | 每日時段 `W18`（UTC 18–20 時＝台灣 02:00–04:00）、週備份星期日 | 整機快照，包含當天 01:30 的 dump；US$2.5／月 |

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
ssh -t phobos@<IP> 'sudo bash /home/phobos/phobos/deploy/host-setup.sh abbc-space.tw'
```

參數是網域（DNS 要先指到這台 VM，Caddy 才申請得到憑證；§6）。2026-12-09 第一次上線時還沒有網域，當時用的是 IP 版（IP 憑證）；2026-12-11 換成網域。網站服務已設為開機啟動，但先不啟動。

### 2.3 灌資料（phobos）

順序有相依：球隊列由 ETL 建立，seed 只補中文隊名，所以 seed 要跑兩次。

```bash
cd ~/phobos && pnpm db:migrate && pnpm db:seed      # 第一次 seed：中文隊名 0/30，屬預期
cd etl && uv run python -m etl.sync evening
cd .. && pnpm db:seed                               # 中文隊名 30/30
cd etl && uv run python -m etl.sync morning
uv run etl backfill                                   # 一次性：2020 至今的逐場歷史（約 4 分鐘），生涯／單季最佳的基準
uv run etl add-event --player-id 656413 --type assign --date 2026-08-08 --announced 2026-08-08 \
  --to-team-id 529 --description "人工補錄：對齊上游名單（Tacoma Rainiers）。…"   # 對應本機 manual event #6153
uv run python -m etl.sync manual
```

新資料庫的事件 id 會和本機不同（本機 #6153 在 VM 上是 #523），內容相同即可。

> ⚠️ **不要漏掉 `backfill`**：兩個批次只抓近期的逐場資料。票 02 第一次上線時漏跑，逐場只有 334／71 筆（本機 1623／294），補跑後才一致。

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
| 資料與本機一致 | 球員 5、中文隊名 30、statsapi 事件 261、manual 1；補跑 backfill 後，10 張資料表逐欄比對（排除 id 與時間戳）沒有缺列。唯一差異：2021–2022 年新人聯盟 45 筆逐場，本機的 `is_home`／`opponent_team_id` 為 null、VM 有值（VM 較完整） |
| 對帳 | 2 筆 mismatch（656413、691907），與本機 2026-12-08 批次相同，已判定為上游快照落差（DEVLOG 2026-12-08） |
| 自動重啟 | `kill -9` 網站程序後 systemd 數秒內重啟（`NRestarts=1`），網站回 200 |
| 重開機 | `linode-cli linodes reboot` 後開機約 16 秒，postgresql／caddy／phobos-web 皆 active，`/players` 回 200 |
| 監聽 port | 對外只有 22、80、443；3000、5432、2019（Caddy admin）只聽本機 |


---

## 3. ETL 排程（票 03）

基礎設施檔案：

- `deploy/phobos-etl@.service`：批次服務（`%i` = `morning`／`evening`／`manual`），以 `phobos` 執行；票 05 起執行目錄為 `~/current/etl`（與網站同一個 release）。
- `deploy/phobos-etl-morning.timer`（每天 09:00）、`deploy/phobos-etl-evening.timer`（每天 17:30），時區明寫 `Asia/Taipei`。
- `deploy/install-etl-timers.sh`：安裝上述三個 unit，並把 `phobos` 加進 `systemd-journal` 群組（只能讀紀錄）。可重複執行。

### 3.1 安裝（batu 執行，輸入 sudo 密碼）

```bash
ssh -t phobos@<IP> 'cd ~/phobos && git pull -q && sudo bash deploy/install-etl-timers.sh'
```

### 3.2 行為

- **錯過補跑**：timer 設 `Persistent=true`，VM 關機而錯過的那次，開機後會補跑。
- **不重疊**：同一個 unit 執行中，systemd 不會再啟動一次；另外以 `flock --nonblock ~/.phobos-etl.lock` 保證任何兩個批次（包括不經 systemd 的手動執行）不會同時跑。拿不到鎖就失敗退出，紀錄留在 journal。
- **失敗**：批次失敗會在 `sync_runs` 留下 `failed`，unit 也會是 failed 狀態。

### 3.3 手動觸發與查紀錄

```bash
# 手動跑一次（經 systemd，需要 sudo）
ssh -t phobos@<IP> 'sudo systemctl start phobos-etl@evening'

# 手動跑一次（不需 sudo；同樣受 flock 保護）
ssh phobos@<IP> 'cd ~/current/etl && flock --nonblock ~/.phobos-etl.lock ~/.local/bin/uv run --frozen python -m etl.sync evening'

# 下次觸發時間、上次結果
ssh phobos@<IP> 'systemctl list-timers "phobos-etl-*"'
ssh phobos@<IP> 'journalctl -u "phobos-etl@*" --since today --no-pager'

# 最近幾次批次的帳
ssh phobos@<IP> 'cd ~/phobos && set -a && . ./.env && set +a && psql "$DATABASE_URL" -c "select id, kind, status, started_at from sync_runs order by id desc limit 5"'
```

### 3.4 驗證

2026-12-09 實測：unit 檔通過 `systemd-analyze verify`；下次觸發為 12-10 09:00 與 17:30；兩支 timer 皆 enabled／active、`Persistent=yes`、服務以 `phobos` 執行；鎖被佔用時第二個批次退出碼 1；ExecStart 原樣執行 `manual` 批次為 `success`（`sync_run #4`）；`phobos` 不用 sudo 可讀 journal。**實際排程執行**待 12-10 觀察（見票 03）。


---

## 4. 備份與復原（票 04）

### 4.1 兩層備份

| 層 | 內容 | 頻率／保留 | 存放位置 |
|---|---|---|---|
| `pg_dump` | 只有資料庫 | 每天 01:30；最新 14 份（以份數計，連續失敗也不會刪光） | VM 的 `~/backups/` |
| Linode Backups | 整台機器（含 `~/backups/` 的 dump） | 每天 02:00–04:00；Linode 保留每日＋每週＋雙週 | Linode 端，VM 以外 |

`pg_dump` 排在 Linode 時段之前，所以每份機器快照都含當天的 dump。

安裝（batu 執行；也會建立還原演練用的空庫 `phobos_restore_drill`）：

```bash
ssh -t phobos@<IP> 'cd ~/phobos && git pull -q && sudo bash deploy/install-backup-timer.sh'
```

手動備份一次（不需 sudo）：`ssh phobos@<IP> 'bash ~/phobos/deploy/backup-db.sh'`

把 dump 拷回本機：`scp 'phobos@<IP>:backups/phobos-*.dump' ./`

### 4.2 復原路徑 A：Linode Backups（整台機器壞掉、系統設定被改壞）

還原到同一台 VM，IP 不變，憑證與 DNS 都不用動。**未演練。**

```bash
linode-cli linodes backups-list 113039340                         # 挑一份 status=successful 的備份，記下 id
linode-cli linodes shutdown 113039340
linode-cli linodes backup-restore 113039340 <BACKUP_ID> --linode_id 113039340 --overwrite true   # 會先刪掉 VM 上所有磁碟
linode-cli linodes boot 113039340
```

開機後：服務都設成開機啟動，會自己起來。資料停在那份快照的時間點，之後的批次會把資料補上；想立刻更新就手動跑一次 `evening`（§3.3）。

### 4.3 復原路徑 B：`pg_dump` 還原資料庫（資料被寫壞、誤刪）

```bash
# 1. 停網站與所有排程，避免還原時有寫入（batu）
ssh -t phobos@<IP> 'sudo systemctl stop phobos-web phobos-etl-morning.timer phobos-etl-evening.timer phobos-db-backup.timer'

# 2. 用指定的 dump 覆蓋正式庫（phobos；單一交易，失敗就整個不生效）
ssh phobos@<IP> 'ls -1t ~/backups/'
ssh phobos@<IP> 'cd ~/phobos && set -a && . ./.env && set +a && pg_restore --clean --if-exists --no-owner --exit-on-error --single-transaction --dbname="$DATABASE_URL" ~/backups/<DUMP 檔名>'

# 3. 恢復網站與排程（batu）
ssh -t phobos@<IP> 'sudo systemctl start phobos-web phobos-etl-morning.timer phobos-etl-evening.timer phobos-db-backup.timer'
```

**已演練的是「還原到空庫」**（§4.5）；第 2 步「`--clean` 覆蓋既有庫」尚未演練。沒有把握時，可以先跑一次 `install-backup-timer.sh` 取得空的 `phobos_restore_drill`，照 §4.5 還原、確認內容後再做第 2 步。

### 4.4 復原路徑 C：從零重建（VM 與所有備份都沒了）

DB 裡除了 1 筆 manual event 以外，都能從上游重抓。依序：

1. §1：SSH key／防火牆（還在就略過）→ 建 VM → `provision.sh` → batu 設 sudo 密碼 → `lock-sudo`。**IP 會變**，所有 `<IP>` 換新值。
2. §2：clone → 相依套件 → `host-setup.sh <新 IP>` → 灌資料（migrate → seed → evening → seed → morning → **backfill** → 補錄 manual event → manual）→ build → 啟動。
3. §3：`install-etl-timers.sh`。
4. §4.1：`install-backup-timer.sh`。

### 4.5 還原演練紀錄

2026-12-10：`backup-db.sh` 產生 288K 的 dump → `pg_restore --no-owner --exit-on-error` 還原到空的 `phobos_restore_drill`（0.25 秒）→ 兩庫 13 張表（含 `drizzle.__drizzle_migrations`）的**筆數與內容雜湊**（整表排序後 md5）全部相同，4 個序號的 `last_value` 也相同 → `DROP DATABASE phobos_restore_drill`。

演練指令（phobos）：

```bash
cd ~/phobos && set -a && . ./.env && set +a
DRILL_URL="${DATABASE_URL%/phobos}/phobos_restore_drill"
pg_restore --no-owner --exit-on-error --dbname="$DRILL_URL" "$(ls -1t ~/backups/phobos-*.dump | head -1)"
# 逐表比對：select count(*), md5(string_agg(x::text, '|' order by x::text)) from <表> x;（兩庫各跑一次）
psql "$DATABASE_URL" -c 'DROP DATABASE phobos_restore_drill'
```


---

## 5. 更新部署（票 05）

### 5.1 一個指令（從 Mac 執行）

```bash
ssh phobos@<IP> 'bash ~/phobos/deploy/deploy.sh'              # 部署 origin/main（平常用這個）
ssh phobos@<IP> 'bash ~/phobos/deploy/deploy.sh <ref>'        # 部署指定 branch／commit
ssh phobos@<IP> 'bash ~/phobos/deploy/deploy.sh rollback'     # 切回上一版；再執行一次會切回來
```

流程（`deploy/deploy.sh`）：`git fetch` → 把該 commit 匯出到新的 `~/releases/<時間>-<sha>/`（`.env` 以 symlink 指回 `~/phobos/.env`）→ `pnpm install --frozen-lockfile`、`uv sync --frozen`（依 lockfile，不升級）→ `pnpm db:migrate` → `pnpm build`（帶 `NEXT_PUBLIC_BUILD_SHA`）→ 原子切換 `~/current` → 免密碼重啟 `phobos-web.service` → 等網站回 200 且 `phobos-build` 等於新 sha → `~/phobos` fast-forward 到 origin/main → 清掉舊 release。

- **切換前任何一步失敗**：停止、刪掉這份半成品 release，網站繼續由舊版服務，指令以非 0 結束。
- **重啟後新版沒起來**（60 秒內沒以新 sha 回應）：自動切回舊版並重啟，指令以非 0 結束。
- **migration 在 build 之前跑**：build 失敗時 DB 已是新 schema，所以 migration 要寫成舊版程式也能用（先加、下一版再刪）。`rollback` 不會倒回 migration。
- **ETL**：排程從 `~/current/etl` 執行，下一個批次自動用新版；執行中的批次繼續用它啟動時的 release（目前與上一版都不會被清掉）。
- 每份 release 實際多佔約 60 MB（`node_modules` 以 hardlink 共用 pnpm store）。
- 查線上版本：`curl -s https://abbc-space.tw/phobos | grep -o '<meta name="phobos-build"[^>]*>'`
- **健康檢查打 `127.0.0.1:3000/phobos`**（站台掛在子路徑，`/` 會是 404；§6）。因此 `rollback` 切回**子路徑改版之前**的 release 時，舊版服務在 `/`、檢查會失敗——那個 release 只能手動切換，不要用 `rollback`。
- 第一次部署子路徑版時，要先 `git pull` 讓 `~/phobos/deploy/deploy.sh` 更新，再執行它：`ssh phobos@<IP> 'cd ~/phobos && git pull -q --ff-only && bash deploy/deploy.sh'`（舊版腳本會拿 `/` 當健康檢查，會誤判失敗而自動切回）。

### 5.2 安裝（一次性；batu 執行，輸入 sudo 密碼）

```bash
ssh -t phobos@<IP> 'cd ~/phobos && git pull -q && sudo bash deploy/install-redeploy.sh'
```

寫入 sudoers 規則（以 `visudo -cf` 檢查）、建立 `~/current`（第一次指向 `~/phobos`）、把網站與 ETL 的 unit 改成從 `~/current` 執行並重啟網站。可重複執行。

### 5.3 驗證

2026-12-10 實測：

| 項目 | 結果 |
|---|---|
| 部署 main | 一個指令完成；首頁（靜態）與球員頁（動態）的 `phobos-build` 都是 `00c0a62`＝origin/main |
| 故意 build 失敗 | 只在 VM 建本地分支放入語法錯誤（未推 GitHub）：指令 rc=1 並回報「網站仍由舊版服務」；部署期間每 2 秒打網站共 15 次全為 200；`~/current` 未變；半成品 release 已刪除 |
| sudo 範圍 | 免密碼只允許 `/usr/bin/systemctl restart phobos-web.service`；`stop`、重啟 caddy、省略 `.service`、啟動 ETL、`sudo true` 全被拒 |
| ETL | unit 的 WorkingDirectory 為 `~/current/etl`，同指令跑 `manual` 為 success |
| rollback | 切回上一版（`~/phobos`，無 `phobos-build`）再切回 `00c0a62`，皆正常 |

## 6. 網域與子路徑（票 06，2026-12-11）

網域 `abbc-space.tw`：於 TWNIC 認證註冊商（Gandi）購買，DNS 託管在 Cloudflare（免費方案）。`.tw` 不能在 Cloudflare Registrar 購買，但 nameserver 可指向 Cloudflare。

### 6.1 DNS（Cloudflare，一律 **DNS only／灰雲**）

| Type | Name | 內容 |
|---|---|---|
| A | `@` | VM 的 IPv4 |
| A | `www` | VM 的 IPv4 |
| AAAA | `@` | VM 的 IPv6 |

不開橘雲（proxy）：流量直達 VM，Caddy 以 HTTP-01 簽發與續期憑證最單純。若日後要開，先把 Cloudflare 的 SSL 模式設為 Full (strict)，並重測有無重新導向迴圈。

### 6.2 站台掛在 `/phobos`

網域根目錄 `/` 之後歸另一個專案；本專案只負責 `/phobos`。

- **程式**：`lib/base-path.ts` 的 `BASE_PATH = "/phobos"` 是單一來源，`next.config.ts` 的 `basePath` 與 `lib/site.ts` 的 `siteUrl()` 都讀它。Next 會自動替 `<Link>`、`_next` 靜態資源、`public/` 檔案與 API route 加前綴；**手寫的絕對網址一律走 `siteUrl()`**（sitemap、robots、OG、canonical）。
- **`NEXT_PUBLIC_SITE_URL` 只放 origin**（`https://abbc-space.tw`，不含 `/phobos`）；前綴由 `siteUrl()` 補。
- **網址形式**：首頁是 `/phobos`（Next 預設 `trailingSlash: false`，`/phobos/` 會 308 到 `/phobos`）。不改成 `true`，因為會連動全站與 API 網址。
- **對外網址**：`/phobos`、`/phobos/players`、`/phobos/players/<id>`、`/phobos/glossary/<slug>`、`/phobos/api/…`、`/phobos/sitemap.xml`、`/phobos/robots.txt`。

### 6.3 Caddy 路由（`deploy/Caddyfile`）

| 請求 | 行為 |
|---|---|
| `/phobos`、`/phobos/*` | 反向代理到 `127.0.0.1:3000` |
| `/robots.txt` | 改寫成 `/phobos/robots.txt` 並代理（**暫時**：robots 必須在網域根目錄才有效，根站專案上線後改由它提供，並列出 `/phobos/sitemap.xml`） |
| `/` | 302 到 `/phobos`（**暫時**，根站專案上線後換成它的 `reverse_proxy` 或靜態檔） |
| 其他路徑 | 404 |
| `www.abbc-space.tw/*` | 301 到 `https://abbc-space.tw/*` |

套用（batu，輸入 sudo 密碼）：先在 VM 上以 `caddy validate` 驗證，再 `sudo cp` 並 `sudo systemctl reload caddy`。

---

_文件位置慣例見 `CLAUDE.md`；本文屬 `spec/`（照著能建）。_
