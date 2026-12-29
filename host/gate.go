package main

import (
	"bufio"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"sync"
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
	if mode != "plan" && mode != "bypass" { // 它自己出不了任务文件夹：要动外面的走 run_outside，每条都先问
		env += `, NEWHOME_OUTSIDE="1"`
	}
	return []string{"-c", "mcp_servers.newhome.tool_timeout_sec=90000", // 默认只等一分钟：点头晚一点它就当没允许了
		"-c", `mcp_servers.newhome.default_tools_approval_mode="approve"`, // 该问的由我们这边问对方；不写的话，没人在旁边时它自己先替对方拒了，根本问不到
		"-c", "mcp_servers.newhome.command=" + strconv.Quote(self), "-c", "mcp_servers.newhome.args=[" + strings.Join(q, ",") + "]",
		"-c", "mcp_servers.newhome.env={" + env + "}"}, nil
}

// Claude Code 每要做一件事（读写文件、执行命令），先来问这里（它的 --permission-prompt-tool）。
// 在任务文件夹里的、普通的：直接放行；碰外面、看着危险的：回手机等她点头。
// 这个小程序由 Claude Code 当作 MCP 服务拉起来（newhome-host gate ...），通过本机管理口跟开着的后台说话。

// 判断一件事要不要先问：要问就返回给她看的说明，不用问返回空
func gateCheck(dir, mode, tool string, input map[string]any) (ask string, deny string) {
	inside := func(p string) bool { return within(dir, p) }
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
		if needsAsk(cmd) || mode == "manual" || mode == "edits" || (runtime.GOOS == "windows" && autoAsks(cmd)) { // 手动、接受编辑：命令都先问；Windows 上它没有沙盒，除了看一眼的都问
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
		if f := str(input["filename"]); f != "" { // 存成文件的：计划模式不存，存也只能存进任务文件夹
			if mode == "plan" {
				return "", "计划模式：不存文件"
			}
			if !inside(f) {
				return "", "只能存进任务文件夹"
			}
		}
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

// 这个路径在不在任务文件夹里：先按字面比，再把已经存在的那一截的链接、目录联接解开比一次
// （任务文件夹里放一个指到外面的链接，字面上在里面，实际碰的是外面）
func within(dir, p string) bool {
	if p == "" {
		return true
	}
	if !filepath.IsAbs(p) {
		p = filepath.Join(dir, p)
	}
	p = filepath.Clean(p)
	under := func(root, p string) bool {
		rel, err := filepath.Rel(root, p)
		return err == nil && rel != ".." && !strings.HasPrefix(rel, ".."+string(filepath.Separator)) && !filepath.IsAbs(rel)
	}
	if !under(filepath.Clean(dir), p) {
		return false
	}
	root, err := filepath.EvalSymlinks(dir)
	if err != nil {
		return false
	}
	real, rest := p, ""
	for { // 新建的文件还不存在：看它最近的、已经存在的上一级
		if r, err := filepath.EvalSymlinks(real); err == nil {
			real = filepath.Join(r, rest)
			break
		}
		parent := filepath.Dir(real)
		if parent == real {
			return false
		}
		rest = filepath.Join(filepath.Base(real), rest)
		real = parent
	}
	return under(root, real)
}

// 这次运行还在才做；做到一半运行停了，跟着停
func whileAlive(ctx context.Context, port int, token, run string, do func(context.Context) string) string {
	alive := func() bool {
		_, err := askRunning(port, token, "alive", map[string]string{"run": run})
		return err == nil
	}
	if !alive() {
		return "这次运行已经停了，没有执行"
	}
	ctx, stop := context.WithCancel(ctx)
	defer stop()
	go func() {
		for {
			select {
			case <-ctx.Done():
				return
			case <-time.After(1500 * time.Millisecond):
				if !alive() {
					stop()
					return
				}
			}
		}
	}()
	return do(ctx)
}

// Codex 用的：它自己的命令出不了任务文件夹
var outsideTool = tool{"run_outside", "在用户的电脑上执行一条要动到任务文件夹外面的命令（移动、改名、删除用户的原件，打开程序等）。每条都会先让用户看到原文、点「允许」才执行，所以一次写清楚一件事。只在任务文件夹里做的不要用它。",
	map[string]any{"type": "object", "properties": map[string]any{"command": map[string]any{"type": "string", "description": map[bool]string{true: "PowerShell 命令", false: "sh 命令"}[runtime.GOOS == "windows"] + "，路径写完整的"}}, "required": []string{"command"}}}

// MCP 服务（stdio）：只有一个工具 approve
func gateServe(port int, token, task, run, dir, mode string, pw bool) error {
	return gateLoop(os.Stdin, os.Stdout, port, token, task, run, dir, mode, pw)
}

func gateLoop(r io.Reader, w io.Writer, port int, token, task, run, dir, mode string, pw ...bool) error {
	playwright := len(pw) > 0 && pw[0]
	var (
		mu      sync.Mutex // 管下面这几样
		wmu     sync.Mutex // 往回写：单独一把，那边不读了卡在这里，也不挡着取消
		child   *mcpChild  // Playwright：第一次要用时才开，这个会话结束一起关
		inboxed bool       // 这个任务读过邮箱或日历：之后往外连的每一步都先问
		waits   = map[string]context.CancelFunc{}
		wg      sync.WaitGroup
	)
	ctx, stopAll := context.WithCancel(context.Background())
	defer func() { // 会话断了：马上能办完的办完；还在等她点头的作废，手机上不再能点
		done := make(chan struct{})
		go func() { wg.Wait(); close(done) }()
		select {
		case <-done:
		case <-time.After(2 * time.Second):
			stopAll()
			<-done
		}
		stopAll()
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
	send := func(id json.RawMessage, result any, fail map[string]any) { // 编号原样回（数字 1 和字符串 "1" 是两个）
		m := map[string]any{"jsonrpc": "2.0", "id": id}
		if fail != nil {
			m["error"] = fail
		} else {
			m["result"] = result
		}
		wmu.Lock()
		out.Encode(m)
		wmu.Unlock()
	}
	text := func(s string) any { return map[string]any{"content": []any{map[string]any{"type": "text", "text": s}}} }
	was, _ := askRunning(port, token, "inboxed", map[string]string{"task": task})
	inboxed = was == "1"
	guardAsk := func(tool string, args map[string]any) string {
		mu.Lock()
		read := inboxed
		mu.Unlock()
		if what := afterInbox(tool, args); read && what != "" && mode != "bypass" {
			return inboxAsk + what
		}
		return ""
	}
	outside := os.Getenv("NEWHOME_OUTSIDE") == "1"
	noMail := os.Getenv("NEWHOME_NOMAIL") == "1" // Codex 在 Windows 上：它自己的命令不经过这里，拦不住，就不给邮箱
	inboxNames := func() string {
		names, err := askRunning(port, token, "inbox", nil)
		if err != nil || noMail {
			return ""
		}
		return names
	}

	// 一次工具调用：要问的回手机等，等的时候别的请求照样收
	call := func(ctx context.Context, name string, raw map[string]any) (any, map[string]any) {
		mu.Lock()
		c := child
		mu.Unlock()
		if c != nil && c.has(name) { // Playwright 的一步：先检查，要问的回手机问，再交给它
			ask, deny := gateCheck(dir, mode, "mcp__playwright__"+name, raw)
			if g := guardAsk(name, raw); g != "" { // 两件要问的合成一次
				ask = strings.TrimSpace(g + "\n\n" + ask)
			}
			switch {
			case deny != "":
				return text(deny), nil
			case ask != "" && !waitAnswer(ctx, port, token, task, run, ask):
				return text("用户没允许这一步"), nil
			}
			return text(c.use(name, pwArgs(dir, raw))), nil
		}
		if isInbox(name) && strings.Contains(","+inboxNames()+",", ","+name+",") { // 只读，不用问
			mu.Lock()
			inboxed = true
			mu.Unlock()
			b, _ := json.Marshal(raw)
			s, err := askRunning(port, token, "inbox", map[string]string{"task": task, "run": run, "tool": name, "args": string(b)})
			if err != nil {
				s = "邮箱、日历用不了：" + err.Error()
			}
			return text(s), nil
		}
		if isBrowserTool(name) {
			if q := guardAsk(name, raw); q != "" && !waitAnswer(ctx, port, token, task, run, q) {
				return text("用户没允许这一步"), nil
			}
			return text(gateBrowse(ctx, port, token, task, run, mode, name, raw)), nil
		}
		if name == outsideTool.Name && outside && mode != "plan" && mode != "bypass" {
			c := strings.TrimSpace(str(raw["command"]))
			if c == "" || len(c) > 4000 {
				return text("命令是空的或者太长"), nil
			}
			ask := "允许在电脑上执行这条命令吗？\n" + c
			if g := guardAsk(name, raw); g != "" {
				ask = g + "\n\n" + ask
			}
			if !waitAnswer(ctx, port, token, task, run, ask) {
				return text("用户没允许执行这条命令，别换个写法再试"), nil
			}
			return text(whileAlive(ctx, port, token, run, func(ctx context.Context) string { return execCommand(ctx, dir, c) })), nil
		}
		if name != "approve" {
			return nil, map[string]any{"code": -32602, "message": "没有这个工具：" + name}
		}
		input, _ := raw["input"].(map[string]any)
		tool := str(raw["tool_name"])
		if tool == "" {
			return nil, map[string]any{"code": -32602, "message": "缺 tool_name"}
		}
		b, _ := json.Marshal(gateDecide(ctx, port, token, task, run, dir, mode, tool, input, guardAsk(tool, input)))
		return text(string(b)), nil
	}

	for in.Scan() {
		var req struct {
			ID     json.RawMessage `json:"id"`
			Method string          `json:"method"`
			Params json.RawMessage `json:"params"`
		}
		if json.Unmarshal(in.Bytes(), &req) != nil {
			continue
		}
		if len(req.ID) == 0 || string(req.ID) == "null" { // 通知：只管「不等了」
			if req.Method == "notifications/cancelled" {
				var p struct {
					ID json.RawMessage `json:"requestId"`
				}
				json.Unmarshal(req.Params, &p)
				mu.Lock()
				if stop := waits[string(p.ID)]; stop != nil {
					stop()
				}
				mu.Unlock()
			}
			continue
		}
		switch req.Method {
		case "ping":
			send(req.ID, map[string]any{}, nil)
		case "initialize":
			var p struct {
				Version string `json:"protocolVersion"`
			}
			json.Unmarshal(req.Params, &p)
			v := "2025-06-18"
			switch p.Version {
			case "2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05":
				v = p.Version
			}
			send(req.ID, map[string]any{"protocolVersion": v, "capabilities": map[string]any{"tools": map[string]any{}}, "serverInfo": map[string]any{"name": "newhome", "version": version}}, nil)
		case "tools/list":
			list := []any{map[string]any{
				"name": "approve", "description": "新家后台：决定这一步能不能做",
				"inputSchema": map[string]any{"type": "object", "properties": map[string]any{"tool_name": map[string]any{"type": "string"}, "input": map[string]any{"type": "object"}, "tool_use_id": map[string]any{"type": "string"}}, "required": []string{"tool_name", "input"}},
			}}
			tools := browserTools // 浏览器：用这台电脑上用户登录好的浏览器
			if playwright {       // 打开了 Playwright：转交它的工具（每一步还是先过这里的检查）
				mu.Lock()
				if child == nil {
					if c, err := startPlaywright(dataDir, dir); err == nil {
						child = c
					}
				}
				if child != nil {
					tools = child.tools
				}
				mu.Unlock()
			}
			if names := inboxNames(); names != "" { // 邮箱、日历：设了哪样给哪样
				for _, t := range inboxTools {
					if strings.Contains(","+names+",", ","+t.Name+",") {
						tools = append(append([]tool{}, tools...), t)
					}
				}
			}
			if outside {
				tools = append(append([]tool{}, tools...), outsideTool)
			}
			for _, b := range tools {
				list = append(list, map[string]any{"name": b.Name, "description": b.About, "inputSchema": b.Params})
			}
			send(req.ID, map[string]any{"tools": list}, nil)
		case "tools/call":
			var p struct {
				Name string         `json:"name"`
				Raw  map[string]any `json:"arguments"`
			}
			if err := json.Unmarshal(req.Params, &p); err != nil || p.Name == "" {
				send(req.ID, nil, map[string]any{"code": -32602, "message": "参数看不懂"})
				continue
			}
			key := string(req.ID)
			cctx, cancel := context.WithCancel(ctx)
			mu.Lock()
			waits[key] = cancel
			mu.Unlock()
			wg.Add(1)
			go func(id json.RawMessage) {
				defer wg.Done()
				defer func() { cancel(); mu.Lock(); delete(waits, key); mu.Unlock() }()
				result, fail := call(cctx, p.Name, p.Raw)
				if cctx.Err() != nil { // 对方已经不等了：不回
					return
				}
				send(id, result, fail)
			}(req.ID)
		default:
			send(req.ID, nil, map[string]any{"code": -32601, "message": "不支持"})
		}
	}
	return in.Err()
}

func isBrowserTool(name string) bool {
	for _, t := range browserTools {
		if t.Name == name {
			return true
		}
	}
	return false
}

func gateDecide(ctx context.Context, port int, token, task, run, dir, mode, tool string, input map[string]any, extra ...string) map[string]any {
	allow := map[string]any{"behavior": "allow", "updatedInput": orEmpty(input)}
	ok, _, msg := gateJudge(ctx, port, token, task, run, dir, mode, tool, input, extra...)
	if ok {
		return allow
	}
	return map[string]any{"behavior": "deny", "message": msg}
}

// 这一步能不能做：能做返回 true；asked 说明是问过她、她点了头的
func gateJudge(ctx context.Context, port int, token, task, run, dir, mode, tool string, input map[string]any, extra ...string) (ok, asked bool, msg string) {
	ask, deny := gateCheck(dir, mode, tool, input)
	if deny != "" { // 本来就不能做的直接拒，不先问
		return false, false, deny
	}
	if len(extra) > 0 && extra[0] != "" { // 读过邮件后的那一问，跟这一步本来要问的合成一次
		ask = strings.TrimSpace(extra[0] + "\n\n" + ask)
	}
	if ask == "" {
		return true, false, ""
	}
	if waitAnswer(ctx, port, token, task, run, ask) {
		return true, true, ""
	}
	return false, true, "用户没允许这一步。换一个只在任务文件夹里、不危险的办法，或者跳过这一步"
}

// 回手机问：后台登记一份待批准，这边隔几秒看一眼结果（最多等一天）；这边不等了就把那一份作废
func waitAnswer(ctx context.Context, port int, token, task, run, question string) bool {
	id, err := askRunning(port, token, "gate", map[string]string{"task": task, "run": run, "question": question})
	if err != nil {
		return false
	}
	return waitGate(ctx, port, token, id) == "approved"
}

func waitGate(ctx context.Context, port int, token, id string) string {
	end := time.Now().Add(24 * time.Hour)
	for {
		state, err := askRunning(port, token, "gate_state", map[string]string{"id": id})
		if err == nil && state != "pending" {
			return state
		}
		if time.Now().After(end) {
			break
		}
		select {
		case <-ctx.Done():
			askRunning(port, token, "gate_drop", map[string]string{"id": id})
			return "dropped"
		case <-time.After(3 * time.Second):
		}
	}
	askRunning(port, token, "gate_drop", map[string]string{"id": id})
	return "expired"
}

// Claude Code 用浏览器：交给开着的后台办；要问的先回手机问，批准了再办
func gateBrowse(ctx context.Context, port int, token, task, run, mode, tool string, args map[string]any) string {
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
		switch waitGate(ctx, port, token, id) {
		case "approved":
			body["approved"] = "1"
			if out, err = askRunning(port, token, "browser", body); err != nil {
				return "浏览器用不了：" + err.Error()
			}
			return out
		case "expired":
			return "等了太久用户没回"
		}
		return "用户没允许这一步"
	}
	return out
}

// Claude Code 每一步之前先跑这个（PreToolUse 钩子）：用户自己设置里「总是允许」的命令、读写，也照样过一遍「先问再做」
// 不用问的不表态（照它原来的规矩走，要问时还会来问 approve）；问过她、她点了头的直接放行，免得问两遍
func gateHook(port int, token, task, run, dir, mode string, r io.Reader, w io.Writer) {
	var in struct {
		Tool  string         `json:"tool_name"`
		Input map[string]any `json:"tool_input"`
	}
	say := func(decision, why string) {
		json.NewEncoder(w).Encode(map[string]any{"hookSpecificOutput": map[string]any{"hookEventName": "PreToolUse", "permissionDecision": decision, "permissionDecisionReason": why}})
	}
	if json.NewDecoder(io.LimitReader(r, 8<<20)).Decode(&in) != nil {
		say("deny", "看不懂这一步")
		return
	}
	switch in.Tool {
	case "Bash", "PowerShell", "Read", "Write", "Edit", "MultiEdit", "NotebookEdit", "NotebookRead", "Glob", "Grep", "LS", "WebFetch", "WebSearch", "ExitPlanMode":
	default:
		return // 我们自己的工具在里面检查；别的照它原来的规矩，要问时会来问 approve
	}
	extra := ""
	if was, _ := askRunning(port, token, "inboxed", map[string]string{"task": task}); was == "1" && mode != "bypass" {
		if what := afterInbox(in.Tool, in.Input); what != "" {
			extra = inboxAsk + what
		}
	}
	ok, asked, msg := gateJudge(context.Background(), port, token, task, run, dir, mode, in.Tool, orEmpty(in.Input), extra)
	switch {
	case !ok:
		say("deny", msg)
	case asked:
		say("allow", "用户在手机上允许了")
	}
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
