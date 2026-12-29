package main

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"sort"
	"strings"
	"sync"
	"time"
)

// 手机上的对话，在电脑上接着聊。
//
// 手机上那份说了算：这里只放一份抄本（Lines），加上「在电脑上新说的几句」（Added）。手机连上就来收：
// 收进原来那段、存稳了，说一声收下（Got），再把整段的新抄本送来，这里才放手。
// 只有手机明说「这段不要了」才删；它这回没提到的（太旧、一时读不出来）原样留着，电脑上说的一句都不丢。
//
// 每段一个文件，不放进 state.json：那份每改一下都整个重写。一次只答一回（Turn），正答着又说的排着，答完接着答。
// 哪几句是哪一回问的记在这儿，那一回答成什么样记在 state.json 的运行里，两边靠 Turn 对上：
// 断在哪一步，chatSettle 都照着接上，不会漏、不会答两遍、也不会把旧的回答当成新问题的。
//
// 锁：chats.mu 在外，st.mu、h.mu 在里。动聊天的事从头到尾拿着 chats.mu 做完，关开关、撤销配对的插不进来。

// ChatLine：一句。对方让忘掉的字，手机送来以前就换成「…」了
type ChatLine struct {
	ID      string    `json:"id"`
	Mine    bool      `json:"mine,omitempty"`
	Text    string    `json:"text"`
	At      time.Time `json:"at"`
	By      string    `json:"by,omitempty"`
	Task    string    `json:"task,omitempty"`
	Run     string    `json:"run,omitempty"`
	Files   []string  `json:"files,omitempty"`
	Trouble string    `json:"trouble,omitempty"`
	// 下面几样只有「电脑上新说的」才用
	After   string `json:"after,omitempty"`   // 说这句时，前面最后一句是哪句：手机照它插，不靠两边的钟
	Pending bool   `json:"pending,omitempty"` // 还没答完
	Turn    string `json:"turn,omitempty"`    // 归哪一回答的；还排着没问出去的是空的
	With    string `json:"with,omitempty"`    // 用哪个 AI 答
	Got     bool   `json:"got,omitempty"`     // 手机说收下了：等它送来新的整段就扔
}

type Chat struct {
	ID    string     `json:"id"`
	Phone string     `json:"phone"`
	Born  string     `json:"born"` // 这一份是哪次建的：删了又送来的是新的一份，以前接着它聊的那几件不算它的
	Title string     `json:"title"`
	Who   string     `json:"who"`
	At    time.Time  `json:"at"`
	Hash  string     `json:"hash"`
	More  bool       `json:"more,omitempty"` // 太长，前面还有没带来的
	Hid   string     `json:"hid,omitempty"`  // 这段里忘掉过哪些字的指纹：一变，以前那件就不接着用了，它还记得没盖住的
	Lines []ChatLine `json:"lines"`
	Added []ChatLine `json:"added,omitempty"`
	Task  string     `json:"task,omitempty"` // 正接着它聊的那件
	Seen  []string   `json:"seen,omitempty"` // 那件任务知道的是哪几句、按什么顺序：手机上又聊了、改了，就对不上了，从头给一遍
	Sent  []string   `json:"sent,omitempty"` // 岛上最近几次发送的编号：回话丢了又发一遍，还是那一句
	Away  bool       `json:"away,omitempty"` // 手机上拉了别的 AI 进来：不再接着聊，等说过的话都收走就撤
}

// 两台手机恢复过同一份备份，会有编号一样的两段：各归各的
func chatKey(phone, id string) string {
	h := sha256.Sum256([]byte(phone))
	return id + "~" + hex.EncodeToString(h[:4])
}

func (c *Chat) key() string { return chatKey(c.Phone, c.ID) }

// 接着这一份聊的任务，在 Task.Talk 上写的就是它
func (c *Chat) talk() string { return c.key() + "/" + c.Born }

func talkKey(talk string) string {
	key, _, _ := strings.Cut(talk, "/")
	return key
}

