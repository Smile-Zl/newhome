# 测完翻一遍真发给 AI 的请求，看改过的记忆有没有从别的路回来：python3 asked_check.py asked.jsonl
import json, sys
asked = [json.loads(l) for l in open(sys.argv[1], encoding='utf-8') if l.strip()]
bad = []


def last_user(a):
    us = [m for m in a['messages'] if m['role'] == 'user']
    return us[-1]['content'] if us and isinstance(us[-1]['content'], str) else ''


def system(a): return ' '.join(m['content'] for m in a['messages'] if m['role'] == 'system')


food = [a for a in asked if last_user(a) == '晚上想吃牛肉粉 点的时候要备注啥吗']
if not food: bad.append('没找到牛肉粉那一问')
for a in food:
    if '香菜' not in system(a): bad.append('新聊天的系统提示里没带「怕香菜」')
    if '米色' in json.dumps(a, ensure_ascii=False): bad.append('改成浅灰以后，新聊天的请求里还有米色')
site = [a for a in asked if last_user(a) == '我那个网站弄到哪了' and any(m['role'] == 'tool' for m in a['messages'])]
if not site: bad.append('没找到翻项目那一次')
for a in site:
    got = ' '.join(m['content'] for m in a['messages'] if m['role'] == 'tool')
    if '浅灰' not in got or '米色' in got: bad.append('翻项目翻出来的不对：' + got[:80])
print('✔ 请求检查过了' if not bad else '\n'.join('✘ 请求检查：' + b for b in bad))
sys.exit(1 if bad else 0)
