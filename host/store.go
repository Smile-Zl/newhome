package main

import (
	"crypto/ecdh"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"sort"
	"sync"
	"syscall"
	"time"
)

// 存的东西都在一个 state.json 里（单机、量不大）：写的时候先写临时文件再换上，断电也不坏
type State struct {
	Sealed      string            `json:"sealed,omitempty"` // 锁起来的密钥、密码（见 seal.go）：只在文件里有，读进来就放回各自的位置
	HostID      string            `json:"host_id"`
	Key         string            `json:"key"` // 这台机器的 X25519 私钥（base64）
	Phones      []Phone           `json:"phones"`
	Invites     []Invite          `json:"invites"`
	Providers   []Provider        `json:"providers"`
	Tasks       []Task            `json:"tasks"`
	Runs        []Run             `json:"runs"`
	Approvals   []Approval        `json:"approvals"`
	Events      []Event           `json:"events"`
	Seq         int64             `json:"seq"`
	Spent       map[string]int    `json:"spent"` // 每天用了多少 token：日期 → 数
	Pushes      map[string]PushTo `json:"pushes"`
	Revoked     []string          `json:"revoked"`                // 撤销过的手机编号：不准再拿来配对
	Relay       string            `json:"relay,omitempty"`        // 新家服务器（中转和推送；在电脑上设，手机改不了）
	RelaySecret string            `json:"relay_secret,omitempty"` // 在服务器上登记用的口令
	Admin       string            `json:"admin"`                  // 本机管理用的口令（pair、revoke、provider 跟运行中的后台说话）
	Bypass      bool              `json:"bypass,omitempty"`       // 电脑上打开了才准任务用「绕过权限」
	Playwright  bool              `json:"playwright,omitempty"`   // 电脑上打开了：Claude Code 用 Playwright 操作网页（要装 Node）
	Mail        *MailConf         `json:"mail,omitempty"`         // 邮箱（只读），在电脑上设
	Calendars   []string          `json:"calendars,omitempty"`    // 日历订阅链接（只读）
	IsleOff     bool              `json:"isle_off,omitempty"`     // 不在屏幕顶部显示（见 isle.go）
	ChatEpoch   map[string]int64  `json:"chat_epoch,omitempty"`   // 每台手机开关「在电脑上显示对话」到第几次了（见 chats.go）
	IslePick    string            `json:"isle_pick,omitempty"`    // 上次在岛上选的哪个 AI
}

type Phone struct {
	ID    string    `json:"id"`
	Name  string    `json:"name"`
	Pub   string    `json:"pub"`
	Added time.Time `json:"added"`
}

type PushTo struct {
	Token string `json:"token"`
}

type Invite struct {
	Code    string    `json:"code"`
	Expires time.Time `json:"expires"`
}

// 用哪家 AI：API 密钥（openai 兼容或 anthropic），或者这台机器上装好、用户自己登录的 claude / codex
type Provider struct {
	ID    string `json:"id"`
	Style string `json:"style"` // openai | anthropic | claude-code | codex
	Base  string `json:"base,omitempty"`
	Key   string `json:"key,omitempty"`
	Model string `json:"model,omitempty"`
}

type Schedule struct {
	Kind    string    `json:"kind"` // once | daily | weekly
	At      time.Time `json:"at,omitempty"`
	Hour    int       `json:"hour,omitempty"`
	Minute  int       `json:"minute,omitempty"`
	Weekday int       `json:"weekday,omitempty"` // 0 是周日
	TZ      string    `json:"tz,omitempty"`
}

// 盯着一个网页，直到出现（或不再出现）某段字、或者价格低于多少
type Watch struct {
	URL      string    `json:"url"`
	Contains string    `json:"contains,omitempty"`
	Gone     bool      `json:"gone,omitempty"`  // true：等这段字消失
	Below    float64   `json:"below,omitempty"` // 页面里 Near 附近的数字低于这个
	Near     string    `json:"near,omitempty"`
	Every    int       `json:"every"` // 几分钟看一次
	Until    time.Time `json:"until"`
	LastSeen string    `json:"last_seen,omitempty"`
}

