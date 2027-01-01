"""自己做的应用怎么同步（app/Sources/SyncWorks.swift 账本那一层），照着搬成 Python，随机跑几万组：
两三台设备，做应用、记一笔、改开关、改代码、改成背景又改回来、删、开着、断网、半路被杀、乱序。看丢没丢、几台一不一样、停不停得下来。
跑：python tools/syncmodel.py 1 1000（从第几号到第几号，一号跑七种）。没过的会列出号，再用 run(号, 步数, 几台, True) 看每一步。
改合并的规矩：先改这里跑过，再动 Swift。两边要一样。"""
import random, hashlib, json, copy, sys
DEPTH=24
def H(s): return hashlib.sha256(s.encode()).hexdigest()[:12]
class Work:
    __slots__=('name','made','date','html','data','frm','apart')
    def __init__(s,name,html,data,date=0,frm=(),apart=()): s.name,s.html,s.data,s.date,s.frm,s.apart,s.made=name,html,dict(data),date,list(frm),list(apart),0
    def cp(s): return Work(s.name,s.html,s.data,s.date,s.frm,s.apart)
    @property
    def mark(s): return H(json.dumps([s.name,s.html,sorted(s.data.items())],ensure_ascii=False))
    @property
    def line(s): return s.frm+[s.mark]
    @property
    def scene(s): return s.html[0]=='S'      # 动态背景：算进代码里，改成背景、改回应用都是新的一版
def later(frm,one): return ([x for x in frm if x!=one]+[one])[-DEPTH:]
def union(a,b):
    seen=set(); out=[]
    for x in reversed(a+b):
        if x not in seen: seen.add(x); out.append(x)
    return list(reversed(out[:DEPTH]))
def author(s): return s.split('-')[-1]
def known(*all):
    top={}
    for s in ','.join(all).split(','):
        if s and s>top.get(author(s),''): top[author(s)]=s
    return ','.join(sorted(top.values()))
class Op:
    __slots__=('id','tag','stamp','born','dead','body')
    def __init__(s,id,tag,stamp,born,dead=False,body=None): s.id,s.tag,s.stamp,s.born,s.dead,s.body=id,tag,stamp,born,dead,body
    def cp(s): return Op(s.id,s.tag,s.stamp,s.born,s.dead,s.body)
    @property
    def name(s): return s.id+'.'+s.tag
def knows(w,stamp):
    who=author(stamp)
    return (author(w.stamp)==who and w.stamp>=stamp) or any(author(x)==who and x>=stamp for x in w.born.split(',') if x)
def buried(o,w): return o.dead and w is not None and w.mark in (o.body or [])
def small(s): return s in('[]','{}','""') or (len(s)<=32 and all(c.isascii() and (c.isalnum() or c in '"-+_.:/#%') for c in s))
def merge(a,b,base,lt):
    def pick(x,y,o,has): 
        if x==y: return x
        if has and o==x: return y
        if has and o==y: return x
        return x if lt else y
    one,two=a.html,b.html; bc=base['html'] if base else None
    if one==two or (base and bc==two): code=a
    elif base and bc==one: code=b
    else: code=a if (a.date,one)>=(b.date,two) else b
    if one!=two and a.data!=b.data and bc!=one and bc!=two: return None
    w=Work(pick(a.name,b.name,base and base['name'],bool(base)),code.html,{},code.date)
    for k in sorted(set(a.data)|set(b.data)):
        x,y=a.data.get(k),b.data.get(k); o=base['data'].get(k) if base else None
        if x==y or (base and o==y): v=x
        elif base and o==x: v=y
        elif x is not None and y is not None:
            if not(small(x) and small(y)): return None
            v=x if lt else y
        else: v=x if x is not None else y
        if v is not None: w.data[k]=v
    w.frm=union(a.frm+b.frm,[a.mark,b.mark]); w.apart=union(a.apart,b.apart)
    return w
