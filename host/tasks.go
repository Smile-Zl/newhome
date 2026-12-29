package main

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/url"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"time"
)

// 手机交来一个任务：检查一遍、算好第一次什么时候跑
func (h *Host) AddTask(phone string, t Task) (Task, error) {
	t.ID, t.PC, t.Words, t.Seen, t.Note, t.Talk, t.Turn = "", false, nil, "", "", "", "" // 这几样是后台自己记的，不听手机的
	return h.addTask(phone, t)
}

func (h *Host) addTask(phone string, t Task) (Task, error) {
	t.Title = strings.TrimSpace(t.Title)
	if t.Title == "" {
		return t, errors.New("任务要有个名字")
	}
	if t.Watch == nil && strings.TrimSpace(t.Prompt) == "" {
		return t, errors.New("要写清楚让它做什么")
	}
	style := ""
	if t.Watch != nil {
		if err := checkURL(t.Watch.URL); err != nil {
			return t, err
		}
		if t.Watch.Every < 5 {
			t.Watch.Every = 5 // 最快五分钟看一次，别把人家网站看烦了
		}
		if t.Watch.Every > 1440 {
			t.Watch.Every = 1440
		}
		if t.Watch.Until.IsZero() || t.Watch.Until.After(time.Now().AddDate(0, 3, 0)) {
			t.Watch.Until = time.Now().AddDate(0, 0, 30)
		}
		if t.Watch.Contains == "" && t.Watch.Below == 0 {
			return t, errors.New("要写盯什么：出现哪段字，或者价格低于多少")
		}
	} else {
		var ok bool
		h.st.Read(func(s *State) {
			for _, p := range s.Providers {
				if p.ID == t.Provider {
					ok = true
					style = p.Style
				}
			}
		})
		if !ok {
			return t, errors.New("这台电脑上还没设置这种干活方式：" + t.Provider)
		}
	}
	if style == "codex" && (t.Mode == "manual" || t.Mode == "edits") {
		return t, errors.New("Codex 自己执行命令时没法先问你，不能用「手动」「接受编辑」。换成自动或计划，或者换一种干活方式")
	}
	switch t.Mode {
	case "", "auto":
		t.Mode = "auto"
	case "manual", "edits", "plan":
	case "bypass":
		var ok bool
		h.st.Read(func(s *State) { ok = s.Bypass })
		if !ok {
			return t, errors.New("「绕过权限」要先在电脑上打开：newhome-host bypass on")
		}
	default:
		return t, errors.New("权限模式只能是 auto、manual、edits、plan、bypass")
	}
	if t.MaxTurns <= 0 || t.MaxTurns > 60 {
		t.MaxTurns = 30 // 整理资料、写代码，八步十步根本不够
	}
	if t.MaxTok <= 0 || t.MaxTok > 400_000 {
		t.MaxTok = 200_000
	}
	next, err := firstRun(t)
	if err != nil {
		return t, err
	}
	var out Task
	err = h.st.Do(func(s *State) error {
		if t.Key != "" { // 同一个任务手机重发了：给回原来那个
			for _, old := range s.Tasks {
				if old.Key == t.Key && old.Phone == phone {
					out = old
					if old.Watch != nil { // 拷一份：回包时别跟后台写的共用
						w := *old.Watch
						out.Watch = &w
					}
					return nil
				}
			}
		}
		if t.ID == "" {
			t.ID = randomID(8)
		}
		t.Phone, t.State, t.NextAt, t.Created = phone, "active", next, time.Now()
		s.Tasks = append(s.Tasks, t)
		s.log(t.ID, "", "note", "收到任务："+t.Title)
		out = t
		if t.Watch != nil {
			w := *t.Watch
			out.Watch = &w
		}
		return nil
	})
	h.poke()
	return out, err
}

func firstRun(t Task) (time.Time, error) {
	if t.Watch != nil {
		return time.Now(), nil
	}
	switch t.Schedule.Kind {
	case "", "once":
		if t.Schedule.At.IsZero() || t.Schedule.At.Before(time.Now()) {
			return time.Now(), nil
		}
		return t.Schedule.At, nil
	case "daily", "weekly":
		return nextRepeat(t.Schedule, time.Now())
	}
	return time.Time{}, errors.New("schedule.kind 只能是 once、daily、weekly")
}

