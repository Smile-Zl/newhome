from kit import *
with Kit('真窗口', real=True) as k:
    p = k.p; p.drop(320, 4, [k.box + r'\访谈记录.txt', k.box + r'\旧资料']); at = time.time(); k.wait(lambda: k.st()['files'] == 2, 8, '路径'); k.ok(True, f'真窗口：文件和文件夹都拿到路径（{time.time() - at:.1f} 秒）')
    print(p.js('files.join(" | ")')); h = win(); g.CreateRectRgn.restype = ctypes.c_void_p; r = ctypes.c_void_p(g.CreateRectRgn(0, 0, 1, 1)); u.GetWindowRgn(ctypes.c_void_p(h), r); b = w.RECT(); g.GetRgnBox(r, ctypes.byref(b)); wr = w.RECT(); u.GetWindowRect(ctypes.c_void_p(h), ctypes.byref(wr)); print('占的块', (b.left, b.top, b.right, b.bottom), '窗口', (wr.left, wr.top, wr.right, wr.bottom), k.st()['region'])
    d = u.GetDpiForWindow(ctypes.c_void_p(h)) / 96; k.ok(abs(p.js('devicePixelRatio') - d) < .01 and abs(p.js('innerWidth') - 640) < 2, f'字和窗口按同一个缩放（{d}）')
    ex = u.GetWindowLongW(ctypes.c_void_p(h), -20); k.ok(ex & 8 and ex & 0x80, '置顶、不进任务栏'); k.ok('后台没开' not in k.tail(), '开得不比后台早')
    k.api('isle_on', on='off'); time.sleep(1.5); k.ok(not win(), '开关关掉，窗口就没了'); k.api('isle_on', on='on'); time.sleep(3); k.ok(bool(win()), '再打开又有了')
    k.api('quit'); time.sleep(2.5); k.ok(not win(), '后台退出，岛也走')
