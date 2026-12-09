# linode-cli 研究 — 為部署到 Linode 做準備（2026-12-09）

<!--badges: 類型=研究/工具; 對象=linode-cli v5.70.0、Linode（Akamai Cloud）; 狀態=研究完成、尚未建立任何雲端資源; 上游決策=adr 部署改為 Linode（2026-12-09）-->

> 2026-12-09 決定部署到 Linode（見 `adr/decisions.md` §2、`plan/deploy-platforms-comparison-2026-12-09.md`）。本文整理 `linode-cli` 的安裝、設定與部署 Phobos 會用到的指令，作為後續部署的操作底稿。
>
> **查證方式**：① 官方文件（techdocs、GitHub wiki）；② 用 `uvx` 暫時執行 **linode-cli v5.70.0（spec 4.229.1）**，逐一讀 `--help`；③ 直接呼叫 Linode **公開 API**（不需 token）取得區域、方案、價格與 image。②③ 都是 2026-12-09 的實際輸出。官方文件與 `--help` 不一致時，以 `--help` 為準。**§6 的指令草稿還沒有實際執行過**，而且目前還沒有帳號 token。

---

## 1. 重點摘要

- **安裝**：官方推薦 `pipx`；本機沒有 pipx，但有 uv，建議改用 `uv tool install`（§2）。要用 Object Storage 的 `obj` plugin 必須另外裝 `boto3`。
- **設定**：`linode-cli configure` 預設走瀏覽器登入；設了 `LINODE_CLI_TOKEN` 環境變數就會跳過設定步驟，適合腳本使用。
- **區域**：**API 確認沒有台灣區域**。建議用 **Tokyo 3（`jp-tyo-3`）**：Managed Databases、Object Storage、VPC、Cloud Firewall、Backups、Metadata（cloud-init）都支援。Tokyo 2（`ap-northeast`）沒有 Object Storage 和 VPC。
- **月費（API 官方價格）**：2 GB VM US$12 ＋ 備份 US$2.5；Managed PostgreSQL 1 GB 單節點 **US$16**。託管 DB（C1）合計 **US$30.5**，自架 DB（C2）合計 **US$14.5**。
- **部署會用到的指令群組**：`sshkeys`、`firewalls`、`linodes`、`databases`（`postgresql-*`）、`domains`、`obj` plugin、`ssh` plugin。

---

## 2. 安裝

| 方式 | 指令 | 備註 |
|---|---|---|
| 官方推薦 | `pipx install linode-cli` | 可避開 PEP 668。本機**沒有 pipx** |
| **建議（本機）** | `uv tool install linode-cli --with boto3` | 本機有 uv 0.11.29；`--with boto3` 讓 `obj` plugin 可用 |
| 升級 | `uv tool upgrade linode-cli`（pipx 為 `pipx upgrade linode-cli`） | |
| 免安裝試用 | `uvx --from linode-cli linode-cli --help` | 本文的 `--help` 就是這樣取得的 |
| Shell completion | `linode-cli completion bash` | zsh 需搭配 `bashcompinit`（官方 wiki） |

- 指令別名：`linode-cli` 也可以寫成 `linode` 或 `lin`。
- 系統 Python 是 3.9.6；uv 會自己管理 Python 版本，不受系統 Python 影響。
- **沒裝 boto3 時**，`obj` 會直接報錯：`This plugin requires the 'boto3' module`（實測）。

---

## 3. 設定與認證

### 3.1 登入

```bash
linode-cli configure          # 預設：開瀏覽器登入
linode-cli configure --token  # 改用手動產生的 Personal Access Token
```

設定過程會詢問預設的 region、Linode type、image，都是選填，之後可在指令中覆寫。設定檔預設在 `~/.config/linode-cli`（本機目前不存在，代表從未設定過）。

> `configure` 是互動式指令，要由你親自執行，在對話中可以輸入 `! linode-cli configure`。

### 3.2 環境變數（`linode-cli env-vars` 實際輸出）

