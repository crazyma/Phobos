# 05 — 一鍵更新部署

**What to build:** 程式改好並推上 main 之後，只要執行**一個指令**，就能讓網站換成新版：拉取最新程式、安裝相依套件、跑 migration、build、重啟網站，並同步 ETL 的相依套件。**任何一步失敗，舊版都會繼續服務**，網站不會因為部署失敗而掛掉。

**Blocked by:** 02 — 網站以 `https://<IP>` 上線，顯示真實資料

**Status:** done（2026-12-10）

## 已拍板的決策

- **sudo 採 A**（2026-12-09，batu）：平常 sudo 要輸入密碼。本票**只把「重啟網站服務」這一個動作**開放為免密碼，不能放寬到其他指令。

## 實作注意

- **先 build、成功後才切換或重啟**，否則 build 失敗時網站會停擺。
- **migration 失敗就停止**，不要重啟網站。
- 相依套件依 lockfile 安裝，不要在部署時順便升級版本。
- `NEXT_PUBLIC_SITE_URL` 在 build 時寫死。06 票換網域時會用本票重新 build。

## 驗收

- [x] 一個指令（從 Mac 透過 SSH 執行，或在 VM 上執行，二選一並寫進 runbook）完成上述整個流程
- [x] 推一個小改動到 main，執行指令後，站上看得到這個改動
- [x] **故意讓 build 失敗**：舊版繼續正常服務，指令回報失敗
- [x] 免密碼 sudo 只涵蓋「重啟網站服務」；其他 sudo 動作仍然要求密碼
- [x] runbook 補上本票的步驟；DEVLOG 回寫

## Comments

- 2026-12-10：完成。選「從 Mac 透過 SSH 執行」：`ssh phobos@<IP> 'bash ~/phobos/deploy/deploy.sh'`。每次部署 build 在獨立的 release 目錄，成功才原子切換 `~/current`，所以 build 失敗完全不碰線上；重啟後以 `<meta name="phobos-build">` 確認新版在服務，否則自動切回。驗收用的小改動就是這個 meta（`00c0a62`）。sudoers 只開放 `/usr/bin/systemctl restart phobos-web.service`。實測見 `docs/archive/archive/spec/spec-05-deployment.md` §5.3。
