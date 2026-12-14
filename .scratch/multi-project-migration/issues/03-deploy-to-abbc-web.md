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
