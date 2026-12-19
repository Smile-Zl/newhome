//go:build windows

package main

import (
	"errors"
	"os/exec"
	"syscall"
	"unicode/utf16"
)

const runKey, runName = `HKCU\Software\Microsoft\Windows\CurrentVersion\Run`, "YowoHost"

func reg(args ...string) error {
	c := exec.Command("reg", args...)
	c.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	return c.Run()
}

func autostartOn() bool { return reg("query", runKey, "/v", runName) == nil }

func setAutostart(on bool) error {
	if !on {
		if autostartOn() && reg("delete", runKey, "/v", runName, "/f") != nil {
			return errors.New("没能关闭开机自启")
		}
		return nil
	}
	exe, err := placed()
	if err != nil {
		return err
	}
	line := `"` + exe + `" start`
	if len(utf16.Encode([]rune(line))) > 260 { // 系统规定的上限，再长登录时不会启动
		return errors.New("安装位置的路径太长，无法在登录时自动启动")
	}
	if reg("add", runKey, "/v", runName, "/t", "REG_SZ", "/d", line, "/f") != nil {
		return errors.New("没能打开开机自启")
	}
	return nil
}

// 没有窗口的后台：它再开的命令行程序也跟着没有窗口
func detach(cmd *exec.Cmd) {
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true, CreationFlags: 0x08000000 | syscall.CREATE_NEW_PROCESS_GROUP}
}