class Node:
    def __init__(s,op,face='',mask='',sent=False,applied=True,placed=False): s.op,s.face,s.mask,s.sent,s.applied,s.placed,s.was=op,face,mask,sent,applied,placed,[]
    def cp(s): n=Node(s.op.cp(),s.face,s.mask,s.sent,s.applied,s.placed); return n
class Snag(Exception): pass
T=[0]
class Wire:
    def __init__(s,rng): s.ops={}; s.log=[]; s.n=0; s.flaky=0; s.chunk=400; s.age=0; s.rng=rng
    def trip(s):
        if s.rng.random()<s.flaky: raise Snag
    def note(s,x): s.n+=1; s.log.append((s.n,x))
    def changes(s,tok):
        s.trip()
        if tok and tok[0]!=s.age: raise StopIteration
        frm=tok[1] if tok else 0; last={}
        for n,x in s.log:
            if n>frm: last[x]=n
        al=sorted(last.items(),key=lambda t:t[1]); some=al[:s.chunk]; more=len(al)>s.chunk
        ops=[s.ops[x].cp() for x,_ in some if x in s.ops]; s.rng.shuffle(ops)
        return ops,(s.age,some[-1][1] if more else s.n),more
    def put(s,ops):
        s.trip(); kept=set()
        for o in ops:
            if s.rng.random()<s.flaky/4:
                if s.rng.random()<.5: return kept
                raise Snag
            if o.name not in s.ops: s.ops[o.name]=o.cp(); s.note(o.name)
            kept.add(o.name)
        return kept
    def drop(s,names):
        s.trip()
        for x in names:
            if s.ops.pop(x,None): s.note(x)
        return set(names)
