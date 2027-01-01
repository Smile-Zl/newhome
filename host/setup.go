package main

import (
	"context"
	_ "embed"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"time"
)

// 电脑上的设置页：双击程序就在浏览器里打开，扫码连手机、选用哪个 AI 干活、要不要开机自启。
// 页面本身不含任何秘密：网址 # 后面是一次性码，页面拿它换管理口令，之后每个请求用 X-Admin 带上。

//go:embed setup.html
var setupPage []byte

// 只认这台电脑自己、直接用 127.0.0.1 或 localhost 打开的（别的网址指到这里来的不认）
func localRequest(r *http.Request) bool {
	from, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return false
	}
	if ip := net.ParseIP(from); ip == nil || !ip.IsLoopback() {
		return false
	}
	name, _, err := net.SplitHostPort(r.Host)
	if err != nil {
		name = r.Host
	}
	return name == "127.0.0.1" || name == "localhost"
}

func (h *Host) setup(w http.ResponseWriter, r *http.Request) { localPage(w, r, setupPage) }

// 只给这台电脑看的一页：页面本身不含秘密
func localPage(w http.ResponseWriter, r *http.Request, page []byte) {
	if !localRequest(r) {
		http.Error(w, "只能在这台电脑上打开", 403)
		return
	}
	for k, v := range map[string]string{
		"Content-Type":            "text/html; charset=utf-8",
		"Cache-Control":           "no-store",
		"Referrer-Policy":         "no-referrer",
		"X-Content-Type-Options":  "nosniff",
		"Content-Security-Policy": "default-src 'none'; img-src data:; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
	} {
		w.Header().Set(k, v)
	}
	w.Write(page)
}

type pagePhone struct {
	ID    string    `json:"id"`
	Name  string    `json:"name"`
	Added time.Time `json:"added"`
}

type pageProvider struct { // 密钥不往页面上给
	ID    string `json:"id"`
	Style string `json:"style"`
	Base  string `json:"base,omitempty"`
	Model string `json:"model,omitempty"`
}

type pageInfo struct {
	Version   string          `json:"version"`
	Computer  string          `json:"computer"`
	Phones    []pagePhone     `json:"phones"`
	Providers []pageProvider  `json:"providers"`
	Found     map[string]bool `json:"found"` // 这台电脑上装了哪个
	Autostart bool            `json:"autostart"`
	Active    int             `json:"active"`
	Isle      *bool           `json:"isle,omitempty"` // 屏幕顶上的岛开没开；这种电脑没有就不给
	IsleBad   bool            `json:"isle_bad,omitempty"`
	Mac       bool            `json:"mac,omitempty"`
}

func (h *Host) pageInfo() pageInfo {
	p := pageInfo{Version: version, Phones: []pagePhone{}, Providers: []pageProvider{}, Found: map[string]bool{}, Autostart: autostartOn(), Mac: runtime.GOOS == "darwin"}
	p.Computer, _ = os.Hostname()
	for id, name := range map[string]string{"claude-code": "claude", "codex": "codex"} {
		p.Found[id] = hasCLI(name)
	}
	if isleCan {
		on := h.isleOn()
		p.Isle = &on
		h.mu.Lock()
		p.IsleBad = on && h.isleBad
		h.mu.Unlock()
	}
	h.st.Read(func(s *State) {
		for _, x := range s.Phones {
			p.Phones = append(p.Phones, pagePhone{x.ID, x.Name, x.Added})
		}
		for _, x := range s.Providers {
			p.Providers = append(p.Providers, pageProvider{x.ID, x.Style, x.Base, x.Model})
		}
		for _, t := range s.Tasks {
			if t.State == "active" {
				p.Active++
			}
		}
	})
	return p
}

