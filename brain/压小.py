# 把教好的小千问压成 4 位，存成手机上 MLX 认的样子：python 压小.py 教好的目录 输出目录
# MLX 的压法：每 64 个数一组，记一个比例和一个起点，每个数存成 0~15，8 个塞进一个 uint32（低位在前）。
# 压完拿压过的再算一遍，跟没压的比比，差太多就别用。
import sys, os, json, shutil
import torch
from safetensors.torch import load_file, save_file
from transformers import AutoModelForCausalLM, AutoTokenizer
sys.stdout.reconfigure(encoding='utf-8')
src, dst = sys.argv[1:3]
G, BITS = int(os.environ.get('G', 64)), int(os.environ.get('BITS', 4))
# 词表那层（Qwen3 小模型里它同时管说出口的字）单独压得细一点：EG/EB 不写就跟别的一样
EG, EB = int(os.environ.get('EG', G)), int(os.environ.get('EB', BITS))
os.makedirs(dst, exist_ok=True)

w = {}
for f in os.listdir(src):
    if f.endswith('.safetensors'): w.update(load_file(os.path.join(src, f)))


def squeeze(x, G, BITS):
    out, inn = x.shape
    g = x.float().reshape(out, inn // G, G)
    lo, hi = g.amin(-1, keepdim=True), g.amax(-1, keepdim=True)
    scale = ((hi - lo) / (2 ** BITS - 1)).clamp(min=1e-8)
    q = ((g - lo) / scale).round().clamp(0, 2 ** BITS - 1).to(torch.int64)
    qq = q
    per = 32 // BITS
    q = q.reshape(out, inn // per, per)
    packed = torch.zeros(out, inn // per, dtype=torch.int64)
    for j in range(per): packed |= q[..., j] << (BITS * j)
    packed = packed.to(torch.uint32) if hasattr(torch, 'uint32') else packed.to(torch.int32)
    back = (qq.float() * scale.to(torch.bfloat16).float() + lo.to(torch.bfloat16).float()).reshape(out, inn)      # 跟手机上一样，比例和起点按存下来的精度算
    return packed, scale.squeeze(-1).to(torch.bfloat16), lo.squeeze(-1).to(torch.bfloat16), back


keep, back = {}, {}
for k, x in w.items():
    name = k[:-len('.weight')] if k.endswith('.weight') else None
    g, bits = (EG, EB) if name and 'embed_tokens' in name else (G, BITS)
    if name and x.dim() == 2 and x.shape[1] % g == 0 and ('proj' in name or 'embed_tokens' in name):
        p, s, b, d = squeeze(x, g, bits)
        keep[k], keep[name + '.scales'], keep[name + '.biases'] = p, s, b
        back[k] = d.to(x.dtype)
    else:
        keep[k] = x
        back[k] = x
save_file({k: v.contiguous() for k, v in keep.items()}, os.path.join(dst, 'model.safetensors'), metadata={'format': 'mlx'})
cfg = json.load(open(os.path.join(src, 'config.json'), encoding='utf-8'))
cfg['quantization'] = {'group_size': G, 'bits': BITS}
if (EG, EB) != (G, BITS): cfg['quantization']['model.embed_tokens'] = {'group_size': EG, 'bits': EB}
json.dump(cfg, open(os.path.join(dst, 'config.json'), 'w', encoding='utf-8'), indent=1)
for f in os.listdir(src):
    if f.endswith(('.json', '.txt')) and f != 'config.json' and not f.startswith('hold') and not f.startswith('考试'):
        shutil.copy(os.path.join(src, f), os.path.join(dst, f))
print('压好了', sum(os.path.getsize(os.path.join(dst, f)) for f in os.listdir(dst)) // 2**20, 'MB', flush=True)

# 拿压过又放回去的那份跟原来的比：同样几句话，下一个字猜得一样的有多少
tok = AutoTokenizer.from_pretrained(src)
dev = os.environ.get('DEV', 'cuda')
a = AutoModelForCausalLM.from_pretrained(src, dtype=torch.bfloat16).to(dev).eval()
b = AutoModelForCausalLM.from_pretrained(src, dtype=torch.bfloat16)
b.load_state_dict(back, strict=False); b = b.to(dev).eval()
# BACK=目录：把压过又放回去的那份存成普通模型，拿去考小千问.py 真考一遍
if os.environ.get('BACK'):
    bd = os.environ['BACK']
    b.save_pretrained(bd, safe_serialization=True); tok.save_pretrained(bd)
    for f in ('guide.json', 'hold.jsonl'): shutil.copy(os.path.join(src, f), os.path.join(bd, f))
same = total = 0
START = tok.encode('<|im_start|>assistant\n')
for line in open(os.path.join(src, 'hold.jsonl'), encoding='utf-8'):
    ids = tok.apply_chat_template(json.loads(line), tools=json.load(open(os.path.join(src, 'guide.json'), encoding='utf-8'))['tools'], tokenize=True, enable_thinking=False)[:3584]
    # 只看它自己说话的那些位置
    keep, i = [False] * len(ids), 0
    while i < len(ids):
        if ids[i:i + len(START)] == START:
            j = i + len(START)
            while j < len(ids) and ids[j] != tok.convert_tokens_to_ids('<|im_end|>'): keep[j - 1] = True; j += 1
            i = j
        i += 1
    x = torch.tensor([ids]).to(dev)
    with torch.no_grad():
        pa, pb = a(x).logits.argmax(-1)[0], b(x).logits.argmax(-1)[0]
    m = torch.tensor(keep).to(dev)
    same += ((pa == pb) & m).sum().item(); total += m.sum().item()
print(f'{BITS} 位、{G} 个一组（词表 {EB} 位、{EG} 个一组）：它说话的地方，下一个字猜得一样的 {same / total:.1%}', flush=True)
