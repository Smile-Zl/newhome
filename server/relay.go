package main

import (
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

// 一台电脑：它在等活的队列、等回话的请求
type hostConn struct {
	queue    chan job
	mu       sync.Mutex
	waiting  map[string]chan reply
	lastPoll time.Time
}

type job struct {
	RID  string `json:"rid"`
	Path string `json:"path"`
	Body string `json:"body"` // 手机发来的原样（加密好的 JSON 文本）
}

type reply struct {
	Status int    `json:"status"`
	Body   string `json:"body"`
}

type saved struct {
	Hosts  map[string]string `json:"hosts"`  // 电脑编号 → 口令的哈希
	Routes map[string]Route  `json:"routes"` // 推送路由 → 苹果给的设备令牌
}

type Route struct {
	Token   string    `json:"token"`
	Sandbox bool      `json:"sandbox"`
	Created time.Time `json:"created"`
	Sent    []int64   `json:"sent,omitempty"` // 最近推过的时刻（限流用）
}

type Relay struct {
	dir   string
	push  *APNs
	mu    sync.Mutex
	s     saved
	conns map[string]*hostConn
	limit *limiter
}

func NewRelay(dir string, push *APNs) (*Relay, error) {
	r := &Relay{dir: dir, push: push, conns: map[string]*hostConn{}, limit: newLimiter()}
	b, err := os.ReadFile(filepath.Join(dir, "relay.json"))
	if err == nil {
		if err := json.Unmarshal(b, &r.s); err != nil {
			return nil, err
		}
	} else if !errors.Is(err, os.ErrNotExist) {
		return nil, err
	}
	if r.s.Hosts == nil {
		r.s.Hosts = map[string]string{}
	}
	if r.s.Routes == nil {
		r.s.Routes = map[string]Route{}
	}
	return r, nil
}

func (r *Relay) saveLocked() error {
	b, _ := json.MarshalIndent(r.s, "", " ")
	f, err := os.CreateTemp(r.dir, "relay-*.tmp")
	if err != nil {
		return err
	}
	f.Write(b)
	f.Sync()
	f.Close()
	return os.Rename(f.Name(), filepath.Join(r.dir, "relay.json"))
}

func (r *Relay) Routes() http.Handler {
	m := http.NewServeMux()
	m.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) { io.WriteString(w, "ok") })
	m.HandleFunc("POST /host/register", r.register)
	m.HandleFunc("GET /host/next", r.next)
	m.HandleFunc("POST /host/reply", r.reply)
	m.HandleFunc("POST /to/{host}/{path}", r.to)
	m.HandleFunc("POST /push/register", r.pushRegister)
	m.HandleFunc("POST /push", r.pushSend)
	return m
}

func ip(req *http.Request) string {
	if f := req.Header.Get("X-Forwarded-For"); f != "" && trustProxy { // 前面有 Caddy/Nginx 时用它转来的真实地址
		return strings.TrimSpace(strings.Split(f, ",")[0])
	}
	h, _, _ := net.SplitHostPort(req.RemoteAddr)
	return h
}

var trustProxy = os.Getenv("NEWHOME_TRUST_PROXY") == "1"

func hash(s string) string { h := sha256.Sum256([]byte(s)); return hex.EncodeToString(h[:]) }