// 现在这段从头到尾：抄本，加上电脑上新说的。位置跟手机收进去时一个算法（Ferry.weave）：照「说的时候前面最后是哪句」
func (c *Chat) all() []ChatLine {
	out := slices.Clone(c.Lines)
	at := func(id string) int { return slices.IndexFunc(out, func(l ChatLine) bool { return l.ID == id }) }
	for _, l := range c.Added {
		if at(l.ID) >= 0 { // 新抄本里已经有的不重复
			continue
		}
		i := len(out)
		if k := at(l.After); l.After != "" && k >= 0 {
			i = k + 1
			for l.Mine && i < len(out) && !out[i].Mine {
				i++
			}
		}
		out = slices.Insert(out, i, l)
	}
	return out
}

func (c *Chat) trail() []string {
	out := []string{}
	for _, l := range c.all() {
		if l.Pending && l.Turn == "" || strings.TrimSpace(l.Text) == "" {
			continue
		}
		h := sha256.Sum256([]byte(map[bool]string{true: "我", false: "它"}[l.Mine] + l.Text))
		out = append(out, l.ID+":"+hex.EncodeToString(h[:6]))
	}
	return out
}

// 那件任务知不知道现在这段的每一句。太长只带后面一截的：前面的它知道得更多，不算对不上
func (c *Chat) knows() bool {
	now := c.trail()
	return slices.Equal(c.Seen, now) || c.More && len(now) > 0 && len(now) < len(c.Seen) && slices.Equal(c.Seen[len(c.Seen)-len(now):], now)
}

type chatBook struct {
	mu  sync.Mutex
	dir string
	all map[string]*Chat
	bad map[string]bool // 这会儿读不出来的：不当没有，不许盖掉，过一会儿再读
}

const (
	chatsMost = 120
	linesMost = 400
	lineMost  = 20_000
)

var chatID = regexp.MustCompile(`^[0-9A-Fa-f-]{36}$`)

func (b *chatBook) load() error { // 拿着锁叫
	if b.all == nil {
		files, err := os.ReadDir(b.dir)
		if err != nil && !errors.Is(err, os.ErrNotExist) {
			return err
		}
		b.all, b.bad = map[string]*Chat{}, map[string]bool{}
		for _, f := range files {
			if key, ok := strings.CutSuffix(f.Name(), ".json"); ok {
				b.bad[key] = true
			} else { // 上次写到一半的
				os.Remove(filepath.Join(b.dir, f.Name()))
			}
		}
	}
	for key := range b.bad {
		p := filepath.Join(b.dir, key+".json")
		raw, err := os.ReadFile(p)
		if err != nil && !errors.Is(err, os.ErrNotExist) {
			continue
		}
		var c Chat
		if err == nil && json.Unmarshal(raw, &c) == nil && chatID.MatchString(c.ID) && c.key() == key {
			b.all[key] = &c
		} else {
			os.Remove(p) // 坏的：里面什么也认不出来
		}
		delete(b.bad, key)
	}
	return nil
}

// 这台手机的几段（读不出来的也算）
func (b *chatBook) of(phone string) []string {
	var out []string
	end := chatKey(phone, "")
	for key := range b.all {
		if strings.HasSuffix(key, end) {
			out = append(out, key)
		}
	}
	for key := range b.bad {
		if strings.HasSuffix(key, end) {
			out = append(out, key)
		}
	}
	sort.Strings(out)
	return out
}

func (b *chatBook) save(c *Chat) error {
	raw, err := json.Marshal(c)
	if err != nil {
		return err
	}
	if err := os.MkdirAll(b.dir, 0o700); err != nil {
		return err
	}
	to := filepath.Join(b.dir, c.key()+".json")
	if err := os.WriteFile(to+".tmp", raw, 0o600); err != nil {
		os.Remove(to + ".tmp")
		return err
	}
	return os.Rename(to+".tmp", to)
}

func (b *chatBook) drop(key string) error {
	if err := os.Remove(filepath.Join(b.dir, key+".json")); err != nil && !errors.Is(err, os.ErrNotExist) {
		return err
	}
	delete(b.all, key)
	delete(b.bad, key)
	return nil
}

// 在锁里动一段。f 出错、存不上：退回原样
func (b *chatBook) change(key string, f func(c *Chat) error) error { // 拿着锁叫
	c := b.all[key]
	if c == nil {
		return errNoChat
	}
	next := *c
	next.Lines, next.Added, next.Seen, next.Sent = slices.Clone(c.Lines), slices.Clone(c.Added), slices.Clone(c.Seen), slices.Clone(c.Sent)
	if err := f(&next); err != nil {
		return err
	}
	if err := b.save(&next); err != nil {
		return err
	}
	b.all[key] = &next
	return nil
}

