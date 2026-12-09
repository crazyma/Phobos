# 部署評估 — 把網站搬到 Cloudflare 相關服務（2026-12-09）

<!--badges: 類型=研究/選型; 對象=Web（Next.js 16）、Postgres、Python ETL; 狀態=評估完成、未實測、待決是否採用; 與 ADR 關係=會推翻 adr 的部署選項-->

> 評估把 Phobos 部署到 Cloudflare 的可行性。結論：**可行，但不是改設定就能上**——Web 層可上 Workers，需改 3 處程式；Postgres 與 Python ETL 不適合硬搬進 Cloudflare 原生服務。整體難度**中等**。
>
> ⚠️ 本文多數結論**依官方文件推論、尚未實測**。實測數字只有：批次耗時（`sync_runs`）、DB 大小、程式碼盤點（`grep`）。下一步建議在分支上做本機 POC（§7）拿到實際 bundle 大小與阻礙清單，再決定是否改 ADR。
>
> 現行決策：`adr/decisions.md` §部署為「**Vercel 或自架 `next start`**」。若採用 Cloudflare，需更新該 ADR。
>
> 與 Google Cloud、Linode 的三方案比較見 `plan/deploy-platforms-comparison-2026-12-09.md`。

---

## 1. 結論一覽

| 元件 | 現況 | Cloudflare 對應 | 評估 |
|---|---|---|---|
| **Web**（Next.js 16.2、App Router、MDX） | `next dev`／`next start` | **Workers**，透過 OpenNext adapter（`@opennextjs/cloudflare`）或 vinext | ✅ 可行，需改程式（§3） |
| **Postgres**（開發庫約 11 MB） | 本機 docker | Cloudflare **無原生 Postgres** ⇒ 外部託管 Postgres ＋ **Hyperdrive** 連線 | ✅ 可行，需選供應商（§4） |
| **ETL**（Python／uv、psycopg、一天兩批） | 手動／cron | **Containers ＋ Cron Trigger**；或留在 Cloudflare 以外 | ⚠️ 可行但不建議硬搬（§5） |

**不考慮 D1**：D1 是 SQLite。改用它等於重寫 Drizzle schema（目前用 pg enum、`timestamptz` 等）與整個 ETL 的 psycopg 寫入層，代價遠大於收益。

---

## 2. Web 層：OpenNext 還是 vinext

| | OpenNext（`@opennextjs/cloudflare`） | vinext |
|---|---|---|
| 做法 | 跑**真正的 `next build`**，再把輸出轉成 Worker | Cloudflare 以 **Vite 重新實作** Next API 表面 |
| Next 16 支援 | 支援 16 的所有 minor／patch | 官方稱涵蓋約 **94%** Next 16 API |
| 成熟度 | 既有路徑；Cloudflare 現在把它定位為「維護既有 OpenNext 專案」 | **實驗性**（2026 初發表）；Cloudflare 現推薦新專案用它 |
| 已知缺口 | Node.js middleware 尚未支援 | 長尾功能覆蓋較少 |

**建議先走 OpenNext**：它吃真正的 Next 編譯產物，比較不會踩到重新實作沒覆蓋的邊角——我們用到 `@next/mdx`（`next.config.ts`）、`generateStaticParams`＋`dynamicParams = false`、路由層 `revalidate`，這些在 vinext 的支援度未查證。vinext 可用 `vinext check` 掃一次當對照。

### 查過、確定不是問題的

- **無 middleware**（`middleware.ts`／`proxy.ts` 皆不存在）⇒ OpenNext 不支援 Node middleware 的限制不影響我們。
- **未使用 `next/image`** ⇒ 不需設定 Cloudflare Images loader。
- **字型走 `next/font/google`**，build 時處理。
- **`pg` 版本 8.22** ≥ Hyperdrive 要求的最低版 8.16.3；Cloudflare 文件把 `pg` 列為 Hyperdrive 的推薦 driver，Drizzle 的 `node-postgres` adapter 可直接沿用。
- `next.config.ts` 的 `typescript.ignoreBuildErrors: true`（因 TS7／tsgo）不影響 OpenNext——它照樣呼叫 `next build`。

