from kit import *
with Kit('没设', provider=False, env={'LANG_': 'en-US'}) as k:
    k.tap('#l-nub'); k.see('write'); k.snap('e1'); k.p.type('hello'); k.ok(k.p.js("document.querySelector('#new .go').disabled"), '没设 AI 发不出去')
    k.give(*['很长很长的文件名字%d号文件.txt' % i for i in range(8)]); time.sleep(.3); k.snap('e2')
    k.p.js("fetch('/admin/provider',{method:'POST',headers:{'X-Admin':key},body:JSON.stringify({style:'openai',base:'http://127.0.0.1:%d/v1',model:'m',name:'Local'})}).then(r=>r.text())" % k.ai); time.sleep(2)
    k.p.key('Enter', 13); time.sleep(1); k.ok('未能读取' in k.st()['err'], '文件没了会说'); k.snap('e3')
