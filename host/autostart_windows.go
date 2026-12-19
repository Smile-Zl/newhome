//go:build windows

package main

import (
	"errors"
	"os/exec"
	"syscall"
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
	exe, err := homePath()
	if err != nil {
		return err
	}
	if err := place(exe, func() error { return nil }); err != nil {
		return err
	}
	if reg("add", runKey, "/v", runName, "/t", "REG_SZ", "/d", `"`+exe+`" start`, "/f") != nil {
		return errors.New("没能打开开机自启")
	}
	return nil
}

// 没有窗口的后台：它再开的命令行程序也跟着没有窗口
func detach(cmd *exec.Cmd) {
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true, CreationFlags: 0x08000000 | syscall.CREATE_NEW_PROCESS_GROUP}
}