// 每天、每周的下一次：按手机给的时区算（夏令时跳过的那一刻顺延，重复的那一刻只跑一次）
func nextRepeat(sc Schedule, after time.Time) (time.Time, error) {
	loc := time.Local
	if sc.TZ != "" {
		l, err := time.LoadLocation(sc.TZ)
		if err != nil {
			return time.Time{}, errors.New("时区不认得：" + sc.TZ)
		}
		loc = l
	}
	if sc.Hour < 0 || sc.Hour > 23 || sc.Minute < 0 || sc.Minute > 59 || sc.Weekday < 0 || sc.Weekday > 6 {
		return time.Time{}, errors.New("时间写得不对")
	}
	now := after.In(loc)
	for d := 0; d < 9; d++ {
		day := now.AddDate(0, 0, d)
		at := time.Date(day.Year(), day.Month(), day.Day(), sc.Hour, sc.Minute, 0, 0, loc)
		if sc.Kind == "weekly" && int(at.Weekday()) != sc.Weekday {
			continue
		}
		if at.After(after) {
			return at, nil
		}
	}
	return time.Time{}, errors.New("算不出下一次")
}

func (h *Host) Cancel(phone, task string) error {
	var stops []context.CancelFunc
	err := h.st.Do(func(s *State) error {
		for i := range s.Tasks {
			if s.Tasks[i].ID == task && s.Tasks[i].Phone == phone {
				s.Tasks[i].State, s.Tasks[i].Notes = "ended", nil
				s.log(task, "", "cancelled", "已停止")
				for j := range s.Approvals {
					if s.Approvals[j].Task == task && s.Approvals[j].State == "pending" {
						s.Approvals[j].State = "expired"
					}
				}
				h.mu.Lock() // 认领也在这把存储锁里：这一刻在跑的才停，紧接着又补一句另开的那回不碰
				for run, stop := range h.running {
					if strings.HasPrefix(run, task+".") {
						stops = append(stops, stop)
					}
				}
				h.mu.Unlock()
				return nil
			}
		}
		return errors.New("没有这个任务")
	})
	if err != nil {
		return err
	}
	for _, stop := range stops { // 正在跑的也停下
		stop()
	}
	h.poke()
	return nil
}

// 她点了允许或拒绝：只认这台手机自己任务的、还没过期的那一份
func (h *Host) Answer(phone, id string, yes bool) error {
	expired := false
	err := h.st.Do(func(s *State) error {
		for i := range s.Approvals {
			a := &s.Approvals[i]
			if a.ID != id {
				continue
			}
			owner := ""
			for _, t := range s.Tasks {
				if t.ID == a.Task {
					owner = t.Phone
				}
			}
			if owner != phone {
				return errors.New("不是这台手机的")
			}
			if a.State != "pending" {
				return errors.New("这个已经处理过了")
			}
			if time.Now().After(a.Expires) {
				a.State = "expired" // 存下来，再告诉手机过期了
				expired = true
				return nil
			}
			if yes {
				a.State = "approved"
			} else {
				a.State = "denied"
			}
			return nil
		}
		return errors.New("没有这一项")
	})
	if err == nil && expired {
		return errors.New("已经过期")
	}
	return err
}

