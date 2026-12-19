package main

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"encoding/xml"
	"io"
	"net/http"
	"net/http/httptest"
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
	stopped := make(chan struct{})
	h.quit = func() { close(stopped) }
	if _, s := ask("quit", tok, "{}"); s != "ok" {
		t.Fatal(s)
	}
	<-stopped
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
}
