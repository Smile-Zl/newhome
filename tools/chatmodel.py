"""对话怎么同步（app/Sources/Sync.swift、SyncBook.swift、SyncHome.swift 的 look/plan/commit/settle/rescue），照着搬成 Python，随机跑：
两三台设备，说话、插、删、改字、贴表情、忘掉、删整段、拉人请人、断网、半路被关、乱序。看删掉的回没回来、丢没丢、几台一不一样、停不停得下来。
跑：python tools/chatmodel.py 1 2000（从第几号到第几号）。没过的会列出号（「整段删了的里头」「忘掉的还在上面」有几组是三台设备的老角落，方案里写了，没改），再用 run(号, 步数, 几台, True) 看每一步。
改同步的规矩：先改这里跑过，再动 Swift。两边要一样。"""
import random, sys, json
from copy import copy, deepcopy
T=[0]
class Snag(Exception): pass
class Stop(Exception): pass
class L:      # 一句
    __slots__=('id','mine','text','marks','who','ears','hid')
    def __init__(s,id,mine,text,marks=False,who=None,ears=None,hid=None): s.id,s.mine,s.text,s.marks,s.who,s.ears,s.hid=id,mine,text,marks,who,ears,hid
    def key(s): return (s.id,s.mine,s.text,s.marks,s.who,s.ears,s.hid)
    def __eq__(s,o): return s.key()==o.key()
class Op:
    __slots__=('kind','chat','id','tag','stamp','born','dead','veil','parent','mid','body')
    def __init__(s,kind,chat,id,tag,stamp,born,dead=False,veil=0,parent=None,mid=False,body=None): s.kind,s.chat,s.id,s.tag,s.stamp,s.born,s.dead,s.veil,s.parent,s.mid,s.body=kind,chat,id,tag,stamp,born,dead,veil,parent,mid,body
    @property
    def name(s): return f'{s.kind}{s.id}.{s.tag}'
class N:
    __slots__=('op','face','mask','hush','sent','applied','placed','was')
    def __init__(s,op,face='',mask='',hush=0,sent=False,applied=True,placed=False): s.op,s.face,s.mask,s.hush,s.sent,s.applied,s.placed,s.was=op,face,mask,hush,sent,applied,placed,[]
    def cp(s): n=N(copy(s.op),s.face,s.mask,s.hush,s.sent,s.applied,s.placed); n.was=list(s.was); return n
class Clock:
    def __init__(s,dev): s.ms=0; s.n=0; s.dev=dev
    def tick(s):
        if T[0]>s.ms: s.ms,s.n=T[0],0
        else: s.n+=1
        return f'{s.ms:013d}-{s.n:05d}-{s.dev}'
    def see(s,st):
        p=st.split('-'); m,c=int(p[0]),int(p[1])
        if m>s.ms or m==s.ms and c>s.n: s.ms,s.n=m,c
def author(st): return st.split('-')[-1]
# ---- 规矩（Sync.swift）
def order(nodes):
    kids={}
    for n in nodes.values(): kids.setdefault(n.op.parent if n.op.parent in nodes else None,[]).append(n)
    def srt(p):
        k=kids.get(p,[]); a=sorted([n for n in k if n.op.mid],key=lambda n:(n.op.born,),reverse=True); b=sorted([n for n in k if not n.op.mid],key=lambda n:(n.op.born,n.op.id))
        return [n.op.id for n in a+b]
    out=[]; seen=set(); st=list(reversed(srt(None)))
    while st:
        k=st.pop()
        if k in seen: continue
        seen.add(k); out.append(k); st+=reversed(srt(k))
    if len(out)<len(nodes): out+=[n.op.id for n in sorted((n for n in nodes.values() if n.op.id not in seen),key=lambda n:n.op.born)]
    return out
