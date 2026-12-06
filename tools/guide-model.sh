#!/bin/bash
# 把压好的小千问放到 guide-model 分支，打包时取来放进 app：tools/guide-model.sh 压好的目录
# GitHub 单个文件不能过 100MB，所以模型切成 90MB 一块；分支每次整个换掉，不留旧的
# files.sha256 记着拼好后每个文件的校验和，打包时逐个核对
set -eo pipefail
src="$(cd "$1" && pwd)"
for f in model.safetensors config.json guide.json tokenizer.json tokenizer_config.json LICENSE; do
  [ -f "$src/$f" ] || { echo "目录里缺 $f（LICENSE 从 qwen3-0.6b 那里抄过来）"; exit 1; }
done
python -c "import json,sys; g=json.load(open(sys.argv[1],encoding='utf-8')); assert g['system'] and g['tools']" "$src/guide.json" || { echo "guide.json 读不懂"; exit 1; }
cd "$(dirname "$0")/.."
url=$(git remote get-url origin)
tmp=$(mktemp -d)
cp "$src"/*.json "$src/LICENSE" "$tmp"/
[ -f "$src/merges.txt" ] && cp "$src/merges.txt" "$tmp"/
rm -f "$tmp"/hold*.json*
( cd "$src" && sha256sum model.safetensors ) > "$tmp/files.sha256"
( cd "$tmp" && sha256sum $(ls | grep -v '^files.sha256$') ) >> "$tmp/files.sha256"
grep -Eq '^[0-9a-f]{64}  model.safetensors$' "$tmp/files.sha256" || { echo "校验和没算出来"; exit 1; }
split -b 90m -d -a 2 "$src/model.safetensors" "$tmp/part-"
( cd "$tmp" && git init -q -b guide-model && git add -A \
  && git -c user.name=newhome -c user.email=newhome@users.noreply.github.com commit -qm "小千问 $(date +%F)" \
  && git push -qf "$url" guide-model )
rm -rf "$tmp"
echo "放好了"
