#!/usr/bin/env python3
"""牌面像素统计（通用层）：只出数字，不打印也不保存图片的放大版。

用途：像素门禁判「牌画没画出来」只看得到二值结论（有牌 / 文字区亮像素够不够），
判不出「牌画了但被压暗了」。这个脚本把同一块牌在三处位置的亮度分开报出来，用来区分：

  * 牌体（bbox 上部 10%~55% 行）—— 牌面底色的实际亮度
  * 文字区（同上，只有亮像素才算）—— 门禁数的那一类像素
  * 背景（同一 bbox 在「关牌底图」里的亮度）—— 牌底下本来是啥

三处都同时给「开牌图」和「关牌底图」的均值，并给 on/off 比值：同一块区域比值处处一致
（例如恒为 0.5），说明这一整块被上层半透明的东西压暗了（面板、叠加层），不是牌自己变暗；
比值在牌体上低、在背景上高，才是牌面本身画成了半透明。

输入要 G167 的 --json 报告（拿牌的 bbox），配色用本脚本自己读。

用法：
    python3 ci/visual/plate_stats.py --on 开牌.png --off 关牌.png --g167 g167-02.json
    python3 ci/visual/plate_stats.py ... --json          # 机器可读输出

退出码：0 正常；1 输入缺文件 / G167 报告里没有牌；2 图片格式不支持。
"""

from __future__ import annotations

import argparse
import json
import sys

try:
    import numpy as np
    from PIL import Image
except ImportError:  # pragma: no cover - CI 里会先 pip 装好
    print("需要 numpy 与 pillow：pip install numpy pillow", file=sys.stderr)
    raise SystemExit(2)

# 亮像素门槛与 G167 对齐（tools/g167_plate_shape.py 里数文字区用同一门槛）。
TEXT_THRESHOLD = 200
# 牌体取样行范围（相对 bbox 高度的比例）：避开顶部圆角与底部投影。
BODY_ROWS = (0.10, 0.55)


def load_rgb(path: str) -> np.ndarray:
    with Image.open(path) as img:
        return np.asarray(img.convert("RGB"), dtype=np.float64)


def band(bbox: list[int], height: int, lo: float, hi: float) -> tuple[int, int]:
    x0, y0, x1, _ = bbox
    top = y0 + int(round(height * lo))
    bottom = y0 + int(round(height * hi))
    return top, max(top + 1, bottom)


def region_mean(image: np.ndarray, bbox: list[int], rows: tuple[int, int]) -> float:
    x0, _, x1, _ = bbox
    part = image[rows[0]:rows[1], x0:x1 + 1]
    if part.size == 0:
        return 0.0
    return float(part.reshape(-1, 3).mean())


def region_mean_rgb(image: np.ndarray, bbox: list[int], rows: tuple[int, int]) -> tuple[float, float, float]:
    x0, _, x1, _ = bbox
    part = image[rows[0]:rows[1], x0:x1 + 1]
    if part.size == 0:
        return (0.0, 0.0, 0.0)
    mean = part.reshape(-1, 3).mean(axis=0)
    return (round(float(mean[0]), 2), round(float(mean[1]), 2), round(float(mean[2]), 2))


def bright_count(image: np.ndarray, bbox: list[int], rows: tuple[int, int]) -> int:
    x0, _, x1, _ = bbox
    part = image[rows[0]:rows[1], x0:x1 + 1]
    if part.size == 0:
        return 0
    return int((part.reshape(-1, 3).max(axis=1) >= TEXT_THRESHOLD).sum())


def ratio(on_value: float, off_value: float) -> float | None:
    if off_value <= 1.0:
        return None
    return round(on_value / off_value, 3)


def analyse(on: np.ndarray, off: np.ndarray, report: dict) -> list[dict]:
    rows = []
    for index, plate in enumerate(report.get("plates", [])):
        bbox = plate["bbox"]
        body = band(bbox, bbox[3] - bbox[1], *BODY_ROWS)
        on_body = region_mean(on, bbox, body)
        off_body = region_mean(off, bbox, body)
        rows.append(
            {
                "index": index,
                "shape": plate.get("shape"),
                "size": plate.get("size"),
                "bbox": bbox,
                "text_pixels": plate.get("text_pixels"),
                "body_rows": [body[0], body[1]],
                "body_on_luma": round(on_body, 2),
                "body_off_luma": round(off_body, 2),
                "body_ratio": ratio(on_body, off_body),
                "body_on_rgb": region_mean_rgb(on, bbox, body),
                "body_off_rgb": region_mean_rgb(off, bbox, body),
                "bright_on": bright_count(on, bbox, body),
                "bright_off": bright_count(off, bbox, body),
            }
        )
    return rows


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--on", required=True, help="名牌开着的图")
    parser.add_argument("--off", required=True, help="同一帧关掉名牌的对照底图")
    parser.add_argument("--g167", required=True, help="tools/g167_plate_shape.py --json 的输出文件")
    parser.add_argument("--json", action="store_true", help="输出机器可读 JSON")
    args = parser.parse_args()

    try:
        with open(args.g167, "r", encoding="utf-8", errors="replace") as handle:
            text = handle.read()
    except OSError as error:
        print(f"读不到 G167 报告：{error}", file=sys.stderr)
        return 1

    # g167_plate_shape.py 的 stdout 是「JSON + 紧跟一行结论」，所以不能整文件 json.load，
    # 只解第一个 JSON 对象，后面那行人读的结论丢掉。
    start = text.find("{")
    try:
        report, _ = json.JSONDecoder().raw_decode(text, start) if start >= 0 else ({}, 0)
    except ValueError as error:
        print(f"G167 报告不是合法 JSON：{error}", file=sys.stderr)
        return 1

    plates = report.get("plates") or []
    if not plates:
        print("G167 报告里没有牌，没有可比的区域", file=sys.stderr)
        return 1

    on = load_rgb(args.on)
    off = load_rgb(args.off)
    if on.shape != off.shape:
        print(f"两张图尺寸不同：{on.shape} vs {off.shape}", file=sys.stderr)
        return 1

    rows = analyse(on, off, report)
    if args.json:
        print(json.dumps({"on": args.on, "off": args.off, "plates": rows}, ensure_ascii=False, indent=2))
        return 0

    print(f"开牌图={args.on}")
    print(f"关牌底图={args.off}")
    for row in rows:
        print(
            "牌#{index} {shape} {w}x{h} bbox={bbox} 文字区亮像素={text_pixels} | "
            "牌体亮度 on={body_on_luma} off={body_off_luma} 比值={body_ratio} "
            "牌体 RGB on={body_on_rgb} off={body_off_rgb} | "
            "牌体亮像素 on={bright_on} off={bright_off}".format(
                index=row["index"],
                shape=row["shape"],
                w=row["size"][0],
                h=row["size"][1],
                bbox=row["bbox"],
                text_pixels=row["text_pixels"],
                body_on_luma=row["body_on_luma"],
                body_off_luma=row["body_off_luma"],
                body_ratio=row["body_ratio"],
                body_on_rgb=row["body_on_rgb"],
                body_off_rgb=row["body_off_rgb"],
                bright_on=row["bright_on"],
                bright_off=row["bright_off"],
            )
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())