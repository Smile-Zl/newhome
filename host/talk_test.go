package main

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

// 假 AI：每一回照 turns 里的下一条答，收到的来回原样留着
type fakeAI struct {
	got   chan []any
	turns []func() map[string]any
}

func write(name, body string) map[string]any {
	a, _ := json.Marshal(map[string]string{"name": name, "content": body})
	return map[string]any{"role": "assistant", "content": "", "tool_calls": []any{map[string]any{"id": "c" + name, "type": "function", "function": map[string]any{"name": "write_file", "arguments": string(a)}}}}
}

func says(s string) map[string]any { return map[string]any{"role": "assistant", "content": s} }

func (f *fakeAI) serve(t *testing.T) string {
	n := 0
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var req map[string]any
		json.NewDecoder(r.Body).Decode(&req)
		f.got <- req["messages"].([]any)
		i := min(n, len(f.turns)-1)
		n++
		json.NewEncoder(w).Encode(map[string]any{"choices": []any{map[string]any{"message": f.turns[i]()}}, "usage": map[string]any{"total_tokens": 10}})
	}))
	t.Cleanup(srv.Close)
	return srv.URL
}

func lastSaid(msgs []any) string {
	m := msgs[len(msgs)-1].(map[string]any)
	return m["role"].(string) + "：" + str(m["content"])
}

func waitRun(t *testing.T, h *Host, id, state string, runs int) map[string]any {
	t.Helper()
	for range 200 {
		one := h.Look("p", []string{id})["tasks"].([]map[string]any)[0]
		var n int
		h.st.Read(func(s *State) {
			for _, r := range s.Runs {
				if r.Task == id {
					n++
				}
			}
		})
		if r, ok := one["run"].(Run); ok && r.State == state && n == runs {
			return one
		}
		time.Sleep(25 * time.Millisecond)
	}
	t.Fatalf("没等到第 %d 回 %s", runs, state)
	return nil
}

func TestSayWhileWorkingAndAfter(t *testing.T) {
	hold := make(chan bool)
	ai := &fakeAI{got: make(chan []any, 20), turns: []func() map[string]any{
		func() map[string]any { <-hold; return write("周报.md", "一") },
		func() map[string]any { return says("写好了，也加了表格") },
		func() map[string]any { return write("周报.md", "短一点") },
		func() map[string]any { return says("改短了") },
	}}
	h, _ := setup(t)
	if err := h.SetProvider(Provider{ID: "a", Style: "openai", Base: ai.serve(t), Key: "k", Model: "deepseek-chat"}); err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go h.loop(ctx)
	task, err := h.AddTask("p", Task{Title: "周报", Prompt: "写周报", Provider: "a"})
	if err != nil {
		t.Fatal(err)
	}
	if task.MaxTurns < 20 || task.MaxTok < 100_000 {
		t.Fatal("一件正经活不止八步：", task.MaxTurns, task.MaxTok)
	}
	<-ai.got // 它正在想第一步
	// 正干着补一句：不另开一回，下一步就看得到
	r, err := h.Say("p", task.ID, "再加一张表格")
	if err != nil || r["now"] != true || r["fresh"] != false {
		t.Fatal("正干着补的话该马上算数：", r, err)
	}
	close(hold)
	if s := lastSaid(<-ai.got); s != "user：再加一张表格" {
		t.Fatal("没看到补的话：", s)
	}
	one := waitRun(t, h, task.ID, "done", 1)
	run := one["run"].(Run)
	if run.Summary != "写好了，也加了表格" || len(run.Files) != 1 {
		t.Fatal(run)
	}
	var acts []string
	for _, s := range one["steps"].([]map[string]any) {
		acts = append(acts, str(s["act"])+" "+str(s["arg"]))
	}
	if strings.Join(acts, "|") != "write 周报.md|say 再加一张表格" {
		t.Fatal("步骤没记对：", acts)
	}
	if one["provider"].(map[string]string)["model"] != "deepseek-chat" || one["state"] != "ended" {
		t.Fatal(one)
	}
	// 做完了再补一句：接着上次的来回再干一回
	r, err = h.Say("p", task.ID, "改短一点")
	if err != nil || r["now"] != false || r["last"] != run.ID || r["fresh"] != true || r["run"].(Run).Summary != run.Summary {
		t.Fatal(r, err)
	}
	msgs := <-ai.got
	all, _ := json.Marshal(msgs)
	if lastSaid(msgs) != "user：改短一点" || !strings.Contains(string(all), "写周报") || !strings.Contains(string(all), "再加一张表格") || !strings.Contains(string(all), "写好了，也加了表格") {
		t.Fatal("没接上上次的：", string(all))
	}
	two := waitRun(t, h, task.ID, "done", 2)
	if two["run"].(Run).Summary != "改短了" || two["state"] != "ended" {
		t.Fatal(two)
	}
	if _, err := h.Say("别人", task.ID, "删掉"); err == nil {
		t.Fatal("别的手机不能插话")
	}
	if n := len(h.Look("别人", []string{task.ID})["tasks"].([]map[string]any)); n != 0 {
		t.Fatal("别的手机看得到")
	}
}

