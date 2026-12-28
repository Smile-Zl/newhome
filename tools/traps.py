"""踩过的坑，别再写回来：python tools/traps.py（要「没有」）"""
import glob, re, sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
bad = []
for f in glob.glob(str(root / 'app/*/*.swift')):
    s = open(f, encoding='utf-8').read()
    def at(i): return f'{Path(f).name}:{s.count(chr(10), 0, i) + 1}'
    # 左滑里的按钮标了 role: .destructive，系统一点就先把那一行从列表上抹掉，不等确认框；数据还在，行数对不上，下一次就崩
    # （12-28 她删对话时碰到的：UICollectionView Invalid_Number_Of_Items_In_Section）。改用 .tint(.red)
    for m in re.finditer(r'\.swipeActions\b[^{\n]*\{', s):
        k, d = m.end(), 1
        while d: d += (s[k] == '{') - (s[k] == '}'); k += 1
        if '.destructive' in s[m.end():k]: bad.append(at(m.start()) + '  左滑的按钮不能写 role: .destructive')
    # 不写年份的日期用 .year(.omitted)，系统会把钟点也带上，写成「15:00 15:00」
    for m in re.finditer(r'(?m)^(?:(?!//).)*\.year\([^)\n]*\.omitted', s): bad.append(at(m.start()) + '  不写年份就不要写 .year')
print('\n'.join(bad) or '没有')
sys.exit(bool(bad))
