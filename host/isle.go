package main

import (
	"archive/zip"
	"context"
	_ "embed"
	"encoding/json"
	"encoding/xml"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strings"
	"time"
	"unicode/utf8"
)

// 屏幕顶上的岛：文件丢进去说一句就交出去，要点头时问，做好了吐出文档。
// 画面是这里给的一页（isle.html），窗口另开一个进程管（isle_windows.go），它们只跟这台电脑上的后台说话。
// 这里交代的任务记在配对的手机名下，手机上也看得到、点得了；没配对过的记在 pcOwner 名下。

//go:embed isle.html
var islePage []byte

const pcOwner = "pc"

func (h *Host) isle(w http.ResponseWriter, r *http.Request) { localPage(w, r, islePage) }

// Word：在电脑上说的一句（连同丢进来的文件叫什么）。手机上补的也记，两头看到的是同一段
type Word struct {
	At    time.Time `json:"at"`
	Text  string    `json:"text"`
	Files []string  `json:"files,omitempty"`
}

func (h *Host) isleAdmin(op string, body map[string]string) (string, error) {
	give := func(v any, err error) (string, error) {
		if err != nil {
			return "", err
		}
		b, err := json.Marshal(v)
		return string(b), err
	}
	switch op {
	case "isle":
		return give(h.isleNow(), nil)
	case "isle_chat":
		return give(h.isleChat(body["chat"]))
	case "isle_chat_say":
		return "ok", h.ChatSay(body["chat"], body["text"], body["provider"], body["key"])
	case "isle_task":
		return give(h.isleTask(body["task"]))
	case "isle_new":
		return give(h.isleNew(body["text"], body["provider"], body["key"], lines(body["files"])))
	case "isle_say":
		phone, err := h.ownerOf(body["task"])
		if err != nil {
			return "", err
		}
		return give(h.Say(phone, body["task"], body["text"]))
	case "isle_answer":
		var task string
		h.st.Read(func(s *State) {
			for _, a := range s.Approvals {
				if a.ID == body["approval"] {
					task = a.Task
				}
			}
		})
		phone, err := h.ownerOf(task)
		if err != nil {
			return "", err
		}
		return "ok", h.Answer(phone, body["approval"], body["yes"] == "1")
	case "isle_stop":
		phone, err := h.ownerOf(body["task"])
		if err != nil {
			return "", err
		}
		talk := ""
		h.st.Read(func(s *State) {
			for _, t := range s.Tasks {
				if t.ID == body["task"] {
					talk = t.Talk
				}
			}
		})
		if talk != "" {
			return "ok", h.chatStop(phone, body["task"], talk)
		}
		return "ok", h.Cancel(phone, body["task"])
	case "isle_seen": // 看过这一回的结果了：不再摆在顶上
		return "ok", h.st.Do(func(s *State) error {
			for i := range s.Tasks {
				if s.Tasks[i].ID == body["task"] {
					s.Tasks[i].Seen = body["run"]
				}
			}
			return nil
		})
	case "isle_file": // 这一回交出来的文件在哪（拖到桌面、打开用）
		paths, err := h.madeFiles(body["run"], lines(body["names"]))
		return strings.Join(paths, "\n"), err
	case "isle_peek":
		paths, err := h.madeFiles(body["run"], lines(body["names"]))
		if err != nil || len(paths) == 0 {
			return "", err
		}
		return peek(paths[0]), nil
	case "isle_setup":
		return "ok", openURL(fmt.Sprintf("http://127.0.0.1:%d/setup#%s", h.port, h.ticket()))
	case "isle_on":
		on := body["on"] == "on"
		if !on && body["on"] != "off" {
			return "", errors.New("写 on 或 off")
		}
		err := h.st.Do(func(s *State) error { s.IsleOff = !on; return nil })
		if err == nil {
			h.isleKick()
		}
		return "ok", err
	}
	return "", errors.New("没有这个操作")
}

func lines(s string) (out []string) {
	for _, x := range strings.Split(s, "\n") {
		if x != "" {
			out = append(out, x)
		}
	}
	return
}

func (h *Host) ownerOf(task string) (string, error) {
	phone, ok := "", false
	h.st.Read(func(s *State) {
		for _, t := range s.Tasks {
			if t.ID == task {
				phone, ok = t.Phone, true
			}
		}
	})
	if !ok {
		return "", errors.New("没有这个任务")
	}
	return phone, nil
}

