//go:build windows

package main

import (
	"strconv"
	"syscall"
)

// 这个进程还活着吗
func alive(pid string) bool {
	n, err := strconv.Atoi(pid)
	if err != nil || n <= 0 {
		return false
	}
	const queryLimited = 0x1000
	h, err := syscall.OpenProcess(queryLimited, false, uint32(n))
	if err != nil {
		return false
	}
	defer syscall.CloseHandle(h)
	var code uint32
	if syscall.GetExitCodeProcess(h, &code) != nil {
		return false
	}
	return code == 259 // STILL_ACTIVE
}