---

## 3. Web 層需要改的程式（2026-12-09 程式碼盤點）

### 3.1 DB 連線池建在模組層級（主要改動）

`lib/db/client.ts` 在模組載入時 `new Pool({ connectionString })` 並匯出單例 `db`。Workers 的 I/O 物件**不能跨請求共用**：第一個請求建立的 socket，第二個請求再用就會出錯。

- 需改為**每個請求取得自己的連線**（例如 `getDb()` 外包 `React.cache`，連線字串來自 Hyperdrive binding）。
- 影響範圍：**12 個模組**匯入 `db/client`——`lib/services/` 下的 `home`、`players`、`player-detail`、`player-seasons`、`player-recent`、`player-upcoming`、`player-trend`、`team-map`、`team-logo`、`sync`，加上 `lib/seo/sitemap.ts`、`lib/glossary/examples-db.ts`。
- 多數 service 已接受可注入的 `db` 參數（預設值才是單例，如 `getHome(db = defaultDb, …)`），改動應以「換掉預設值來源」為主。
- 順帶可解掉 DEVLOG「未來 Phase」的 `loadTeamMap()` 請求級快取——同樣是 `React.cache()`。

### 3.2 名詞 frontmatter 在執行時讀檔

`lib/glossary/content.ts` 以 `fs.readdirSync`／`readFileSync` 讀 `content/glossary/*.mdx`（約 96 KB）。呼叫者包括 `lib/services/home.ts` 與 `lib/seo/sitemap.ts`，兩者都在**執行期**跑（首頁 `revalidate = 1800`），不只是 build 時。

- Workers 沒有真正的檔案系統 ⇒ 改為 **build 時產生 JSON**（或靜態 import），執行期只讀打包好的資料。
- 改動小，且與 Cloudflare 無關也是合理的整理。

### 3.3 ISR

4 條路由設了 `revalidate = 1800`：`/`、`/players`、`/players/[id]`、`/glossary/[slug]`（`/glossary` 為 `force-static`）。

- OpenNext 上要讓 ISR 運作，需設定 **R2 當 incremental cache**，再加上 **Durable Objects 當 revalidation 佇列**。
- 替代方案：拿掉 ISR、改即時渲染，靠 Hyperdrive 的查詢快取與 HTTP `Cache-Control` 撐流量。站台規模（5 名球員）下這可能更簡單。
- 與 DEVLOG「未來 Phase：ISR 升級為 ETL 完成後 on-demand revalidate」相關——若走 Cloudflare，那項的實作方式會跟著變。

---

## 4. 資料庫：外部 Postgres ＋ Hyperdrive

- Hyperdrive 負責連線池與查詢快取，Workers 透過 binding 連到外部 Postgres；Free 與 Paid 方案都可用。
- Cloudflare 文件列出的託管商包括 Neon、pgEdge、Prisma Postgres 等。**開發庫約 11 MB**（2026-08-06 `raw-payloads-retention` 後實測），應在多數供應商的免費額度內——**選定時再確認當下額度**。
- **Schema 擁有權不變**：Drizzle 仍是唯一的 migration 來源，`pnpm db:migrate` 指向雲端庫即可。
- ETL 直連同一個庫（不經 Hyperdrive），維持 ADR §3「經 Postgres 與 Web 解耦」。

---

## 5. ETL：建議留在 Cloudflare 以外

實測批次耗時（`sync_runs` #434–#437）：**`morning` 約 115 秒、`evening` 約 12 秒**。

