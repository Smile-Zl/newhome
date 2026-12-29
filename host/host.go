package main

import (
	"context"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"os/exec"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

// Host：开着 HTTP 给手机连，后面一个调度器到点就干活
type Host struct {
	st       *Store
	seen     seen
	mu       sync.Mutex
	running  map[string]context.CancelFunc // 正在跑的：运行编号 → 停下它
	active   int                           // 正在干活（不算等批准的）的个数
	waits    map[string]map[string]bool    // 运行编号 → 正在等她批准的那几份（有在等的，这次运行就让出位子）
	port     int                           // 自己在哪个端口（给 Claude Code 的「先问再做」回来找）
	browser  *Browser
	pw       map[string]*mcpChild // 运行编号 → 这次开的 Playwright（API 密钥方式用）
	inboxed  map[string]bool      // 运行编号 → 这次读过邮箱或日历：之后往外连的每一步都先问
	wg       sync.WaitGroup
	wake     chan struct{}
	tickets  map[string]time.Time // 打开设置页的一次性码 → 到什么时候
	leaving  bool                 // 准备退出：不再领新活
	taking   int                  // 正在收几批丢进来的文件：没收完不算闲着
	chats    *chatBook            // 手机上的对话，在电脑上接着聊
	wiping   sync.Mutex           // 抹不要了的对话：一次一趟
	isleBad  bool                 // 屏幕顶上的岛试了几次都没开起来
	isleStop context.CancelFunc   // 让屏幕顶上的岛重新看一眼开关（见 isle.go）
	quit     context.CancelFunc   // 让整个后台停下（设置页的「退出」、换新版本时用）
}

func NewHost(st *Store) *Host {
	return &Host{st: st, seen: seen{}, running: map[string]context.CancelFunc{}, waits: map[string]map[string]bool{}, wake: make(chan struct{}, 1), browser: NewBrowser(st.Dir()), pw: map[string]*mcpChild{}, inboxed: map[string]bool{}, chats: &chatBook{dir: filepath.Join(st.Dir(), "chats")}}
}

func (h *Host) Serve(ctx context.Context, addr string) error {
	mux := http.NewServeMux()
	mux.HandleFunc("POST /pair", h.pair)
	mux.HandleFunc("POST /call", h.call)
	mux.HandleFunc("POST /admin/{op}", h.admin)
	mux.HandleFunc("GET /setup", h.setup)
	mux.HandleFunc("GET /isle", h.isle)
	mux.HandleFunc("POST /setup/enter", h.enter)
	mux.HandleFunc("GET /hello", func(w http.ResponseWriter, r *http.Request) { // 手机找后台用：只说是谁，别的不说
		out := map[string]string{"app": "newhome-host", "id": h.st.s.HostID, "pub": h.st.PublicKey()}
		if n := r.URL.Query().Get("n"); n != "" && len(n) <= 64 && localRequest(r) { // 这台电脑上的命令来确认：是不是认得同一个口令
			out["proof"] = proof(h.st.adminToken(), n)
		}
		json.NewEncoder(w).Encode(out)
	})
	ln, err := net.Listen("tcp", addr) // 先占住端口：占不到就直接退，别去动数据、领活
	if err != nil {
		return err
	}
	if err := h.st.Recover(); err != nil {
		ln.Close()
		return err
	}
	h.chatsSettle()
	go h.sweepWipes() // 上次没抹完的
	if _, p, err := net.SplitHostPort(addr); err == nil {
		h.port, _ = strconv.Atoi(p)
	}
	srv := &http.Server{Addr: addr, Handler: mux, ReadHeaderTimeout: 10 * time.Second, ReadTimeout: 30 * time.Second, WriteTimeout: 2 * time.Minute, IdleTimeout: 2 * time.Minute, MaxHeaderBytes: 16 << 10}
	done := make(chan struct{})
	go func() { h.loop(ctx); close(done) }()
	go h.relayLoop(ctx, mux)
	go func() {
		<-ctx.Done()
		<-done // 手上的活收好、存好了才停下不应声：设置页靠连不上来认它真的退了
		h.browser.Close()
		sc, c := context.WithTimeout(context.Background(), 10*time.Second)
		defer c()
		srv.Shutdown(sc)
	}()
	return srv.Serve(ln)
}

// 本机管理：pair、revoke、provider、status 跟开着的后台说话（只认这台电脑自己、带口令的）
func (h *Host) admin(w http.ResponseWriter, r *http.Request) {
	if !localRequest(r) || subtle.ConstantTimeCompare([]byte(r.Header.Get("X-Admin")), []byte(h.st.adminToken())) != 1 {
		http.Error(w, "只能在这台电脑上用", 403)
		return
	}
	var body map[string]string
	json.NewDecoder(io.LimitReader(r.Body, 1<<20)).Decode(&body)
	out, err := h.Admin(r.PathValue("op"), body)
	if err != nil {
		http.Error(w, err.Error(), 400)
		return
	}
	io.WriteString(w, out)
}

func (h *Host) Admin(op string, body map[string]string) (string, error) {
	switch op {
	case "invite":
		port, _ := strconv.Atoi(body["port"])
		return h.st.NewInvite(port, 5*time.Minute)
	case "revoke":
		err := h.st.Revoke(body["id"])
		if err == nil {
			h.chatsForget(body["id"])
		}
		return "已撤销", err
	case "provider":
		p := Provider{ID: body["name"], Style: body["style"], Base: body["base"], Model: body["model"], Key: body["key"]}
		if err := h.nameFree(p, body["new"] == "1"); err != nil {
			return "", err
		}
		if p.Style == "claude-code" { // 太旧、没装的当场说，别等到干活时才失败
			if err := claudeNewEnough(context.Background()); err != nil {
				return "", err
			}
		}
		return "设置好了：" + orDefault(p.ID, p.Style), h.SetProvider(p)
	case "relay":
		r := strings.TrimRight(strings.TrimSpace(body["relay"]), "/")
		if r != "" && !relayOK(r) {
			return "", errors.New("网关地址要是 https://（只在本机测试时才能用 http://127.0.0.1）")
		}
		return "推送网关设好了", h.st.Do(func(s *State) error { s.Relay = r; return nil })
	case "status":
		return h.Status(), nil
	case "playwright":
		on := body["on"] == "on"
		if !on && body["on"] != "off" {
			return "", errors.New("写 on 或 off")
		}
		if on {
			if _, err := exec.LookPath("npx"); err != nil {
				return "", errors.New("这台电脑上没找到 Node（npx）。先装 Node.js（nodejs.org），再打开")
			}
		}
		msg := map[bool]string{true: "已打开：三种干活方式操作网页都改用 Playwright（第一次会自动下载 Playwright）", false: "已关闭 Playwright，改用自带的浏览器"}[on]
		return msg, h.st.Do(func(s *State) error { s.Playwright = on; return nil })
	case "bypass":
		on := body["on"] == "on"
		if !on && body["on"] != "off" {
			return "", errors.New("写 on 或 off")
		}
		if err := h.st.Do(func(s *State) error { s.Bypass = on; return nil }); err != nil {
			return "", err
		}
		if !on { // 关掉：正在用「绕过权限」跑的马上停，以后到点的也按自动模式跑
			h.stopBypass()
		}
		return map[bool]string{true: "已允许任务使用「绕过权限」", false: "已禁止「绕过权限」"}[on], nil
	case "gate": // Claude Code 要做的一步需要她点头：登记一份，回编号
		var t Task
		h.st.Read(func(s *State) {
			for _, x := range s.Tasks {
				if x.ID == body["task"] {
					t = x
				}
			}
		})
		if t.ID == "" {
			return "", errors.New("没有这个任务")
		}
		if !h.isRunning(body["run"]) || !strings.HasPrefix(body["run"], t.ID+".") { // 迟到的：这次运行已经结束，不再登记
			return "", errors.New("这次运行已经结束")
		}
		id := h.newApproval(t, body["run"], "command", map[string]string{"title": firstLine(body["question"], 100), "question": body["question"]})
		if id == "" {
			return "", errors.New("没记下这一问")
		}
		h.park(body["run"], id) // 等她的时候让出干活的位子
		return id, nil
	case "alive": // 这次运行还在不在：点了允许又马上叫停的，那条命令不再做
		if !h.isRunning(body["run"]) {
			return "", errors.New("这次运行已经结束")
		}
		return "ok", nil
	case "gate_state":
		st, run := h.approvalState(body["id"]), h.approvalRun(body["id"])
		if st != "pending" && !h.unpark(run, body["id"]) { // 她回了，但两个位子都有人在干：等空出来再接着干
			return "pending", nil
		}
		return st, nil
	case "gate_drop": // 那边不等了（Claude 放弃了这一步、会话断了）：手机上那一份作废
		h.dropApproval(body["id"])
		return "ok", nil
	case "page", "qr", "provider_off", "autostart", "quit", "ticket":
		return h.adminSetup(op, body)
	case "isle", "isle_chat", "isle_chat_say", "isle_task", "isle_new", "isle_say", "isle_answer", "isle_stop", "isle_seen", "isle_file", "isle_peek", "isle_setup", "isle_on":
		return h.isleAdmin(op, body)
	case "browser":
		return h.adminBrowse(body)
	case "mail", "calendar", "inbox", "inboxed":
		return h.adminInbox(op, body)
	}
	return "", errors.New("不认得 " + op)
}

func (h *Host) pair(w http.ResponseWriter, r *http.Request) {
	var e Envelope
	if err := json.NewDecoder(io.LimitReader(r.Body, 64<<10)).Decode(&e); err != nil {
		http.Error(w, "格式不对", 400)
		return
	}
	out, err := h.st.Pair(e)
	if err != nil {
		http.Error(w, err.Error(), 403)
		return
	}
	json.NewEncoder(w).Encode(out)
}

// 一条加密的请求：认出是哪台手机、解开、办、封好回去
func (h *Host) call(w http.ResponseWriter, r *http.Request) {
	var e Envelope
	if err := json.NewDecoder(io.LimitReader(r.Body, 4<<20)).Decode(&e); err != nil {
		http.Error(w, "格式不对", 400)
		return
	}
	var pub string
	h.st.Read(func(s *State) {
		for _, p := range s.Phones {
			if p.ID == e.Phone {
				pub = p.Pub
			}
		}
	})
	if pub == "" {
		http.Error(w, "这台手机没配对或者被撤销了", 403)
		return
	}
	a, err := h.st.aead(pub, e.Phone)
	if err != nil {
		http.Error(w, "钥匙不对", 403)
		return
	}
	b, err := open(a, e)
	if err != nil {
		http.Error(w, "解不开", 403)
		return
	}
	var c Call
	if err := json.Unmarshal(b, &c); err != nil {
		http.Error(w, "请求过期或重复", 403)
		return
	}
	ans, first := h.seen.claim(e.Phone, c)
	if ans == nil {
		http.Error(w, "请求过期或重复", 403)
		return
	}
	var body json.RawMessage
	if first {
		res, err := h.handle(e.Phone, c)
		reply := map[string]any{"id": c.ID}
		if err != nil {
			reply["error"] = err.Error()
		} else {
			reply["result"] = res
		}
		if body, err = json.Marshal(reply); err != nil {
			close(ans.ready)
			http.Error(w, "封不上", 500)
			return
		}
		if len(body) <= 256<<10 { // 留的是办完那一刻的字；大的（取文件）不留，重发就当重复
			ans.reply = body
		}
		close(ans.ready)
	} else { // 手机等不及换了条路又发一遍：等第一次办完，回同一个结果
		select {
		case <-ans.ready:
		case <-r.Context().Done():
			return
		}
		if ans.reply == nil {
			http.Error(w, "请求过期或重复", 403)
			return
		}
		body = ans.reply
	}
	out, err := seal(a, e.Phone, body)
	if err != nil {
		http.Error(w, "封不上", 500)
		return
	}
	json.NewEncoder(w).Encode(out)
}

// 手机能做的事
func (h *Host) handle(phone string, c Call) (any, error) {
	switch c.Method {
	case "status":
		var out map[string]any
		h.st.Read(func(s *State) {
			ps := []map[string]string{}
			for _, p := range s.Providers {
				ps = append(ps, map[string]string{"id": p.ID, "style": p.Style, "model": p.Model})
			}
			out = map[string]any{"host": s.HostID, "version": version, "providers": ps, "today_tokens": s.Spent[today()], "bypass": s.Bypass, "chats": true}
		})
		return out, nil
	case "add_task":
		var t Task
		if err := json.Unmarshal(c.Params, &t); err != nil {
			return nil, errors.New("任务格式不对")
		}
		return h.AddTask(phone, t)
	case "list":
		var p struct {
			Since int64 `json:"since"`
		}
		json.Unmarshal(c.Params, &p)
		return h.List(phone, p.Since), nil
	case "look":
		var p struct {
			Tasks []string `json:"tasks"`
		}
		json.Unmarshal(c.Params, &p)
		return h.Look(phone, p.Tasks), nil
	case "say":
		var p struct {
			Task string `json:"task"`
			Text string `json:"text"`
		}
		json.Unmarshal(c.Params, &p)
		return h.Say(phone, p.Task, p.Text)
	case "chats_sync":
		var p ChatSync
		if err := json.Unmarshal(c.Params, &p); err != nil {
			return nil, errors.New("格式不对")
		}
		return h.ChatsSync(phone, p)
	case "chats_put":
		var p struct {
			Epoch int64  `json:"epoch"`
			Chats []Chat `json:"chats"`
		}
		if err := json.Unmarshal(c.Params, &p); err != nil {
			return nil, errors.New("格式不对")
		}
		return "ok", h.ChatsPut(phone, p.Epoch, p.Chats)
	case "cancel":
		var p struct {
			Task string `json:"task"`
		}
		json.Unmarshal(c.Params, &p)
		return nil, h.Cancel(phone, p.Task)
	case "answer":
		var p struct {
			Approval string `json:"approval"`
			Yes      bool   `json:"yes"`
		}
		json.Unmarshal(c.Params, &p)
		return nil, h.Answer(phone, p.Approval, p.Yes)
	case "file":
		var p struct {
			Run  string `json:"run"`
			Name string `json:"name"`
		}
		json.Unmarshal(c.Params, &p)
		return h.File(phone, p.Run, p.Name)
	case "set_push": // 手机只给推送用的令牌；推到哪个网关是电脑上设的，手机改不了
		var p PushTo
		json.Unmarshal(c.Params, &p)
		if len(p.Token) > 512 {
			return nil, errors.New("令牌太长")
		}
		return nil, h.st.Do(func(s *State) error { s.Pushes[phone] = p; return nil })
	}
	return nil, fmt.Errorf("不认得 %s", c.Method)
}

func (h *Host) Status() string {
	var b strings.Builder
	h.st.Read(func(s *State) {
		fmt.Fprintf(&b, "后台编号 %s，版本 %s\n", s.HostID, version)
		fmt.Fprintf(&b, "配对的手机 %d 台：\n", len(s.Phones))
		for _, p := range s.Phones {
			fmt.Fprintf(&b, "  %s  %s（%s）\n", p.ID, p.Name, p.Added.Format("2006-01-02"))
		}
		fmt.Fprintf(&b, "干活方式 %d 种：\n", len(s.Providers))
		for _, p := range s.Providers {
			fmt.Fprintf(&b, "  %s  %s %s\n", p.ID, p.Style, p.Model)
		}
		active := 0
		for _, t := range s.Tasks {
			if t.State == "active" {
				active++
			}
		}
		fmt.Fprintf(&b, "进行中的任务 %d 个，今天用了 %d token\n", active, s.Spent[today()])
	})
	return b.String()
}

// 列出这台手机的任务、最近的运行、待批准、新事件
func (h *Host) List(phone string, since int64) map[string]any {
	var out map[string]any
	h.st.Read(func(s *State) {
		mine, talks := map[string]bool{}, map[string]bool{}
		tasks := []Task{}
		for _, t := range s.Tasks {
			if t.Phone == phone {
				mine[t.ID] = true
				if t.Watch != nil { // 拷一份：后台改 LastSeen 时别跟回包共用
					w := *t.Watch
					t.Watch = &w
				}
				if t.Talk != "" { // 接着聊天说的那几句：回到聊天里去，不当任务列
					talks[t.ID] = true
					continue
				}
				t.Words, t.Note = nil, "" // 手机用不上
				tasks = append(tasks, t)
			}
		}
		runs := []Run{}
		for _, r := range s.Runs {
			if mine[r.Task] && !talks[r.Task] {
				runs = append(runs, r)
			}
		}
		sort.Slice(runs, func(i, j int) bool { return runs[i].Started.After(runs[j].Started) })
		runs = recent(runs, 100)
		asks := []Approval{}
		for _, a := range s.Approvals {
			if mine[a.Task] && a.State == "pending" && time.Now().Before(a.Expires) {
				asks = append(asks, a)
			}
		}
		events := []Event{}
		for _, e := range s.Events {
			if e.Seq > since && (e.Task == "" || mine[e.Task]) {
				events = append(events, e)
			}
		}
		out = map[string]any{"tasks": tasks, "runs": runs, "approvals": asks, "events": events, "seq": s.Seq}
	})
	return out
}

func today() string { return time.Now().Format("2006-01-02") }
