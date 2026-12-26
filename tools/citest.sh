#!/bin/bash
# 编译、测试、截图（从 .github/workflows/check.yml 那一步原样搬来，给备用的测试线 Codemagic 用）。
# 在仓库根目录跑；结果都放进 out/，out/code.txt 是退出码。两边的步骤要改就一起改
set +e
FILM=$(git log -1 --format=%s | sed 's/：.*//' | grep -c 录像)      # 说明里写了录像才录，录一次七十兆
QUICK=$(git log -1 --format=%s | sed 's/：.*//' | grep -c 快测)      # 说明里写了快测：只编译、跑单元测试，不走那三段模拟点屏幕的（中间几轮用，打包前跑全套）
SKIP=""; [ "$QUICK" = 1 ] && SKIP="-skip-testing:NewhomeUITests"
LOOK=$(git log -1 --format=%s | sed 's/：.*//' | grep -c 看外观)      # 说明里写了看外观：只跑外观那一段模拟点屏幕的，几分钟出截图
[ "$LOOK" = 1 ] && { SKIP="-only-testing:NewhomeUITests/WalkTests/testZLook"; QUICK=1; }
PIN=$(git log -1 --format=%s | sed 's/：.*//' | grep -c 看滚动)      # 说明里写了看滚动：只跑发两句话看滚动那一段
DESK=$(git log -1 --format=%s | sed 's/：.*//' | grep -c 看首页)      # 说明里写了看首页：只跑首页那一段模拟点屏幕的，加上单元测试
ONLY=""; [ "$LOOK" = 1 ] && ONLY="$ONLY -only-testing:NewhomeUITests/WalkTests/testZLook"
[ "$PIN" = 1 ] && ONLY="$ONLY -only-testing:NewhomeUITests/WalkTests/testZPin -only-testing:NewhomeUITests/WalkTests/testZLong -only-testing:NewhomeTests"
[ "$DESK" = 1 ] && ONLY="$ONLY -only-testing:NewhomeUITests/WalkTests/testDesk -only-testing:NewhomeUITests/WalkTests/testTabs -only-testing:NewhomeTests"
git log -1 --format=%s | sed 's/：.*//' | grep -q 看重复 && ONLY="$ONLY -only-testing:NewhomeUITests/WalkTests/testZRoutine -only-testing:NewhomeTests"      # 说明里写了看重复：只跑重复提醒那一段
git log -1 --format=%s | sed 's/：.*//' | grep -q 看贴 && ONLY="$ONLY -only-testing:NewhomeUITests/WalkTests/testZFace -only-testing:NewhomeTests"      # 说明里写了看贴：只跑表情回应那一段
git log -1 --format=%s | sed 's/：.*//' | grep -q 看跑腿 && ONLY="$ONLY -only-testing:NewhomeUITests/WalkTests/testZErrand -only-testing:NewhomeTests"      # 说明里写了看跑腿：只跑闹钟、记账、相册、通讯录那一段
git log -1 --format=%s | sed 's/：.*//' | grep -q 看画 && ONLY="$ONLY -only-testing:NewhomeUITests/WalkTests/testZDraw -only-testing:NewhomeTests"      # 说明里写了看画：只跑画图那一段
git log -1 --format=%s | sed 's/：.*//' | grep -q 看分享 && ONLY="$ONLY -only-testing:NewhomeUITests/WalkTests/testZShare -only-testing:NewhomeTests"      # 说明里写了看分享：只跑从浏览器分享进来那一段
git log -1 --format=%s | sed 's/：.*//' | grep -q 看回来 && ONLY="$ONLY -only-testing:NewhomeUITests/WalkTests/testZBack"      # 说明里写了看回来：只跑关掉再打开那一段
git log -1 --format=%s | sed 's/：.*//' | grep -q 看网页 && ONLY="$ONLY -only-testing:NewhomeUITests/WalkTests/testZWeb -only-testing:NewhomeTests"      # 说明里写了看网页：只跑内置浏览器那一段
git log -1 --format=%s | sed 's/：.*//' | grep -q 看英文 && ONLY="$ONLY -only-testing:NewhomeUITests/WalkTests/testZEnglish -only-testing:NewhomeTests"      # 说明里写了看英文：只跑英文界面、手机是别的语言那一段
git log -1 --format=%s | sed 's/：.*//' | grep -q 看大段 && ONLY="$ONLY -only-testing:NewhomeUITests/WalkTests/testZBig -only-testing:NewhomeTests"      # 说明里写了看大段：只跑几万字那一段
[ -n "$ONLY" ] && { SKIP="$ONLY"; QUICK=1; }      # 写了几样就跑几段
mkdir -p out
{ sw_vers; xcodebuild -version; xcrun simctl list devices available | grep iPhone; } > out/mac.txt 2>&1
git log -1 --format=%s | sed 's/：.*//' | grep -q 看意思 && { swift tools/sense.swift app/Tests/MemoryEval.swift app/Tests/SaidTests.swift > out/sense.txt 2>&1; tail -20 out/sense.txt; }      # 说明里写了看意思：量一下系统自带的中文模型按意思找准不准
command -v xcodegen || brew install xcodegen
cd app && xcodegen generate || exit 1
git log -1 --format=%s | sed 's/：.*//' | grep -q 导出文字 && { xcodebuild -exportLocalizations -project Newhome.xcodeproj -localizationPath ../out/loc -exportLanguage en > ../out/loc.log 2>&1; echo "导出文字：$?" >> ../out/loc.log; tail -30 ../out/loc.log; }      # 说明里写了导出文字：把界面上要翻译的字连同格式一起导出来（做英文版用）
python3 -u fake.py > ../out/fake.txt 2>&1 &
for i in $(seq 30); do curl -s -o /dev/null -H "Authorization: Bearer good" http://127.0.0.1:8099/v1/models && break; sleep 1; done
echo "假 AI 起来了没：$(curl -s -o /dev/null -w '%{http_code}' -H 'Authorization: Bearer good' http://127.0.0.1:8099/v1/models)" >> ../out/fake.txt
UDID=$(xcrun simctl list devices available | grep -E 'iPhone [0-9]+ Pro \(' | tail -1 | grep -oE '[0-9A-F-]{36}')
xcrun simctl boot "$UDID"; xcrun simctl bootstatus "$UDID" -b
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false
if [ "$FILM" = 1 ]; then xcrun simctl io "$UDID" recordVideo --codec h264 --force out.mov > /dev/null 2>&1 & film=$!; fi
xcodebuild test -project Newhome.xcodeproj -scheme Newhome -destination "id=$UDID" -derivedDataPath build $SKIP -test-timeouts-enabled YES -default-test-execution-time-allowance 1200 -maximum-test-execution-time-allowance 1500 -resultBundlePath r.xcresult > ../out/full.log 2>&1
code=$?
echo "测完假 AI 还在不在：$(curl -s -o /dev/null -w '%{http_code}' -H 'Authorization: Bearer good' http://127.0.0.1:8099/v1/models)" >> ../out/fake.txt
[ "$QUICK" = 1 ] || python3 ../tools/asked_check.py ../out/asked.jsonl > ../out/asked.txt 2>&1 || { [ "$code" = 0 ] && code=1; }      # 快测没走模拟对话，不查请求
[ -n "$film" ] && kill -INT $film && for i in $(seq 20); do kill -0 $film 2>/dev/null || break; sleep 1; done; avconvert -s out.mov -p Preset960x540 -o ../out/walk.mov > /dev/null 2>&1
xcrun xcresulttool export attachments --path r.xcresult --output-path ../out/shots
xcrun simctl ui "$UDID" appearance dark
xcrun simctl launch "$UDID" app.newhome -AppleLanguages "(zh-Hans)"; sleep 6
xcrun simctl io "$UDID" screenshot "$PWD/../out/dark.png"
git log -1 --format=%s | sed 's/：.*//' | grep -q 看英文 && for v in desk chatFirst tabs; do xcrun simctl terminate "$UDID" app.newhome; xcrun simctl ui "$UDID" appearance light; xcrun simctl launch "$UDID" app.newhome -AppleLanguages "(en)" -AppleLocale en_US -$v; sleep 8; xcrun simctl io "$UDID" screenshot "$PWD/../out/en-$v.png"; done      # 说明里写了看英文：用英文开三种首页各截一张
cd ..
export LC_ALL=C      # 日志里有截断的汉字，按 UTF-8 认的话那几行 grep 会整行跳过，偏偏就是没过的原因
# 编译错误先放（编译命令那几行很长、很多，不要；不然错误会被挤出前 150 行）
grep -E "error:" out/full.log | grep -v "builtin-" | sort -u | head -60 > out/log.txt
grep -A 8 "recorded an issue" out/full.log | head -80 >> out/log.txt      # 没过的测试后面那几行是原因，一起留着
grep -E "warning: .*Sources|长文点开|✘|✔|Test Case|TEST|BUILD|Testing failed|recorded an issue" out/full.log | grep -v "builtin-" | sort -u | head -150 >> out/log.txt
grep -E "warning: .*Watch/" out/full.log | sort -u | head -30 >> out/log.txt
echo "手表 App：编译记录 $(grep -c "in target 'NewhomeWatch'" out/full.log) 行，成品提到 $(grep -c "NewhomeWatch.app" out/full.log) 处" >> out/log.txt      # 是 0 就是根本没编它
tail -40 out/full.log >> out/log.txt
cat out/asked.txt >> out/log.txt 2>/dev/null
tail -20 out/fake.txt >> out/log.txt 2>/dev/null
sleep 5; python3 tools/crash.py > out/crash.txt 2>&1; cat out/crash.txt >> out/log.txt      # App 闪退过的话：为什么、停在哪
rm out/full.log
echo "$code" > out/code.txt
exit $code