// 每天跑的：定时那回从头来，不把上一天的来回越带越长
func TestDailyStartsFresh(t *testing.T) {
	ai := &fakeAI{got: make(chan []any, 9), turns: []func() map[string]any{func() map[string]any { return says("今天的") }}}
	h, _ := setup(t)
	h.SetProvider(Provider{ID: "a", Style: "openai", Base: ai.serve(t), Key: "k", Model: "m"})
	task, err := h.AddTask("p", Task{Title: "早报", Prompt: "写早报", Provider: "a", Schedule: Schedule{Kind: "daily", Hour: 9}})
	if err != nil {
		t.Fatal(err)
	}
	for range 2 {
		h.runOnce(context.Background(), task)
		if got := <-ai.got; len(got) != 2 { // 开头那段和这回的要求
			t.Fatal("带上了上一天的：", len(got))
		}
	}
	if _, err := h.Say("p", task.ID, "短一点"); err != nil {
		t.Fatal(err)
	}
	h.runOnce(context.Background(), task)
	if got := <-ai.got; lastSaid(got) != "user：短一点" || len(got) != 4 {
		t.Fatal("补的话没接着上一回：", len(got), lastSaid(got))
	}
	h.Cancel("p", task.ID)
	if _, err := h.Say("p", task.ID, "再来"); err == nil {
		t.Fatal("停掉的每日任务不该被一句话又开起来")
	}
}

func TestReadCLILines(t *testing.T) {
	l := claudeLine(map[string]any{"type": "assistant", "session_id": "s1", "message": map[string]any{"content": []any{
		map[string]any{"type": "tool_use", "name": "Read", "input": map[string]any{"file_path": `C:\work\周报.md`}},
		map[string]any{"type": "tool_use", "name": "TodoWrite", "input": map[string]any{"todos": []any{map[string]any{"content": "收集", "status": "completed"}, map[string]any{"content": "按主题归类", "status": "in_progress"}}}},
		map[string]any{"type": "tool_use", "name": "WebFetch", "input": map[string]any{"url": "https://www.example.com/a/b?c=1"}},
	}}})
	if l.session != "s1" || len(l.steps) != 3 || l.steps[0] != [2]string{"read", "周报.md"} || l.steps[1] != [2]string{"note", "按主题归类"} || l.steps[2] != [2]string{"web", "example.com"} {
		t.Fatal(l)
	}
	read := codexReader()
	if read(map[string]any{"type": "thread.started", "thread_id": "t1"}).session != "t1" {
		t.Fatal("没认出会话编号")
	}
	item := map[string]any{"id": "1", "type": "command_execution", "command": `"C:\Windows\powershell.exe" -Command 'Get-ChildItem'`}
	one := read(map[string]any{"type": "item.started", "item": item})
	two := read(map[string]any{"type": "item.completed", "item": item})
	if len(one.steps) != 1 || one.steps[0] != [2]string{"run", "Get-ChildItem"} || len(two.steps) != 0 {
		t.Fatal("同一项活记了两次，或者没认对：", one, two)
	}
	if l := read(map[string]any{"type": "item.completed", "item": map[string]any{"id": "9", "type": "agent_message", "text": "先看看文件夹\n", "phase": "commentary"}}); len(l.steps) != 1 || l.steps[0] != [2]string{"note", "先看看文件夹"} {
		t.Fatal("边干边说的那句没当成一步：", l)
	}
	if n := read(map[string]any{"type": "turn.completed", "usage": map[string]any{"input_tokens": 32000.0, "cached_input_tokens": 30000.0, "output_tokens": 100.0}}).tokens; n != 2100 {
		t.Fatal("用量算多了：", n)
	}
	todo := func(first bool) map[string]any {
		return map[string]any{"type": "item.updated", "item": map[string]any{"id": "2", "type": "todo_list", "items": []any{map[string]any{"text": "看资料", "completed": first}, map[string]any{"text": "写文档", "completed": false}}}}
	}
	if a, b, c := read(todo(false)), read(todo(true)), read(todo(true)); len(a.steps) != 1 || b.steps[0][1] != "写文档" || len(c.steps) != 0 {
		t.Fatal(a, b, c)
	}
	if read(map[string]any{"type": "item.completed", "item": map[string]any{"id": "3", "type": "agent_message", "text": "好了"}}).final != "好了" {
		t.Fatal("没认出最后的话")
	}
}

