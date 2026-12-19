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
	"time"
)

// 电脑上的设置页：双击程序就在浏览器里打开，扫码连手机、选用哪个 AI 干活、要不要开机自启。
// 页面本身不含任何秘密；管理口令放在网址 # 后面（不会发给服务器，也不进日志），每个请求用 X-Admin 带上。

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

func (h *Host) setup(w http.ResponseWriter, r *http.Request) {
	if !localRequest(r) {
		http.Error(w, "只能在这台电脑上打开", 403)
		return
	}
	for k, v := range map[string]string{
		"Content-Type":            "text/html; charset=utf-8",
		"Cache-Control":           "no-store",
		"Referrer-Policy":         "no-referrer",
		"X-Content-Type-Options":  "nosniff",
		"Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
	} {
		w.Header().Set(k, v)
	}
	w.Write(setupPage)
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
}

func (h *Host) pageInfo() pageInfo {
	p := pageInfo{Version: version, Phones: []pagePhone{}, Providers: []pageProvider{}, Found: map[string]bool{}, Autostart: autostartOn()}
	p.Computer, _ = os.Hostname()
	for id, name := range map[string]string{"claude-code": "claude", "codex": "codex"} {
		_, err := exec.LookPath(name)
		p.Found[id] = err == nil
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
	case "quit": // idle：手上有活就不停（换新版本时用）
		if body["idle"] != "" && h.working() {
			return "", errors.New("有任务正在运行")
		}
		if h.quit == nil {
			return "", errors.New("停不了")
		}
		time.AfterFunc(300*time.Millisecond, h.quit) // 先把这句回完
		return "ok", nil
	}
	return "", errors.New("没有这个操作")
}

func (h *Host) working() bool {
	busy := false
	h.st.Read(func(s *State) {
		for _, r := range s.Runs {
			if r.State == "running" || r.State == "waiting" && r.Wait != "quota" {
				busy = true
			}
		}
	})
	return busy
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

// 拷到固定的地方，回那里的路径。已经在那里、或者那里的一模一样，就不动
func place(to string, stop func() error) error {
	me, err := os.Executable()
	if err != nil {
		return err
	}
	if a, e := os.Stat(me); e == nil {
		if b, e := os.Stat(to); e == nil && os.SameFile(a, b) {
			return nil
		}
	}
	if same(me, to) {
		return nil
	}
	if err := stop(); err != nil { // 旧的开着就换不掉
		return err
	}
	if err := os.MkdirAll(filepath.Dir(to), 0o755); err != nil {
		return err
	}
	in, err := os.Open(me)
	if err != nil {
		return err
	}
	defer in.Close()
	tmp := to + ".new"
	out, err := os.OpenFile(tmp, os.O_CREATE|os.O_TRUNC|os.O_WRONLY, 0o755)
	if err != nil {
		return err
	}
	_, err = io.Copy(out, in)
	if e := out.Close(); err == nil {
		err = e
	}
	if err != nil {
		os.Remove(tmp)
		return err
	}
	for i := 0; ; i++ { // Windows 上刚停的程序过一会儿才松手
		if err = os.Rename(tmp, to); err == nil || i == 20 {
			break
		}
		time.Sleep(250 * time.Millisecond)
	}
	if err != nil {
		os.Remove(tmp)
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
	ended := make(chan error, 1)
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
	return fmt.Errorf("启动超时，详情在 %s", logPath)
}

// 双击打开：放好、开起来、打开设置页
func openSetup(dir string, port int, token string) error {
	exe, err := homePath()
	if err != nil {
		return err
	}
	err = place(exe, func() error {
		if _, err := askRunning(port, token, "quit", map[string]string{"idle": "1"}); err != nil {
			if errors.Is(err, errNotRunning) {
				return nil
			}
			return err
		}
		for i := 0; i < 60; i++ {
			if _, err := askRunning(port, token, "status", nil); errors.Is(err, errNotRunning) {
				return nil
			}
			time.Sleep(250 * time.Millisecond)
		}
		return errors.New("旧版本没停下来")
	})
	if err != nil {
		if _, e := askRunning(port, token, "status", nil); e != nil { // 旧的还在干活：先用着旧的，打开它的页
			return err
		}
		fmt.Println("暂时没有更新到新版本：", err)
	}
	if err := startBackground(exe, dir, port, token); err != nil {
		return err
	}
	u := fmt.Sprintf("http://127.0.0.1:%d/setup#%s", port, token)
	if err := openURL(u); err != nil {
		fmt.Println("请在这台电脑的浏览器中打开：", u)
	}
	return nil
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
