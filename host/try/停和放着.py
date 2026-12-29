from kit import *
with Kit('停和放着') as k:
    p = k.p
    k.tap('#l-nub'); k.see('write'); time.sleep(.2); p.type('整理一下'); p.key('Enter', 13); k.see('permit', 15)
    p.key('Escape', 27); k.see('work'); k.ok(k.st()['work'] == '等待允许', '先放着：缩成一条写着等待允许'); k.snap('w1')
    k.tap('#l-work'); k.see('permit'); k.tap('#l-permit .two button'); time.sleep(.6); k.ok(os.path.exists(k.box + r'\旧资料'), '不允许就没删')
    k.wait(lambda: 'out' in k.st()['paper'], 12, '纸'); k.ok('本周资料' in p.js("document.querySelector('#l-tuck').textContent"), '条上写着文件名')
    time.sleep(1); k.tap('#paper'); p.js('yowo.opened(true, shown.run.id)'); time.sleep(.5); k.see('nub'); k.ok(True, '点开看过，纸收走')
    k.tap('#l-nub'); k.see('write'); time.sleep(.2); k.tap('#list .row'); k.see('talk'); time.sleep(.4); k.tap('#more textarea'); p.type('再短一点'); p.key('Enter', 13); time.sleep(1)
    k.tap('#stop'); time.sleep(.2); k.ok(p.js("document.querySelector('#stop').textContent") == '确认停止', '停止要点两下'); k.tap('#stop'); k.wait(lambda: '已停止' in p.js("document.querySelector('#all').textContent"), 8, '已停止'); k.snap('w2')