type Task struct {
	ID       string    `json:"id"`
	Title    string    `json:"title"`
	Prompt   string    `json:"prompt,omitempty"`
	Provider string    `json:"provider,omitempty"`
	Schedule Schedule  `json:"schedule"`
	Watch    *Watch    `json:"watch,omitempty"`
	MaxTurns int       `json:"max_turns"`
	MaxTok   int       `json:"max_tokens"`
	Phone    string    `json:"phone"`
	Chat     string    `json:"chat,omitempty"` // 手机上从哪段对话交代的
	State    string    `json:"state"`          // active | paused | ended
	NextAt   time.Time `json:"next_at"`
	Created  time.Time `json:"created"`
	Key      string    `json:"key,omitempty"`       // 手机给的幂等键：同一个任务提交两次只算一个
	Mode     string    `json:"mode,omitempty"`      // 权限模式：auto 自动（默认）| manual 手动 | edits 接受编辑 | plan 计划 | bypass 绕过权限
	Notes    []string  `json:"notes,omitempty"`     // 手机上补的话，还没给它看的
	Talk     string    `json:"talk,omitempty"`      // 是接着手机上哪段对话聊的（见 chats.go）；空的是正经任务
	Turn     string    `json:"turn,omitempty"`      // 接着聊的：现在这回答的是哪一回问的
	PC       bool      `json:"pc,omitempty"`        // 在这台电脑的岛上交代的
	Note     string    `json:"note,omitempty"`      // 岛上丢进来的文件放在哪、怎么用：干活时接在 Prompt 后面，不给手机看
	Words    []Word    `json:"words,omitempty"`     // 说过的话，原样（Notes 是还没给它看的，看完就清）
	Seen     string    `json:"seen,omitempty"`      // 岛上看过哪一回的结果了
	ReadMail bool      `json:"read_mail,omitempty"` // 读过邮件或日历：以后每次运行往外连都先问（记在后台这边，任务删不掉）
}

type Run struct {
	ID      string    `json:"id"`
	Task    string    `json:"task"`
	State   string    `json:"state"`          // running | waiting | done | failed | cancelled | interrupted
	Wait    string    `json:"wait,omitempty"` // 等着的是什么：approval 等批准 | quota 今天额度用完（旧版本没有这一项）
	Started time.Time `json:"started"`
	Ended   time.Time `json:"ended,omitempty"`
	Summary string    `json:"summary,omitempty"`
	Error   string    `json:"error,omitempty"`
	Files   []string  `json:"files,omitempty"`
	Tokens  int       `json:"tokens"`
	Turn    string    `json:"turn,omitempty"` // 接着聊的：答的是哪一回问的（见 chats.go）
}

// 要她点头的一个动作：内容、去处都定死，批准只对这一份有效
type Approval struct {
	ID      string            `json:"id"`
	Run     string            `json:"run"`
	Task    string            `json:"task"`
	Kind    string            `json:"kind"` // save_file
	Detail  map[string]string `json:"detail"`
	State   string            `json:"state"` // pending | approved | denied | expired
	Expires time.Time         `json:"expires"`
}

type Event struct {
	Seq  int64     `json:"seq"`
	At   time.Time `json:"at"`
	Task string    `json:"task,omitempty"`
	Run  string    `json:"run,omitempty"`
	Kind string    `json:"kind"` // started | step | waiting | done | failed | cancelled | note
	Text string    `json:"text"`
	Act  string    `json:"act,omitempty"` // step：做了什么（见 talk.go），Arg 是对着什么
	Arg  string    `json:"arg,omitempty"`
}

type Store struct {
	mu   sync.Mutex
	dir  string
	s    State
	priv *ecdh.PrivateKey

	lock   string // 文件里锁好的那一串，和它里头是什么
	inside []byte
}

func Open(dir string) (*Store, error) {
	st := &Store{dir: dir}
	b, err := readWhole(filepath.Join(dir, "state.json"))
	switch {
	case err == nil:
		if err := json.Unmarshal(b, &st.s); err != nil {
			return nil, fmt.Errorf("state.json 读不出来：%w", err)
		}
	case errors.Is(err, os.ErrNotExist):
	default:
		return nil, err
	}
	if err := st.unseal(); err != nil {
		return nil, err
	}
	if err := st.settle(); err != nil {
		return nil, err
	}
	return st, nil
}

// 头一回用的：生成这台机器的钥匙和口令（只在内存里，存了才算数）
func (st *Store) settle() error {
	if st.s.Key == "" {
		k, err := ecdh.X25519().GenerateKey(rand.Reader)
		if err != nil {
			return err
		}
		st.s.Key = base64.StdEncoding.EncodeToString(k.Bytes())
		st.s.HostID = randomID(8)
	}
	raw, err := base64.StdEncoding.DecodeString(st.s.Key)
	if err != nil {
		return err
	}
	if st.priv, err = ecdh.X25519().NewPrivateKey(raw); err != nil {
		return err
	}
	if st.s.Spent == nil {
		st.s.Spent = map[string]int{}
	}
	if st.s.Pushes == nil {
		st.s.Pushes = map[string]PushTo{}
	}
	if st.s.Admin == "" {
		st.s.Admin = randomID(24)
	}
	if st.s.RelaySecret == "" {
		st.s.RelaySecret = randomID(24)
	}
	return nil
}

