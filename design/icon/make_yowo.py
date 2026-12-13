# 画 Yowo 的图标：她手写的连笔——上面一个 y，右边一笔长长落下来，顺着往下绕成一个圈（第一个 o），接着写 w，最后一个 o。
# 平常用黑字凸起（白底），深色模式白字凸起（深底），「着色」「清透」图标用不带浮雕的平面那张。
# 用法：python make_yowo.py  →  yowo-light.png、yowo-dark.png、yowo-tinted.png（都是 1024，没有透明）
import math
import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageChops
from make_icon import stamp, line, S, N

def bez(a, b, c, n=120):
    return [((1-t)**2*a[0] + 2*(1-t)*t*b[0] + t*t*c[0], (1-t)**2*a[1] + 2*(1-t)*t*b[1] + t*t*c[1]) for t in (i / n for i in range(n + 1))]

def path():
    """坐标照她画的那张"""
    p = []
    p += line((290, 548), (287, 668))
    p += bez((287, 668), (292, 702), (332, 672))               # u 的底
    p += line((332, 672), (410, 548))                          # 右臂斜着上去
    c, rx, ry = (312, 835), 60, 62
    E = lambda a: (c[0] + rx * math.cos(math.radians(a)), c[1] + ry * math.sin(math.radians(a)))
    p += bez((410, 548), (378, 700), E(-12))                   # 落到圈的右边，方向朝下
    p += [E(-12 + 345 * k / 240) for k in range(241)]          # 顺时针绕一圈：下 → 左 → 上 → 回到右边（一路是顺的，没有折角）
    t, b = 772, 875
    p += bez(E(333), (392, 838), (405, b))                     # 顺着往右下，到 w 的第一个底
    p += bez((405, b), (448, 872), (472, t))
    p += bez((472, t), (484, 880), (515, b)) + bez((515, b), (556, 872), (572, t + 6))
    o = [(622 + 47 * math.cos(x), 815 + 50 * math.sin(x)) for x in [k * 2 * math.pi / 240 for k in range(241)]]
    return p, o

def flat(bg, ink, weight=31, scale=1.42):
    p, o = path()
    pts = p + o
    xs, ys = [x for x, _ in pts], [y for _, y in pts]
    cx, cy = (min(xs) + max(xs)) / 2, (min(ys) + max(ys)) / 2
    f = lambda q: [(512 + (x - cx) * scale, 512 + (y - cy) * scale) for x, y in q]
    im = Image.new("RGB", (N * S, N * S), bg); d = ImageDraw.Draw(im)
    stamp(d, f(p), weight / 2 * scale, ink); stamp(d, f(o), weight / 2 * scale, ink)
    return im.resize((N, N), Image.LANCZOS)

M = np.asarray(ImageChops.invert(flat((255, 255, 255), (0, 0, 0)).convert('L')), dtype=np.float32) / 255
def blur(a, r): return np.asarray(Image.fromarray((a * 255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(r)), dtype=np.float32) / 255
def shift(a, dx, dy): return np.roll(np.roll(a, dy, axis=0), dx, axis=1)
def out(rgb): return Image.fromarray(np.clip(rgb, 0, 255).astype(np.uint8))
def bevel(r=6, d=4):
    h = blur(M, r); return np.clip((h - shift(h, d, d)) * 3, -1, 1)

def raised(bg, ink, shadow, hi, lo):
    base = np.full((N, N, 3), bg, np.float32) * (1 - blur(shift(M, 6, 9), 9)[..., None] * shadow)
    b = bevel()[..., None]
    face = np.array(ink, np.float32) + np.where(b > 0, b * hi, b * lo)
    m = M[..., None]
    return out(base * (1 - m) + face * m)

if __name__ == "__main__":
    raised((255, 255, 255), (30, 30, 34), 0.3, 120, 20).save("yowo-light.png")       # 黑字凸起
    raised((30, 30, 34), (240, 240, 244), 0.6, 15, 90).save("yowo-dark.png")         # 白字凸起
    flat((0, 0, 0), (255, 255, 255)).save("yowo-tinted.png")                          # 着色、清透：黑底白字，系统自己上色
    print("ok")