class Book:
    def __init__(s,dev): s.dev=dev; s.ms=0; s.c=0; s.nodes={}; s.pasts={}; s.aside={}; s.aparts={}; s.trash={}; s.token=None; s.primed=False
    def snap(s): return copy.deepcopy((s.ms,s.c,{k:(v.cp(),v.op.body) for k,v in s.nodes.items()},s.pasts,s.aside,s.aparts,s.trash,s.token,s.primed))
    def tick(s):
        t=T[0]
        if t>s.ms: s.ms,s.c=t,0
        else: s.c+=1
        return f'{s.ms:013d}-{s.c:05d}-{s.dev}'
    def see(s,st):
        p=st.split('-'); m,c=int(p[0]),int(p[1])
        if m>s.ms or (m==s.ms and c>s.c): s.ms,s.c=m,c
    def stamp(s,at): return f'{at or 0:013d}-00000-{s.dev}'
    def write(s,id,n):
        for t in n.was:
            if t!=n.op.tag: s.trash[id+'.'+t]=id
        n.was=[]; s.nodes[id]=n
    def get(s,id): return s.nodes[id].cp() if id in s.nodes else None
    def keep(s,id,w,over=None):
        st=s.tick()
        if w.apart: s.aparts[id]=union(s.aparts.get(id,[]),w.apart)
        p=s.pasts.setdefault(id,[]); p.insert(0,dict(mark=w.mark,frm=list(w.frm),name=w.name,html=w.html,data=dict(w.data)))
        s.pasts[id]=[x for i,x in enumerate(p) if not(i>=24 or (i>=1 and over is not None and x['mark']==over))]
    def base(s,id,a,b):
        x,y=set(a.line),set(b.line)
        for p in s.pasts.get(id,[]):
            if p['mark'] in x and p['mark'] in y: return p
        return None
    def fork(s,id,w,stamp):
        new='F'+H(id+w.mark); c=w.cp()
        if not c.name.endswith('副'): c.name+='副'
        c.frm=later(w.frm,w.mark); c.apart=[]
        s.aparts[id]=later(s.aparts.get(id,[]),w.mark)
        if new not in s.nodes: s.write(new,Node(Op(new,s.tick(),stamp,stamp,False,c.cp()),applied=False))
        return new,c
    def turn(s,n,body,stamp,knowing,dead=False):
        n.was.append(n.op.tag); n.op=Op(n.op.id,s.tick(),stamp,knowing,dead,body.cp() if isinstance(body,Work) else body); n.sent=False; s.see(stamp)
    def noteWork(s,id,now,at,based=None):
        had=s.get(id)
        seen=(had.mask or s.stamp(0)) if had else s.stamp(0); last=(s.pasts.get(id) or [None])[0]
        def when(old):
            t=s.stamp(at); return t if t[:19]>old[:19] else s.tick()
        if now is None:
            if not had: return
            n=had; s.aside.pop(id,None)
            if not n.op.dead:
                if not n.applied: n.placed,n.face=False,''; return s.write(id,n)
                t=when(n.op.stamp); s.turn(n,union(s.aparts.get(id,[]),later(last['frm'],last['mark']) if last else []),t,seen,True); n.mask=known(seen,t)
            n.face,n.applied,n.placed='',True,False; s.write(id,n); s.pasts.pop(id,None); return
        w=now.cp(); mark=w.mark
        w.frm=(list(last['frm']) if last['mark']==mark else later(last['frm'],last['mark'])) if last else []
        w.apart=list(s.aparts.get(id,[]))
        if not had:
            t=s.stamp(at); tag=s.tick(); s.see(t)
            n=Node(Op(id,tag,t,s.stamp(0),False,w.cp()),mark,t,placed=True); s.write(id,n); return s.keep(id,w)
        n=had
        if n.placed and n.face==mark: return
        far=n.op.cp(); there=None if far.dead else far.body; was=n.face; kn=n.placed
        n.face,n.placed=mark,True
        s.keep(id,w,there.mark if (n.applied and not n.sent and there) else None)
        if there and there.mark==mark: return s.write(id,n)
        if n.applied:
            t=when(far.stamp); s.turn(n,w,t,seen); n.mask=known(seen,t); return s.write(id,n)
        t=s.stamp(at); al=known(seen,t,far.born,far.stamp); n.mask=known(seen,t)
        if not there:
            if not kn and buried(far,w): return s.write(id,n)
            nw=when(far.stamp); s.turn(n,w,nw,al); n.applied=True; n.mask=known(al,nw); return s.write(id,n)
        a=s.aside.get(id)
        if a and a['mine']==was:
            k=s.get(a['copy'])
            if k and not k.op.dead and k.op.body.mark==a['theirs']:
                old=k.op.body; c=w.cp(); c.name=old.name; c.frm=later(old.frm,old.mark)
                s.turn(k,c,s.tick(),known(k.mask,k.op.born,k.op.stamp)); k.applied=False; s.write(a['copy'],k)
                s.aside[id]=dict(copy=a['copy'],mine=mark,theirs=c.mark); return s.write(id,n)
        lt=t>far.stamp; both=merge(w,there,s.base(id,w,there),lt)
        if both:
            if both.mark!=there.mark:
                s.turn(n,both,s.tick(),al); n.applied=both.mark==mark
                if n.applied: n.mask=known(al,n.op.stamp)
        elif lt:
            s.fork(id,there,far.stamp); w.apart=list(s.aparts[id]); s.turn(n,w,t,al); n.applied=True; n.mask=known(al,t)
        else:
            new,c=s.fork(id,w,t); s.aside[id]=dict(copy=new,mine=mark,theirs=c.mark)
        s.write(id,n)
    def landed(s,id,tag):
        n=s.get(id)
        if n and not n.applied and not n.op.dead and n.op.tag==tag: s.laid(id,tag,n.op.body.mark)
    def missing(s,here):
        for id in list(s.nodes):
            n=s.get(id)
            if n.placed and not n.op.dead and id not in here: n.applied,n.placed,n.face,n.mask=False,False,'',''; s.write(id,n)
    def take(s,ops,tok):
        for r in ops:
            s.see(r.tag); s.see(r.stamp); o=s.get(r.id)
            if not o: s.write(r.id,Node(r.cp(),sent=True,applied=False)); continue
            n=o.cp(); n.was=[]
            if o.op.tag==r.tag: n.sent=True; s.write(r.id,n); continue
            a=None if o.op.dead else o.op.body; b=None if r.dead else r.body
            win=(r.stamp,r.tag)>(o.op.stamp,o.op.tag)
            if o.op.dead and r.dead:
                def covers(p,q): return set(q.body)<=set(p.body) and all(knows(p,x) for x in q.born.split(',') if x)
                x,y=covers(o.op,r),covers(r,o.op)
                if not x and not y:
                    n.was.append(r.tag); s.turn(n,union(o.op.body,r.body),s.tick(),known(o.op.born,o.op.stamp,r.born,r.stamp),True); n.applied=not n.placed; s.write(r.id,n); continue
                if x!=y: win=y
            elif (o.op.dead!=r.dead or (a and a.mark)!=(b and b.mark)) and r.stamp!=o.op.stamp:
                if knows(r,o.op.stamp) or buried(r,a): win=True
                elif knows(o.op,r.stamp): win=False
                elif buried(o.op,b):
                    n.was.append(r.tag); s.turn(n,o.op.body,s.tick(),known(o.op.born,o.op.stamp,r.born,r.stamp),True); n.applied=not n.placed; s.write(r.id,n); continue
                else:
                    lt=o.op.stamp>r.stamp; al=known(o.op.born,o.op.stamp,r.born,r.stamp)
                    both=a or b
                    if a and b: both=merge(a,b,s.base(r.id,a,b),lt)
                    if both:
                        n.was.append(r.tag); s.turn(n,both,s.tick(),al); n.applied=n.placed and both.mark==n.face
                        if n.applied: n.mask=known(n.mask,al,n.op.stamp); s.keep(r.id,both)
                        s.write(r.id,n); continue
                    win=not lt
                    if a and b:
                        new,c=s.fork(r.id,b if lt else a,r.stamp if lt else o.op.stamp)
                        if win and n.placed and n.face==a.mark: s.aside[r.id]=dict(copy=new,mine=a.mark,theirs=c.mark)
            if win and a and b and a.mark in b.apart and n.placed and n.face==a.mark and r.id not in s.aside:
                new,c=s.fork(r.id,a,o.op.stamp); s.aside[r.id]=dict(copy=new,mine=a.mark,theirs=c.mark)
            if win: n.was.append(o.op.tag); n.op=r.cp(); n.sent=True
            else: n.was.append(r.tag)
            x=b if win else a
            n.applied=(not n.placed) if n.op.dead else bool(n.placed and x and x.mark==n.face)
            if n.applied: n.mask=known(n.mask,o.op.born,o.op.stamp,r.born,r.stamp)
            s.write(r.id,n)
        s.token=tok
    def laid(s,id,tag,mark):
        n=s.get(id)
        if n.op.tag!=tag: return
        n.applied,n.placed,n.face,n.mask=True,mark is not None,mark or '',known(n.mask,n.op.born,n.op.stamp); s.write(id,n); s.aside.pop(id,None)
        if mark is not None and not n.op.dead: s.keep(id,n.op.body)
        else: s.pasts.pop(id,None)
