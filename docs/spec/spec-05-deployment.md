# Spec 05 — 部署 runbook（abbc-web，多專案架構）

<!--badges: 機器=abbc-web（伺服器層由 WebDevOps 管理）; 網址=next.abbc-space.tw/phobos（測試）; 帳號=abbc-deploy; 上游=WebDevOps 部署規格 08（私有）-->

> 照著做就能把 Phobos 部署到 `abbc-web`、並維運它的步驟。伺服器層（Caddy、sudoers、`/srv` 目錄、Postgres cluster、備份）由 WebDevOps 負責，本文只寫**專案層**：Phobos 自己的 unit、部署腳本、一次性設定腳本。舊機器的做法已封存於 `archive/spec/spec-05-deployment.md`。
>
> ⚠️ **repo 是公開的**：IP、密碼、sudo 密碼、token 一律不寫進本文或 repo。SSH 一律用別名 `abbc-web`（設在 batu 本機 `~/.ssh/config`，`User abbc-deploy`），實際位址見 WebDevOps 文件。

---

## 0. 資源清單與分工

| 資源 | 位置／識別 | 誰負責 |
|---|---|---|
| 程式碼（git checkout） | `/srv/phobos/repo/`（HTTPS clone 公開 repo） | 專案（deploy 時 fetch） |
| 各次部署的 release | `/srv/phobos/releases/<YYYYMMDD-HHMMSS>-<sha>/`（台灣時間） | 專案（`deploy.sh`） |
| 線上版本 | `/srv/phobos/current` → 某個 release（原子切換） | 專案 |
| 秘密 | `/srv/phobos/shared/.env`（600，不進 repo、不進 release 產物） | 專案（`setup-db-and-env.sh`） |
| 網站服務 | `phobos-web.service`，聽 `127.0.0.1:3000`，以 `abbc-deploy` 執行 | 專案提供 unit，batu 安裝 |
| ETL 排程 | `phobos-etl-morning.timer`（09:00）、`phobos-etl-evening.timer`（17:30）→ `phobos-etl@.service` | 專案提供，batu 安裝（票 05） |
| 資料庫 | 角色 `phobos_app`、資料庫 `phobos`，Postgres 16，只聽本機 | 專案建立（`setup-db-and-env.sh`）；cluster 與備份由 WebDevOps |
| 反向代理 | Caddy：`/phobos`、`/phobos/*` → `127.0.0.1:3000`；服務沒跑時回 502 | WebDevOps |
| 免密碼 sudo | 只有 `systemctl restart phobos-web.service` 一條 | WebDevOps（sudoers） |
| 網域根目錄 `robots.txt` | 由主站提供；Phobos 只提供 `/phobos/robots.txt`、`/phobos/sitemap.xml` | WebDevOps（主站） |
| 正式網域 | `abbc-space.tw`、`www` 於 2026-12-15 15:12 切到 `abbc-web`（W06）；舊機器保留觀察數日後由 WebDevOps 刪除 | WebDevOps（W06） |

部署帳號 `abbc-deploy` 只用 SSH 金鑰登入；**部署本身不需要 sudo**。需要 sudo 的步驟（安裝 unit、建 DB）一律由 batu 在外部終端機執行。

---

## 1. 一次性設定（新機器）

前提（WebDevOps 已完成，W03）：`/srv/phobos/{repo,releases,shared}` 已建立（`shared/` 為 700）、port 3000 已登記、Caddy 路由與免密碼 sudo 已就緒、`abbc-deploy` 可直接 `journalctl -u phobos-web`、Postgres 16 cluster 已裝好。工具：`/usr/bin/node`（v24）、`/usr/bin/pnpm`（corepack）、`/home/abbc-deploy/.local/bin/uv`。

### 1.1 clone repo（不需 sudo）

```bash
ssh abbc-web 'git clone https://github.com/crazyma/Phobos.git /srv/phobos/repo'
```

### 1.2 建立 DB 角色與資料庫，產生 `.env`（batu 執行，輸入 sudo 密碼）

```bash
ssh -t abbc-web 'sudo bash /srv/phobos/repo/deploy/setup-db-and-env.sh [網站 origin]'
```

- 網站 origin 預設 `https://next.abbc-space.tw`（測試期間）。切正式網域（W06）時，見 §5。
- 密碼由腳本隨機產生，經 stdin 傳給 psql，只寫進 `shared/.env`（600，擁有者 `abbc-deploy`），不輸出到畫面。
- **可重複執行**：角色與 `.env` 都存在 → 什麼都不改（不換密碼、不動資料）；只有其中一個存在 → 中止，不覆蓋。
- 結尾會以新角色連線驗證。

### 1.3 安裝網站服務定義（batu 執行，輸入 sudo 密碼）

```bash
ssh -t abbc-web 'cd /srv/phobos/repo && git pull -q && sudo bash deploy/install-web-unit.sh'
```

安裝 `phobos-web.service`、`systemd-analyze verify`、`daemon-reload`、`enable`。**不 start**：網站由第一次部署的 `restart` 啟動。

