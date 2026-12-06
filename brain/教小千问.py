# 教小千问当引导员：python 教小千问.py 底子目录 练习对话.jsonl... 输出目录
# 练习对话一行一段：messages 里 app（现在的情况）/user/assistant（可带 tool_calls）/tool。
# 只在 assistant 说的话上算对错；留一成不练，最后拿它和考卷看看。
import sys, os, json, random, re
import torch
from transformers import AutoModelForCausalLM, AutoTokenizer
from peft import LoraConfig, get_peft_model
sys.stdout.reconfigure(encoding='utf-8')
here = os.path.dirname(os.path.abspath(__file__))

BASE = '你是这个 app 里的小帮手。对方还没接上自己的 AI，你陪着、一步一步带他接上；能动手就动手。一次只说一步，一两句，大白话。只照下面的说明答，说明里没有的就说不清楚，不编。对方用什么语言你就用什么语言。'
# 说明放在它眼前，照着答；「它能动的手」那节有工具定义了，不重复
_facts = open(os.path.join(here, '引导说明.md'), encoding='utf-8').read()
_facts = re.sub(r'## 它能动的手.*?(?=\n## )', '', _facts, flags=re.S)
_facts = re.sub(r'^# .*\n', '', _facts).strip()
SYSTEM = BASE + '\n\n说明：\n' + _facts


def s(about): return {'type': 'string', 'description': about}


ids = ['deepseek', 'claude', 'openai', 'gemini', 'kimi', 'qwen', 'glm', 'minimax', 'silicon', 'own']
TOOLS = [
    {'type': 'function', 'function': {'name': 'list_providers', 'description': '打开「接哪一家」的列表', 'parameters': {'type': 'object', 'properties': {}}}},
    {'type': 'function', 'function': {'name': 'open_connect', 'description': '打开某一家的接入页', 'parameters': {'type': 'object', 'properties': {'provider': {'type': 'string', 'enum': ids}}, 'required': ['provider']}}},
    {'type': 'function', 'function': {'name': 'open_key_site', 'description': '在 app 的小浏览器里打开那一家拿密钥的官网', 'parameters': {'type': 'object', 'properties': {'provider': {'type': 'string', 'enum': ids}}, 'required': ['provider']}}},
    {'type': 'function', 'function': {'name': 'set_proxy', 'description': '把对方这一句发来的代理地址填给某一家（没给就先问，不编）：找这家 AI 和打开这家官网都走它，别家照常直连', 'parameters': {'type': 'object', 'properties': {
        'provider': {'type': 'string', 'enum': ids}, 'address': s('socks5:// 或 http:// 开头')}, 'required': ['provider', 'address']}}},
    {'type': 'function', 'function': {'name': 'connect', 'description': '替对方接上眼前开着接入页的那一家。密钥从剪贴板拿', 'parameters': {'type': 'object', 'properties': {
        'provider': {'type': 'string', 'enum': ids}, 'key_from': {'type': 'string', 'enum': ['clipboard']}, 'address': s('自己填地址或中转时写'), 'proxy': s('要换条路时写')}, 'required': ['provider']}}},
]


def shape(d):
    """app 的话并进紧跟着的那句 user 前面"""
    out, note = [{'role': 'system', 'content': SYSTEM}], None
    # 早先编的对话里 set_proxy 没写给哪一家：照后面最近一次提到的那家补上
    later = None
    for m in reversed(d['messages']):
        for c in reversed(m.get('tool_calls') or []):
            a = c.get('arguments') or {}
            if a.get('provider'): later = a['provider']
            elif c.get('name') == 'set_proxy' and later: a['provider'] = later; c['arguments'] = a
    for m in d['messages']:
        r = m.get('role')
        if r == 'app': note = m.get('content', ''); continue
        if r == 'user':
            out.append({'role': 'user', 'content': (f'〔{note}〕\n' if note else '') + m.get('content', '')}); note = None
        elif r == 'assistant':
            a = {'role': 'assistant', 'content': m.get('content') or ''}
            calls = [{'type': 'function', 'function': {'name': c['name'], 'arguments': c.get('arguments') or {}}} for c in m.get('tool_calls') or [] if c.get('name')]
            if calls: a['tool_calls'] = calls
            out.append(a)
        elif r == 'tool':
            out.append({'role': 'tool', 'content': m.get('content', '')})
    return out


