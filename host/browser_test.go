package main

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// 真的开这台电脑上的浏览器（BROWSER_TEST=1 才跑）
func TestRealBrowser(t *testing.T) {
	if os.Getenv("BROWSER_TEST") == "" {
		t.Skip()
	}
	st, _ := Open(t.TempDir())
	h := NewHost(st)
	dir := t.TempDir()
	ctx := context.Background()
	defer h.browser.done("r1")
	asked := ""
	ask := func(q string) bool { asked = q; return false }
	out := h.browse(ctx, "r1", dir, "browser_open", map[string]any{"url": "https://example.com"}, ask)
	t.Log(out)
	if !strings.Contains(out, "Example Domain") {
		t.Fatal("没打开")
	}
	if !strings.Contains(h.browse(ctx, "r1", dir, "browser_open", map[string]any{"url": "http://127.0.0.1:8787/"}, ask), "内网") {
		t.Fatal("内网地址不该开")
	}
	out = h.browse(ctx, "r1", dir, "browser_shot", map[string]any{"name": "看看.png"}, ask)
	if _, err := os.Stat(filepath.Join(dir, "看看.png")); err != nil {
		t.Fatal("没截到：", out)
	}
	out = h.browse(ctx, "r1", dir, "browser_click", map[string]any{"n": float64(1)}, ask)
	t.Log(firstLine(out, 200), "| 问过：", asked)
}
