#!/bin/bash
# 打一个包传 TestFlight：tools/ship.sh
# 拿 main 上最新的。先推上去，再推一下 ship 分支让机器人发起（失败不给人发邮件），等 shipped 分支出结果
# 每天能传的包有限，做完一大块再打
cd "$(dirname "$0")/.." || exit 1
export GIT_TERMINAL_PROMPT=0
[ -z "$(git status --porcelain)" ] || { echo "还有没提交的改动，先提交"; exit 1; }
until git push -q origin main 2>/dev/null; do sleep 8; done
want=$(git rev-parse main)
git fetch -q origin +ship:refs/remotes/origin/ship 2>/dev/null
until git push -qf origin "$(git commit-tree "origin/ship^{tree}" -p origin/ship -m 打包):refs/heads/ship" 2>/dev/null; do sleep 8; done
echo "发起了 ${want:0:7} $(date +%T)"
until [ "$(git log -1 --format=%s origin/shipped 2>/dev/null)" = "$want" ]; do
  [ $SECONDS -lt 3600 ] || { echo "等了一个钟头还没结果"; exit 1; }
  sleep 30
  git fetch -q origin +shipped:refs/remotes/origin/shipped 2>/dev/null
done
echo "结果 $(git show origin/shipped:code.txt) $(date +%T)"
git show origin/shipped:log.txt | head -80
