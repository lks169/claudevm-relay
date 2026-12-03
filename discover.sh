#!/usr/bin/env bash
# v2：在 GitHub 美国 runner 上自动发现 Claude Desktop VM bundle 下载地址
# 改进：真实版本号试 vm_hash；asar 清单上下文全量打印；vhdx/img 两种变体都探测
set -uo pipefail
BASE=https://downloads.claude.ai
: > resolved_urls.txt
log(){ echo "[discover] $*" >&2; }

# ---- 0) 从 APT 索引拿官方 deb 与版本号 ----
IDX=$(curl -s --max-time 20 "$BASE/claude-desktop/apt/stable/dists/stable/main/binary-amd64/Packages" || true)
DEB=$(echo "$IDX" | grep -aoE 'https?://[^[:space:]]+\.deb' | head -1)
[ -z "$DEB" ] && DEB=$(echo "$IDX" | grep -aoE 'pool/[^[:space:]]+amd64\.deb' | head -1 | sed "s#^#$BASE/claude-desktop/apt/stable/#")
VER=""
[ -n "$DEB" ] && VER=$(basename "$DEB" | grep -aoE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)
log "deb = ${DEB:-未找到}  版本 = ${VER:-未知}"

# ---- 1) 用真实版本号试 vm_hash ----
HASH=""
if [ -n "$VER" ]; then
  for t in "win32/x64/$VER" "win32/$VER" "windows/x64/$VER" "windows/$VER" "darwin/universal/$VER"; do
    u="$BASE/releases/$t/vm_hash"
    code=$(curl -s -o /tmp/vh -w '%{http_code}' --max-time 20 "$u" || echo 000)
    log "vm_hash $u -> $code $( [ "$code" = 200 ] && head -c 60 /tmp/vh )"
    if [ "$code" = 200 ]; then
      H=$(grep -aoE '[0-9a-f]{40}' /tmp/vh | head -1)
      [ -n "$H" ] && { HASH=$H; log "vm_hash 命中: $H ($u)"; break; }
    fi
  done
fi

# ---- 2) deb-asar：打印清单对象上下文 + 逐候选探测（vhdx 和 img 两种）----
if [ -z "$HASH" ]; then
  log "vm_hash 未命中，走 deb-asar"
  if [ -n "$DEB" ]; then
    curl -fsSL --retry 3 --max-time 300 -o /tmp/app.deb "$DEB" || log "deb 下载失败"
    if [ -s /tmp/app.deb ]; then
      mkdir -p /tmp/debx && cd /tmp/debx || exit 1
      ar x /tmp/app.deb && tar -xf data.tar.* 2>/dev/null
      ASAR=$(find . -name app.asar | head -1)
      log "asar = ${ASAR:-未找到}"
      if [ -n "$ASAR" ]; then
        # 把 win32 / vhdx / 文件名数组 / sha 字段的上下文整段打出来（人在日志里直接读）
        for pat in 'win32.{0,20}x64' 'rootfs\.vhdx' 'NAME=\[' 'sessiondata' 'vmlinuz'; do
          log "--- ctx [$pat] ---"
          grep -aoE ".{0,100}${pat}.{0,240}" "$ASAR" | head -5 | while IFS= read -r l; do log "CTX: $l"; done
        done
        mapfile -t CANDS < <(grep -aoE '[0-9a-f]{40}' "$ASAR" | sort -u | head -200)
        for h in "${CANDS[@]}"; do
          HIT=""
          for f in rootfs.vhdx.zst rootfs.img.zst; do
            code=$(curl -s -o /dev/null -w '%{http_code}' --head --max-time 12 "$BASE/vms/linux/x64/$h/$f" || echo 000)
            [ "$code" = 200 ] && { HIT=$f; break; }
          done
          if [ -n "$HIT" ]; then HASH=$h; VARIANT=$HIT; log "候选命中! sha=$h 变体=$HIT"; break; fi
        done
        cd - >/dev/null
      fi
    fi
  fi
fi

# ---- 3) 用 sha 探文件清单（Windows 优先 vhdx 集，否则 img 集）----
if [ -n "$HASH" ]; then
  for f in rootfs.vhdx.zst vmlinuz.zst initrd.zst rootfs.img.zst vmlinuz initrd sessiondata.img; do
    u="$BASE/vms/linux/x64/$HASH/$f"
    code=$(curl -s -o /dev/null -w '%{http_code}' --head --max-time 15 "$u" || echo 000)
    log "probe $f -> $code"
    [ "$code" = 200 ] && echo "$u" >> resolved_urls.txt
  done
  # 去重优先：若 vhdx 和 img 并存，只留 vhdx 集（Windows 用）
  if grep -q 'rootfs.vhdx.zst$' resolved_urls.txt && grep -q 'rootfs.img.zst$' resolved_urls.txt; then
    grep -v 'rootfs.img.zst$' resolved_urls.txt > /tmp/ru && mv /tmp/ru resolved_urls.txt
    log "vhdx 与 img 并存，保留 vhdx（Windows 版）"
  fi
else
  log "未能定位 pinned sha —— 看 CTX 日志人工提取"
fi
log "resolved: $(wc -l < resolved_urls.txt) 个 URL"
cat resolved_urls.txt
# no-op retrigger line (workflow fix)
