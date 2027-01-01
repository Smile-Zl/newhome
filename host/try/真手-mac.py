# 用真的鼠标、键盘试 Mac 上的岛。会占住整台电脑，所以只在 GitHub 借来的 Mac 上跑（推 mac 分支，见 .github/workflows/mac.yml）
import os, sys
if os.environ.get('GITHUB_ACTIONS') != 'true': sys.exit('这个要动真的鼠标，只在借来的电脑上跑')
import json, queue, subprocess, threading, time, urllib.request
import Quartz as Q
from AppKit import NSWorkspace, NSRunningApplication
HERE = os.path.dirname(os.path.abspath(__file__)); OUT = os.path.join(HERE, 'out'); os.makedirs(OUT, exist_ok=True)
ROOM, PORT, AI = '/tmp/yi', 18797, 18798; os.environ['YOWO_PLAIN'] = '1'
bad = []; shots = 0
def ok(name, good, more=''): print(('过   ' if good else '没过 ') + name, more if not good else '', flush=True); good or bad.append(name)
def until(f, sec=10):
    end = time.time() + sec
    while time.time() < end:
        try:
            x = f()
            if x: return x
        except Exception as e: err = e
        time.sleep(.15)
    return None
def shot(n): global shots; shots += 1; subprocess.run(['screencapture', '-x', os.path.join(OUT, f'{shots:02d}-{n}.png')], timeout=30)
def post(e): Q.CGEventPost(Q.kCGHIDEventTap, e)
def mouse(k, x, y): post(Q.CGEventCreateMouseEvent(None, k, (x, y), Q.kCGMouseButtonLeft))
def move(x, y): mouse(Q.kCGEventMouseMoved, x, y)
def click(x, y): move(x, y); time.sleep(.2); mouse(Q.kCGEventLeftMouseDown, x, y); time.sleep(.06); mouse(Q.kCGEventLeftMouseUp, x, y); time.sleep(.3)
def drag(a, b, n=40, hold=None):
    move(*a); time.sleep(.3); mouse(Q.kCGEventLeftMouseDown, *a); time.sleep(.3)
    for i in range(1, n + 1): mouse(Q.kCGEventLeftMouseDragged, a[0] + (b[0] - a[0]) * i / n, a[1] + (b[1] - a[1]) * i / n); time.sleep(.04)
    time.sleep(.6); hold and hold(); mouse(Q.kCGEventLeftMouseUp, *b); time.sleep(1)
def key(code, flags=0):
    for down in (True, False): e = Q.CGEventCreateKeyboardEvent(None, code, down); Q.CGEventSetFlags(e, flags); post(e); time.sleep(.05)
def say(s):
    for c in s:
        for down in (True, False): e = Q.CGEventCreateKeyboardEvent(None, 0, down); Q.CGEventSetFlags(e, 0); Q.CGEventKeyboardSetUnicodeString(e, len(c), c); post(e)
        time.sleep(.03)
def move_held(x, y):
    for i in range(3): mouse(Q.kCGEventLeftMouseDragged, x + i, y); time.sleep(.15)
CMD = Q.kCGEventFlagMaskCommand
def app(name): return [x for x in NSWorkspace.sharedWorkspace().runningApplications() if x.bundleIdentifier() == name]      # 不用 AppleScript：这种机器上它会停在「让不让控制」那个框上
def front(): Q.CFRunLoopRunInMode(Q.kCFRunLoopDefaultMode, .05, False); return NSWorkspace.sharedWorkspace().frontmostApplication().localizedName()
def window(on=True):      # 岛的窗口在哪（左、上、宽、高）
    for w in Q.CGWindowListCopyWindowInfo(Q.kCGWindowListOptionOnScreenOnly if on else Q.kCGWindowListOptionAll, 0):
        if w['kCGWindowOwnerPID'] == isle.pid and w.get('kCGWindowLayer', 0) > 0: b = w['kCGWindowBounds']; return [int(b[k]) for k in ('X', 'Y', 'Width', 'Height')]