class Stop(Exception): pass
class Rig:
    def __init__(s,name,wire): s.name,s.wire,s.book=name,wire,Book(name*8); s.apps={}; s.frozen={}; s.based={}; s.at={}; s.bin=set(); s.open=set()
    def pull(s):
        again=False
        while True:
            try: ops,tok,more=s.wire.changes(s.book.token)
            except StopIteration:
                if again: raise
                again=True; s.book.token=None; continue
            s.book.take(ops,tok)
            if not more: return
    def push(s):
        b=s.book
        def sweep():
            while True:
                unsent=any(not n.sent for n in b.nodes.values())
                old=[x for x,i in b.trash.items() if (i not in b.nodes or b.nodes[i].sent) and not unsent][:200]
                if not old: return
                gone=s.wire.drop(old)
                for x in gone: b.trash.pop(x,None)
        sweep()
        while True:
            out=sorted([n.op for n in b.nodes.values() if not n.sent],key=lambda o:o.tag)[:200]
            if not out: break
            kept=s.wire.put(out)
            for o in out:
                if o.name in kept and b.nodes[o.id].op.tag==o.tag: b.nodes[o.id].sent=True
            if len(kept)<len(out): raise Snag
        sweep()
    def look(s,id):
        """这台上现在什么样。背景自己一直在存东西，不算；改成背景那一刻的数据冻住，跟着走"""
        w=s.apps.get(id)
        if w and w.scene:
            w=w.cp(); w.data=dict(s.frozen.get(id,{}))
        return w
    def go(s,stop=10**9):
        st=[0]
        def at():
            st[0]+=1
            if st[0]==stop: raise Stop
        b=s.book; T[0]+=7
        for i in sorted(s.apps): b.landed(i,s.based.get(i))
        if not b.primed: s.pull(); b.primed=True
        at()
        for i in sorted(s.bin): b.noteWork(i,None,T[0])
        s.bin=set()
        for i in sorted(s.apps):
            if i not in s.open or s.apps[i].scene: b.noteWork(i,s.look(i),s.at.get(i,T[0]),s.based.get(i))
        b.missing(set(s.apps)); at(); s.pull(); at()
        for id,n in sorted(((i,n.cp()) for i,n in b.nodes.items() if not n.applied),key=lambda t:t[1].op.stamp):
            if id in s.open and not (id in s.apps and s.apps[id].scene): continue      # 铺着的背景照样收
            cur=s.look(id)
            if n.op.dead:
                if cur and cur.mark!=n.face and n.face: continue
                s.apps.pop(id,None); at(); b.laid(id,n.op.tag,None); continue
            if cur and cur.mark!=n.face: continue
            new=n.op.body.cp(); had=s.apps.get(id); old=s.frozen.get(id,{})      # App 里分三步写（冻住的、数据、清单），先留了底：没写完的换回去（Stash.brace），所以这里当成一步
            if new.scene: s.frozen[id]=dict(n.op.body.data)
            if new.scene and had and had.scene:      # 背景自己存的各台是各台的：只换跟着来的那几项（别处拿掉了的，这里也拿掉）
                new.data={**{k:v for k,v in had.data.items() if k not in old},**new.data}
            s.apps[id]=new; s.based[id]=n.op.tag; at(); b.laid(id,n.op.tag,n.op.body.mark)
        at(); s.push()
    def settle(s):
        for _ in range(80):
            try: s.go(); return
            except Snag: pass
        raise Exception('一直没连上')
