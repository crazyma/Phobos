# 05 — ETL 排程安裝到 `abbc-web` 並手動跑一次寫入

**What to build:** 在新機器上安裝並啟用 ETL 的早晚兩支排程，並手動觸發一次批次，確認能成功寫入資料。batu 以 sudo 完成安裝。排程啟用後，排程器能顯示下一次執行時間。

**Blocked by:**
- 03 — 網站與服務定義已在新機器上就緒
- 外部依賴：WebDevOps W04（資料已搬到新機器）。W04 不在本 tracker 內，必須先完成才能開始這一票。

**Status:** done（2026-12-14）

- [x] 早晚兩支排程已由 batu 安裝並啟用（2026-12-14 20:xx，`install-etl-timers.sh` 完成，兩支 timer enabled＋active）
- [x] 手動觸發一次批次，執行成功並寫入資料（2026-12-14 19:26，`sync_runs #16` manual `success`，`EXIT=0`；以 `abbc-deploy` 直接執行，經 flock）
- [x] 排程器列表中能看到兩支排程的下一次執行時間：`2026-12-15 09:00`（morning，`phobos-etl@morning.service`）、`2026-12-15 17:30`（evening）。注意：今天 17:30 已過，第一次自動執行是 12-15 09:00
- [x] 鎖檔位於 shared 目錄，同時間不會有兩個批次同時執行（手動執行經 `/srv/phobos/shared/phobos-etl.lock`；unit 檔已指向同一路徑）

**手動執行的觀察**：警告與 DEVLOG 2026-12-08 已知的對帳落差相同（`656413`、`691907`，上游快照落差）；另有 transactions 16 筆隊伍參照不在 teams（非 ingest sportId），被清成 null。兩者都是既有行為，不是新機器造成的。