// 电脑来登记：第一次来的记下它的口令；以后来要对得上
func (r *Relay) register(w http.ResponseWriter, req *http.Request) {
	if !r.limit.allow("reg:"+ip(req), 20, time.Hour) {
		http.Error(w, "太频繁了", 429)
		return
	}
	var b struct{ Host, Secret string }
	if json.NewDecoder(io.LimitReader(req.Body, 4096)).Decode(&b) != nil || len(b.Host) < 8 || len(b.Host) > 40 || len(b.Secret) < 24 {
		http.Error(w, "格式不对", 400)
		return
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	if old, ok := r.s.Hosts[b.Host]; ok {
		if subtle.ConstantTimeCompare([]byte(old), []byte(hash(b.Secret))) != 1 {
			http.Error(w, "这个编号已经有别的电脑在用", 409)
			return
		}
		return
	}
	r.s.Hosts[b.Host] = hash(b.Secret)
	if err := r.saveLocked(); err != nil {
		http.Error(w, "存不上", 500)
	}
}

func (r *Relay) authHost(req *http.Request) (string, bool) {
	host, secret := req.Header.Get("X-Host"), req.Header.Get("X-Secret")
	r.mu.Lock()
	defer r.mu.Unlock()
	want, ok := r.s.Hosts[host]
	return host, ok && subtle.ConstantTimeCompare([]byte(want), []byte(hash(secret))) == 1
}

func (r *Relay) conn(host string) *hostConn {
	r.mu.Lock()
	defer r.mu.Unlock()
	c := r.conns[host]
	if c == nil {
		c = &hostConn{queue: make(chan job, 64), waiting: map[string]chan reply{}}
		r.conns[host] = c
	}
	return c
}

// 电脑来等活：最多等 25 秒，有就给一件
func (r *Relay) next(w http.ResponseWriter, req *http.Request) {
	host, ok := r.authHost(req)
	if !ok {
		http.Error(w, "电脑没登记或口令不对", 403)
		return
	}
	c := r.conn(host)
	c.mu.Lock()
	c.lastPoll = time.Now()
	c.mu.Unlock()
	select {
	case j := <-c.queue:
		json.NewEncoder(w).Encode(j)
	case <-time.After(25 * time.Second):
		w.WriteHeader(204)
	case <-req.Context().Done():
	}
	c.mu.Lock()
	c.lastPoll = time.Now()
	c.mu.Unlock()
}

// 电脑办完了：回话交给等着的手机
func (r *Relay) reply(w http.ResponseWriter, req *http.Request) {
	host, ok := r.authHost(req)
	if !ok {
		http.Error(w, "电脑没登记或口令不对", 403)
		return
	}
	var b struct {
		RID string `json:"rid"`
		reply
	}
	if json.NewDecoder(io.LimitReader(req.Body, 32<<20)).Decode(&b) != nil {
		http.Error(w, "格式不对", 400)
		return
	}
	c := r.conn(host)
	c.mu.Lock()
	ch := c.waiting[b.RID]
	delete(c.waiting, b.RID)
	c.mu.Unlock()
	if ch != nil {
		ch <- b.reply
	}
}

// 手机发来一条加密的请求：递给那台电脑，等它回话（最多 60 秒）
func (r *Relay) to(w http.ResponseWriter, req *http.Request) {
	if !r.limit.allow("to:"+ip(req), 600, time.Minute) {
		http.Error(w, "太频繁了", 429)
		return
	}
	host, path := req.PathValue("host"), req.PathValue("path")
	if path != "pair" && path != "call" {
		http.NotFound(w, req)
		return
	}
	r.mu.Lock()
	_, known := r.s.Hosts[host]
	r.mu.Unlock()
	body, err := io.ReadAll(io.LimitReader(req.Body, 4<<20))
	if err != nil || !known {
		http.Error(w, "电脑不在线", 503)
		return
	}
	c := r.conn(host)
	c.mu.Lock()
	online := time.Since(c.lastPoll) < 70*time.Second
	rid := randomID(12)
	ch := make(chan reply, 1)
	if online {
		c.waiting[rid] = ch
	}
	c.mu.Unlock()
	if !online {
		http.Error(w, "电脑不在线", 503)
		return
	}
	defer func() { c.mu.Lock(); delete(c.waiting, rid); c.mu.Unlock() }()
	select {
	case c.queue <- job{RID: rid, Path: path, Body: string(body)}:
	default:
		http.Error(w, "电脑太忙了", 503)
		return
	}
	select {
	case rep := <-ch:
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(rep.Status)
		io.WriteString(w, rep.Body)
	case <-time.After(60 * time.Second):
		http.Error(w, "电脑没有回话", 504)
	case <-req.Context().Done():
	}
}

// 手机登记推送：苹果给它的设备令牌换一个路由编号（电脑只知道路由编号）
func (r *Relay) pushRegister(w http.ResponseWriter, req *http.Request) {
	if !r.limit.allow("preg:"+ip(req), 30, time.Hour) {
		http.Error(w, "太频繁了", 429)
		return
	}
	var b struct {
		Token   string `json:"token"`
		Sandbox bool   `json:"sandbox"`
	}
	if json.NewDecoder(io.LimitReader(req.Body, 4096)).Decode(&b) != nil || len(b.Token) < 32 || len(b.Token) > 200 {
		http.Error(w, "格式不对", 400)
		return
	}
	if _, err := hex.DecodeString(b.Token); err != nil {
		http.Error(w, "令牌不对", 400)
		return
	}
	route := randomID(18)
	r.mu.Lock()
	r.s.Routes[route] = Route{Token: b.Token, Sandbox: b.Sandbox, Created: time.Now()}
	err := r.saveLocked()
	r.mu.Unlock()
	if err != nil {
		http.Error(w, "存不上", 500)
		return
	}
	json.NewEncoder(w).Encode(map[string]string{"route": route})
}

// 电脑请这里推一条：只说「有更新」。一条路由 20 秒最多一条、一天最多 200 条
func (r *Relay) pushSend(w http.ResponseWriter, req *http.Request) {
	if _, ok := r.authHost(req); !ok {
		http.Error(w, "电脑没登记或口令不对", 403)
		return
	}
	var b struct {
		Route string `json:"route"`
	}
	json.NewDecoder(io.LimitReader(req.Body, 4096)).Decode(&b)
	r.mu.Lock()
	rt, ok := r.s.Routes[b.Route]
	now := time.Now().Unix()
	kept := rt.Sent[:0]
	for _, t := range rt.Sent {
		if now-t < 86400 {
			kept = append(kept, t)
		}
	}
	rt.Sent = kept
	busy := len(kept) >= 200 || (len(kept) > 0 && now-kept[len(kept)-1] < 20)
	if ok && !busy {
		rt.Sent = append(rt.Sent, now)
		r.s.Routes[b.Route] = rt
	}
	r.mu.Unlock()
	if !ok {
		http.Error(w, "没有这个路由", 404)
		return
	}
	if busy {
		w.WriteHeader(202) // 刚推过：合并，不再推
		return
	}
	if r.push == nil {
		http.Error(w, "服务器没配推送", 503)
		return
	}
	gone, err := r.push.Send(rt.Token, rt.Sandbox)
	if gone { // 手机删了 App、令牌失效：路由作废
		r.mu.Lock()
		delete(r.s.Routes, b.Route)
		r.saveLocked()
		r.mu.Unlock()
	}
	if err != nil {
		http.Error(w, "推送失败", 502)
	}
}

func randomID(n int) string {
	b := make([]byte, n)
	rand.Read(b)
	return base64.RawURLEncoding.EncodeToString(b)
}

// 简单限流：每个键在一段时间里最多几次
type limiter struct {
	mu   sync.Mutex
	hits map[string][]time.Time
}

func newLimiter() *limiter { return &limiter{hits: map[string][]time.Time{}} }

func (l *limiter) allow(key string, n int, per time.Duration) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	now := time.Now()
	if len(l.hits) > 50000 { // 太多了就清一遍
		for k, v := range l.hits {
			if len(v) == 0 || now.Sub(v[len(v)-1]) > time.Hour {
				delete(l.hits, k)
			}
		}
	}
	kept := l.hits[key][:0]
	for _, t := range l.hits[key] {
		if now.Sub(t) < per {
			kept = append(kept, t)
		}
	}
	if len(kept) >= n {
		l.hits[key] = kept
		return false
	}
	l.hits[key] = append(kept, now)
	return true
}
