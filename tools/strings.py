# 界面文字：design/界面文字.tsv → 各个 target 的翻译文件（.xcstrings），顺便把改过的中文改进代码里
# 表的四列（design/界面文字*.tsv 都读）：在哪（Sources / Widgets / Share / Watch / InfoPlist:Sources … / AppShortcuts）、原文（苹果导出的那个键）、改后中文（空着就是不改）、English
# 英文要分单复数的写成 one:…|other:…（只对一个 %lld 的句子）
# 用法：python tools/strings.py [--apply-zh | --check]   --check 只看翻译文件跟表对不对得上。不带参数只生成翻译文件；带 --apply-zh 先把中文改进 Swift 里（只改没有 %@ 这类占位的）
import json, sys, re, pathlib, collections

root = pathlib.Path(__file__).resolve().parent.parent
app = root / 'app'
table = root / 'design' / '界面文字.tsv'

rows = []
lines = []
for t in sorted(table.parent.glob('界面文字*.tsv')):      # 主表加上后来补的几张（界面文字-a.tsv 这样）
    lines += t.read_text(encoding='utf8').splitlines()
for n, line in enumerate(lines, 1):
    if not line.strip() or line.startswith('#'):
        continue
    parts = line.split('\t')
    if len(parts) != 4:
        sys.exit(f'第 {n} 行不是四列：{line[:60]}')
    where, key, zh, en = parts
    rows.append((where, key.replace('\\n', '\n'), zh.replace('\\n', '\n'), en.replace('\\n', '\n')))

# 一、把改过的中文改进代码里（原文出现在 Swift 字符串里的地方原样换掉，测试里的也换）
if '--apply-zh' in sys.argv:
    files = [p for d in ('Sources', 'Widgets', 'Share', 'Watch', 'Shared', 'UITests', 'Tests') for p in (app / d).rglob('*.swift')]
    texts = {p: p.read_text(encoding='utf8') for p in files}
    todo = []
    for where, key, zh, en in rows:
        if not zh or zh == key or where.startswith('InfoPlist') or where == 'AppShortcuts':
            continue
        if re.search(r'%(@|lld|ld|d|f|\.\d+f|\d\$@|\d\$lld)', key):
            todo.append(key)      # 带占位的：代码里是 \(…)，手改
            continue
        old = '"' + key.replace('\\', '\\\\').replace('"', '\\"').replace('\n', '\\n') + '"'
        new = '"' + zh.replace('\\', '\\\\').replace('"', '\\"').replace('\n', '\\n') + '"'
        hit = 0
        for p in files:
            c = texts[p].count(old)
            if c:
                texts[p] = texts[p].replace(old, new)
                hit += c
        if not hit:
            todo.append(key)
    for p in files:
        if texts[p] != p.read_text(encoding='utf8'):
            p.write_text(texts[p], encoding='utf8', newline='\n')
    if todo:
        print('这些要手改：')
        for k in todo:
            print('  ', k)

# 二、生成翻译文件：键是改后的中文（没改就是原文）
def unit(value):
    return {'stringUnit': {'state': 'translated', 'value': value}}

def english(en):
    if en.startswith('one:') and '|other:' in en:
        one, other = en[4:].split('|other:', 1)
        return {'variations': {'plural': {'one': unit(one), 'other': unit(other)}}}
    return unit(en)

catalogs = collections.defaultdict(dict)
for where, key, zh, en in rows:
    if not en:
        continue
    named = re.fullmatch(r'[a-z][A-Za-z0-9_.]*\.[A-Za-z0-9_.]+', key) is not None      # 「theme.defaultName」这种编号键：改后中文那列是中文原文
    plist = where.startswith('InfoPlist:') and re.fullmatch(r'(NS|CF|UI)[A-Za-z]+', key) is not None      # 权限说明这些：系统按编号找，不是按中文原句
    k = key if named or plist else (zh or key)
    if where.startswith('InfoPlist:'):
        target, name = where.split(':', 1)[1], 'InfoPlist'
    elif where == 'AppShortcuts':
        target, name = 'Sources', 'AppShortcuts'
    else:
        target, name = where, 'Localizable'
    loc = {'en': english(en)}
    if (named or plist) and zh:
        loc['zh-Hans'] = unit(zh)
    if not plist and name != 'AppShortcuts' and 'zh-Hans' not in loc:
        loc['zh-Hans'] = unit(k)      # 中文也写全：垫底的是英文，中文这份缺了哪句，系统可能拿英文补
    catalogs[(target, name)][k] = {'localizations': loc}

stale = []
for (target, name), strings in catalogs.items():
    out = app / target / f'{name}.xcstrings'
    text = json.dumps({'sourceLanguage': 'zh-Hans', 'strings': dict(sorted(strings.items())), 'version': '1.0'}, ensure_ascii=False, indent=2) + '\n'
    if '--check' in sys.argv:      # 只比不写：跟表对不上的说出来
        if not out.exists() or out.read_text(encoding='utf8') != text: stale.append(str(out.relative_to(root)))
        continue
    out.write_text(text, encoding='utf8', newline='\n')
    print(f'{out.relative_to(root)}：{len(strings)} 条')
if stale: sys.exit('翻译文件没跟上表：' + '、'.join(stale))