// 停掉以后马上又补一句：手上那步收完就接着开，不丢
func TestSayRightAfterStop(t *testing.T) {
	hold := make(chan bool)
	ai := &fakeAI{got: make(chan []any, 20), turns: []func() map[string]any{
		func() map[string]any { <-hold; return says("一") },
		func() map[string]any { return says("二") },
	}}
	h, _ := setup(t)
	h.SetProvider(Provider{ID: "a", Style: "openai", Base: ai.serve(t), Key: "k", Model: "m"})
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go h.loop(ctx)
	task, _ := h.AddTask("p", Task{Title: "周报", Prompt: "写周报", Provider: "a"})
	<-ai.got
	if err := h.Cancel("p", task.ID); err != nil {
		t.Fatal(err)
	}
	r, err := h.Say("p", task.ID, "还是要的，写短点")
	if err != nil || r["now"] != false {
		t.Fatal("停了以后补的话算新的一回：", r, err)
	}
	close(hold)
	if s := lastSaid(<-ai.got); !strings.Contains(s, "写短点") {
		t.Fatal(s)
	}
	one := waitRun(t, h, task.ID, "done", 2)
	if one["run"].(Run).Summary != "二" {
		t.Fatal(one)
	}
}

// 刚认领、还没开始记的那一瞬间又补一句：不能跑成两份
func TestClaimedOnce(t *testing.T) {
	h, _ := setup(t)
	h.SetProvider(Provider{ID: "a", Style: "codex"})
	task, _ := h.AddTask("p", Task{Title: "一", Prompt: "一", Provider: "a"})
	h.mu.Lock()
	h.running[task.ID+".x"] = func() {}
	h.mu.Unlock()
	h.runDue(context.Background())
	h.st.Read(func(s *State) {
		if len(s.Runs) != 0 || s.Tasks[0].NextAt.Equal(claimed) {
			t.Fatal("已经有一份在跑，又认领了一次")
		}
	})
}

// 跑到一半电脑重启：每天的那种排到下一次，不能再也不跑
func TestRestartMidRun(t *testing.T) {
	st, _ := Open(t.TempDir())
	st.Do(func(s *State) error {
		s.Tasks = []Task{{ID: "d", State: "active", Schedule: Schedule{Kind: "daily", Hour: 9, TZ: "Asia/Shanghai"}, NextAt: claimed}, {ID: "o", State: "active", Schedule: Schedule{Kind: "once"}, NextAt: claimed}}
		return nil
	})
	back, err := Open(st.dir)
	if err != nil || back.Recover() != nil {
		t.Fatal(err)
	}
	back.Read(func(s *State) {
		if s.Tasks[0].State != "active" || time.Until(s.Tasks[0].NextAt) > 25*time.Hour {
			t.Fatal("每天的那种卡住了：", s.Tasks[0].NextAt)
		}
		if s.Tasks[1].State != "ended" || len(s.Runs) != 1 || s.Runs[0].State != "interrupted" || s.Runs[0].Task != "o" {
			t.Fatal("只做一次的该算中断：", s.Tasks[1])
		}
	})
}

// 来回太长：缩短早先读到的内容，话和步骤都留着；读得回来
func TestLongTalkSlims(t *testing.T) {
	h, _ := setup(t)
	long := strings.Repeat("网页上的字", 30_000)
	h.saveTalk("t", talk{Style: "openai", Msgs: []map[string]any{{"role": "user", "content": "查资料"}, {"role": "tool", "tool_call_id": "1", "content": long}, {"role": "tool", "tool_call_id": "2", "content": long}, {"role": "assistant", "content": "查好了"}}})
	got := h.loadTalk("t", "openai").Msgs
	if len(got) != 4 || got[1]["tool_call_id"] != "1" || len(str(got[1]["content"])) > 5000 || got[3]["content"] != "查好了" {
		t.Fatal("没缩好：", len(got))
	}
	h.saveTalk("t", talk{Style: "anthropic", Msgs: []map[string]any{{"role": "user", "content": []map[string]any{{"type": "tool_result", "tool_use_id": "1", "content": long + long}}}, {"role": "assistant", "content": "好"}}})
	got = h.loadTalk("t", "anthropic").Msgs
	if len(got) != 2 || len(str(asList(got[0]["content"])[0]["content"])) > 5000 {
		t.Fatal("另一家的写法没缩好：", len(got))
	}
}

