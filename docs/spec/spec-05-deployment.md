# Spec 05 — 部署 runbook（Linode）

<!--badges: 平台=Linode（Akamai Cloud）; 區域=jp-tyo-3; OS=Ubuntu 26.04; 上游=adr 部署、plan/linode-cli-->

> 照著做就能把 Phobos 部署到 Linode、並維運它的步驟。決策理由見 `adr/decisions.md` §2 與 `plan/deploy-platforms-comparison-2026-12-09.md`；linode-cli 的用法見 `plan/linode-cli-2026-12-09.md`。實作票在 `.scratch/linode-deploy/issues/`，每張票完成時把自己的段落補進本文。
>
> ⚠️ **repo 是公開的**：IP、root 密碼、sudo 密碼、token **一律不寫進本文或 repo**，以 `<IP>` 等佔位符代替。

---

## 0. 資源清單

| 資源 | 識別 | 備註 |
|---|---|---|
| SSH key | `batu-mac`（id 693416） | 本機 `~/.ssh/id_ed25519.pub` |
| Cloud Firewall | `phobos-fw`（id 234227907） | 入站預設 DROP，只允許 TCP 22／80／443（IPv4＋IPv6）；出站 ACCEPT |
| VM | `phobos-web`（id 113039340） | `jp-tyo-3`／`g6-standard-1`／`linode/ubuntu26.04`／swap 2 GB／Backups 啟用／tag `phobos` |
| 部署帳號 | `phobos` | 只能用金鑰 SSH；sudo 要輸入密碼 |

秘密的存放位置：root 密碼、`phobos` 的 sudo 密碼都存在 batu 的密碼管理器；linode-cli token 存在 `~/.config/linode-cli`。

查 IP：`linode-cli linodes view 113039340 --format ipv4 --text --no-headers`

---

## 1. 建立 VM 與加固（票 01）

基礎設施檔案：

- `deploy/cloud-init.yaml`：開機時的安全基線（部署帳號、SSH 加固、時區 `Asia/Taipei`、自動安全更新與 04:00 自動重開）。
- `deploy/provision.sh`：套件安裝（Postgres 16／Node 24＋corepack／Caddy／uv），可重複執行。

### 1.1 一次性：SSH key 與防火牆

```bash
linode-cli sshkeys create --label batu-mac --ssh_key "$(cat ~/.ssh/id_ed25519.pub)"

linode-cli firewalls create --label phobos-fw \
  --rules.inbound_policy DROP --rules.outbound_policy ACCEPT \
  --rules.inbound '[{"label":"ssh","action":"ACCEPT","protocol":"TCP","ports":"22","addresses":{"ipv4":["0.0.0.0/0"],"ipv6":["::/0"]}},{"label":"web","action":"ACCEPT","protocol":"TCP","ports":"80,443","addresses":{"ipv4":["0.0.0.0/0"],"ipv6":["::/0"]}}]'
```

### 1.2 建立 VM

```bash
# 公鑰的註解含個人資訊，所以在本機代入，不寫進 repo
sed "s|__SSH_PUBKEY__|$(cat ~/.ssh/id_ed25519.pub)|" deploy/cloud-init.yaml > /tmp/user-data.yaml

# root 密碼：隨機產生到權限 600 的檔案，建立後存進密碼管理器、刪除檔案
umask 077; openssl rand -base64 33 | tr -d '\n' > /tmp/root_pass.txt

linode-cli linodes create --no-defaults \
  --label phobos-web --region jp-tyo-3 --type g6-standard-1 \
  --image linode/ubuntu26.04 \
  --root_pass "$(cat /tmp/root_pass.txt)" \
  --swap_size 2048 \
  --firewall_id <FIREWALL_ID> \
  --backups_enabled true \
  --metadata.user_data "$(base64 -i /tmp/user-data.yaml | tr -d '\n')" \
  --tags phobos
```

### 1.3 安裝套件與鎖定 sudo

```bash
scp deploy/provision.sh phobos@<IP>:
ssh phobos@<IP> 'bash provision.sh'

# batu 在自己的終端機執行（互動輸入密碼，密碼不經過任何人）
ssh -t phobos@<IP> 'sudo passwd phobos'

ssh phobos@<IP> 'bash provision.sh lock-sudo'
```

### 1.4 驗證

（票 01 完成時補上實測結果）

### 1.5 被鎖在外面時

用 Linode 的 **Lish 網頁主控台**（Cloud Manager → phobos-web → Launch LISH Console），以 root 和密碼管理器裡的 root 密碼登入。Lish 不經過 SSH，所以 sshd 設定錯誤時也能進去。

---

_文件位置慣例見 `CLAUDE.md`；本文屬 `spec/`（照著能建）。_
