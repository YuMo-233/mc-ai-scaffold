#!/usr/bin/env bash
# 临时场景：只验「客户端能起来 + 能出一张图」，不摆场景、不动相机。
set -euo pipefail
. "${VB_LIB_DIR}/lib.sh"

vb_wait_client 900 "${VB_RUN_LOG}"
# 必须给绝对路径：vb_shot 原样透给 curl -o，写相对路径会落到工作区根目录、还丢了 .png 后缀
vb_shot "${VB_SHOT_DIR}/01-boot.png"
echo "[tmp] 已拍 ${VB_SHOT_DIR}/01-boot.png"