type isleRun struct {
	ID      string      `json:"id"`
	State   string      `json:"state"`
	Wait    string      `json:"wait,omitempty"`
	Started time.Time   `json:"started"`
	Ended   time.Time   `json:"ended,omitzero"`
	Summary string      `json:"summary,omitempty"`
	Error   string      `json:"error,omitempty"`
	Files   []string    `json:"files"`
	Steps   [][2]string `json:"steps"`
}

type isleAsk struct {
	ID       string `json:"id"`
	Question string `json:"question"`
}

type isleLine struct {
	ID    string    `json:"id"`
	Title string    `json:"title"`
	State string    `json:"state"`
	From  string    `json:"from,omitempty"` // 手机上交代的：那台手机的名字
	Watch bool      `json:"watch,omitempty"`
	Talk  string    `json:"talk,omitempty"` // 是接着哪段对话聊的
	Kind  string    `json:"kind,omitempty"` // daily、weekly
	Next  time.Time `json:"next,omitzero"`
	At    time.Time `json:"at"` // 最后有动静是什么时候
	Seen  bool      `json:"seen"`
	Run   *isleRun  `json:"run,omitempty"`
	Ask   *isleAsk  `json:"ask,omitempty"`
}

// 岛要的一眼：最近的十几件，每件到哪了
func (h *Host) isleNow() map[string]any {
	out := map[string]any{"chats": h.isleChats()}
	h.st.Read(func(s *State) {
		names := map[string]string{}
		for _, p := range s.Phones {
			names[p.ID] = p.Name
		}
		ps := []map[string]string{}
		for _, p := range s.Providers {
			ps = append(ps, map[string]string{"id": p.ID, "name": providerName(p)})
		}
		all := []isleLine{}
		for _, t := range s.Tasks {
			if t.Talk == wiped {
				continue
			}
			all = append(all, s.isleLine(t, names))
		}
		sort.SliceStable(all, func(i, j int) bool {
			if a, b := all[i].Ask != nil, all[j].Ask != nil; a != b { // 等点头的一定在里面，不会被新的挤没
				return a
			}
			return all[i].At.After(all[j].At)
		})
		if len(all) > 20 {
			all = all[:20]
		}
		out["tasks"], out["providers"], out["pick"], out["phones"] = all, ps, s.IslePick, len(s.Phones)
	})
	return out
}

func providerName(p Provider) string {
	switch p.Style {
	case "claude-code":
		return "Claude Code"
	case "codex":
		return "Codex"
	}
	return orDefault(p.ID, p.Model)
}

func (s *State) isleLine(t Task, names map[string]string) isleLine {
	l := isleLine{ID: t.ID, Title: t.Title, State: t.State, Watch: t.Watch != nil, Talk: talkKey(t.Talk), Next: t.NextAt, At: t.Created}
	if !t.PC {
		l.From = orDefault(names[t.Phone], "iPhone")
	}
	if t.Schedule.Kind == "daily" || t.Schedule.Kind == "weekly" {
		l.Kind = t.Schedule.Kind
	}
	if n := len(t.Words); n > 0 && t.Words[n-1].At.After(l.At) {
		l.At = t.Words[n-1].At
	}
	if r := latest(s.Runs, t.ID); r != nil {
		one := s.isleRun(*r, 40)
		if n := []rune(one.Summary); len(n) > 1200 {
			one.Summary = string(n[:1200]) + "…"
		}
		l.Run, l.Seen = &one, t.Seen == r.ID
		for _, at := range []time.Time{r.Started, r.Ended} {
			if at.After(l.At) {
				l.At = at
			}
		}
	}
	for _, a := range s.Approvals {
		if a.Task == t.ID && a.State == "pending" && time.Now().Before(a.Expires) {
			l.Ask = &isleAsk{a.ID, orDefault(a.Detail["question"], a.Detail["title"])}
			break
		}
	}
	return l
}

