import sys, os, time, base64, json, random, shutil, subprocess, threading; sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from h import *
HERE = os.path.dirname(os.path.abspath(__file__)); EXE = HERE + r'\yowo.exe'
class Kit:
    def __init__(s, name, provider=True, env={}, real=False, before=None, hands=False):      # hands：跟平常一样摆在屏幕上（只在借来的电脑上用）
        n = random.randint(20000, 39000) + os.getpid() % 7 * 3; s.host, s.ai, s.dbg = n, n + 1, n + 2; s.name = name
        s.room = os.path.join(HERE, 'room', f'{name}-{n}'); s.data = s.room + r'\data'; s.box = s.room + r'\box'; os.makedirs(s.data); os.makedirs(s.box + r'\旧资料')
        for i in (1, 2, 3): open(s.box + rf'\旧资料\{i}.txt', 'w', encoding='utf-8').write('旧的')
        open(s.box + r'\访谈记录.txt', 'w', encoding='utf-8').write('第一位：找不到入口\n'); open(s.box + r'\价格.csv', 'w', encoding='utf-8').write('产品,价格\n甲,18\n')
        e = dict(os.environ, NEWHOME_KEY='x', YOWO_PLAIN='1', YOWO_ISLE_TEST=f'--remote-debugging-port={s.dbg} --disable-features=CalculateNativeWinOcclusion --disable-backgrounding-occluded-windows'); e.update(env); s.env = e
        if hands: e.update(YOWO_ISLE_SHOW='1', YOWO_ISLE_TEST=f'--remote-debugging-port={s.dbg}'); del e['YOWO_PLAIN']
        s.kids = [subprocess.Popen([sys.executable, '-X', 'utf8', HERE + r'\fake.py', s.box + r'\旧资料', str(s.ai), s.room + r'\ai.log'], creationflags=0x08000000)]
        import socket
        for _ in range(50):
            try: socket.create_connection(('127.0.0.1', s.ai), 1).close(); break
            except OSError: time.sleep(.1)
        else: raise Exception('假 AI 没开起来')
        if provider: s.cli('provider', '-style', 'openai', '-base', f'http://127.0.0.1:{s.ai}/v1', '-model', '假的', '-name', 'DeepSeek')
        if not real: json.dump(dict(json.load(open(s.data + r'\state.json', encoding='utf-8')), isle_off=True), open(s.data + r'\state.json', 'w', encoding='utf-8')) if provider else s.off()
        if before: before(s)
        s.log = open(s.room + r'\host.log', 'w', encoding='utf-8'); s.kids.append(subprocess.Popen([EXE, 'run', '-data', s.data, '-port', str(s.host), '-listen', f'127.0.0.1:{s.host}'], env=e, stdout=s.log, stderr=s.log, creationflags=0x08000000))
        if not real:
            for _ in range(40):
                try: code = s.api('ticket'); break
                except Exception: time.sleep(.2)
            s.kids.append(subprocess.Popen([r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe', '--headless=new', '--disable-gpu', '--hide-scrollbars', '--lang=' + env.get('LANG_', 'zh-CN'), f'--remote-debugging-port={s.dbg}', '--user-data-dir=' + s.room + r'\edge', '--window-size=640,700', '--force-device-scale-factor=1.5', f'http://127.0.0.1:{s.host}/isle#{code}'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, creationflags=0x08000000))
        for _ in range(60):
            try: s.p = Page(s.dbg); s.p.js('yowo') ; break
            except Exception: time.sleep(.25)
        else: raise Exception('岛没开起来：' + s.tail())
        s.wait(lambda: s.p.js('key.length>0'), 5)
    def off(s): s.cli('isle_nope'); d = {}; open(s.data + r'\state.json', 'w').write('{"isle_off":true}')
    def api(s, op, **b):
        r = urllib.request.Request(f'http://127.0.0.1:{s.host}/admin/{op}', json.dumps(b).encode(), {'X-Admin': json.load(open(s.data + r'\state.json', encoding='utf-8'))['admin']}); return urllib.request.urlopen(r, timeout=20).read().decode()
    def give(s, *f): s.p.js('yowo.given(' + json.dumps([s.box + chr(92) + x for x in f]) + ')')
    def cli(s, cmd, *a): return subprocess.run([EXE, cmd, '-data', s.data, '-port', str(s.host), *a], env=s.env, capture_output=True, text=True, encoding='utf-8', creationflags=0x08000000).stdout.strip()
    def tail(s): s.log.flush(); return open(s.room + r'\host.log', encoding='utf-8', errors='replace').read()[-600:]
    def st(s): return json.loads(s.p.js("JSON.stringify({view,user,region:JSON.parse(size.was||'[]'),files:files.length,work:document.querySelector('#l-work b').textContent,paper:paper.className,err:document.querySelector('#err').textContent})"))
    def wait(s, f, sec=10, what=''):
        end = time.time() + sec
        while time.time() < end:
            if f(): return True
            time.sleep(.15)
        raise Exception('没等到 ' + what + ' ' + json.dumps(s.st(), ensure_ascii=False))
    def see(s, v, sec=12): s.wait(lambda: s.st()['view'] == v, sec, v)
    def snap(s, n):
        time.sleep(.65); s.p.do('Emulation.setDefaultBackgroundColorOverride', color={'r': 150, 'g': 175, 'b': 165, 'a': 1}); d = s.p.do('Page.captureScreenshot', format='png'); s.p.do('Emulation.setDefaultBackgroundColorOverride')
        f = HERE + rf'\{n}.png'; open(f, 'wb').write(base64.b64decode(d['data'])); im = Image.open(f).convert('RGB'); r = s.st()['region']; z = im.width / s.p.js('innerWidth'); im.crop((0, 0, im.width, min(im.height, int((max([q[1] + q[3] for q in r] or [40]) + 30) * z)))).save(f)
    def rect(s, q): return json.loads(s.p.js(f"(()=>{{const r=document.querySelector({json.dumps(q)}).getBoundingClientRect();return JSON.stringify([r.x+r.width/2,r.y+r.height/2])}})()"))
    def tap(s, q): time.sleep(.7); s.p.click(*s.rect(q))
    def ok(s, c, w): print(('过 ' if c else '没过 ') + w); s.bad = getattr(s, 'bad', 0) + (not c)
    def __enter__(s): return s
    def __exit__(s, *e):
        if e[1]: print('出事：', e[1]); print(s.tail())
        for k in reversed(s.kids): subprocess.run(['taskkill', '/T', '/F', '/PID', str(k.pid)], capture_output=True, creationflags=0x08000000)
        s.log.close(); print('没过的', getattr(s, 'bad', 0)); return True
def sheet(out, names):
    ims = [Image.open(HERE + rf'\{n}.png') for n in names]; W = sum(i.width + 10 for i in ims); m = Image.new('RGB', (W, max(i.height for i in ims)), (255, 255, 255)); x = 0
    for i in ims: m.paste(i, (x, 0)); x += i.width + 10
    m.save(HERE + rf'\{out}.png')