// 手机取一份产出的文件
func (h *Host) File(phone, run, name string) (map[string]any, error) {
	var ok bool
	var task string
	h.st.Read(func(s *State) {
		for _, r := range s.Runs {
			if r.ID != run {
				continue
			}
			for _, t := range s.Tasks {
				if t.ID == r.Task && t.Phone == phone {
					for _, f := range r.Files {
						if f == name {
							ok, task = true, t.ID
						}
					}
				}
			}
		}
	})
	if !ok {
		return nil, errors.New("没有这个文件")
	}
	clean, okName := safeName(name)
	if !okName {
		return nil, errors.New("文件名不对")
	}
	_ = task
	root, err := os.OpenRoot(filepath.Join(h.st.Dir(), "runs", filepath.Base(run))) // 只在这次运行留的那份里取
	if err != nil {
		return nil, errors.New("没有这个文件")
	}
	defer root.Close()
	info, err := root.Lstat(clean)
	if err != nil || !info.Mode().IsRegular() {
		return nil, errors.New("没有这个文件")
	}
	if info.Size() > 20<<20 {
		return nil, errors.New("文件太大（超过 20MB）")
	}
	f, err := root.Open(clean)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	b, err := io.ReadAll(io.LimitReader(f, 20<<20+1))
	if err != nil {
		return nil, err
	}
	return map[string]any{"name": clean, "data": b}, nil
}

func (h *Host) SetProvider(p Provider) error {
	switch p.Style {
	case "openai", "anthropic":
		if p.Base != "" {
			u, err := url.Parse(p.Base)
			if err != nil || u.Host == "" {
				return errors.New("API 地址不对")
			}
			local := u.Hostname() == "localhost" || u.Hostname() == "127.0.0.1"
			if u.Scheme != "https" && !(u.Scheme == "http" && local) { // 只有这台电脑自己的本地模型能用 http
				return errors.New("API 地址要用 https（本机的本地模型可以用 http://localhost）")
			}
			if p.Key == "" && !local {
				return errors.New("要填 API 密钥")
			}
		} else if p.Key == "" {
			return errors.New("要填 API 密钥")
		}
	case "claude-code", "codex":
	default:
		return errors.New("style 只能是 openai、anthropic、claude-code、codex")
	}
	if p.ID == "" {
		p.ID = p.Style
	}
	return h.st.Do(func(s *State) error {
		for i := range s.Providers {
			if s.Providers[i].ID == p.ID {
				s.Providers[i] = p
				return nil
			}
		}
		s.Providers = append(s.Providers, p)
		return nil
	})
}

func (h *Host) poke() {
	select {
	case h.wake <- struct{}{}:
	default:
	}
}

// 调度：到点的任务一个一个跑（同一时间只跑一个，等她批准的不占位）
func (h *Host) loop(ctx context.Context) {
	tick := time.NewTicker(20 * time.Second)
	defer tick.Stop()
	defer h.wg.Wait() // 退出时等手上的活收好
	for {
		h.runDue(ctx)
		select {
		case <-ctx.Done():
			return
		case <-tick.C:
			h.wg.Add(1)
			go func() { defer h.wg.Done(); h.chatsTick() }()
		case <-h.wake:
		}
	}
}

// 到点的任务：认领（把下一次推到很远）再开跑；同时最多跑 2 个，等她批准的不算在里面
func (h *Host) runDue(ctx context.Context) {
	for ctx.Err() == nil && h.take() {
		var due Task
		var found bool
		var run string
		rctx, stop := context.WithTimeout(ctx, 25*time.Hour) // 等她批准最多一天；干活本身另有每步的限时
		err := h.st.Do(func(s *State) error {
			for i := range s.Tasks {
				t := &s.Tasks[i]
				if t.State == "active" && !t.NextAt.After(time.Now()) && !h.busy(t.ID) {
					t.NextAt = claimed
					due, found = *t, true
					if t.Watch != nil {
						w := *t.Watch // 拷一份给干活的，别跟存着的共用
						due.Watch = &w
					}
					run = t.ID + "." + randomID(4) // 认领的同时就登记上：这当口又补一句、又叫停，都认得出它在跑，不会跑成两份
					h.mu.Lock()
					h.running[run] = stop
					h.mu.Unlock()
					return nil
				}
			}
			return nil
		})
		if !found || err != nil { // 认领没存上（硬盘满了）：这回不跑
			stop()
			if found {
				h.endRun(run)
			}
			h.release()
			return
		}
		h.wg.Add(1)
		go func() { defer h.wg.Done(); defer h.release(); h.runTask(rctx, stop, due, run); h.poke() }()
	}
}

const maxRuns = 2 // 同时最多干几个活（等她批准的不算）