func (s *State) isleRun(r Run, most int) isleRun {
	one := isleRun{ID: r.ID, State: r.State, Wait: r.Wait, Started: r.Started, Ended: r.Ended, Summary: r.Summary, Error: r.Error, Files: append([]string{}, r.Files...), Steps: [][2]string{}}
	for _, e := range s.Events {
		if e.Run != r.ID || e.Kind != "step" || e.Act == "say" { // 补的那句另外摆成一句话
			continue
		}
		if e.Act == "" {
			one.Steps = append(one.Steps, [2]string{"note", e.Text})
		} else {
			one.Steps = append(one.Steps, [2]string{e.Act, e.Arg})
		}
	}
	if len(one.Steps) > most {
		one.Steps = one.Steps[len(one.Steps)-most:]
	}
	return one
}

// 点开一件：说过的话、每一回做了什么
func (h *Host) isleTask(id string) (map[string]any, error) {
	var out map[string]any
	h.st.Read(func(s *State) {
		names := map[string]string{}
		for _, p := range s.Phones {
			names[p.ID] = p.Name
		}
		for _, t := range s.Tasks {
			if t.ID != id {
				continue
			}
			words := append([]Word{}, t.Words...)
			if !t.PC { // 手机上交代的：头一句就是任务里写的
				words = append([]Word{{At: t.Created, Text: orDefault(t.Prompt, t.Title)}}, words...)
			}
			runs := []isleRun{}
			for _, r := range s.Runs {
				if r.Task == id {
					runs = append(runs, s.isleRun(r, 120))
				}
			}
			if len(runs) > 20 {
				runs = runs[len(runs)-20:]
			}
			out = map[string]any{"task": s.isleLine(t, names), "words": words, "runs": runs}
		}
	})
	if out == nil {
		return nil, errors.New("没有这个任务")
	}
	return out, nil
}

// 在岛上交代一件
func (h *Host) isleNew(text, provider, key string, files []string) (Task, error) {
	text = strings.TrimSpace(text)
	if text == "" {
		return Task{}, errors.New("请输入要做什么")
	}
	if len([]rune(text)) > 20_000 {
		return Task{}, errors.New("内容太长")
	}
	phone := pcOwner
	h.st.Read(func(s *State) {
		if len(s.Phones) == 1 { // 只配了一台：就是对方自己的手机，那头也看得到。配了好几台的分不清是谁的，留在电脑上
			phone = s.Phones[0].ID
		}
		ok := false
		for _, p := range s.Providers {
			ok = ok || p.ID == provider
		}
		if !ok && len(s.Providers) > 0 {
			provider = s.Providers[0].ID
		}
	})
	if provider == "" {
		return Task{}, errors.New("请先选择执行任务的 AI")
	}
	if old := h.sentBefore(phone, key); old != nil { // 回话丢了又发来一遍：还是原来那件，文件也不用再抄
		return *old, nil
	}
	t := Task{Title: firstLine(text, 24), Prompt: text, Provider: provider, Schedule: Schedule{Kind: "once"}, PC: true, Key: key}
	word := Word{At: time.Now(), Text: text}
	for _, f := range files {
		word.Files = append(word.Files, filepath.Base(f))
	}
	t.Words = []Word{word}
	t.ID = randomID(8) // 先定下编号：文件要在开跑以前放进它的文件夹
	if len(files) > 0 {
		h.mu.Lock()
		if h.leaving {
			h.mu.Unlock()
			return Task{}, errors.New("后台正在退出，请稍后重试")
		}
		h.taking++
		h.mu.Unlock()
		defer func() { h.mu.Lock(); h.taking--; h.mu.Unlock() }()
		reals, err := h.notOurs(files)
		if err != nil {
			return Task{}, err
		}
		dir := workDir(h.st.Dir(), t.ID)
		note, err := takeFiles(files, reals, filepath.Join(dir, givenDir))
		if err != nil {
			os.RemoveAll(dir)
			return Task{}, err
		}
		t.Note = note
	}
	out, err := h.addTask(phone, t)
	if err != nil {
		os.RemoveAll(workDir(h.st.Dir(), t.ID))
		return Task{}, err
	}
	if out.ID != t.ID { // 两遍几乎同时到的：留先到的那件，刚抄的不要
		os.RemoveAll(workDir(h.st.Dir(), t.ID))
	}
	h.st.Do(func(s *State) error { s.IslePick = provider; return nil })
	return out, nil
}

const (
	givenDir   = "资料" // 丢进来的放这里：不跟做好的成品混在一起（成品只认任务文件夹最外面一层）
	givenBytes = 500 << 20
	givenFiles = 5000
)

