#!/bin/bash
# 编电脑程序：tools/pc.sh        编一份，把岛整套走一遍（屏幕外面，不碰鼠标）
#            tools/pc.sh 换上   都过了，再换进给她用的那个文件夹（她正开着就不换）
# 图标、版本号在 host/winres：改了要在 host 里跑 go run github.com/tc-hib/go-winres@v0.3.3 make --in winres/winres.json --out rsrc --arch amd64,arm64
cd "$(dirname "$0")/../host" || exit 1
export PATH=/d/AITools/go/bin:$PATH
PY=/d/AITools/StabilityMatrix/Data/Packages/forge-neo/venv/Scripts/python.exe
go build -trimpath -ldflags "-s -w -H windowsgui" -o try/yowo.exe . || exit 1
timeout 110 $PY -X utf8 try/all.py || exit 1
[ "$1" = 换上 ] || exit 0
to="/d/AierBench/Yowo电脑版/Yowo 后台.exe"
if tasklist | grep -qiE "newhome-host|Yowo"; then echo "她正开着，没换"; exit 2; fi
cp try/yowo.exe "$to" && cmp try/yowo.exe "$to" && echo "换上了 $(date +%T)"
