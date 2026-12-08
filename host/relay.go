package main

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"time"
)

// 连新家服务器：电脑主动连出去等活（家里不用开端口、不用公网地址），手机在外面也能找到它。
// 递过来的都是手机加密好的请求，服务器看不懂；这边当成本机请求处理，回话再递回去。
func (h *Host) relayLoop(ctx context.Context, mux http.Handler) {
	cl := &http.Client{Timeout: 40 * time.Second, CheckRedirect: noRedirect}
	registered := ""
	for ctx.Err() == nil {
		var relay, secret, id string
		h.st.Read(func(s *State) { relay, secret, id = strings.TrimRight(s.Relay, "/"), s.RelaySecret, s.HostID })
		if relay == "" || !strings.HasPrefix(relay, "https://") && !strings.HasPrefix(relay, "http://127.0.0.1") && !strings.HasPrefix(relay, "http://localhost") {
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
				sleep(ctx, 30*time.Second)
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
			sleep(ctx, 5*time.Second)
			continue
		}
		if resp.StatusCode == 403 {
			resp.Body.Close()
			registered = "" // 服务器那边忘了：重新登记
			sleep(ctx, 10*time.Second)
			continue
		}
		if resp.StatusCode != 200 {
			resp.Body.Close()
			continue // 204：没活，接着等
		}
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

func sleep(ctx context.Context, d time.Duration) {
	select {
	case <-ctx.Done():
	case <-time.After(d):
	}
}