func (h *Host) sentBefore(phone, key string) (old *Task) {
	h.st.Read(func(s *State) {
		for _, t := range s.Tasks {
			if key != "" && t.Key == key && t.Phone == phone {
				old = &t
			}
		}
	})
	return
}

// 每一份真正在哪（是链接的，找到它指着的那份）。Yowo 自己的数据（里面有密钥）不收；把它的上一级整个拖进来也不收：会一路抄到自己头上
func (h *Host) notOurs(paths []string) (reals []string, err error) {
	ours, err := filepath.EvalSymlinks(h.st.Dir())
	if err != nil {
		return nil, err
	}
	for _, p := range paths {
		real, err := filepath.EvalSymlinks(p)
		if err != nil {
			return nil, fmt.Errorf("未能读取「%s」", filepath.Base(p))
		}
		if holds(ours, real) || holds(real, ours) {
			return nil, errors.New("无法添加 Yowo 自己的数据文件夹")
		}
		reals = append(reals, real)
	}
	return reals, nil
}

// p 是不是 dir 自己，或者在它里面。照文件本身认，不照字面：Mac、Windows 的磁盘不分大小写，换个写法还是同一份
func holds(dir, p string) bool {
	d, err := os.Stat(dir)
	if err != nil {
		return false
	}
	for {
		if i, err := os.Stat(p); err == nil && os.SameFile(d, i) {
			return true
		}
		up := filepath.Dir(p)
		if up == p {
			return false
		}
		p = up
	}
}

var errTooMuch = errors.New("文件太多或太大（最多 500 MB、5000 个）")

// 丢进来的文件抄一份给它做：原件不动。回一段说明，写清楚哪份是从哪来的
func takeFiles(paths, reals []string, to string) (string, error) {
	if len(paths) > 200 {
		return "", errTooMuch
	}
	if err := os.MkdirAll(to, 0o700); err != nil {
		return "", errors.New("未能存储文件，请检查磁盘空间")
	}
	left, count, skipped := int64(givenBytes), 0, 0
	var said []string
	for i, p := range paths {
		real := reals[i]
		if !filepath.IsAbs(p) {
			return "", fmt.Errorf("未能读取「%s」", filepath.Base(p))
		}
		info, err := os.Stat(real)
		if err != nil {
			return "", fmt.Errorf("未能读取「%s」", filepath.Base(p))
		}
		name := freeName(to, filepath.Base(p))
		if err := copyTree(real, filepath.Join(to, name), info, &left, &count, &skipped); err != nil {
			if errors.Is(err, errTooMuch) {
				return "", err
			}
			return "", fmt.Errorf("未能读取「%s」", filepath.Base(p))
		}
		if len(said) < 60 {
			said = append(said, fmt.Sprintf("- %s/%s（原件：%s）", givenDir, name, p))
		}
	}
	if skipped > 0 {
		said = append(said, fmt.Sprintf("（里面有 %d 个链接没有抄，需要的话告诉用户）", skipped))
	}
	return "\n\n用户交来的文件，已经抄了一份放在当前文件夹的「" + givenDir + "」里：\n" + strings.Join(said, "\n") +
		"\n读和改都用抄来的这份。做好的成品直接放在当前文件夹，不要放进「" + givenDir + "」。用户要你整理、移动、改名或删除原件时，才对原件的路径动手；删除要移到回收站，不要直接抹掉。", nil
}

// 重名的往后排：报告.docx、报告 (2).docx
func freeName(dir, name string) string {
	ext := filepath.Ext(name)
	stem := strings.TrimSuffix(name, ext)
	for n, now := 2, name; ; n++ {
		if _, err := os.Lstat(filepath.Join(dir, now)); err != nil {
			return now
		}
		now = fmt.Sprintf("%s (%d)%s", stem, n, ext)
	}
}

func copyTree(from, to string, info fs.FileInfo, left *int64, count, skipped *int) error {
	if !info.IsDir() {
		return copyOne(from, to, info, left, count)
	}
	return filepath.WalkDir(from, func(p string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		rel, err := filepath.Rel(from, p)
		if err != nil {
			return err
		}
		switch {
		case d.IsDir():
			if *count++; *count > givenFiles {
				return errTooMuch
			}
			return os.MkdirAll(filepath.Join(to, rel), 0o700)
		case !d.Type().IsRegular(): // 里面的链接不跟过去
			*skipped++
			return nil
		}
		i, err := d.Info()
		if err != nil {
			return err
		}
		return copyOne(p, filepath.Join(to, rel), i, left, count)
	})
}

