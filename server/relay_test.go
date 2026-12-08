package main

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func setup(t *testing.T) *httptest.Server {
	r, err := NewRelay(t.TempDir(), nil)
	if err != nil {
		t.Fatal(err)
	}
	s := httptest.NewServer(r.Routes())
	t.Cleanup(s.Close)
	return s
}

func post(t *testing.T, url, body string, hdr ...string) *http.Response {
	req, _ := http.NewRequest("POST", url, strings.NewReader(body))
	for i := 0; i+1 < len(hdr); i += 2 {
		req.Header.Set(hdr[i], hdr[i+1])
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	return resp
}

func TestRegisterAndOffline(t *testing.T) {
	s := setup(t)
	secret := strings.Repeat("s", 30)
	if r := post(t, s.URL+"/host/register", `{"host":"HOST12345","secret":"`+secret+`"}`); r.StatusCode != 200 {
		t.Fatal("登记失败", r.StatusCode)
	}
	if r := post(t, s.URL+"/host/register", `{"host":"HOST12345","secret":"`+strings.Repeat("x", 30)+`"}`); r.StatusCode != 409 {
		t.Fatal("别人不能抢同一个编号")
	}
	if r := post(t, s.URL+"/to/HOST12345/call", `{}`); r.StatusCode != 503 {
		t.Fatal("电脑没在等活：要说不在线", r.StatusCode)
	}
	if r := post(t, s.URL+"/to/HOST12345/admin", `{}`); r.StatusCode != 404 {
		t.Fatal("只递 pair 和 call")
	}
	if r := post(t, s.URL+"/push", `{"route":"x"}`, "X-Host", "HOST12345", "X-Secret", "错的"); r.StatusCode != 403 {
		t.Fatal("口令不对不能推")
	}
}

func TestPushRegisterValidates(t *testing.T) {
	s := setup(t)
	if r := post(t, s.URL+"/push/register", `{"token":"不是十六进制不是十六进制不是十六进制不是十六进制"}`); r.StatusCode != 400 {
		t.Fatal("令牌格式不对要拒")
	}
	if r := post(t, s.URL+"/push/register", `{"token":"`+strings.Repeat("ab", 32)+`"}`); r.StatusCode != 200 {
		t.Fatal("正常令牌要收")
	}
}

func TestLimiter(t *testing.T) {
	l := newLimiter()
	for i := 0; i < 3; i++ {
		if !l.allow("k", 3, time.Minute) {
			t.Fatal("前三次要放")
		}
	}
	if l.allow("k", 3, time.Minute) {
		t.Fatal("第四次要拦")
	}
}
