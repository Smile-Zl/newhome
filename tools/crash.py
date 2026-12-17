# 测试时 App 闪退了：把系统留的报告里要紧的几行挑出来（为什么退、退的那条线停在哪）
import glob, json, os, sys
since = float(sys.argv[1]) if len(sys.argv) > 1 else 0
files = sorted((f for f in glob.glob(os.path.expanduser('~/Library/Logs/DiagnosticReports/**/Newhome*.ips'), recursive=True) if os.path.getmtime(f) > since), key=os.path.getmtime)
print('闪退报告 %d 份' % len(files))
for f in files[-3:]:
    try:
        head, body = open(f, encoding='utf8', errors='replace').read().split('\n', 1)
        d = json.loads(body)
    except Exception as e:
        print(f, '读不出来', e); continue
    print('==', os.path.basename(f), d.get('captureTime'))
    print('原因', json.dumps(d.get('exception'), ensure_ascii=False)[:400], json.dumps(d.get('termination'), ensure_ascii=False)[:300])
    for k, v in (d.get('asi') or {}).items(): print('说', k, ' '.join(map(str, v))[:700])
    images = d.get('usedImages', [])
    for t in d.get('threads', []):
        if not t.get('triggered'): continue
        fr = t.get('frames', [])
        print('停在（共 %d 层）' % len(fr))
        for x in fr[:60]:
            n = images[x['imageIndex']].get('name', '?') if x.get('imageIndex', -1) < len(images) else '?'
            print('  ', n, (x.get('symbol') or hex(x.get('imageOffset', 0)))[:170], (x.get('sourceFile') or '') + (':%s' % x['sourceLine'] if x.get('sourceLine') else ''))
