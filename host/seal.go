package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"time"
)

// 密钥、密码不照原样写在 state.json 里：并成一份，交给系统锁上（Windows 按登录的账户加密，Mac 锁它的那把钥匙放进钥匙串），
// 文件里只留锁好的那一串。挡的是：文件被备份、同步、拷走，或者别的程序翻文件时顺眼看见。
// 挡不住的：用同一个账户跑起来的程序，自己也能叫系统打开——那一层靠「先问再做」（gate.go）。
// Linux 多半没有桌面、没有钥匙串：照旧只靠文件权限（只有自己能读）。

type secrets struct {
	Host        string            `json:"host"` // 是哪一份数据的：别的那份的锁换到这儿来，不认
	Key         string            `json:"key,omitempty"`
	RelaySecret string            `json:"relay_secret,omitempty"`
	Admin       string            `json:"admin,omitempty"`
	Providers   map[string]string `json:"providers,omitempty"` // 编号 → 密钥
	Mail        string            `json:"mail,omitempty"`
	Calendars   []string          `json:"calendars,omitempty"` // 订阅链接本身就是钥匙
	Pushes      map[string]PushTo `json:"pushes,omitempty"`
	Invites     []Invite          `json:"invites,omitempty"`
}

var errNoVault = errors.New("这台电脑没有系统自带的密钥保管") // 照旧明文

var errSealed = errors.New("无法读取已保存的密钥：这份数据可能来自其他电脑或其他账户")

// 测试时照原样写，脚本才读得到口令；锁过的照样打得开
func sealOff() bool { return os.Getenv("YOWO_PLAIN") != "" }

// 把密钥、密码从这份里拿出来。s 是拷贝，里面的列表另抄一份再改，不动正用着的
func takeSecrets(s State) (State, secrets) {
	x := secrets{Host: s.HostID, Key: s.Key, RelaySecret: s.RelaySecret, Admin: s.Admin, Calendars: s.Calendars, Pushes: s.Pushes, Invites: s.Invites}
	s.Key, s.RelaySecret, s.Admin, s.Calendars, s.Pushes, s.Invites = "", "", "", nil, nil, nil
	s.Providers = append([]Provider{}, s.Providers...)
	for i, p := range s.Providers {
		if p.Key != "" {
			if x.Providers == nil {
				x.Providers = map[string]string{}
			}
			x.Providers[p.ID], s.Providers[i].Key = p.Key, ""
		}
	}
	if s.Mail != nil {
		m := *s.Mail
		x.Mail, m.Pass, s.Mail = m.Pass, "", &m
	}
	return s, x
}

func (x secrets) putBack(s *State) {
	s.Key, s.RelaySecret, s.Admin, s.Calendars, s.Pushes, s.Invites = x.Key, x.RelaySecret, x.Admin, x.Calendars, x.Pushes, x.Invites
	for i, p := range s.Providers {
		s.Providers[i].Key = x.Providers[p.ID]
	}
	if s.Mail != nil {
		s.Mail.Pass = x.Mail
	}
}

// 要写进文件的那一份。里头的密钥没变，就用上回锁好的，不用每存一次都锁一遍
func (st *Store) sealed() (State, error) {
	if sealOff() && st.lock == "" {
		return st.s, nil
	}
	s, x := takeSecrets(st.s)
	raw, err := json.Marshal(x)
	if err != nil {
		return s, err
	}
	if st.lock == "" || !bytes.Equal(raw, st.inside) {
		lock, err := vaultLock(raw)
		if err != nil {
			if st.lock == "" { // 从来没锁上过：照旧写，总比什么都存不下强
				return st.s, nil
			}
			return s, fmt.Errorf("密钥没能存好：%w", err)
		}
		st.lock, st.inside = lock, raw
	}
	s.Sealed = st.lock
	return s, nil
}

// 读进来的那一份里有锁着的：打开，放回原位
func (st *Store) unseal() error {
	if st.s.Sealed == "" {
		if st.s.Key == "" && st.s.HostID != "" { // 用过的数据，锁着的那一串却不见了：不能当成头一回用，悄悄换一套新的
			return errSealed
		}
		return nil
	}
	began := time.Now()
	raw, err := vaultOpen(st.s.Sealed)
	for i := 0; i < 3 && err != nil && time.Since(began) < 5*time.Second; i++ { // 刚登录进来那一下，系统可能还没备好
		time.Sleep(400 * time.Millisecond)
		raw, err = vaultOpen(st.s.Sealed)
	}
	var x secrets
	if err != nil || json.Unmarshal(raw, &x) != nil || x.Key == "" || x.Host != st.s.HostID {
		return errSealed
	}
	st.lock, st.inside, st.s.Sealed = st.s.Sealed, raw, ""
	x.putBack(&st.s)
	return nil
}

// 锁打不开了（换了电脑、系统账户重置过）：原来那份另存着，任务和做好的文件都留下，密钥重新填、手机重新连。
// 只在人点头以后做，调用时拿着锁
func startOver(dir string) error {
	if _, err := Open(dir); !errors.Is(err, errSealed) { // 问的工夫又打得开了（比如刚把钥匙串解了锁）：不用重来
		return err
	}
	from := filepath.Join(dir, "state.json")
	b, err := readWhole(from)
	if err != nil {
		return err
	}
	var s State
	if err := json.Unmarshal(b, &s); err != nil {
		return err
	}
	if err := writeWhole(filepath.Join(dir, "state-"+time.Now().Format("20060102-150405.000")+".json"), b); err != nil {
		return err
	}
	for _, p := range s.Phones { // 跟平常撤销手机一样：旧编号不能再拿来配，等着点头的作废
		s.Revoked = append(s.Revoked, p.ID)
	}
	for i := range s.Approvals {
		if s.Approvals[i].State == "pending" {
			s.Approvals[i].State = "expired"
		}
	}
	s.Sealed, s.HostID, s.Phones = "", "", nil
	s, _ = takeSecrets(s)
	s.Mail = nil
	for i := range s.Tasks { // 交代它的那台手机连不上了：没人看得见，也没人点头，别再自己跑
		if t := &s.Tasks[i]; t.State == "active" && !t.PC {
			t.State = "paused"
		}
	}
	if b, err = json.MarshalIndent(s, "", " "); err != nil {
		return err
	}
	if err := writeWhole(from, b); err != nil {
		return err
	}
	st, err := Open(dir) // 新的钥匙和口令当场生成、存下：不然后台和设置页各生成各的，对不上
	if err != nil {
		return err
	}
	return st.Do(func(*State) error { return nil })
}
