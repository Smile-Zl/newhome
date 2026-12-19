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
func autostartFiles() ([]string, error) {
	if runtime.GOOS == "darwin" {
		home, err := os.UserHomeDir()
		return []string{filepath.Join(home, "Library", "LaunchAgents", "app.newhome.host.plist")}, err
	}
	conf, err := os.UserConfigDir() // 认 XDG_CONFIG_HOME
	return []string{filepath.Join(conf, "systemd", "user", "newhome-host.service"), filepath.Join(conf, "autostart", "newhome-host.desktop")}, err
}

func autostartOn() bool {
	fs, err := autostartFiles()
	for _, f := range fs {
		if _, e := os.Stat(f); err == nil && e == nil {
			return true
		}
	}
	return false
}

func setAutostart(on bool) error {
	fs, err := autostartFiles()
	if err != nil {
		return err
	}
	if !on {
		if runtime.GOOS != "darwin" {
			exec.Command("systemctl", "--user", "disable", "newhome-host.service").Run()
		}
		for _, f := range fs {
			if err := os.Remove(f); err != nil && !errors.Is(err, os.ErrNotExist) {
				return err
			}
		}
		return nil
	}
	exe, err := placed()
	if err != nil {
		return err
	}
	put := func(f, kind string) error {
		if err := os.MkdirAll(filepath.Dir(f), 0o755); err != nil {
			return err
		}
		return os.WriteFile(f, []byte(autostartText(kind, exe, os.Getenv("PATH"))), 0o644)
	}
	if runtime.GOOS == "darwin" {
		return put(fs[0], "darwin")
	}
	if err := put(fs[0], "linux"); err != nil {
		return err
	}
	if exec.Command("systemctl", "--user", "enable", "newhome-host.service").Run() == nil {
		return nil
	}
	os.Remove(fs[0]) // 没有 systemd 的：用桌面的自启
	return put(fs[1], "desktop")
}

func detach(cmd *exec.Cmd) { cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true} }
