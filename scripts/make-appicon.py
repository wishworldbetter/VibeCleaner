#!/usr/bin/env python3
"""把出图 AI 给的方形图标原图,规整成符合 macOS 规范的 assets/AppIcon.png。

出图 AI 交付的图通常有三个毛病,直接喂给 iconutil 会在 Dock 里翻车:

1. 没有 alpha 通道,圆角方外面是纯黑 —— 转成 icns 后是一个黑方块
2. 圆角形状是自己画的,半径、连续曲率都对不上苹果规范,跟 Dock 里的邻居不齐
3. 图案铺满整张画布,而 macOS 规范里圆角方只占 1024 画布的 824,四周要留白

本脚本:裁掉边框外的一切 → 拉成正方 → 套一层解析式 squircle 当 alpha
→ 缩到 824 居中贴进 1024 透明画布。

依赖:pip install pillow
用法:
    python3 scripts/make-appicon.py 原图.png
    python3 scripts/make-appicon.py 原图.png --box 87,69,1167,1182   # 手动指定主边框
"""

import argparse
import sys
from pathlib import Path

from PIL import Image, ImageDraw

CANVAS = 1024        # icns 最大尺寸
SHAPE = 824          # 苹果规范:圆角方占画布 824/1024,其余是留白
EXPONENT = 5.0       # 超椭圆指数,n=5 是苹果 squircle 的常用近似
SUPERSAMPLE = 8      # 蒙版先放大这么多倍再缩回来,拿到平滑的抗锯齿边

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_OUT = ROOT / "assets" / "AppIcon.png"


def luminance(pixel) -> int:
    return max(pixel[:3])


def detect_box(image: Image.Image, threshold: int = 8) -> tuple[int, int, int, int]:
    """找出非背景内容的包围盒。

    注意这拿到的是「最外层」的包围盒 —— 如果原图画了装饰性外框线,
    外框线也会被算进来。那种情况用 --box 手动给主边框坐标。
    """
    pixels = image.load()
    width, height = image.size
    left, top, right, bottom = width, height, -1, -1
    for y in range(height):
        for x in range(width):
            if luminance(pixels[x, y]) > threshold:
                left = min(left, x)
                right = max(right, x)
                top = min(top, y)
                bottom = max(bottom, y)
    if right < 0:
        raise SystemExit("整张图都是背景色,没找到内容")
    return left, top, right + 1, bottom + 1


def squircle_mask(size: int) -> Image.Image:
    """解析式超椭圆蒙版 |x/a|^n + |y/a|^n = 1。

    逐行算出 x 的边界直接画线,比逐像素求值快几个数量级;
    先在 SUPERSAMPLE 倍分辨率上画,再缩回去拿抗锯齿。
    """
    big = size * SUPERSAMPLE
    mask = Image.new("L", (big, big), 0)
    draw = ImageDraw.Draw(mask)
    a = big / 2
    for row in range(big):
        y = (row + 0.5) - a
        ratio = abs(y) / a
        if ratio >= 1:
            continue
        # 由 |y/a|^n = ratio^n 反解 x 的半宽
        half = a * (1 - ratio ** EXPONENT) ** (1 / EXPONENT)
        draw.line([(a - half, row), (a + half - 1, row)], fill=255)
    # BOX 是精确的面积平均,边缘过渡最干净
    return mask.resize((size, size), Image.BOX)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="出图 AI 给的原图")
    parser.add_argument("-o", "--out", type=Path, default=DEFAULT_OUT)
    parser.add_argument("--box", help="主边框 left,top,right,bottom;省略则自动探测")
    parser.add_argument("--inset", type=int, default=3,
                        help="裁剪时再往里收几像素,避开边框外的黑缝(默认 3)")
    args = parser.parse_args()

    image = Image.open(args.source).convert("RGB")
    if args.box:
        box = tuple(int(v) for v in args.box.split(","))
        if len(box) != 4:
            raise SystemExit("--box 需要 4 个逗号分隔的整数")
    else:
        box = detect_box(image)
    left, top, right, bottom = box
    inset = args.inset
    cropped = image.crop((left + inset, top + inset, right - inset, bottom - inset))
    print(f"裁剪 {cropped.width}×{cropped.height}(源框 {left},{top},{right},{bottom})")

    # 原图的圆角方常常不是正方(生成模型的通病),这里直接拉正
    art = cropped.resize((SHAPE, SHAPE), Image.LANCZOS).convert("RGBA")
    art.putalpha(squircle_mask(SHAPE))

    canvas = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    offset = (CANVAS - SHAPE) // 2
    canvas.paste(art, (offset, offset))

    args.out.parent.mkdir(parents=True, exist_ok=True)
    canvas.save(args.out)
    print(f"→ {args.out}({CANVAS}×{CANVAS},圆角方 {SHAPE},四周留白 {offset})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
