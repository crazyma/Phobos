# 02 — 網站以 `https://<IP>` 上線，顯示真實資料

**What to build:** 訪客用瀏覽器打開 `https://<IP>`，**沒有任何憑證警告**，看到的首頁、名冊、球員頁與名詞頁，資料都和本機開發環境一致。VM 重開機後，網站會自己恢復。這是第一條打通「資料庫 → 網站 → HTTPS」的完整路徑，也最早驗證整個部署中最沒把握的一環：Let's Encrypt 的 IP 憑證。

**Blocked by:** 01 — 開一台能登入、已加固的 VM

**Status:** done（2026-12-09）

## 已拍板的決策（2026-12-09，batu）

- **DB 自架**：Postgres 16 與網站、ETL 放在同一台 VM，**只聽 localhost**。
- **先不買網域**：用 **IP ＋ HTTPS** 上線（Let's Encrypt 從 2026-01-15 起正式提供 IP 憑證，效期 6 天、只能用短效期 profile）。網域由 06 票處理。
- 本票不拆：資料就緒與網站上線分開的話，兩者都無法單獨驗證。

## 實作注意

- **`NEXT_PUBLIC_SITE_URL` 在 build 時就會寫死**，沒設定會退回預設的 `https://phobos.tw`，sitemap、robots、Open Graph 都會指向不存在的網域。**build 前要先設成 `https://<IP>`**。
- **初次灌資料的順序有相依性**：球隊資料由 ETL 建立，seed 只負責補中文隊名。順序必須是：migrate → seed → ETL `evening` → 再 seed 一次 → ETL `morning`。
- **補錄 manual event #6153**：它是 DB 中唯一無法從上游重抓的資料。欄位見 DEVLOG 2026-08-13 的 `sign-minor-league-projection` 條目，用 ETL CLI 的 `add-event` 補錄。
- 本機開發用的 `docker-compose.yml` 帳密（`phobos/phobos`）、對外開放的 5432 port **不能**直接搬上正式環境。
- repo 是公開的，可以直接用 HTTPS clone。正式環境的 `.env` **不進版控**。
- **IP 憑證申請不到時**（Caddy 版本、短效期 profile、IPv6 等問題）：**回報 batu，不要自行改用其他做法**。備案包括 sslip.io 之類的主機名，但它們的憑證申請次數上限未查證。

## 驗收

- [x] Postgres 16 只監聽 `127.0.0.1`／`::1`；網站與 ETL 使用專屬帳號和強密碼（不沿用開發環境的帳密）
- [x] VM 上的正式 `.env` 設好 `DATABASE_URL` 和 `NEXT_PUBLIC_SITE_URL=https://<IP>`；不在 repo 裡
- [x] 依上述順序灌好資料，並補錄 #6153；`evening` 對帳**沒有 reconciliation 警告**——**例外**：有 2 筆 mismatch（費爾柴德 656413、鄭宗哲 691907），與本機 2026-12-08 批次完全相同，當天已判定為上游名單快照落差、刻意不補 manual event（見 DEVLOG 2026-12-08），非部署問題
- [x] 資料與本機一致：5 名球員、30 支大聯盟中文隊名、`transaction_events` 的 statsapi 筆數 ≥ 261、manual 1 筆；各球員的投影結果與本機相同
- [x] 網站由 systemd 以非 root 身分常駐：掛掉會自動重啟、開機會自動啟動
- [x] Caddy 反向代理到網站；取得 Let's Encrypt IP 憑證且設定自動續期；HTTP 會轉到 HTTPS
- [x] 瀏覽器打開 `https://<IP>` 沒有警告；`/`、`/players`、一個球員頁、`/glossary`、一則名詞頁都正常顯示
- [x] sitemap、robots、OG 的網址都是 `https://<IP>`，不是 `phobos.tw`
- [x] 重開 VM 之後，網站和 HTTPS 自動恢復
- [x] runbook 補上本票的步驟；DEVLOG 回寫，並記下「上線後一週內確認憑證至少自動續期過一次」作為追蹤項

## Comments

- 2026-12-09：完成。Let's Encrypt IP 憑證一次就申請成功（Caddy 2.11.9，shortlived profile）。需要 root 的步驟收在 `deploy/host-setup.sh`，由 batu 輸入 sudo 密碼執行；DB 密碼只在 VM 的 `.env`。實測結果見 `docs/archive/archive/spec/spec-05-deployment.md` §2.5。補錄的 manual event 在新庫是 #523（本機 #6153）。
- 2026-12-09（更正）：結案時只比對了事件、投影與隊名，漏了逐場資料——VM 沒跑一次性 `etl backfill`，逐場只有 334／71 筆（本機 1623／294）。開始票 03 前發現並補跑，之後 10 張表逐欄比對無缺列；runbook §2.3 已補上這一步。