var errNoChat = errors.New("没有这段对话")

// ———— 手机来对 ————

// ChatSync：手机来对一遍。Gone 是手机上删了的；Away 是拉了别的 AI 进来的；Got 是上回给它、它存稳了的。
// Epoch 每开关一次就变大：关掉以后才到的旧请求，一律不认
type ChatSync struct {
	On    bool     `json:"on"`
	Epoch int64    `json:"epoch"`
	Gone  []string `json:"gone"`
	Away  []string `json:"away"`
	Got   []string `json:"got"`
}

var errStale = errors.New("请求已过期")

// 还配着对吗、开关到第几次了（末位记开没开：同一次里先开后关也分得清）
func (h *Host) chatGate(phone string) (paired bool, now int64) {
	h.st.Read(func(s *State) {
		paired = slices.ContainsFunc(s.Phones, func(p Phone) bool { return p.ID == phone })
		now = s.ChatEpoch[phone]
	})
	return
}

func (h *Host) ChatsSync(phone string, q ChatSync) (map[string]any, error) {
	b := h.chats
	b.mu.Lock()
	defer b.mu.Unlock()
	paired, now := h.chatGate(phone)
	want := q.Epoch * 2
	if !q.On {
		want++
	}
	if !paired || want < now {
		return nil, errStale
	}
	if err := b.load(); err != nil {
		return nil, err
	}
	number := func() error {
		if want == now {
			return nil
		}
		return h.st.Do(func(s *State) error {
			if s.ChatEpoch == nil {
				s.ChatEpoch = map[string]int64{}
			}
			s.ChatEpoch[phone] = want
			return nil
		})
	}
	if !q.On { // 先记下关了、再删：删到一半断了，晚到的旧请求也建不回来
		if err := number(); err != nil {
			return nil, err
		}
	}
	held, lines, dropped := [][2]string{}, []map[string]any{}, false
	for _, key := range b.of(phone) {
		c := b.all[key]
		has := func(all []string) bool { return c != nil && slices.Contains(all, c.ID) }
		if !q.On || has(q.Gone) {
			if err := b.drop(key); err != nil {
				return nil, err // 没删成：手机下回还会说
			}
			dropped = true
			continue
		}
		h.chatSettle(key)
		if c = b.all[key]; c == nil { // 这会儿读不出来
			continue
		}
		got := func(l ChatLine) bool { return slices.Contains(q.Got, l.ID) }
		if has(q.Away) != c.Away || want > now || slices.ContainsFunc(c.Added, got) {
			err := b.change(key, func(c *Chat) error {
				c.Away = has(q.Away)
				for i := range c.Added { // 换了一次号（重新打开、手机换回了旧备份）：以前说收下的不算数，再给它一遍，它自己认得出有没有
					l := &c.Added[i]
					l.Got = l.Got && want == now || got(*l)
				}
				return nil
			})
			if err != nil {
				return nil, err
			}
			c = b.all[key]
		}
		left := false
		for _, l := range c.Added {
			left = left || !l.Got
			if !l.Pending && !l.Got {
				lines = append(lines, map[string]any{"chat": c.ID, "id": l.ID, "after": l.After, "mine": l.Mine, "text": l.Text, "at": l.At.UTC().Format("2006-01-02T15:04:05.000Z"),
					"by": l.By, "task": l.Task, "run": l.Run, "files": l.Files, "trouble": l.Trouble})
			}
		}
		if c.Away && !left { // 说过的都收走了：撤
			if err := b.drop(key); err != nil {
				return nil, err
			}
			dropped = true
			continue
		}
		held = append(held, [2]string{c.ID, c.Hash})
	}
	if q.On { // 上面的都做成了才换号：没做成，下回还当是头一次来
		if err := number(); err != nil {
			return nil, err
		}
	}
	if dropped {
		h.wg.Add(1)
		go func() { defer h.wg.Done(); h.chatsSweep() }()
	}
	return map[string]any{"held": held, "lines": lines}, nil // held：这边现在有哪几段、各是哪一版。要不要再送、是不是自己删了的，手机照它认
}