// 正在跑（不算在等批准的）有几个空位
func (h *Host) slots() int {
	h.mu.Lock()
	defer h.mu.Unlock()
	return maxRuns - h.active
}

// 占一个位子：满了返回 false。开新活、等完批准接着干，都走这一个，不会两边抢同一个空位
func (h *Host) take() bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.active >= maxRuns || h.leaving {
		return false
	}
	h.active++
	return true
}

func (h *Host) release() {
	h.mu.Lock()
	h.active--
	h.mu.Unlock()
}

func (h *Host) mark(task string, d int) {
	h.mu.Lock()
	h.active += d
	h.mu.Unlock()
}

// 这次运行开始等她批准（按批准编号记）：第一份让出位子，同时等好几份只让一次
func (h *Host) park(run, id string) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if _, ok := h.running[run]; !ok || id == "" {
		return
	}
	w := h.waits[run]
	if w == nil {
		w = map[string]bool{}
		h.waits[run] = w
		h.active--
	}
	w[id] = true
}

// 这一份等完了：最后一份等完要拿回位子，没空位就返回 false，过一会儿再来。同一份结算两次不会多扣
func (h *Host) unpark(run, id string) bool { return h.settle(run, id, false) }

// 不管有没有空位都结算（那边已经不等了）：最后一份时拿回位子，满了也拿，宁可短时间多一个，不让运行没人记
func (h *Host) unparkNow(run, id string) { h.settle(run, id, true) }

func (h *Host) settle(run, id string, force bool) bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	w := h.waits[run]
	if !w[id] {
		return true
	}
	if len(w) > 1 {
		delete(w, id)
		return true
	}
	if h.active >= maxRuns && !force {
		return false
	}
	h.active++
	delete(h.waits, run)
	return true
}

// 运行结束：还让着的位子记回来（调度那边结束时统一减掉），同一把锁里从「正在跑」里拿掉，之后迟到的等待不会再让位
func (h *Host) endRun(run string) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.waits[run] != nil {
		h.active++
		delete(h.waits, run)
	}
	delete(h.running, run)
}

// 这个任务现在按什么权限跑：选了「绕过权限」、但电脑上已经关掉了的，按自动
func (h *Host) mode(t Task) string {
	if t.Mode != "bypass" {
		return t.Mode
	}
	var on bool
	h.st.Read(func(s *State) { on = s.Bypass })
	if on {
		return "bypass"
	}
	return "auto"
}

// 关掉「绕过权限」时：正在用它跑的都停下
func (h *Host) stopBypass() {
	byp := map[string]bool{}
	h.st.Read(func(s *State) {
		for _, t := range s.Tasks {
			if t.Mode == "bypass" {
				byp[t.ID] = true
			}
		}
	})
	h.mu.Lock()
	defer h.mu.Unlock()
	for run, stop := range h.running {
		if task, _, _ := strings.Cut(run, "."); byp[task] {
			stop()
		}
	}
}


func (h *Host) busy(task string) bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	for run := range h.running {
		if strings.HasPrefix(run, task+".") {
			return true
		}
	}
	return false
}

// 不经调度直接跑一回（测试用）
func (h *Host) runOnce(parent context.Context, t Task) {
	run := t.ID + "." + randomID(4)
	ctx, stop := context.WithCancel(parent)
	h.mu.Lock()
	h.running[run] = stop
	h.mu.Unlock()
	h.runTask(ctx, stop, t, run)
}