func TestCodexManyFiles(t *testing.T) {
	read := codexReader()
	l := read(map[string]any{"type": "item.completed", "item": map[string]any{"id": "1", "type": "file_change", "changes": []any{map[string]any{"path": `C:\a\一.md`}, map[string]any{"path": "二.md"}}}})
	if len(l.steps) != 2 || l.steps[0] != [2]string{"write", "一.md"} || l.steps[1][1] != "二.md" {
		t.Fatal(l.steps)
	}
	l = read(map[string]any{"type": "item.started", "item": map[string]any{"id": "2", "type": "mcp_tool_call", "tool": "browser_open", "arguments": map[string]any{"url": "https://www.example.com/a"}}})
	if len(l.steps) != 1 || l.steps[0] != [2]string{"browse", "example.com"} {
		t.Fatal(l.steps)
	}
}

// 还排着没开始的又补一句：还是这一回，不另开
func TestSayWhileQueued(t *testing.T) {
	h, _ := setup(t)
	h.SetProvider(Provider{ID: "a", Style: "codex"})
	task, _ := h.AddTask("p", Task{Title: "一", Prompt: "一", Provider: "a"})
	r, err := h.Say("p", task.ID, "再加一样")
	if err != nil || r["fresh"] != false || r["now"] != false {
		t.Fatal(r, err)
	}
}

// 等明天额度的时候补一句：还是那一回，不另开、不提前
func TestSayWhileOutOfBudget(t *testing.T) {
	h, _ := setup(t)
	h.SetProvider(Provider{ID: "a", Style: "codex"})
	task, _ := h.AddTask("p", Task{Title: "晨报", Prompt: "写晨报", Provider: "a", Schedule: Schedule{Kind: "daily", Hour: 9, TZ: "Asia/Shanghai"}})
	later := time.Now().Add(5 * time.Hour)
	h.st.Do(func(s *State) error {
		s.Tasks[0].NextAt = later
		s.Runs = append(s.Runs, Run{ID: task.ID + ".1", Task: task.ID, State: "waiting", Wait: "quota", Started: time.Now()})
		return nil
	})
	r, err := h.Say("p", task.ID, "短一点")
	if err != nil || r["fresh"] != false {
		t.Fatal(r, err)
	}
	h.st.Read(func(s *State) {
		if !s.Tasks[0].NextAt.Equal(later) || len(s.Tasks[0].Notes) != 1 {
			t.Fatal("不该提前跑：", s.Tasks[0].NextAt)
		}
	})
}

// 刚认领就停掉、又马上补一句：旧的那一回不拿走这句话
func TestStoppedRunLeavesNote(t *testing.T) {
	h, _ := setup(t)
	h.SetProvider(Provider{ID: "a", Style: "codex"})
	task, _ := h.AddTask("p", Task{Title: "一", Prompt: "一", Provider: "a"})
	h.Cancel("p", task.ID)
	h.Say("p", task.ID, "还是要")
	ctx, stop := context.WithCancel(context.Background())
	stop()
	h.runTask(ctx, stop, task, task.ID+".x")
	h.st.Read(func(s *State) {
		if s.Tasks[0].State != "active" || len(s.Tasks[0].Notes) != 1 || len(s.Runs) != 0 {
			t.Fatal(s.Tasks[0], s.Runs)
		}
	})
}

// 它报的错：剥出里面那句人话
func TestCodexTrouble(t *testing.T) {
	r := codexReader()
	var m map[string]any
	json.Unmarshal([]byte(`{"type":"turn.failed","error":{"message":"{\"type\":\"error\",\"status\":400,\"error\":{\"message\":\"The 'x' model is not supported\"}}"}}`), &m)
	if got := r(m).trouble; got != "The 'x' model is not supported" {
		t.Errorf("%q", got)
	}
	if got := innerError("平常一句"); got != "平常一句" {
		t.Error(got)
	}
}
