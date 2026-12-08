package main

import (
	"context"
	"os"
	"testing"
	"time"
)

// 三方串起来：真的新家服务器（RELAY_URL）、这台后台、一部只经服务器说话的手机
func TestThroughRelay(t *testing.T) {
	relay := os.Getenv("RELAY_URL")
	if relay == "" {
		t.Skip("要先起新家服务器，设 RELAY_URL")
	}
	st, err := Open(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	st.Do(func(s *State) error { s.Relay = relay; return nil })
	h := NewHost(st)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	go h.Serve(ctx, "127.0.0.1:0")
	time.Sleep(2 * time.Second) // 等它连上服务器
	link, _ := st.NewInvite(8787, time.Minute)
	p := newPhone(t, st, relay+"/to/"+st.s.HostID) // 手机只认识服务器
	if err := p.pair(t, code(t, link)); err != nil {
		t.Fatal("经服务器配对失败：", err)
	}
	r := p.call(t, "status", nil)
	if r["error"] != nil || r["result"].(map[string]any)["host"] != st.s.HostID {
		t.Fatal("经服务器问状态不对：", r)
	}
}
