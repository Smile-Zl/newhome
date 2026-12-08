package main

import (
	"bufio"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
	"time"
)

// Claude Code 每要做一件事（读写文件、执行命令），先来问这里（它的 --permission-prompt-tool）。
// 在任务文件夹里的、普通的：直接放行；碰外面、看着危险的：回手机等她点头。
// 这个小程序由 Claude Code 当作 MCP 服务拉起来（newhome-host gate ...），通过本机管理口跟开着的后台说话。

// 判断一件事要不要先问：要问就返回给她看的说明，不用问返回空
func gateCheck(dir, mode, tool string, input map[string]any) (ask string, deny string) {
	inside := func(p string) bool {
		if p == "" {
			return true
		}
		if !filepath.IsAbs(p) {
			p = filepath.Join(dir, p)
		}
		rel, err := filepath.Rel(dir, filepath.Clean(p))
		return err == nil && rel != ".." && !strings.HasPrefix(rel, ".."+string(filepath.Separator))
	}
	if mode == "bypass" { // 电脑上打开了、这个任务也选了：什么都不问
		return "", ""
	}
	edit := map[string]bool{"Write": true, "Edit": true, "MultiEdit": true, "NotebookEdit": true}
	if mode == "plan" && (edit[tool] || tool == "Bash" || tool == "PowerShell") {
		return "", "现在是计划模式：只看、只想，不改文件、不执行命令。把计划写在最后的总结里"
	}
	switch tool {
	case "Bash", "PowerShell":
		cmd := str(input["command"])
		if needsAsk(cmd) || mode == "manual" || mode == "edits" { // 手动、接受编辑：命令都先问
			return "执行命令：\n" + cmd, ""
		}
		return "", ""
	case "Read", "Write", "Edit", "MultiEdit", "NotebookEdit", "NotebookRead":
		p := str(input["file_path"])
		if p == "" {
			p = str(input["notebook_path"])
		}
		if !inside(p) {
			if tool == "Read" || tool == "NotebookRead" {
				return "读任务文件夹外面的文件：\n" + p, ""
			}
			return "改任务文件夹外面的文件：\n" + p, ""
		}
		if mode == "manual" && edit[tool] { // 手动：改文件也先问
			return "修改文件：\n" + p, ""
		}
		return "", ""
	case "Glob", "Grep", "LS":
		if p := str(input["path"]); !inside(p) {
			return "查看任务文件夹外面：\n" + p, ""
		}
		return "", ""
	case "WebFetch", "WebSearch", "TodoWrite", "Task", "ExitPlanMode":
		return "", ""
	}
	return "使用工具 " + tool, "" // 不认得的：问一声
}

// MCP 服务（stdio）：只有一个工具 approve
func gateServe(port int, token, task, run, dir, mode string) error {
	return gateLoop(os.Stdin, os.Stdout, port, token, task, run, dir, mode)
}

func gateLoop(r io.Reader, w io.Writer, port int, token, task, run, dir, mode string) error {
	in := bufio.NewScanner(r)
	in.Buffer(make([]byte, 1<<20), 8<<20)
	out := json.NewEncoder(w)
	for in.Scan() {
		var req struct {
			ID     any             `json:"id"`
			Method string          `json:"method"`
			Params json.RawMessage `json:"params"`
		}
		if json.Unmarshal(in.Bytes(), &req) != nil || req.ID == nil {
			continue // 通知不用回
		}
		var result any
		switch req.Method {
		case "initialize":
			var p struct {
				Version string `json:"protocolVersion"`
			}
			json.Unmarshal(req.Params, &p)
			result = map[string]any{"protocolVersion": orDefault(p.Version, "2025-06-18"), "capabilities": map[string]any{"tools": map[string]any{}}, "serverInfo": map[string]any{"name": "newhome", "version": version}}
		case "tools/list":
			list := []any{map[string]any{
				"name": "approve", "description": "新家后台：决定这一步能不能做",
				"inputSchema": map[string]any{"type": "object", "properties": map[string]any{"tool_name": map[string]any{"type": "string"}, "input": map[string]any{"type": "object"}, "tool_use_id": map[string]any{"type": "string"}}, "required": []string{"tool_name", "input"}},
			}}
			for _, b := range browserTools { // 浏览器：用这台电脑上用户登录好的浏览器
				list = append(list, map[string]any{"name": b.Name, "description": b.About, "inputSchema": b.Params})
			}
			result = map[string]any{"tools": list}
		case "tools/call":
			var p struct {
				Name string         `json:"name"`
				Raw  map[string]any `json:"arguments"`
			}
			json.Unmarshal(req.Params, &p)
			if strings.HasPrefix(p.Name, "browser_") {
				result = map[string]any{"content": []any{map[string]any{"type": "text", "text": gateBrowse(port, token, task, run, mode, p.Name, p.Raw)}}}
				break
			}
			input, _ := p.Raw["input"].(map[string]any)
			decision := gateDecide(port, token, task, run, dir, mode, str(p.Raw["tool_name"]), input)
			b, _ := json.Marshal(decision)
			result = map[string]any{"content": []any{map[string]any{"type": "text", "text": string(b)}}}
		default:
			out.Encode(map[string]any{"jsonrpc": "2.0", "id": req.ID, "error": map[string]any{"code": -32601, "message": "不支持"}})
			continue
		}
		out.Encode(map[string]any{"jsonrpc": "2.0", "id": req.ID, "result": result})
	}
	return in.Err()
}

