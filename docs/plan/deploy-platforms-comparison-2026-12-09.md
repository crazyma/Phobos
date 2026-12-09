# 部署平台比較 — Cloudflare／Google Cloud／Linode（2026-12-09）

<!--badges: 類型=研究/選型; 對象=Web（Next.js 16）、Postgres 16、Python ETL; 狀態=已決策：Linode（2026-12-09）; 與 ADR 關係=已更新 adr 部署選項-->

> 比較把 Phobos 部署到三個平台的做法、程式改動、維運負擔與月費。三者都可行，差別在取捨：**Cloudflare** 固定成本最低，但 Web 要改 3 處程式；**Google Cloud** 程式幾乎不改、也最省維運，但 Cloud SQL 有固定月費；**Linode** 最貼近 ADR 既有的「自架 `next start`」，但機器要自己顧，而且沒有台灣機房。
>
> ⚠️ 多數結論**依官方文件推論、尚未實測**；費用數字的查證程度不一，§6 逐項標註「官方」「第三方」「未查證」。Cloudflare 的細節見 `plan/deploy-cloudflare-2026-12-09.md`，本文只摘要。
>
> **後續（2026-12-09）：batu 決定採用 C. Linode**，`adr/decisions.md` 已更新。後來以 Linode 公開 API 驗證：**確認沒有台灣區域**；Managed PostgreSQL 1 GB 單節點 **US$16** 為官方價格（原本是第三方數字）。CLI 操作與實際數字見 `plan/linode-cli-2026-12-09.md`。以下內容保留比較當時的原文。

---

## 1. 結論一覽

| 項目 | A. Cloudflare | B. Google Cloud | C. Linode（Akamai Cloud） |
|---|---|---|---|
| Web | Workers ＋ OpenNext | **Cloud Run**（container） | VM 上跑 `next start`（systemd ＋ Caddy／Nginx） |
| Postgres | 外部託管 ＋ Hyperdrive | **Cloud SQL for PostgreSQL** | Managed Database（Aiven 底層），或自架在 VM |
| ETL | 建議放在 Cloudflare 以外 | **Cloud Run Jobs ＋ Cloud Scheduler** | VM 上的 **systemd timer** |
| Web 程式改動 | **3 處**（DB pool、`fs` 讀檔、ISR） | 幾乎不改（補 Dockerfile 與 `output: "standalone"`） | **不改** |
| 維運負擔 | 低 | **最低** | **高**（OS 更新、防火牆、備份、TLS、部署都自己處理） |
| 冷啟動 | 幾乎無 | 有（縮到 0 時）；可設 min-instances 避免 | 無（常駐） |
| 離台灣最近的區域 | 邊緣節點 | **asia-east1（台灣）** | 東京 `ap-northeast`（**查無官方台灣機房**） |
| 月費粗估（§6） | **約 US$5** ＋ 外部 DB | 約 US$8–15 | 約 US$12（自架 DB）～ US$28（託管 DB） |
| 對 ADR | 需更新 | 需更新 | 符合「自架 `next start`」，但 ADR 寫的「起步階段免運維」理由不成立 |

---

## 2. 共同前提（實測／程式盤點）

- **Web**：Next.js 16.2、App Router、`@next/mdx`；無 middleware、未用 `next/image`（Cloudflare 評估 §2 已盤點）。
- **DB 連線**：`lib/db/client.ts` 在模組層級 `new Pool({ connectionString })`，**未設 `max`**，沿用 `pg` 預設值。
- **名詞 frontmatter**：執行期以 `fs` 讀 `content/glossary/*.mdx`（約 96 KB）。
- **ISR**：4 條路由 `revalidate = 1800`。
- **Postgres**：本機 `docker-compose.yml` 為 `postgres:16-alpine`；開發庫約 11 MB。
- **ETL 實測耗時**（`sync_runs` #434–#437）：`morning` 約 115 秒、`evening` 約 12 秒，一天各一次。
- **repo 目前沒有 Dockerfile**，`next.config.ts` 也沒設 `output: "standalone"`。

