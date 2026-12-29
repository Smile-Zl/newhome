package main

import (
	"context"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"
	"time"
)

const chatA, chatB = "11111111-1111-4111-8111-111111111111", "22222222-2222-4222-8222-222222222222"

func sheet(id, hash string, said ...string) Chat {
	c := Chat{ID: id, Title: "周末去哪儿", Who: "DeepSeek", Hash: hash, At: time.Now().Add(-time.Hour)}
	for i, s := range said {
		c.Lines = append(c.Lines, ChatLine{ID: id[:8] + "-L" + string(rune('0'+i)), Mine: i%2 == 0, Text: s, At: c.At.Add(time.Duration(i) * time.Minute)})
	}
	return c
}

func chatHost(t *testing.T, turns ...func() map[string]any) (*Host, *fakeAI) {
	ai := &fakeAI{got: make(chan []any, 20), turns: turns}
	h := isleHost(t, ai)
	h.st.Do(func(s *State) error {
		for _, p := range []string{"p", "q"} {
			if !slices.ContainsFunc(s.Phones, func(x Phone) bool { return x.ID == p }) {
				s.Phones = append(s.Phones, Phone{ID: p, Name: "手机" + p})
			}
		}
		return nil
	})
	ctx, stop := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { h.loop(ctx); close(done) }()
	t.Cleanup(func() { stop(); <-done })
	return h, ai
}

// 手机来对一遍（第一次开着）。回：电脑上有哪几段、各是哪一版；电脑上新说的几句
func fresh(t *testing.T, h *Host, q ChatSync) (map[string]string, []map[string]any) {
	t.Helper()
	q.On, q.Epoch = true, max(q.Epoch, 1)
	r, err := h.ChatsSync("p", q)
	if err != nil {
		t.Fatal(err)
	}
	held := map[string]string{}
	for _, x := range r["held"].([][2]string) {
		held[x[0]] = x[1]
	}
	return held, r["lines"].([]map[string]any)
}

func give(t *testing.T, h *Host, chats ...Chat) {
	t.Helper()
	fresh(t, h, ChatSync{})
	if err := h.ChatsPut("p", 1, chats); err != nil {
		t.Fatal(err)
	}
}

func waitLines(t *testing.T, h *Host, n int) []map[string]any {
	t.Helper()
	for range 300 {
		if _, l := fresh(t, h, ChatSync{}); len(l) >= n {
			return l
		}
		time.Sleep(25 * time.Millisecond)
	}
	t.Fatal("没等到答完")
	return nil
}

// 手机收进去以后的那份新抄本
func merged(t *testing.T, base Chat, hash string, lines []map[string]any) (Chat, []string) {
	t.Helper()
	var ids []string
	base.Hash = hash
	for _, x := range lines {
		at, err := time.Parse(time.RFC3339, x["at"].(string))
		if err != nil {
			t.Fatal(err)
		}
		ids = append(ids, x["id"].(string))
		base.Lines = append(base.Lines, ChatLine{ID: x["id"].(string), Mine: x["mine"].(bool), Text: x["text"].(string), At: at})
	}
	return base, ids
}

func (h *Host) peekChat(id string) (c Chat) { // 拿一份拷贝看
	h.chats.mu.Lock()
	defer h.chats.mu.Unlock()
	h.chats.load()
	if x := h.chats.all[chatKey("p", id)]; x != nil {
		c = *x
		c.Added, c.Lines = slices.Clone(x.Added), slices.Clone(x.Lines)
	}
	return
}

var keyA, keyB = chatKey("p", chatA), chatKey("p", chatB)

func answers(s ...string) (out []func() map[string]any) {
	for _, x := range s {
		out = append(out, func() map[string]any { return says(x) })
	}
	return
}

