from kit import *
# 手机上交代的：岛上也问、也看得到进度，做完露一下就收；两件一起时先问要点头的
with Kit('手机的') as k:
    s = json.load(open(k.data + r'\state.json', encoding='utf-8')); print('存着的', list(s)[:6])
    k.api('isle_new', text='悉尼几点', provider='DeepSeek', files=''); k.api('isle_new', text='整理一下', provider='DeepSeek', files='')
    k.see('permit', 15); k.ok(True, '要点头的来了，排在答案前面'); k.snap('m1')
    k.tap('#l-permit .yes'); k.see('tell', 10); k.ok(True, '点完了，答案还在')
    k.tap('#l-tell .two button'); k.wait(lambda: 'out' in k.st()['paper'], 12, '纸'); time.sleep(1); 
    time.sleep(15.5); k.ok('out' not in k.st()['paper'] and k.st()['view'] == 'tuck', '十五秒没理，纸自己收上去，留一条'); k.snap('m2')
    k.tap('#l-tuck'); time.sleep(1.6); k.ok('out' in k.st()['paper'], '点那一条，纸又出来')
    k.p.js("yowo.away(true)"); k.ok(True, '全屏时'); k.p.js("yowo.away(false)")
