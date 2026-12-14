# 03 — 部署到 `abbc-web` 並上線（測試網址）

**What to build:** 在新機器上完成網站的第一次部署。batu 安裝網站與 ETL 的服務定義並重新載入；由部署腳本從 repo 建出 release、切換執行目錄、重啟網站。部署完成後，測試網址 `https://next.abbc-space.tw/phobos` 可正常回應，且線上的版本標記等於目前的 HEAD。資料庫此時可以是空的，資料由 WebDevOps W04 搬遷。

**Blocked by:**
- 01 — 新機器的資料庫角色與 `.env` 已建好
- 02 — 專案層部署結構已就緒

**Status:** done（2026-12-14）

- [x] 服務定義已由 batu 安裝並通過驗證（`install-web-unit.sh` 含 `systemd-analyze verify` 已成功；`phobos-web` enabled）
- [x] 部署腳本首次執行成功，release 與執行目錄都切換到新版（第一次 `8196ccc`；第三次 `5d1a43f`，目前 current）
- [x] `https://next.abbc-space.tw/phobos` 回應 200
- [x] 線上版本標記等於目前 HEAD（`phobos-build` = `5d1a43f` = HEAD）
- [x] 網站能讀到環境設定檔中的資料庫設定（DB 連線驗證通過；部署時的 migration 已對 `phobos` 庫成功執行）

**進度（2026-12-14）**
- 已 push `origin/main` 至 `928986d`（含票 01、02 的改動）。
- 已在 `abbc-web` 以 `abbc-deploy` clone repo 到 `/srv/phobos/repo`（HEAD `928986d`）。
- 尚未完成，等 batu 用 sudo 執行兩步（順序不能換）：
  1. `sudo bash /srv/phobos/repo/deploy/setup-db-and-env.sh`（票 01：建 DB 角色與資料庫、產生 `.env`）
  2. `sudo bash /srv/phobos/repo/deploy/install-web-unit.sh`（安裝並啟用網站服務定義）
- 之後才能跑 `deploy.sh`（以 `abbc-deploy` 身分，不需 sudo）。沒有 `.env` 時 migration 會失敗，部署會安全中止，不會切換。
- 2026-12-14 batu 已跑完兩個 sudo 步驟（DB 角色、`.env` 600、`phobos-web` 已 enable，DB 連線驗證通過）。
- 第一次部署：origin/main `8196ccc` 上線，`https://next.abbc-space.tw/phobos` 回 200，`phobos-build` = `8196ccc`。
- 第一次部署時發現 `deploy.sh` 的 bug：`.previous` 被寫成 `/srv/phobos/current`（GNU `readlink -f` 對不存在的路徑仍會印出）。已修正（`5d1a43f`），VM 上的 `.previous` 已清為空（第一次部署沒有上一版）。
- 第二次部署（`5d1a43f`）失敗於 build：`next/font/google` 在 Turbopack 階段抓 Google Fonts 失敗。線上沒有切換（仍是 `8196ccc`）。兩次部署之間 app 程式碼沒有差異（只有 `deploy/deploy.sh` 改了），且從 VM 測試 Google Fonts 已可連線，判定為暫時性失敗。
- 第三次部署（`5d1a43f`）成功。`current` 指向 `5d1a43f`，`.previous` 正確記錄為上一版 `8196ccc`，`phobos-build` = HEAD。
- 注意：第二次部署失敗時，失敗的 release 目錄已被腳本清除，`releases/` 只剩 `8196ccc` 與 `5d1a43f`。
- 待追蹤：Google Fonts 在 build 時抓取偶發失敗，會讓部署不穩。是否改成 build 時使用本地字型，列為後續議題。
