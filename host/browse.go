package main

import (
	"context"
	"encoding/json"
	"errors"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

// 浏览器的几样工具（API 密钥方式直接用；Claude Code 经「先问再做」那个 MCP 用）
var browserTools = []tool{
	{"browser_open", "用这台电脑上的浏览器打开一个网页（用的是用户事先登录好的浏览器，能看到登录后的内容）。返回页面文字和能点能填的东西（带编号）。", map[string]any{"type": "object", "properties": map[string]any{"url": map[string]any{"type": "string"}}, "required": []string{"url"}}},
	{"browser_read", "重新读当前页面（点了、填了以后页面变了就读一下）。", map[string]any{"type": "object", "properties": map[string]any{}}},
	{"browser_click", "点页面上编号为 n 的东西。点支付、下单、提交、发送、删除这类会先问用户。", map[string]any{"type": "object", "properties": map[string]any{"n": map[string]any{"type": "integer"}}, "required": []string{"n"}}},
	{"browser_type", "在编号为 n 的输入框里填字；enter=true 填完按回车（会先问用户）。密码、卡号不填。", map[string]any{"type": "object", "properties": map[string]any{"n": map[string]any{"type": "integer"}, "text": map[string]any{"type": "string"}, "enter": map[string]any{"type": "boolean"}}, "required": []string{"n", "text"}}},
	{"browser_shot", "把当前页面截图存成任务文件夹里的图片，交给用户看。", map[string]any{"type": "object", "properties": map[string]any{"name": map[string]any{"type": "string", "description": "文件名，如 结果.png"}}, "required": []string{"name"}}},
}

// 执行一样浏览器工具。ask：要她点头时问；返回 false 就不做
func (h *Host) browse(ctx context.Context, run, dir, name string, args map[string]any, ask func(string) bool) string {
	tb, err := h.browser.tab(ctx, run)
	if err != nil {
		return "浏览器用不了：" + err.Error()
	}
	n := int(num(args["n"]))
	if f, ok := args["n"].(float64); ok {
		n = int(f)
	}
	var out string
	switch name {
	case "browser_open":
		out, err = tb.open(ctx, str(args["url"]))
	case "browser_read":
		out, err = tb.read(ctx)
	case "browser_click":
		out, err = tb.click(ctx, n, ask)
	case "browser_type":
		enter, _ := args["enter"].(bool)
		out, err = tb.typeIn(ctx, n, str(args["text"]), enter, ask)
	case "browser_shot":
		file, ok := safeName(str(args["name"]))
		if !ok || !strings.HasSuffix(strings.ToLower(file), ".png") {
			return "文件名要像 结果.png 这样"
		}
		if err = tb.shot(ctx, dir, file); err == nil {
			out = "截好了：" + file
		}
	default:
		return "没有这个工具"
	}
	if err != nil {
		return "没做成：" + err.Error()
	}
	return out
}

// Claude Code 那边经管理口用浏览器：要问的先不做，回「要问」，等批准了再来一次
func (h *Host) adminBrowse(body map[string]string) (string, error) {
	var t Task
	h.st.Read(func(s *State) {
		for _, x := range s.Tasks {
			if x.ID == body["task"] {
				t = x
			}
		}
	})
	if t.ID == "" {
		return "", errors.New("没有这个任务")
	}
	var args map[string]any
	json.Unmarshal([]byte(body["args"]), &args)
	approved := body["approved"] == "1"
	if !h.isRunning(body["run"]) || !strings.HasPrefix(body["run"], t.ID+".") { // 只给正在跑的这个任务用
		return "", errors.New("这次运行已经结束")
	}
	t.Mode = h.mode(t) // 电脑上关掉了「绕过权限」：照自动的规矩
	if t.Mode == "plan" && (body["tool"] == "browser_click" || body["tool"] == "browser_type" || body["tool"] == "browser_shot") {
		return "现在是计划模式：只看不点不填", nil
	}
	var need string
	ask := func(q string) bool {
		if approved || t.Mode == "bypass" {
			return true
		}
		need = q
		return false
	}
	ctx, cancel := context.WithTimeout(context.Background(), 90*time.Second)
	defer cancel()
	out := h.browse(ctx, body["run"], workDir(h.st.Dir(), t.ID), body["tool"], args, ask)
	if need != "" {
		return "NEED_ASK " + need, nil
	}
	return out, nil
}

func (h *Host) isRunning(run string) bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	_, ok := h.running[run]
	return ok
}

var _ = strconv.Itoa
var _ = filepath.Join
