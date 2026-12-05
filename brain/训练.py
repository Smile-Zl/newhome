# 从零训引导员：一句话归到说明书的哪一条。python 训练.py 练习.tsv
# 字的 1~3 连片段，各自查一个小向量，取平均，再一层算是哪条（fastText 那种）。练完写成 app/Sources/guide.bin
import sys, os, re, struct, unicodedata, random
import numpy as np, torch
sys.stdout.reconfigure(encoding='utf-8')
here = os.path.dirname(os.path.abspath(__file__))
read = lambda n: open(os.path.join(here, n), encoding='utf-8').read().strip()

B, D = 1 << 14, 32          # 片段分到多少格；每格的小向量多长。改了 app 里也要改
book = read('说明书.md')
titles = [c[3:].split('\n', 1)[0] for c in re.split(r'\n\n(?=## )', book)]
labels = titles + ['其他']


def norm(s): return unicodedata.normalize('NFKC', s).lower().strip()


def fnv(s):
    h = 0x811C9DC5
    for b in s.encode('utf-8'):
        h = ((h ^ b) * 0x01000193) & 0xFFFFFFFF
    return h


def grams(s):
    t = '^' + re.sub(r'\s+', ' ', norm(s)) + '$'
    out = []
    for n in (1, 2, 3):
        out += [fnv(t[i:i + n]) % B for i in range(len(t) - n + 1)]
    return out


def pick(title):
    """标题可能只写了开头"""
    hit = [i for i, t in enumerate(labels) if t == title] or [i for i, t in enumerate(labels) if t.startswith(title)]
    return hit[0] if hit else None


rows = []
for line in open(sys.argv[1], encoding='utf-8').read().splitlines():
    if '\t' not in line: continue
    q, t = line.split('\t', 1)
    k = pick(t.strip())
    if k is not None and q.strip(): rows.append((q.strip(), k))
# 说明书的标题本身也是一种问法
rows += [(t, k) for k, t in enumerate(titles)]
random.seed(7)
random.shuffle(rows)
hold, rows = rows[:len(rows) // 10], rows[len(rows) // 10:]      # 留一成不练，用来定门槛；考卷只用来考
print('练习', len(rows), '句，留着定门槛', len(hold), '句，', len(labels), '类')

exam = []
for n in ('题.txt', '大考.txt'):
    for line in read(n).splitlines():
        q, want = line.split('\t')
        ok = {k for k, t in enumerate(labels) if any(t.startswith(w) for w in want.split('|'))}
        if want.startswith('跟这个'): ok = {len(labels) - 1}
        exam.append((q, ok))


class Net(torch.nn.Module):
    def __init__(s):
        super().__init__()
        s.emb = torch.nn.EmbeddingBag(B, D, mode='mean')
        s.out = torch.nn.Linear(D, len(labels))
        torch.nn.init.uniform_(s.emb.weight, -.1, .1)

    def forward(s, flat, offs): return s.out(s.emb(flat, offs))


def pack(batch):
    gs = [grams(q) for q in batch]
    offs = torch.tensor([0] + [len(g) for g in gs[:-1]]).cumsum(0)
    return torch.tensor([x for g in gs for x in g]), offs


dev = 'cuda' if torch.cuda.is_available() else 'cpu'
random.seed(7); torch.manual_seed(7)
net = Net().to(dev)
opt = torch.optim.Adam(net.parameters(), lr=.02)
for ep in range(40):
    random.shuffle(rows)
    net.train()
    for i in range(0, len(rows), 64):
        part = rows[i:i + 64]
        # 偶尔丢掉一两个字，练它别死记
        qs = [q if random.random() < .5 or len(q) < 4 else ''.join(c for c in q if random.random() > .1) for q, _ in part]
        f, o = pack(qs)
        loss = torch.nn.functional.cross_entropy(net(f.to(dev), o.to(dev)), torch.tensor([k for _, k in part]).to(dev), label_smoothing=.05)
        opt.zero_grad(); loss.backward(); opt.step()
    for g in opt.param_groups: g['lr'] *= .93


def ask(qs):
    net.eval()
    with torch.no_grad():
        f, o = pack(qs)
        return torch.softmax(net(f.to(dev), o.to(dev)), -1).cpu().numpy()


# 拿不准就当「其他」：在留下的那一成上找门槛
p = ask([q for q, _ in hold])
best = (0, 0)
for th in np.arange(.2, .8, .02):
    good = sum((len(labels) - 1 if r.max() < th else int(r.argmax())) == k for r, (_, k) in zip(p, hold))
    if good > best[0]: best = (good, float(th))
th = best[1]
print(f'留下的 {best[0]}/{len(hold)}，门槛 {th:.2f}')
p = ask([q for q, _ in exam])
print('考卷', sum((len(labels) - 1 if r.max() < th else int(r.argmax())) in ok for r, (_, ok) in zip(p, exam)), '/', len(exam))
for r, (q, ok) in zip(p, exam):
    k = len(labels) - 1 if r.max() < th else int(r.argmax())
    if k not in ok: print('错', f'{r.max():.2f}', q, '→', labels[k])

# 写出去：小向量压成一个字节一格（每格自己一个比例），最后一层原样
W = net.emb.weight.detach().cpu().numpy()
scale = np.maximum(np.abs(W).max(1), 1e-8) / 127
q8 = np.round(W / scale[:, None]).astype(np.int8)
O, b = net.out.weight.detach().cpu().numpy().astype(np.float32), net.out.bias.detach().cpu().numpy().astype(np.float32)
dest = os.path.join(here, '..', 'app', 'Sources', 'guide.bin')
with open(dest, 'wb') as f:
    f.write(b'GUID'); f.write(struct.pack('<IIIf', B, D, len(labels), th))
    f.write(scale.astype(np.float32).tobytes()); f.write(q8.tobytes()); f.write(O.tobytes()); f.write(b.tobytes())
    # 每条的标题和答案一起放进去，app 认出是哪条就说哪条
    import json
    answers = {c[3:].split('\n', 1)[0]: c[3:].split('\n', 1)[1].strip() for c in re.split(r'\n\n(?=## )', book)}
    names = json.dumps([[t, answers.get(t, '')] for t in labels], ensure_ascii=False).encode('utf-8')
    f.write(struct.pack('<I', len(names))); f.write(names)
print('写好了', dest, os.path.getsize(dest) // 1024, 'KB')

# 压过以后再考一遍，确认 app 里算出来一样
def small(q):
    g = grams(q); v = (q8[g].astype(np.float32) * scale[g][:, None]).mean(0); z = O @ v + b
    z = np.exp(z - z.max()); z /= z.sum()
    return len(labels) - 1 if z.max() < th else int(z.argmax())
print('压过以后', sum(small(q) in ok for q, ok in exam), '/', len(exam))
print('样例', [(q, labels[small(q)]) for q in ['密钥是啥', 'apikey在哪拿', '今天好累啊']])
