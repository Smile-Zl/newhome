package main

import (
	"context"
	"encoding/json"
	"errors"
	"net/url"
	"os"
	"path"
	"path/filepath"
	"strings"
	"time"
)

// ———— 干到哪一步：记成「做了什么、对着什么」，手机按界面语言写成一句。Text 里另存一句中文，给老版本的手机看 ————

func stepText(act, arg string) string {
	w := map[string]string{"web": "查看网页", "search": "联网搜索", "write": "写入文件", "read": "读取文件", "find": "查找文件", "run": "执行命令",
		"ask": "等你决定", "browse": "操作网页", "shot": "截图", "mail": "查看邮件", "calendar": "查看日历", "say": "收到补充", "tool": "使用工具"}[act]
	if w == "" {
		return arg
	}
	if arg == "" {
		return w
	}
	return w + "：" + arg
}

type stepFunc func(act, arg string)

func (h *Host) stepper(task, run string) stepFunc {
	return func(act, arg string) {
		arg = firstLine(arg, 120)
		h.st.Do(func(s *State) error {
			s.log(task, run, "step", firstLine(stepText(act, arg), 160))
			e := &s.Events[len(s.Events)-1]
			e.Act, e.Arg = act, arg
			return nil
		})
	}
}

// 网址太长：只留网站和最后一截
func shortURL(raw string) string {
	u, err := url.Parse(raw)
	if err != nil || u.Host == "" {
		return raw
	}
	return strings.TrimPrefix(u.Host, "www.")
}

// 路径只留文件名（两种斜杠都认）
func baseName(p string) string {
	p = strings.ReplaceAll(p, `\`, "/")
	if p == "" {
		return ""
	}
	return path.Base(p)
}

func describe(c toolCall) (act, arg string) {
	switch c.Name {
	case "read_web":
		return "web", shortURL(str(c.Args["url"]))
	case "write_file":
		return "write", str(c.Args["name"])
	case "run_command", "run_outside":
		return "run", firstLine(str(c.Args["command"]), 80)
	case "read_file":
		return "read", baseName(str(c.Args["path"]))
	case "ask_user":
		return "ask", str(c.Args["question"])
	case "browser_open":
		return "browse", shortURL(str(c.Args["url"]))
	case "browser_shot":
		return "shot", ""
	case "mail_search", "mail_read":
		return "mail", ""
	case "calendar_upcoming":
		return "calendar", ""
	}
	if strings.HasPrefix(c.Name, "browser_") {
		return "browse", ""
	}
	return "tool", c.Name
}

// 命令行程序吐出来的一行：做了哪几步、最后的话、用了多少、它自己的会话编号
type line struct {
	steps   [][2]string
	final   string
	tokens  int
	session string
	trouble string // 它自己说的没成的原因
}

// Claude Code 的一步
func claudeStep(name string, in map[string]any) (act, arg string) {
	switch name {
	case "Read":
		return "read", baseName(str(in["file_path"]))
	case "Write", "Edit", "MultiEdit":
		return "write", baseName(str(in["file_path"]))
	case "NotebookEdit":
		return "write", baseName(str(in["notebook_path"]))
	case "Bash", "PowerShell":
		return "run", firstLine(orDefault(str(in["description"]), str(in["command"])), 80)
	case "Glob", "Grep", "LS":
		return "find", str(in["pattern"])
	case "WebFetch":
		return "web", shortURL(str(in["url"]))
	case "WebSearch":
		return "search", str(in["query"])
	case "TodoWrite": // 它自己列的步骤：正在做的那一条
		for _, t := range asList(in["todos"]) {
			if t["status"] == "in_progress" {
				return "note", str(t["content"])
			}
		}
		return "", ""
	case "ToolSearch":
		return "", ""
	}
	if n := name[strings.LastIndex(name, "__")+1:]; strings.HasPrefix(name, "mcp__") {
		return describe(toolCall{Name: strings.TrimPrefix(n, "_"), Args: in})
	}
	return "tool", name
}

// Codex 的一项活：一次改几个文件的，一个文件一步
func codexSteps(item map[string]any) (all [][2]string) {
	if changes := asList(item["changes"]); str(item["type"]) == "file_change" && len(changes) > 1 {
		for _, c := range changes {
			all = append(all, [2]string{"write", baseName(str(c["path"]))})
		}
		return all
	}
	if act, arg := codexStep(item); act != "" {
		all = append(all, [2]string{act, arg})
	}
	return all
}

func codexStep(item map[string]any) (act, arg string) {
	switch str(item["type"]) {
	case "command_execution":
		c := str(item["command"])
		for _, mark := range []string{" -Command ", " -lc ", " -c "} { // 外面套的那层命令行不写
			if i := strings.Index(c, mark); i > 0 {
				c = strings.Trim(c[i+len(mark):], `"' `)
				break
			}
		}
		return "run", firstLine(c, 80)
	case "file_change":
		for _, c := range asList(item["changes"]) {
			return "write", baseName(str(c["path"]))
		}
		return "write", ""
	case "web_search":
		return "search", str(item["query"])
	case "mcp_tool_call":
		args, _ := item["arguments"].(map[string]any)
		return describe(toolCall{Name: str(item["tool"]), Args: args})
	case "todo_list":
		for _, t := range asList(item["items"]) {
			if done, _ := t["completed"].(bool); !done {
				return "note", str(t["text"])
			}
		}
	}
	return "", ""
}