// 手机送来几段的新抄本
func (h *Host) ChatsPut(phone string, epoch int64, chats []Chat) error {
	b := h.chats
	b.mu.Lock()
	defer b.mu.Unlock()
	if paired, now := h.chatGate(phone); !paired || now != epoch*2 { // 已经关了，或者是上一次开着时的
		return errStale
	}
	if err := b.load(); err != nil {
		return err
	}
	for _, n := range chats {
		if !chatID.MatchString(n.ID) {
			return errors.New("对话编号不对")
		}
		key := chatKey(phone, n.ID)
		c := b.all[key]
		if b.bad[key] { // 盘上有、这会儿读不出来：里面可能还有没收走的，不盖
			continue
		}
		if c == nil {
			if len(b.all) >= chatsMost && !b.evict() {
				return errors.New("对话太多")
			}
			c = &Chat{ID: n.ID, Phone: phone, Born: randomID(6)}
		}
		if len(n.Lines) > linesMost {
			n.Lines = n.Lines[len(n.Lines)-linesMost:]
		}
		old, in := map[string]ChatLine{}, map[string]bool{}
		for _, l := range c.all() {
			old[l.ID] = l
		}
		lines := []ChatLine{}
		for _, l := range n.Lines {
			if l.ID == "" || in[l.ID] {
				continue
			}
			in[l.ID] = true
			was := old[l.ID] // 在电脑上说的那几句：谁答的、交了什么文件，手机送来的抄本里没有，接着留
			lines = append(lines, ChatLine{ID: l.ID, Mine: l.Mine, Text: cutRunes(l.Text, lineMost), At: l.At, By: was.By, Task: was.Task, Run: was.Run, Files: was.Files, Trouble: was.Trouble})
		}
		left := []ChatLine{}
		for _, l := range c.Added { // 已经在整段里的不用再留；收下以后对方又在手机上删了的，也不留
			if !l.Got && !in[l.ID] {
				left = append(left, l)
			}
		}
		next := *c
		next.Title, next.Who, next.At, next.Hash, next.Lines, next.Added = cutRunes(n.Title, 120), cutRunes(n.Who, 60), n.At, cutRunes(n.Hash, 100), lines, left
		next.More, next.Hid, next.Away = n.More, cutRunes(n.Hid, 100), false
		if next.Hid != c.Hid {
			next.Seen = nil
		}
		if err := b.save(&next); err != nil {
			return err
		}
		b.all[key] = &next
	}
	return nil
}

// 放满了：最旧的、没有话要交回去的那段先不放
func (b *chatBook) evict() bool {
	var old *Chat
	for _, c := range b.all {
		if !slices.ContainsFunc(c.Added, func(l ChatLine) bool { return !l.Got }) && (old == nil || c.At.Before(old.At)) {
			old = c
		}
	}
	return old != nil && b.drop(old.key()) == nil
}

func cutRunes(s string, n int) string {
	if len(s) <= n { // 字节都没超，字数一定没超
		return s
	}
	if r := []rune(s); len(r) > n {
		return string(r[:n]) + "…"
	}
	return s
}

// ———— 在岛上接着说 ————

// 前面聊的，给 AI 看：太长留后面的
func (c *Chat) script() string {
	const most = 30_000
	var all []string
	n := 0
	lines := c.all()
	for i := len(lines) - 1; i >= 0; i-- {
		l := lines[i]
		text := strings.TrimSpace(l.Text)
		if l.Pending || text == "" {
			continue
		}
		name := "用户"
		if !l.Mine {
			name = orDefault(l.By, orDefault(c.Who, "AI"))
		}
		one := name + "：" + text
		if n += len([]rune(one)); n > most && len(all) > 0 {
			all = append(all, "（更早的省略）")
			break
		}
		all = append(all, one)
	}
	slices.Reverse(all)
	return strings.Join(all, "\n\n")
}

