//go:build !windows

package main

import (
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"syscall"
)

// 登录时自启：Mac 是一份 LaunchAgent，Linux 是用户自己的 systemd 服务。
// 把现在的 PATH 一起写进去：登录时系统给的 PATH 很短，找不到 claude、codex
func autostartFile() (string, error) {
	home, err := os.UserHomeDir()
	if err != nil {
		return "", err
	}
	if runtime.GOOS == "darwin" {
		return filepath.Join(home, "Library", "LaunchAgents", "app.newhome.host.plist"), nil
	}
	return filepath.Join(home, ".config", "systemd", "user", "newhome-host.service"), nil
}

func autostartOn() bool {
	f, err := autostartFile()
	if err != nil {
		return false
	}
	_, err = os.Stat(f)
	return err == nil
}

func setAutostart(on bool) error {
	f, err := autostartFile()
	if err != nil {
		return err
	}
	if !on {
		if runtime.GOOS == "linux" {
			exec.Command("systemctl", "--user", "disable", "newhome-host.service").Run()
		}
		if err := os.Remove(f); err != nil && !errors.Is(err, os.ErrNotExist) {
			return err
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
	if err := os.MkdirAll(filepath.Dir(f), 0o755); err != nil {
		return err
	}
	if err := os.WriteFile(f, []byte(autostartText(runtime.GOOS, exe, os.Getenv("PATH"))), 0o644); err != nil {
		return err
	}
	if runtime.GOOS == "linux" {
		if err := exec.Command("systemctl", "--user", "enable", "newhome-host.service").Run(); err != nil {
			os.Remove(f)
			return errors.New("这台电脑的 systemd 用不了，没能打开开机自启")
		}
	}
	return nil
}

func detach(cmd *exec.Cmd) { cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true} }
