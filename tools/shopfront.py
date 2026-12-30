"""商店图：把测试机截的画面（testZShop）排上标题，做成能直接传 App Store 的样子。
python tools/shopfront.py 截图文件夹 放哪
尺寸照苹果 2026-12 的要求：iPhone 1206×2622，iPad 13 寸 2064×2752；没有透明。字体用开源的 Noto Sans SC。"""
import os, sys
from PIL import Image, ImageDraw, ImageFilter, ImageFont

src, dst = sys.argv[1], sys.argv[2]
PAGES = [('home', '你的 AI，你的空间', 'Your AI, your space'),
         ('act', '说一句，就安排好', 'Say it once. Done.'),
         ('app', '需要什么工具，让它做', 'Need a tool? Just ask.'),
         ('computer', '费时的事，交给电脑', 'Let your computer do it'),
         ('memory', '它记得，你随时能改', 'Memory you control'),
         ('group', '几个 AI，一起商量', 'Several AIs, one chat'),
         ('look', '换成喜欢的样子', 'Make it yours')]
SIZE = {'iPhone': (1206, 2622), 'iPad': (2064, 2752)}
GROUND, INK, EDGE = '#F5F5F7', '#1D1D1F', '#1D1D1F'
FONT = 'C:/Windows/Fonts/Noto Sans SC Medium (TrueType).otf'


def round_mask(size, r):
    m = Image.new('L', (size[0] * 2, size[1] * 2), 0)      # 画大一倍再缩，边不毛
    ImageDraw.Draw(m).rounded_rectangle((0, 0, size[0] * 2 - 1, size[1] * 2 - 1), r * 2, fill=255)
    return m.resize(size, Image.LANCZOS)


def fit(titles, kind):
    """这一套标题用同一个字号：最长的那句放得下为准"""
    W, n = SIZE[kind][0], 104 if kind == 'iPhone' else 132
    d = ImageDraw.Draw(Image.new('RGB', (8, 8)))
    while any((lambda b: b[2] - b[0])(d.textbbox((0, 0), t, font=ImageFont.truetype(FONT, n))) > W * .86 for t in titles): n -= 2
    return n


def one(shot, title, kind, n):
    W, H = SIZE[kind]
    phone = kind == 'iPhone'
    out = Image.new('RGB', (W, H), GROUND)
    top, side, ring = (int(H * .155), int(W * .1), 16) if phone else (int(H * .135), int(W * .09), 26)
    w = W - side * 2
    h = round(shot.height * w / shot.width)
    r = round(w * (.145 if phone else .032))
    body = (w + ring * 2, h + ring * 2)
    x, y = side - ring, top
    shade = Image.new('L', (W, H), 0)
    ImageDraw.Draw(shade).rounded_rectangle((x + 10, y + 34, x + body[0] - 10, y + body[1] + 20), r + ring, fill=70)
    out.paste(Image.new('RGB', (W, H), '#8A8A92'), (0, 0), shade.filter(ImageFilter.GaussianBlur(44)))
    out.paste(Image.new('RGB', body, EDGE), (x, y), round_mask(body, r + ring))
    out.paste(shot.resize((w, h), Image.LANCZOS), (x + ring, y + ring), round_mask((w, h), r))
    d, f = ImageDraw.Draw(out), ImageFont.truetype(FONT, n)
    a, _, c, _ = d.textbbox((0, 0), title, font=f)
    d.text(((W - (c - a)) / 2 - a, top / 2 + H * .012), title, font=f, fill=INK, anchor='lm')      # 按字的基线对齐，几张的标题一样高
    return out


made = 0
for kind in SIZE:
    sizes = {'中': fit([p[1] for p in PAGES], kind), '英': fit([p[2] for p in PAGES], kind)}
    for i, (page, zh, en) in enumerate(PAGES, 1):
        for lang, title in (('中', zh), ('英', en)):
            p = os.path.join(src, f'商-{kind}-{lang}-{page}.png')
            if not os.path.exists(p): continue
            os.makedirs(os.path.join(dst, kind + '-' + lang), exist_ok=True)
            one(Image.open(p).convert('RGB'), title, kind, sizes[lang]).save(os.path.join(dst, kind + '-' + lang, f'{i}-{page}.png'), optimize=True)
            made += 1
print('做了', made, '张')

# 手表：测试机另外截的（watch-语言-页.png），原样收，不排标题
for lang, code in (('中', 'zh-Hans'), ('英', 'en')):
    for i, page in enumerate(('ask', 'today', 'heart'), 1):
        p = os.path.join(src, f'watch-{code}-{page}.png')
        if not os.path.exists(p): continue
        os.makedirs(os.path.join(dst, '手表-' + lang), exist_ok=True)
        Image.open(p).convert('RGB').save(os.path.join(dst, '手表-' + lang, f'{i}-{page}.png'), optimize=True)

# 总览：一种设备一张，上排中文、下排英文，挑图时看
for kind, w in (('iPhone', 400), ('iPad', 440), ('手表', 416)):
    rows = [[Image.open(os.path.join(d, f)) for f in sorted(os.listdir(d))] for d in (os.path.join(dst, f'{kind}-{l}') for l in '中英') if os.path.isdir(d)]
    if not rows: continue
    h, gap = round(rows[0][0].height * w / rows[0][0].width), 32
    wall = Image.new('RGB', (max(map(len, rows)) * (w + gap) + gap, len(rows) * (h + gap) + gap), '#D9D9DE')
    for y, row in enumerate(rows):
        for x, im in enumerate(row): wall.paste(im.resize((w, h), Image.LANCZOS), (gap + x * (w + gap), gap + y * (h + gap)))
    os.makedirs(os.path.join(dst, '总览'), exist_ok=True)
    wall.save(os.path.join(dst, '总览', kind + '.png'), optimize=True)