def touch(n,body,c): n.was.append(n.op.tag); t=c.tick(); n.op.tag=n.op.stamp=t; n.op.body=body; n.sent=False
def bury(n,c): n=n.cp(); touch(n,None,c); n.op.dead=True; n.face,n.applied,n.placed='',True,False; return n
def mask(l,M):
    a=M.get(l.id)
    return None if a is None or (l.hid and a in l.hid.split(',')) else a
def face(l,m): return ('…' if m else l.text, l.mine, l.marks)
def row(l,M):
    m=mask(l,M); t,mi,mk=face(l,m); return (l.id,(t,mi,mk,None if l.mine else l.who,l.ears if l.mine else None),m or '')
def rows(ls,M): return [row(l,M) for l in ls]
def tucks(a,b):
    if '…' not in a: return a==b
    return True      # 这里只有整句盖住
def scan(rs,nodes,chat,c,sure=False):
    have={r[0] for r in rs}; there=[n for n in nodes.values() if not n.op.dead and n.placed]; lost=[n for n in there if n.op.id not in have]
    if not sure and len(lost)>20 and len(lost)*2>len(there): return 'doubtful'
    ch=bool(lost)
    for n in sorted(lost,key=lambda n:n.op.born): nodes[n.op.id]=bury(n,c)
    after=[False]*(len(rs)+1)
    for i in range(len(rs)-1,-1,-1): after[i]=after[i+1] or (rs[i][0] in nodes and not nodes[rs[i][0]].op.dead)
    for i,(id,body,mk) in enumerate(rs):
        n=nodes.get(id)
        if n is None:
            t=c.tick(); nodes[id]=N(Op('L',chat,id,t,t,t,veil=1 if mk else 0,parent=rs[i-1][0] if i else None,mid=after[i+1],body=body),body,mk,1 if mk else 0,placed=True); ch=True; continue
        n=n.cp()
        if n.op.dead: continue
        hid=mk!=n.mask and mk!=''
        if n.placed and n.face==body and not hid: continue
        if body!=n.op.body and (hid or n.face!=body and (n.face!='' or n.applied) and (n.applied or n.op.veil<=n.hush)):
            b=body
            if hid and not n.applied and n.op.veil>n.hush and n.op.body and not tucks(body[0],n.op.body[0]): b=('…',)+body[1:]
            if hid: n.op.veil+=1
            if n.applied: n.hush=n.op.veil
            touch(n,b,c)
        n.mask=mk; n.face,n.placed=body,True; nodes[id]=n; ch=True
    return 'changed' if ch else 'same'
def mend(rs,nodes,put):      # 上回写进了文件、没来得及记账：先补上，不然对方删掉的那句又补回来
    have={r[0]:r[1] for r in rs if r[0] in put}; wrote=any(put[i][3] for i in have)
    for i,(f,mk,hush,fresh) in put.items():
        n=nodes.get(i)
        if n is None or not(wrote or have.get(i)==f): continue
        if not n.op.dead: n.placed,n.face,n.mask,n.hush=True,f,mk,hush
        elif i in have and not n.placed: n.placed,n.applied=True,False
def square(n,r,c):
    if r[1]!=n.op.body:
        if r[2]!=n.mask and r[2]!='': n.op.veil+=1
        touch(n,r[1],c)
    n.face,n.mask,n.hush=r[1],r[2],n.op.veil
def take(r,nodes,c):
    c.see(r.tag); c.see(r.stamp); o=nodes.get(r.id)
    if o is None: nodes[r.id]=N(copy(r),sent=True,applied=False); return
    m=o.cp(); m.was=[]
    if o.op.tag==r.tag: m.sent=True; nodes[r.id]=m; return
    win=r.dead if r.dead!=o.op.dead else (r.veil>o.op.veil if r.veil!=o.op.veil else r.stamp>o.op.stamp)
    if win: m.op.stamp,m.op.dead,m.op.veil,m.op.body=r.stamp,r.dead,r.veil,r.body
    if r.born<o.op.born: m.op.born,m.op.parent,m.op.mid=r.born,r.parent,r.mid
    fits=lambda x: x.stamp==m.op.stamp and x.dead==m.op.dead and x.veil==m.op.veil and x.born==m.op.born and x.body==m.op.body
    if fits(r) and (not fits(o.op) or r.tag>o.op.tag): m.was.append(o.op.tag); m.op.tag,m.sent=r.tag,True
    elif fits(o.op): m.was.append(r.tag)
    else: m.was+=[o.op.tag,r.tag]; m.op.tag,m.sent=c.tick(),False
    if m.op.dead!=o.op.dead or m.op.body!=o.op.body or m.op.born!=o.op.born: m.applied=False
    if m.op.dead and not m.placed and m.op.kind=='L': m.applied=True
    nodes[r.id]=m
