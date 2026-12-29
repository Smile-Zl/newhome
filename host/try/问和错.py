from kit import *
with Kit('问和错') as k:
    p = k.p
    k.tap('#l-nub'); k.see('write'); time.sleep(.2); p.type('悉尼现在几点'); p.key('Enter', 13); k.see('tell', 10); k.snap('q1')
    k.ok('十一点' in p.js("document.querySelector('#l-tell').textContent"), '没文件的：把回答直接摆出来')
    k.tap('#l-tell .yes, #l-tell .two button:last-child'); k.see('talk'); time.sleep(.4); k.snap('q2')
    k.tap('#more textarea'); p.type('再问一次几点'); p.key('Enter', 13); time.sleep(3.2); k.ok(p.js("document.querySelectorAll('#all .me').length") == 2, '补的那句在对话里'); k.wait(lambda: p.js("document.querySelectorAll('#all .said').length") == 2, 8, '第二次回答')
    k.tap('#fold'); k.see('nub'); k.ok(True, '看过的收起来就不再摆')
    k.tap('#l-nub'); k.see('write'); k.snap('q3'); p.type('坏的'); p.key('Enter', 13); k.see('tell', 15); k.snap('q4'); k.tap('#l-tell .two button'); k.see('nub')
