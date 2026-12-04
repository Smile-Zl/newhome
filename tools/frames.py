# 用真时间戳找画面大变的时刻，把每次前后拆成帧：frames.py 录像 从第几秒
import sys, cv2, numpy as np
cap = cv2.VideoCapture(sys.argv[1]); t0 = float(sys.argv[2]); T = []; G = []
while True:
    if not cap.grab(): break
    t = cap.get(cv2.CAP_PROP_POS_MSEC) / 1000
    if t < t0 or (T and t - T[-1] < .03): continue
    f = cap.retrieve()[1]; T.append(t); G.append(cv2.resize(f, (200, 435), interpolation=cv2.INTER_AREA))
g = np.array([cv2.resize(x, (20, 44)).astype(np.int16) for x in G])
d = np.abs(np.diff(g, axis=0)).mean((1, 2, 3)); T = np.array(T); ev = []
for i in np.where(d > 2)[0]:
    if not ev or T[i] - ev[-1] > 1.6: ev.append(T[i])
rows = []
for e in ev:
    row = [G[min(np.searchsorted(T, e - .15 + k * .085), len(G) - 1)] for k in range(15)]
    rows.append(np.hstack(row))
print([round(e, 1) for e in ev])
for k in range(0, len(rows), 5): cv2.imwrite(f'ev{k // 5}.png', np.vstack(rows[k:k + 5]))