// 开着后台的那个进程启动时调用一次：上次没跑完就断了的记成中断，认领了没跑完的任务排好下一次
func (st *Store) Recover() error {
	err := st.Do(func(s *State) error {
		for i := range s.Runs {
			if r := &s.Runs[i]; r.State == "running" || r.State == "waiting" {
				r.State, r.Ended, r.Error = "interrupted", time.Now(), "后台重启，这次没跑完"
			}
		}
		for i := range s.Approvals {
			if s.Approvals[i].State == "pending" {
				s.Approvals[i].State = "expired"
			}
		}
		for i := range s.Tasks {
			t := &s.Tasks[i]
			if t.State != "active" || t.NextAt.Before(claimed) { // 12-28 以前写反了：跑到一半重启，每天的那种就再也不跑了
				continue
			}
			switch { // 认领了但没跑完：一次性的就算中断，重复的排到下一次
			case t.Watch != nil:
				t.NextAt = time.Now().Add(time.Duration(t.Watch.Every) * time.Minute)
			case t.Schedule.Kind == "daily" || t.Schedule.Kind == "weekly":
				if n, err := nextRepeat(t.Schedule, time.Now()); err == nil {
					t.NextAt = n
				} else {
					t.State = "ended"
				}
			default:
				t.State = "ended"
				s.log(t.ID, "", "failed", "后台重启，这次没跑完，需要的话请重新交代")
				if r := latest(s.Runs, t.ID); r == nil || r.State != "interrupted" { // 刚认领、还没记上开始就断电的：补一条，手机上看得出是断了，不是停了
					s.Runs = append(s.Runs, Run{ID: t.ID + "." + randomID(4), Task: t.ID, Turn: t.Turn, State: "interrupted", Started: time.Now(), Ended: time.Now(), Error: "后台重启，这次没跑完"})
				}
			}
		}
		return nil
	})
	if err == nil {
		st.sweep()
	}
	return err
}

// 运行记录早就裁掉了的，那一回交出来的文件也收掉（没有记录，手机上本来就取不到）
func (st *Store) sweep() {
	keep := map[string]bool{}
	st.Read(func(s *State) {
		for _, r := range s.Runs {
			keep[r.ID] = true
		}
	})
	dir := filepath.Join(st.dir, "runs")
	all, _ := os.ReadDir(dir)
	for _, e := range all {
		if i, err := e.Info(); err == nil && e.IsDir() && !keep[e.Name()] && time.Since(i.ModTime()) > 60*24*time.Hour { // 两个月以上的才收：记录文件万一是旧的、丢了，近的还找得回来
			os.RemoveAll(filepath.Join(dir, e.Name()))
		}
	}
}

// 跑起来的任务先把下一次推到很远（认领了），跑完再排真正的下一次；重启时认得出哪些是跑到一半的
var claimed = time.Date(2200, 1, 1, 0, 0, 0, 0, time.UTC)

// Do 在锁里改，改完落盘；改的时候出错、或者存不上，就退回改之前的样子
func (st *Store) Do(f func(s *State) error) error {
	st.mu.Lock()
	defer st.mu.Unlock()
	before, err := json.Marshal(st.s)
	if err != nil {
		return err
	}
	err = f(&st.s)
	if err == nil {
		err = st.saveLocked()
	}
	if err != nil {
		var back State
		if json.Unmarshal(before, &back) == nil {
			st.s = back
		}
	}
	return err
}

// 丢不起的那种（活做完了，结果得记下）：存不上就过一会儿再试几回
func (st *Store) DoHard(f func(s *State) error) (err error) {
	for i := 0; i < 6; i++ {
		if err = st.Do(f); err == nil {
			return nil
		}
		time.Sleep(time.Duration(i+1) * 300 * time.Millisecond)
	}
	fmt.Println("没能存下：", err)
	return err
}

// Read 在锁里读一份拷贝
func (st *Store) Read(f func(s *State)) {
	st.mu.Lock()
	defer st.mu.Unlock()
	f(&st.s)
}

