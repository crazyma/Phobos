#!/usr/bin/env bash
# 一鍵更新部署（票 05；路徑改為 /srv/phobos 結構見票 02）。以部署帳號 abbc-deploy 執行，從 Mac：
#   ssh abbc-deploy@<IP> 'bash /srv/phobos/repo/deploy/deploy.sh'            # 部署 origin/main
#   ssh abbc-deploy@<IP> 'bash /srv/phobos/repo/deploy/deploy.sh <ref>'      # 部署指定 branch／commit
#   ssh abbc-deploy@<IP> 'bash /srv/phobos/repo/deploy/deploy.sh rollback'   # 切回上一版（不重跑 migration）
#
# 每次部署都匯出成一個新的 release 目錄，在那裡安裝相依、migration、build；全部成功
# 才把 current 原子地切過去並重啟網站。切換之前任何一步失敗，網站繼續由舊版服務。
# 重啟後若網站沒有以新版本回應，會自動切回舊版。
# 注意：migration 在 build 之前跑，build 失敗時 DB 已是新 schema——migration 要寫成
# 舊版程式也能用（先加欄位、下一版再刪），舊版才能安全地繼續服務。
set -euo pipefail

BASE=/srv/phobos
SRC=$BASE/repo                   # git checkout（HTTPS clone 的 public repo）
RELEASES=$BASE/releases
CURRENT=$BASE/current            # 網站與 ETL 的執行目錄（symlink）
SHARED=$BASE/shared              # .env 等秘密只放這裡
KEEP=3                           # 保留幾份 release（最新的 KEEP 份；目前與上一版永遠保留）
export PATH="$HOME/.local/bin:$PATH"

log() { printf '\n==> %s\n' "$*"; }

switch_to() {  # 原子地把 current 指到 $1
  ln -sfn "$1" "$CURRENT.new"
  mv -T "$CURRENT.new" "$CURRENT"
}

restart_web() { sudo -n /usr/bin/systemctl restart phobos-web.service; }

# 等網站回 200；有給版本時，另外要求 <meta name="phobos-build"> 等於該版本。
wait_for() {
  local want=$1 html got=""
  for _ in $(seq 1 30); do
    # 站台掛在 /phobos 子路徑（lib/base-path.ts），`/` 在 Next 會是 404。
    if html=$(curl -fsS --max-time 5 http://127.0.0.1:3000/phobos 2>/dev/null); then
      got=$(grep -o '<meta name="phobos-build" content="[^"]*"' <<<"$html" | sed 's/.*content="//;s/"$//' || true)
      if [[ -z "$want" || "$got" == "$want" ]]; then return 0; fi
    fi
    sleep 2
  done
  echo "網站沒有在 60 秒內以版本 ${want:-（任意）} 回應（最後看到：${got:-無回應}）" >&2
  return 1
}

sha_of() { cat "$1/.build-sha" 2>/dev/null || true; }

if [[ "${1:-}" == "rollback" ]]; then
  prev=$(cat "$RELEASES/.previous" 2>/dev/null || true)
  if [[ -z "$prev" || "$prev" != "$RELEASES"/* || ! -d "$prev" ]]; then
    echo "沒有可切回的上一版（$RELEASES/.previous 為空或目錄已不存在）。" >&2
    exit 1
  fi
  cur=$(readlink -f "$CURRENT")
  log "切回上一版：$prev"
  switch_to "$prev"
  echo "$cur" > "$RELEASES/.previous"
  restart_web
  wait_for "$(sha_of "$prev")"
  log "完成：網站由 $prev 服務"
  exit 0
fi

ref=${1:-origin/main}
log "取得最新程式碼"
git -C "$SRC" fetch -q origin
sha=$(git -C "$SRC" rev-parse --short=7 "$ref^{commit}")
# 第一次部署時 current 還不是 symlink，prev 必須為空。不能直接用 readlink -f：GNU 對不存在的路徑
# 也會印出路徑本身，會把 current 自己當成上一版。
if [[ -L "$CURRENT" ]]; then prev=$(readlink -f "$CURRENT"); else prev=""; fi
# release 目錄名：<YYYYMMDD-HHMMSS>-<短 sha>，時間為台灣時間
rel="$RELEASES/$(TZ=Asia/Taipei date +%Y%m%d-%H%M%S)-$sha"

switched=0
on_exit() {
  local rc=$?
  if [[ $rc -ne 0 && $switched -eq 0 ]]; then
    rm -rf "$rel"
    echo >&2
    if [[ -n "$prev" ]]; then
      echo "部署失敗（exit $rc）：沒有切換，網站仍由舊版服務（$prev）。" >&2
    else
      echo "部署失敗（exit $rc）：沒有切換；這是第一次部署，目前沒有任何已切換的版本。" >&2
    fi
  fi
}
trap on_exit EXIT

log "匯出 $ref（$sha）到 $rel"
mkdir -p "$rel"
git -C "$SRC" archive "$sha" | tar -x -C "$rel"
ln -s "$SHARED/.env" "$rel/.env"    # 網站（Next）與 ETL（config.py 讀 repo 根目錄的 .env）共用
echo "$sha" > "$rel/.build-sha"
cd "$rel"

log "安裝相依（依 lockfile，不升級）"
pnpm install --frozen-lockfile
(cd etl && uv sync --frozen)

log "migration"
pnpm db:migrate

log "build"
NEXT_PUBLIC_BUILD_SHA="$sha" pnpm build

log "切換並重啟網站"
echo "$prev" > "$RELEASES/.previous"
switch_to "$rel"
switched=1
if ! { restart_web && wait_for "$sha"; }; then
  if [[ -z "$prev" ]]; then
    echo "新版沒有正常啟動，而且這是第一次部署、沒有舊版可切回。current 仍指向 $rel，需要人工處理。" >&2
    exit 1
  fi
  echo "新版沒有正常啟動，切回舊版 $prev" >&2
  switch_to "$prev"
  restart_web || true
  wait_for "$(sha_of "$prev")" || true
  exit 1
fi

if [[ "$ref" == "origin/main" ]]; then
  # 讓 repo checkout 與線上版本一致（部署／備份腳本以它為準）
  git -C "$SRC" merge -q --ff-only origin/main
fi

log "清理舊 release（保留最新 $KEEP 份，以及目前與上一版）"
ls -1dt "$RELEASES"/*/ | tail -n +$((KEEP + 1)) | while read -r d; do
  d=${d%/}
  [[ "$d" == "$rel" || "$d" == "$prev" ]] && continue
  rm -rf "$d"
done

log "完成：網站版本 $sha（$rel）"
