package main

import (
	"os"
	"strings"
	"testing"
)

// 真的开 Playwright（PW_TEST=1 才跑；第一次会从 npm 下载）
func TestRealPlaywright(t *testing.T) {
	if os.Getenv("PW_TEST") == "" {
		t.Skip()
	}
	c, err := startPlaywright(t.TempDir(), t.TempDir())
	if err != nil {
		t.Fatal("Playwright 没开起来：", err)
	}
	defer c.close()
	var names []string
	for _, x := range c.tools {
		names = append(names, x.Name)
	}
	t.Log("工具：", strings.Join(names, " "))
	out := c.use("browser_navigate", map[string]any{"url": "https://example.com"})
	t.Log(firstLine(strings.ReplaceAll(out, "\n", " "), 400))
	if !strings.Contains(out, "Example Domain") {
		t.Fatal("没打开")
	}
	dir := t.TempDir()
	if a, d := gateCheck(dir, "auto", "mcp__playwright__browser_navigate", map[string]any{"url": "http://127.0.0.1/"}); d == "" {
		t.Fatal("内网要挡", a)
	}
}
