#!/usr/bin/env bash
# 通用层：起 / 停一个开发态客户端进程。不认模组、不认世界、不认场景。
#
# 用法：
#   ci/visual/client.sh start     起客户端并等 HTTP 接口就绪（DISPLAY 由 headless.sh 备好）
#   ci/visual/client.sh stop       收尾：杀掉本次新起的游戏 JVM 与 gradle 包装进程
#
# 可变项（环境变量）：
#   VB_GRADLE_TASK   默认 runClient
#   VB_CLIENT_ARGS   额外程序参数，默认空。
#                    【别在这里传 --width/--height】MDG 的 run 任务不是普通 JavaExec：
#                    它用 net.neoforged.devlaunch.Main 当入口，第一个程序参数被当成主类名。
#                    JavaExec 的 --args 是**覆盖**任务里已声明的 args，一传就把入口参数吃没了，
#                    实测报 `Could not find main class or main method. Given main class: --width`。
#                    MC 默认窗口本来就是 854×480，不传即可（本机基线也是这么拍的）。
#   VB_RUN_LOG       客户端 stdout/stderr 落盘位置，默认 $VB_OUT_DIR/client.log
#   VB_RUN_TIMEOUT   等接口就绪的上限秒数，默认 900
set -uo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=./lib.sh
. "$HERE/lib.sh"

VB_GRADLE_TASK="${VB_GRADLE_TASK:-runClient}"
VB_CLIENT_ARGS="${VB_CLIENT_ARGS:-}"
VB_RUN_LOG="${VB_RUN_LOG:-${VB_OUT_DIR}/client.log}"
VB_RUN_TIMEOUT="${VB_RUN_TIMEOUT:-900}"
VB_PIDFILE="${VB_PIDFILE:-${VB_OUT_DIR}/client.pid}"
VB_JAVA_BEFORE="${VB_JAVA_BEFORE:-${VB_OUT_DIR}/java-before.txt}"

cmd_start() {
    mkdir -p "$(dirname "$VB_RUN_LOG")" "$(dirname "$VB_PIDFILE")" "$(dirname "$VB_JAVA_BEFORE")"
    # 记下启动前的 java 进程：之后「新冒出来的那些」才是本次的游戏 JVM。
    # （Gradle 守护进程在 build 阶段就已经在了，不能误杀它。）
    pgrep -x java | sort -n >"$VB_JAVA_BEFORE" || true
    echo "[vb] 启动前 java 进程：$(wc -l <"$VB_JAVA_BEFORE") 个"

    : >"$VB_RUN_LOG"
    # --args 只在显式给了 VB_CLIENT_ARGS 时加（理由见文件头：MDG run 任务吃不起 --args）
    local -a extra_args=()
    if [ -n "$VB_CLIENT_ARGS" ]; then extra_args=("--args=$VB_CLIENT_ARGS"); fi
    nohup ./gradlew "$VB_GRADLE_TASK" --console=plain "${extra_args[@]}" \
        >>"$VB_RUN_LOG" 2>&1 &
    echo $! >"$VB_PIDFILE"
    echo "[vb] gradle 包装进程 pid=$(cat "$VB_PIDFILE")，日志 $VB_RUN_LOG"

    if vb_wait_client "$VB_RUN_TIMEOUT" "$VB_RUN_LOG"; then
        echo "[vb] HTTP 接口就绪：$(vb_get /api/health)"
        return 0
    fi
    echo "[vb] 【失败】客户端没起来，日志尾部：" >&2
    tail -n 120 "$VB_RUN_LOG" >&2 || true
    return 1
}

cmd_stop() {
    local i pid
    echo "== 收尾：停客户端 =="
    # 先掐本次新起的游戏 JVM（它才是吃内存的那个），再掐 gradle 包装进程
    for pid in $(pgrep -x java || true); do
        if ! grep -qx "$pid" "$VB_JAVA_BEFORE" 2>/dev/null; then
            echo "[vb] TERM 游戏 JVM $pid"
            kill -TERM "$pid" 2>/dev/null || true
        fi
    done
    if [ -f "$VB_PIDFILE" ]; then
        pid=$(cat "$VB_PIDFILE")
        kill -TERM "$pid" 2>/dev/null || true
    fi
    for ((i = 0; i < 30; i++)); do
        local alive=0
        for pid in $(pgrep -x java || true); do
            grep -qx "$pid" "$VB_JAVA_BEFORE" 2>/dev/null || alive=$((alive + 1))
        done
        [ "$alive" -eq 0 ] && break
        sleep 1
    done
    for pid in $(pgrep -x java || true); do
        if ! grep -qx "$pid" "$VB_JAVA_BEFORE" 2>/dev/null; then
            echo "[vb] KILL 残留 JVM $pid"
            kill -KILL "$pid" 2>/dev/null || true
        fi
    done
    if [ -n "${VB_XVFB_PID:-}" ]; then
        kill -TERM "$VB_XVFB_PID" 2>/dev/null || true
        echo "[vb] 停 Xvfb $VB_XVFB_PID"
    fi
    echo "[vb] 客户端已停；日志尾 40 行："
    tail -n 40 "$VB_RUN_LOG" 2>/dev/null || true
}

case "${1:-}" in
    start) cmd_start ;;
    stop) cmd_stop ;;
    *)
        echo "用法：$0 start|stop" >&2
        exit 2
        ;;
esac