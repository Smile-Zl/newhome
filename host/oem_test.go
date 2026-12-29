//go:build windows && (amd64 || arm64)

package main

import (
	"context"
	"strings"
	"testing"

	"golang.org/x/text/encoding/simplifiedchinese"
)

func TestReadable(t *testing.T) {
	gb, _ := simplifiedchinese.GBK.NewEncoder().Bytes([]byte("找不到路径\r\n"))
	if win(kernel32, "GetOEMCP") == 936 {
		if got := readable(append([]byte("好的\n"), gb...)); got != "好的\n找不到路径\r\n" { // 两种混着的，一行一行认
			t.Errorf("%q", got)
		}
	}
	// 开头有 using、param 的照原样能跑；出错的照样认得出是出错
	if got := execCommand(context.Background(), t.TempDir(), "param($a = '中文')\nWrite-Output \"$a 一\""); !strings.HasPrefix(got, "中文 一") {
		t.Errorf("%q", got)
	}
	if got := execCommand(context.Background(), t.TempDir(), "Get-Item 没有这个"); !strings.HasPrefix(got, "命令出错") || strings.Contains(got, "\ufffd") {
		t.Errorf("%q", got)
	}
}