下面三個方案對這幾點的處理方式不同。**只有 Cloudflare 必須改動 DB pool、`fs` 讀檔與 ISR 這 3 處**，因為 Workers 不是長駐的 Node 程序；Google Cloud 與 Linode 跑的都是一般 Node 程序。

---

## 3. 方案 A：Cloudflare（摘要）

詳見 `plan/deploy-cloudflare-2026-12-09.md`。重點：

- Web 走 Workers ＋ `@opennextjs/cloudflare`。需改 3 處：DB 連線改成每個請求各自取得（12 個模組依賴）、名詞 frontmatter 改為 build 時產生、ISR 要設定 R2 ＋ Durable Objects（或改即時渲染）。
- Postgres 用外部託管 ＋ Hyperdrive；不考慮 D1（SQLite，要重寫 schema 與 ETL）。
- ETL 建議留在 Cloudflare 以外（例如 GitHub Actions 排程）。
- 實際上需要 Workers Paid（US$5／月）：Free 方案每個請求只有 10 ms CPU，SSR 很可能不夠。

**優點**：固定成本最低、邊緣快取強、幾乎沒有冷啟動。**缺點**：程式改動最多，而且 DB 與 ETL 都要另找地方放。

---

## 4. 方案 B：Google Cloud

### 4.1 架構

| 元件 | 服務 | 做法 |
|---|---|---|
| Web | **Cloud Run**（service） | Next 設 `output: "standalone"`，包成 container 跑 `node server.js` |
| Postgres | **Cloud SQL for PostgreSQL** | Cloud Run 透過 Cloud SQL 連線（unix socket `/cloudsql/<instance>` 或 connector） |
| ETL | **Cloud Run Jobs** ＋ **Cloud Scheduler** | ETL 另包一個 Python（uv）image；Scheduler 設兩個排程：09:00、17:30（Asia/Taipei） |
| 密碼 | Secret Manager | 存 `DATABASE_URL` |
| Image | Artifact Registry ＋ Cloud Build | 或由 GitHub 觸發 |

區域選 **asia-east1**。官方文件把它標為「Taiwan」，Cloud Run 與 Cloud SQL 都有列出。Cloud Run 的 asia-east1 屬 **Tier 1** 定價。⚠️ 我查到的 Cloud SQL 摘錄只確認 **Enterprise Plus** 支援 asia-east1；**Enterprise 版（共享核心 db-f1-micro 只有這個版本）是否支援 asia-east1 還沒確認**。這點會直接影響 §6 的費用估算。

### 4.2 需要的改動

- **新增 Dockerfile ＋ `output: "standalone"`**：一定要做。Dockerfile 必須把 `content/glossary/` 一起複製進 image，否則執行期的 `fs` 讀檔會失敗。
- **DB pool 不必重構**：Cloud Run 是長駐的 Node 程序，模組層級單例可以用。但要**把 `max` 調小**：每個實例各有一個 pool，實例數 × `max` 不能超過 Cloud SQL 的連線上限。共享核心機型的連線上限偏低，具體數字**未查證**。
- **ISR 可以沿用**：Next 內建快取放在各實例的記憶體與檔案系統。多實例時快取不共享、縮到 0 之後快取也會消失；以本站規模（5 名球員、`revalidate = 1800`）可以接受。
- **ETL 不必改程式**，只要多一個 image。

### 4.3 風險

- **Cloud SQL 沒有永久免費方案**，是這個方案的主要固定成本。共享核心機型**不在 Cloud SQL 的 SLA 範圍內**（官方）。
- **冷啟動**：min-instances = 0 時，冷啟動的第一個請求會慢。設 min-instances = 1 可以避免，但要付常駐費用，**金額未查證**。
- Cloud Run Jobs 一律依實例計費，**每次至少算 1 分鐘**。

---

## 5. 方案 C：Linode（Akamai Cloud）

### 5.1 架構

