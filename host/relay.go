package main

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"math/rand/v2"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strconv"
	"strings"
	"time"
)

// 连新家服务器：电脑主动连出去等活（家里不用开端口、不用公网地址），手机在外面也能找到它。
// 递过来的都是手机加密好的请求，服务器看不懂；这边当成本机请求处理，回话再递回去。
func (h *Host) relayLoop(ctx context.Context, mux http.Handler) {
	cl := &http.Client{Timeout: 40 * time.Second, CheckRedirect: noRedirect}
	registered := ""
	fails := 0
	backoff := func(resp *http.Response) { // 连不上、服务器忙：越等越久（最多一分钟），带一点随机，服务器说了等多久就照着等
		fails++
		d := time.Duration(1<<min(fails, 6)) * time.Second
		if resp != nil {
			if s, err := strconv.Atoi(resp.Header.Get("Retry-After")); err == nil && s > 0 {
				d = time.Duration(min(s, 600)) * time.Second
			}
		}
		sleep(ctx, min(d, 60*time.Second)+time.Duration(rand.Int64N(int64(d/2+time.Second))))
	}
	for ctx.Err() == nil {
		var relay, secret, id string
		h.st.Read(func(s *State) { relay, secret, id = strings.TrimRight(s.Relay, "/"), s.RelaySecret, s.HostID })
		if relay == "" || !relayOK(relay) {
			sleep(ctx, 15*time.Second)
			continue
		}
		if registered != relay {
			b, _ := json.Marshal(map[string]string{"host": id, "secret": secret})
			resp, err := cl.Post(relay+"/host/register", "application/json", bytes.NewReader(b))
			if err != nil || resp.StatusCode != 200 {
				if resp != nil {
					resp.Body.Close()
				}
				backoff(resp)
				continue
			}
			resp.Body.Close()
			registered = relay
		}
		req, _ := http.NewRequestWithContext(ctx, "GET", relay+"/host/next", nil)
		req.Header.Set("X-Host", id)
		req.Header.Set("X-Secret", secret)
		resp, err := cl.Do(req)
		if err != nil {
			backoff(nil)
			continue
		}
		if resp.StatusCode == 403 {
			resp.Body.Close()
			registered = "" // 服务器那边忘了：重新登记
			backoff(resp)
			continue
		}
		if resp.StatusCode == 204 { // 没活，接着等
			resp.Body.Close()
			fails = 0
			continue
		}
		if resp.StatusCode != 200 {
			resp.Body.Close()
			backoff(resp)
			continue
		}
		fails = 0
		var j struct {
			RID, Path, Body string
		}
		err = json.NewDecoder(io.LimitReader(resp.Body, 8<<20)).Decode(&j)
		resp.Body.Close()
		if err != nil || (j.Path != "pair" && j.Path != "call") {
			continue
		}
		go func() { // 一件一件处理，不挡着下一件
			rec := httptest.NewRecorder()
			r, _ := http.NewRequestWithContext(ctx, "POST", "/"+j.Path, strings.NewReader(j.Body))
			r.RemoteAddr = "203.0.113.1:0" // 经中转来的：当外人，管理口不认
			mux.ServeHTTP(rec, r)
			b, _ := json.Marshal(map[string]any{"rid": j.RID, "status": rec.Code, "body": rec.Body.String()})
			rq, _ := http.NewRequestWithContext(ctx, "POST", relay+"/host/reply", bytes.NewReader(b))
			rq.Header.Set("X-Host", id)
			rq.Header.Set("X-Secret", secret)
			rq.Header.Set("Content-Type", "application/json")
			if rs, err := cl.Do(rq); err == nil {
				rs.Body.Close()
			}
		}()
	}
}

// 网关地址：只认 https；http 只给本机测试用（按主机名精确比，不按开头几个字）
func relayOK(raw string) bool {
	u, err := url.Parse(raw)
	if err != nil || u.User != nil || u.RawQuery != "" || u.Fragment != "" || u.Hostname() == "" {
		return false
	}
	switch u.Scheme {
	case "https":
		return true
	case "http":
		h := u.Hostname()
		return h == "127.0.0.1" || h == "localhost" || h == "::1"
	}
	return false
}

func sleep(ctx context.Context, d time.Duration) {
	select {
	case <-ctx.Done():
	case <-time.After(d):
	}
}
