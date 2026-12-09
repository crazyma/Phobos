# 04 — 備份與還原演練

**What to build:** DB 每天自動備份，而且**實際還原過一次、證明備份能用**。機器整台壞掉時，有清楚的復原路徑：用 Linode Backups 還原整台機器，或者用 `pg_dump` 還原資料庫，最後手段則是從零重建（migrate ＋ seed ＋ ETL 全量同步 ＋ 補錄 #6153）。

**Blocked by:** 02 — 網站以 `https://<IP>` 上線，顯示真實資料

**Status:** ready-for-agent

## 已拍板的決策

- **DB 自架**（2026-12-09，batu），所以備份要自己處理。
- Linode Backups 已在 01 票啟用（US$2.5／月），它是整台機器的快照，會包含 VM 上的 `pg_dump` 檔，等於備份檔也存在 VM 以外的地方。
- **本票不使用 Object Storage**：它的價格還沒查證，目前的兩層備份已經足夠。

## 驗收

- [ ] 每天自動執行 `pg_dump`，時間避開 ETL（09:00、17:30）與自動重開（04:00）；保留最近 14 天，舊的自動刪除
- [ ] 確認 Linode Backups 已經至少產生一份備份
- [ ] **還原演練**：把最新一份 dump 還原到暫存資料庫，各表筆數與正式庫一致；演練完刪掉暫存資料庫
- [ ] runbook 寫入三條復原路徑（Linode Backups／`pg_dump`／從零重建），每條都有可以照著做的步驟
- [ ] DEVLOG 回寫

## Comments