ADMIN = ''
def admin(op, **b):
    r = urllib.request.Request(f'http://127.0.0.1:{PORT}/admin/{op}', json.dumps(b).encode(), {'X-Admin': ADMIN, 'Content-Type': 'application/json'}); return urllib.request.urlopen(r, timeout=10).read().decode()
def js(e, sec=8):
    while not said.empty(): said.get()
    isle.stdin.write(e.replace('\n', ' ') + '\n'); isle.stdin.flush()
    r, err = said.get(timeout=sec)
    if err: raise Exception(err)
    return r
W0 = lambda: Q.CGDisplayBounds(Q.CGMainDisplayID()).size.width / 2 - 320      # 网页的左边在屏幕哪儿
def at(sel):      # 网页里的一样东西，中间在屏幕哪儿
    x, y = js(f"(()=>{{const r=document.querySelector({json.dumps(sel)}).getBoundingClientRect();return [r.x+r.width/2,r.y+r.height/2]}})()"); return W0() + x, TOP + y
view = lambda: js('view')

subprocess.run(['rm', '-rf', ROOM]); os.makedirs(ROOM); old = os.path.join(ROOM, '旧的'); os.makedirs(old)
yowo = os.path.join(HERE, 'yowo')
subprocess.run(['clang', '-fobjc-arc', '-framework', 'Cocoa', '-framework', 'Carbon', '-o', ROOM + '/drag', os.path.join(HERE, '拖源.m')], check=True)
subprocess.Popen([ROOM + '/drag', '底'])
subprocess.Popen([sys.executable, os.path.join(HERE, 'fake.py'), old, str(AI), os.path.join(ROOM, 'ai.log')])
time.sleep(1)
subprocess.run([yowo, 'provider', '-data', ROOM + '/d', '-port', str(PORT), '-style', 'openai', '-base', f'http://127.0.0.1:{AI}/v1', '-model', 'm', '-name', 'DeepSeek'], env={**os.environ, 'NEWHOME_KEY': 'x'})
log = open(os.path.join(OUT, 'host.txt'), 'w')
host = subprocess.Popen([yowo, 'run', '-data', ROOM + '/d', '-port', str(PORT), '-listen', f'127.0.0.1:{PORT}'], stdout=log, stderr=log)
until(lambda: urllib.request.urlopen(f'http://127.0.0.1:{PORT}/hello', timeout=2), 20)
ADMIN = json.load(open(ROOM + '/d/state.json'))['admin']
own = until(lambda: [w for w in Q.CGWindowListCopyWindowInfo(Q.kCGWindowListOptionOnScreenOnly, 0) if 'yowo' in str(w.get('kCGWindowOwnerName')).lower()], 25)
ok('后台开着，岛自己就在', bool(own)); shot('后台自己开的')
admin('isle_on', on='off')      # 换成自己拉起来的这一个：能从里面问话
ok('关了开关，岛就收走', bool(until(lambda: not [w for w in Q.CGWindowListCopyWindowInfo(Q.kCGWindowListOptionOnScreenOnly, 0) if 'yowo' in str(w.get('kCGWindowOwnerName')).lower()])))
said = queue.Queue(); isle = subprocess.Popen([yowo, 'isle', '-data', ROOM + '/d', '-port', str(PORT)], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=log, text=True, env={**os.environ, 'YOWO_ISLE_TEST': '1'})
def hear():
    for l in isle.stdout:
        if l[0] == '=': said.put(json.loads(l[1:]))
        else: print('岛：', l.strip(), flush=True)
threading.Thread(target=hear, daemon=True).start()
ok('那一页跑起来了', bool(until(lambda: view() == 'nub', 30))); time.sleep(1.5)
box = until(window); print('岛', box, '屏幕', Q.CGDisplayBounds(Q.CGMainDisplayID()).size); TOP = box[1]
ok('只占一小块、在正中', box[2] <= 130 and box[3] <= 16 and abs(box[0] + box[2] / 2 - W0() - 320) < 2, box); shot('小边')

note = ROOM + '/记事.txt'; open(note, 'w').write('')
subprocess.run(['open', '-a', 'TextEdit', note]); time.sleep(4); shot('记事')
me = until(lambda: front() in ('TextEdit', '文本编辑') and front(), 10); ok('先在写字', bool(me), front())
saved = lambda: open(note, encoding='utf-8').read()
def typed(s, name):
    say(s); time.sleep(.4); key(1, CMD); ok(name, bool(until(lambda: s in saved(), 5)), saved()[-60:])
