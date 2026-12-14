# 01 — 開一台能登入、已加固的 VM

**What to build:** 在 Linode 東京 3 區開一台 VM，讓 batu 能用自己的 SSH 金鑰、以部署用帳號登入，而且這台機器從開機起就是加固的狀態：只收金鑰、禁止 root、只開 22／80／443、會自動套用安全更新。後續票需要的執行環境也一次備齊：Node、pnpm、uv、Postgres 16、Caddy。做完這張，就有一台「可以登入、還沒有網站」的機器。

**Blocked by:** None — can start immediately.

**Status:** done（2026-12-09）

## 已拍板的決策（2026-12-09，batu）

- **規格**：區域 `jp-tyo-3`、方案 `g6-standard-1`（2 GB）、image `linode/ubuntu26.04`，啟用 Linode Backups。月費 US$14.5。
- **SSH 對所有來源開放**，靠下面幾層防護，不限制來源 IP（家用 IP 會變）：
  - 只收金鑰，**關閉密碼登入**；
  - **禁止 root 登入**；
  - 依賴 OpenSSH 內建的 `PerSourcePenalties`（9.8 版起），不另裝 fail2ban；
  - 自動安全更新，必要時自動重開機。
- **sudo 採 A**：部署帳號**要輸入密碼才能 sudo**。這組密碼只用在 sudo，不能用來 SSH 登入。少數自動化動作的免密碼例外，由 05 票個別開放。
- **repo 是公開的**：IP、root 密碼、sudo 密碼、token **一律不進 repo**（包括 DEVLOG 和 runbook），文件中改用 `<IP>` 之類的佔位符。

## 實作注意

- 指令依 `docs/plan/linode-cli-2026-12-09.md` §6，一律加 `--no-defaults`；`--root_pass` 不帶值，改成提示輸入，避免密碼留在 shell history。
- **⚠️ 執行 `linodes create` 會開始計費**，執行前要再取得 batu 同意。
- **Ubuntu 26.04 官方套件庫的 Postgres 預設版本可能不是 16**，需要時改用 PGDG 套件庫。本機開發用的是 16，正式環境要與它一致。
- **Caddy 必須是支援 Let's Encrypt IP 憑證的新版**（02 票會用到）。用 Caddy 官方套件庫，不要用發行版內附、可能過舊的版本。
- 系統時區設為 `Asia/Taipei`，自動重開時間和 ETL 排程就都能用台灣時間表示。
- 開機設定（cloud-init）等基礎設施檔案納入版控，但裡面不能有任何秘密。

## 驗收

- [x] SSH 公鑰已上傳到 Linode profile
- [x] Cloud Firewall 預設拒絕所有入站流量，只允許 TCP 22／80／443（IPv4 與 IPv6），並已掛到 VM 上
- [x] VM 規格符合上述決策、Backups 已啟用；root 密碼存在 batu 的密碼管理器，不在 repo 也不在 shell history
- [x] 能以部署帳號用金鑰 SSH 登入；**root 登入被拒**；**只用密碼的登入被拒**（例如強制關閉金鑰認證來測試）
- [x] 部署帳號執行 sudo 時要求輸入密碼
- [x] 系統時區是 `Asia/Taipei`；自動安全更新已啟用，需要時在 **04:00** 自動重開機（避開 ETL 的 09:00 和 17:30）
- [x] 確認 sshd 版本 ≥ 9.8，且 `PerSourcePenalties` 有生效；不符合就回報 batu，不要自行改用其他方案
- [x] swap 已設定
- [x] 版本正確：Node 24.x、pnpm 11.x（依 `packageManager`）、uv、Postgres 16、Caddy（確認支援 IP 憑證）
- [x] 從外部掃描 port，只有 22／80／443 有回應
- [x] 新建部署 runbook（`docs/spec/` 新的一份 spec），寫入本票的步驟與資源 ID（IP 用佔位符）
- [x] DEVLOG 回寫

## Comments

- 2026-12-09：完成。實測結果見 `docs/archive/archive/spec/spec-05-deployment.md` §1.4。sudo 免密碼檔的刪除由 `lock-sudo` 回報成功判定，直接確認需 sudo 密碼。
