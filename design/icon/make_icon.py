# 画 Uwo 的图标：U（闭着的眼）、o（睁着的眼）、w（嘴）拼成一张眨眼的脸。
# 用法：python make_icon.py  →  出几个配色的 1024 图标和一张对比图
import math, sys
from PIL import Image, ImageDraw

S = 4            # 先画大四倍再缩小，线条边缘才光滑
N = 1024

def stamp(d, pts, r, color):
    """沿着一串点盖圆章，画出两头圆、拐角圆的粗线"""
    for (x, y) in pts:
        d.ellipse([(x - r) * S, (y - r) * S, (x + r) * S, (y + r) * S], fill=color)

def line(a, b, step=1.5):
    n = max(2, int(math.dist(a, b) / step))
    return [(a[0] + (b[0] - a[0]) * i / n, a[1] + (b[1] - a[1]) * i / n) for i in range(n + 1)]

def arc(cx, cy, r, a0, a1, step=1.0):
    n = max(8, int(abs(a1 - a0) * r / step))
    return [(cx + r * math.cos(a0 + (a1 - a0) * i / n), cy + r * math.sin(a0 + (a1 - a0) * i / n)) for i in range(n + 1)]

def face(bg, ink, weight=58):
    im = Image.new("RGB", (N * S, N * S), bg)
    d = ImageDraw.Draw(im)
    r = weight / 2
    # 左眼 U：两条竖线接一个半圆
    ux, uy, ur = 372, 414, 86
    pts = line((ux - ur, uy - 62), (ux - ur, uy)) + [(ux + ur * math.cos(math.pi - t * math.pi / 200), uy + ur * math.sin(t * math.pi / 200)) for t in range(201)] + line((ux + ur, uy), (ux + ur, uy - 62))
    stamp(d, pts, r, ink)
    # 右眼 o：一个圆圈
    stamp(d, arc(652, 414, 86, 0, 2 * math.pi), r, ink)
    # 嘴 w：两个连着的小弧，比尖角的 w 软一点
    mx, my, mr = 512, 650, 66
    left = [(mx - mr + mr * math.cos(math.pi - t * math.pi / 200), my + mr * 1.05 * math.sin(t * math.pi / 200)) for t in range(201)]
    right = [(mx + mr + mr * math.cos(math.pi - t * math.pi / 200), my + mr * 1.05 * math.sin(t * math.pi / 200)) for t in range(201)]
    stamp(d, left + right, r, ink)
    return im.resize((N, N), Image.LANCZOS)

def rounded(im, size):
    """缩到 size，套上手机桌面那种圆角"""
    im = im.resize((size * 4, size * 4), Image.LANCZOS)
    m = Image.new("L", im.size, 0)
    ImageDraw.Draw(m).rounded_rectangle([0, 0, im.size[0] - 1, im.size[1] - 1], radius=int(im.size[0] * 0.2237), fill=255)
    out = Image.new("RGBA", im.size, (0, 0, 0, 0)); out.paste(im, (0, 0), m)
    return out.resize((size, size), Image.LANCZOS)

SETS = {
    "ink":   ((28, 28, 30), (255, 255, 255)),      # 墨黑底、白线
    "paper": ((255, 255, 255), (28, 28, 30)),      # 白底、黑线
    "cream": ((243, 236, 224), (43, 36, 27)),      # 米色底、深咖线
    "blue":  ((46, 78, 214), (255, 255, 255)),     # 蓝底、白线
}

if __name__ == "__main__":
    icons = {k: face(bg, ink) for k, (bg, ink) in SETS.items()}
    for k, im in icons.items(): im.save(f"uwo-{k}.png")
    # 对比图：上半浅色桌面、下半深色桌面；每个配色一个大的，旁边一个桌面上真实大小的
    W, H = 1240, 640
    sheet = Image.new("RGB", (W, H), (236, 238, 242))
    ImageDraw.Draw(sheet).rectangle([0, H // 2, W, H], fill=(22, 24, 30))
    for row, y0 in enumerate([50, H // 2 + 50]):
        for i, k in enumerate(SETS):
            x = 40 + i * 300
            big = rounded(icons[k], 200); sheet.paste(big, (x, y0), big)
            small = rounded(icons[k], 60); sheet.paste(small, (x + 215, y0 + 140), small)
    sheet.save("uwo-compare.png")
    print("ok", list(icons))
