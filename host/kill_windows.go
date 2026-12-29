//go:build windows

package main

import (
	"os/exec"
	"strconv"
)

// 停的时候整棵进程树一起停：它再开的子进程也一并结束
func killTree(cmd *exec.Cmd) {
	quiet(cmd)
	cmd.Cancel = func() error {
		k := exec.Command("taskkill", "/T", "/F", "/PID", strconv.Itoa(cmd.Process.Pid))
		quiet(k)
		return k.Run()
	}
}
