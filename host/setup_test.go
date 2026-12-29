package main

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"encoding/xml"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
)

func TestSetupPageLocalOnly(t *testing.T) {
	h, _ := setup(t)
	get := func(remote, host string) int {
		r := httptest.NewRequest("GET", "/setup", nil)
		r.RemoteAddr, r.Host = remote, host
		w := httptest.NewRecorder()
		h.setup(w, r)
		if w.Code == 200 && strings.Contains(w.Body.String(), h.st.adminToken()) {
			t.Fatal("页面里不该有口令")
		}
		return w.Code
	}
	for _, c := range []struct {
		remote, host string
		want         int
	}{{"127.0.0.1:5", "127.0.0.1:8787", 200}, {"[::1]:5", "localhost:8787", 200}, {"192.168.1.9:5", "127.0.0.1:8787", 403}, {"127.0.0.1:5", "evil.example:8787", 403}, {"203.0.113.1:0", "127.0.0.1", 403}} {
		if got := get(c.remote, c.host); got != c.want {
			t.Errorf("%s %s：%d，该是 %d", c.remote, c.host, got, c.want)
		}
	}
}

func TestSetupAdmin(t *testing.T) {
	h, _ := setup(t)
	ask := func(op, token, body string) (int, string) {
		r := httptest.NewRequest("POST", "/admin/"+op, strings.NewReader(body))
		r.RemoteAddr, r.Host = "127.0.0.1:5", "127.0.0.1:8787"
		r.SetPathValue("op", op)
		r.Header.Set("X-Admin", token)
		w := httptest.NewRecorder()
		h.admin(w, r)
		b, _ := io.ReadAll(w.Result().Body)
		return w.Code, strings.TrimSpace(string(b))
	}
	tok := h.st.adminToken()
	if code, _ := ask("page", "", "{}"); code != http.StatusForbidden {
		t.Fatal("没口令也能看：", code)
	}
	if code, s := ask("provider", tok, `{"style":"openai","name":"测试","base":"https://api.example.com/v1","model":"m","key":"sk-secret"}`); code != 200 {
		t.Fatal(s)
	}
	code, s := ask("page", tok, "{}")
	var p pageInfo
	if code != 200 || json.Unmarshal([]byte(s), &p) != nil || strings.Contains(s, "sk-secret") {
		t.Fatal("设置页的数据不对，或者带出了密钥：", s)
	}
	n := len(p.Providers)
	if _, s := ask("provider_off", tok, `{"id":"测试"}`); s != "ok" {
		t.Fatal(s)
	}
	if got := h.pageInfo(); len(got.Providers) != n-1 {
		t.Fatal("没移除：", got.Providers)
	}
	_, s = ask("qr", tok, "{}")
	var q struct {
		Invite, SVG string
		Seconds     int
	}
	if json.Unmarshal([]byte(s), &q) != nil || !strings.HasPrefix(q.Invite, "newhome://host?") || !strings.HasPrefix(q.SVG, "<svg ") || q.Seconds != 300 {
		t.Fatal(s)
	}
	if code, _ := ask("autostart", tok, `{"on":"on"}`); code != 400 {
		t.Fatal("自定义数据目录不该能开自启")
	}
	if code, _ := ask("provider", tok, `{"style":"openai","name":"Codex","base":"https://api.example.com/v1","model":"m","key":"k"}`); code != 400 {
		t.Fatal("API 服务不能叫 codex：会顶掉本机的 Codex")
	}
	add := `{"new":"1","style":"openai","name":"甲","base":"https://api.example.com/v1","model":"m","key":"k"}`
	if code, s := ask("provider", tok, add); code != 200 {
		t.Fatal(s)
	}
	if code, _ := ask("provider", tok, add); code != 400 {
		t.Fatal("同名的不能悄悄顶掉")
	}
	stopped := make(chan struct{})
	h.quit = func() { close(stopped) }
	h.mu.Lock()
	h.active++
	h.mu.Unlock()
	if code, _ := ask("quit", tok, `{"idle":"1"}`); code != 400 || h.leaving {
		t.Fatal("手上有活，不该答应换版本")
	}
	h.release()
	if _, s := ask("quit", tok, "{}"); s != "ok" {
		t.Fatal(s)
	}
	<-stopped
	if h.take() {
		t.Fatal("准备退出了，不该再领新活")
	}
}

func TestSetupTicket(t *testing.T) {
	h, _ := setup(t)
	enter := func(remote, code string) (int, string) {
		r := httptest.NewRequest("POST", "/setup/enter", strings.NewReader(`{"code":"`+code+`"}`))
		r.RemoteAddr, r.Host = remote, "127.0.0.1:8787"
		w := httptest.NewRecorder()
		h.enter(w, r)
		return w.Code, w.Body.String()
	}
	code := h.ticket()
	if c, _ := enter("192.168.1.9:5", code); c != 403 {
		t.Fatal("别的设备不能换")
	}
	if c, _ := enter("127.0.0.1:5", "x"); c != 403 {
		t.Fatal("乱写的码不能换")
	}
	if c, s := enter("127.0.0.1:5", code); c != 200 || s != h.st.adminToken() {
		t.Fatal(c, s)
	}
	if c, _ := enter("127.0.0.1:5", code); c != 403 {
		t.Fatal("用过的码还能用")
	}
}

