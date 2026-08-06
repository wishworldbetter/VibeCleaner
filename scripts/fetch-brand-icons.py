#!/usr/bin/env python3
"""重新生成 Sources/VibeCleanerApp/Resources/BrandIcons/*.png。

从 Iconify 拉 SVG(logos = 彩色官方 logo,simple-icons = 单色,纯黑的换白色),
用 rsvg-convert 光栅化成真透明 PNG,再按 alpha 包围盒裁剪、等比缩放、
居中贴到 512×512 画布上 —— 保证所有 logo 在方形图标位里视觉大小一致、绝对居中。

依赖:brew install librsvg,pip install pillow
用法:python3 scripts/fetch-brand-icons.py
"""

import io
import subprocess
import sys
import urllib.parse
import urllib.request
from pathlib import Path

from PIL import Image

CANVAS = 512          # 输出画布(40pt 图标位的 @2x 富余量)
CONTENT = 0.88        # logo 最长边占画布比例,其余留白
RENDER = 1024         # 光栅化分辨率,缩小回画布时更干净

OUT_DIR = Path(__file__).resolve().parent.parent / \
    "Sources/VibeCleanerApp/Resources/BrandIcons"

# 资源名 -> (Iconify 图标, 颜色覆盖)。深色 logo 走 simple-icons 白色单色版,
# 否则在深空背景上看不见。
ICONS = {
    "npm": ("logos:npm-icon", None),
    "yarn": ("logos:yarn", None),
    # logos:pnpm 把灰色 wordmark 压在九宫格上,小尺寸糊成一团,改用干净的
    # 单色格子 + 品牌橙
    "pnpm": ("simple-icons:pnpm", "#f69220"),
    "bun": ("logos:bun", None),
    "pip": ("logos:python", None),
    "uv": ("simple-icons:uv", "#ffffff"),
    "cargo": ("simple-icons:rust", "#ffffff"),
    "go-build": ("logos:gopher", None),
    "gradle": ("simple-icons:gradle", "#ffffff"),
    "maven": ("simple-icons:apachemaven", "#ffffff"),
    "homebrew": ("logos:homebrew", None),
    "cocoapods": ("logos:cocoapods", None),
    "swiftpm": ("logos:swift", None),
    "docker": ("logos:docker-icon", None),
    "electron": ("logos:electron", None),
    "playwright": ("logos:playwright", None),
    "puppeteer": ("simple-icons:puppeteer", "#ffffff"),
    "ollama": ("simple-icons:ollama", "#ffffff"),
    "git": ("logos:git-icon", None),
    "claude": ("logos:claude-icon", None),
    # OpenAI 官方 logo 是纯黑,深空背景上看不见,走白色单色版
    "codex": ("simple-icons:openai", "#ffffff"),
    "chrome": ("logos:chrome", None),
    "arc": ("simple-icons:arc", "#ffffff"),
    "edge": ("logos:microsoft-edge", None),
    "firefox": ("logos:firefox", None),
}


def fetch_svg(icon: str, color: str | None) -> bytes:
    prefix, name = icon.split(":")
    # 显式给宽高,否则 Iconify 返回 width="1em",光栅化器只能拿到 16px
    query = {"width": str(RENDER), "height": str(RENDER)}
    if color:
        query["color"] = color
    url = f"https://api.iconify.design/{prefix}/{name}.svg?" + \
        urllib.parse.urlencode(query)
    # 默认 python-urllib UA 会被 Iconify 403
    request = urllib.request.Request(url, headers={"User-Agent": "curl/8"})
    with urllib.request.urlopen(request, timeout=30) as resp:
        if resp.status != 200:
            raise RuntimeError(f"{icon}: HTTP {resp.status}")
        data = resp.read()
    if not data.startswith(b"<svg"):
        raise RuntimeError(f"{icon}: 返回的不是 SVG({data[:40]!r})")
    return data


def rasterize(svg: bytes) -> Image.Image:
    # rsvg-convert 默认透明底;-w/-h 按 viewBox 等比适配,不会裁切
    proc = subprocess.run(
        ["rsvg-convert", "-w", str(RENDER), "-h", str(RENDER),
         "--keep-aspect-ratio", "-f", "png"],
        input=svg, capture_output=True, check=True)
    return Image.open(io.BytesIO(proc.stdout)).convert("RGBA")


def normalize(image: Image.Image) -> Image.Image:
    """裁到实际内容,等比缩放到统一视觉大小,居中贴到方形透明画布。"""
    bbox = image.getchannel("A").getbbox()
    if bbox is None:
        raise RuntimeError("光栅化结果全透明")
    content = image.crop(bbox)
    target = CANVAS * CONTENT
    scale = target / max(content.width, content.height)
    size = (max(1, round(content.width * scale)),
            max(1, round(content.height * scale)))
    content = content.resize(size, Image.LANCZOS)

    canvas = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    canvas.paste(content,
                 ((CANVAS - size[0]) // 2, (CANVAS - size[1]) // 2))
    return canvas


def main() -> int:
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    failed = []
    for asset, (icon, color) in ICONS.items():
        try:
            png = normalize(rasterize(fetch_svg(icon, color)))
            png.save(OUT_DIR / f"{asset}.png", optimize=True)
            print(f"✓ {asset:10} ← {icon}")
        except Exception as error:  # noqa: BLE001 - 逐个报告,不中断整批
            failed.append(asset)
            print(f"✗ {asset:10} ← {icon}: {error}", file=sys.stderr)
    if failed:
        print(f"\n失败:{', '.join(failed)}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