typed('先写几个字', '字打得进别的程序')

click(W0() + 320, TOP + 5); ok('点一下就能写', bool(until(lambda: view() == 'write' and js('document.hasFocus()&&document.activeElement===write'), 5)), view())
print('头一回点开', js('[document.hasFocus(),document.activeElement.tagName,getComputedStyle(write).visibility,user]'), js('?窗口'))
ok('没把正用的程序切走', front() == me, front()); time.sleep(.8); shot('写')
say('一二三'); time.sleep(.4); key(0, CMD); time.sleep(.2); key(8, CMD); time.sleep(.4); ok('全选、拷贝', subprocess.run(['pbpaste'], capture_output=True, text=True).stdout == '一二三'); key(51); time.sleep(.3)
ok('退格删掉', js('write.value') == '', js('write.value'))
key(53); ok('按 Esc 收起', bool(until(lambda: view() == 'nub', 4)), view()); typed('收起以后', '焦点还给刚才的程序')
click(W0() + 320, TOP + 5); until(lambda: view() == 'write', 4); time.sleep(.4)
click(300, 300); print('换拼音', subprocess.run([ROOM + '/drag', '输入法', 'com.apple.inputmethod.SCIM.ITABC'], capture_output=True, text=True).stdout.split()); time.sleep(6)
def pin():
    for c in (45, 34, 4, 0, 31): key(c); time.sleep(.15)
pin(); time.sleep(1); shot('拼音-别处'); key(49); time.sleep(.5); key(1, CMD); time.sleep(.5); print('先在文本编辑里打一回：', saved()[-10:])      # 这台机器的输入法行不行，先有个底
click(W0() + 320, TOP + 5); until(lambda: view() == 'write', 4); time.sleep(.5); pin()
time.sleep(1); shot('拼音'); half = js('write.value'); key(49); time.sleep(.6); print('拼音：打着', half, '选了', js('write.value')); ok('拼音打得进', js('write.value') == '你好', [half, js('write.value')])
subprocess.run([ROOM + '/drag', '输入法', 'com.apple.keylayout.ABC'], capture_output=True); time.sleep(1); js("write.value='';grow(write)")
click(300, 300); ok('点别处收起', bool(until(lambda: view() == 'nub', 4)), view())

click(W0() + 320, TOP + 5); until(lambda: view() == 'write', 4); time.sleep(.3); say('整理这些资料'); time.sleep(.3); ok('打得进中文', js('write.value') == '整理这些资料', js('write.value')); key(36)
ok('发出去就缩成一条', bool(until(lambda: view() == 'work', 8)), view()); time.sleep(.8); shot('在做'); typed('发完接着写', '发出去以后焦点还给刚才的程序')
ok('要点头时出来问', bool(until(lambda: view() == 'permit', 40)), view()); time.sleep(.8); shot('问'); typed('问着也能写', '问的时候不抢打字')
click(*at('#l-permit .yes')); ok('点允许', bool(until(lambda: view() != 'permit', 8)), view()); typed('允许完接着写', '点完允许焦点还回去')
ok('做好了吐出一张纸', bool(until(lambda: view() == 'tuck' and js("paper.classList.contains('out')"), 30)), view()); time.sleep(1.8); shot('纸')
desk = os.path.expanduser('~/Desktop'); name = js('shown.run.files[0]'); print('文件', name)
app('com.apple.TextEdit')[0].hide(); time.sleep(1.5)
p = at('#paper'); size = Q.CGDisplayBounds(Q.CGMainDisplayID()).size
drag(p, (size.width / 2 - 260, size.height - 260), hold=lambda: shot('拖着'))
ok('拖到桌面就是文件', bool(until(lambda: os.path.exists(os.path.join(desk, name)), 8)), os.listdir(desk)); shot('拖完')
ok('拖走以后纸收回去', bool(until(lambda: not js("paper.classList.contains('out')"), 6)))