// 从头到尾走一圈：手机送来 → 电脑上接着说 → 手机收走 → 再说一句还接得上
func TestChatRoundTrip(t *testing.T) {
	h, ai := chatHost(t, answers("去海边", "带伞", "好的")...)
	base := sheet(chatA, "h1", "周末想出去", "想去哪种地方？")
	give(t, h, base)
	if held, _ := fresh(t, h, ChatSync{}); held[chatA] != "h1" || len(held) != 1 {
		t.Fatal("该说有哪几段、哪一版", held)
	}
	if err := h.ChatSay(keyA, "看水的", "m", "k1"); err != nil {
		t.Fatal(err)
	}
	if err := h.ChatSay(keyA, "看水的", "m", "k1"); err != nil || len(h.peekChat(chatA).Added) > 2 {
		t.Fatal("同一次发送重来一遍，不该多一句", err)
	}
	if s := lastSaid(<-ai.got); !strings.Contains(s, "用户：周末想出去") || !strings.Contains(s, "DeepSeek：想去哪种地方？") || !strings.HasSuffix(s, "看水的") {
		t.Fatal("前情没带上：", s)
	}
	l := waitLines(t, h, 2)
	if len(l) != 2 || l[0]["mine"] != true || l[0]["text"] != "看水的" || l[0]["after"] != base.Lines[1].ID || l[1]["text"] != "去海边" || l[1]["after"] != l[0]["id"] || l[1]["by"] == "" {
		t.Fatalf("%+v", l)
	}
	if len(h.List("p", 0)["tasks"].([]Task)) != 0 {
		t.Error("接着聊天说的，不该列进手机的任务")
	}
	h.st.Read(func(s *State) {
		if strings.Contains(s.Tasks[0].Prompt, "周末想出去") {
			t.Error("前情不该写进存档")
		}
	})
	// 又说一句：接着原来那件，不从头给
	h.ChatSay(keyA, "会下雨吗", "m", "k2")
	if m := <-ai.got; len(m) < 4 || strings.Contains(lastSaid(m), "前情") {
		t.Error("该接着原来那件说", lastSaid(m))
	}
	l = waitLines(t, h, 4)
	h.st.Read(func(s *State) {
		if len(s.Tasks) != 1 || len(s.Runs) != 2 {
			t.Errorf("一回一条记录：%+v", s.Runs)
		}
	})
	// 手机收下了：说一声收下、送来新的整段，这边才扔
	s, ids := merged(t, base, "h2", l)
	if _, again := fresh(t, h, ChatSync{Got: ids}); len(again) != 0 {
		t.Error("收下的不该再给")
	}
	if n := len(h.peekChat(chatA).Added); n != 4 {
		t.Error("新抄本没来以前不能扔，剩", n)
	}
	give(t, h, s)
	c := h.peekChat(chatA)
	if len(c.Added) != 0 || len(c.Lines) != 6 || c.Lines[5].By == "" || c.Lines[5].Run == "" {
		t.Errorf("收稳了就该放手，谁答的要留着：%+v", c)
	}
	if !slices.Equal(c.Seen, c.trail()) {
		t.Error("手机只是收了进去，不算聊了新的")
	}
	// 手机上又聊了：从头给一遍，带上新的
	s.Hash = "h3"
	s.Lines = append(s.Lines, ChatLine{ID: "new", Mine: true, Text: "改成周日", At: time.Now()})
	give(t, h, s)
	h.ChatSay(keyA, "那周日呢", "m", "k3")
	if x := lastSaid(<-ai.got); !strings.Contains(x, "用户：改成周日") || !strings.Contains(x, "：带伞") {
		t.Error("手机上新聊的没带上：", x)
	}
}

