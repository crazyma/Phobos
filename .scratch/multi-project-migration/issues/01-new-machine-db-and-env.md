# 01 — 新機器建立 DB 角色與資料庫，產生 `.env`

**What to build:** 在新機器 `abbc-web` 上，用一次性腳本建好 Phobos 專屬的資料庫角色與資料庫，並產生網站與 ETL 共用的環境設定檔。秘密由腳本隨機產生，只寫進伺服器上的 shared 目錄，不輸出到畫面，也不進 repo。batu 以 sudo 執行腳本；腳本本身可重複執行而不破壞既有設定。

**Blocked by:** None — can start immediately（WebDevOps W03 已就緒：`/srv/phobos` 目錄、port 3000、Postgres 16 cluster 都已準備好）。

**Status:** done（2026-12-14）

- [x] 腳本在 `abbc-web` 執行成功，建立 Phobos 專屬角色與資料庫，角色不與其他專案共用 — batu 於 2026-12-14 以 sudo 執行（見票 03）；之後網站、W04 還原、ETL 皆以此角色連線運作
- [x] 產生的環境設定檔權限為只有擁有者可讀寫，且不在 repo 內（本機替身測試：600；腳本只寫 `/srv/phobos/shared/`）
- [x] 秘密為隨機產生；腳本不把密碼印到畫面或記錄（本機測試：輸出中找不到密碼）
- [x] 用產生的連線設定能以 Phobos 專屬角色連上資料庫（本機測試：`phobos_app` 連上 `phobos`，腳本內建連線驗證）
- [x] 重複執行腳本不會換掉已存在的密碼或資料（本機測試：第二次執行無任何變更）

**實作**：`deploy/setup-db-and-env.sh`（2026-12-14）。本機以暫存 Postgres 16 與替身路徑測試三種情境：全新執行、重複執行、角色存在但 `.env` 不存在（中止）。測試中發現並修正一個 bash 全形括號的變數名問題。