// 设置页用的几个管理操作
func (h *Host) adminSetup(op string, body map[string]string) (string, error) {
	switch op {
	case "page":
		b, err := json.Marshal(h.pageInfo())
		return string(b), err
	case "qr":
		const ttl = 5 * time.Minute
		inv, err := h.st.NewInvite(h.port, ttl)
		if err != nil {
			return "", err
		}
		q, err := qrMake(inv)
		if err != nil {
			return "", err
		}
		b, err := json.Marshal(map[string]any{"invite": inv, "svg": q.svg(), "seconds": int(ttl.Seconds())})
		return string(b), err
	case "provider_off":
		return "ok", h.st.Do(func(s *State) error {
			for i, p := range s.Providers {
				if p.ID == body["id"] {
					s.Providers = append(s.Providers[:i:i], s.Providers[i+1:]...)
					return nil
				}
			}
			return nil
		})
	case "autostart":
		on := body["on"] == "on"
		if !on && body["on"] != "off" {
			return "", errors.New("写 on 或 off")
		}
		if def, _ := filepath.Abs(defaultDir()); on && (h.st.Dir() != def || h.port != defaultPort) { // 自启开的是平常那一份：自己换过目录或端口的，自启会开成另一个
			return "", errors.New("后台使用了自定义的数据目录或端口，请自行设置登录时启动")
		}
		return "ok", setAutostart(on)
	case "ticket": // 打开设置页的一次性码
		return h.ticket(), nil
	case "quit": // idle：手上有活就不停（换新版本时用）
		if h.quit == nil {
			return "", errors.New("停不了")
		}
		if !h.leave(body["idle"] != "") {
			return "", errWorking
		}
		time.AfterFunc(300*time.Millisecond, h.quit) // 先把这句回完
		return "ok", nil
	}
	return "", errors.New("没有这个操作")
}

var errWorking = errors.New("有任务正在运行")

// 从现在起不再领新活。idle：手上有活（包括在等批准的、正在看网页的）就不答应。看和定在同一把锁里，中间插不进新活
func (h *Host) leave(idle bool) bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	if idle && (h.active > 0 || len(h.running) > 0 || h.taking > 0) {
		return false
	}
	h.leaving = true
	return true
}

// 设置页的名字当编号用：新加的不能顶掉已有的，也不能冒用 Claude Code、Codex 的
func (h *Host) nameFree(p Provider, fresh bool) error {
	api := p.Style == "openai" || p.Style == "anthropic"
	if api && (strings.EqualFold(p.ID, "claude-code") || strings.EqualFold(p.ID, "codex")) {
		return errors.New("这个名称已被占用，请换一个")
	}
	taken := false
	h.st.Read(func(s *State) {
		for _, x := range s.Providers {
			taken = taken || x.ID == p.ID
		}
	})
	if api && fresh && taken {
		return errors.New("这个名称已被占用，请换一个")
	}
	return nil
}

const ticketTTL = 2 * time.Minute

func (h *Host) ticket() string {
	code := randomID(24)
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.tickets == nil {
		h.tickets = map[string]time.Time{}
	}
	for k, t := range h.tickets {
		if time.Now().After(t) {
			delete(h.tickets, k)
		}
	}
	h.tickets[code] = time.Now().Add(ticketTTL)
	return code
}

