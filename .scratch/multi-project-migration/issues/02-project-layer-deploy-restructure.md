# 02 — 專案層 deploy 結構改為 `/srv/phobos`（前置整理）

**What to build:** 把 Phobos 的部署設定縮減為只剩專案層：網站與 ETL 的服務定義、部署腳本、一次性腳本。伺服器層的設定（反向代理、雲端初始化、主機權限、資料庫備份）移除，因為已由 WebDevOps 接手。服務與部署路徑改用 `/srv/phobos` 結構，執行帳號改為共用的部署帳號；release 命名與規格一致；ETL 的鎖檔放到 shared 目錄。這是前置整理，本身不上線；實際驗證在 ticket 03。

**Blocked by:** None — can start immediately（可與 01 並行）。

**Status:** done（2026-12-14）

- [x] 伺服器層的設定與其對應的備份設定已從 repo 移除（反向代理、雲端初始化、主機設定、sudoers、資料庫備份與其 timer）
- [x] 網站與 ETL 的服務定義使用部署帳號，執行目錄與環境設定檔都指向 `/srv/phobos` 結構（`EnvironmentFile` 指向 shared 的 `.env`）
- [x] 部署腳本的所有路徑改為 `/srv/phobos` 結構，release 命名為台灣時間的 `<YYYYMMDD-HHMMSS>-<sha>`
- [x] ETL 鎖檔位於 shared 目錄，不在使用者家目錄
- [x] 所有改動在 repo 內可通過語法檢查與服務定義驗證 — 語法檢查通過（腳本 `bash -n`）；服務定義的 `systemd-analyze verify` 已於票 03 在 `abbc-web` 由 `install-web-unit.sh` 成功執行

**實作**（2026-12-14）：
- 刪除：`Caddyfile`、`cloud-init.yaml`、`provision.sh`、`host-setup.sh`、`install-redeploy.sh`、`install-backup-timer.sh`、`backup-db.sh`、`phobos-db-backup.{service,timer}`。
- 改寫：`deploy.sh`、`phobos-web.service`、`phobos-etl@.service`、`install-etl-timers.sh`（不再改群組）。
- 新增：`install-web-unit.sh`（安裝網站服務定義，供票 03 使用）。
- `deploy.sh` 順帶修正：第一次部署沒有舊版時，失敗路徑不再對空字串做切換，改為明確報錯；回滾前先檢查 `.previous` 是否有效。
- 注意：`docs/spec/spec-05-deployment.md` 仍引用已刪除的檔案與舊路徑，依票 04 更新。