// 手机这回没提到的不算删了；明说不要的、关了开关的，一句不留；晚到的旧请求不认
func TestChatGoneIsGone(t *testing.T) {
	h, _ := chatHost(t, answers("好")...)
	give(t, h, sheet(chatA, "h", "一"), sheet(chatB, "h", "二"))
	h.ChatSay(keyA, "在吗", "m", "")
	waitLines(t, h, 2)
	if _, l := fresh(t, h, ChatSync{}); len(l) != 2 || h.peekChat(chatA).ID == "" {
		t.Fatal("只是没提到，电脑上说的不能丢", l)
	}
	if _, l := fresh(t, h, ChatSync{Gone: []string{chatA}}); len(l) != 0 {
		t.Error("那段在手机上删了，电脑上说的不能又冒出来", l)
	}
	if err := h.ChatSay(keyA, "还在吗", "m", ""); err == nil {
		t.Error("没有的那段不能接着聊")
	}
	// 另一台手机恢复过同一份备份：各归各的
	if _, err := h.ChatsSync("q", ChatSync{On: true, Epoch: 1}); err != nil {
		t.Fatal(err)
	}
	if err := h.ChatsPut("q", 1, []Chat{sheet(chatB, "x", "别人的")}); err != nil || h.peekChat(chatB).Lines[0].Text != "二" {
		t.Error("别的手机动了这台的", err)
	}
	h.ChatSay(keyB, "一句悄悄话", "m", "")
	waitLines(t, h, 2)
	if _, err := h.ChatsSync("p", ChatSync{On: false, Epoch: 2}); err != nil {
		t.Fatal(err)
	}
	settled(t, h, 0)
	if err := h.ChatsPut("p", 1, []Chat{sheet(chatB, "h", "晚到的")}); err == nil {
		t.Error("关了以后晚到的不该收")
	}
	if _, err := h.ChatsSync("p", ChatSync{On: true, Epoch: 1}); err == nil {
		t.Error("关了以后晚到的不该认")
	}
	raw, _ := os.ReadFile(filepath.Join(h.st.Dir(), "state.json"))
	for _, s := range []string{"悄悄话", "在吗"} {
		if strings.Contains(string(raw), s) {
			t.Error("关掉了，存档里还留着：", s)
		}
	}
	if all, _ := os.ReadDir(filepath.Join(h.st.Dir(), "talk")); len(all) != 0 {
		t.Error("跟 AI 的来回还留着", all)
	}
	if all, _ := os.ReadDir(filepath.Join(h.st.Dir(), "chats")); len(all) != 1 { // 只剩另一台手机的
		t.Error("关掉了还剩", all)
	}
	if _, err := h.ChatsSync("p", ChatSync{On: true, Epoch: 3}); err != nil {
		t.Error("重新打开该认", err)
	}
	h.Admin("revoke", map[string]string{"id": "q"})
	if all, _ := os.ReadDir(filepath.Join(h.st.Dir(), "chats")); len(all) != 0 {
		t.Error("移除的手机还留着对话", all)
	}
	if err := h.ChatsPut("q", 1, []Chat{sheet(chatB, "x", "晚到的")}); err == nil {
		t.Error("移除以后晚到的不该收")
	}
}

// 等到该抹的都抹完，只剩 n 件接着聊的
func settled(t *testing.T, h *Host, n int) {
	t.Helper()
	left := 0
	for range 200 {
		h.chatsSweep()
		h.st.Read(func(s *State) { left = len(s.Tasks) })
		if left == n {
			return
		}
		time.Sleep(25 * time.Millisecond)
	}
	t.Fatal("没抹干净，还剩", left)
}

// 关到一半又打开：旧的那几件照样抹，新聊的不受连累
func TestChatWipeSparesNew(t *testing.T) {
	h, _ := chatHost(t, answers("好")...)
	give(t, h, sheet(chatA, "h", "一"))
	h.ChatSay(keyA, "旧的", "m", "")
	waitLines(t, h, 2)
	h.wiping.Lock()
	h.ChatsSync("p", ChatSync{On: false, Epoch: 2})
	h.ChatsSync("p", ChatSync{On: true, Epoch: 3})
	if err := h.ChatsPut("p", 3, []Chat{sheet(chatA, "h", "一")}); err != nil {
		t.Fatal(err)
	}
	if err := h.ChatSay(keyA, "新的", "m", ""); err != nil {
		t.Fatal(err)
	}
	h.wiping.Unlock()
	settled(t, h, 1)
	for range 300 {
		if _, l := fresh(t, h, ChatSync{Epoch: 3}); len(l) == 2 {
			h.st.Read(func(s *State) {
				if l[1]["text"] != "好" || s.Tasks[0].Prompt != "新的" {
					t.Errorf("%+v %+v", l, s.Tasks)
				}
			})
			return
		}
		time.Sleep(25 * time.Millisecond)
	}
	t.Fatal("新的没答完")
}

// 交过文件的：话抹掉，文件留着，手机上那张卡还点得开；不再往那件上接
func TestChatWipeKeepsFiles(t *testing.T) {
	h, _ := chatHost(t, answers("好")...)
	give(t, h, sheet(chatA, "h", "一"))
	h.ChatSay(keyA, "写份周报", "m", "")
	l := waitLines(t, h, 2)
	id := l[1]["task"].(string)
	h.st.Do(func(s *State) error { s.Runs[0].Files = []string{"周报.md"}; return nil })
	kept := filepath.Join(h.st.Dir(), "runs", l[1]["run"].(string))
	os.MkdirAll(kept, 0o700)
	os.WriteFile(filepath.Join(kept, "周报.md"), []byte("# 周报"), 0o600)
	h.ChatsSync("p", ChatSync{On: false, Epoch: 2})
	for range 200 {
		h.chatsSweep()
		done := false
		h.st.Read(func(s *State) { done = s.Tasks[0].Talk == wiped && s.Tasks[0].Prompt == "" && s.Runs[0].Summary == "" })
		if done {
			break
		}
		time.Sleep(25 * time.Millisecond)
	}
	if _, err := h.File("p", l[1]["run"].(string), "周报.md"); err != nil {
		t.Error("手机上那张卡点不开了", err)
	}
	if _, err := h.Say("p", id, "接着写"); err == nil {
		t.Error("抹掉的不该接着说")
	}
	if len(h.isleNow()["tasks"].([]isleLine)) != 0 {
		t.Error("抹掉的不该再摆出来")
	}
}