| 變數 | 用途 |
|---|---|
| `LINODE_CLI_TOKEN` | Personal Access Token；**有設定就跳過設定步驟** |
| `LINODE_CLI_CONFIG` | 覆寫設定檔路徑 |
| `LINODE_CLI_CA` | 自訂 CA 檔 |
| `LINODE_CLI_API_HOST`／`_API_VERSION`／`_API_SCHEME` | 覆寫 API 目標，例如改用 `v4beta` |
| `LINODE_CLI_OBJ_ACCESS_KEY`／`LINODE_CLI_OBJ_SECRET_KEY` | 給 `obj` plugin 用（官方 wiki；`env-vars` 指令沒有列出） |

### 3.3 Token 權限

官方 CLI 文件**沒有說明需要哪些 scope**。部署 Phobos 預期需要 Linodes、Databases、Firewalls、Domains、Object Storage 的讀寫權限，具體 scope 名稱在 Cloud Manager 建立 token 時確認（**未查證**）。建議：

- 只開需要的 scope，並設定到期日；
- token **不要寫進 repo**，也不要放進 `.env`（`.env` 是給 app 用的）。

### 3.4 多帳號與預設值

- `linode-cli show-users`：列出已設定的帳號；`linode-cli set-user <名稱>`：切換預設帳號；`linode-cli remove-user <名稱>`：移除帳號。
- 任何指令都可加 `--as-user <名稱>`，以其他帳號執行該指令。
- **`configure` 設定的預設值（region、type、image）會自動套用到所有指令**。寫腳本時加 `--no-defaults`，參數寫明比較安全。

---

## 4. 通用旗標與語法（`linode-cli --help` 實際輸出）

| 類別 | 旗標 |
|---|---|
| 輸出 | `--json`、`--pretty`、`--text`、`--delimiter`、`--markdown`、`--ascii-table`、`--no-headers`、`--no-truncation` |
| 欄位 | `--format 'id,label,ipv4'`、`--all-columns`（`--all` 已**棄用**） |
| 分頁 | `--page`、`--page-size`（25–500）、`--all-rows` |
| 腳本 | `--suppress-warnings`、`--no-defaults`、`--no-retry`、`--raw-body '<JSON>'`（只限 POST／PUT，不能和其他參數混用） |
| 除錯 | `--debug`（印出 HTTP 細節） |

**參數語法**（官方 wiki ＋ `--help`）：

- **巢狀欄位**用 `.` 串接：`--rules.inbound_policy DROP`、`--metadata.user_data <base64>`。
- **清單欄位**重複同一個旗標：`--tags web --tags phobos`。
- **標 `(JSON)` 的欄位**直接傳 JSON 字串，例如 `--rules.inbound '[...]'`。
- **明確送出 null 或空陣列**：`--rdns null`、`--ips []`。

> ⚠️ **zsh 陷阱（實測踩到）**：zsh 不會像 bash 一樣把未加引號的變數拆成多個參數。`a="linodes create"; linode-cli $a` 會得到 `Unrecognized command linodes create`。寫腳本時用陣列，或寫成 `${=a}`。

---

## 5. 部署選項的實際資料（2026-12-09 公開 API）

### 5.1 亞太區域

| ID | 位置 | Managed DB | Object Storage | VPC | Metadata（cloud-init） |
|---|---|---|---|---|---|
| **`jp-tyo-3`** | **Tokyo 3** | ✅ | ✅ | ✅ | ✅ |
| `ap-northeast` | Tokyo 2 | ✅ | ❌ | ❌ | ✅ |
| `jp-osa` | Osaka | ✅ | ✅ | ✅ | ✅ |
| `sg-sin-2` | Singapore 2 | ✅ | ✅ | ✅ | ✅ |
| `ap-south` | Singapore | ❌ | ❌ | — | — |

API 回傳的區域清單中**沒有任何台灣區域**（`country = tw` 為 0 筆）。

### 5.2 VM 方案（Shared CPU；東京沒有區域加價，價格同基準價）

| type | RAM | vCPU | 磁碟 | 流量 | 月費 | 備份加購 |
|---|---|---|---|---|---|---|
| `g6-nanode-1` | 1 GB | 1 | 25 GB | 1 TB | US$5 | US$2 |
| **`g6-standard-1`** | **2 GB** | 1 | 50 GB | 2 TB | **US$12** | **US$2.5** |
| `g6-standard-2` | 4 GB | 2 | 80 GB | 4 TB | US$24 | US$5 |

