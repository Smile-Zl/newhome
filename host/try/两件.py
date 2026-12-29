from kit import *
with Kit('两件') as k:
    p = k.p; J = lambda e: p.js(e)
    k.tap('#l-nub'); k.see('write'); time.sleep(.2); p.type('整理一下'); p.key('Enter', 13); k.see('work')
    k.tap('#l-work .plus'); k.see('write'); k.ok(True, '正做着，也能再交代一件'); p.type('写到一半'); k.wait(lambda: not J("document.querySelector('#l-write .wait').hidden"), 15, '提醒条'); k.ok(k.st()['view'] == 'write' and J('write.value') == '写到一半', '写字时来了要点头的：不抢，只提一句'); k.snap('n1')
    k.tap('#l-write .wait'); k.see('permit'); k.ok(True, '点那一句就去点头'); k.tap('#l-permit .yes'); k.wait(lambda: 'out' in k.st()['paper'], 12, '纸'); time.sleep(.8); k.ok(len(k.st()['region']) == 2, '岛和纸各占各的一块'); print(k.st()['region'])
    k.tap('#l-tuck .plus'); k.see('write'); k.ok(J('write.value') == '写到一半', '没发的字还在')
    J("location.reload()"); time.sleep(1.5); k.ok(J("write.value") == '写到一半', '重开以后也还在')
