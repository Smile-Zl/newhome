# 用真的鼠标、键盘试岛。会占住整台电脑，所以只在 GitHub 借来的 Windows 上跑（推 hand 分支，见 .github/workflows/hand.yml）
import os, sys
if os.environ.get('GITHUB_ACTIONS') != 'true': sys.exit('这个要动真的鼠标，只在借来的电脑上跑')
from kit import *
from PIL import ImageGrab
OUT = os.path.join(HERE, 'out'); os.makedirs(OUT, exist_ok=True); shots = 0
class MI(ctypes.Structure): _fields_ = [('x', w.LONG), ('y', w.LONG), ('d', w.DWORD), ('f', w.DWORD), ('t', w.DWORD), ('e', ctypes.c_size_t)]
class KI(ctypes.Structure): _fields_ = [('v', w.WORD), ('s', w.WORD), ('f', w.DWORD), ('t', w.DWORD), ('e', ctypes.c_size_t)]
class U(ctypes.Union): _fields_ = [('m', MI), ('k', KI)]
class IN(ctypes.Structure): _fields_ = [('t', w.DWORD), ('u', U)]
def send(i): u.SendInput(1, ctypes.byref(i), ctypes.sizeof(IN))
def mouse(f, x=0, y=0): W, H = u.GetSystemMetrics(0), u.GetSystemMetrics(1); send(IN(0, U(m=MI(int(x * 65535 / (W - 1)), int(y * 65535 / (H - 1)), 0, f, 0, 0))))
def move(x, y): mouse(0x8001, x, y)
def click(x, y): move(x, y); time.sleep(.15); mouse(2); time.sleep(.06); mouse(4); time.sleep(.15)
def drag(a, b, steps=30, hold=None):
    move(*a); time.sleep(.2); mouse(2); time.sleep(.15)
    for i in range(1, steps + 1): move(a[0] + (b[0] - a[0]) * i / steps, a[1] + (b[1] - a[1]) * i / steps); time.sleep(.04)
    time.sleep(.4); hold and hold(); mouse(4); time.sleep(.8)
def vk(v, scan=False):
    s = u.MapVirtualKeyW(v, 0)
    for up in (0, 2): send(IN(1, U(k=KI(v, s, up, 0, 0)))); time.sleep(.05)
def say(t):
    for c in t:
        for up in (0, 2): send(IN(1, U(k=KI(0, ord(c), 4 | up, 0, 0))))
        time.sleep(.02)
