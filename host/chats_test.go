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
	ctx, stop := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() { h.loop(ctx); close(done) }()
	t.Cleanup(func() { stop(); <-done })
	return h, ai
}

// 手机来对一遍（第一次开着）
func fresh(t *testing.T, h *Host, q ChatSync) ([]string, []map[string]any) {
	t.Helper()
	q.On, q.Epoch = true, 1
	r, err := h.ChatsSync("p", q)
	if err != nil {
		t.Fatal(err)
	}
	return r["want"].([]string), r["lines"].([]map[string]any)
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
	have := [][2]string{{chatA, "h1"}}
	if want, _ := fresh(t, h, ChatSync{Have: have}); len(want) != 1 {
		t.Fatal("没有的该要", want)
	}
	base := sheet(chatA, "h1", "周末想出去", "想去哪种地方？")
	give(t, h, base)
	if want, _ := fresh(t, h, ChatSync{Have: have}); len(want) != 0 {
		t.Fatal("有了不用再要")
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
	if _, l := fresh(t, h, ChatSync{Have: [][2]string{{chatB, "h"}}}); len(l) != 2 || h.peekChat(chatA).ID == "" {
		t.Fatal("只是没提到，电脑上说的不能丢", l)
	}
	if _, l := fresh(t, h, ChatSync{Have: [][2]string{{chatB, "h"}}, Gone: []string{chatA}}); len(l) != 0 {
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
	h.wg.Wait()
	if err := h.ChatsPut("p", 1, []Chat{sheet(chatB, "h", "晚到的")}); err == nil {
		t.Error("关了以后晚到的不该收")
	}
	if _, err := h.ChatsSync("p", ChatSync{On: true, Epoch: 1}); err == nil {
		t.Error("关了以后晚到的不该认")
	}
	raw, _ := os.ReadFile(filepath.Join(h.st.Dir(), "state.json"))
	for _, s := range []string{"悄悄话", "在吗", "wipes"} {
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
	for range 300 {
		r, err := h.ChatsSync("p", ChatSync{On: true, Epoch: 3})
		if err != nil {
			t.Fatal(err)
		}
		if l := r["lines"].([]map[string]any); len(l) == 2 {
			h.sweepWipes()
			h.st.Read(func(s *State) {
				if l[1]["text"] != "好" || len(s.Tasks) != 1 || s.Tasks[0].Prompt != "新的" || len(s.Wipes) != 0 {
					t.Errorf("%+v %+v", l, s.Tasks)
				}
			})
			return
		}
		time.Sleep(25 * time.Millisecond)
	}
	t.Fatal("新的没答完")
}

// 断在哪一步都接得上：没答完的照实说；答完了只是没写进聊天的补上；旧的回答不当成新问题的
func TestChatSurvivesRestart(t *testing.T) {
	h, _ := chatHost(t, answers("好")...)
	give(t, h, sheet(chatA, "h", "一"), sheet(chatB, "h", "二"))
	ask := func(key, task string) {
		h.chats.with(key, func(c *Chat) error {
			c.Added = append(c.Added, ChatLine{ID: newUUID(), Mine: true, Text: "问", Pending: true, Taken: true, Task: task, At: time.Now()})
			return nil
		})
	}
	ask(keyA, "没了的")
	ask(keyB, "tb")
	h.st.Do(func(s *State) error {
		s.Tasks = append(s.Tasks, Task{ID: "tb", Talk: keyB, Provider: "m", State: "ended", Phone: "p"})
		s.Runs = append(s.Runs, Run{ID: "tb.1", Task: "tb", State: "done", Summary: "其实答了", Started: time.Now()})
		return nil
	})
	h.chats = &chatBook{dir: h.chats.dir}
	os.WriteFile(filepath.Join(h.chats.dir, "写到一半.json.tmp"), []byte("{"), 0o600)
	h.chatsSettle()
	a, b := h.peekChat(chatA).Added, h.peekChat(chatB).Added
	if len(a) != 2 || a[1].Trouble == "" || a[1].Text != "" || len(b) != 2 || b[1].Text != "其实答了" || b[1].Run != "tb.1" {
		t.Fatalf("%+v\n%+v", a, b)
	}
	ask(keyB, "tb") // 又问了一句就断了
	h.chatsSettle()
	if b = h.peekChat(chatB).Added; len(b) != 4 || b[3].Trouble == "" || b[3].Text != "" {
		t.Fatalf("上回的回答不能当成这回的：%+v", b)
	}
	if err := h.ChatsPut("p", 1, []Chat{{ID: "../../state"}}); err == nil {
		t.Error("编号不对的不收")
	}
	if _, err := os.Stat(filepath.Join(h.chats.dir, "写到一半.json.tmp")); err == nil {
		t.Error("写到一半的没收走")
	}
}

// 正答着又问一句：两句都有回答，一句都不提前算答过
func TestChatAskTwice(t *testing.T) {
	gate := make(chan bool)
	h, ai := chatHost(t, func() map[string]any { <-gate; return says("第一句的") }, func() map[string]any { return says("第二句的") })
	give(t, h, sheet(chatA, "h", "一"))
	h.ChatSay(keyA, "问甲", "m", "")
	<-ai.got
	h.ChatSay(keyA, "问乙", "m", "")
	if c := h.peekChat(chatA).Added; len(c) != 2 || !c[0].Taken || c[1].Taken || !c[1].Pending {
		t.Fatalf("%+v", c)
	}
	close(gate)
	l := waitLines(t, h, 3)
	var said []string
	for range 200 {
		said = nil
		for _, x := range l {
			said = append(said, x["text"].(string))
		}
		if s := strings.Join(said, "|"); strings.Contains(s, "问乙") && strings.Contains(s, "第二句的") {
			return
		}
		time.Sleep(25 * time.Millisecond)
		_, l = fresh(t, h, ChatSync{})
	}
	t.Error("第二句没答上", said)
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
