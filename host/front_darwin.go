//go:build darwin

package main

import (
	"os"
	"os/exec"
	"strings"
	"sync"
)

// 双击开的没有命令行窗口：话都用系统的弹窗说。从命令行里敲的照样打字

func catchInterrupt() {}
func quiet(*exec.Cmd) {}

func alert(text, more string) bool {
	return exec.Command("/usr/bin/osascript", "-e", "on run a", "-e", "activate", "-e", `display alert "Yowo" message (item 1 of a) `+more, "-e", "end run", text).Run() == nil
}

func tellUser(text string, bad bool) bool {
	if os.Getenv("TERM") != "" {
		return false
	}
	if bad {
		return alert(text, "as warning")
	}
	return alert(text, "")
}

func askUser(text string) (yes, asked bool) {
	if os.Getenv("TERM") != "" {
		return false, false
	}
	return alert(text, `as warning buttons {"`+say("取消", "Cancel")+`", "`+say("重新设置", "Set Up Again")+`"} default button 1 cancel button 1`), true // 默认停在取消上
}

// 双击开的没有 LANG，问系统
var chinese = sync.OnceValue(func() bool {
	if v := os.Getenv("LC_ALL") + os.Getenv("LANG"); v != "" && os.Getenv("TERM") != "" {
		return strings.HasPrefix(v, "zh")
	}
	out, err := exec.Command("/usr/bin/defaults", "read", "-g", "AppleLanguages").Output()
	first := strings.Trim(strings.SplitN(strings.Trim(strings.TrimSpace(string(out)), "()"), ",", 2)[0], " \n\"")
	return err != nil || strings.HasPrefix(first, "zh")
})