// 断在哪一步都接得上：没答完的照实说；答完了只是没写进聊天的补上；记下了还没开成的重新开
func TestChatSurvivesRestart(t *testing.T) {
	h, ai := chatHost(t, answers("补答的")...)
	give(t, h, sheet(chatA, "h", "一"), sheet(chatB, "h", "二"))
	ask := func(key, task, turn string) {
		h.chats.mu.Lock()
		defer h.chats.mu.Unlock()
		h.chats.change(key, func(c *Chat) error {
			c.Added = append(c.Added, ChatLine{ID: newUUID(), Mine: true, Text: "问" + turn, Pending: true, Task: task, Turn: turn, With: "m", At: time.Now()})
			c.Task = task
			return nil
		})
	}
	ask(keyA, "ta", "断了")
	ask(keyB, "tb", "答了")
	talkOf := func(id string) string { c := h.peekChat(id); return c.talk() }
	h.st.Do(func(s *State) error {
		s.Tasks = append(s.Tasks, Task{ID: "ta", Talk: talkOf(chatA), Turn: "断了", Provider: "m", State: "ended", Phone: "p"}, Task{ID: "tb", Talk: talkOf(chatB), Turn: "答了", Provider: "m", State: "ended", Phone: "p"})
		s.Runs = append(s.Runs, Run{ID: "ta.1", Task: "ta", Turn: "断了", State: "interrupted", Error: "后台重启", Started: time.Now()}, Run{ID: "tb.1", Task: "tb", Turn: "答了", State: "done", Summary: "其实答了", Started: time.Now()})
		return nil
	})
	os.WriteFile(filepath.Join(h.chats.dir, "写到一半.json.tmp"), []byte("{"), 0o600)
	h.chats.mu.Lock()
	h.chats.all = nil // 重开
	h.chats.mu.Unlock()
	h.chatsTick()
	h.chatsTick()
	a, b := h.peekChat(chatA).Added, h.peekChat(chatB).Added
	if len(a) != 2 || a[1].Trouble == "" || a[1].Text != "" || len(b) != 2 || b[1].Text != "其实答了" || b[1].Run != "tb.1" {
		t.Fatalf("%+v\n%+v", a, b)
	}
	ask(keyB, "tb", "没开成") // 记下了，还没来得及开这一回就断了：重新开，旧的回答不能当成这回的
	h.chatsTick()
	<-ai.got
	for range 200 {
		if b = h.peekChat(chatB).Added; len(b) == 4 {
			break
		}
		time.Sleep(25 * time.Millisecond)
	}
	if len(b) != 4 || b[3].Text != "补答的" || b[3].Trouble != "" {
		t.Fatalf("%+v", b)
	}
	if err := h.ChatsPut("p", 1, []Chat{{ID: "../../state"}}); err == nil {
		t.Error("编号不对的不收")
	}
	if _, err := os.Stat(filepath.Join(h.chats.dir, "写到一半.json.tmp")); err == nil {
		t.Error("写到一半的没收走")
	}
}

