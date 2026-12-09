#!/usr/bin/env bash
# 临时场景：只验「客户端能起来 + 能出一张图」，不摆场景、不动相机。
set -euo pipefail
. "${VB_LIB_DIR}/lib.sh"

vb_wait_client 900 "${VB_RUN_LOG}"
vb_shot 01-boot
echo "[tmp] 已拍 01-boot -> ${VB_SHOT_DIR}/01-boot.png"
