# 电脑程序的图标：用深色那版（跟屏幕顶上的岛一个颜色，白桌面、黑桌面上都看得清），切圆角。小的几号笔画加粗、放大，不然糊成一团
# 用法：python make_ico.py  →  ../../host/winres/yowo.ico，再在 host 里跑 tools 里说的 go-winres
import os
from PIL import Image, ImageDraw
from make_yowo import flat
os.makedirs('../../host/winres', exist_ok=True)
def tile(im, n):
    k = 8; w = n * k; im = im.resize((w, w), Image.LANCZOS).convert('RGBA'); m = Image.new('L', (w, w), 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, w - 1, w - 1), w * .22, fill=255); im.putalpha(m); return im.resize((n, n), Image.LANCZOS)
big = Image.open('yowo-dark.png').crop((132, 132, 892, 892)); small = flat((30, 30, 34), (245, 245, 248), weight=44, scale=1.95)
all = [tile(small if n <= 40 else big, n) for n in (16, 20, 24, 32, 40, 48, 64, 128, 256)]
all[-1].save('../../host/winres/yowo.ico', sizes=[i.size for i in all], append_images=all[:-1])
s = Image.new('RGB', (900, 300), (255, 255, 255)); ImageDraw.Draw(s).rectangle((0, 150, 900, 300), fill=(32, 32, 32))
for y in (10, 160):
    x = 10
    for i in all[:8]: s.paste(i, (x, y), i); x += i.width + 14
s.save('ico-look.png')