// 读不出来的那段不当没有：不许拿新的盖掉，读得出来了里面的话都在
func TestChatUnreadableIsNotGone(t *testing.T) {
	h, _ := chatHost(t, answers("好")...)
	give(t, h, sheet(chatA, "h", "一"))
	h.ChatSay(keyA, "没收走的", "m", "")
	waitLines(t, h, 2)
	p := filepath.Join(h.chats.dir, keyA+".json")
	os.Rename(p, p+"x")
	os.Mkdir(p, 0o700) // 读它就出错
	h.chats.mu.Lock()
	h.chats.all = nil
	os.Rename(p+"x", filepath.Join(t.TempDir(), "x")) // 别让它当半截的收走
	h.chats.mu.Unlock()
	if held, _ := fresh(t, h, ChatSync{}); len(held) != 0 {
		t.Fatal(held)
	}
	h.chatsSweep()
	h.st.Read(func(s *State) {
		if len(s.Tasks) != 1 {
			t.Error("读不出来的那段，接着它聊的不能当成没主的抹掉")
		}
	})
	if err := h.ChatsPut("p", 1, []Chat{sheet(chatA, "h2", "一")}); err != nil {
		t.Fatal(err)
	}
	if s, err := os.Stat(p); err != nil || !s.IsDir() {
		t.Error("把读不出来的盖掉了")
	}
}

// 正答着又问一句：排着，答完接着答，各答各的
func TestChatAskTwice(t *testing.T) {
	gate := make(chan bool)
	h, ai := chatHost(t, func() map[string]any { <-gate; return says("第一句的") }, func() map[string]any { return says("第二句的") })
	give(t, h, sheet(chatA, "h", "一"))
	h.ChatSay(keyA, "问甲", "m", "")
	<-ai.got
	h.ChatSay(keyA, "问乙", "m", "")
	if c := h.peekChat(chatA).Added; len(c) != 2 || c[0].Turn == "" || c[1].Turn != "" || !c[1].Pending {
		t.Fatalf("%+v", c)
	}
	close(gate)
	l := waitLines(t, h, 4)
	var said []string
	for _, x := range l {
		said = append(said, x["text"].(string))
	}
	if strings.Join(said, "|") != "问甲|第一句的|问乙|第二句的" {
		t.Error(said)
	}
	h.st.Read(func(s *State) {
		if len(s.Tasks) != 1 {
			t.Error("接着原来那件答，不另开", len(s.Tasks))
		}
	})
}

// 停止：正答的停下，排着的也不再问；停了以后再说的照常答
func TestChatStop(t *testing.T) {
	gate := make(chan bool)
	h, ai := chatHost(t, func() map[string]any { <-gate; return says("晚了") }, func() map[string]any { return says("新的") })
	give(t, h, sheet(chatA, "h", "一"))
	h.ChatSay(keyA, "问甲", "m", "")
	<-ai.got
	h.ChatSay(keyA, "问乙", "m", "")
	c := h.peekChat(chatA)
	if err := h.chatStop("p", c.Task, c.talk()); err != nil {
		t.Fatal(err)
	}
	h.ChatSay(keyA, "问丙", "m", "")
	close(gate)
	l := waitLines(t, h, 5)
	if len(l) != 5 || l[2]["trouble"] == "" || l[2]["mine"] == true || l[3]["text"] != "问丙" || l[4]["text"] != "新的" {
		t.Errorf("%+v", l)
	}
}

// 甲刚答完、还没写进来，乙换了个 AI 排着，这时点停止：甲的回答留着，乙不问出去
func TestChatStopBetween(t *testing.T) {
	h, ai := chatHost(t, answers("甲答")...)
	h.st.Do(func(s *State) error {
		p := s.Providers[0]
		p.ID = "n"
		s.Providers = append(s.Providers, p)
		return nil
	})
	give(t, h, sheet(chatA, "h", "一"))
	h.ChatSay(keyA, "甲", "m", "")
	<-ai.got
	waitLines(t, h, 2)
	for i := 0; ; i++ { // 前一回彻底收完尾再倒回去：不然它收尾时会照着摆出来的样子把乙问出去
		h.mu.Lock()
		n := h.active
		h.mu.Unlock()
		if n == 0 {
			break
		}
		if i > 200 {
			t.Fatal("前一回没收完")
		}
		time.Sleep(10 * time.Millisecond)
	}
	h.chats.mu.Lock()
	h.chats.change(keyA, func(c *Chat) error { // 退回到甲的回答还没写进来的样子
		c.Added = c.Added[:1]
		c.Added[0].Pending = true
		c.Added = append(c.Added, ChatLine{ID: newUUID(), Mine: true, Text: "乙", Pending: true, With: "n", After: c.Added[0].ID, At: time.Now()})
		return nil
	})
	h.chats.mu.Unlock()
	c := h.peekChat(chatA)
	if err := h.chatStop("p", c.Task, c.talk()); err != nil {
		t.Fatal(err)
	}
	if c = h.peekChat(chatA); len(c.Added) != 4 || c.Added[1].Text != "甲答" || c.Added[2].Text != "乙" || c.Added[3].Trouble == "" {
		t.Fatalf("%+v", c.Added)
	}
	h.chatsTick()
	h.st.Read(func(s *State) {
		if len(s.Runs) != 1 {
			t.Error("停了还开了新的一回")
		}
	})
}