| 選項 | 說明 | 評估 |
|---|---|---|
| **Python Workers** | 跑在 Pyodide 上；`psycopg[binary]` 是 C 擴充 | ❌ **預期不可用（未查證）** |
| **Cloudflare Containers ＋ Cron Trigger** | ETL 包成 Docker image；Cron Trigger 觸發 Worker 啟動 container | ✅ 可行；一天兩批、每批約 2 分鐘，應在 Workers Paid 的內含用量內（25 GiB-hours 記憶體、375 vCPU-minutes／月） |
| **Cloudflare 以外的排程**（如 GitHub Actions 排程） | `uv run python -m etl.sync morning`／`evening` 原樣跑 | ✅ **最簡單**，改動近乎零 |

ETL 只需要連得到 Postgres，與 Web 不共用執行環境（ADR §3）⇒ **沒有必須放在 Cloudflare 的理由**。除非想把所有東西集中在單一平台，否則建議選第三項。

---

## 6. 費用與限制

| 項目 | Free | Paid（US$5／月） |
|---|---|---|
| 每次請求 CPU 時間 | **10 ms** | 預設 30 s，可調到 5 min |
| Worker 大小（壓縮後） | 3 MB | 10 MB |
| 請求數 | 100,000／日 | 無上限（另依用量計費） |
| 記憶體 | 128 MB | 128 MB |

- **實際上需要 Workers Paid**：SSR 頁面要查 DB 再渲染 React，很可能超過 Free 的 10 ms CPU。Paid 同時涵蓋 Hyperdrive 與 Containers 的內含用量。
- **Worker 大小上限的文件說法不一**（一頁寫壓縮後 3／10 MB，另一頁寫只看未壓縮 64 MB）；我們的實際大小**要 build 過才知道**。
- 外部 Postgres 另計；規模小，預期可用免費方案。

---

## 7. 下一步建議

1. **本機 POC（低成本、可逆）**：在分支上安裝 `@opennextjs/cloudflare`，執行 `opennextjs-cloudflare build` ＋ `preview`（wrangler 本機模擬），拿到：
   - 實際 bundle 大小（對照 §6 的上限）；
   - §3 三處以外是否還有其他阻礙。
2. POC 結果若可行，再決定：
   - **是否改 ADR**（`adr/decisions.md` §部署）；
   - Postgres 供應商；
   - ISR 保留（R2＋DO）還是改即時渲染；
   - ETL 放哪（建議 Cloudflare 以外）。
3. 拍板後依 `/to-tickets` 開票：§3.1 DB 連線、§3.2 名詞 frontmatter、§3.3 ISR 可各自成為獨立切片。§3.2 與平台無關，可先做。

---

## 8. 資料來源

- [Cloudflare：OpenNext 指南](https://developers.cloudflare.com/workers/framework-guides/web-apps/opennext/)
- [Cloudflare：Next.js 指南（推薦 vinext）](https://developers.cloudflare.com/workers/framework-guides/web-apps/nextjs)
- [Cloudflare 部落格：vinext](https://blog.cloudflare.com/vinext-nextjs-on-vite/)
- [InfoQ：vinext 實驗性質](https://infoq.com/news/2026/03/cloudflare-vinext-experimental)
- [Vercel：Next.js on Vercel vs Cloudflare](https://vercel.com/kb/guide/next-js-on-vercel-vs-cloudflare)
- [Hyperdrive ＋ node-postgres](https://developers.cloudflare.com/hyperdrive/examples/connect-to-postgres/postgres-drivers-and-libraries/node-postgres)
- [Hyperdrive ＋ Drizzle](https://developers.cloudflare.com/hyperdrive/examples/connect-to-postgres/postgres-drivers-and-libraries/drizzle-orm)
- [Workers 限制](https://developers.cloudflare.com/workers/platform/limits)
- [Workers 定價](https://developers.cloudflare.com/workers/platform/pricing/)
- [Containers 定價](https://developers.cloudflare.com/containers/pricing/)
- [Containers cron 範例](https://developers.cloudflare.com/containers/examples/cron)
- [OpenNext 快取（R2）](https://opennext.js.org/cloudflare/former-releases/0.6/caching)

---

_文件位置慣例見 `CLAUDE.md`；本文屬 `plan/`（發想脈絡），拍板後的決策入 `adr/`、可照做的細節入 `spec/`。_
