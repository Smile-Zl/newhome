# 只拍自己那个窗口、从里面发点击和拖放，不碰真的鼠标
import ctypes, ctypes.wintypes as w, json, sys, time, urllib.request
from PIL import Image
u, g, k = ctypes.windll.user32, ctypes.windll.gdi32, ctypes.windll.kernel32
u.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))
for f in ('FindWindowW', 'GetDC', 'GetWindowDC'): getattr(u, f).restype = ctypes.c_void_p
g.CreateCompatibleDC.restype = g.CreateCompatibleBitmap.restype = g.SelectObject.restype = ctypes.c_void_p
def idle():
    class L(ctypes.Structure): _fields_ = [('s', w.UINT), ('t', w.DWORD)]
    l = L(8, 0); u.GetLastInputInfo(ctypes.byref(l)); return ((k.GetTickCount() - l.t) & 0xffffffff) / 1000
def win(cls='YowoIsle'): return u.FindWindowW(cls, None)
def grab(out, cls='YowoIsle'):
    h = ctypes.c_void_p(win(cls)); r = w.RECT(); u.GetWindowRect(h, ctypes.byref(r)); W, H = r.right - r.left, r.bottom - r.top
    dc = ctypes.c_void_p(u.GetDC(None)); m = ctypes.c_void_p(g.CreateCompatibleDC(dc)); b = ctypes.c_void_p(g.CreateCompatibleBitmap(dc, W, H)); g.SelectObject(m, b)
    ok = u.PrintWindow(h, m, 2)
    class B(ctypes.Structure): _fields_ = [('a', w.DWORD), ('w', w.LONG), ('h', w.LONG), ('p', w.WORD), ('c', w.WORD), ('z', w.DWORD * 6)]
    i = B(40, W, -H, 1, 32); buf = ctypes.create_string_buffer(W * H * 4); g.GetDIBits(m, b, 0, H, buf, ctypes.byref(i), 0)
    im = Image.frombuffer('RGBA', (W, H), buf, 'raw', 'BGRA', 0, 1); bg = Image.new('RGBA', (W, H), (150, 175, 165, 255))
    a = im.split()[3].getextrema(); im.save(out + '.raw.png'); bg.alpha_composite(im); bg.convert('RGB').save(out); print('拍了', ok, (W, H), (r.left, r.top), '透明度', a)
class WS:      # 够用的一点点：只跟本机的调试口说话
    def __init__(s, url):
        import socket, os, base64
        host, path = url[5:].split('/', 1); a, p = host.split(':')
        s.c = socket.create_connection((a, int(p)), 15); s.c.sendall(f'GET /{path} HTTP/1.1\r\nHost: {host}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: {base64.b64encode(os.urandom(16)).decode()}\r\nSec-WebSocket-Version: 13\r\n\r\n'.encode())
        s.f = s.c.makefile('rb')
        while s.f.readline().strip(): pass
    def send(s, t):
        import struct
        b = t.encode(); n = len(b); h = b'\x81' + (bytes([128 | n]) if n < 126 else b'\xfe' + struct.pack('>H', n) if n < 65536 else b'\xff' + struct.pack('>Q', n))
        s.c.sendall(h + bytes(4) + b)
    def recv(s):
        import struct
        out = b''
        while True:
            a, n = s.f.read(2); n &= 127
            if n == 126: n = struct.unpack('>H', s.f.read(2))[0]
            elif n == 127: n = struct.unpack('>Q', s.f.read(8))[0]
            d = s.f.read(n)
            if a & 15 in (0, 1): out += d
            if a & 128 and a & 15 in (0, 1): return out.decode()
class Page:
    def __init__(s, port=9333):
        t = [x for x in json.load(urllib.request.urlopen(f'http://127.0.0.1:{port}/json')) if x['type'] == 'page'][0]
        s.ws = WS(t['webSocketDebuggerUrl']); s.n = 0
    def do(s, m, **p):
        s.n += 1; s.ws.send(json.dumps({'id': s.n, 'method': m, 'params': p}))
        while True:
            r = json.loads(s.ws.recv())
            if r.get('id') == s.n:
                if 'error' in r: raise Exception(r['error'])
                return r['result']
    def js(s, e): 
        r = s.do('Runtime.evaluate', expression=e, returnByValue=True, awaitPromise=True)
        if 'exceptionDetails' in r: raise Exception(json.dumps(r['exceptionDetails'], ensure_ascii=False)[:600])
        return r['result'].get('value')
    def click(s, x, y):
        for t in ('mousePressed', 'mouseReleased'): s.do('Input.dispatchMouseEvent', type=t, x=x, y=y, button='left', clickCount=1)
    def drop(s, x, y, files, end='drop'):
        d = {'items': [], 'files': files, 'dragOperationsMask': 1}
        for t in ('dragEnter', 'dragOver', end): s.do('Input.dispatchDragEvent', type=t, x=x, y=y, data=d); time.sleep(.15)
    def type(s, t): s.do('Input.insertText', text=t)
    def key(s, k, c): 
        for t in ('keyDown', 'keyUp'): s.do('Input.dispatchKeyEvent', type=t, key=k, code=k, windowsVirtualKeyCode=c, text='\r' if k == 'Enter' and t == 'keyDown' else '')
def screen(out, x, y, W, H):      # 屏幕上只取岛自己占的那一小块
    dc = ctypes.c_void_p(u.GetDC(None)); m = ctypes.c_void_p(g.CreateCompatibleDC(dc)); b = ctypes.c_void_p(g.CreateCompatibleBitmap(dc, W, H)); g.SelectObject(m, b); g.BitBlt(m, 0, 0, W, H, dc, x, y, 0x40CC0020)
    class B(ctypes.Structure): _fields_ = [('a', w.DWORD), ('w', w.LONG), ('h', w.LONG), ('p', w.WORD), ('c', w.WORD), ('z', w.DWORD * 6)]
    i = B(40, W, -H, 1, 32); buf = ctypes.create_string_buffer(W * H * 4); g.GetDIBits(m, b, 0, H, buf, ctypes.byref(i), 0)
    Image.frombuffer('RGB', (W, H), buf, 'raw', 'BGRX', 0, 1).save(out)
