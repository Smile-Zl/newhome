package main

import (
	"bufio"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"time"
)

// Codex 用的：同一个「先问再做」，写成它的 -c 设置
func codexMCP(dataDir string, port int, task, run, dir, mode string, playwright bool) ([]string, error) {
	self, err := os.Executable()
	if err != nil {
		return nil, err
	}
	args := []string{"gate", "-data", dataDir, "-port", fmt.Sprint(port), "-task", task, "-run", run, "-dir", dir, "-mode", mode}
	if playwright {
		args = append(args, "-pw")
	}
	q := make([]string, len(args))
	for i, a := range args {
		q[i] = strconv.Quote(a)
	}
	env := "NEWHOME_DATA=" + strconv.Quote(dataDir)
	if runtime.GOOS == "windows" && mode != "bypass" { // Windows 上它自己的命令不经过「先问再做」，沙盒也不一定拦得住联网：不给它看邮箱
		env += `, NEWHOME_NOMAIL="1"`
	}
	return []string{"-c", "mcp_servers.newhome.command=" + strconv.Quote(self), "-c", "mcp_servers.newhome.args=[" + strings.Join(q, ",") + "]",
		"-c", "mcp_servers.newhome.env={" + env + "}"}, nil
}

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
	case "WebFetch", "WebSearch", "TodoWrite", "Task":
		return "", ""
	case "ExitPlanMode":
		if mode == "plan" {
			return "", "这是计划任务：只出计划，不退出计划模式"
		}
		return "", ""
	}
	if pw, ok := strings.CutPrefix(tool, "mcp__playwright__"); ok { // Playwright 的网页操作：跟自带浏览器同一套规矩
		desc := str(input["element"]) + " " + str(input["text"]) + " " + str(input["key"])
		switch pw {
		case "browser_snapshot", "browser_take_screenshot", "browser_navigate_back", "browser_tabs", "browser_wait_for", "browser_console_messages", "browser_network_requests", "browser_network_request", "browser_resize", "browser_close", "browser_install", "browser_find", "browser_emulate_media":
			if mode == "plan" && pw == "browser_take_screenshot" {
				return "", "计划模式：不截图"
			}
			return "", ""
		case "browser_navigate":
			if !publicURL(str(input["url"])) {
				return "", "不打开内网地址"
			}
			return "", ""
		case "browser_click", "browser_hover", "browser_select_option", "browser_drag", "browser_drop":
			if mode == "plan" && pw != "browser_hover" {
				return "", "计划模式：只看不点"
			}
			if riskyClick.MatchString(desc) || mode == "manual" {
				return "在网页上操作：" + strings.TrimSpace(desc), ""
			}
			return "", ""
		case "browser_type", "browser_fill_form", "browser_press_key":
			if mode == "plan" {
				return "", "计划模式：只看不填"
			}
			if strings.Contains(strings.ToLower(desc), "password") || strings.Contains(desc, "密码") || cardLike.MatchString(desc) {
				return "", "密码、卡号不填：请用户自己登录或填写"
			}
			if input["submit"] == true || strings.Contains(strings.ToLower(desc), "enter") || riskyClick.MatchString(desc) || mode == "manual" {
				return "在网页上填写并提交：" + strings.TrimSpace(desc), ""
			}
			return "", ""
		case "browser_evaluate", "browser_run_code_unsafe", "browser_file_upload", "browser_handle_dialog":
			if mode == "plan" {
				return "", "计划模式：只看不动"
			}
			return "在网页上" + map[string]string{"browser_evaluate": "运行脚本", "browser_run_code_unsafe": "运行代码", "browser_file_upload": "上传文件", "browser_handle_dialog": "处理弹窗"}[pw] + "：" + strings.TrimSpace(desc+" "+str(input["function"])+str(input["code"])), ""
		}
	}
	return "使用工具 " + tool, "" // 不认得的：问一声
}

// MCP 服务（stdio）：只有一个工具 approve
func gateServe(port int, token, task, run, dir, mode string, pw bool) error {
	return gateLoop(os.Stdin, os.Stdout, port, token, task, run, dir, mode, pw)
}