def load(paths):
    rows = []
    for p in paths:
        for line in open(p, encoding='utf-8'):
            line = line.strip()
            if not line.startswith('{'): continue
            try: d = json.loads(line)
            except Exception: continue
            msgs = shape(d)
            if any(m['role'] == 'assistant' for m in msgs) and msgs[1]['role'] == 'user': rows.append(msgs)
    return rows


if __name__ == '__main__':
    base, *files, dest = sys.argv[1:]
    tok = AutoTokenizer.from_pretrained(base)
    rows = load(files)
    random.seed(7); random.shuffle(rows)
    hold, rows = rows[:max(8, len(rows) // 10)], rows[max(8, len(rows) // 10):]
    print('练', len(rows), '段，留', len(hold), '段', flush=True)
    START = tok.encode('<|im_start|>assistant\n')
    END = tok.convert_tokens_to_ids('<|im_end|>')

    def encode(msgs):
        ids_ = tok.apply_chat_template(msgs, tools=TOOLS, tokenize=True, enable_thinking=False)
        mask, i, n = [0] * len(ids_), 0, len(START)
        while i < len(ids_):
            if ids_[i:i + n] == START:
                j = i + n
                while j < len(ids_) and ids_[j] != END: j += 1
                for k in range(i + n, min(j + 1, len(ids_))): mask[k] = 1      # 连着结尾那个记号一起学，它才知道停
                i = j
            i += 1
        return ids_[:3584], mask[:3584]

    data = [encode(m) for m in rows]
    print('最长', max(len(x) for x, _ in data), '个记号', flush=True)
    model = AutoModelForCausalLM.from_pretrained(base, dtype=torch.bfloat16).cuda()
    model.gradient_checkpointing_enable()
    model.enable_input_require_grads()
    model = get_peft_model(model, LoraConfig(r=32, lora_alpha=64, lora_dropout=.05, task_type='CAUSAL_LM',
                                             target_modules=['q_proj', 'k_proj', 'v_proj', 'o_proj', 'gate_proj', 'up_proj', 'down_proj']))
    opt = torch.optim.AdamW([p for p in model.parameters() if p.requires_grad], lr=2e-4, weight_decay=0)
    steps, epochs, acc = 0, 3, 8
    total = epochs * len(data) // acc
    sched = torch.optim.lr_scheduler.LambdaLR(opt, lambda t: min(1, (t + 1) / 20) * max(.05, 1 - t / max(1, total)))
    model.train()
    for ep in range(epochs):
        random.shuffle(data)
        run = 0
        for n, (x, m) in enumerate(data):
            x_ = torch.tensor([x]).cuda()
            y = torch.tensor([[t if k else -100 for t, k in zip(x, m)]]).cuda()
            loss = model(input_ids=x_, labels=y).loss / acc
            loss.backward(); run += loss.item() * acc
            if (n + 1) % acc == 0:
                torch.nn.utils.clip_grad_norm_(model.parameters(), 1.0)
                opt.step(); sched.step(); opt.zero_grad(); steps += 1
                if steps % 25 == 0: print(f'第 {ep + 1} 遍 {n + 1}/{len(data)} 损失 {run / (n + 1):.3f}', flush=True)
    model = model.merge_and_unload()
    model.eval()
    os.makedirs(dest, exist_ok=True)
    model.save_pretrained(dest, safe_serialization=True); tok.save_pretrained(dest)
    json.dump({'system': SYSTEM, 'tools': TOOLS}, open(os.path.join(dest, 'guide.json'), 'w', encoding='utf-8'), ensure_ascii=False, indent=1)
    with open(os.path.join(dest, 'hold.jsonl'), 'w', encoding='utf-8') as f:
        for h in hold: f.write(json.dumps(h, ensure_ascii=False) + '\n')
    print('教好了', dest, flush=True)
