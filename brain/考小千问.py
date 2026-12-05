# 考教好的小千问：python 考小千问.py 模型目录 [结果.txt]
# 一、留下没练的那些对话：每到它该说话的地方，让它自己说，看动的手对不对
# 二、旧考卷 题.txt、大考.txt：只问一句，把它的回答全写出来，交给人或 GPT 判
import sys, os, json, re
import torch
from transformers import AutoModelForCausalLM, AutoTokenizer
sys.stdout.reconfigure(encoding='utf-8')
here = os.path.dirname(os.path.abspath(__file__))
d = sys.argv[1]
out = open(sys.argv[2] if len(sys.argv) > 2 else os.path.join(d, '考试.txt'), 'w', encoding='utf-8')
tok = AutoTokenizer.from_pretrained(d)
model = AutoModelForCausalLM.from_pretrained(d, dtype=torch.bfloat16).cuda().eval()
g = json.load(open(os.path.join(d, 'guide.json'), encoding='utf-8'))
END = tok.convert_tokens_to_ids('<|im_end|>')


def say(msgs):
    x = tok.apply_chat_template(msgs, tools=g['tools'], add_generation_prompt=True, tokenize=True, enable_thinking=False)
    x = torch.tensor([x]).cuda()
    with torch.no_grad():
        y = model.generate(x, attention_mask=torch.ones_like(x), max_new_tokens=160, do_sample=False, eos_token_id=END, pad_token_id=END)
    return tok.decode(y[0, x.shape[1]:], skip_special_tokens=True).strip()


def calls(text):
    got = []
    for m in re.finditer(r'<tool_call>\s*(\{.*?\})\s*</tool_call>', text, re.S):
        try:
            c = json.loads(m.group(1)); got.append((c.get('name'), json.dumps(c.get('arguments') or {}, sort_keys=True, ensure_ascii=False)))
        except Exception: got.append(('坏的', m.group(1)[:60]))
    return got


right = total = 0
for line in open(os.path.join(d, 'hold.jsonl'), encoding='utf-8'):
    msgs = json.loads(line)
    for i, m in enumerate(msgs):
        if m['role'] != 'assistant': continue
        said = say(msgs[:i])
        want = [(c['function']['name'], json.dumps(c['function']['arguments'] or {}, sort_keys=True, ensure_ascii=False)) for c in m.get('tool_calls', [])]
        have = calls(said)
        ok = [w[0] for w in want] == [h[0] for h in have]
        right += ok; total += 1
        out.write(f"{'对' if ok else '错'}｜{msgs[i - 1]['content'][-80:]}\n  该：{m['content'][:80]} {want}\n  说：{re.sub(r'<tool_call>.*?</tool_call>', '', said, flags=re.S).strip()[:120]} {have}\n")
out.write(f'\n动手对了 {right}/{total}\n\n')
print('动手对了', right, '/', total, flush=True)

state = '〔现在：在聊天页；还没接任何 AI；剪贴板：空〕\n'
for name in ('题.txt', '大考.txt'):
    for line in open(os.path.join(here, name), encoding='utf-8').read().strip().splitlines():
        q, want = line.split('\t')
        said = say([{'role': 'system', 'content': g['system']}, {'role': 'user', 'content': state + q}])
        out.write(f'{q}\t该说：{want}\t它说：{said[:200]}\n')
out.close()
print('写好了', flush=True)