func gateLoop(r io.Reader, w io.Writer, port int, token, task, run, dir, mode string, pw ...bool) error {
	playwright := len(pw) > 0 && pw[0]
	var child *mcpChild // Playwright：第一次要用时才开，这个会话结束一起关
	defer func() {
		if child != nil {
			child.close()
		}
	}()
	dataDir := ""
	if playwright {
		dataDir = os.Getenv("NEWHOME_DATA")
	}
	in := bufio.NewScanner(r)
	in.Buffer(make([]byte, 1<<20), 8<<20)
	out := json.NewEncoder(w)
	was, _ := askRunning(port, token, "inboxed", map[string]string{"task": task})
	inboxed := was == "1" // 这个任务读过邮箱或日历：之后往外连的每一步都先问
	guardAsk := func(tool string, args map[string]any) string {
		if what := afterInbox(tool, args); inboxed && what != "" && mode != "bypass" {
			return inboxAsk + what
		}
		return ""
	}
	mailGuard := func(tool string, args map[string]any) bool {
		q := guardAsk(tool, args)
		return q == "" || waitAnswer(port, token, task, run, q)
	}
	noMail := os.Getenv("NEWHOME_NOMAIL") == "1" // Codex 在 Windows 上：它自己的命令不经过这里，拦不住，就不给邮箱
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
			tools := browserTools // 浏览器：用这台电脑上用户登录好的浏览器
			if playwright {      // 打开了 Playwright：转交它的工具（每一步还是先过这里的检查）
				if child == nil {
					c, err := startPlaywright(dataDir, dir)
					if err == nil {
						child = c
					}
				}
				if child != nil {
					tools = child.tools
				}
			}
			if names, err := askRunning(port, token, "inbox", nil); err == nil && names != "" && !noMail { // 邮箱、日历：设了哪样给哪样
				for _, t := range inboxTools {
					if strings.Contains(","+names+",", ","+t.Name+",") {
						tools = append(append([]tool{}, tools...), t)
					}
				}
			}
			for _, b := range tools {
				list = append(list, map[string]any{"name": b.Name, "description": b.About, "inputSchema": b.Params})
			}
			result = map[string]any{"tools": list}
		case "tools/call":
			var p struct {
				Name string         `json:"name"`
				Raw  map[string]any `json:"arguments"`
			}
			json.Unmarshal(req.Params, &p)
			if child != nil && child.has(p.Name) { // Playwright 的一步：先检查，要问的回手机问，再交给它
				text := ""
				ask, deny := gateCheck(dir, mode, "mcp__playwright__"+p.Name, p.Raw)
				if g := guardAsk(p.Name, p.Raw); g != "" { // 两件要问的合成一次
					ask = strings.TrimSpace(g + "\n\n" + ask)
				}
				switch {
				case deny != "":
					text = deny
				case ask != "" && !waitAnswer(port, token, task, run, ask):
					text = "用户没允许这一步"
				default:
					text = child.use(p.Name, p.Raw)
				}
				result = map[string]any{"content": []any{map[string]any{"type": "text", "text": text}}}
				break
			}
			if isInbox(p.Name) { // 只读，不用问
				if noMail {
					result = map[string]any{"content": []any{map[string]any{"type": "text", "text": "这种干活方式在这台电脑上不能看邮箱和日历"}}}
					break
				}
				inboxed = true
				raw, _ := json.Marshal(p.Raw)
				text, err := askRunning(port, token, "inbox", map[string]string{"task": task, "run": run, "tool": p.Name, "args": string(raw)})
				if err != nil {
					text = "邮箱、日历用不了：" + err.Error()
				}
				result = map[string]any{"content": []any{map[string]any{"type": "text", "text": text}}}
				break
			}
			if strings.HasPrefix(p.Name, "browser_") {
				text := "用户没允许这一步"
				if mailGuard(p.Name, p.Raw) {
					text = gateBrowse(port, token, task, run, mode, p.Name, p.Raw)
				}
				result = map[string]any{"content": []any{map[string]any{"type": "text", "text": text}}}
				break
			}
			input, _ := p.Raw["input"].(map[string]any)
			decision := gateDecide(port, token, task, run, dir, mode, str(p.Raw["tool_name"]), input, guardAsk(str(p.Raw["tool_name"]), input))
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

func gateDecide(port int, token, task, run, dir, mode, tool string, input map[string]any, extra ...string) map[string]any {
	allow := map[string]any{"behavior": "allow", "updatedInput": orEmpty(input)}
	ask, deny := gateCheck(dir, mode, tool, input)
	if deny != "" { // 本来就不能做的直接拒，不先问
		return map[string]any{"behavior": "deny", "message": deny}
	}
	if len(extra) > 0 && extra[0] != "" { // 读过邮件后的那一问，跟这一步本来要问的合成一次
		ask = strings.TrimSpace(extra[0] + "\n\n" + ask)
	}
	if ask == "" {
		return allow
	}
	if waitAnswer(port, token, task, run, ask) {
		return allow
	}
	return map[string]any{"behavior": "deny", "message": "用户没允许这一步。换一个只在任务文件夹里、不危险的办法，或者跳过这一步"}
}

// 回手机问：后台登记一份待批准，这边隔几秒看一眼结果（最多等一天）
func waitAnswer(port int, token, task, run, question string) bool {
	id, err := askRunning(port, token, "gate", map[string]string{"task": task, "run": run, "question": question})
	if err != nil {
		return false
	}
	for end := time.Now().Add(24 * time.Hour); time.Now().Before(end); time.Sleep(3 * time.Second) {
		state, err := askRunning(port, token, "gate_state", map[string]string{"id": id})
		if err != nil {
			continue
		}
		switch state {
		case "approved":
			return true
		case "denied", "expired", "missing":
			return false
		}
	}
	return false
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
func gateConfig(dataDir string, port int, task, run, dir, mode string, playwright bool) (string, error) {
	self, err := os.Executable()
	if err != nil {
		return "", err
	}
	args := []string{"gate", "-data", dataDir, "-port", fmt.Sprint(port), "-task", task, "-run", run, "-dir", dir, "-mode", mode}
	if playwright {
		args = append(args, "-pw")
	}
	// 只接我们自己这一个：打开了 Playwright 的话由它在里面开、每一步先检查再转交
	servers := map[string]any{"newhome": map[string]any{"command": self, "args": args, "env": map[string]string{"NEWHOME_DATA": dataDir}}}
	cfg := map[string]any{"mcpServers": servers}
	b, _ := json.Marshal(cfg)
	return string(b), nil
}

