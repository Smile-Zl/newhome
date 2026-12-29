from kit import *
with Kit('真Codex', provider=False) as k:
    print(k.cli('provider', '-style', 'codex')); p = k.p; k.give('访谈记录.txt', '价格.csv', '旧资料'); k.see('write'); time.sleep(1.7)
    p.type('把访谈记录和价格合成一份「周报.md」，十行以内。再把桌面上原来的「旧资料」文件夹改名成「旧资料-已处理」。'); k.wait(lambda: not p.js("document.querySelector('#new .go').disabled"), 8, '能发'); p.key('Enter', 13); k.see('work', 20); t0 = time.time(); last = ''
    while time.time() - t0 < 240:
        s = k.st(); 
        if s['work'] != last: last = s['work']; print(round(time.time() - t0), '条上写着', last[:90])
        if s['view'] == 'permit': print(round(time.time() - t0), '来问了', p.js("document.querySelector('#l-permit pre')?.textContent||document.querySelector('#l-permit').textContent")[:300]); k.snap('c1'); print('问的时候还没改', os.listdir(k.box)); k.tap('#l-permit .yes'); time.sleep(1)
        if s['view'] in ('tuck', 'tell'): break
        time.sleep(.5)
    print(round(time.time() - t0), k.st()['view'], os.listdir(k.box)); time.sleep(1.5); k.snap('c2'); k.p.js("talk(shown.id)"); time.sleep(1.2); k.snap('c3'); print(p.js("document.querySelector('#all').innerText")[:700])
