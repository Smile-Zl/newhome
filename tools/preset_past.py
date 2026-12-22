"""列出自带小应用（app/Presets）提交过的每一版的指纹，对一遍 Preset.swift 的 past 里有没有漏。
装着旧版、没改过的，靠这个认出来换成新版。改了 Presets 以后先提交，再跑：python tools/preset_past.py"""
import glob, hashlib, os, re, subprocess, sys
git = lambda *a: subprocess.run(['git', '-c', 'core.quotepath=off', *a], capture_output=True).stdout
code = open('app/Sources/Preset.swift', encoding='utf-8').read()
past = {n: set(re.findall(r'"([0-9a-f]{16})"', v)) for n, v in re.findall(r'^        "([^"]+)": \[(.*)\],$', code, re.M)}      # 每个应用各有一行
missing = 0
for p in sorted(glob.glob('app/Presets/*.html')):
    p = p.replace(os.sep, '/')
    now = hashlib.sha256(open(p, 'rb').read()).hexdigest()[:16]
    for c in git('log', '--format=%h', '--', p).decode().split():
        x = hashlib.sha256(git('show', f'{c}:{p}')).hexdigest()[:16]
        if x != now and x not in past.get(os.path.basename(p)[:-5], set()): missing += 1; print('漏了：', os.path.basename(p), c, x)
print('都在' if not missing else f'漏了 {missing} 个'); sys.exit(1 if missing else 0)