有區域加價的是雅加達（×1.2）與聖保羅（×1.4），東京沒有。

### 5.3 Managed PostgreSQL

| type | RAM | 磁碟 | 1 節點 | 3 節點 |
|---|---|---|---|---|
| **`g6-nanode-1`** | 1 GB | 9 GB | **US$16** | US$37 |
| `g6-standard-1` | 2 GB | 30 GB | US$32 | US$74 |

- 可選引擎：`postgresql/15`～`postgresql/19`。**本機開發用 Postgres 16**（`docker-compose.yml`），建議選 `postgresql/16`，讓開發與正式環境版本一致。
- `--ssl_connection` 目前「必須為 true」（`--help`），因此連線字串要帶 SSL 參數，並使用 `postgresql-ssl-cert` 取得的 CA。

### 5.4 OS Image

| image | EOL |
|---|---|
| `linode/ubuntu24.04` | 2029-05-31 |
| `linode/ubuntu26.04` | 2031-05-29 |
| `linode/debian13` | 2030-06-30 |

以上三個都支援 `cloud-init`。**建議 `linode/ubuntu26.04`**：它是 LTS，支援到 2031，而且已經發布 8 個月。若想要最保守的選擇，就用 `ubuntu24.04`。

---

## 6. 部署 Phobos 的指令草稿（未執行）

以下用 `jp-tyo-3`、`g6-standard-1`、`ubuntu26.04` 為例。`<...>` 是要代入的值。

### 6.1 上傳 SSH 公鑰

```bash
linode-cli sshkeys create --label batu-mac --ssh_key "$(cat ~/.ssh/id_ed25519.pub)"
```

本機已有 `~/.ssh/id_ed25519.pub`。

### 6.2 建立 Cloud Firewall

`firewalls create` 的參數：`--label`（必填）、`--rules.inbound`／`--rules.outbound`（JSON）、`--rules.inbound_policy`／`--rules.outbound_policy`、`--devices.linodes`。

```bash
linode-cli firewalls create --label phobos-fw \
  --rules.inbound_policy DROP --rules.outbound_policy ACCEPT \
  --rules.inbound '[
    {"label":"ssh","action":"ACCEPT","protocol":"TCP","ports":"22","addresses":{"ipv4":["<你的 IP>/32"]}},
    {"label":"web","action":"ACCEPT","protocol":"TCP","ports":"80,443","addresses":{"ipv4":["0.0.0.0/0"],"ipv6":["::/0"]}}
  ]'
```

> ⚠️ 規則 JSON 的欄位結構（`action`、`protocol`、`ports`、`addresses`）參考 API 格式寫成，**未實測**。第一次執行時以 API 的回應為準。也可以用 `firewall-editor` plugin 互動編輯。

之後要改規則：`linode-cli firewalls rules-update <FIREWALL_ID> --inbound '[...]'`。要把防火牆掛到既有的 Linode：`linode-cli firewalls device-create <FIREWALL_ID> --id <LINODE_ID> --type linode`。

### 6.3 建立 VM

```bash
linode-cli linodes create --no-defaults \
  --label phobos-web --region jp-tyo-3 --type g6-standard-1 \
  --image linode/ubuntu26.04 \
  --root_pass \
  --authorized_keys "$(cat ~/.ssh/id_ed25519.pub)" \
  --firewall_id <FIREWALL_ID> \
  --backups_enabled true \
  --metadata.user_data "$(base64 -i cloud-init.yaml)"
```

- **`--root_pass` 不帶值**：會提示你輸入，避免密碼留在 shell history。
- `--authorized_keys`：建立時就把公鑰寫進 root 的 `~/.ssh/authorized_keys`（`--help` 明載）。官方文件只在 `rebuild` 的範例出現，所以之前看起來像只有 `rebuild` 能用。
- `--metadata.user_data`：base64 編碼的 cloud-config，可在開機時建使用者、裝套件（Caddy、Node、uv）、關閉 root SSH 登入。cloud-init 的內容另外撰寫。
- `--swap_size`（MB）可設 swap，降低在 2 GB 機器上 `next build` 記憶體不足的風險。
- 其他可用參數：`--private_ip`、`--disk_encryption`、`--tags`、`--placement_group.id`、VPC 介面 `--interfaces.*`。

