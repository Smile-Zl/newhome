"""界面上的中文，英文表里漏了哪句：python tools/strings_missing.py
只看写法上一定会翻译的：String(localized: "…")、Text("…")、Button("…")、Label("…")、.navigationTitle("…") 这些。
插值照系统的规矩换成 %@ 或 %lld，两种都查一遍（光看代码分不出是字还是数）"""
import re, sys, glob, itertools, subprocess
from pathlib import Path

root = Path(__file__).resolve().parent.parent
keys = {}
for f in glob.glob(str(root / 'design/界面文字*.tsv')):
    for l in open(f, encoding='utf-8'):
        p = l.rstrip('\n').split('\t')
        for k in p[1:3] if len(p) >= 4 else []:      # 第三列是改后的中文，有就用它
            if k: keys.setdefault(k.replace('\\n', '\n').replace('\\"', '"'), p[0])
call = re.compile(r'(?:String\(localized:|(?<![\w.])(?:Text|Button|Label|Toggle|Picker|TextField|SecureField|Section|LabeledContent|Menu|ColorPicker|DatePicker|Link|ProgressView|Tab)\(|\.(?:navigationTitle|accessibilityLabel|accessibilityHint|accessibilityValue|alert|confirmationDialog|help|badge)\()\s*"')

def literal(s, i):
    """从开头的引号后面读到收尾的引号：回（各段字, 几个插值, 结尾）"""
    parts, now, exprs = [], '', []
    while s[i] != '"':
        if s[i] == '\\' and s[i + 1] == '(':
            depth, i, quote = 1, i + 2, False
            start = i
            while depth:      # 括号里可能还有引号和括号
                c = s[i]
                if c == '"': quote = not quote
                elif not quote and c == '(': depth += 1
                elif not quote and c == ')': depth -= 1
                i += 1
            parts.append(now); now = ''; exprs.append(s[start:i - 1].strip())
        elif s[i] == '\\':
            now += {'n': '\n', 't': '\t'}.get(s[i + 1], s[i + 1]); i += 2
        else: now += s[i]; i += 1
    return parts + [now], exprs

bad = 0
for f in sorted(glob.glob(str(root / 'app/Sources/*.swift')) + glob.glob(str(root / 'app/Shared/*.swift')) + glob.glob(str(root / 'app/Widgets/*.swift')) + glob.glob(str(root / 'app/Share/*.swift'))):
    s = open(f, encoding='utf-8').read()
    for m in call.finditer(s):
        line = s.count('\n', 0, m.start()) + 1
        if s.startswith('""', m.end() - 1) or '//' in s[s.rfind('\n', 0, m.start()) + 1:m.start()]: continue
        try: parts, exprs = literal(s, m.end())
        except IndexError: continue
        if not re.search(r'[\u4e00-\u9fff]', ''.join(parts)): continue
        n = len(parts) - 1
        esc = [p.replace('%', '%%') if n else p for p in parts]
        def join(ps, ks): return ps[0] + ''.join(k + p for k, p in zip(ks, ps[1:]))
        tries = [join(q, ks) for q in (esc, parts) for ks in itertools.product(['%@', '%lld', '%f', '%lf'][:2 if n > 3 else 4], repeat=n)]
        if not any(t in keys for t in tries):
            bad += 1; print(f'{Path(f).name}:{line}  {join(parts, ["%@"] * n)!r}')
        # 一看就是整数的（….count、写明 Int 的变量），表里得是 %lld：写成 %@ 系统认不出是同一句，英文界面会露出中文（12-28）
        ints = [bool(re.search(r'\.count$|^Int\(', e) or re.fullmatch(r'\w+', e) and re.search(rf'\b{e} = [^\n,]*\.count\b(?!\w)|\b{e}: Int\b', s[max(0, m.start() - 1500):m.start()])) for e in exprs]
        hits = [ks for ks in itertools.product(['%@', '%lld', '%f', '%lf'][:2 if n > 3 else 4], repeat=n) if join(parts, ks) in keys or join(esc, ks) in keys]
        if hits and any(ints) and not any(all(k == '%lld' for k, i in zip(ks, ints) if i) for ks in hits):
            bad += 1; print(f'{Path(f).name}:{line}  数字要写成 %lld：{join(parts, hits[0])!r}')
# 表改了、翻译文件没重新生成：英文界面会露出中文、用着旧译文
stale = subprocess.run([sys.executable, '-X', 'utf8', str(root / 'tools/strings.py'), '--check'], capture_output=True, text=True, encoding='utf-8')
if stale.returncode: bad += 1; print((stale.stdout + stale.stderr).strip() + '\n先跑 tools/strings.py')
print(f'漏 {bad} 句')