| 元件 | 做法 |
|---|---|
| Web | 一台 Compute Instance，`next start` 用 systemd 常駐，前面接 **Caddy**（自動簽 TLS）或 Nginx |
| Postgres | **C1**：Managed Database（Aiven 底層）；**C2**：自架在同一台 VM（可沿用現有 `docker-compose.yml`） |
| ETL | 同一台 VM 上用兩個 **systemd timer** 跑 `uv run python -m etl.sync morning`／`evening` |
| 備份 | C1 由託管服務負責；C2 要自己排 `pg_dump` 到 Object Storage，或開 Linode Backups |

這就是 ADR 已列出的「自架 `next start`」選項，`adr/decisions.md` §7 也已經規劃「兩支獨立 cron job／systemd timer」。

### 5.2 需要的改動

- **程式不改**。單一程序時 ISR 快取還是一致的，比 Cloud Run 多實例的情況單純。
- **VM 至少要 2 GB**：預期在 1 GB 的機器上跑 `next build` 容易記憶體不足（未實測）。可以改成在 CI 先 build 再上傳產物，或加 swap。
- 要寫部署腳本（`git pull` ＋ build ＋ 重啟 service，或 rsync 產物），以及 systemd unit 和 Caddy 設定。

### 5.3 風險

- **維運全部要自己來**：OS 安全更新、防火牆（Cloud Firewall）、TLS 續簽（Caddy 會自動處理）、監控、備份還原演練。
- **單點故障**：一台 VM 掛了，整個站就掛了。
- **查無官方台灣機房**。官方區域頁列出 Tokyo（`ap-northeast`）、Osaka（`jp-osa`）、Singapore（`ap-south`、`sg-sin-2`）。唯一提到台北的是第三方站台，不能當依據。實際區域清單可以用 `linode-cli regions list` 確認。
- **Managed DB 不含流量額度**，跨區連線會計流量費（官方）。VM 與 DB 要放在同一區。

---

## 6. 費用粗估

查證程度：**官方** = 官方定價頁或文件；**第三方** = 比價站或評測；**未查證** = 推論。

| 方案 | 組成 | 月費 | 查證程度 |
|---|---|---|---|
| A. Cloudflare | Workers Paid | US$5 | 官方（Cloudflare 評估 §6） |
| | 外部 Postgres（11 MB） | 預期在免費額度內 | 未查證（供應商未選） |
| B. Google Cloud | Cloud SQL db-f1-micro | **約 US$8**（us-central1、單區、不含儲存空間） | **第三方**；asia-east1 價格與 Enterprise 版是否支援皆未查證 |
| | Cloud Run Web（min-instances = 0） | 預期在免費額度內 | 免費額度為官方數字，但兩種計費模式的額度不同（見下） |
| | Cloud Run Jobs（ETL） | 預期 US$0 | 推算，見下 |
| | Cloud Scheduler（2 個排程） | US$0 | 官方：每個帳單帳戶每月 3 個免費 |
| C1. Linode ＋ 託管 DB | Linode 2 GB VM | **約 US$12** | 官方定價頁（日文版）；不同區域價格不同 |
| | Managed PostgreSQL 1 GB 單節點 | **約 US$16** | **第三方**（多個比價站一致）；官方定價頁沒抓到具體數字 |
| C2. Linode 自架 DB | Linode 2 GB VM | 約 US$12 | 同上；Web、DB、ETL 擠在 2 GB 上是否夠用未實測 |

**合計粗估**：A 約 US$5（加上 DB）／B 約 US$8–15／C1 約 US$28／C2 約 US$12。

**Cloud Run Jobs 的 ETL 用量推算**：`morning` 115 秒、`evening` 12 秒，但每次至少算 1 分鐘，所以一天約 115 ＋ 60 = 175 秒，一個月（30 天）約 **5,250 vCPU-秒**（以 1 vCPU 計）。官方頁面上兩組免費額度（請求計費 180,000、實例計費 240,000 vCPU-秒）都遠大於這個數字。

---

## 7. 取捨與傾向

看你最在意哪一點：

| 最在意 | 選 |
|---|---|
| 程式少改 ＋ 不想顧機器 | **B. Google Cloud** |
| 固定月費最低 | **A. Cloudflare**（代價：3 處程式改動）或 **C2. Linode 自架**（代價：維運） |
| 不動 ADR、架構最單純 | **C. Linode** |
| 台灣使用者延遲最低 | **B. Google Cloud**（asia-east1）；A 有邊緣節點也不差 |