func gateDecide(port int, token, task, run, dir, mode, tool string, input map[string]any) map[string]any {
	allow := map[string]any{"behavior": "allow", "updatedInput": orEmpty(input)}
	ask, deny := gateCheck(dir, mode, tool, input)
	if deny != "" {
		return map[string]any{"behavior": "deny", "message": deny}
	}
	if ask == "" {
		return allow
	}
	// 回手机问：后台登记一份待批准，这边隔几秒看一眼结果（最多等一天）
	id, err := askRunning(port, token, "gate", map[string]string{"task": task, "run": run, "question": ask})
	if err != nil {
		return map[string]any{"behavior": "deny", "message": "没能问到用户：" + err.Error()}
	}
	for end := time.Now().Add(24 * time.Hour); time.Now().Before(end); time.Sleep(3 * time.Second) {
		state, err := askRunning(port, token, "gate_state", map[string]string{"id": id})
		if err != nil {
			continue
		}
		switch state {
		case "approved":
			return allow
		case "denied", "expired":
			return map[string]any{"behavior": "deny", "message": "用户没允许这一步。换一个只在任务文件夹里、不危险的办法，或者跳过这一步"}
		}
	}
	return map[string]any{"behavior": "deny", "message": "等了太久用户没回"}
}

// Claude Code 用浏览器：交给开着的后台办；要问的先回手机问，批准了再办
func gateBrowse(port int, token, task, run, mode, tool string, args map[string]any) string {
	if mode == "plan" && (tool == "browser_click" || tool == "browser_type") {
		return "现在是计划模式：只看不点不填"
	}
	raw, _ := json.Marshal(args)
	body := map[string]string{"task": task, "run": run, "tool": tool, "args": string(raw)}
	out, err := askRunning(port, token, "browser", body)
	if err != nil {
		return "浏览器用不了：" + err.Error()
	}
	if q, ok := strings.CutPrefix(out, "NEED_ASK "); ok {
		id, err := askRunning(port, token, "gate", map[string]string{"task": task, "run": run, "question": q})
		if err != nil {
			return "没能问到用户"
		}
		for end := time.Now().Add(24 * time.Hour); time.Now().Before(end); time.Sleep(3 * time.Second) {
			st, _ := askRunning(port, token, "gate_state", map[string]string{"id": id})
			if st == "approved" {
				body["approved"] = "1"
				out, err = askRunning(port, token, "browser", body)
				if err != nil {
					return "浏览器用不了：" + err.Error()
				}
				return out
			}
			if st == "denied" || st == "expired" {
				return "用户没允许这一步"
			}
		}
		return "等了太久用户没回"
	}
	return out
}

// 给 Claude Code 的 MCP 配置：拉起自己当 gate
func gateConfig(dataDir string, port int, task, run, dir, mode string) (string, error) {
	self, err := os.Executable()
	if err != nil {
		return "", err
	}
	cfg := map[string]any{"mcpServers": map[string]any{"newhome": map[string]any{
		"command": self,
		"args":    []string{"gate", "-data", dataDir, "-port", fmt.Sprint(port), "-task", task, "-run", run, "-dir", dir, "-mode", mode},
	}}}
	b, _ := json.Marshal(cfg)
	return string(b), nil
}