def wear(b,was,id,m):
    t,mi,mk,who,ears=b
    if was is None: return L(id,mi,t,mk,who,ears)
    l=copy(was); st,_,smk=face(was,m)
    if smk!=mk: l.marks=mk
    if who: l.who=who
    if ears: l.ears=ears
    if st!=t:
        l.text=t
        if m: l.hid=','.join(([l.hid] if l.hid else [])+[m])
    return l
def lay(nodes,old,M,note=None):
    mine={l.id:l for l in old}; extra={}; anchor=None; back=False
    for l in old:
        n=nodes.get(l.id)
        if n is None: extra.setdefault(anchor,[]).append(l); continue
        if not n.op.dead: anchor=l.id
        elif n.applied:
            g=copy(l)
            if mask(l,M): g.text='…'
            g.id=l.id+"'"; back=True; extra.setdefault(anchor,[]).append(g)
            if note: note('换编号留着',l.text)
    out=list(extra.get(None,[])); done=set()
    for id in order(nodes):
        n=nodes[id]
        if n.op.dead: done.add(id); continue
        was=mine.get(id)
        if n.applied and was: out.append(was)
        elif n.op.body: out.append(wear(n.op.body,was,id,mask(was,M) if was else None))
        elif was: out.append(was); out+=extra.get(id,[]); continue
        else: continue
        done.add(id); out+=extra.get(id,[])
    return out,done,back
# ---- 假 iCloud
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
        ops=[copy(s.ops[x]) for x,_ in some if x in s.ops]; s.rng.shuffle(ops)
        return ops,(s.age,some[-1][1] if more else s.n),more
    def put(s,ops):
        s.trip(); kept=set()
        for o in ops:
            if s.rng.random()<s.flaky/4:
                if s.rng.random()<.5: return kept
                raise Snag
            if o.name not in s.ops: s.ops[o.name]=copy(o); s.note(o.name)
            kept.add(o.name)
        return kept
    def drop(s,names):
        s.trip()
        for x in names:
            if s.ops.pop(x,None): s.note(x)
        return set(names)