func copyOne(from, to string, info fs.FileInfo, left *int64, count *int) error {
	if !info.Mode().IsRegular() {
		return errors.New("不是普通文件")
	}
	if *count++; *count > givenFiles || info.Size() > *left {
		return errTooMuch
	}
	in, err := os.Open(from)
	if err != nil {
		return err
	}
	defer in.Close()
	out, err := os.OpenFile(to, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0o600)
	if err != nil {
		return err
	}
	n, err := io.Copy(out, io.LimitReader(in, *left+1)) // 抄的时候还在变大的也拦得住
	*left -= n
	if e := out.Close(); err == nil {
		err = e
	}
	if err == nil && *left < 0 {
		err = errTooMuch
	}
	return err
}

// 这一回交出来的文件在这台电脑上的路径：只认记录里有的、普通的
func (h *Host) madeFiles(run string, names []string) ([]string, error) {
	ok := map[string]bool{}
	h.st.Read(func(s *State) {
		for _, r := range s.Runs {
			if r.ID == run {
				for _, f := range r.Files {
					ok[f] = true
				}
			}
		}
	})
	var out []string
	for _, n := range names {
		if !ok[n] || n != filepath.Base(n) || strings.ContainsAny(n, `/\\:`) {
			return nil, errors.New("没有这个文件")
		}
		p := filepath.Join(h.st.Dir(), "runs", filepath.Base(run), n)
		if i, err := os.Lstat(p); err != nil || !i.Mode().IsRegular() {
			return nil, errors.New("文件已移除")
		}
		out = append(out, p)
	}
	return out, nil
}

// 纸上露出来的那几行：文字类的读开头，Word 取正文，别的不读
func peek(path string) string {
	const most = 1500
	switch strings.ToLower(filepath.Ext(path)) {
	case ".md", ".txt", ".csv", ".tsv", ".json", ".log", ".html", ".htm", ".py", ".js", ".ts", ".go", ".swift", ".css", ".yaml", ".yml":
		f, err := os.Open(path)
		if err != nil {
			return ""
		}
		defer f.Close()
		b, _ := io.ReadAll(io.LimitReader(f, most))
		for i := 0; i < 3 && len(b) > 0 && !utf8.Valid(b); i++ { // 正好切在一个字中间
			b = b[:len(b)-1]
		}
		if !utf8.Valid(b) {
			return ""
		}
		return strings.TrimPrefix(string(b), "\ufeff")
	case ".docx":
		f, err := os.Open(path)
		if err != nil {
			return ""
		}
		defer f.Close()
		i, err := f.Stat()
		if err != nil {
			return ""
		}
		return docxText(f, i.Size(), most)
	}
	return ""
}

// Word 的正文，一段一行
func docxText(r io.ReaderAt, size int64, most int) string {
	if size > 60<<20 { // 特别大的不拆
		return ""
	}
	z, err := zip.NewReader(r, size)
	if err != nil {
		return ""
	}
	f, err := z.Open("word/document.xml")
	if err != nil {
		return ""
	}
	defer f.Close()
	var b strings.Builder
	in := false
	for d := xml.NewDecoder(io.LimitReader(f, 32<<20)); b.Len() < most; {
		t, err := d.Token()
		if err != nil {
			break
		}
		switch x := t.(type) {
		case xml.StartElement:
			in = x.Name.Local == "t"
		case xml.EndElement:
			in = false
			if x.Name.Local == "p" {
				b.WriteByte('\n')
			}
		case xml.CharData:
			if in {
				b.Write(x[:min(len(x), most-min(most, b.Len())+4)])
			}
		}
	}
	return strings.TrimSpace(strings.ToValidUTF8(b.String(), ""))
}

// ———— 岛的窗口：后台开着它就开着，后台停了它也停 ————
// 窗口两种：isle_windows.go、isle_darwin.go。下面这几样两边一样

const isleW, isleH = 640, 700 // 岛最大能展开到这么大（按 100% 缩放算）

