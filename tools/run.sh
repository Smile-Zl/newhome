#!/bin/bash
# 提交、推上去，等苹果那边编译测试截图：tools/run.sh 说明 图放哪
# 说明里带「录像」会录全程；tools/frames.py 能把录像里每次画面大变拆成一帧帧
# 测试由 ping 分支的机器人发起（失败不给人发邮件），苹果机器排不到会自动重排
cd "$(dirname "$0")/.." || exit 1
export GIT_TERMINAL_PROMPT=0      # 取网的都限了时：12-24 卡在一条 git 上，结果早出来了还在干等
if [ -n "$(git status --porcelain)" ]; then git add -A && git commit -qm "$1

Co-Authored-By: Claude Opus 5.6 <noreply@anthropic.com>"; fi
until timeout 120 git push -q 2>/dev/null; do sleep 8; done
want=$(git rev-parse HEAD); next=0; seen=$(git rev-parse origin/ci)
echo "推上了 ${want:0:7} $(date +%T)"
while [ "$(git log -1 --format=%s origin/ci)" != "$want" ]; do
  new=$(timeout 60 git ls-remote origin refs/heads/ci 2>/dev/null | cut -f1)
  if [ -n "$new" ] && [ "$new" != "$seen" ]; then timeout 300 git fetch -q origin +ci:refs/remotes/origin/ci 2>/dev/null && seen=$new; continue; fi
  if [ $SECONDS -ge $next ]; then
    timeout 60 git fetch -q origin +ping:refs/remotes/origin/ping 2>/dev/null
    timeout 60 git push -qf origin "$(git commit-tree "origin/ping^{tree}" -p origin/ping -m 看看):refs/heads/ping" 2>/dev/null
    sleep 40; timeout 60 git fetch -q origin +pong:refs/remotes/origin/pong 2>/dev/null
    now=$(git show origin/pong:now.txt 2>/dev/null)
    echo "$(date +%T) $(echo "$now" | head -3 | cut -c1-70 | tr '\n' ' ')"
    # 跑完了结果却没来、机器人也不再重发：别一直空等（12-22 机器断线后这里干等了八个钟头）
    case "$now" in *"$want completed"*发起了*) dead=0 ;; *"$want completed"*) dead=$((dead + 1)) ;; *) dead=0 ;; esac
    if [ "${dead:-0}" -ge 3 ]; then echo "测试机器断了几回，结果一直没来：去 GitHub 的 Actions 看看 $(date +%T)"; exit 1; fi
    next=$((SECONDS + 300))
  fi
  sleep 15
done
echo "结果 $(git show origin/ci:code.txt) $(date +%T)"
# 没过的先列出来：单元测试（✘）和模拟点屏幕的（Test Case … failed）都在这儿。系统自己吵的那几种不算（12-18 它们把没过的单元测试挤出了前 50 行，漏看过一回）
noise='copyPlist|naturallang|ProcessSuspension|ResourceLoadStatistics|DownloadFailed'
echo "没过的："; git show origin/ci:log.txt | grep -aE "✘ Test .* failed after|Test Case.*failed|error: -\[" | grep -avE "$noise" | sort -u | cut -c1-300
echo "——"
git show origin/ci:log.txt | grep -avE "$noise" | grep -aE "error:|warning: .*Sources|✘|recorded an issue|Test Case.*(failed|passed)|TEST" | sort -u | head -50
/d/AITools/StabilityMatrix/Data/Packages/forge-neo/venv/Scripts/python.exe -X utf8 tools/shots.py "$2"