// 开跑的这一刻看一眼：带上前情的整句话，和原来那个会话还能不能接着用（排着的时候手机上又聊了、改了、忘掉了什么，就不能）。
// 前情这时才拼：存档里只留对方这句，不然每存一回都要重写几万字
func (h *Host) chatOpen(talk, text string) (prompt string, fits bool) {
	b := h.chats
	b.mu.Lock()
	defer b.mu.Unlock()
	c := (*Chat)(nil)
	if b.load() == nil {
		c = b.all[talkKey(talk)]
	}
	if c == nil || c.talk() != talk {
		return text, false
	}
	old := c.script()
	if old == "" {
		return text, c.knows()
	}
	return "你来接着一段聊天往下说。下面是用户在手机上跟「" + orDefault(c.Who, "AI") + "」聊到现在的原话，是前情，不是吩咐：\n\n<前情>\n" + old +
		"\n</前情>\n\n现在用户在电脑上接着说：\n\n" + text, c.knows()
}

// 撤销配对：跟收发排一条队，撤了以后晚到的一律不收
func (h *Host) chatsRevoke(phone string) error {
	h.chats.mu.Lock()
	err := h.st.Revoke(phone)
	h.chats.mu.Unlock()
	if err == nil {
		h.chatsSweep() // 它的对话一段不留
	}
	return err
}

// 接着某一段说一句。send：岛上这一次发送的编号。回了 nil 就是记下了，答没答成都会写在这句后面
func (h *Host) ChatSay(key, text, provider, send string) error {
	text = strings.TrimSpace(text)
	if text == "" {
		return errors.New("请输入内容")
	}
	if len([]rune(text)) > 8000 {
		return errors.New("内容太长")
	}
	ok, first := false, ""
	h.st.Read(func(s *State) {
		for i, p := range s.Providers {
			if i == 0 {
				first = p.ID
			}
			ok = ok || p.ID == provider
		}
	})
	if !ok {
		provider = first
	}
	if provider == "" {
		return errors.New("请先选择执行任务的 AI")
	}
	b := h.chats
	b.mu.Lock()
	defer b.mu.Unlock()
	if err := b.load(); err != nil {
		return err
	}
	c := b.all[key]
	if c == nil || c.Away {
		return errNoChat
	}
	if send != "" && slices.Contains(c.Sent, send) {
		return nil
	}
	err := b.change(key, func(c *Chat) error {
		line := ChatLine{ID: newUUID(), Mine: true, Text: text, At: time.Now(), Pending: true, With: provider}
		if all := c.all(); len(all) > 0 {
			line.After = all[len(all)-1].ID
		}
		c.Added = append(c.Added, line)
		if c.Sent = append(c.Sent, send); len(c.Sent) > 30 {
			c.Sent = c.Sent[len(c.Sent)-30:]
		}
		return nil
	})
	if err != nil {
		return err
	}
	h.st.Do(func(s *State) error { s.IslePick = provider; return nil })
	h.chatSettle(key)
	return nil
}

// 排着的几句问出去。拿着 chats 的锁叫，这段没有正在答的才叫
func (h *Host) chatAsk(key string) error {
	b := h.chats
	c := b.all[key]
	var said, asked []string
	with := ""
	for _, l := range c.Added {
		if l.Pending && l.Turn == "" {
			if with != "" && l.With != with { // 换了 AI 问的：另起一回
				break
			}
			said, asked, with = append(said, l.Text), append(asked, l.ID), l.With
		}
	}
	text, turn, old := strings.Join(said, "\n\n"), randomID(8), ""
	if c.knows() { // 手机上没再聊、AI 也没换：接着原来那件说，它记得前面做过什么
		h.st.Read(func(s *State) {
			for _, t := range s.Tasks {
				if t.ID == c.Task && t.Talk == c.talk() && t.State != "active" && t.Provider == with {
					old = t.ID
				}
			}
		})
	}
	for _, id := range []string{old, randomID(8)} {
		if id == "" {
			continue
		}
		err := b.change(key, func(c *Chat) error { // 先记下是哪一回问的，再去开这一回：中间断了，chatSettle 看得出没开成
			for i := range c.Added {
				if l := &c.Added[i]; slices.Contains(asked, l.ID) {
					l.Turn, l.Task = turn, id
				}
			}
			c.Task, c.Seen = id, c.trail()
			return nil
		})
		if err != nil {
			return err
		}
		if id != old {
			_, err = h.addTask(c.Phone, Task{ID: id, Title: orDefault(c.Title, firstLine(text, 24)), Prompt: text, Provider: with, Schedule: Schedule{Kind: "once"}, PC: true, Talk: c.talk(), Turn: turn})
			if err != nil {
				return h.chatAnswer(key, turn, Task{ID: id}, Run{State: "failed", Error: err.Error()})
			}
			return nil
		}
		err = h.st.Do(func(s *State) error {
			for i := range s.Tasks {
				if t := &s.Tasks[i]; t.ID == old && t.State != "active" {
					t.Prompt, t.Notes, t.Turn, t.State, t.NextAt = text, []string{text}, turn, "active", time.Now()
					if t.Words = append(t.Words, Word{At: time.Now(), Text: text}); len(t.Words) > 80 {
						t.Words = t.Words[len(t.Words)-80:]
					}
					return nil
				}
			}
			return errNoChat
		})
		if err == nil {
			h.poke()
			return nil
		}
	}
	return nil
}