give = ROOM + '/账单.csv'; open(give, 'w').write('日期,金额\n')
src = subprocess.Popen([ROOM + '/drag', give, '100', '200']); time.sleep(1.5); shot('拖源')
js("window.__v=[];{const s=show;window.show=(v,b)=>{__v.push([v,Date.now()%100000]);s(v,b)}};{const o=yowo.over,u=yowo.out;yowo.over=()=>{__v.push(['over',has({dataTransfer:{types:['Files']}}),user,view]);o()};yowo.out=()=>{__v.push('out');u()}};0")
drag((145, size.height - 245), (W0() + 320, TOP + 6), hold=lambda: (time.sleep(1), ok('拖到上面会张开', view() == 'hover', view()), shot('拖进来'), move_held(400, 500), ok('没放手拖走，合上', bool(until(lambda: view() != 'hover', 3)), view()), move_held(W0() + 320, TOP + 6), time.sleep(.5)))
print('张开的经过', js('__v.slice(0,40)')); ok('拖进来拿得到原件在哪', bool(until(lambda: js('files.length') == 1, 5)) and js('files[0]').endswith('/账单.csv'), js('files'))
time.sleep(.6); shot('拖进来以后'); say('看看'); time.sleep(.4); ok('放下就能接着打字', js('write.value') == '看看', js('write.value')); js("write.value='';files.length=0;chips();grow(write)"); key(53); time.sleep(.6); src.kill(); time.sleep(.6)
src = subprocess.Popen([ROOM + '/drag', '答应', '100', '200']); time.sleep(1.5); drag((145, size.height - 245), (W0() + 320, TOP + 6))
ok('照片、附件这种也拖得进来', bool(until(lambda: js('files.length') == 1, 8)) and os.path.exists(js('files[0]')), js('files'))
say('现在几点'); time.sleep(.4); key(36); ok('带着附件发得出去', bool(until(lambda: view() in ('work', 'tell'), 8)), [view(), js("[$('#err').textContent,write.value,files,busy,user,document.hasFocus()]"), js('?窗口'), js('now.tasks.map(x=>[x.title,x.seen,x.run&&x.run.state])')])
ok('没有文件的，答案直接摆出来', bool(until(lambda: view() == 'tell', 20)), view()); time.sleep(.8); shot('答案')
click(*at('#l-tell .two button:nth-child(2)')); time.sleep(1.5); ok('点「接着做」打开，不又收起来', view() == 'talk', view()); say('再说说'); time.sleep(.4); ok('打开就能接着说', js('more.value') == '再说说', js('more.value')); shot('接着说'); js("more.value='';grow(more)"); key(53); time.sleep(.6); src.kill()

me2 = app('com.apple.TextEdit')[0]; me2.unhide(); me2.activateWithOptions_(3); time.sleep(1.5); key(3, CMD | Q.kCGEventFlagMaskControl); time.sleep(4); shot('别人全屏'); ok('别的程序全屏时不在', window() is None, window())
key(3, CMD | Q.kCGEventFlagMaskControl); time.sleep(4); ok('退出全屏又回来', bool(until(window, 5)))
host.terminate(); ok('后台停了岛也收', bool(until(lambda: isle.poll() is not None, 30)))

# 双击那个 App：把自己放好、在后台开起来、打开设置页；再双击一次不多开一份
app = os.path.join(HERE, 'app', 'Yowo Host.app')
if os.path.exists(app):
    up = lambda: urllib.request.urlopen('http://127.0.0.1:8787/hello', timeout=2).status == 200
    t0 = time.time(); subprocess.run(['open', app]); ok('双击开得起来', bool(until(up, 30))); print('用了', round(time.time() - t0, 1), '秒'); time.sleep(6); shot('双击以后')
    many = lambda: subprocess.run(['pgrep', '-fl', 'run -data'], capture_output=True, text=True).stdout.strip().splitlines()
    one = many(); subprocess.run(['open', app]); time.sleep(5); ok('再双击不多开', len(many()) == len(one) == 1, [one, many()])
    subprocess.run(['pkill', '-f', 'run -data'])
print('没过的', len(bad), bad)