---

## 2. 部署（每次更新）

從 Mac 執行，部署帳號不需 sudo：

```bash
ssh abbc-web 'bash /srv/phobos/repo/deploy/deploy.sh'              # 部署 origin/main（平常用這個）
ssh abbc-web 'bash /srv/phobos/repo/deploy/deploy.sh <ref>'        # 部署指定 branch／commit
ssh abbc-web 'bash /srv/phobos/repo/deploy/deploy.sh rollback'     # 切回上一版（§4）
```

> 注意：部署的是 `origin/main`，所以要改的程式先 push。部署腳本本身從 repo 目前的版本執行；若改了 `deploy.sh`，要先 `git pull` 再部署，見 §6 的紀錄。

### 2.1 流程

1. `git fetch` → 解析 ref 為短 sha（7 碼）。
2. 把該 commit 匯出到 `releases/<台灣時間>-<sha>/`；`.env` 以 symlink 指向 `shared/.env`（網站的 Next 與 ETL 的 `config.py` 都讀它）；寫入 `.build-sha`。
3. `pnpm install --frozen-lockfile`、`uv sync --frozen`（依 lockfile，不升級）。
4. `pnpm db:migrate`。
5. `NEXT_PUBLIC_BUILD_SHA=<sha> pnpm build`。
6. 原子切換 `current`（`ln -sfn` 到 `current.new`，再 `mv -T`）→ `sudo -n systemctl restart phobos-web.service` → 等 `http://127.0.0.1:3000/phobos` 回 200，且 `<meta name="phobos-build">` 等於新 sha（60 秒內）。
7. 若 origin/main 部署：repo checkout 以 fast-forward 對齊 origin/main。
8. 清理舊 release（見 §3）。

### 2.2 失敗行為

| 失敗點 | 結果 |
|---|---|
| 步驟 2–5 任一步（切換之前） | 刪除半成品 release，**不切換**，網站仍由舊版服務，指令非 0 結束 |
| 步驟 6：重啟後 60 秒內沒以新 sha 回應 | 自動切回舊版並重啟，指令非 0 結束 |
| 第一次部署就失敗 | 沒有舊版可切回；`current` 不會被切換（切換前失敗），或留在新版並明確報錯（切換後失敗） |

- **migration 在 build 之前跑**：build 失敗時 DB 已是新 schema，所以 migration 要寫成舊版程式也能用（先加欄位、下一版再刪）。`rollback` 不會倒回 migration。
- **Next 的 Google Fonts 在 build 時抓取**：偶發的暫時性失敗會讓部署在 build 階段中止（例如 `next/font/google` 的 Turbopack 錯誤）。這時線上不受影響，直接重跑部署即可（2026-12-14 第二次部署即如此，第三次成功）。長期的修正（改用本地字型）尚未決定。

---

## 3. release 保留與目錄

- 保留**最新 3 份**，並另外保留**上一版**（回滾目標）。目前與上一版永遠不刪。
- 與 WebDevOps 部署規格 `08` §0 一致（2026-12-14 該規格已改為「最新 3 份＋`current`＋上一版」，最多 5 份）。
- 目錄狀態檔：`releases/.previous`（記錄上一版的絕對路徑；第一次部署為空）。
- 執行中的 ETL 批次繼續用它啟動時的 release；新批次會自動用新的 `current/etl`。

---

## 4. 回滾

```bash
ssh abbc-web 'bash /srv/phobos/repo/deploy/deploy.sh rollback'
```

- 切回 `.previous`，重啟網站，等 200。**不重跑 build，不回滾 migration。**
- 再執行一次會切回來（`.previous` 會被更新為回滾前的版本）。
- 若 `.previous` 為空、或指向的目錄已不存在，回滾會直接報錯，不會切換。
- 回滾後的版本如果不是 HEAD，之後的 `deploy.sh`（不帶參數）會把 HEAD 重新部署上去。

---

## 5. 網域與 Origin

- 站台掛在 `/phobos`（Next `basePath`，常數在 `lib/base-path.ts`）。手寫的絕對網址一律走 `siteUrl()`。
- `NEXT_PUBLIC_SITE_URL` 只放 origin（不含 `/phobos`），且**在 build 時寫死**。改了要重新部署（重新 build）。
- **現況（2026-12-15 起）**：`NEXT_PUBLIC_SITE_URL=https://abbc-space.tw`，正式網域由 `abbc-web` 服務。`https://next.abbc-space.tw/phobos` 仍可連到同一個網站（測試入口），但頁面裡的 og:url、sitemap 等寫的是正式網域。
- 改 origin 的步驟：(1) 備份 `shared/.env`（`cp -p`，權限保持 600）；(2) 只改 `NEXT_PUBLIC_SITE_URL` 那一行，不印出其他值；(3) 執行 `deploy.sh` 重新 build；(4) 驗證 `phobos-build`、og:url、`/phobos/sitemap.xml`、`/phobos/robots.txt`。
- 網域根目錄的 `robots.txt` 由主站提供；Phobos 只提供 `/phobos/robots.txt` 與 `/phobos/sitemap.xml`。
- **資料還原後必須重新部署**：頁面是 ISR，預先產生的內容是 build 當下的資料，不重新 build 會停在舊內容最長 30 分鐘。
- canonical：每個公開頁面都輸出絕對網址的 `<link rel="canonical">`（含 `/phobos` 前綴），由 `canonicalAlternates()`（`lib/seo/open-graph.ts`）產生。2026-12-15 補上，部署 `75c2083`。

