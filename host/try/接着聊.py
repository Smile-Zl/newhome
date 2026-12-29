from kit import *
import datetime, hashlib
# 手机上的对话：先摆两段在电脑上，再点开接着说
A, B = '11111111-1111-4111-8111-111111111111', '22222222-2222-4222-8222-222222222222'
def seed(k):
    now = datetime.datetime.now(datetime.timezone.utc); z = lambda m: (now - datetime.timedelta(minutes=m)).isoformat(); os.makedirs(k.data + r'\chats', exist_ok=True)
    said = ['周末想出去走走，别太远', '两个小时以内的话，海边那条步道不错，走一趟三公里，路上有两家咖啡馆。', '周六会下雨吗', '周六下午有小雨，上午是阴天。想稳一点就放在周日，**晴，21 度**。']
    for i, title, m in [(A, '周末去哪儿', 3), (B, '面试自我介绍', 60 * 26)]:
        key = i + '~' + hashlib.sha256(b'p1').hexdigest()[:8]; json.dump({'id': i, 'phone': 'p1', 'title': title, 'who': 'DeepSeek', 'at': z(m), 'hash': 'h', 'lines': [{'id': f'{i[:4]}{n}', 'mine': n % 2 == 0, 'text': s, 'at': z(m + 9 - n)} for n, s in enumerate(said)]}, open(k.data + rf'\chats\{key}.json', 'w', encoding='utf-8'), ensure_ascii=False)
with Kit('接着聊', before=seed) as k:
    p = k.p; J = p.js; k.tap('#l-nub'); k.see('write'); time.sleep(.6); k.snap('h1'); k.ok(J("[...document.querySelectorAll('#list .row')].map(r=>r.textContent).join('|')") == '周末去哪儿手机上正在聊|面试自我介绍昨天', '两段都列着，最近的在前')
    k.tap('#list .row'); k.see('talk'); time.sleep(.5); k.snap('h2'); k.ok(J("document.querySelectorAll('#all .me').length") == 2 and '**' not in J("document.querySelector('#all').textContent"), '前面聊的都在')
    k.tap('#more textarea'); p.type('那周日几点出门好'); p.key('Enter', 13); time.sleep(.9); k.ok('正在回复' in J("document.querySelector('#all').textContent"), '写着正在回复'); k.snap('h3')
    k.wait(lambda: '十一点' in J("document.querySelector('#all').textContent"), 12, '回答'); k.ok(J("document.querySelector('#stop').hidden"), '答完了没有停止'); k.snap('h4'); seen = open(k.room + r'\ai.log', encoding='utf-8').read(); k.ok('DeepSeek：周六下午有小雨' in seen, '前面聊的带给了它')
    k.tap('#fold'); k.see('nub'); k.ok(True, '看过了，收起来不再摆')
    k.tap('#l-nub'); k.see('write'); time.sleep(.5); J("chat(now.chats.find(c => c.id.startsWith('2222')).id)"); k.see('talk'); time.sleep(.4); k.tap('#more textarea'); p.type('现在几点'); p.key('Enter', 13); time.sleep(.3); k.tap('#fold'); k.see('tell', 12); k.ok('接着聊' in J("document.querySelector('#l-tell').textContent"), '收起来等：答完自己亮出来'); k.snap('h5')
    J("document.querySelector('#l-tell .two button:last-child').click()"); k.see('talk'); time.sleep(.4); k.ok(J('chatting').startswith(B), '点接着聊，回到那一段')