// ———— 补一句：正干着就插进去，干完了就接着上次的往下做 ————

// 上一次说到哪。自己的 API：存整段来回；命令行的：存它自己的会话编号
type talk struct {
	Style   string           `json:"style"`
	Session string           `json:"session,omitempty"`
	Msgs    []map[string]any `json:"msgs,omitempty"`
	Old     []string         `json:"old,omitempty"` // 不再接着用、当时没删掉的会话（见 chatOpen）
}

const talkMost = 600 << 10 // 存着的来回最多多大：再大先把早先读到的网页、文件缩短，还大就只凭任务文件夹里的东西接着做

// 早先读到的内容（工具回的长文字）只留开头：说过的话、做过哪几步都在
func slim(msgs []map[string]any) []map[string]any {
	short := func(m map[string]any) map[string]any {
		text, ok := m["content"].(string)
		r := []rune(text)
		if !ok || len(r) < 600 {
			return m
		}
		one := map[string]any{}
		for k, v := range m {
			one[k] = v
		}
		one["content"] = string(r[:400]) + "\n…（后面省略，要用再读一次）"
		return one
	}
	out := make([]map[string]any, len(msgs))
	for i, m := range msgs {
		out[i] = m
		if m["role"] == "tool" {
			out[i] = short(m)
		} else if parts := asList(m["content"]); m["role"] == "user" && len(parts) > 0 {
			var all []map[string]any
			for _, p := range parts {
				if p["type"] == "tool_result" {
					p = short(p)
				}
				all = append(all, p)
			}
			out[i] = map[string]any{"role": "user", "content": all}
		}
	}
	return out
}

func (h *Host) talkPath(task string) string {
	return filepath.Join(h.st.Dir(), "talk", filepath.Base(task)+".json")
}

func (h *Host) loadTalk(task, style string) talk {
	var t talk
	b, err := os.ReadFile(h.talkPath(task))
	if err != nil || json.Unmarshal(b, &t) != nil || t.Style != style { // 换了一种干活方式：以前的来回它看不懂
		return talk{Style: style}
	}
	return t
}

func (h *Host) saveTalk(task string, t talk) {
	dir := filepath.Dir(h.talkPath(task))
	b, err := json.Marshal(t)
	if err == nil && len(b) > talkMost {
		var back talk // 转一圈，两家的写法读出来就是一种样子
		json.Unmarshal(b, &back)
		t.Msgs = slim(back.Msgs)
		b, err = json.Marshal(t)
	}
	if err != nil || len(b) > talkMost || os.MkdirAll(dir, 0o700) != nil {
		os.Remove(h.talkPath(task))
		return
	}
	tmp := h.talkPath(task) + ".tmp" // 写完再换上：写到一半断电，原来那份还在
	if os.WriteFile(tmp, b, 0o600) != nil || os.Rename(tmp, h.talkPath(task)) != nil {
		os.Remove(tmp)
	}
	old, _ := os.ReadDir(dir) // 两个月没动过的不再留
	for _, e := range old {
		if i, err := e.Info(); err == nil && time.Since(i.ModTime()) > 60*24*time.Hour {
			os.Remove(filepath.Join(dir, e.Name()))
		}
	}
}

func (h *Host) noted(task string) (some bool) {
	h.st.Read(func(s *State) {
		for _, t := range s.Tasks {
			some = some || t.ID == task && len(t.Notes) > 0
		}
	})
	return
}

// 拿走还没给它看的补充，几句并成一段
func (h *Host) takeNotes(ctx context.Context, task string) string {
	if ctx.Err() != nil || !h.noted(task) { // 已经叫停的不拿：停了以后补的话是给下一回的。每走一步都来看一眼：没有就不写盘
		return ""
	}
	var said []string
	err := h.st.Do(func(s *State) error {
		for i := range s.Tasks {
			if s.Tasks[i].ID == task {
				said, s.Tasks[i].Notes = s.Tasks[i].Notes, nil
			}
		}
		return nil
	})
	if err != nil { // 没存上就还算没看：不然下回又给它看一遍
		return ""
	}
	return strings.Join(said, "\n\n")
}

