#!/usr/bin/env python3
"""两帧差多少：只输出数字，不画图也不给人看。

用途：判断「同状态连拍两帧」是否稳定。像素门禁（G167）靠「名牌开 / 名牌关」
两张图逐像素相减出掩膜，前提是两帧之间**只有名牌不同**；如果画面本身在飘
（云端的软件渲染、动画、随机抖动都算），掩膜会被背景噪声撑满，门禁读数就没有
意义。这个脚本就是量「飘多少」。

用法：
    python ci/visual/frame_diff.py <a.png> <b.png> [--json]
    python ci/visual/frame_diff.py <a.png> <b.png> --expect m<.01 f<.01

输出（默认人读，--json 给机器）：
    mean_abs_diff    逐通道绝对差的均值（0~255）
    frac_gt_12       任一通道差 > 12 的像素占比（就是 G167 的掩膜口径）
    frac_gt_30       任一通道差 > 30 的像素占比
    mean_a / mean_b  两图 Rec.709 亮度均值（看整体明暗有没有变）
    row_bands        每 60 行一段的 frac_gt_12，看差异是局部还是整幅

退出码：0 = 读到图并算完；2 = 文件读不了或尺寸不同；3 = 给了 --expect 且超限。
依赖 numpy + pillow（跟 tools/g167_plate_shape.py 一样，不引入新东西）。
"""

from __future__ import annotations

import argparse
import json
import sys

import numpy as np

try:
    from PIL import Image
except ImportError:  # pragma: no cover - 只在没装 pillow 的环境里走到
    print("缺 pillow：pip install pillow", file=sys.stderr)
    raise SystemExit(2)

BAND_ROWS = 60
THRESHOLD = 12
STRONG = 30


def load(path: str) -> np.ndarray:
    return np.asarray(Image.open(path).convert("RGB")).astype(np.float64)


def luma(image: np.ndarray) -> float:
    return float((0.2126 * image[:, :, 0] + 0.7152 * image[:, :, 1] + 0.0722 * image[:, :, 2]).mean())


def compare(a: np.ndarray, b: np.ndarray) -> dict:
    if a.shape != b.shape:
        raise SystemExit(f"两张图尺寸不同：{a.shape} 与 {b.shape}")
    diff = np.abs(a - b)
    mask = diff.max(axis=2) > THRESHOLD
    bands = []
    for start in range(0, a.shape[0], BAND_ROWS):
        bands.append(round(float(mask[start:start + BAND_ROWS].mean()), 4))
    return {
        "mean_abs_diff": round(float(diff.mean()), 3),
        "frac_gt_12": round(float(mask.mean()), 4),
        "frac_gt_30": round(float((diff.max(axis=2) > STRONG).mean()), 4),
        "mean_a": round(luma(a), 2),
        "mean_b": round(luma(b), 2),
        "row_bands": bands,
    }


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="两帧差多少（只出数字）")
    parser.add_argument("a")
    parser.add_argument("b")
    parser.add_argument("--json", action="store_true")
    parser.add_argument("--expect", default="", help="例如 m0.01 f0.01：均值上限与 frac_gt_12 上限")
    args = parser.parse_args(argv[1:])

    try:
        result = compare(load(args.a), load(args.b))
    except OSError as error:
        print(f"读不了图：{error}", file=sys.stderr)
        return 2

    if args.json:
        print(json.dumps(result, ensure_ascii=False))
    else:
        print(f"{args.a} vs {args.b}")
        print(f"  mean_abs_diff={result['mean_abs_diff']} frac_gt_12={result['frac_gt_12']}"
              f" frac_gt_30={result['frac_gt_30']}")
        print(f"  亮度 a={result['mean_a']} b={result['mean_b']}")
        print(f"  每 {BAND_ROWS} 行 frac_gt_12：{result['row_bands']}")

    if args.expect:
        limit_mean = limit_frac = None
        for token in args.expect.split():
            try:
                if token.startswith("m"):
                    limit_mean = float(token[1:])
                elif token.startswith("f"):
                    limit_frac = float(token[1:])
            except ValueError:
                print(f"--expect 读不懂这段：{token}", file=sys.stderr)
                return 2
        bad = []
        if limit_mean is not None and result["mean_abs_diff"] > limit_mean:
            bad.append(f"mean_abs_diff {result['mean_abs_diff']} > {limit_mean}")
        if limit_frac is not None and result["frac_gt_12"] > limit_frac:
            bad.append(f"frac_gt_12 {result['frac_gt_12']} > {limit_frac}")
        for line in bad:
            print(f"不达标：{line}")
        if bad:
            return 3
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))