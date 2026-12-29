# 岛整套走一遍：不弹窗口、不碰鼠标（「真窗口」那项摆在屏幕外面）。先在 host 里编一份：go build -o try/yowo.exe .
# 「真Codex」要用这台电脑登录好的 Codex，花额度，单独跑
import os, subprocess, sys
here = os.path.dirname(os.path.abspath(__file__)); names = ['走一遍', '问和错', '停和放着', '没设AI', '真窗口', '几件一起', '两件', '拖和停', '接着聊']
runs = [(n, subprocess.Popen([sys.executable, '-X', 'utf8', n + '.py'], cwd=here, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, encoding='utf-8')) for n in names]
bad = 0
for n, p in runs:
    out = p.communicate(timeout=100)[0]; ok = '没过的 0' in out and '出事' not in out and '没过 ' not in out; bad += not ok
    print(('过   ' if ok else '没过 ') + n + ('' if ok else '\n' + out[-900:]))
sys.exit(bad)
