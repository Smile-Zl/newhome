package main

import (
	"archive/zip"
	"context"
	"encoding/json"
	"errors"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func put(t *testing.T, path, body string) string {
	t.Helper()
	os.MkdirAll(filepath.Dir(path), 0o700)
	if err := os.WriteFile(path, []byte(body), 0o600); err != nil {
		t.Fatal(err)
	}
	return path
}

func isleHost(t *testing.T, ai *fakeAI) *Host {
	t.Helper()
	h, _ := setup(t)
	if err := h.SetProvider(Provider{ID: "m", Style: "openai", Base: ai.serve(t), Key: "k", Model: "x"}); err != nil {
		t.Fatal(err)
	}
	return h
}

func TestIsleNew(t *testing.T) {
	ai := &fakeAI{got: make(chan []any, 9), turns: []func() map[string]any{func() map[string]any { return write("周报.md", "# 周报\n好") }, func() map[string]any { return says("写好了") }}}
	h := isleHost(t, ai)
	box := t.TempDir()
	a, b := put(t, filepath.Join(box, "甲", "记录.txt"), "一"), put(t, filepath.Join(box, "乙", "记录.txt"), "二")
	put(t, filepath.Join(box, "旧", "里面", "深.txt"), "深")
	got, err := h.isleNew("整理一下\n第二行", "没有的", "k1", []string{a, b, filepath.Join(box, "旧")})
	if err != nil {
		t.Fatal(err)
	}
	if got.Title != "整理一下" || !got.PC || got.Provider != "m" || got.Words[0].Text != "整理一下\n第二行" || len(got.Words[0].Files) != 3 {
		t.Fatalf("记得不对：%+v", got)
	}
	if two, err := h.isleNew("整理一下\n第二行", "m", "k1", []string{a}); err != nil || two.ID != got.ID { // 同一份发了两遍
		t.Error("该还是原来那件", two.ID, err)
	}
	if all, _ := os.ReadDir(filepath.Join(h.st.Dir(), "work")); len(all) != 1 {
		t.Error("第二遍抄的没收走")
	}
	in := filepath.Join(workDir(h.st.Dir(), got.ID), givenDir)
	for p, want := range map[string]string{"记录.txt": "一", "记录 (2).txt": "二", "旧/里面/深.txt": "深"} { // 重名的不互相盖
		if x, err := os.ReadFile(filepath.Join(in, p)); err != nil || string(x) != want {
			t.Errorf("%s：%q %v", p, x, err)
		}
	}
	if x, _ := os.ReadFile(a); string(x) != "一" {
		t.Error("原件动了")
	}
	ctx, stop := context.WithCancel(context.Background())
	defer stop()
	go h.loop(ctx)
	said := lastSaid(<-ai.got)
	if !strings.Contains(said, "资料/记录 (2).txt（原件："+b) {
		t.Errorf("没告诉它哪份是哪来的：%s", said)
	}
	for range 200 {
		if x := h.isleNow()["tasks"].([]isleLine)[0]; x.Run != nil && x.Run.State == "done" {
			if len(x.Run.Files) != 1 || x.Run.Files[0] != "周报.md" || x.Seen { // 交来的不算成品
				t.Fatalf("成品不对：%+v", x.Run)
			}
			p, err := h.madeFiles(x.Run.ID, []string{"周报.md"})
			if err != nil || !strings.Contains(peek(p[0]), "# 周报") {
				t.Fatal(p, err)
			}
			for _, bad := range []string{"../../state.json", "资料", "没有.md"} {
				if _, err := h.madeFiles(x.Run.ID, []string{bad}); err == nil {
					t.Error("不该给：", bad)
				}
			}
			if _, err := h.isleAdmin("isle_seen", map[string]string{"task": x.ID, "run": x.Run.ID}); err != nil || !h.isleNow()["tasks"].([]isleLine)[0].Seen {
				t.Error("看过了没记下", err)
			}
			return
		}
		time.Sleep(25 * time.Millisecond)
	}
	t.Fatal("没做完")
}

// 交不进来的：不留半截文件夹，也不建任务
func TestIsleRefuses(t *testing.T) {
	h := isleHost(t, &fakeAI{got: make(chan []any, 9), turns: []func() map[string]any{func() map[string]any { return says("好") }}})
	box := t.TempDir()
	a := put(t, filepath.Join(box, "a.txt"), "一")
	for _, c := range [][]string{{a, filepath.Join(box, "没有.txt")}, {a, "相对.txt"}} {
		if _, err := h.isleNew("做", "m", "", c); err == nil {
			t.Error("该拦：", c)
		}
	}
	if _, err := h.isleNew("  ", "m", "", nil); err == nil {
		t.Error("空的该拦")
	}
	if _, err := h.isleNew("做", "m", "", []string{filepath.Join(h.st.Dir(), "state.json")}); err == nil {
		t.Error("自己的数据（里面有密钥）不该收")
	}
	if _, err := h.isleNew("做", "m", "", []string{filepath.Dir(h.st.Dir())}); err == nil {
		t.Error("把数据的上一级整个拖来也不该收")
	}
	left, count, skipped := int64(3), 0, 0
	big := put(t, filepath.Join(box, "大", "b.txt"), "四个字节")
	i, _ := os.Stat(filepath.Dir(big))
	if err := copyTree(filepath.Dir(big), filepath.Join(box, "抄"), i, &left, &count, &skipped); !errors.Is(err, errTooMuch) {
		t.Error("太大该拦：", err)
	}
	if all, _ := os.ReadDir(filepath.Join(h.st.Dir(), "work")); len(all) != 0 {
		t.Error("留下了半截", all)
	}
	h.st.Read(func(s *State) {
		if len(s.Tasks) != 0 {
			t.Error("不该有任务")
		}
	})
}

// 手机上交代的：岛上看得到、点得了；手机冒充不了「电脑上交代的」
func TestIsleSeesPhoneTasks(t *testing.T) {
	h := isleHost(t, &fakeAI{got: make(chan []any, 9), turns: []func() map[string]any{func() map[string]any { return says("好") }}})
	mine, err := h.isleNew("电脑上的", "m", "", nil)
	if err != nil {
		t.Fatal(err)
	}
	time.Sleep(5 * time.Millisecond)
	fake, err := h.AddTask("p", Task{ID: mine.ID, Title: "手机上的", Prompt: "查一下", Provider: "m", PC: true, Seen: "x", Words: []Word{{Text: "假的"}}})
	if err != nil || fake.ID == mine.ID || fake.PC || fake.Words != nil || fake.Seen != "" {
		t.Fatalf("%+v %v", fake, err)
	}
	id := h.newApproval(mine, mine.ID+".1", "command", map[string]string{"title": "删", "question": "允许吗？\nrm a"})
	id2 := h.newApproval(fake, fake.ID+".1", "command", map[string]string{"title": "删", "question": "允许吗？"})
	for range 30 { // 后面又来了一堆：等点头的还在最前面
		h.AddTask("p", Task{Title: "别的", Prompt: "x", Provider: "m"})
	}
	all := h.isleNow()["tasks"].([]isleLine)
	if len(all) != 20 || all[0].Ask == nil || all[1].Ask == nil || all[0].ID != fake.ID || all[0].From == "" || all[1].From != "" {
		t.Fatalf("排得不对：%+v", all[:2])
	}
	for _, a := range []string{id, id2} {
		if _, err := h.isleAdmin("isle_answer", map[string]string{"approval": a, "yes": "1"}); err != nil {
			t.Error(err)
		}
		if h.approvalState(a) != "approved" {
			t.Error("没点上")
		}
	}
	if _, err := h.isleAdmin("isle_answer", map[string]string{"approval": "乱写的"}); err == nil {
		t.Error("没有的那份该说没有")
	}
	d, err := h.isleTask(fake.ID)
	if w := d["words"].([]Word); err != nil || len(w) != 1 || w[0].Text != "查一下" {
		t.Error("手机上说的那句没带上", w, err)
	}
	if _, err := h.isleAdmin("isle_say", map[string]string{"task": fake.ID, "text": "再看看"}); err != nil {
		t.Error(err)
	}
	if d, _ = h.isleTask(fake.ID); len(d["words"].([]Word)) != 2 || d["words"].([]Word)[0].Text != "查一下" {
		t.Error("补的那句顶掉了头一句", d["words"])
	}
	for _, x := range h.List("p", 0)["tasks"].([]Task) {
		if x.Words != nil {
			t.Error("说过的话不用再给手机带一份")
		}
	}
}

func TestIslePageLocalOnly(t *testing.T) {
	h, _ := setup(t)
	for host, want := range map[string]int{"127.0.0.1:8787": 200, "evil.example": 403} {
		r := httptest.NewRequest("GET", "/isle", nil)
		r.RemoteAddr, r.Host = "127.0.0.1:5", host
		w := httptest.NewRecorder()
		h.isle(w, r)
		if w.Code != want || strings.Contains(w.Body.String(), h.st.adminToken()) {
			t.Error(host, w.Code)
		}
	}
}

func TestPeek(t *testing.T) {
	dir := t.TempDir()
	p := filepath.Join(dir, "a.docx")
	f, _ := os.Create(p)
	z := zip.NewWriter(f)
	w, _ := z.Create("word/document.xml")
	w.Write([]byte(`<w:document xmlns:w="w"><w:body><w:p><w:r><w:t>第一</w:t></w:r><w:r><w:t>段</w:t></w:r></w:p><w:p><w:r><w:t>第二段</w:t></w:r></w:p></w:body></w:document>`))
	z.Close()
	f.Close()
	if got := peek(p); got != "第一段\n第二段" {
		t.Errorf("%q", got)
	}
	if got := peek(put(t, filepath.Join(dir, "b.txt"), "\ufeff"+strings.Repeat("字", 900))); got != strings.Repeat("字", 499) { // 正好切在一个字中间
		t.Error(len([]rune(got)))
	}
	if peek(put(t, filepath.Join(dir, "c.docx"), "不是压缩包")) != "" || peek(put(t, filepath.Join(dir, "d.pdf"), "%PDF")) != "" || peek(put(t, filepath.Join(dir, "e.txt"), "\xff\xfe\x00a")) != "" {
		t.Error("读不了的该是空的")
	}
}

// Codex 要动文件夹外面的：没点头、问不到人，一律不做；计划模式里根本没有这个工具
func TestRunOutsideNeedsYes(t *testing.T) {
	dir := t.TempDir()
	mark := filepath.Join(dir, "动过了.txt")
	cmd, _ := json.Marshal("echo x > '" + mark + "'")
	in := `{"jsonrpc":"2.0","id":1,"method":"tools/list"}` + "\n" + `{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"run_outside","arguments":{"command":` + string(cmd) + `}}}` + "\n"
	t.Setenv("NEWHOME_OUTSIDE", "1")
	for _, mode := range []string{"auto", "plan"} {
		var out strings.Builder
		if err := gateLoop(strings.NewReader(in), &out, 1, "x", "t", "r", dir, mode); err != nil {
			t.Fatal(err)
		}
		want := map[string]string{"auto": "没允许", "plan": "没有这个工具"}[mode]
		if !strings.Contains(out.String(), "run_outside") || !strings.Contains(out.String(), want) {
			t.Errorf("%s：%s", mode, out.String())
		}
	}
	if got := whileAlive(context.Background(), 1, "x", "r", func(context.Context) string { os.WriteFile(mark, nil, 0o600); return "做了" }); got == "做了" {
		t.Error("运行已经没了，不该做")
	}
	if _, err := os.Stat(mark); err == nil {
		t.Error("没点头就动了")
	}
	args, err := codexMCP(dir, 1, "t", "r", dir, "plan", false)
	if err != nil || strings.Contains(strings.Join(args, " "), "NEWHOME_OUTSIDE") {
		t.Error("计划模式不该给", err)
	}
}

// 数据目录换个大小写写法也认得出；链接、上一级、别处的照规矩
func TestHolds(t *testing.T) {
	dir := t.TempDir()
	ours := filepath.Join(dir, "Ours")
	os.MkdirAll(filepath.Join(ours, "in"), 0o700)
	os.WriteFile(filepath.Join(ours, "in", "a"), nil, 0o600)
	os.MkdirAll(filepath.Join(dir, "Ours2"), 0o700)
	if !holds(ours, ours) || !holds(ours, filepath.Join(ours, "in", "a")) || !holds(dir, ours) {
		t.Fatal("里面的没认出来")
	}
	if holds(ours, filepath.Join(dir, "Ours2")) || holds(ours, dir) || holds(filepath.Join(dir, "没有"), ours) {
		t.Fatal("外面的认成里面的了")
	}
	if other := filepath.Join(dir, "OURS", "IN", "a"); !holds(ours, other) {
		if _, err := os.Stat(other); err == nil { // 这块磁盘不分大小写
			t.Fatal("换个大小写就不认得了")
		}
	}
}
