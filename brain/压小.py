# 把教好的小千问压成 4 位，存成手机上 MLX 认的样子：python 压小.py 教好的目录 输出目录
# MLX 的压法：每 64 个数一组，记一个比例和一个起点，每个数存成 0~15，8 个塞进一个 uint32（低位在前）。
# 压完拿压过的再算一遍，跟没压的比比，差太多就别用。
import sys, os, json, shutil
import torch
from safetensors.torch import load_file, save_file
from transformers import AutoModelForCausalLM, AutoTokenizer
sys.stdout.reconfigure(encoding='utf-8')
src, dst = sys.argv[1:3]
G, BITS = 64, 4
os.makedirs(dst, exist_ok=True)

w = {}
for f in os.listdir(src):
    if f.endswith('.safetensors'): w.update(load_file(os.path.join(src, f)))


def squeeze(x):
    out, inn = x.shape
    g = x.float().reshape(out, inn // G, G)
    lo, hi = g.amin(-1, keepdim=True), g.amax(-1, keepdim=True)
    scale = ((hi - lo) / (2 ** BITS - 1)).clamp(min=1e-8)
    q = ((g - lo) / scale).round().clamp(0, 2 ** BITS - 1).to(torch.int64).reshape(out, inn // 8, 8)
    packed = torch.zeros(out, inn // 8, dtype=torch.int64)
    for j in range(8): packed |= q[..., j] << (BITS * j)
    packed = packed.to(torch.uint32) if hasattr(torch, 'uint32') else packed.to(torch.int32)
    back = (q.reshape(out, inn // G, G).float() * scale + lo).reshape(out, inn)
    return packed, scale.squeeze(-1).to(torch.bfloat16), lo.squeeze(-1).to(torch.bfloat16), back


keep, back = {}, {}
for k, x in w.items():
    name = k[:-len('.weight')] if k.endswith('.weight') else None
    if name and x.dim() == 2 and x.shape[1] % G == 0 and ('proj' in name or 'embed_tokens' in name):
        p, s, b, d = squeeze(x)
        keep[k], keep[name + '.scales'], keep[name + '.biases'] = p, s, b
        back[k] = d.to(x.dtype)
    else:
        keep[k] = x
        back[k] = x
save_file({k: v.contiguous() for k, v in keep.items()}, os.path.join(dst, 'model.safetensors'), metadata={'format': 'mlx'})
cfg = json.load(open(os.path.join(src, 'config.json'), encoding='utf-8'))
cfg['quantization'] = {'group_size': G, 'bits': BITS}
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
same = total = 0
for line in open(os.path.join(src, 'hold.jsonl'), encoding='utf-8'):
    x = torch.tensor([tok.apply_chat_template(json.loads(line), tokenize=True, enable_thinking=False)[:1024]]).to(dev)
    with torch.no_grad():
        pa, pb = a(x).logits.argmax(-1), b(x).logits.argmax(-1)
    same += (pa == pb).sum().item(); total += pa.numel()
print(f'压过以后下一个字猜得一样的 {same / total:.1%}', flush=True)