// 页面拿一次性码换管理口令：用过就作废
func (h *Host) enter(w http.ResponseWriter, r *http.Request) {
	if !localRequest(r) {
		http.Error(w, "只能在这台电脑上打开", 403)
		return
	}
	var body struct{ Code string }
	json.NewDecoder(io.LimitReader(r.Body, 4<<10)).Decode(&body)
	h.mu.Lock()
	until, ok := h.tickets[body.Code]
	delete(h.tickets, body.Code)
	h.mu.Unlock()
	if !ok || time.Now().After(until) {
		http.Error(w, "这个页面已失效", 403)
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	io.WriteString(w, h.st.adminToken())
}

// 程序放在固定的地方：从下载文件夹双击的，拷一份过去，删了下载的那份也不影响
func homePath() (string, error) {
	name := "newhome-host"
	if runtime.GOOS == "windows" {
		d, err := os.UserCacheDir() // %LOCALAPPDATA%
		if err != nil {
			return "", err
		}
		return filepath.Join(d, "Programs", "YowoHost", name+".exe"), nil
	}
	return filepath.Join(defaultDir(), "bin", name), nil
}

// 把自己拷成 to 旁边的一份临时文件
func copySelf(to string) (string, error) {
	me, err := os.Executable()
	if err != nil {
		return "", err
	}
	if err := os.MkdirAll(filepath.Dir(to), 0o755); err != nil {
		return "", err
	}
	in, err := os.Open(me)
	if err != nil {
		return "", err
	}
	defer in.Close()
	out, err := os.CreateTemp(filepath.Dir(to), "new-*"+filepath.Ext(to))
	if err != nil {
		return "", err
	}
	_, err = io.Copy(out, in)
	if err == nil {
		err = out.Chmod(0o755)
	}
	if e := out.Close(); err == nil {
		err = e
	}
	if err != nil {
		os.Remove(out.Name())
		return "", err
	}
	return out.Name(), nil
}

// 固定的地方还没有的话，放一份过去（打开自启时用；换新版本走 openSetup）
func placed() (string, error) {
	to, err := homePath()
	if err != nil {
		return "", err
	}
	if _, err := os.Stat(to); err == nil {
		return to, nil
	}
	tmp, err := copySelf(to)
	if err != nil {
		return "", err
	}
	if err := rename(tmp, to); err != nil {
		os.Remove(tmp)
		return "", err
	}
	return to, nil
}

func rename(from, to string) error { // Windows 上刚停的程序、杀毒软件过一会儿才松手
	var err error
	for i := 0; i < 20; i++ {
		if err = os.Rename(from, to); err == nil {
			return nil
		}
		time.Sleep(250 * time.Millisecond)
	}
	return err
}

func same(a, b string) bool {
	x, e1 := os.ReadFile(a)
	y, e2 := os.ReadFile(b)
	return e1 == nil && e2 == nil && string(x) == string(y)
}

// 在后台开起来，不占着窗口；已经开着就什么都不做。输出写进数据目录的 host.log
func startBackground(exe, dir string, port int, token string) error {
	if _, err := askRunning(port, token, "status", nil); !errors.Is(err, errNotRunning) {
		return err
	}
	logPath := filepath.Join(dir, "host.log")
	if i, err := os.Stat(logPath); err == nil && i.Size() > 5<<20 {
		os.Rename(logPath, logPath+".old")
	}
	log, err := os.OpenFile(logPath, os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o600)
	if err != nil {
		return err
	}
	defer log.Close()
	cmd := exec.Command(exe, "run", "-data", dir, "-port", fmt.Sprint(port))
	cmd.Dir, cmd.Stdout, cmd.Stderr = dir, log, log
	detach(cmd)
	if err := cmd.Start(); err != nil {
		return err
	}
	ended := make(chan error, 1) // 起不来（端口被占、数据锁着）它会马上退
	go func() { ended <- cmd.Wait() }()
	for i := 0; i < 60; i++ {
		select {
		case <-ended:
			return fmt.Errorf("没能启动，原因在 %s", logPath)
		case <-time.After(250 * time.Millisecond):
		}
		if _, err := askRunning(port, token, "status", nil); err == nil {
			return nil
		}
	}
	cmd.Process.Kill() // 卡着不应声的别留着：它占着程序文件和数据锁，旧版本换不回来
	select {
	case <-ended:
	case <-time.After(5 * time.Second):
	}
	return fmt.Errorf("启动超时，详情在 %s", logPath)
}

// 双击打开：放好、开起来、打开设置页
func openSetup(dir string, port int, token string) error {
	exe, err := homePath()
	if err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Dir(exe), 0o755); err != nil {
		return err
	}
	news, err := install(exe, dir, port, token)
	if err != nil {
		return err
	}
	if news != "" { // 放开了锁再弹：不然没点掉之前，再双击都得等着
		note(news)
	}
	code, err := askRunning(port, token, "ticket", nil)
	if err != nil {
		return err
	}
	u := fmt.Sprintf("http://127.0.0.1:%d/setup#%s", port, code) // 只给一次性码：网址会留在别的进程看得到的地方
	if err := openURL(u); err != nil {
		note(say("请在这台电脑的浏览器中打开（2 分钟内有效）：", "Open this in a browser on this computer (valid for 2 minutes): ") + u)
	}
	return nil
}