def add(x,w):
    l=json.loads(x) if x else []; return json.dumps(l+[w],ensure_ascii=False)
def run(seed,steps=60,rigs=3,trace=False):
    g=random.Random(seed); T[0]=1000000; wire=Wire(random.Random(seed+1)); R=[Rig('abc'[i],wire) for i in range(rigs)]; n=0; words=set(); gone=set(); dead=set(); ids=0
    def say(*a):
        if trace: print(*a)
    for _ in range(steps):
        T[0]+=g.randrange(1,60); r=g.choice(R); n+=1; w=f'字{n}'; L=sorted(r.apps); id=g.choice(L) if L else None; k=g.randrange(20); when=T[0]; bg=bool(id) and r.apps[id].scene
        if k<2 and len(L)<3: ids+=1; i=f'A{ids}'; r.apps[i]=Work(f'应用{ids}',f'h{n}',{'items':add(None,w),'x':'0'},n); r.at[i]=when; words.add(w); say(r.name,'做',i,w)
        elif 2<=k<7 and bg: r.apps[id].data['live']=str(n)      # 背景自己存的
        elif 2<=k<7 and id: a=r.apps[id].cp(); a.data['items']=add(a.data.get('items'),w); r.apps[id]=a; r.at[id]=when; words.add(w); say(r.name,'记',id,w,'开着' if id in r.open else '')
        elif k==7 and id and not bg:
            a=r.apps[id].cp()
            ks=[x for x in a.data if x[0]=='k']
            if ks and g.random()<.4: x=g.choice(ks); a.data.pop(x); dead.add(x); say(r.name,'拿掉',id,x)
            elif g.random()<.5: a.data[f'k{n}']='1'; say(r.name,'加一项',id,f'k{n}')
            else: a.data['x']=str(n); say(r.name,'开关',id,n)
            r.apps[id]=a; r.at[id]=when
        elif k==8 and id: a=r.apps[id].cp(); a.html,a.date=('S' if bg else 'h')+str(n),n; r.apps[id]=a; r.at[id]=when; say(r.name,'代码',id,n)
        elif k in(17,18) and id and id not in r.open: a=r.apps[id].cp(); a.html,a.date=('h' if bg else 'S')+str(n),n; r.frozen[id]=dict(a.data); r.apps[id]=a; r.at[id]=when; say(r.name,'改回应用' if bg else '改成背景',id,n)
        elif k==9 and id and g.random()<.4:
            gone|=set(json.loads(r.apps[id].data.get('items','[]'))); r.apps.pop(id); r.bin.add(id); r.open.discard(id); say(r.name,'删',id)
        elif k in(10,11) and id: r.open={id} if g.random()<.6 else set(); say(r.name,'开着',r.open)
        elif k==12: wire.flaky=g.choice([0,.1,.4]); wire.chunk=g.choice([3,7,400])
        elif k==13 and g.random()<.3: wire.age+=1
        else:
            stop=g.randrange(1,7) if g.random()<.3 else 10**9
            try: r.go(stop); say(r.name,'一趟',stop if stop<100 else '')
            except (Snag,Stop) as e: say(r.name,'一趟断了',type(e).__name__)
    for r in R: r.open=set()
    wire.flaky=.05; wire.chunk=5
    for _ in range(6):
        for r in R: r.settle()
    wire.flaky=0
    for _ in range(3):
        for r in R: r.settle()
    for i in sorted(R[0].apps):      # 背景都改回应用，随便哪一台改：以前记的得都在
        r=g.choice(R); T[0]+=60
        if i in r.apps and r.apps[i].scene: a=r.apps[i].cp(); a.html,a.date='h'+str(T[0]),T[0]; r.apps[i]=a; r.at[i]=T[0]
    for _ in range(4):
        for r in R: r.settle()
    M=[{i:w.mark for i,w in r.apps.items()} for r in R]
    bad=[]
    if any(m!=M[0] for m in M): bad.append('不一样')
    here=set(); 
    for w in R[0].apps.values(): here|=set(json.loads(w.data.get('items','[]')))
    if words-gone-here: bad.append('丢了'+str(sorted(words-gone-here)))
    if len(R[0].apps)==ids and not gone:      # 没有另存的副本（副本里本来就是旧样子）
        again={x for w in R[0].apps.values() for x in w.data}&dead
        if again: bad.append('又冒出来'+str(sorted(again)))
    ops=set(wire.ops)
    for r in R+R: r.settle()
    if set(wire.ops)!=ops: bad.append('停不下来')
    if len({o.id for o in wire.ops.values()})!=len(wire.ops): bad.append('没清干净')
    late=Rig('d',wire); late.settle(); late.settle()
    if {i:w.mark for i,w in late.apps.items()}!=M[0]: bad.append('新设备不一样')
    return bad,R,len(R[0].apps),ids