# ---- 账本（SyncBook.swift）
class Book:
    def __init__(s,dev): s.c=Clock(dev); s.L={}; s.T={}; s.trash={}; s.sigs={}; s.doubt={}; s.held=set(); s.laying={}; s.token=None; s.primed=False
    def lines(s,chat): return {k:v.cp() for k,v in s.L.get(chat,{}).items()}
    def toss(s,n):
        for t in n.was:
            if t!=n.op.tag: s.trash[f'{n.op.kind}{n.op.id}.{t}']=(n.op.kind,n.op.chat,n.op.id)
        n.was=[]
    def store(s,chat,now):
        for n in now.values(): s.toss(n)
        s.L[chat]=now
    def setT(s,n): s.toss(n); s.T[n.op.chat]=n
    def scan(s,chat,rs,talk,sig):
        t=s.T.get(chat)
        if t and t.op.dead: return 'same'
        now=s.lines(chat); ids=s.laying.get(chat,{})
        mend(rs,now,ids)
        f=scan(rs,now,chat,s.c,s.doubt.get(chat)==sig)
        if f=='doubtful': s.doubt[chat]=sig; return f
        s.store(chat,now)
        if t:
            t=t.cp()
            if t.face!=talk:
                if t.op.body!=talk and (t.face!='' or t.applied): touch(t,talk,s.c)
                t.face,t.placed=talk,True; s.setT(t)
        else: k=s.c.tick(); s.setT(N(Op('T',chat,chat,k,k,k,body=talk),talk,placed=True))
        s.sigs[chat]=sig; s.doubt.pop(chat,None); s.laying.pop(chat,None); return f
    def kill(s,chat,ids):
        t=s.T.get(chat); at=s.c.tick()
        if t and t.op.dead: return
        seen=set(ids)|set(s.L.get(chat,{})); t=bury(t or N(Op('T',chat,chat,at,at,at)),s.c); t.op.body=frozenset(seen); s.setT(t); s.clear(chat)
    def clear(s,chat):
        for n in s.L.get(chat,{}).values(): s.trash[n.op.name]=('T',chat,chat)
        for k,v in list(s.trash.items()):
            if v[0]=='L' and v[1]==chat: s.trash[k]=('T',chat,chat)
        s.L.pop(chat,None); s.sigs.pop(chat,None); s.doubt.pop(chat,None); s.laying.pop(chat,None)
    def take(s,ops,tok):
        by={}
        for o in ops: by.setdefault(o.chat,[]).append(o)
        for chat,some in by.items():
            t0=s.T.get(chat); t={chat:t0.cp()} if t0 else {}
            for o in some:
                if o.kind=='T': take(o,t,s.c)
            if chat in t: s.setT(t[chat])
            now=s.lines(chat)
            for o in some:
                if o.kind!='L': continue
                if chat in t and t[chat].op.dead:
                    s.c.see(o.stamp)
                    if o.id not in now: s.trash[o.name]=('T',chat,chat); continue
                take(o,now,s.c)
            if now or chat in s.L: s.store(chat,now)
        s.token=tok
    def loose(s):
        out=[c for c,d in s.L.items() if any(not n.applied for n in d.values())]
        return sorted(set(out)|{c for c,n in s.T.items() if not n.applied})
    def laid(s,chat,nodes,done,rs,talk,talkface,sig):
        now=s.lines(chat); R={r[0]:r for r in rs}
        for id in done:
            n=now.get(id)
            if n is None or id not in nodes or n.op.tag!=nodes[id].op.tag: continue
            n.applied,n.placed=True,not n.op.dead
            if n.op.dead: n.face=''
            elif id in R: square(n,R[id],s.c)
        s.store(chat,now); t=s.T.get(chat)
        if t and talk and t.op.tag==talk.op.tag and not t.op.dead: t=t.cp(); t.applied,t.placed,t.face=True,True,talkface; s.setT(t)
        s.sigs[chat]=sig; s.doubt.pop(chat,None); s.laying.pop(chat,None)
    def lose(s,chat):
        for d in (s.L.get(chat,{}).values(),[s.T[chat]] if chat in s.T else []):
            for n in d:
                if not n.op.dead: n.applied,n.placed,n.face=False,False,''
        s.sigs.pop(chat,None); s.laying.pop(chat,None)
    def castaways(s,chat,ids):
        t=s.T.get(chat)
        if not t or not t.op.dead: return set()
        seen=t.op.body or frozenset(); K=s.L.get(chat,{})
        return {i for i in ids if i not in seen and (i not in K or not K[i].op.dead and author(K[i].op.born)==s.c.dev)}
    def buried(s,chat):
        t=s.T.get(chat)
        if t and t.op.dead: t=t.cp(); t.applied,t.placed=True,False; s.setT(t); s.clear(chat)
    def all(s): return [n for d in s.L.values() for n in d.values()]+list(s.T.values())
    def stale(s):
        out=[]
        for k,(kd,ch,id) in s.trash.items():
            n=s.T.get(ch) if kd=='T' else s.L.get(ch,{}).get(id)
            if n is None or n.sent: out.append(k)
        return out[:200]
