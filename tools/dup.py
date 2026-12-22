# 没有本地 Mac：推上去之前先查撞名（12-23 撞过两次，各白等二十多分钟）：同一个类型里的属性、参数一样的方法，最外层的类型。用法：python -X utf8 tools/dup.py
# Home.shared（枚举 Helper 里的）和 helperReady（#if 两份）是正常的
import re,glob,collections
T=collections.defaultdict(list)
mods=r'(?:@\w+(?:\([^)]*\))? )*(?:nonisolated |private |fileprivate |final |indirect |public )*'
for f in glob.glob('app/Sources/*.swift')+glob.glob('app/Shared/*.swift'):      # Shared 跟 App 编在一个模块里
    cur=None; raw=False
    for n,l in enumerate(open(f,encoding='utf-8'),1):
        if raw:
            if '"""' in l: raw=False
            continue
        if l.count('"""')==1: raw=True
        m=re.match(r'^'+mods+r'(class|struct|enum|actor|protocol|typealias|extension) (\w+(?:\.\w+)*)',l)
        if m:
            cur=m.group(2)
            if m.group(1)!='extension': T[('类型',m.group(2))].append(f'{f}:{n}')
        m=re.match(r'^    (?:@\w+(?:\([^)]*\))? )*((?:private(?:\(set\))? |fileprivate |static |nonisolated(?:\(unsafe\))? |weak |lazy )*)(?:var|let) (\w+)',l)
        if m and cur: T[(cur,'static' in m.group(1),m.group(2))].append(f'{f}:{n}')
        m=re.match(r'^    (?:@\w+(?:\([^)]*\))? )*((?:private |fileprivate |static |nonisolated |mutating |override |final )*)func (\w+)(?:<[^>]*>)?\((.*)$',l)
        if m and cur:
            depth=0; args=''; 
            for c in '('+m.group(3):
                depth+=c in '([{'; depth-=c in ')]}'
                args+=c
                if depth==0: break
            # 只比参数的名字和类型：默认值不算
            sig=re.sub(r'\s*=\s*[^,()]*(\([^)]*\))?','',args)
            sig=re.sub(r'(\w+)(?: \w+)?:',r'\1:',sig)
            T[(cur,'static' in m.group(1),m.group(2)+sig)].append(f'{f}:{n}')
for k,v in T.items():
    if len(v)>1: print(k,v)