# 同上，再加两样：中途关了同步再开（账重新建）、换回旧备份
def run2(seed,steps,rigs,backup):
    g=random.Random(seed); T[0]=1000000; wire=Wire(random.Random(seed+1)); R=[Rig('abc'[i],wire) for i in range(rigs)]; n=0; words=set(); gone=set(); ids=0; gen=0; saved={}
    for _ in range(steps):
        T[0]+=g.randrange(1,60); r=g.choice(R); n+=1; w=f'字{n}'; L=sorted(r.apps); id=g.choice(L) if L else None; k=g.randrange(22); when=T[0]; bg=bool(id) and r.apps[id].scene
        if k<2 and len(L)<3: ids+=1; i=f'A{ids}'; r.apps[i]=Work(f'应用{ids}',f'h{n}',{'items':add(None,w),'x':'0'},n); r.at[i]=when; words.add(w)
        elif 2<=k<7 and bg: r.apps[id].data['live']=str(n)
        elif 2<=k<7 and id: a=r.apps[id].cp(); a.data['items']=add(a.data.get('items'),w); r.apps[id]=a; r.at[id]=when; words.add(w)
        elif k in(19,20) and id and id not in r.open: a=r.apps[id].cp(); a.html,a.date=('h' if bg else 'S')+str(n),n; r.frozen[id]=dict(a.data); r.apps[id]=a; r.at[id]=when
        elif k==7 and id and not bg: a=r.apps[id].cp(); a.data['x']=str(n); r.apps[id]=a; r.at[id]=when
        elif k==8 and id: a=r.apps[id].cp(); a.html,a.date=('S' if bg else 'h')+str(n),n; r.apps[id]=a; r.at[id]=when
        elif k==9 and id and g.random()<.4: gone|=set(json.loads(r.apps[id].data.get('items','[]'))); r.apps.pop(id); r.based.pop(id,None); r.bin.add(id); r.open.discard(id)
        elif k in(10,11) and id: r.open={id} if g.random()<.6 else set()
        elif k==12: wire.flaky=g.choice([0,.1,.4]); wire.chunk=g.choice([3,7,400])
        elif k==13: saved[r.name]=({i:x.cp() for i,x in r.apps.items()},dict(r.based),dict(r.at),copy.deepcopy(r.frozen))
        elif k==14 and g.random()<.35:      # 关了再开；或者换回备份
            gen+=1; 
            if backup and r.name in saved and g.random()<.6:
                for x in r.apps.values(): gone|=set(json.loads(x.data.get('items','[]')))      # 换回备份：这台上之后写的本来就没了
                A,B,C,D=saved[r.name]; r.apps={i:x.cp() for i,x in A.items()}; r.based=dict(B); r.at=dict(C); r.frozen=copy.deepcopy(D)
            r.bin=set(); r.open=set(); r.book=Book(r.name*4+f'{gen:04d}')
        else:
            stop=g.randrange(1,7) if g.random()<.3 else 10**9
            try: r.go(stop)
            except (Snag,Stop): pass
    for r in R: r.open=set()
    wire.flaky=.05; wire.chunk=5
    for _ in range(6):
        for r in R: r.settle()
    wire.flaky=0
    for _ in range(3):
        for r in R: r.settle()
    for i in sorted(R[0].apps):
        r=g.choice(R); T[0]+=60
        if i in r.apps and r.apps[i].scene: a=r.apps[i].cp(); a.html,a.date='h'+str(T[0]),T[0]; r.apps[i]=a; r.at[i]=T[0]
    for _ in range(4):
        for r in R: r.settle()
    X=[{i:w.mark for i,w in r.apps.items()} for r in R]; bad=[]
    if any(m!=X[0] for m in X): bad.append('不一样')
    here=set()
    for w in R[0].apps.values(): here|=set(json.loads(w.data.get('items','[]')))
    if words-gone-here: bad.append('丢了'+str(sorted(words-gone-here)))
    ops=set(wire.ops)
    for r in R+R: r.settle()
    if set(wire.ops)!=ops: bad.append('停不下来')
    return bad,len(R[0].apps)
def both(a):
    try: return a,*(run(*a[:3])[::2] if a[3] is None else run2(*a))
    except Exception as e: return a,['出错'+repr(e)[:100]],0

if __name__=='__main__':
    from multiprocessing import Pool
    from collections import Counter
    lo,hi=int(sys.argv[1]),int(sys.argv[2]); C=Counter(); ex={}
    jobs=[(s,st,k,b) for s in range(lo,hi) for st,k,b in((40,2,None),(90,3,None),(160,3,None),(50,2,False),(90,3,False),(50,2,True),(90,3,True))]
    with Pool(12) as p:
        for a,bad,na in p.imap_unordered(both,jobs,chunksize=20):
            for b in bad: C[b[:2]]+=1; ex.setdefault(b[:2],[]).append((a,b))
    print(len(jobs),'组，没过的：',dict(C) or '没有')
    for k,v in ex.items(): print(k,sorted(v,key=lambda t:t[0][1])[:4])
