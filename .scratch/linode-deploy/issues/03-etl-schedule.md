# 03 — 資料每天自動更新（ETL 排程）

**What to build:** 不需要任何人手動操作，網站資料每天自動更新兩次：台灣時間 09:00 跑 `morning`（結算），17:30 跑 `evening`（前瞻與掃尾）。批次失敗時有地方查得到原因；VM 剛好關機而錯過的批次，開機後會補跑。

**Blocked by:** 02 — 網站以 `https://<IP>` 上線，顯示真實資料

**Status:** in-progress（設定完成，等 2026-12-10 兩次排程的實際觀察）

## 已拍板的決策

- 排程時間依 spec-03 §2（morning 09:00、evening 17:30，台灣時間）；上線後依實際結算延遲微調，是 spec-03 既有的待辦。
- 依 ADR §7，使用「兩支獨立的 systemd timer」，**不用**常駐的排程服務。
- 01 票已把系統時區設為 `Asia/Taipei`；04:00 的自動重開與這兩個時間不衝突。

## 驗收

- [x] 兩個 timer 以非 root 的部署帳號執行，時間符合上述排程
- [x] 錯過的排程在開機後會補跑；前一次批次還沒跑完時，不會再啟動同一個批次
- [x] 批次輸出進 journal，查得到每次的執行紀錄；失敗會反映在 `sync_runs` 的 status
- [ ] 實際觀察**接下來的兩次排程**（一次 morning、一次 evening）都在 `sync_runs` 留下 `success`；網站在 ISR 週期（30 分鐘）內反映新資料
- [x] 跑過幾次之後，確認 ETL 在磁碟上的快取不會無限成長；會成長的話回報 batu——**已回報並修正（2026-12-09）**：TTL（6 小時）原本只在讀取時判斷、過期檔從不刪除（本機已累積 135 MB／1084 檔，全部過期）。batu 選方案 1：`FileCache.prune()` 在每批收尾刪掉過期檔（commit 4408f98），VM 實測過期檔被刪、批次 success
- [x] runbook 補上本票的步驟（包含手動觸發一次批次、查看紀錄的方法）；DEVLOG 回寫

## Comments

- 2026-12-09：unit 與 timer 安裝完成並預先驗證（見 `docs/archive/archive/spec/spec-05-deployment.md` §3.4）。「錯過補跑」依 `Persistent=true` 的設計，未實際關機錯過一次來測。
