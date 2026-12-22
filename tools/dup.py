# 没有本地 Mac：推上去之前先查同一个类型里有没有撞名的属性（12-23 撞过一次，白等二十多分钟）。用法：python -X utf8 tools/dup.py
# Home.shared（枚举 Helper 里的）和 helperReady（#if 两份）是正常的
import re,glob,collections
T=collections.defaultdict(list)
for f in glob.glob('app/Sources/*.swift'):
    cur=None
    for n,l in enumerate(open(f,encoding='utf-8'),1):
        m=re.match(r'^(?:@\w+(?:\([^)]*\))? )*(?:nonisolated |private |fileprivate |final |indirect )*(class|struct|enum|extension) (\w+(?:\.\w+)*)',l)
        if m: cur=m.group(2)
        m=re.match(r'^    (?:@\w+(?:\([^)]*\))? )*((?:private(?:\(set\))? |fileprivate |static |nonisolated(?:\(unsafe\))? |weak |lazy )*)(?:var|let) (\w+)',l)
        if m and cur: T[(cur,'static' in m.group(1),m.group(2))].append(f'{f}:{n}')
for k,v in T.items():
    if len(v)>1: print(k,v)