// 跑一回：认领、登记好了才进来
func (h *Host) runTask(ctx context.Context, stop context.CancelFunc, t Task, runID string) {
	defer func() {
		stop()
		h.endRun(runID)
	}()
	var still bool // 刚认领就被停掉的：不跑
	h.st.Read(func(s *State) {
		for _, x := range s.Tasks {
			if x.ID == t.ID {
				still = x.State == "active"
			}
		}
	})
	if !still || ctx.Err() != nil { // 停掉以后又补了一句、重新活过来的：由新认领的那一回去做，这一回不拿走那句话
		return
	}

	quiet := t.Watch != nil // 盯网页：没变化不吭声，不留运行记录
	if !quiet {
		h.st.Do(func(s *State) error {
			s.Runs = append(s.Runs, Run{ID: runID, Task: t.ID, Turn: t.Turn, State: "running", Started: time.Now()})
			s.log(t.ID, runID, "started", "开始："+t.Title)
			return nil
		})
	}
	var res Result
	var err error
	said := "" // 上次做完以后补的话：接着上次的做
	if t.Watch != nil {
		res, err = h.watch(ctx, &t)
	} else {
		said = h.takeNotes(ctx, t.ID)
		res, err = h.work(ctx, t, runID, said)
	}
	expired := t.Watch != nil && !res.Hit && err == nil && time.Now().After(t.Watch.Until) // 到截止时间了（正查着的时候到的也算）：最后说一声没等到
	if expired {
		res.Summary = "到截止时间了，没等到"
	}
	state, text := "done", res.Summary
	switch {
	case ctx.Err() == context.DeadlineExceeded:
		state, text = "failed", "太久没做完，停下了"
	case errors.Is(ctx.Err(), context.Canceled):
		state, text = "cancelled", "已停止"
	case err != nil:
		state, text = "failed", err.Error()
	}
	var over *budgetErr
	if errors.As(err, &over) {
		state = "waiting" // 今天额度用完：明天再跑，不算失败
	}
	h.st.DoHard(func(s *State) error {
		for i := range s.Tasks {
			if s.Tasks[i].ID != t.ID {
				continue
			}
			tk := &s.Tasks[i]
			if t.Watch != nil {
				tk.Watch.LastSeen = t.Watch.LastSeen
			}
			if errors.As(err, &over) && tk.State == "active" {
				if said != "" { // 还没看就停了：放回去，明天接着
					tk.Notes = append([]string{said}, tk.Notes...)
				}
				y, m, d := time.Now().AddDate(0, 0, 1).Date()
				tk.NextAt = time.Date(y, m, d, 0, 10, 0, 0, time.Local)
				continue
			}
			if tk.NextAt.Equal(claimed) {
				tk.NextAt = t.NextAt // 先放回原来的，下面算下一次
			}
			alive := tk.State == "active" // 停掉以后又补了一句的，也是活的
			tk.NextAt, tk.State = h.after(*tk, res.Hit, err)
			if len(tk.Notes) > 0 && alive { // 刚要收工时又补了一句：马上接着做
				tk.NextAt, tk.State = time.Now(), "active"
			}
		}
		if quiet && !res.Hit && err == nil && !expired {
			return nil
		}
		if quiet { // 盯到了、出错了、到截止时间了才留一条
			s.Runs = append(s.Runs, Run{ID: runID, Task: t.ID, Started: time.Now()})
		}
		if !quiet && !slices.ContainsFunc(s.Runs, func(r Run) bool { return r.ID == runID }) { // 开始那一笔没记上（硬盘满过）：补上，不然做完了也没处写
			s.Runs = append(s.Runs, Run{ID: runID, Task: t.ID, Turn: t.Turn, Started: time.Now()})
		}
		for i := range s.Runs {
			if s.Runs[i].ID == runID {
				r := &s.Runs[i]
				r.State, r.Ended, r.Files, r.Tokens = state, time.Now(), res.Files, res.Tokens
				r.Wait = map[bool]string{true: "quota", false: ""}[state == "waiting"]
				if state == "done" {
					r.Summary = text
				} else {
					r.Error = text
				}
			}
		}
		s.Spent[today()] += res.Tokens
		s.log(t.ID, runID, state, firstLine(text, 200))
		return nil
	})
	h.chatDone(t)
	if t.Talk == "" && (!quiet || res.Hit || err != nil || expired) { // 接着聊天说的：人就在电脑前，不往手机上推
		h.notify(t.Phone)
	}
}

