# 测完翻一遍真发给 AI 的请求，看改过的记忆有没有从别的路回来：python3 asked_check.py asked.jsonl
import json, re, sys
asked = [json.loads(l) for l in open(sys.argv[1], encoding='utf-8') if l.strip()]
bad = []


def last_user(a):
    us = [m for m in a['messages'] if m['role'] == 'user']
    return us[-1]['content'] if us and isinstance(us[-1]['content'], str) else ''


def said(a):      # 她说的那句（前面可能贴着翻出来的记忆）
    t = last_user(a)
    t = t.rsplit('\n\n', 1)[-1] if t.startswith('〔系统按这句话') else t
    return re.sub(r'^〔[^〕]*〕', '', t)      # 前面写着什么时候说的


def memo(a):      # 贴在她那句前面的记忆
    t = last_user(a)
    return t.rsplit('\n\n', 1)[0] if t.startswith('〔系统按这句话') else ''


def system(a): return ' '.join(m['content'] for m in a['messages'] if m['role'] == 'system')


food = [a for a in asked if said(a) == '晚上想吃牛肉粉 点的时候要备注啥吗']
if not food: bad.append('没找到牛肉粉那一问')
for a in food:
    if '香菜' not in memo(a): bad.append('新聊天里她那句前面没贴「怕香菜」')
    # 「另几段聊天里刚聊的」是原话：她先说米色、后改浅灰，两句都在、浅灰在后就对（装不下先丢早的，改口那句不会被丢）
    near = re.search(r'另几段聊天里[^\n]*\n(.*?)(?:\n\n|$)', memo(a), re.S)
    whole = json.dumps(a, ensure_ascii=False)
    if near:
        whole = whole.replace(json.dumps(near.group(1), ensure_ascii=False)[1:-1], '')
        hers = [l for l in near.group(1).split('\n') if l.startswith('对方：')]
        last = lambda w: max([i for i, l in enumerate(hers) if w in l], default=-1)
        if last('米色') > last('浅灰'): bad.append('另一段刚聊的带到了她说米色，没带到后来改的浅灰')
    if '米色' in whole: bad.append('改成浅灰以后，新聊天的请求里还有米色')
site = [a for a in asked if said(a) == '我那个网站弄到哪了' and any(m['role'] == 'tool' for m in a['messages'])]
if not site: bad.append('没找到翻项目那一次')
for a in site:
    got = ' '.join(m['content'] for m in a['messages'] if m['role'] == 'tool')
    if '浅灰' not in got or '米色' in got: bad.append('翻项目翻出来的不对：' + got[:80])
print('✔ 请求检查过了' if not bad else '\n'.join('✘ 请求检查：' + b for b in bad))
sys.exit(1 if bad else 0)
