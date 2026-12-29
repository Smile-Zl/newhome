from kit import *
with Kit('走一遍') as k:
    p = k.p; k.snap('p0'); k.give('访谈记录.txt', '价格.csv', '旧资料'); k.see('write'); time.sleep(.3)
    p.type('整理成一份文档，旧的删掉'); k.snap('p1'); p.key('Enter', 13); k.see('work'); k.snap('p2')
    k.see('permit', 40); k.snap('p3'); k.ok(os.path.exists(k.box + r'\旧资料'), '没点头前旧资料还在')
    k.tap('#l-permit .yes'); k.wait(lambda: 'out' in k.st()['paper'], 15, '纸'); time.sleep(1.4); k.snap('p4'); k.ok(not os.path.exists(k.box + r'\旧资料'), '点了允许才删')
    k.tap('#l-tuck'); k.see('talk'); time.sleep(.5); k.snap('p5'); print(k.st())
    sheet('走一遍', ['p0', 'p1', 'p2', 'p3', 'p4', 'p5'])