# ---- 一台设备
class Rig:
    def __init__(s,name,wire): s.name,s.wire,s.b=name,wire,Book(name*8); s.F={}; s.ver=0; s.M={}; s.forgets=0; s.dropped=[]; s.log=None; s.bag=[]
    def lines(s,c): return [copy(l) for l in s.F[c]['lines']] if c in s.F else []
    def save(s,c,ls,**k):
        s.ver+=1; f=s.F.setdefault(c,dict(owner='claude',members=None,name=None)); f['lines']=ls; f.update(k); f['ver']=s.ver
    def sig(s,c): return (s.F[c]['ver'],s.forgets) if c in s.F else None
    def crew(s,c): f=s.F.get(c); return (f['members'] or [f['owner'] or '?']) if f else ['?']
    def talk(s,f): return (f['name'],None if f['members'] else f['owner'],f['members'])
    def pull(s):
        again=False
        while True:
            try: ops,tok,more=s.wire.changes(s.b.token)
            except StopIteration:
                if again: raise
                again=True; s.b.token=None; continue
            s.b.take(ops,tok)
            if not more: return
    def sweep(s):
        while True:
            old=s.b.stale()
            if not old: return
            for x in s.wire.drop(old): s.b.trash.pop(x,None)
    def push(s):
        s.sweep()
        while True:
            out=sorted((n.op for n in s.b.all() if not n.sent and n.op.chat not in s.b.held),key=lambda o:o.tag)[:200]
            if not out: break
            kept=s.wire.put(out)
            for o in out:
                if o.name in kept:
                    n=s.b.T.get(o.chat) if o.kind=='T' else s.b.L.get(o.chat,{}).get(o.id)
                    if n and n.op.tag==o.tag: n.sent=True
            if len(kept)<len(out): raise Snag
        s.sweep()
    def plan(s,c):
        nodes=s.b.lines(c); t=s.b.T.get(c); said=t.op.body if t and not t.op.dead else None
        if t and t.op.dead: return None
        if c in s.F:
            g=s.sig(c)
            if s.b.sigs.get(c)!=g: return None
            f=dict(s.F[c]); base=s.lines(c)
        else:
            if t is None: return None
            g=None; f=dict(owner=said[1],members=said[2],name=said[0]); base=[]
        out,done,back=lay(nodes,base,s.M,s.log)
        if not any(l.mine for l in out): return None
        if said and not t.applied:
            f['name']=said[0]
            if said[2]: f['members'],f['owner']=said[2],None
            else:
                f['members']=None
                if said[1]: f['owner']=said[1]
        was={l.id for l in base}; s.b.laying[c]={r[0]:(r[1],r[2],nodes[r[0]].op.veil+(r[1]!=nodes[r[0]].op.body and r[2]!=nodes[r[0]].mask and r[2]!=''),r[0] not in was) for r in rows(out,s.M) if r[0] in done and not nodes[r[0]].applied}
        same=c in s.F and out==base and all(f[k]==s.F[c][k] for k in('owner','members','name'))
        return dict(c=c,sig=g,out=out,done=done,back=back,nodes=nodes,t=t.cp() if t else None,f=f,same=same)
    def go(s,stop=10**9):
        st=[0]
        def at():
            st[0]+=1
            if st[0]==stop: raise Stop
        b=s.b; T[0]+=3
        if not b.primed: s.pull(); b.primed=True
        for c,ids in s.dropped: b.kill(c,ids)
        s.dropped=[]; clear=set(); had=dict(b.sigs)
        for c in sorted(s.F):
            g=s.sig(c)
            if g==had.get(c): clear.add(c)
            elif had.get(c) is not None or s.F[c]['lines']:
                if b.scan(c,rows(s.F[c]['lines'],s.M),s.talk(s.F[c]),g)!='doubtful': clear.add(c)
            at()
        for c in had:
            if c not in s.F: pass
        s.pull(); at()
        for c in b.loose():
            t=b.T.get(c)
            if t and t.op.dead:
                if c in s.F:
                    left=b.castaways(c,[l.id for l in s.F[c]['lines']]); some=[l for l in s.lines(c) if l.id in left]
                    if any(l.mine for l in some):
                        into=c+'救'; f=s.F.get(into); page=s.lines(into); have={l.id for l in page}; K=b.L.get(c,{})
                        for l in some:
                            if l.id+'救' in have: continue
                            m=mask(l,s.M); k=K.get(l.id)
                            if k and k.op.veil>0 and k.op.body: l=wear(k.op.body,l,l.id,m); m=mask(l,s.M)
                            if m: l.text='…'
                            l.hid=None; l.id+='救'; page.append(l)
                        s.save(into,page,**({} if f else {k:s.F[c][k] for k in('owner','members','name')}))
                    at(); s.F.pop(c)
                b.buried(c); continue
            p=s.plan(c)
            if not p: continue
            if not p['same']: s.save(c,p['out'],**{k:p['f'][k] for k in('owner','members','name')})
            g=s.sig(c); at()
            b.laid(c,p['nodes'],p['done'],rows(p['out'],s.M),p['t'],s.talk(s.F[c]),None if p['back'] else g); at()
        b.held=(set(s.F)-clear)|set(b.loose()); s.push(); at()
    def settle(s):
        for _ in range(80):
            try: s.go(); return
            except Snag: pass
        raise Exception('一直没连上')
    def said(s,c): return [('…' if mask(l,s.M) else l.text)+('*' if l.marks else '') for l in s.lines(c)]
    def by(s,c): f=s.F[c]; base=(f['members'] or [f['owner']])[0]; return [l.ears if l.mine else l.who or base for l in f['lines']]
