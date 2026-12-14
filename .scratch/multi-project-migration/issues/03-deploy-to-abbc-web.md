# 03 — 部署到 `abbc-web` 並上線（測試網址）

**What to build:** 在新機器上完成網站的第一次部署。batu 安裝網站與 ETL 的服務定義並重新載入；由部署腳本從 repo 建出 release、切換執行目錄、重啟網站。部署完成後，測試網址 `https://next.abbc-space.tw/phobos` 可正常回應，且線上的版本標記等於目前的 HEAD。資料庫此時可以是空的，資料由 WebDevOps W04 搬遷。

**Blocked by:**
- 01 — 新機器的資料庫角色與 `.env` 已建好
- 02 — 專案層部署結構已就緒

**Status:** ready-for-agent

- [ ] 服務定義已由 batu 安裝並通過驗證
- [ ] 部署腳本首次執行成功，release 與執行目錄都切換到新版
- [ ] `https://next.abbc-space.tw/phobos` 回應 200
- [ ] 線上版本標記等於目前 HEAD
- [ ] 網站能讀到環境設定檔中的資料庫設定（資料庫可為空）

**進度（2026-12-14）**
- 已 push `origin/main` 至 `928986d`（含票 01、02 的改動）。
- 已在 `abbc-web` 以 `abbc-deploy` clone repo 到 `/srv/phobos/repo`（HEAD `928986d`）。
- 尚未完成，等 batu 用 sudo 執行兩步（順序不能換）：
  1. `sudo bash /srv/phobos/repo/deploy/setup-db-and-env.sh`（票 01：建 DB 角色與資料庫、產生 `.env`）
  2. `sudo bash /srv/phobos/repo/deploy/install-web-unit.sh`（安裝並啟用網站服務定義）
- 之後才能跑 `deploy.sh`（以 `abbc-deploy` 身分，不需 sudo）。沒有 `.env` 時 migration 會失敗，部署會安全中止，不會切換。