// 把这一份放到固定的地方并开起来。连着双击几次的排队来；新的开不起来就换回旧的
// 顺带要跟人说一句的，放在 news 里
func install(exe, dir string, port int, token string) (news string, err error) {
	var unlock func()
	for i := 0; i < 240; i++ {
		if unlock, err = lockFile(filepath.Join(filepath.Dir(exe), "install.lock")); !errors.Is(err, errLocked) {
			break
		}
		time.Sleep(250 * time.Millisecond)
	}
	if err != nil {
		return "", err
	}
	defer unlock()
	me, err := os.Executable()
	if err != nil {
		return "", err
	}
	if same(me, exe) {
		return "", startBackground(exe, dir, port, token)
	}
	next, err := copySelf(exe) // 先拷好，再停旧的
	if err != nil {
		return "", err
	}
	defer os.Remove(next) // 换上以后就不在了；没换上才真的删
	if err := stopIdle(port, token); err != nil {
		if !strings.Contains(err.Error(), errWorking.Error()) {
			return "", err
		}
		return say("有任务正在运行，暂时没有更新。任务结束后再次打开即可更新。", "A task is running, so Yowo Host wasn’t updated. Open it again when the task ends to update."), nil
	}
	old := exe + ".old"
	os.Remove(old)
	had := false
	if _, e := os.Lstat(exe); !errors.Is(e, os.ErrNotExist) { // 有旧的就先留好一份：留不下就不换，免得新的开不起来时没处退
		if err := rename(exe, old); err != nil {
			startBackground(exe, dir, port, token)
			return "", err
		}
		had = true
	}
	if err = rename(next, exe); err == nil {
		err = startBackground(exe, dir, port, token)
	}
	if err != nil && had { // 新的没开起来：换回旧的
		os.Remove(exe)
		if rename(old, exe) == nil {
			if e := startBackground(exe, dir, port, token); e == nil {
				return say("未能更新，仍在使用原来的版本：", "Couldn’t update. Still using the previous version: ") + err.Error(), nil
			}
		}
		return "", err
	}
	os.Remove(old)
	return "", err
}

// 让开着的后台停下（没开就不用）；手上有活就不停
func stopIdle(port int, token string) error {
	for i := 0; ; i++ {
		_, err := askRunning(port, token, "quit", map[string]string{"idle": "1"})
		if errors.Is(err, errNotRunning) {
			return nil
		}
		if err == nil {
			break
		}
		if i == 3 { // 碰巧在看有没有到点的活，会有一瞬间算作在忙：多问几次
			return err
		}
		time.Sleep(300 * time.Millisecond)
	}
	for i := 0; i < 120; i++ {
		if _, err := askRunning(port, token, "status", nil); errors.Is(err, errNotRunning) {
			return nil
		}
		time.Sleep(250 * time.Millisecond)
	}
	return errors.New("旧版本没有停下来")
}

func openURL(u string) error {
	switch runtime.GOOS {
	case "windows":
		return exec.Command("rundll32", "url.dll,FileProtocolHandler", u).Start()
	case "darwin":
		return exec.Command("open", u).Start()
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	return exec.CommandContext(ctx, "xdg-open", u).Run()
}
