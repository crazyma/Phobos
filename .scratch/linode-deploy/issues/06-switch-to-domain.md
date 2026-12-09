# 06 — 換上正式網域

**What to build:** 網站改用正式網域，例如 `https://<網域>`：憑證有效、sitemap 和 Open Graph 都指向網域，用 IP 連進來的人會被轉到網域。這是網址寫進履歷之前的最後一步。

**Blocked by:** 02 — 網站以 `https://<IP>` 上線，顯示真實資料；05 — 一鍵更新部署；**以及 batu 買好網域**

**Status:** blocked — 等 batu 買網域（2026-12-09 決定：先開票，暫不實作）

## 已拍板的決策（2026-12-09，batu）

- 網域由 batu 之後自行申請，DNS **留在註冊商**，不搬到 Linode。
- 註冊商的建議（`.com` 用 Cloudflare Registrar，`.tw` 用 Gandi）只是參考，最終由 batu 決定。
- **如果網域在 Cloudflare 註冊、而且要開 Cloudflare proxy**，Caddy 的 HTTPS 設定要跟著調整。開不開 proxy 到時再決定。

## 驗收

- [ ] 在註冊商的 DNS 新增 A（以及 AAAA，如果 VM 有 IPv6）紀錄，指向 VM
- [ ] Caddy 的站名改成網域，並取得該網域的 Let's Encrypt 憑證；用 `https://<IP>` 連入會轉到網域
- [ ] `NEXT_PUBLIC_SITE_URL` 改成網域，並用 05 的指令重新 build；sitemap、robots、OG 都顯示網域
- [ ] 設定 VM 的 rDNS 指向網域（選做）
- [ ] runbook 補上本票的步驟；DEVLOG 回寫

## Comments
