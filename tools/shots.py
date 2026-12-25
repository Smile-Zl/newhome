import sys, json, os, shutil, subprocess
from PIL import Image
out = sys.argv[1]; shutil.rmtree(out, ignore_errors=True); os.makedirs(out)
g = lambda p: subprocess.run(['git', 'show', 'origin/ci:' + p], capture_output=True).stdout
ims = []
for t in json.loads(g('shots/manifest.json')):
    for a in t['attachments']:
        n = a['suggestedHumanReadableName'].split('_')[0]
        n = ''.join('-' if c in '<>:"/\\|?*' or ord(c) < 32 else c for c in n).strip() or 'shot'      # Windows 上不能当文件名的字换掉
        # 名字不是数字开头的（家-、标签- 那几张）也取下来，排在后面
        p = f'{out}/{n}.png'; open(p, 'wb').write(g('shots/' + a['exportedFileName'])); ims.append(((int(''.join(c for c in n.split('-')[0] if c.isdigit()) or 0) if n[0].isdigit() else 1000), p))
def ok(p):
    try: return Image.open(p).convert('RGB')
    except Exception: return None
ims = [i for i in (ok(p) for _, p in sorted(ims)) if i]
if not ims: print('没有截图'); sys.exit(0)
w = 400; h = round(w * ims[0].height / ims[0].width); c = 4
for k in range(0, len(ims), c * 2):
    part = ims[k:k + c * 2]; s = Image.new('RGB', (c * (w + 12), ((len(part) + c - 1) // c) * (h + 12)), (120, 120, 120))
    for i, m in enumerate(part): s.paste(m.resize((w, h), Image.LANCZOS), (i % c * (w + 12), i // c * (h + 12)))
    s.save(f'{out}/sheet{k // (c * 2)}.png')
print(len(ims))