// 端口被别的程序占着：不把口令给它
func TestAskRunningChecksPeer(t *testing.T) {
	leaked := false
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		leaked = leaked || r.Header.Get("X-Admin") != ""
		io.WriteString(w, `{"app":"newhome-host","proof":"00"}`)
	}))
	defer srv.Close()
	u, _ := url.Parse(srv.URL)
	port, _ := strconv.Atoi(u.Port())
	if _, err := askRunning(port, "secret", "status", nil); err == nil || errors.Is(err, errNotRunning) || leaked {
		t.Fatal(err, leaked)
	}
}

func TestLock(t *testing.T) {
	dir := t.TempDir()
	unlock, err := takeLock(dir)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := takeLock(dir); !errors.Is(err, errLocked) {
		t.Fatal("同一份数据不能开两个：", err)
	}
	unlock()
	unlock, err = takeLock(dir)
	if err != nil {
		t.Fatal("放开以后该拿得到：", err)
	}
	unlock()
	a, err := openReady(dir) // 头一回：存下口令，再开还是同一个
	if err != nil {
		t.Fatal(err)
	}
	b, err := openReady(dir)
	if err != nil || a.adminToken() != b.adminToken() {
		t.Fatal(err)
	}
}

// 这几张用 OpenCV 的解码器核对过能解出原文；指纹变了就要重新核对
func TestQR(t *testing.T) {
	for n, want := range map[int]string{20: "ec3352763ccc", 210: "0847274d2159", 300: "97ae1c77efd9"} {
		q, err := qrMake(strings.Repeat("newhome://host?a=192.168.1.5%3A8787&c=0a1b2c3d4e5f&", 20)[:n])
		if err != nil {
			t.Fatal(err)
		}
		sum := sha256.Sum256([]byte(q.svg()))
		if got := hex.EncodeToString(sum[:6]); got != want {
			t.Errorf("%d 字：%s，该是 %s", n, got, want)
		}
	}
	if _, err := qrMake(strings.Repeat("x", 900)); err == nil {
		t.Error("太长该报错")
	}
}

func TestAutostartText(t *testing.T) {
	mac := autostartText("darwin", "/Users/a & b/host", "/opt/homebrew/bin:/usr/bin")
	if err := xml.Unmarshal([]byte(mac), new(struct{})); err != nil || !strings.Contains(mac, "a &amp; b/host") || !strings.Contains(mac, "/opt/homebrew/bin:/usr/bin") {
		t.Error(err, mac)
	}
	linux := autostartText("linux", "/home/a b/100%/host", "/usr/bin")
	if !strings.Contains(linux, `ExecStart="/home/a b/100%%/host" run`) || !strings.Contains(linux, `Environment="PATH=/usr/bin"`) {
		t.Error(linux)
	}
	if d := autostartText("desktop", "/home/a b/100%/host", ""); !strings.Contains(d, `Exec="/home/a b/100%%/host" start`) {
		t.Error(d)
	}
}

// 测试程序自己当「新版本」被拉起来时：什么都不做，直接退（不然会把整套测试又跑一遍）
func TestMain(m *testing.M) {
	os.Setenv("YOWO_PLAIN", "1") // 别的测试不碰系统的密钥保管；seal_test.go 里那几条自己打开
	if os.Getenv("HOST_TEST_BROKEN") != "" {
		os.Exit(3)
	}
	os.Exit(m.Run())
}

// 新版本开不起来：旧的那份要原样换回去
func TestInstallRollsBack(t *testing.T) {
	t.Setenv("HOST_TEST_BROKEN", "1")
	dir := t.TempDir()
	exe := filepath.Join(dir, "app", "host.exe")
	os.MkdirAll(filepath.Dir(exe), 0o755)
	os.WriteFile(exe, []byte("旧的"), 0o755)
	srv := httptest.NewServer(nil)
	u, _ := url.Parse(srv.URL)
	srv.Close() // 一个没人用的端口
	port, _ := strconv.Atoi(u.Port())
	if _, err := install(exe, dir, port, "x"); err == nil {
		t.Fatal("开不起来该报错")
	}
	if b, _ := os.ReadFile(exe); string(b) != "旧的" {
		t.Fatal("没换回旧的")
	}
	left, _ := filepath.Glob(filepath.Join(filepath.Dir(exe), "new-*"))
	if len(left) > 0 {
		t.Fatal("临时文件没清：", left)
	}
}
