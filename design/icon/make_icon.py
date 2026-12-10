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

def face(bg, ink, weight=46):
    """五官照最初那张草图的比例：两只眼睛分得开，嘴是有尖角的 w，线细一点，四周留白多"""
    im = Image.new("RGB", (N * S, N * S), bg)
    d = ImageDraw.Draw(im)
    r = weight / 2
    # 左眼 U：两条竖线接一个半圆
    ux, uy, ur = 326, 392, 92
    pts = line((ux - ur, uy - 70), (ux - ur, uy)) + [(ux + ur * math.cos(math.pi - t * math.pi / 200), uy + ur * math.sin(t * math.pi / 200)) for t in range(201)] + line((ux + ur, uy), (ux + ur, uy - 70))
    stamp(d, pts, r, ink)
    # 右眼 o：一个圆圈，比 U 稍微高一点点
    stamp(d, arc(698, 386, 92, 0, 2 * math.pi), r, ink)
    # 嘴 w：四段直线，拐角是圆的
    top, low = 634, 734
    xs = [368, 428, 512, 596, 656]
    w = line((xs[0], top), (xs[1], low)) + line((xs[1], low), (xs[2], top)) + line((xs[2], top), (xs[3], low)) + line((xs[3], low), (xs[4], top))
    stamp(d, w, r, ink)
    return im.resize((N, N), Image.LANCZOS)

def rounded(im, size):
    """缩到 size，套上手机桌面那种圆角"""
    im = im.resize((size * 4, size * 4), Image.LANCZOS)
    m = Image.new("L", im.size, 0)
    ImageDraw.Draw(m).rounded_rectangle([0, 0, im.size[0] - 1, im.size[1] - 1], radius=int(im.size[0] * 0.2237), fill=255)
    out = Image.new("RGBA", im.size, (0, 0, 0, 0)); out.paste(im, (0, 0), m)
    return out.resize((size, size), Image.LANCZOS)

SETS = {
    "light": ((255, 255, 255), (28, 28, 30)),      # 默认：白底、黑线
    "dark":  ((28, 28, 30), (255, 255, 255)),      # 深色模式：墨黑底、白线
}

if __name__ == "__main__":
    icons = {k: face(bg, ink) for k, (bg, ink) in SETS.items()}
    for k, im in icons.items(): im.save(f"uwo-{k}.png")
    # 对比图：左边浅色桌面、右边深色桌面；一个大的，旁边一个桌面上真实大小的
    W, H = 760, 340
    sheet = Image.new("RGB", (W, H), (236, 238, 242))
    ImageDraw.Draw(sheet).rectangle([W // 2, 0, W, H], fill=(22, 24, 30))
    for i, k in enumerate(SETS):
        x = 40 + i * (W // 2)
        big = rounded(icons[k], 220); sheet.paste(big, (x, 60), big)
        small = rounded(icons[k], 60); sheet.paste(small, (x + 245, 220), small)
    sheet.save("uwo-compare.png")
    print("ok", list(icons))