// 手机上补一句。now：正干着，它下一步就看得到（asking：正停着等点头，点完才看得到）；不然马上接着上次的再干一回，last 是上一回的编号。
// fresh：另开了一回（手机上另摆一张卡），run 是上一回最后的样子；还排着没开始、等明天额度的，不算另开
func (h *Host) Say(phone, task, text string) (map[string]any, error) {
	text = strings.TrimSpace(text)
	if text == "" {
		return nil, errors.New("没写要补充什么")
	}
	if len([]rune(text)) > 8000 {
		return nil, errors.New("补充的内容太长了")
	}
	out := map[string]any{"now": false, "last": "", "asking": false, "fresh": true}
	err := h.st.Do(func(s *State) error {
		for i := range s.Tasks {
			t := &s.Tasks[i]
			if t.ID != task || t.Phone != phone {
				continue
			}
			if t.Talk == wiped {
				return errors.New("这段对话已经从电脑上删掉了，重新交代一个")
			}
			if t.Watch != nil {
				return errors.New("盯网页的任务不能补充，停掉以后重新交代")
			}
			if t.State != "active" && (t.Schedule.Kind == "daily" || t.Schedule.Kind == "weekly") {
				return errors.New("这个任务已经停止了，重新交代一个")
			}
			if len(t.Notes) >= 20 {
				return errors.New("还有好几句没看，等它做完再说")
			}
			t.Notes = append(t.Notes, text)
			if t.Words = append(t.Words, Word{At: time.Now(), Text: text}); len(t.Words) > 80 {
				t.Words = append([]Word{t.Words[0]}, t.Words[len(t.Words)-79:]...)
			}
			if r := latest(s.Runs, task); r != nil {
				out["last"] = r.ID
				asking := r.State == "waiting" && r.Wait != "quota"
				out["now"] = t.State == "active" && (r.State == "running" || asking) // 刚停掉、手上那步还没收完的：算新的一回，等它收完就开
				out["asking"] = t.State == "active" && asking
			}
			r := latest(s.Runs, task)
			queued := t.State == "active" && (t.Schedule.Kind != "daily" && t.Schedule.Kind != "weekly" || r != nil && r.State == "waiting" && r.Wait == "quota")
			if out["now"] == true || queued {
				out["fresh"] = false
			} else {
				if r != nil {
					out["run"] = *r
				}
				t.State, t.NextAt = "active", time.Now()
			}
			return nil
		}
		return errors.New("没有这个任务")
	})
	if err != nil {
		return nil, err
	}
	h.poke()
	return out, nil
}

func latest(runs []Run, task string) *Run {
	var best *Run
	for i := range runs {
		if runs[i].Task == task && (best == nil || !runs[i].Started.Before(best.Started)) {
			best = &runs[i]
		}
	}
	return best
}

// ———— 看一眼：聊天里那张卡要的，只取这几个任务的 ————

func (h *Host) Look(phone string, ids []string) map[string]any {
	tasks := []map[string]any{}
	h.st.Read(func(s *State) {
		for _, t := range s.Tasks {
			if t.Phone != phone || !has(ids, t.ID) || len(tasks) >= 40 {
				continue
			}
			one := map[string]any{"id": t.ID, "title": t.Title, "state": t.State, "mode": t.Mode, "schedule": t.Schedule, "next_at": t.NextAt, "notes": len(t.Notes)}
			if t.Watch != nil {
				w := *t.Watch
				one["watch"] = w
			}
			for _, p := range s.Providers {
				if p.ID == t.Provider {
					one["provider"] = map[string]string{"style": p.Style, "model": p.Model}
				}
			}
			steps, asks := []map[string]any{}, []Approval{}
			if r := latest(s.Runs, t.ID); r != nil {
				one["run"] = *r
				for _, e := range s.Events {
					if e.Run == r.ID && e.Kind == "step" {
						steps = append(steps, map[string]any{"act": orDefault(e.Act, "note"), "arg": map[bool]string{true: e.Text, false: e.Arg}[e.Act == ""], "at": e.At})
					}
				}
				if len(steps) > 120 {
					steps = steps[len(steps)-120:]
				}
			}
			for _, a := range s.Approvals {
				if a.Task == t.ID && a.State == "pending" && time.Now().Before(a.Expires) {
					asks = append(asks, a)
				}
			}
			one["steps"], one["approvals"] = steps, asks
			tasks = append(tasks, one)
		}
	})
	return map[string]any{"tasks": tasks}
}

func has(all []string, one string) bool {
	for _, x := range all {
		if x == one {
			return true
		}
	}
	return false
}