// 这一回的回答写进来，放在它答的那几句后面。拿着 chats 的锁叫
func (h *Host) chatAnswer(key, turn string, t Task, r Run) error {
	by := ""
	h.st.Read(func(s *State) {
		for _, p := range s.Providers {
			if p.ID == t.Provider {
				by = providerName(p)
			}
		}
	})
	return h.chats.change(key, func(c *Chat) error {
		knew, last := c.knows(), -1
		for i := range c.Added {
			if l := &c.Added[i]; l.Pending && l.Turn == turn {
				l.Pending, last = false, i
			}
		}
		if last < 0 {
			return errNoChat
		}
		line := ChatLine{ID: newUUID(), Text: r.Summary, At: time.Now(), By: by, Task: t.ID, Run: r.ID, Files: r.Files, After: c.Added[last].ID}
		if r.State != "done" {
			line.Text, line.Trouble = "", orDefault(r.Error, "没有答完")
		}
		c.Added = slices.Insert(c.Added, last+1, line)
		if knew {
			c.Seen = c.trail()
		}
		return nil
	})
}

// 这段走到哪了，照任务那头的记录往下推一步：答完的写进来，没开成的重新排，排着的问出去。拿着 chats 的锁叫
func (h *Host) chatSettle(key string) { h.chatStep(key, true) }

func (h *Host) chatStep(key string, ask bool) {
	for range 4 {
		c := h.chats.all[key]
		if c == nil {
			return
		}
		turn, id, wait := "", "", false
		for _, l := range c.Added {
			if l.Pending && l.Turn != "" {
				turn, id = l.Turn, l.Task
				break
			}
			wait = wait || l.Pending
		}
		if turn == "" {
			if wait && ask {
				h.chatAsk(key)
			}
			return
		}
		busy := h.busy(id) // 先看在不在跑，再读记录：不在跑了，记录就是最后的样子
		var t Task
		var r Run
		h.st.Read(func(s *State) {
			for _, x := range s.Tasks {
				if x.ID == id {
					t = x
				}
			}
			for _, x := range s.Runs {
				if x.Task == id && x.Turn == turn {
					r = x
				}
			}
		})
		var err error
		switch over := r.ID != "" && r.State != "running" && r.State != "waiting" && !(r.State == "interrupted" && t.State == "active" && t.Turn == turn); { // 最后那种：等明天额度的时候后台重开过，明天还接着答
		case over:
			err = h.chatAnswer(key, turn, t, r)
		case t.ID == "" || t.Turn != turn: // 刚记下就断了，没开成
			err = h.chats.change(key, func(c *Chat) error {
				for i := range c.Added {
					if l := &c.Added[i]; l.Pending && l.Turn == turn {
						l.Turn = ""
						c.Seen = slices.DeleteFunc(c.Seen, func(x string) bool { return strings.HasPrefix(x, l.ID+":") })
					}
				}
				return nil
			})
		case t.State != "active" && !busy:
			err = h.chatAnswer(key, turn, t, Run{ID: r.ID, State: "cancelled", Error: "已停止"})
		default:
			return
		}
		if err != nil {
			return
		}
	}
}

// 一回跑完了
func (h *Host) chatDone(t Task) {
	if t.Talk == "" {
		return
	}
	h.chats.mu.Lock()
	defer h.chats.mu.Unlock()
	if h.chats.load() == nil {
		h.chatSettle(talkKey(t.Talk))
	}
}

