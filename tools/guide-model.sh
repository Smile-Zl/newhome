#!/bin/bash
# 把压好的小千问放到 guide-model 分支，打包时取来放进 app：tools/guide-model.sh 压好的目录
# GitHub 单个文件不能过 100MB，所以模型切成 90MB 一块；分支每次整个换掉，不留旧的
set -e
src="$1"
[ -f "$src/model.safetensors" ] && [ -f "$src/config.json" ] && [ -f "$src/guide.json" ] || { echo "目录里缺东西：要有 model.safetensors、config.json、guide.json"; exit 1; }
cd "$(dirname "$0")/.."
url=$(git remote get-url origin)
tmp=$(mktemp -d)
cp "$src"/*.json "$tmp"/
[ -f "$src/merges.txt" ] && cp "$src/merges.txt" "$tmp"/
[ -f "$src/LICENSE" ] && cp "$src/LICENSE" "$tmp"/
split -b 90m -d -a 2 "$src/model.safetensors" "$tmp/part-"
( cd "$tmp" && sha256sum "$src/model.safetensors" | cut -d' ' -f1 > model.sha256 \
  && git init -q -b guide-model && git add -A \
  && git -c user.name=newhome -c user.email=newhome@users.noreply.github.com commit -qm "小千问 $(date +%F)" \
  && git push -qf "$url" guide-model )
rm -rf "$tmp"
echo "放好了"
