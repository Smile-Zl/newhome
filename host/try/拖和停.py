from kit import *
with Kit('拖和停') as k:
    p = k.p; J = lambda e: p.js(e)
    def dnd(kind, data, end='drop'):
        J("(()=>{const d=new DataTransfer();d.setData(%s,%s);for(const n of ['dragenter','dragover'%s])dispatchEvent(Object.assign(new DragEvent(n,{dataTransfer:d,bubbles:true,cancelable:true})))})()" % (json.dumps(kind), json.dumps(data), ",'drop'" if end == 'drop' else ''))
    dnd('text/plain', '拖走不放', 'over'); time.sleep(.2); k.ok(k.st()['view'] == 'hover', '拖到上面张开'); time.sleep(1); k.ok(k.st()['view'] == 'nub', '拖走了自己合上')
    dnd('text/uri-list', 'https://www.example.com/a/b'); k.see('write'); dnd('text/plain', '一段从别处拖来的话，挺长的'); time.sleep(.3); k.ok(J('quotes.length') == 2, '链接和文字都加上了，不互相盖'); k.snap('n2')
    J("yowo.given(['C:\\\\a.txt'],1)"); time.sleep(.3); k.ok('未能添加' in k.st()['err'], '有一份没加上会说')
    J("files=[];quotes=[];chips()"); k.tap('#new textarea'); p.type('甲 再短一点'); p.key('Enter', 13); k.see('work'); k.tap('#l-work .plus'); k.see('write'); time.sleep(.3); p.type('乙 再短一点'); p.key('Enter', 13); k.see('work')
    k.wait(lambda: '×2' in J("document.querySelector('#clock').textContent"), 8, '×2'); k.ok(True, '两件同时做，条上写着 ×2'); k.snap('n3')
    k.tap('#l-work'); k.see('talk'); k.tap('#stop'); k.ok(J("document.querySelector('#stop').textContent") == '确认停止', '先确认'); J("talk(now.tasks.find(x=>x.id!==open).id)"); time.sleep(.6); k.ok(J("document.querySelector('#stop').textContent") == '停止', '换到另一件，确认不带过去')
    k.tap('#more textarea'); p.type('补到一半'); k.tap('#fresh'); k.see('write'); J("talk(now.tasks[0].id)"); time.sleep(.5); a = J('more.value'); J("talk(now.tasks[1].id)"); time.sleep(.5); k.ok('补到一半' in (a, J('more.value')), '补到一半的话各归各的')