**傾向 B（Google Cloud）**：這是唯一能同時做到「Web 程式幾乎不改」「ETL 有原生排程」「DB 在同平台」「台灣有區域」的方案；月費比 Cloudflare 高幾美元，但省下 3 處重構與跨供應商設定。**前提是 §4.1 的 Cloud SQL 共享核心能開在 asia-east1**；如果不行，就要比較改開在其他區域的延遲，或改用較貴的機型。

如果願意自己顧 Linux，**C2** 是最便宜、最單純的路。

最終取捨由 batu 拍板。

---

## 8. 下一步建議

1. **補查會影響決定的數字**：
   - Cloud SQL Enterprise（db-f1-micro）在 asia-east1 能不能開、價格多少（用 Google Pricing Calculator）；
   - Cloud Run min-instances = 1 的常駐費；
   - Linode Managed PostgreSQL 的官方價格；
   - Linode 有沒有台灣區域（`linode-cli regions list`）。
2. **選定方案後做 POC**：
   - **B**：在本機寫 Dockerfile ＋ `output: "standalone"`，連本機 Postgres 跑起來，確認 MDX 與 `content/glossary` 有被打包進 image、image 大小合理；
   - **C**：差不多就是現在的 `next build && next start`，POC 重點在部署腳本與 systemd timer；
   - **A**：照 Cloudflare 評估 §7。
3. 拍板後**更新 `adr/decisions.md` §部署**，再依 `/to-tickets` 開票。

---

## 9. 資料來源

**Google Cloud**
- [Cloud Run 定價](https://cloud.google.com/run/pricing)
- [Cloud Run 計費設定](https://docs.cloud.google.com/run/docs/configuring/billing-settings)
- [Cloud Run Jobs 成本最佳化](https://docs.cloud.google.com/run/docs/jobs-cost-optimization?hl=en)
- [Cloud Run 區域（zh-TW）](https://cloud.google.com/run/docs/locations?hl=zh-tw)
- [Cloud SQL 定價](https://cloud.google.com/sql/pricing?hl=en)
- [Cloud SQL for PostgreSQL 區域可用性](https://docs.cloud.google.com/sql/docs/postgres/region-availability-overview?hl=zh-tw)
- [Cloud Scheduler 定價](https://cloud.google.com/scheduler/pricing)
- [Bytebase：db-f1-micro 價格（第三方）](https://www.bytebase.com/dbcost/cloudsql/instance/db-f1-micro.md)

**Linode／Akamai Cloud**
- [Akamai：如何選擇資料中心](https://techdocs.akamai.com/cloud-computing/docs/how-to-choose-a-data-center)
- [Akamai：區域可用性](https://www.akamai.com/why-akamai/global-infrastructure/availability)
- [Akamai：Managed Databases 定價](https://www.akamai.com/cloud/pricing/databases)
- [Akamai：Managed database clusters 文件](https://techdocs.akamai.com/cloud-computing/docs/managed-databases)
- [Akamai：計費說明](https://techdocs.akamai.com/cloud-computing/docs/understanding-how-billing-works)
- [Akamai：亞太定價頁](https://www.akamai.com/cloud/pricing/asia-pacific)
- [Linode：定價總覽](https://linode.com/pricing)
- [cloudcompare.dev：Linode 定價（第三方）](https://cloudcompare.dev/linode-pricing)
- [cloudtier.io：Linode 資料庫定價（第三方）](https://cloudtier.io/providers/linode-akamai/)
- [Better Stack：Linode 評測 2026（第三方）](https://betterstack.com/community/guides/web-servers/linode-akamai-review/)

**Cloudflare**：見 `plan/deploy-cloudflare-2026-12-09.md` §8。

---

_文件位置慣例見 `CLAUDE.md`；本文屬 `plan/`（發想脈絡），拍板後的決策入 `adr/`、可照做的細節入 `spec/`。_