// 手机上忘掉了什么：接着问时另开一件，把盖住了的给它看；原来那件记得没盖住的，不能接着用
func TestChatForgets(t *testing.T) {
	h, ai := chatHost(t, answers("好")...)
	base := sheet(chatA, "h", "密码是 1234", "记住了")
	base.More = true
	give(t, h, base)
	h.ChatSay(keyA, "第一问", "m", "")
	<-ai.got
	s, ids := merged(t, base, "h2", waitLines(t, h, 2))
	fresh(t, h, ChatSync{Got: ids})
	s.Lines = s.Lines[2:] // 忘掉的那句已经滑出带过来的这一截了：只有 Hid 看得出
	s.Hid = "x"
	give(t, h, s)
	h.ChatSay(keyA, "第二问", "m", "")
	if m := <-ai.got; !strings.Contains(lastSaid(m), "前情") || strings.Contains(lastSaid(m), "1234") {
		t.Error("该从头给一遍", lastSaid(m))
	}
	// 只是太长、前面的没带：它知道得更多，接着原来那件
	x, ids := merged(t, s, "h3", waitLines(t, h, 2))
	fresh(t, h, ChatSync{Got: ids})
	x.Lines = x.Lines[2:]
	give(t, h, x)
	h.ChatSay(keyA, "第三问", "m", "")
	if m := <-ai.got; strings.Contains(lastSaid(m), "前情") {
		t.Error("该接着原来那件", lastSaid(m))
	}
}

// 拉了别的 AI 进来：没收走的先收走，收完了才撤；这中间不再接着聊
func TestChatAway(t *testing.T) {
	h, _ := chatHost(t, answers("好")...)
	give(t, h, sheet(chatA, "h", "一"))
	h.ChatSay(keyA, "在吗", "m", "")
	waitLines(t, h, 2)
	held, l := fresh(t, h, ChatSync{Away: []string{chatA}})
	if len(l) != 2 || held[chatA] == "" {
		t.Fatal("没收走的不能丢", held, l)
	}
	if err := h.ChatSay(keyA, "还能聊吗", "m", ""); err == nil || len(h.isleChats()) != 0 {
		t.Error("不该再接着聊")
	}
	held, l = fresh(t, h, ChatSync{Away: []string{chatA}, Got: []string{l[0]["id"].(string), l[1]["id"].(string)}})
	if len(l) != 0 || len(held) != 0 {
		t.Error("收完了该撤", held, l)
	}
	settled(t, h, 0)
}

// 手机换回了旧备份（换了个号）：以前说收下的不算数，再给一遍
func TestChatRestoredPhone(t *testing.T) {
	h, _ := chatHost(t, answers("好")...)
	give(t, h, sheet(chatA, "h", "一"))
	h.ChatSay(keyA, "在吗", "m", "")
	l := waitLines(t, h, 2)
	fresh(t, h, ChatSync{Got: []string{l[0]["id"].(string), l[1]["id"].(string)}})
	if _, l = fresh(t, h, ChatSync{Epoch: 2}); len(l) != 2 {
		t.Error("该再给一遍", l)
	}
}

// 手机上又聊了几句，电脑上说的还没收走：先后跟手机收进去以后一样
func TestChatOrder(t *testing.T) {
	c := sheet(chatA, "h", "问1", "答1", "问2", "答2")
	q := ChatLine{ID: "q", Mine: true, Text: "电问", After: c.Lines[1].ID, At: time.Now()}
	c.Added = []ChatLine{q, {ID: "a", Text: "电答", After: "q"}, {ID: "z", Mine: true, Text: "末", After: "没有的"}}
	var said []string
	for _, l := range c.all() {
		said = append(said, l.Text)
	}
	if strings.Join(said, " ") != "问1 答1 电问 电答 问2 答2 末" {
		t.Error(said)
	}
}

