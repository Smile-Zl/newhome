#!/bin/bash
# 编 Mac 上的电脑程序（只能在 Mac 上跑）：tools/mac.sh 放哪  出「Yowo Host.app」和它的压缩包，两种芯片都能用
# 没签名：自己试可以，给别人用之前要用开发者账号签名、公证，不然系统不让打开
set -e
cd "$(dirname "$0")/../host"
to="$1"; app="$to/Yowo Host.app"; tmp=$(mktemp -d)
rm -rf "$app"; mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/zh-Hans.lproj" "$app/Contents/Resources/en.lproj" "$tmp/i.iconset"
for a in arm64 amd64; do CGO_ENABLED=1 GOARCH=$a go build -trimpath -ldflags "-s -w" -o "$tmp/$a" .; done
lipo -create -output "$app/Contents/MacOS/yowo" "$tmp/arm64" "$tmp/amd64"
for s in 16 32 128 256 512; do
  sips -z $s $s ../design/icon/yowo-dark.png --out "$tmp/i.iconset/icon_${s}x$s.png" > /dev/null
  sips -z $((s * 2)) $((s * 2)) ../design/icon/yowo-dark.png --out "$tmp/i.iconset/icon_${s}x$s@2x.png" > /dev/null
done
iconutil -c icns "$tmp/i.iconset" -o "$app/Contents/Resources/yowo.icns"
v=$(sed -n 's/^const version = "\(.*\)"/\1/p' main.go)
cat > "$app/Contents/Info.plist" <<X
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>app.newhome.host</string>
<key>CFBundleName</key><string>Yowo Host</string>
<key>CFBundleDisplayName</key><string>Yowo Host</string>
<key>CFBundleExecutable</key><string>yowo</string>
<key>CFBundleIconFile</key><string>yowo</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$v</string>
<key>CFBundleVersion</key><string>$v</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>LSHasLocalizedDisplayName</key><true/>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
X
printf '"CFBundleDisplayName" = "Yowo 后台";\n"CFBundleName" = "Yowo 后台";\n' > "$app/Contents/Resources/zh-Hans.lproj/InfoPlist.strings"
printf '"CFBundleDisplayName" = "Yowo Host";\n"CFBundleName" = "Yowo Host";\n' > "$app/Contents/Resources/en.lproj/InfoPlist.strings"
codesign --force --deep -s - "$app"
ditto -c -k --keepParent "$app" "$to/Yowo Host.zip"
rm -rf "$tmp"; lipo -archs "$app/Contents/MacOS/yowo"