// 新的在前：留最近 most 次；天天跑的那个不把别的任务挤没了，每个任务至少留最近五次
func recent(runs []Run, most int) []Run {
	kept, each := []Run{}, map[string]int{}
	for i, r := range runs {
		if i < most || each[r.Task] < 5 {
			kept = append(kept, r)
		}
		each[r.Task]++
	}
	return kept
}

func (st *Store) saveLocked() error {
	if len(st.s.Events) > 3000 {
		st.s.Events = st.s.Events[len(st.s.Events)-3000:]
	}
	if len(st.s.Approvals) > 400 { // 点过的、过期的只留最近的
		var kept []Approval
		for i, a := range st.s.Approvals {
			if a.State == "pending" || i >= len(st.s.Approvals)-200 {
				kept = append(kept, a)
			}
		}
		st.s.Approvals = kept
	}
	if len(st.s.Runs) > 1000 {
		sort.Slice(st.s.Runs, func(i, j int) bool { return st.s.Runs[i].Started.After(st.s.Runs[j].Started) })
		st.s.Runs = recent(st.s.Runs, 900) // 一次多裁一些，不用每存一回都重排
		sort.Slice(st.s.Runs, func(i, j int) bool { return st.s.Runs[i].Started.Before(st.s.Runs[j].Started) })
	}
	s, err := st.sealed()
	if err != nil {
		return err
	}
	b, err := json.MarshalIndent(s, "", " ")
	if err != nil {
		return err
	}
	return writeWhole(filepath.Join(st.dir, "state.json"), b)
}

// 写一整份：先写好旁边一份临时的再换上，写到一半断电也不坏
func writeWhole(path string, b []byte) error {
	dir, err := os.OpenRoot(filepath.Dir(path))
	if err != nil {
		return err
	}
	defer dir.Close()
	tmp := "state-" + randomID(6) + ".tmp"
	f, err := dir.OpenFile(tmp, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600)
	if err != nil {
		return err
	}
	_, err = f.Write(b)
	if err == nil {
		err = f.Sync()
	}
	if e := f.Close(); err == nil {
		err = e
	}
	for i := 0; err == nil; i++ { // 从文件夹那头换（os.Root）：自己人正读着也换得上（见 readWhole）；杀毒、备份软件占着的，等它读完
		if err = dir.Rename(tmp, filepath.Base(path)); err == nil {
			return nil
		}
		if i < 40 && runtime.GOOS == "windows" && (errors.Is(err, syscall.Errno(5)) || errors.Is(err, syscall.Errno(32))) { // 被占着才等，前后三秒；别的错等也没用
			time.Sleep(time.Duration(min(10+i*5, 100)) * time.Millisecond)
			err = nil
		}
	}
	dir.Remove(tmp)
	return err
}

// 读一整份，不拦着别人这时候换上新的：hook、gate 每一步都来读，平常的读法在 Windows 上会让后台那一下存不上
func readWhole(path string) ([]byte, error) {
	dir, err := os.OpenRoot(filepath.Dir(path))
	if err != nil {
		return nil, err
	}
	defer dir.Close()
	return dir.ReadFile(filepath.Base(path))
}

// 记一条事件（调用方已经在锁里）
func (s *State) log(task, run, kind, text string) {
	s.Seq++
	s.Events = append(s.Events, Event{Seq: s.Seq, At: time.Now(), Task: task, Run: run, Kind: kind, Text: text})
}

func (st *Store) Revoke(id string) error {
	return st.Do(func(s *State) error {
		n := len(s.Phones)
		kept := s.Phones[:0]
		for _, p := range s.Phones {
			if p.ID != id {
				kept = append(kept, p)
			}
		}
		s.Phones = kept
		if len(kept) == n {
			return fmt.Errorf("没有这台手机：%s", id)
		}
		s.Revoked = append(s.Revoked, id)
		delete(s.Pushes, id)
		for i := range s.Approvals { // 它没用完的批准一起作废
			if s.Approvals[i].State == "pending" {
				for _, t := range s.Tasks {
					if t.ID == s.Approvals[i].Task && t.Phone == id {
						s.Approvals[i].State = "expired"
					}
				}
			}
		}
		return nil
	})
}

func (st *Store) Dir() string { return st.dir }

func (st *Store) adminToken() string {
	st.mu.Lock()
	defer st.mu.Unlock()
	return st.s.Admin
}

func randomID(n int) string {
	b := make([]byte, n)
	rand.Read(b)
	return base64.RawURLEncoding.EncodeToString(b)
}
