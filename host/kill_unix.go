//go:build !windows

package main

import (
	"os/exec"
	"syscall"
)

// 停的时候整组一起停：它再开的子进程也一并结束
func killTree(cmd *exec.Cmd) {
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	cmd.Cancel = func() error { return syscall.Kill(-cmd.Process.Pid, syscall.SIGKILL) }
}