---

## 6. 驗證紀錄

### 6.1 2026-12-14（P1，票 03、04）

| 項目 | 結果 |
|---|---|
| 第一次部署 | `8196ccc` 成功；`https://next.abbc-space.tw/phobos` 回 200，`phobos-build` = `8196ccc` |
| build 失敗不切換 | 第二次部署（`5d1a43f`）於 build 階段失敗（Google Fonts，見 §2.2）。腳本回報「沒有切換，網站仍由舊版服務」，`current` 未變，失敗的 release 已刪除 |
| 第一次部署的 `.previous` | 發現 bug：`readlink -f` 對不存在的路徑仍印出路徑，導致 `.previous` 被寫成 `current` 自己。已修正（`deploy.sh` 只在 `current` 為 symlink 時讀取上一版），並清空 VM 上錯誤的值 |
| 第三次部署 | `5d1a43f` 成功；`current` 指向它，`.previous` 指向 `8196ccc`；`phobos-build` = HEAD |
| 回滾實測 | `rollback` 切回 `8196ccc`（線上標記與 build 一致、網址 200）；再 `rollback` 切回 `5d1a43f`（同樣驗證）。來回兩次皆通過 |
| 保留份數 | 以 `deploy.sh` 的清理程式碼在暫存目錄測試：6 份、`rel`＝最新、`prev`＝較舊的一份 → 留下最新 3 份加上 `prev`，刪除其餘兩份 |
| 服務 | `phobos-web` active；`systemctl is-enabled` 為 enabled |

### 6.2 2026-12-14～15（P2，票 05、06）

| 項目 | 結果 |
|---|---|
| ETL timer 安裝 | batu 執行 `install-etl-timers.sh`；morning／evening 兩支 timer enabled＋active |
| 手動執行 | 2026-12-14 19:26，`sync_run #16` manual `success`，經 flock、以 `abbc-deploy` 執行 |
| 第一次自動執行 | 2026-12-15 09:00 morning，`sync_run #17` `success`，約 1 分 46 秒；warning 與既往相同 |

### 6.3 2026-12-15（W06，正式網域）

| 項目 | 結果 |
|---|---|
| 改 origin 與重新部署 | 備份 `.env` → 改 `NEXT_PUBLIC_SITE_URL` → `deploy.sh` 部署 `32f471f`（`.previous` = `86e1016`），在 DNS 切換之前完成 |
| 部署後驗證（`next.abbc-space.tw/phobos`） | 200；`phobos-build` = `32f471f`；og:url、sitemap（32 筆）、robots 皆為正式網域 |
| DNS 切換 | 2026-12-15 15:12（WebDevOps）；`abbc-space.tw/phobos`、`/phobos/players`、`/phobos/sitemap.xml`、`/phobos/robots.txt` 皆 200，`phobos-build` = `32f471f` |
| 切換後第一次自動 ETL | 2026-12-15 17:30 evening，`sync_run #18` `success`（約 51 秒）；warning 與既往相同，對帳 mismatch 2 筆（656413、691907，與 12-08 相同），詳見 DEVLOG |

---

## 7. 已知限制

- Build 時抓 Google Fonts 偶發失敗，沒有重試機制；重跑部署即可。

---

## 8. 手動維護（補錄 manual event 等）

過渡期（W06 前）規定只在舊機器加 manual event；**2026-12-15 起 manual event 加在新機器**。在 `abbc-web` 上跑 ETL 的維護指令時，用和排程相同的 flock 鎖，避免與批次重疊：

```bash
ssh abbc-web 'cd /srv/phobos/current/etl && flock -w 600 /srv/phobos/shared/phobos-etl.lock \
  /home/abbc-deploy/.local/bin/uv run --frozen etl add-event \
  --player-id N --type T --date YYYY-MM-DD [--to-team-id N] [--from-team-id N] \
  [--il-detail il_10] [--description "..."] [--announced YYYY-MM-DD]'
```

- 其他子指令（`resync`、`reproject`、`backfill`、`prune-raw`）用法相同，只換掉 `add-event` 與參數。
- 指令說明見 `spec-03-etl-pipeline.md` §7；新增事件後會自動 reproject。
- 補錄後，網站最長 30 分鐘內反映（ISR）。

---

_文件位置慣例見 `CLAUDE.md`；本文屬 `spec/`（照著能建）。舊機器的版本已封存於 `archive/spec/spec-05-deployment.md`。_