// 跑完以后：下一次什么时候、任务还继续吗
func (h *Host) after(t Task, hit bool, err error) (time.Time, string) {
	if t.State != "active" {
		return t.NextAt, t.State
	}
	if t.Watch != nil {
		if hit || time.Now().After(t.Watch.Until) {
			return t.NextAt, "ended"
		}
		wait := time.Duration(t.Watch.Every) * time.Minute
		if err != nil {
			wait *= 2 // 出错了缓一缓
		}
		return time.Now().Add(wait), "active"
	}
	switch t.Schedule.Kind {
	case "daily", "weekly":
		next, e := nextRepeat(t.Schedule, time.Now())
		if e != nil {
			return t.NextAt, "ended"
		}
		return next, "active"
	}
	return t.NextAt, "ended"
}

// 登记一份要她点头的，通知手机，回编号
// 登记一份要她批准的；没存下来返回空（别让那边空等）
func (h *Host) newApproval(t Task, run, kind string, detail map[string]string) string {
	id := randomID(8)
	err := h.st.Do(func(s *State) error {
		s.Approvals = append(s.Approvals, Approval{ID: id, Run: run, Task: t.ID, Kind: kind, Detail: detail, State: "pending", Expires: time.Now().Add(24 * time.Hour)})
		for i := range s.Runs {
			if s.Runs[i].ID == run && s.Runs[i].State == "running" { // 已经结束的不改回去
				s.Runs[i].State, s.Runs[i].Wait = "waiting", "approval"
			}
		}
		s.log(t.ID, run, "waiting", "等你批准："+detail["title"])
		return nil
	})
	if err != nil {
		return ""
	}
	h.notify(t.Phone)
	return id
}

// 这一份现在怎样了；有结果了就把运行改回「进行中」
func (h *Host) approvalState(id string) string {
	state := "missing"
	h.st.Do(func(s *State) error {
		for i := range s.Approvals {
			a := &s.Approvals[i]
			if a.ID != id {
				continue
			}
			if a.State == "pending" && time.Now().After(a.Expires) {
				a.State = "expired"
			}
			state = a.State
			if state != "pending" {
				for j := range s.Runs {
					if s.Runs[j].ID == a.Run && s.Runs[j].State == "waiting" {
						s.Runs[j].State, s.Runs[j].Wait = "running", ""
					}
				}
			}
		}
		return nil
	})
	return state
}

// 要她点头：登记、通知，等到批准、拒绝或过期。等的时候让出位子，回了以后等有空位再接着干
func (h *Host) ask(ctx context.Context, t Task, run, kind string, detail map[string]string) (bool, error) {
	id := h.newApproval(t, run, kind, detail)
	if id == "" {
		return false, errors.New("没记下这一问")
	}
	h.park(run, id)
	for {
		if st := h.approvalState(id); st != "pending" && h.unpark(run, id) {
			return st == "approved", nil
		}
		select {
		case <-ctx.Done():
			h.dropApproval(id) // 运行停了：手机上那一份作废（位子在运行结束时记回）
			return false, ctx.Err()
		case <-time.After(2 * time.Second):
		}
	}
}

// 这一份是哪次运行的
func (h *Host) approvalRun(id string) string {
	run := ""
	h.st.Read(func(s *State) {
		for _, a := range s.Approvals {
			if a.ID == id {
				run = a.Run
			}
		}
	})
	return run
}

// 那边不等了：还没回的作废，手机上不再能点；这一份的等待结算掉（回过了、还在等空位的也算）
func (h *Host) dropApproval(id string) {
	run := ""
	h.st.Do(func(s *State) error {
		for i := range s.Approvals {
			if a := &s.Approvals[i]; a.ID == id {
				run = a.Run
				if a.State == "pending" {
					a.State = "expired"
				}
			}
		}
		return nil
	})
	h.unparkNow(run, id)
}

// 对方报错时把密钥原样带了回来：别跟着写进记录
func hideKey(s, key string) string {
	if len(key) < 6 {
		return s
	}
	return strings.ReplaceAll(s, key, "…")
}

func firstLine(s string, n int) string {
	s = strings.TrimSpace(s)
	if i := strings.IndexByte(s, '\n'); i > 0 {
		s = s[:i]
	}
	if r := []rune(s); len(r) > n {
		s = string(r[:n]) + "…"
	}
	return s
}

var _ = fmt.Sprintf
