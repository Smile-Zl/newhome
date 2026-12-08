//go:build !windows

package main

import (
	"os"
	"strconv"
	"syscall"
)

// 这个进程还活着吗
func alive(pid string) bool {
	n, err := strconv.Atoi(pid)
	if err != nil || n <= 0 {
		return false
	}
	p, err := os.FindProcess(n)
	if err != nil {
		return false
	}
	return p.Signal(syscall.Signal(0)) == nil
}