def run(seed,steps=30,k=3,trace=False):
    g=random.Random(seed); T[0]=1000000; wire=Wire(random.Random(seed+7)); R=[Rig('abc'[i],wire) for i in range(k)]; n=[0]; spoke={}; where={}; gone=set(); hidden=set(); dead=set(); chats=[]
    def say(*a):
        if trace: print(*a)
    for r in R: r.log=(lambda r:lambda *a:say('   !!',r.name,*a))(r)
    def word(r,c,mine):
        n[0]+=1; w=f'〔{r.name}{n[0]}〕'; cr=r.crew(c); where[w]=c; l=L(w,mine,w)
        if mine: l.ears=tuple(cr) if len(cr)>1 else None
        else: l.who='claude' if cr[0]=='?' else g.choice(cr); spoke[w]=l.who
        return l
    for _ in range(steps):
        T[0]+=g.randrange(1,40); r=g.choice(R); mine=[c for c in sorted(r.F) if c in chats]
        c=f'C{len(chats)+1}' if not mine or g.random()<1/12 else g.choice(mine)
        if c not in chats: chats.append(c)
        al=r.lines(c); q=0 if not al else g.randrange(20)
        if q<=6:
            for _ in range(1+g.randrange(2)): al+=[word(r,c,True),word(r,c,False)]
            r.save(c,al); say(r.name,'说',c,[l.text for l in al])
        elif q==7: i=g.randrange(len(al)+1); al[i:i]=[word(r,c,True),word(r,c,False)]; r.save(c,al); say(r.name,'插',c,i,[l.text for l in al])
        elif q in(8,9) and len(al)>4:
            i=1+g.randrange(len(al)-2)
            if al[i].text!='…': gone.add(al[i].text)
            x=al.pop(i); r.save(c,al); say(r.name,'删',c,x.text)
        elif q==10 and len(al)>1:
            i=1+g.randrange(len(al)-1); w=al[i]
            if w.text!='…': gone.add(w.text)
            al[i]=word(r,c,w.mine); r.save(c,al); say(r.name,'改字',c,w.text,'→',al[i].text)
        elif q in(11,12): i=g.randrange(len(al)); al[i].marks=True; r.save(c,al); say(r.name,'贴',c,al[i].text)
        elif q==13:
            x=g.choice(al)
            if x.text!='…': r.M[x.id]='0-9'; r.forgets+=1; hidden.add(x.text); say(r.name,'忘',c,x.text)
        elif q==14 and g.random()<.33: r.dropped.append((c,[l.id for l in al])); r.F.pop(c); dead.add(c); say(r.name,'删整段',c)
        elif q==15: wire.flaky=g.choice([0,.1,.4]); wire.chunk=g.choice([3,7,400])
        elif q==16 and g.random()<.33: wire.age+=1
        elif q==17 and g.random()<.5:
            w=g.choice([('claude','gpt'),('gpt','kimi','claude'),('claude',),('kimi',)]); r.save(c,al,members=w if len(w)>1 else None,owner=None if len(w)>1 else w[0],name=g.choice([None,f'群{n[0]}'])); say(r.name,'成员',c,w)
        else:
            stop=1+g.randrange(6) if g.random()<.33 else 10**9
            try: r.go(stop); say(r.name,'一趟',stop if stop<99 else '')
            except (Snag,Stop) as e: say(r.name,'一趟断了',type(e).__name__,stop if stop<99 else '')
    wire.flaky=.05; wire.chunk=5
    for _ in range(5):
        for r in R: r.settle()
    wire.flaky=0
    for _ in range(2):
        for r in R: r.settle()
    bad=[]; A=R[0]; ids=set(A.F)
    for r in R[1:]:
        if set(r.F)!=ids: bad.append('几台对话不一样多'); continue
        if any(r.said(c)!=A.said(c) for c in ids): bad.append('同一段不一样')
        elif any(r.crew(c)!=A.crew(c) or r.by(c)!=A.by(c) for c in ids): bad.append('成员、谁说的不一样')
    words={l.text for c in ids for l in A.lines(c)}
    b=[w for w in words&gone-hidden if where[w] not in dead]
    if b: bad.append('删掉的回来了'+str(b))
    b=[w for w in words&gone-hidden if where[w] in dead]
    if b: bad.append('（整段删了的里头）'+str(b))
    if ids&dead: bad.append('删掉的整段回来了')
    lost=[w for w,c in where.items() if c not in dead and w not in gone|hidden|words]
    if lost: bad.append('丢了'+str(lost))
    for c in ids:
        for l,w in zip(A.lines(c),A.by(c)):
            if not l.mine and l.text in spoke and spoke[l.text]!=w: bad.append('认错人'+l.text)
    ops=set(wire.ops)
    if len({(o.kind,o.chat,o.id) for o in wire.ops.values()})!=len(ops): bad.append('旧的没清干净')
    if any(o.body and o.kind=='L' and o.body[0] in hidden for o in wire.ops.values()): bad.append('忘掉的还在上面')
    for r in R: r.settle()
    if set(wire.ops)!=ops: bad.append('停不下来')
    late=Rig('d',wire); late.settle()
    if set(late.F)!=ids or any(late.said(c)!=A.said(c) or late.by(c)!=A.by(c) for c in ids): bad.append('新设备不一样')
    return bad
def one(a):
    try: return a,run(*a)
    except Exception as e:
        import traceback; return a,['出错'+repr(e)[:80]+traceback.format_exc()[-200:]]
if __name__=='__main__':
    from multiprocessing import Pool
    from collections import Counter
    lo,hi=int(sys.argv[1]),int(sys.argv[2]); C=Counter(); ex={}
    with Pool(12) as p:
        for a,bad in p.imap_unordered(one,[(s,st,k) for s in range(lo,hi) for st,k in((28,2),(40,3),(80,3))],chunksize=20):
            for b in {x[:6] for x in bad}: C[b]+=1; ex.setdefault(b,[]).append((a,[x for x in bad if x[:6]==b][0]))
    print((hi-lo)*3,'组，没过的：',dict(C) or '没有')
    for k,v in ex.items(): print(k,sorted(v,key=lambda t:(t[0][1],t[0][2]))[:3])
