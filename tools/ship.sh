#!/bin/bash
# 打一个包传 TestFlight：tools/ship.sh [提交]
# 不写提交就打本地 main 最新的；后面又接了没测完的，就写测过的那一个（要在 main 上）：推上去 → 往 ship 分支加一个提交（写着这次的编号和提交）→ 机器人发起打包
# 进度从 GitHub 公开的接口看，结果按编号存在 shipped 分支。成功才返回 0
# 苹果的机器排不到（15 分钟没人接，一步都没跑就被取消）会自动重排，最多六次；跑过哪怕一步就停，不重复传
# 每天能传的包有限，做完一大块再打
cd "$(dirname "$0")/.." || exit 1
export GIT_TERMINAL_PROMPT=0
PY=/d/AITools/StabilityMatrix/Data/Packages/forge-neo/venv/Scripts/python.exe
API=https://api.github.com/repos/Smile-Zl/newhome/actions
try() { for _ in 1 2 3 4 5 6; do "$@" 2>/dev/null && return 0; sleep 10; done; echo "失败了：$*"; return 1; }

[ "$(git rev-parse --abbrev-ref HEAD)" = main ] || { echo "不在 main 上"; exit 1; }
[ -z "$(git status --porcelain)" ] || { echo "还有没提交的改动，先提交"; exit 1; }
"$PY" -c 1 || { echo "本机的 python 用不了"; exit 1; }
want=$(git rev-parse --verify -q "${1:-HEAD}^{commit}") || { echo "没有这个提交：$1"; exit 1; }
git merge-base --is-ancestor "$want" HEAD || { echo "不是 main 上的提交"; exit 1; }
try git push -q origin main || exit 1

for turn in 1 2 3 4 5 6; do
req=$(date +%Y%m%d-%H%M%S)-$RANDOM; began=$SECONDS

ok=
for _ in 1 2 3 4 5; do
  try git fetch -q origin +ship:refs/remotes/origin/ship || exit 1
  c=$(git commit-tree "origin/ship^{tree}" -p origin/ship -m "打包 $req $want") || exit 1
  git push -q origin "$c:refs/heads/ship" 2>/dev/null && { ok=1; break; }
  sleep 5
done
[ -n "$ok" ] || { echo "ship 分支推不上去"; exit 1; }
echo "发起了 $req（${want:0:7}）$(date +%T)"

# 找这次的打包：标题是「打包 编号」
look() {
  curl -s --max-time 20 "$API/workflows/testflight.yml/runs?event=workflow_dispatch&per_page=20" |
    "$PY" -c "import json,sys
d=json.load(sys.stdin.buffer)
r=[x for x in d.get('workflow_runs',[]) if (x.get('display_title') or '').endswith(' $req')]
print(' '.join([r[0]['status'], r[0].get('conclusion') or '-', str(r[0]['id'])]) if len(r) == 1 else ('没有' if not r and 'workflow_runs' in d else '查不了'))"
}
state=没有; last=
until [[ "$state" == completed* ]]; do
  [ $((SECONDS - began)) -lt 3900 ] || { echo "等了一个多钟头还没打完"; exit 1; }
  sleep 60
  state=$(look)
  [ "$state" = "$last" ] || echo "$(date +%T) $state"; last=$state
  if [ "$state" = 没有 ] && [ $((SECONDS - began)) -gt 420 ]; then echo "机器人没发起这次打包"; exit 1; fi
done

id=${state##* }
# 一步都没跑、也没分到机器才算没排到；查不了就当跑过
idle() {
  curl -s --max-time 20 "$API/runs/$id/jobs" |
    "$PY" -c "import json,sys
j=json.load(sys.stdin.buffer)['jobs']
sys.exit(0 if j and not any(x['steps'] or x['runner_name'] for x in j) else 1)" 2>/dev/null
}
[[ "$state" == "completed success "* ]] || ! try idle > /dev/null || { echo "没排到机器，再排一次"; continue; }
break
done

for _ in 1 2 3 4 5 6; do
  git fetch -q origin +shipped:refs/remotes/origin/shipped 2>/dev/null && git cat-file -e "origin/shipped:$req.txt" 2>/dev/null && break
  sleep 15
done
git show "origin/shipped:$req.txt" 2>/dev/null || { echo "打完了，结果没写上，看不出传没传上（$state）"; exit 1; }
git show "origin/shipped:$req.txt" | grep -q "^运行: $id-" || { echo "结果对不上这次的运行（$state）"; exit 1; }
[[ "$state" == "completed success "* ]] && git show "origin/shipped:$req.txt" | grep -q '^结果: 成功$'
