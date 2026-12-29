//go:build windows

package main

import (
	"bytes"
	"strings"
	"syscall"
	"unicode/utf16"
	"unicode/utf8"
	"unsafe"
)

// 命令回来的字：中文 Windows 上多半是国标码，照 UTF-8 读全是乱码。一行一行认，本来就是 UTF-8 的不动
func readable(b []byte) string {
	if utf8.Valid(b) {
		return string(b)
	}
	var out strings.Builder
	for _, line := range bytes.SplitAfter(b, []byte{'\n'}) {
		if utf8.Valid(line) || len(line) == 0 {
			out.Write(line)
			continue
		}
		k := syscall.NewLazyDLL("kernel32.dll")
		wide := make([]uint16, len(line))
		page, _, _ := k.NewProc("GetOEMCP").Call()
		n, _, _ := k.NewProc("MultiByteToWideChar").Call(page, 0, uintptr(unsafe.Pointer(&line[0])), uintptr(len(line)), uintptr(unsafe.Pointer(&wide[0])), uintptr(len(wide)))
		out.WriteString(string(utf16.Decode(wide[:n])))
	}
	return out.String()
}