// 那一页要窗口做的事
type isleWant struct {
	Region [][4]int // 岛现在占着的几块：左、上、宽、高
	Bye    bool     // 一次性码过期了：关掉重来
	ID     string   // 打开哪一件：回话时原样带回
	Calm   bool     // 收起来了：把焦点还给刚才用着的程序
	Drag   *isleFiles
	Open   *isleFiles
}
type isleFiles struct {
	Run   string
	Names []string
}

type isleLink func(op string, body map[string]string) (string, error)

// 文件在哪
func (ask isleLink) paths(f *isleFiles) ([]string, error) {
	out, err := ask("isle_file", map[string]string{"run": f.Run, "names": strings.Join(f.Names, "\n")})
	return lines(out), err
}

// 叫那一页做什么（见 isle.html 最后的 window.yowo）
func isleCall(name string, v ...any) string {
	b, _ := json.Marshal(v)
	return "window.yowo&&yowo." + name + "(..." + string(b) + ")"
}

// 岛那个进程一开头：只开一个；跟后台要一次性码，那一页拿它换口令
func isleEnter(dir string, port int, token string) (unlock func(), ask isleLink, code string, err error) {
	unlock, err = lockFile(filepath.Join(dir, "isle.lock"))
	for i := 0; i < 20 && errors.Is(err, errLocked); i++ { // 上一个可能正在退
		time.Sleep(250 * time.Millisecond)
		unlock, err = lockFile(filepath.Join(dir, "isle.lock"))
	}
	if err != nil {
		return
	}
	ask = func(op string, body map[string]string) (string, error) { return askRunning(port, token, op, body) }
	code, err = ask("ticket", nil)
	for i := 0; i < 40 && errors.Is(err, errNotRunning); i++ { // 后台正在开
		time.Sleep(250 * time.Millisecond)
		code, err = ask("ticket", nil)
	}
	if err != nil {
		unlock()
	}
	return
}

// 后台没了，岛也收：不留一个点了没反应的。等到连不上了才回来
func (ask isleLink) watch() {
	for bad := 0; bad < 4; time.Sleep(4 * time.Second) {
		if _, err := ask("status", nil); err != nil { // 连不上，或者那个端口上已经是别的程序
			bad++
		} else {
			bad = 0
		}
	}
}

// 能直接打开的。能自己跑起来的（脚本、程序）不直接开，只在文件夹里指给人看
func plainFile(p string) bool {
	switch strings.ToLower(filepath.Ext(p)) {
	case ".md", ".txt", ".csv", ".tsv", ".json", ".log", ".pdf", ".doc", ".docx", ".xls", ".xlsx", ".ppt", ".pptx", ".rtf", ".odt", ".ods", ".odp",
		".png", ".jpg", ".jpeg", ".gif", ".webp", ".bmp", ".heic", ".mp3", ".m4a", ".wav", ".mp4", ".mov", ".zip", ".ics", ".vcf", ".html", ".htm":
		return true
	}
	return false
}

func (h *Host) isleOn() (on bool) {
	h.st.Read(func(s *State) { on = !s.IsleOff })
	return
}

func (h *Host) isleKick() {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.isleStop != nil {
		h.isleStop()
	}
}

func (h *Host) isleLoop(ctx context.Context, port string) {
	if !isleCan {
		return
	}
	exe, err := os.Executable()
	if err != nil {
		return
	}
	for bad := 0; ctx.Err() == nil; {
		one, stop := context.WithCancel(ctx)
		h.mu.Lock()
		h.isleStop = stop // 开关一动：正开着的关掉，关着的马上去看
		h.mu.Unlock()
		h.mu.Lock()
		h.isleBad = bad >= 4
		h.mu.Unlock()
		if !h.isleOn() || bad >= 4 { // 连着几次一开就倒（没装网页组件、没有桌面）：不再试，等开关再动
			<-one.Done()
			bad = 0
			continue
		}
		began := time.Now()
		cmd := exec.CommandContext(one, exe, "isle", "-data", h.st.Dir(), "-port", port)
		cmd.Stdout, cmd.Stderr = os.Stdout, os.Stderr
		detach(cmd)
		err := cmd.Run()
		if one.Err() == nil {
			if time.Since(began) > time.Minute {
				bad = 0
			}
			bad++
			fmt.Println("屏幕顶上的岛停了：", err)
			select {
			case <-one.Done():
			case <-time.After(time.Duration(bad) * 2 * time.Second):
			}
		}
		stop()
	}
}
