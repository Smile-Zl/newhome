package main

import (
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func fillSecrets(s *State) error {
	s.Providers = []Provider{{ID: "甲", Style: "openai", Key: "sk-first"}, {ID: "本机", Style: "openai", Base: "http://localhost:1"}, {ID: "乙", Style: "openai", Key: "sk-second"}}
	s.Mail = &MailConf{Server: "imap.x:993", User: "me@x", Pass: "mail-pass"}
	s.Calendars = []string{"https://x/private-cal.ics"}
	s.Pushes = map[string]PushTo{"p": {Token: "push-route"}}
	s.Phones = []Phone{{ID: "p", Name: "iPhone"}}
	s.Tasks = []Task{{ID: "t", Title: "每天看一眼", State: "active", Phone: "p"}, {ID: "u", Title: "岛上交代的", State: "active", PC: true}}
	s.Runs = []Run{{ID: "t.1", Task: "t", State: "done", Files: []string{"a.md"}}}
	return nil
}

func disk(t *testing.T, dir string) string {
	b, err := os.ReadFile(filepath.Join(dir, "state.json"))
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

// 这台电脑能不能锁：不能锁的（Linux）照旧明文，那几条不测
func canLock(t *testing.T) {
	t.Setenv("YOWO_PLAIN", "")
	if _, err := vaultLock([]byte("x")); errors.Is(err, errNoVault) {
		t.Skip(err)
	} else if err != nil {
		t.Fatal("锁不上：", err)
	}
}

func TestSealed(t *testing.T) {
	canLock(t)
	dir := t.TempDir()
	st, err := Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	if err := st.Do(fillSecrets); err != nil {
		t.Fatal(err)
	}
	raw := disk(t, dir)
	for _, bad := range []string{"sk-first", "sk-second", "mail-pass", "private-cal", "push-route", st.s.Admin, st.s.Key, st.s.RelaySecret} {
		if strings.Contains(raw, bad) {
			t.Fatal("文件里看得见", bad)
		}
	}
	for _, want := range []string{"me@x", "每天看一眼", st.s.HostID, `"sealed"`} { // 不是密钥的照旧看得懂
		if !strings.Contains(raw, want) {
			t.Fatal("文件里少了", want)
		}
	}
	if st.s.Providers[0].Key != "sk-first" || st.s.Mail.Pass != "mail-pass" || st.s.Sealed != "" {
		t.Fatal("存的时候把正用着的那份掏空了")
	}
	was := st.lock
	st.Do(func(s *State) error { s.Seq++; return nil })
	if st.lock != was {
		t.Fatal("密钥没变，不用重锁")
	}
	st.Do(func(s *State) error { s.Providers[0].Key = "sk-new"; return nil })
	if st.lock == was {
		t.Fatal("密钥变了没重锁")
	}
	back, err := Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	p := back.s.Providers
	if p[0].Key != "sk-new" || p[1].Key != "" || p[2].Key != "sk-second" || back.s.Mail.Pass != "mail-pass" || back.s.Calendars[0] != "https://x/private-cal.ics" || back.s.Pushes["p"].Token != "push-route" || back.s.Admin != st.s.Admin || back.PublicKey() != st.PublicKey() {
		t.Fatalf("读回来的不一样 %+v", back.s)
	}
	// 改到一半出错：内存里退回去，文件不动
	raw = disk(t, dir)
	if back.Do(func(s *State) error { s.Providers[0].Key = "sk-half"; return errors.New("不干了") }) == nil || back.s.Providers[0].Key != "sk-new" || disk(t, dir) != raw {
		t.Fatal("没退回去")
	}
}

// 以前明文存的：打开一存就锁上，内容不变
func TestSealOld(t *testing.T) {
	dir := t.TempDir()
	old, err := Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	if old.Do(fillSecrets) != nil || !strings.Contains(disk(t, dir), "sk-first") {
		t.Fatal("旧样子没摆好")
	}
	canLock(t)
	st, err := Open(dir)
	if err != nil || st.Recover() != nil {
		t.Fatal(err)
	}
	if strings.Contains(disk(t, dir), "sk-first") || st.s.Providers[0].Key != "sk-first" || st.s.HostID != old.s.HostID || st.PublicKey() != old.PublicKey() {
		t.Fatal("没换过来")
	}
}

// 换了电脑、账户重置过：说清楚，不动文件；点头以后任务和文件留着，旧的另存一份
func TestStartOver(t *testing.T) {
	canLock(t)
	dir := t.TempDir()
	st, _ := Open(dir)
	st.Do(fillSecrets)
	raw := strings.Replace(disk(t, dir), st.lock, st.lock[:4]+"AAAA"+st.lock[8:], 1)
	if strings.HasPrefix(st.lock, "mac:") {
		raw = strings.Replace(disk(t, dir), st.lock, "mac:没有这把:AAAA", 1)
	}
	os.WriteFile(filepath.Join(dir, "state.json"), []byte(raw), 0o600)
	if _, err := Open(dir); !errors.Is(err, errSealed) {
		t.Fatal("坏锁没认出来", err)
	}
	if disk(t, dir) != raw {
		t.Fatal("打不开就别动它")
	}
	if err := startOver(dir); err != nil {
		t.Fatal(err)
	}
	kept, _ := filepath.Glob(filepath.Join(dir, "state-2*.json"))
	if len(kept) != 1 {
		t.Fatal("旧的没另存", kept)
	}
	if b, _ := os.ReadFile(kept[0]); string(b) != raw {
		t.Fatal("另存的不是原来那份")
	}
	n, err := Open(dir)
	if err != nil {
		t.Fatal(err)
	}
	s := n.s
	if len(s.Tasks) != 2 || s.Tasks[0].State != "paused" || s.Tasks[1].State != "active" || len(s.Runs) != 1 || len(s.Phones) != 0 || s.Mail != nil || len(s.Providers) != 3 || s.Providers[0].Key != "" || s.HostID == st.s.HostID || s.HostID == "" || s.Admin == "" {
		t.Fatalf("重新开始以后 %+v", s)
	}
}

// 锁一次、开一次要多久：每回存东西都可能碰到
func TestSealFast(t *testing.T) {
	canLock(t)
	at := time.Now()
	for i := 0; i < 20; i++ {
		s, err := vaultLock([]byte(strings.Repeat("x", 4000)))
		if err != nil {
			t.Fatal(err)
		}
		if b, err := vaultOpen(s); err != nil || len(b) != 4000 {
			t.Fatal(err)
		}
	}
	if d := time.Since(at); d > 2*time.Second {
		t.Fatal("太慢", d)
	}
}
