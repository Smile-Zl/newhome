# 小模型先照说明书自己答，再拿它的话去对说明书，对上哪条就用哪条的原话：python 答.py 模型文件 考卷
import sys, os, re, torch, gguf
gguf.__version__ = '0.17.1'
from transformers import AutoModelForCausalLM, AutoTokenizer
sys.stdout.reconfigure(encoding='utf-8')
here = os.path.dirname(os.path.abspath(__file__))
read = lambda n: open(os.path.join(here, n), encoding='utf-8').read().strip()
d, f = os.path.split(sys.argv[1])
tok = AutoTokenizer.from_pretrained(d, gguf_file=f)
model = AutoModelForCausalLM.from_pretrained(d, gguf_file=f, dtype=torch.bfloat16).to('cuda').eval()
END = tok.convert_tokens_to_ids('<|im_end|>')
book = read('说明书.md')
cards = [c[3:].split('\n', 1) for c in re.split(r'\n\n(?=## )', book)]
pairs = lambda t: {t[i:i + 2] for i in range(len(t) - 1)}
sheet = [pairs(c[1]) for c in cards]
rule = read('问法.txt') + '\n\n' + book


def say(q):
    # 末尾是「不用想」的标记。从 gguf 读出来的切字表会把它切碎，直接给编号
    i = tok.encode(f'<|im_start|>system\n{rule}<|im_end|>\n<|im_start|>user\n{q}<|im_end|>\n<|im_start|>assistant\n') + [151667, 271, 151668, 271]
    i = torch.tensor([i]).cuda()
    with torch.no_grad():
        out = model.generate(i, attention_mask=torch.ones_like(i), max_new_tokens=90, do_sample=False, eos_token_id=END, pad_token_id=END)
    return tok.decode(out[0, i.shape[1]:], skip_special_tokens=True).strip()


def snap(said):
    """它的话跟哪条答案最像，像几成"""
    g = pairs(said)
    return max((len(g & c) / (len(g) + len(c)) + len(g & c) / (len(g) or 1) / 2, k) for k, c in enumerate(sheet))


good = n = 0
for line in read(sys.argv[2]).splitlines():
    q, want = line.split('\t')
    said = say(q)
    like, k = snap(said)
    hit = like >= .35
    ok = any(cards[k][0].startswith(w) for w in want.split('|')) if hit else want.startswith('跟这个')
    n += 1
    if not hit and re.search('「|点一下|点击|密钥|节点|VPN', said): said = '【没把握，拦下】' + said
    good += ok
    print('对' if ok else '错', f'{like:.2f} {q} → {cards[k][0] if hit else "自己说"}', '' if ok and hit else f'｜{said[:70]}', flush=True)
print(good, '/', n)