取得 IP：`linode-cli linodes view <LINODE_ID> --format 'id,label,ipv4,status'`。

### 6.4 C1：Managed PostgreSQL

```bash
linode-cli databases postgresql-create \
  --label phobos-db --region jp-tyo-3 --type g6-nanode-1 \
  --engine postgresql/16 --cluster_size 1 \
  --ssl_connection true \
  --allow_list <VM 的 IPv4>/32

linode-cli databases postgresql-view <DB_ID>          # 狀態、host、port
linode-cli databases postgresql-creds-view <DB_ID>    # 帳號密碼
linode-cli databases postgresql-ssl-cert <DB_ID>      # CA 憑證
linode-cli databases postgresql-update <DB_ID> --allow_list <IP>/32   # 調整允許清單
```

- `--allow_list` 用來控制哪些 IP 能連線；只開 VM 的 IP。本機要跑 `pnpm db:migrate` 時，暫時加入本機 IP，或改從 VM 上執行。
- 維護時段：`--updates.day_of_week`、`--updates.hour_of_day`（**UTC**）、`--updates.duration`、`--updates.frequency`。
- 可走 VPC 私網：`--private_network.vpc_id`、`--private_network.public_access`。只有 `jp-tyo-3` 支援，`ap-northeast` 不行。
- 有內建連線池：`postgresql-conn-pool-*`。
- `postgresql-suspend`／`postgresql-resume` 可以暫停／恢復 DB。暫停期間是否仍計費**未查證**。

### 6.5 C2：自架 DB 的備份

自架 Postgres 時，要自己排 `pg_dump` 並上傳到 Object Storage：

```bash
linode-cli obj mb phobos-backup                   # 建 bucket
linode-cli obj put dump.sql.gz phobos-backup      # 上傳
linode-cli obj ls phobos-backup
```

`obj` 的其他子指令：`get`、`del`、`rm`、`du`、`la`、`rb`、`setacl`、`signurl`。指定叢集用 `--cluster`。Object Storage 的價格**本次未查**。

### 6.6 DNS（DNS 代管在 Linode 時）

```bash
linode-cli domains create --type master --domain <網域> --soa_email <信箱>
linode-cli domains records-create <DOMAIN_ID> --type A --name '' --target <VM IPv4>
linode-cli domains records-create <DOMAIN_ID> --type AAAA --name '' --target <VM IPv6>
```

如果 DNS 留在原本的註冊商，這步就不需要。

### 6.7 日常維運

| 用途 | 指令 |
|---|---|
| 列出／查看 | `linodes list`、`linodes view <ID>` |
| 開關機 | `linodes boot <ID>`、`linodes reboot <ID>`、`linodes shutdown <ID>` |
| 備份 | `linodes backups-enable <ID>`、`backups-list <ID>`、`backup-restore`、`backups-cancel` |
| 手動快照 | `linodes snapshot <ID> --label pre-deploy-2026-12-xx` |
| 調整規格 | `linodes resize <ID>`（改 type） |
| SSH 連線 | `linode-cli ssh <使用者>@phobos-web`（`ssh` plugin，以 label 連線） |
| 事件紀錄 | `linode-cli events list` |
| 刪除 | `linodes delete <ID>`（**不可逆**） |

在 VM 裡面可以用 `linode-cli metadata user-data`、`metadata instance` 查看自己的 metadata（`metadata` plugin）。

---

## 7. 注意事項

1. **密碼和 token 不要寫進指令**：`--root_pass` 不帶值會改成提示輸入；token 只放在 `~/.config/linode-cli` 或環境變數。
2. **寫腳本一律加 `--no-defaults`**，避免 `configure` 的預設值被悄悄套用。
3. **DB 與 VM 放在同一區**：跨區連 Managed DB 會計流量費（官方計費說明）。
4. **`--ssl_connection` 必須為 true**：`DATABASE_URL` 要加 SSL 參數，ETL 的 psycopg 連線也一樣。目前 `lib/db/client.ts` 只吃 `connectionString`，應該可以從 URL 參數帶入 SSL 設定，但**未實測**。
5. 官方文件與 `--help` 有出入時，以 `--help` 為準：例如 `--all` 已棄用、應改用 `--all-columns`；`--authorized_keys` 在建立時也能用。

