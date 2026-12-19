package main

import (
	"encoding/xml"
	"strings"
)

// Mac、Linux 登录时自启的那份文件写什么（单独放着，在哪个系统上都能测）
func autostartText(kind, exe, path string) string {
	if kind == "darwin" {
		esc := func(s string) string {
			var b strings.Builder
			xml.EscapeText(&b, []byte(s))
			return b.String()
		}
		return `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>app.newhome.host</string>
<key>ProgramArguments</key><array><string>` + esc(exe) + `</string><string>run</string></array>
<key>EnvironmentVariables</key><dict><key>PATH</key><string>` + esc(path) + `</string></dict>
<key>RunAtLoad</key><true/>
</dict></plist>
`
	}
	if kind == "desktop" { // freedesktop 的桌面自启：PATH 由程序自己补
		return "[Desktop Entry]\nType=Application\nName=Yowo\nNoDisplay=true\nTerminal=false\nExec=\"" + strings.NewReplacer(`\`, `\\\\`, `"`, `\\"`, "`", "\\\\`", `$`, `\\$`, `%`, `%%`).Replace(exe) + "\" start\n"
	}
	q := func(s string) string { // systemd 里 % 和引号有特别的意思
		return `"` + strings.NewReplacer(`\`, `\\`, `"`, `\"`, `%`, `%%`, `$`, `$$`).Replace(s) + `"`
	}
	env := `"PATH=` + strings.NewReplacer(`\`, `\\`, `"`, `\"`, `%`, `%%`).Replace(path) + `"`
	return "[Unit]\nDescription=Yowo\nAfter=network-online.target\n\n[Service]\nExecStart=" + q(exe) + " run\nEnvironment=" + env + "\nRestart=on-failure\nRestartSec=10\n\n[Install]\nWantedBy=default.target\n"
}
