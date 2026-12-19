//go:build windows

package main

import (
	"errors"
	"syscall"
)

// 独占打开这个文件：开着的时候别的进程打不开；进程一退，系统自己放开（不用记进程号、不怕留下旧锁）
func lockFile(path string) (func(), error) {
	p, err := syscall.UTF16PtrFromString(path)
	if err != nil {
		return nil, err
	}
	h, err := syscall.CreateFile(p, syscall.GENERIC_READ|syscall.GENERIC_WRITE, 0, nil, syscall.OPEN_ALWAYS, syscall.FILE_ATTRIBUTE_NORMAL, 0)
	if errors.Is(err, syscall.Errno(32)) || errors.Is(err, syscall.Errno(33)) { // 别人开着
		return nil, errLocked
	}
	if err != nil {
		return nil, err
	}
	return func() { syscall.CloseHandle(h) }, nil
}