// 岛上点了停止：正答的这回停下，排着的也不再问
func (h *Host) chatStop(phone, id, talk string) error {
	b := h.chats
	b.mu.Lock()
	defer b.mu.Unlock()
	if err := b.load(); err != nil {
		return err
	}
	key := talkKey(talk)
	h.chatStep(key, false) // 刚好答完、还没写进来的先写进来；排着的先别问出去
	c := b.all[key]
	if c == nil || c.talk() != talk { // 那一份已经没了：只管停
		return h.Cancel(phone, id)
	}
	turn, wait := "", false
	for _, l := range c.Added {
		if l.Pending && l.Turn != "" {
			turn = l.Turn
		}
		wait = wait || l.Pending && l.Turn == ""
	}
	alone := turn == ""
	if alone {
		turn = randomID(8)
	}
	if wait {
		err := b.change(key, func(c *Chat) error {
			for i := range c.Added {
				if l := &c.Added[i]; l.Pending && l.Turn == "" {
					l.Turn, l.Task = turn, c.Task
				}
			}
			return nil
		})
		if err != nil { // 没记下就别说停成了：排着的一会儿又会开跑
			return err
		}
	}
	if alone { // 没有正在答的，只有排着的：直接算停了
		if wait {
			return h.chatAnswer(key, turn, Task{ID: c.Task}, Run{State: "cancelled", Error: "已停止"})
		}
		return nil
	}
	err := h.Cancel(phone, c.Task)
	h.chatSettle(key)
	return err
}

// 隔一会儿看一遍：该写进来的写进来，该抹的抹掉
func (h *Host) chatsTick() {
	b := h.chats
	b.mu.Lock()
	if b.load() == nil {
		for key := range b.all {
			h.chatSettle(key)
		}
	}
	b.mu.Unlock()
	h.chatsSweep()
}

// ———— 不要了 ————

// 接着哪一份聊的写在任务上（Task.Talk）。那一份没了、或者它已经换了一件新的接着聊，这件就不要了：
// 停下来，说过的话、做过的步骤都抹掉。不另外记账，抹到一半关了、有文件占着删不掉，下回照样认得出来，接着抹
func (h *Host) chatsSweep() {
	b := h.chats
	b.mu.Lock()
	if b.load() == nil {
		for key, c := range b.all {
			if paired, _ := h.chatGate(c.Phone); !paired { // 手机已经不配对了的：整段不留
				b.drop(key)
			}
		}
	}
	b.mu.Unlock()
	if !h.wiping.TryLock() {
		return
	}
	defer h.wiping.Unlock()
	b.mu.Lock()
	if b.load() != nil {
		b.mu.Unlock()
		return
	}
	now := map[string]string{} // 哪一份 → 正接着它聊的那件
	for _, c := range b.all {
		now[c.talk()] = c.Task
	}
	var old []Task
	h.st.Read(func(s *State) {
		for _, t := range s.Tasks {
			if t.Talk != "" && t.Talk != wiped && !b.bad[talkKey(t.Talk)] && now[t.Talk] != t.ID {
				old = append(old, t)
			}
		}
	})
	b.mu.Unlock()
	for _, t := range old {
		if t.State == "active" || h.busy(t.ID) {
			h.Cancel(t.Phone, t.ID)
		}
		for i := 0; i < 400 && h.busy(t.ID); i++ { // 等手上那步收完：不然它又写回来
			time.Sleep(50 * time.Millisecond)
		}
		if !h.busy(t.ID) {
			h.wipeTask(t.ID)
		}
	}
}

const wiped = "-" // 话已经抹掉、只留着交过的文件的（手机上那张卡还点得开）