---

## 8. 待決（部署前要拍板）

1. ~~**DB：C1 託管（US$16／月）或 C2 自架**~~ → **已定（2026-12-09，batu）：C2 自架**，與 Web、ETL 同一台 VM；月費 US$14.5（2 GB VM ＋ 備份）。§6.4 的託管 DB 指令保留作參考，不採用。
   - **重建需要的資料**：用 migration ＋ repo 內的 seed（`lib/db/seed/players.ts` 白名單、`teams.ts` 的 30 支大聯盟中文隊名）＋ ETL 全量同步即可重建。**DB 唯一獨有的資料是 1 筆 manual event #6153**（2026-12-09 實測：`transaction_events` 中 statsapi 261 筆、manual 1 筆），它的欄位完整記在 DEVLOG（2026-08-13），可以用 ETL CLI 的 `add-event` 重新補錄。
   - 備份：Linode Backups（US$2.5／月），外加每日 `pg_dump`（systemd timer）。
   - Postgres 16 綁定 `127.0.0.1`，不對外開放。
2. ~~**區域**~~ → **已定（2026-12-09，batu）：`jp-tyo-3`（Tokyo 3）**（理由見 §5.1）。
3. ~~**OS**~~ → **已定（2026-12-09，batu）：`linode/ubuntu26.04`**（理由見 §5.4）。
4. ~~**DNS 代管在哪**~~ → **已定（2026-12-09，batu）：先不買網域**。網站定位是作品集（放在履歷上），先用 **IP ＋ HTTPS** 上線：Let's Encrypt 從 2026-01-15 起正式提供 IP 憑證（效期 6 天，Caddy 會自動續期；需要新版 Caddy，**未實測**）。**正式寫進履歷前再買網域**；屆時只要新增 DNS 紀錄，再把 Caddy 的站名改成網域即可，不必重做。§6.6 暫時不需要。
5. **Token 的 scope 與到期日**。

拍板後依 `/to-tickets` 開票，建議切成：VM ＋ 防火牆 ＋ cloud-init、DB、Web 部署（systemd ＋ Caddy）、ETL timer、DNS ＋ TLS、備份。

---

## 9. 資料來源

- [Akamai：Linode CLI 總覽](https://techdocs.akamai.com/cloud-computing/docs/cli-1)
- [Akamai：Getting started with the Linode CLI](https://techdocs.akamai.com/cloud-computing/docs/getting-started-with-the-linode-cli)
- [Akamai：Linode instances 指令](https://techdocs.akamai.com/cloud-computing/docs/linode-instances-commands)
- [Akamai：Object Storage 指令](https://techdocs.akamai.com/cloud-computing/docs/object-storage-commands)
- [Akamai：Domains 指令](https://techdocs.akamai.com/cloud-computing/docs/domains-commands)
- [Akamai：Administration 指令](https://techdocs.akamai.com/cloud-computing/docs/administration-commands)
- [GitHub：linode/linode-cli](https://github.com/linode/linode-cli)、[wiki：Configuration](https://github.com/linode/linode-cli/wiki/Configuration)、[wiki：Output](https://github.com/linode/linode-cli/wiki/Output)、[wiki：Usage](https://github.com/linode/linode-cli/wiki/Usage)
- [Akamai：計費說明（跨區流量）](https://techdocs.akamai.com/cloud-computing/docs/understanding-how-billing-works)
- 公開 API（2026-12-09 實際呼叫）：`https://api.linode.com/v4/regions`、`/v4/linode/types`、`/v4/databases/types`、`/v4/databases/engines`、`/v4/images`
- `linode-cli` v5.70.0 的 `--help`（2026-12-09 以 `uvx` 執行）

---

_文件位置慣例見 `CLAUDE.md`；本文屬 `plan/`（發想脈絡），拍板後可照做的部署步驟應整理進 `spec/`。_
