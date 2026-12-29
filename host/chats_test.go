package main

import (
	"context"
	"os"
	"path/filepath"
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

func fresh(t *testing.T, h *Host, have [][2]string, got ...string) ([]string, []map[string]any) {
	t.Helper()
	r, err := h.ChatsSync("p", true, have, got)
	if err != nil {
		t.Fatal(err)
	}
	return r["want"].([]string), r["lines"].([]map[string]any)
}

func waitLines(t *testing.T, h *Host, have [][2]string, n int) []map[string]any {
	t.Helper()
	for range 200 {
		if _, l := fresh(t, h, have); len(l) >= n {
			return l
		}
		time.Sleep(25 * time.Millisecond)
	}
	t.Fatal("没等到答完")
	return nil
}

func ids(lines []map[string]any) (out []string) {
	for _, l := range lines {
		out = append(out, l["id"].(string))
	}
	return
}

// 从头到尾走一圈：手机送来 → 电脑上接着说 → 手机收走 → 再说一句还接得上
func TestChatRoundTrip(t *testing.T) {
	h, ai := chatHost(t, func() map[string]any { return says("去海边") }, func() map[string]any { return says("带伞") }, func() map[string]any { return says("好的") })
	have := [][2]string{{chatA, "h1"}}
	want, _ := fresh(t, h, have)
	if len(want) != 1 {
		t.Fatal("没有的该要", want)
	}
	if err := h.ChatsPut("p", []Chat{sheet(chatA, "h1", "周末想出去", "想去哪种地方？")}); err != nil {
		t.Fatal(err)
	}
	if want, _ = fresh(t, h, have); len(want) != 0 {
		t.Fatal("有了不用再要")
	}
	if err := h.ChatSay(chatA, "看水的", "m"); err != nil {
		t.Fatal(err)
	}
	if s := lastSaid(<-ai.got); !strings.Contains(s, "用户：周末想出去") || !strings.Contains(s, "DeepSeek：想去哪种地方？") || !strings.HasSuffix(s, "看水的") {
		t.Fatal("前情没带上：", s)
	}
	if _, l := fresh(t, h, have); len(l) != 0 && len(l) != 2 {
		t.Fatal("只说了一半不该给手机", l)
	}
	l := waitLines(t, h, have, 2)
	if len(l) != 2 || l[0]["mine"] != true || l[0]["text"] != "看水的" || l[1]["text"] != "去海边" || l[1]["by"] == "" {
		t.Fatalf("%+v", l)
	}
	if len(h.List("p", 0)["tasks"].([]Task)) != 0 {
		t.Error("接着聊天说的，不该列进手机的任务")
	}
	// 没再收到新抄本，又说一句：接着原来那件，不从头给
	if err := h.ChatSay(chatA, "会下雨吗", "m"); err != nil {
		t.Fatal(err)
	}
	if m := <-ai.got; len(m) < 4 || strings.Contains(lastSaid(m), "前情") {
		t.Error("该接着原来那件说", lastSaid(m))
	}
	l = waitLines(t, h, have, 4)
	// 手机收下了：说一声收下、送来新的整段，这边才扔
	_, again := fresh(t, h, have, ids(l)...)
	if len(again) != 0 {
		t.Error("收下的不该再给")
	}
	s := sheet(chatA, "h2", "周末想出去", "想去哪种地方？")
	for _, x := range l {
		at, err := time.Parse(time.RFC3339, x["at"].(string))
		if err != nil {
			t.Fatal(err)
		}
		s.Lines = append(s.Lines, ChatLine{ID: x["id"].(string), Mine: x["mine"].(bool), Text: x["text"].(string), At: at})
	}
	if err := h.ChatsPut("p", []Chat{s}); err != nil {
		t.Fatal(err)
	}
	if n := len(h.chats.all[chatA].Added); n != 0 {
		t.Error("收稳了就该放手，还剩", n)
	}
	if h.chats.all[chatA].stale() {
		t.Error("手机只是收了进去，不算聊了新的")
	}
	// 手机上又聊了：从头给一遍，带上新的
	s.Hash = "h3"
	s.Lines = append(s.Lines, ChatLine{ID: "new", Mine: true, Text: "改成周日", At: time.Now()})
	h.ChatsPut("p", []Chat{s})
	h.ChatSay(chatA, "那周日呢", "m")
	if x := lastSaid(<-ai.got); !strings.Contains(x, "用户：改成周日") || !strings.Contains(x, "Codex：") && !strings.Contains(x, "：带伞") {
		t.Error("手机上新聊的没带上：", x)
	}
}

// 手机上删了、关了开关、不是自己的手机：都不留、都不给
func TestChatGoneIsGone(t *testing.T) {
	h, _ := chatHost(t, func() map[string]any { return says("好") })
	h.ChatsPut("p", []Chat{sheet(chatA, "h", "一"), sheet(chatB, "h", "二")})
	h.ChatSay(chatA, "在吗", "m")
	waitLines(t, h, [][2]string{{chatA, "h"}, {chatB, "h"}}, 2)
	if _, l := fresh(t, h, [][2]string{{chatB, "h"}}); len(l) != 0 {
		t.Error("那段在手机上删了，电脑上说的不能又冒出来", l)
	}
	if _, err := os.Stat(filepath.Join(h.st.Dir(), "chats", chatA+".json")); err == nil {
		t.Error("删了的还在盘上")
	}
	if err := h.ChatSay(chatA, "还在吗", "m"); err == nil {
		t.Error("没有的那段不能接着聊")
	}
	r, _ := h.ChatsSync("别的手机", true, [][2]string{{chatB, "h"}}, nil)
	if len(r["want"].([]string)) != 1 || h.chats.all[chatB] == nil {
		t.Error("别的手机动不了这台的")
	}
	h.ChatSay(chatB, "一句悄悄话", "m")
	for range 200 {
		if h.chats.all[chatB].Added == nil || !h.chats.all[chatB].Added[0].Pending {
			break
		}
		time.Sleep(25 * time.Millisecond)
	}
	h.ChatsSync("p", false, nil, nil)
	h.wg.Wait()
	if raw, _ := os.ReadFile(filepath.Join(h.st.Dir(), "state.json")); strings.Contains(string(raw), "悄悄话") || strings.Contains(string(raw), "在吗") {
		t.Error("关掉了，存档里还留着说过的话")
	}
	if all, _ := os.ReadDir(filepath.Join(h.st.Dir(), "talk")); len(all) != 0 {
		t.Error("跟 AI 的来回还留着", all)
	}
	if all, _ := os.ReadDir(filepath.Join(h.st.Dir(), "chats")); len(all) != 0 {
		t.Error("关掉了还剩", all)
	}
}

// 没答完就断了：重开以后照实说，不一直挂着；没收走的重开还在
func TestChatSurvivesRestart(t *testing.T) {
	h, _ := chatHost(t, func() map[string]any { return says("好") })
	h.ChatsPut("p", []Chat{sheet(chatA, "h", "一")})
	h.chats.with(chatA, func(c *Chat) error {
		c.Added = []ChatLine{{ID: "x", Mine: true, Text: "问一半", Pending: true, Task: "没了的", At: time.Now()}}
		return nil
	})
	h.chats = &chatBook{dir: h.chats.dir}
	h.chatsRecover()
	_, l := fresh(t, h, [][2]string{{chatA, "h"}})
	if len(l) != 2 || l[1]["trouble"] == "" || l[1]["text"] != "" {
		t.Fatalf("%+v", l)
	}
	if err := h.ChatsPut("p", []Chat{{ID: "../../state"}}); err == nil {
		t.Error("编号不对的不收")
	}
}

func TestChatScriptKeepsTail(t *testing.T) {
	c := sheet(chatA, "h", strings.Repeat("早", 20_000), strings.Repeat("中", 20_000), "最后")
	if s := c.script(); !strings.HasSuffix(s, "用户：最后") || strings.Contains(s, "早早") || !strings.Contains(s, "更早的省略") {
		t.Error(len(s))
	}
}
