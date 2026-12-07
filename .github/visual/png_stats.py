#!/usr/bin/env python3
"""通用层：PNG 画面统计（唯一颜色数 / 非黑像素比例 / 平均亮度）。

为什么不用 PIL/numpy：云端 job 上不想为「看一眼图黑没黑」再装第三方包，
标准库 zlib 就够。解码器只支持 8 bit 非隔行的 PNG —— Minecraft 的
NativeImage 写出来的就是这种（RGB 或 RGBA），够用且行为确定。

**只输出数字，不打印图片内容**：会话里贴图会把上下文撑爆，这是踩过的坑。

用法：
    python3 png_stats.py <a.png> [b.png ...] [--json]

输出（每个文件一行）：
    <file>  <w>x<h>  unique=<n>  nonblack=<ratio>  brightness=<0-255>  meanRGB=(r,g,b)
`--json` 时输出 JSON 数组，字段同名。
"""

from __future__ import annotations

import json
import struct
import sys
import zlib

# 非黑判据：三通道最大值 > 8。留一个小的噪声容差，纯黑/近黑的压暗区域不算「画面」。
NONBLACK_THRESHOLD = 8


def _decode_png(path: str) -> tuple[int, int, list[tuple[int, int, int]]]:
    with open(path, "rb") as fh:
        data = fh.read()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError(f"{path}: 不是 PNG")
    pos = 8
    width = height = bit_depth = color_type = interlace = None
    idat = bytearray()
    while pos + 8 <= len(data):
        (length,) = struct.unpack(">I", data[pos:pos + 4])
        ctype = data[pos + 4:pos + 8]
        body = data[pos + 8:pos + 8 + length]
        pos += 12 + length
        if ctype == b"IHDR":
            width, height, bit_depth, color_type, _comp, _filt, interlace = struct.unpack(">IIBBBBB", body)
        elif ctype == b"IDAT":
            idat += body
        elif ctype == b"IEND":
            break
    if width is None:
        raise ValueError(f"{path}: 缺 IHDR")
    if bit_depth != 8:
        raise ValueError(f"{path}: 只支持 8 bit（实得 {bit_depth}）")
    if interlace != 0:
        raise ValueError(f"{path}: 只支持非隔行（实得 interlace={interlace}）")
    if color_type == 2:
        channels = 3
    elif color_type == 6:
        channels = 4
    else:
        raise ValueError(f"{path}: 只支持 RGB/RGBA（实得 color_type={color_type}）")

    raw = zlib.decompress(bytes(idat))
    stride = width * channels
    out: list[tuple[int, int, int]] = []
    prev = bytearray(stride)
    off = 0
    for _ in range(height):
        ftype = raw[off]
        off += 1
        line = bytearray(raw[off:off + stride])
        off += stride
        if ftype == 0:
            pass
        elif ftype == 1:  # Sub
            for i in range(channels, stride):
                line[i] = (line[i] + line[i - channels]) & 0xFF
        elif ftype == 2:  # Up
            for i in range(stride):
                line[i] = (line[i] + prev[i]) & 0xFF
        elif ftype == 3:  # Average
            for i in range(stride):
                left = line[i - channels] if i >= channels else 0
                line[i] = (line[i] + ((left + prev[i]) >> 1)) & 0xFF
        elif ftype == 4:  # Paeth
            for i in range(stride):
                a = line[i - channels] if i >= channels else 0
                b = prev[i]
                c = prev[i - channels] if i >= channels else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                if pa <= pb and pa <= pc:
                    pred = a
                elif pb <= pc:
                    pred = b
                else:
                    pred = c
                line[i] = (line[i] + pred) & 0xFF
        else:
            raise ValueError(f"{path}: 未知行过滤类型 {ftype}")
        prev = line
        for x in range(0, stride, channels):
            out.append((line[x], line[x + 1], line[x + 2]))
    return width, height, out


def stats(path: str) -> dict:
    width, height, pixels = _decode_png(path)
    total = width * height
    unique = len(set(pixels))
    nonblack = 0
    sum_r = sum_g = sum_b = 0
    sum_lum = 0.0
    for r, g, b in pixels:
        if max(r, g, b) > NONBLACK_THRESHOLD:
            nonblack += 1
        sum_r += r
        sum_g += g
        sum_b += b
        # Rec.709 亮度权重：比简单平均更接近人眼对暗部的感受
        sum_lum += 0.2126 * r + 0.7152 * g + 0.0722 * b
    return {
        "file": path,
        "width": width,
        "height": height,
        "pixels": total,
        "unique_colors": unique,
        "nonblack_pixels": nonblack,
        # 比例直接给 0-1，和 GATES 里历史读数（99.0% / 1.32%）口径一致，乘 100 看百分数
        "nonblack_ratio": round(nonblack / total, 6),
        "mean_brightness": round(sum_lum / total, 3),
        "mean_rgb": [round(sum_r / total, 2), round(sum_g / total, 2), round(sum_b / total, 2)],
        "black": nonblack == 0,
    }


def main(argv: list[str]) -> int:
    as_json = "--json" in argv
    files = [a for a in argv[1:] if a != "--json"]
    if not files:
        print(__doc__.strip())
        return 2
    results = [stats(f) for f in files]
    if as_json:
        print(json.dumps(results, ensure_ascii=False, indent=2))
        return 0
    for s in results:
        print(
            f"{s['file']}  {s['width']}x{s['height']}  "
            f"unique={s['unique_colors']}  "
            f"nonblack={s['nonblack_ratio']:.4f}  "
            f"brightness={s['mean_brightness']:.2f}  "
            f"meanRGB=({s['mean_rgb'][0]},{s['mean_rgb'][1]},{s['mean_rgb'][2]})"
            + ("  [全黑!]" if s["black"] else "")
        )
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))