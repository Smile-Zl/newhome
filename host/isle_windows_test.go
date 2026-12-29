//go:build windows

package main

import (
	"path/filepath"
	"runtime"
	"syscall"
	"testing"
	"unsafe"
)

// 拖出去的那包东西：桌面、微信认的就是里面这份文件清单。真拖要有鼠标，这里只看包得对不对
func TestDragBundle(t *testing.T) {
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()
	win(ole32, "OleInitialize", 0)
	defer win(ole32, "OleUninitialize")
	dir := t.TempDir()
	want := []string{put(t, filepath.Join(dir, "周报 (2).md"), "一"), put(t, filepath.Join(dir, "表.csv"), "二")}
	data, free := dataObject(0, append(want, filepath.Join(dir, "没有.txt")))
	defer free()
	if data == nil {
		t.Fatal("没包起来")
	}
	defer data.call(2)
	type format struct {
		Kind   uint16
		Dev    uintptr
		Aspect uint32
		Index  int32
		Med    uint32
	}
	type medium struct {
		Med  uint32
		H, U uintptr
	}
	f, m := format{Kind: 15, Aspect: 1, Index: -1, Med: 1}, medium{} // 15 是文件清单
	if r := data.call(3, uintptr(unsafe.Pointer(&f)), uintptr(unsafe.Pointer(&m))); int32(r) < 0 {
		t.Fatalf("取不出文件清单：%x", uint32(r))
	}
	defer win(ole32, "ReleaseStgMedium", uintptr(unsafe.Pointer(&m)))
	if n := win(shell32, "DragQueryFileW", m.H, 0xFFFFFFFF, 0, 0); int(n) != len(want) {
		t.Fatalf("里面有 %d 份", n)
	}
	for i, p := range want {
		var buf [600]uint16
		win(shell32, "DragQueryFileW", m.H, uintptr(i), uintptr(unsafe.Pointer(&buf)), 600)
		long := func(s string) string { x, _ := filepath.EvalSymlinks(s); return x }
		if got := syscall.UTF16ToString(buf[:]); long(got) != long(p) {
			t.Errorf("第 %d 份是 %s，该是 %s", i, got, p)
		}
	}
	if d, free := dataObject(0, []string{filepath.Join(dir, "没有.txt")}); d != nil {
		t.Error("没有的文件不该包得出来")
	} else {
		free()
	}
}

// 占满屏幕才算全屏；桌面自己不算
func TestFills(t *testing.T) {
	if fills(0) || fills(win(user32, "GetShellWindow")) {
		t.Error("桌面不算全屏")
	}
}
