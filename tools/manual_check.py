"""核对说明书（app/Manual/manual.md）：一条一个功能，「」里的叫法必须是界面上真有的字，而且有英文。
界面上的字改了、说明书没跟着改，AI 就会带错路。用法：python tools/manual_check.py"""
import glob, json, re, sys

text = open('app/Manual/manual.md', encoding='utf-8').read()
keys, en = set(), {}
for f in ('app/Sources/Localizable.xcstrings',):      # App 里查英文叫法只查这一张；分享页、手表上的叫法，说明书提到的也要在这张里有
    for k, v in json.load(open(f, encoding='utf-8'))['strings'].items():
        loc = v.get('localizations', {})
        zh = loc.get('zh-Hans', {}).get('stringUnit', {}).get('value', k)
        keys.add(zh); en.setdefault(zh, loc.get('en', {}).get('stringUnit', {}).get('value') or ('（复数）' if 'en' in loc else None))
for f in glob.glob('app/Presets/*.html'):      # 自带小应用里的字：写在它自己的中英对照表里（L=EN?{…}）
    m = re.search(r'L=EN\?(\{.*?\}):\{\}', open(f, encoding='utf-8').read())
    for k, v in (json.loads(m.group(1)) if m else {}).items(): keys.add(k); en.setdefault(k, v)
code = '\n'.join(open(f, encoding='utf-8').read() for d in ('Sources', 'Shared', 'Widgets', 'Share', 'Watch') for f in glob.glob(f'app/{d}/*.swift'))

bad = 0
def say(*a):
    global bad; bad += 1; print(*a)

if not text.startswith('## '): say('开头不是「## 标题」')
titles = []
for part in re.split(r'(?m)^## ', text)[1:]:
    title, _, body = part.partition('\n'); title, body = title.strip(), body.strip()
    if title in titles: say('标题重了：', title)
    titles.append(title)
    if not body: say('没有正文：', title)
    if len(body) > 320: say(f'太长（{len(body)} 字）：', title)
    if re.search(r'(?m)^#', body): say('正文里有别的标题：', title)
    for w in dict.fromkeys(re.findall(r'「([^「」]+)」', body)):
        if w in keys: 
            if not en.get(w): say(f'{title}：「{w}」没有英文')
        elif f'"{w}"' in code: say(f'{title}：「{w}」只在代码里有，没进翻译表')
        else: say(f'{title}：「{w}」界面上没有这个叫法')
print(f'{len(titles)} 条，{len(text)} 字，{bad} 处要看')
sys.exit(1 if bad else 0)