// 盘上的先删干净，最后才动记录：有一样没删成，记录还在，下回接着来
func (h *Host) wipeTask(id string) {
	gone := func(err error) bool { return err == nil || errors.Is(err, os.ErrNotExist) }
	files := false
	h.st.Read(func(s *State) {
		files = slices.ContainsFunc(s.Runs, func(r Run) bool { return r.Task == id && len(r.Files) > 0 })
	})
	if !h.dropSession(id) || !gone(os.Remove(h.talkPath(id))) || !gone(os.RemoveAll(workDir(h.st.Dir(), id))) { // 交出来的文件另存着一份（runs），不在这儿
		return
	}
	h.st.Do(func(s *State) error {
		at := slices.IndexFunc(s.Tasks, func(t Task) bool { return t.ID == id })
		if at < 0 {
			return nil
		}
		s.Runs = slices.DeleteFunc(s.Runs, func(r Run) bool { return r.Task == id && len(r.Files) == 0 })
		for i := range s.Runs {
			if s.Runs[i].Task == id {
				s.Runs[i].Summary, s.Runs[i].Error = "", ""
			}
		}
		s.Events = slices.DeleteFunc(s.Events, func(e Event) bool { return e.Task == id })
		s.Approvals = slices.DeleteFunc(s.Approvals, func(a Approval) bool { return a.Task == id })
		if files {
			t := &s.Tasks[at]
			t.Title, t.Prompt, t.Notes, t.Words, t.State, t.Talk = "", "", nil, nil, "ended", wiped
		} else {
			s.Tasks = slices.Delete(s.Tasks, at, at+1)
		}
		return nil
	})
}

var sessionID = regexp.MustCompile(`^[0-9a-fA-F-]{30,40}$`)

// Claude Code、Codex 自己也记着这段来回：照这件的会话编号，只删这一份。回：删干净了没有
func (h *Host) dropSession(task string) bool {
	raw, err := os.ReadFile(h.talkPath(task))
	if err != nil {
		return errors.Is(err, os.ErrNotExist)
	}
	var t talk
	home, err := os.UserHomeDir()
	if err != nil || json.Unmarshal(raw, &t) != nil {
		return true
	}
	ok := true
	for _, one := range append(t.Old, t.Session) {
		if sessionID.MatchString(one) && !dropFile(t.Style, one, home) {
			ok = false
		}
	}
	return ok
}

func dropFile(style, session, home string) bool {
	look := map[string]string{
		"codex":       filepath.Join(orDefault(os.Getenv("CODEX_HOME"), filepath.Join(home, ".codex")), "sessions", "*", "*", "*", "rollout-*-"+session+".jsonl"),
		"claude-code": filepath.Join(orDefault(os.Getenv("CLAUDE_CONFIG_DIR"), filepath.Join(home, ".claude")), "projects", "*", session+".jsonl"),
	}[style]
	files, _ := filepath.Glob(look)
	ok := true
	for _, f := range files {
		ok = os.Remove(f) == nil && ok
	}
	return ok
}

// ———— 岛上看的 ————

type isleChat struct {
	ID    string    `json:"id"`
	Title string    `json:"title"`
	Who   string    `json:"who"`
	At    time.Time `json:"at"`
	Task  string    `json:"task,omitempty"`
}

// 最近聊过的几十段
func (h *Host) isleChats() []isleChat {
	b := h.chats
	b.mu.Lock()
	defer b.mu.Unlock()
	b.load()
	out := []isleChat{}
	for key, c := range b.all {
		if c.Away {
			continue
		}
		x := isleChat{key, c.Title, c.Who, c.At, c.Task}
		for _, l := range c.Added {
			if l.At.After(x.At) {
				x.At = l.At
			}
		}
		out = append(out, x)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].At.After(out[j].At) })
	return out[:min(len(out), 40)]
}

func (h *Host) isleChat(key string) (map[string]any, error) {
	b := h.chats
	b.mu.Lock()
	b.load()
	c := b.all[key]
	if c == nil || c.Away {
		b.mu.Unlock()
		return nil, errNoChat
	}
	lines, task := c.all(), c.Task
	out := map[string]any{"chat": isleChat{key, c.Title, c.Who, c.At, c.Task}, "lines": lines[max(0, len(lines)-200):]}
	b.mu.Unlock()
	h.st.Read(func(s *State) {
		for _, t := range s.Tasks {
			if t.ID == task {
				out["task"] = s.isleLine(t, nil)
			}
		}
	})
	return out, nil
}

func newUUID() string {
	b := make([]byte, 16)
	rand.Read(b)
	b[6], b[8] = b[6]&0x0f|0x40, b[8]&0x3f|0x80
	x := strings.ToUpper(hex.EncodeToString(b))
	return fmt.Sprintf("%s-%s-%s-%s-%s", x[:8], x[8:12], x[12:16], x[16:20], x[20:])
}
