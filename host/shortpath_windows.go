//go:build windows

package main

import "syscall"

// Windows 上带空格的路径换成 8.3 短路径：钩子命令不管交给 bash、cmd 还是 PowerShell 都不用加引号
func shortPath(p string) string {
	in, err := syscall.UTF16PtrFromString(p)
	if err != nil {
		return p
	}
	buf := make([]uint16, 1024)
	n, err := syscall.GetShortPathName(in, &buf[0], uint32(len(buf)))
	if err != nil || n == 0 || int(n) > len(buf) {
		return p
	}
	return syscall.UTF16ToString(buf[:n])
}
