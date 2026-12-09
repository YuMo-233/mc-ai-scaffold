#!/usr/bin/env bash
# 临时判据：验「窗口槽位护栏真的没了」。三件事，缺一不可。
set -uo pipefail

fail=0
say() { printf '%s\n' "$*"; }

# ---- 1) 客户端日志里没有异常，也没有任何槽位痕迹
log="${VB_RUN_LOG:-}"
say "== 1) 客户端日志检查：${log:-（未设置）}"
if [ -z "$log" ] || [ ! -f "$log" ]; then
    say "  FAIL 客户端日志不存在"
    fail=1
else
    for pat in IllegalStateException gate owner.txt; do
        n=$(grep -c -i -a -- "$pat" "$log" 2>/dev/null || true)
        say "  hits(${pat})=${n:-0}"
        if [ "${n:-0}" -ne 0 ]; then
            say "  FAIL 客户端日志里出现了 ${pat}"
            fail=1
        fi
    done
    say "  note: vb_wait_client 能等到 /api/health 报 client=true，本身就说明 mod 没在 FMLClientSetupEvent 上被拦掉"
fi

# ---- 2) 截图存在且不是一张黑图（像素读数一律走 png_stats.py，不自己解 PNG）
png="${VB_SHOT_DIR}/01-boot.png"
say "== 2) 截图检查：${png}"
stats="${VB_OUT_DIR}/png-stats.json"
if [ ! -f "$png" ]; then
    say "  FAIL 截图不存在"
    fail=1
elif ! python3 "${VB_LIB_DIR}/png_stats.py" "$png" --json >"$stats" 2>&1; then
    say "  FAIL png_stats.py 跑不动"
    cat "$stats"
    fail=1
else
    cat "$stats"
    ratio=$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d[0]["nonblack_ratio"] if isinstance(d,list) else d["nonblack_ratio"])' "$stats" 2>/dev/null || echo "")
    say "  nonblack_ratio=${ratio}"
    if python3 -c 'import sys; sys.exit(0 if float(sys.argv[1]) >= 0.05 else 1)' "${ratio:-0}" 2>/dev/null; then
        say "  ok nonblack_ratio >= 0.05"
    else
        say "  FAIL nonblack_ratio < 0.05（画面基本是黑的）"
        fail=1
    fi
fi

# ---- 3) 环境里、工作流里都没有那个开关
say "== 3) gateGuard 开关检查"
jto="${JAVA_TOOL_OPTIONS:-}"
say "  JAVA_TOOL_OPTIONS=${jto:-（未设置）}"
if printf '%s' "$jto" | grep -q 'aiscaffold.gateGuard'; then
    say "  FAIL 环境里还塞着 -Daiscaffold.gateGuard"
    fail=1
else
    say "  ok JAVA_TOOL_OPTIONS 里没有 aiscaffold.gateGuard"
fi
n=$(grep -c -i -a 'aiscaffold.gateGuard' .github/workflows/visual-shot.yml .github/workflows/tmp-visual-probe.yml 2>/dev/null | awk -F: '{s+=$NF} END {print s+0}')
say "  workflow 文件里 aiscaffold.gateGuard 命中=${n}"
if [ "${n:-0}" -ne 0 ]; then
    say "  FAIL 工作流里还留着该开关"
    fail=1
fi

if [ "$fail" -eq 0 ]; then
    say "== 判据全部通过"
    exit 0
fi
say "== 判据有失败项"
exit 1