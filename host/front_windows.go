//go:build windows

package main

import (
	"os"
	"os/exec"
	"syscall"
	"time"
	"unsafe"
)

// 给她的那份编成没有黑窗口的（-H windowsgui，见 tools/pc.sh）：双击的话都用系统的弹窗；
// 从命令行里敲的，接到那个命令行窗口上，照样看得见字

func init() {
	out, bad := usable(os.Stdout), usable(os.Stderr)
	if out && bad { // 有黑窗口的那种，或者别的程序接着它的输出（测试、Claude Code 拉起来的 gate）
		return
	}
	if r, _, _ := syscall.NewLazyDLL("kernel32.dll").NewProc("AttachConsole").Call(^uintptr(0)); r == 0 { // 不是从命令行里开的
		return
	}
	if f, err := os.OpenFile("CONOUT$", os.O_RDWR, 0); err == nil {
		if !out {
			os.Stdout = f
		}
		if !bad {
			os.Stderr = f
		}
	}
	if !usable(os.Stdin) {
		if f, err := os.OpenFile("CONIN$", os.O_RDWR, 0); err == nil {
			os.Stdin = f
		}
	}
	attached = true
}

var attached bool // 半路接到命令行窗口上的

// 一直开着的那种（run）：接上窗口时，系统把 Go 自己接 Ctrl+C 的清掉了，这里重新接一个，好好收尾再走。别的命令不接，按了就停
func catchInterrupt() {
	if !attached {
		return
	}
	syscall.NewLazyDLL("kernel32.dll").NewProc("SetConsoleCtrlHandler").Call(syscall.NewCallback(func(uintptr) uintptr {
		interrupted.Do(func() { close(interrupt) })
		time.Sleep(4 * time.Second) // 关窗口的那种，这边一回话系统就把它结束了
		return 1
	}), 1)
}

func usable(f *os.File) bool {
	t, err := syscall.GetFileType(syscall.Handle(f.Fd()))
	return err == nil && t != syscall.FILE_TYPE_UNKNOWN
}

// 它开的命令行程序不弹黑窗口（再往下开的也跟着没有）
func quiet(cmd *exec.Cmd) {
	if cmd.SysProcAttr == nil {
		cmd.SysProcAttr = &syscall.SysProcAttr{}
	}
	cmd.SysProcAttr.HideWindow = true
	cmd.SysProcAttr.CreationFlags |= 0x08000000
}

func box(text string, flags uintptr) uintptr {
	t, _ := syscall.UTF16PtrFromString(text)
	c, _ := syscall.UTF16PtrFromString("Yowo")
	r, _, _ := syscall.NewLazyDLL("user32.dll").NewProc("MessageBoxW").Call(0, uintptr(unsafe.Pointer(t)), uintptr(unsafe.Pointer(c)), flags|0x10000|0x40000) // 摆到最前面，盖在别的窗口上：不然它躲在后面，像是双击了没反应
	return r
}

// 双击打开时说一句、问一句
func tellUser(text string, bad bool) bool {
	flags := uintptr(0x40)
	if bad {
		flags = 0x30
	}
	box(text, flags)
	return true
}

func askUser(text string) (yes, asked bool) { return box(text, 0x30|0x1|0x100) == 1, true } // 确定、取消，默认停在取消上

func chinese() bool {
	r, _, _ := syscall.NewLazyDLL("kernel32.dll").NewProc("GetUserDefaultUILanguage").Call()
	return r&0x3ff == 4
}