// 排着还没开跑的时候，手机上忘掉了什么：开跑时不接着用原来那个会话
func TestChatForgetsWhileQueued(t *testing.T) {
	h, ai := chatHost(t, answers("好")...)
	base := sheet(chatA, "h", "密码是 1234", "记住了")
	give(t, h, base)
	h.ChatSay(keyA, "第一问", "m", "")
	<-ai.got
	s, ids := merged(t, base, "h2", waitLines(t, h, 2))
	fresh(t, h, ChatSync{Got: ids})
	give(t, h, s)
	h.mu.Lock()
	h.active += maxRuns // 位子都占着
	h.mu.Unlock()
	h.ChatSay(keyA, "第二问", "m", "")
	s.Lines[0].Text, s.Hid, s.Hash = "密码是 …", "x", "h3"
	give(t, h, s)
	h.mu.Lock()
	h.active -= maxRuns
	h.mu.Unlock()
	h.poke()
	if m := <-ai.got; !strings.Contains(lastSaid(m), "前情") || strings.Contains(lastSaid(m), "1234") || !strings.HasSuffix(lastSaid(m), "第二问") || len(m) > 2 {
		t.Error("该拿盖住了的从头给一遍", m)
	}
}

// 命令行那种的会话文件：抹这件时一起删，以前没删掉的也删；别的会话不碰
func TestDropSession(t *testing.T) {
	h, _ := chatHost(t, answers("好")...)
	home := t.TempDir()
	t.Setenv("CODEX_HOME", home)
	dir := filepath.Join(home, "sessions", "2026", "12", "29")
	os.MkdirAll(dir, 0o700)
	put := func(id string) string {
		p := filepath.Join(dir, "rollout-2026-12-29T10-00-00-"+id+".jsonl")
		os.WriteFile(p, []byte("{}"), 0o600)
		return p
	}
	a, b, other := put(chatA), put(chatB), put("33333333-3333-4333-8333-333333333333")
	h.saveTalk("t", talk{Style: "codex", Session: chatA, Old: []string{chatB}})
	if !h.dropSession("t") {
		t.Error("没删干净")
	}
	for p, want := range map[string]bool{a: false, b: false, other: true} {
		if _, err := os.Stat(p); (err == nil) != want {
			t.Error("删错了", p)
		}
	}
}

// 连着问、换了个 AI：各答各的
func TestChatTwoProviders(t *testing.T) {
	gate := make(chan bool)
	h, ai := chatHost(t, func() map[string]any { <-gate; return says("甲答") }, func() map[string]any { return says("答") })
	h.st.Do(func(s *State) error {
		p := s.Providers[0]
		p.ID = "n"
		s.Providers = append(s.Providers, p)
		return nil
	})
	give(t, h, sheet(chatA, "h", "一"))
	h.ChatSay(keyA, "甲", "m", "")
	<-ai.got
	h.ChatSay(keyA, "乙", "m", "")
	h.ChatSay(keyA, "丙", "n", "")
	close(gate)
	l := waitLines(t, h, 6)
	if len(l) != 6 || l[2]["text"] != "乙" || l[3]["by"] != "m" || l[4]["text"] != "丙" || l[5]["by"] != "n" {
		t.Errorf("%+v", l)
	}
}

func TestChatScriptKeepsTail(t *testing.T) {
	c := sheet(chatA, "h", strings.Repeat("早", 20_000), strings.Repeat("中", 20_000), "最后")
	if s := c.script(); !strings.HasSuffix(s, "用户：最后") || strings.Contains(s, "早早") || !strings.Contains(s, "更早的省略") {
		t.Error(len(s))
	}
}

// 放满了：先放掉最旧的；还有话没交回手机的不能放
func TestChatEvict(t *testing.T) {
	h, _ := chatHost(t, answers("好")...)
	var all []Chat
	for i := range chatsMost {
		c := sheet("00000000-0000-4000-8000-"+strings.Repeat("0", 9)+string([]byte{byte('0' + i/100), byte('0' + i/10%10), byte('0' + i%10)}), "h", "句")
		c.At = time.Now().Add(-time.Duration(1000-i) * time.Hour)
		all = append(all, c)
	}
	give(t, h, all...)
	h.ChatSay(chatKey("p", all[0].ID), "别丢我", "m", "")
	waitLines(t, h, 2)
	give(t, h, sheet(chatA, "h", "新来的"))
	if h.peekChat(all[0].ID).ID == "" || h.peekChat(all[1].ID).ID != "" || h.peekChat(chatA).ID == "" {
		t.Error("放错了")
	}
}