def shot(n): global shots; shots += 1; ImageGrab.grab().save(os.path.join(OUT, f'{shots:02d}-{n}.png'))
u.GetForegroundWindow.restype = ctypes.c_void_p; u.FindWindowW.restype = ctypes.c_void_p
def front(): b = ctypes.create_unicode_buffer(99); u.GetWindowTextW(ctypes.c_void_p(u.GetForegroundWindow()), b, 99); return b.value
def seen(): return bool(win()) and bool(u.IsWindowVisible(ctypes.c_void_p(win())))
def ps(*a, wait=True):
    c = ['powershell', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', os.path.join(HERE, a[0]), *a[1:]]
    if wait: r = subprocess.run(c, capture_output=True, text=True, timeout=60); r.stderr and print(r.stderr[:600]); return r.stdout.strip()
    return subprocess.Popen(c, creationflags=0x08000000)
def text(f): return open(f, encoding='utf-8-sig').read() if os.path.exists(f) else ''
def until(f, sec=8):
    end = time.time() + sec
    while time.time() < end:
        if f(): return True
        time.sleep(.15)
    return False
CB = ctypes.WINFUNCTYPE(ctypes.c_bool, ctypes.c_void_p, ctypes.c_void_p)
def windows():      # 屏幕上现在有哪些看得见的窗口：{编号: (类, 标题)}
    out = {}
    def one(h, _):
        if u.IsWindowVisible(ctypes.c_void_p(h)): a, b = ctypes.create_unicode_buffer(99), ctypes.create_unicode_buffer(199); u.GetClassNameW(ctypes.c_void_p(h), a, 99); u.GetWindowTextW(ctypes.c_void_p(h), b, 199); out[h] = (a.value, b.value)
        return True
    u.EnumWindows(CB(one), None); return out
class Watch:      # 一直盯着：有没有冒出过黑窗口
    def __enter__(s): s.old = set(windows()); s.seen = {}; s.run = True; s.t = threading.Thread(target=s.loop, daemon=True); s.t.start(); return s
    def loop(s):
        while s.run:
            for h, x in windows().items():
                if h not in s.old and h not in s.seen: s.seen[h] = x
            time.sleep(.02)
    def __exit__(s, *e): s.run = False; s.t.join(2)
    def black(s): return [x for x in s.seen.values() if x[0] in ('ConsoleWindowClass', 'CASCADIA_HOSTING_WINDOW_CLASS', 'PseudoConsoleWindow')]
def two(s): s.cli('provider', '-style', 'openai', '-base', f'http://127.0.0.1:{s.ai}/v1', '-model', '另一个', '-name', 'Kimi')
def clear(): subprocess.run(['powershell', '-NoProfile', '-Command', '(New-Object -ComObject Shell.Application).MinimizeAll()'], timeout=30); time.sleep(1.5)      # 借来的电脑上开着一个黑窗口，挡着桌面
class Hands(Kit):
    def nub(s):      # 不管开着什么，先收起来
        for _ in range(3):
            if s.st()['view'] == 'nub': return
            click(120, 500); time.sleep(1.2)
            if s.st()['view'] in ('tuck', 'tell'): s.p.js("tucked.add(shown.run.id);put(null);settle()"); time.sleep(.8)
    def at(s, q): r = w.RECT(); u.GetWindowRect(ctypes.c_void_p(win()), ctypes.byref(r)); z = u.GetDpiForWindow(ctypes.c_void_p(win())) / 96; x, y = s.rect(q); return r.left + x * z, r.top + y * z
    def hit(s, q): time.sleep(.7); click(*s.at(q))
    def paper(s, sec=25): s.wait(lambda: 'out' in s.st()['paper'], sec, '纸'); time.sleep(1.5)
desk = os.path.join(os.environ['USERPROFILE'], 'Desktop')
def part(k, name, f):
    print('——', name)
    try: f()
    except Exception as e: k.ok(False, f'{name}：{e}'); shot(name + '-坏了')
PLAIN = 'PATH PATHEXT SYSTEMROOT WINDIR COMSPEC SYSTEMDRIVE TEMP TMP HOME USERPROFILE HOMEDRIVE HOMEPATH APPDATA LOCALAPPDATA PROGRAMFILES PROGRAMFILES(X86) PROGRAMW6432 PROGRAMDATA COMMONPROGRAMFILES PSMODULEPATH LANG USERNAME OS NUMBER_OF_PROCESSORS PROCESSOR_ARCHITECTURE'.split()      # 跟 run.go 的 plainEnv 一样
def hands():
    print('PSModulePath', os.environ.get('PSModulePath'))
    with Hands('真手', real=True, hands=True, before=two) as k:
        J = k.p.js; log = k.room + r'\taker'; clear(); k.ok(seen() and not u.IsIconic(ctypes.c_void_p(win())), '收起所有窗口，岛还在'); t = ps('收.ps1', '-Log', log, wait=False); until(lambda: front() == 'Taker', 20); time.sleep(1); shot('开始')
        print('屏幕', u.GetSystemMetrics(0), u.GetSystemMetrics(1), '最前面', front(), '岛', seen())
        def focus():
            click(120, 500); say('a'); k.ok(until(lambda: text(log + '.text') == 'a'), '旁边的程序打得进字'); J("window.__v=[]")
            click(*k.at('#l-nub')); k.see('write'); time.sleep(.6); shot('点开'); say('整理成一份 再短一点'); time.sleep(.3)
            k.ok(J('write.value') == '整理成一份 再短一点', '点开就能打字：' + J('write.value')); k.ok(k.st()['view'] == 'write', '打字时不自己收')
            vk(13); k.see('work'); k.ok(until(lambda: front() == 'Taker', 3), '发出去以后，焦点还给刚才的程序：' + front()); say('b'); k.ok(until(lambda: text(log + '.text') == 'ab', 3), '接着打的字进了刚才的程序：' + text(log + '.text')); shot('干活')
        def give():
            k.paper(); shot('纸'); x, y = k.at('#paper'); drag((x, y), (330, 640), hold=lambda: shot('拖到别的程序上'))
            k.ok(until(lambda: '本周资料.md' in text(log + '.drop'), 5), '纸拖进别的程序，收到的是文件：' + text(log + '.drop').strip()); k.ok(until(lambda: 'out' not in k.st()['paper'], 5), '拖走了纸就收起来'); shot('拖完')
        def desktop():
            k.nub(); click(*k.at('#l-nub')); k.see('write'); time.sleep(.5); say('再来一份 再短一点'); vk(13); k.paper(); f = os.path.join(desk, '本周资料.md'); drag(k.at('#paper'), (850, 560), hold=lambda: shot('拖到桌面上'))
            k.ok(until(lambda: os.path.exists(f), 6), '纸拖到桌面，桌面上就有这份文件'); time.sleep(1); shot('桌面'); print(os.listdir(desk))
        def bring():      # 刚才扔到桌面上的那份，再拖回来
            k.nub(); a = (897, 522); shot('桌面上的图标')
            drag(a, (512, 5), hold=lambda: (shot('拖到岛上'), k.ok(k.st()['view'] == 'hover', '拖到顶上，岛张开'), move(700, 600), time.sleep(1.5), k.ok(k.st()['view'] != 'hover', '没放手拖走，岛合上'), move(520, 8), time.sleep(.3), move(512, 6), time.sleep(.5)))
            k.see('write', 5); k.ok(J('files.join("|")').endswith('本周资料.md'), '放手就收下，拿得到原件在哪：' + J('files.join("|")')); shot('收下')
        def pick():
            k.nub(); click(*k.at('#l-nub')); k.see('write')
            k.hit('#new textarea'); say('写到一半'); k.hit('#who'); time.sleep(.8); shot('选 AI'); k.ok(k.st()['view'] == 'write', '打开选 AI 的单子，岛不收'); was = J('who.value'); vk(0x28); vk(0x28); vk(0x26 if J('who.selectedIndex') else 0x28); vk(13); time.sleep(.5)
            print('选了', was, '→', J('who.value')); k.ok(k.st()['view'] == 'write', '选完了岛还在'); click(120, 500); time.sleep(.8); k.ok(k.st()['view'] == 'nub', '点别处就收'); k.ok(front() == 'Taker', '点别处就去别处：' + front())
            click(*k.at('#l-nub')); k.see('write'); k.ok(J('write.value') == '写到一半', '写到一半的还在'); vk(0x1B); time.sleep(.8); k.ok(k.st()['view'] == 'nub', '按 Esc 收起'); k.ok(front() == 'Taker', 'Esc 以后焦点还回去：' + front())
        def through():
            k.nub(); h = u.FindWindowW(None, 'Taker'); u.SetWindowPos(ctypes.c_void_p(h), None, 300, 60, 420, 260, 0x10); time.sleep(.5); n = len(text(log + '.text')); click(500, 120); say('c'); k.ok(until(lambda: len(text(log + '.text')) == n + 1, 3), '岛下面空着的地方，点得到后面的程序'); shot('点到后面'); u.SetWindowPos(ctypes.c_void_p(h), None, 20, 440, 420, 260, 0x10)
        def full():
            f = ps('收.ps1', '-Log', log + 'f', '-Full', wait=False); k.ok(until(lambda: not seen(), 12), '别的程序占满屏幕，岛躲起来'); shot('全屏'); subprocess.run(['taskkill', '/T', '/F', '/PID', str(f.pid)], capture_output=True); k.ok(until(seen, 5), '退出全屏，岛回来')
            e = subprocess.Popen([r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe', '--user-data-dir=' + k.room + r'\e2', '--no-first-run', '--start-maximized', 'data:text/html,<title>Film</title><body style=background:black>']); until(lambda: 'Film' in front(), 20); time.sleep(3); shot('浏览器最大化'); k.ok(seen(), '浏览器只是最大化，岛还在')
            vk(0x7A); k.ok(until(lambda: not seen(), 6), '浏览器全屏（看片），岛躲起来'); shot('浏览器全屏'); vk(0x7A); k.ok(until(seen, 6), '退出浏览器全屏，岛回来'); subprocess.run(['taskkill', '/T', '/F', '/PID', str(e.pid)], capture_output=True)
        def black():
            k.nub(); w1 = Watch()
            for env in (None, {x: y for x, y in os.environ.items() if x.upper() in PLAIN}):      # 这台机器自己跑一条要多久
                at = time.time(); subprocess.run(['powershell', '-NoProfile', '-NonInteractive', '-Command', 'Get-ChildItem .'], capture_output=True, stdin=subprocess.DEVNULL, env=env, cwd=k.data, creationflags=0x08000000); print('直接跑一条', '原样' if env is None else '只留后台给的那些', f'{time.time() - at:.1f} 秒')
            with w1: click(*k.at('#l-nub')); k.see('write'); time.sleep(.5); say('看看资料'); at = time.time(); vk(13); k.see('permit', 100); print(f'到等点头用了 {time.time() - at:.1f} 秒'); [print('  ', e['at'][11:23], e['kind'], e['text'][:50]) for e in json.load(open(k.data + r'\state.json', encoding='utf-8'))['events'][-6:]]; print('  AI', [x[:60] for x in open(k.room + r'\ai.log', encoding='utf-8').read().splitlines()[-3:]]); shot('等点头'); click(120, 500); time.sleep(.6); k.p.js('folded.clear();settle()'); k.see('permit'); k.hit('#l-permit .yes'); k.ok(until(lambda: front() == 'Taker', 4), '点完「允许」，焦点还给刚才的程序：' + front()); k.paper(100)
            k.ok(not w1.black(), '它跑命令的时候不冒黑窗口：' + str(w1.black()))
        def again():
            k.wait(lambda: not J('now.tasks.some(live)'), 60, '前面的做完'); J('for(const x of now.tasks)if(x.run)tucked.add(x.run.id);put(null);settle()'); time.sleep(1); click(*k.at('#l-tuck .plus' if k.st()['view'] == 'tuck' else '#l-nub')); k.see('write'); time.sleep(.5); say('现在几点'); vk(13); k.see('tell', 30); time.sleep(.6); shot('答案')
            k.hit('#l-tell .two button:nth-child(2)'); time.sleep(1.5); k.ok(k.st()['view'] == 'talk', '点「接着做」打开，不又收起来：' + k.st()['view']); say('再说说'); time.sleep(.3); k.ok(J('more.value') == '再说说', '打开就能接着说：' + J('more.value')); shot('接着说'); J("more.value='';grow(more)"); vk(0x1B)
        for n, f in (('焦点', focus), ('拖出去', give), ('拖到桌面', desktop), ('拖进来', bring), ('单子', pick), ('点到后面', through), ('跑命令', black), ('接着做', again), ('全屏', full)): part(k, n, f)
        subprocess.run(['taskkill', '/T', '/F', '/PID', str(t.pid)], capture_output=True)
def typing():      # 中文输入法：打着字，候选窗出来，岛不能收
    with Hands('输入法', real=True, hands=True) as k:
        J = k.p.js
        def f():
            u.LoadKeyboardLayoutW.restype = ctypes.c_void_p; click(*k.at('#l-nub')); k.see('write'); time.sleep(1); key = lambda: u.GetKeyboardLayout(u.GetWindowThreadProcessId(ctypes.c_void_p(u.GetForegroundWindow()), None)) & 0xffff
            print('键盘', hex(key()), '装着的', u.GetKeyboardLayoutList(0, None)); shot('打字以前')
            if key() != 0x804: u.PostMessageW(ctypes.c_void_p(u.GetForegroundWindow()), 0x50, 0, ctypes.c_void_p(u.LoadKeyboardLayoutW('00000804', 1))); time.sleep(1.5); shot('换到中文')
            print('键盘', hex(u.GetKeyboardLayout(u.GetWindowThreadProcessId(ctypes.c_void_p(win()), None)) & 0xffffffff))
            J("window.__c=[];for(const n of ['compositionstart','compositionend'])addEventListener(n,e=>__c.push(n+':'+e.data))")
            for c in 'nihao': vk(ord(c.upper())); time.sleep(.15)
            time.sleep(1.2); shot('候选'); print(J('JSON.stringify([write.value,__c])')); k.ok(J('write.value') != 'nihao', '输入法真的接上了：' + J('write.value')); k.ok(k.st()['view'] == 'write', '候选窗出来，岛不收')
            vk(0x20); time.sleep(.8); shot('上屏'); k.ok(J('write.value') == '你好', '选中的字进了框里：' + J('write.value')); k.ok(k.st()['view'] == 'write', '选完字岛还在')
            for c in 'zaijian': vk(ord(c.upper()))
            time.sleep(.8); vk(13); time.sleep(.8); k.ok(k.st()['view'] == 'write' and 'zaijian' in J('write.value'), '拼音还没选完按回车，是上屏不是发送：' + J('write.value')); shot('回车')
        part(k, '输入法', f)
def opened():      # 像头一回拿到的人那样：真的拿鼠标双击桌面上的图标
    import shutil
    ok = lambda c, t: print(('过 ' if c else '没过 ') + t); home = os.environ['USERPROFILE']; exe = home + r'\Desktop\Yowo 后台.exe'; data = os.environ['APPDATA'] + r'\newhome-host'; state = data + r'\state.json'
    shutil.copy(EXE, exe); clear(); time.sleep(3); shot('桌面'); twice = lambda: (clear(), move(38, 520), time.sleep(.2), [(mouse(2), time.sleep(.04), mouse(4), time.sleep(.09)) for _ in range(2)])
    up = lambda: os.system('curl -s -o nul http://127.0.0.1:8787/hello') == 0; page = lambda: [x[1] for x in windows().values() if 'Yowo' in x[1] and x[0].startswith('Chrome')]
    with Watch() as a: at = time.time(); twice(); until(page, 40); took = time.time() - at; time.sleep(3)
    shot('双击以后'); ok(page(), f'双击，{took:.1f} 秒后浏览器里打开设置页：{page()}'); ok(not a.black(), '没有冒出黑窗口：' + str(a.black())); ok(until(up, 5), '后台开着'); ok(until(seen, 15), '岛出来了'); shot('岛出来了')
    raw = open(state, encoding='utf-8').read(); ok('"sealed"' in raw and '"admin": ""' in raw, '口令锁着存的'); print('最前面', front())
    with Watch() as a: twice(); time.sleep(6)
    ok(not a.black() and len([1 for l in os.popen('tasklist /fi "imagename eq newhome-host.exe"').read().splitlines() if 'newhome' in l]) == 2, '再双击一次，不多开一份'); shot('再双击')
    r = subprocess.run([exe, 'status'], capture_output=True, text=True, encoding='utf-8'); ok('后台编号' in r.stdout, '别的程序接得到它的输出'); subprocess.Popen('start conhost.exe cmd /k "' + exe + '" status', shell=True); time.sleep(4); shot('命令行里敲')
    subprocess.run(['taskkill', '/F', '/IM', 'newhome-host.exe'], capture_output=True); time.sleep(2); open(state, 'w', encoding='utf-8').write(raw.replace('"sealed": "win:', '"sealed": "win:AAAA')); bad = open(state, encoding='utf-8').read(); dlg = lambda: [h for h, x in windows().items() if x == ('#32770', 'Yowo')]
    twice(); ok(until(dlg, 15), '锁打不开，弹出来问'); time.sleep(.5); shot('弹窗'); ok(front() == 'Yowo', '弹窗在最前面，键盘就在它上头：' + front()); vk(0x1B); time.sleep(2); ok(not dlg() and not up() and open(state, encoding='utf-8').read() == bad, '取消：什么也不动')
    twice(); until(dlg, 15); time.sleep(.5); vk(0x25); vk(13); ok(until(up, 20), '确定：重新开起来'); time.sleep(5); shot('重新设置以后'); ok(len([f for f in os.listdir(data) if f.startswith('state-2')]) == 1, '原来那份另存着')
try: {'双击': opened, '手': hands, '输入法': typing}[sys.argv[1]]()
except Exception as e: print('出事：', e); shot('没开起来')
