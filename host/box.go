package main

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/ecdh"
	"crypto/hkdf"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/url"
	"strings"
	"sync"
	"time"
)

// 手机和后台之间每条消息都加密：双方的 X25519 密钥算出同一把钥匙，AES-256-GCM 封好。
// 中间不管经过谁（Wi-Fi、以后的中转服务器）都只看得到乱码。手机的公钥在配对时登记，别人冒充不了。
type Envelope struct {
	Phone string `json:"phone"`
	Pub   string `json:"pub,omitempty"` // 只有配对那一下带
	Nonce string `json:"nonce"`
	Box   string `json:"box"`
}

// 封在里面的一条请求
type Call struct {
	TS     int64           `json:"ts"`
	ID     string          `json:"id"`
	Method string          `json:"method"`
	Params json.RawMessage `json:"params,omitempty"`
}

func (st *Store) PublicKey() string {
	return base64.RawURLEncoding.EncodeToString(st.priv.PublicKey().Bytes())
}

func (st *Store) aead(peerPub, phone string) (cipher.AEAD, error) {
	raw, err := base64.RawURLEncoding.DecodeString(peerPub)
	if err != nil {
		return nil, errors.New("公钥格式不对")
	}
	pub, err := ecdh.X25519().NewPublicKey(raw)
	if err != nil {
		return nil, errors.New("公钥不对")
	}
	secret, err := st.priv.ECDH(pub)
	if err != nil {
		return nil, err
	}
	key, err := hkdf.Key(sha256.New, secret, []byte("newhome-host-v1"), st.s.HostID+"|"+phone, 32)
	if err != nil {
		return nil, err
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	return cipher.NewGCM(block)
}

func seal(a cipher.AEAD, phone string, v any) (Envelope, error) {
	b, err := json.Marshal(v)
	if err != nil {
		return Envelope{}, err
	}
	nonce := make([]byte, a.NonceSize())
	rand.Read(nonce)
	box := a.Seal(nil, nonce, b, []byte(phone))
	return Envelope{Phone: phone, Nonce: base64.StdEncoding.EncodeToString(nonce), Box: base64.StdEncoding.EncodeToString(box)}, nil
}

func open(a cipher.AEAD, e Envelope) ([]byte, error) {
	nonce, err1 := base64.StdEncoding.DecodeString(e.Nonce)
	box, err2 := base64.StdEncoding.DecodeString(e.Box)
	if err1 != nil || err2 != nil || len(nonce) != a.NonceSize() {
		return nil, errors.New("格式不对")
	}
	return a.Open(nil, nonce, box, []byte(e.Phone))
}

// 防重放：五分钟以外的、见过的编号都不认
type seen struct {
	mu   sync.Mutex
	ids  map[callKey]time.Time
	done map[callKey]*answer
}

type callKey struct{ phone, id string }

// 一个请求的答案：办完了 ready 关上；reply 是办完那一刻的 JSON，太大的不留（nil）
type answer struct {
	ready chan struct{}
	reply json.RawMessage
}

func (s *seen) fresh(c Call) bool {
	_, first := s.claim("", c)
	return first
}

// 认领一个请求：第一次来的返回新的答案位、true；同一台手机同一个编号又来了（超时后换了条路重发），
// 返回第一次那份、false——照第一次的结果回，不再办一遍。过期的、没编号的返回 nil、false
func (s *seen) claim(phone string, c Call) (*answer, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	now := time.Now()
	if d := now.Sub(time.Unix(c.TS, 0)); d > 5*time.Minute || d < -5*time.Minute || c.ID == "" {
		return nil, false
	}
	if s.done == nil {
		s.ids, s.done = map[callKey]time.Time{}, map[callKey]*answer{}
	}
	for k, t := range s.ids {
		if now.Sub(t) > 11*time.Minute {
			delete(s.ids, k)
			delete(s.done, k)
		}
	}
	k := callKey{phone, c.ID}
	if _, ok := s.ids[k]; ok {
		return s.done[k], false
	}
	s.ids[k] = now
	a := &answer{ready: make(chan struct{})}
	s.done[k] = a
	return a, true
}


// 配对邀请：一次性的码、这台机器的公钥、能连的地址。5 分钟内有效，用一次就作废
func (st *Store) NewInvite(port int, ttl time.Duration) (string, error) {
	code := randomID(16)
	err := st.Do(func(s *State) error {
		kept := s.Invites[:0]
		for _, i := range s.Invites {
			if time.Now().Before(i.Expires) {
				kept = append(kept, i)
			}
		}
		s.Invites = append(kept, Invite{Code: code, Expires: time.Now().Add(ttl)})
		return nil
	})
	if err != nil {
		return "", err
	}
	q := url.Values{}
	q.Set("h", st.PublicKey())
	q.Set("id", st.s.HostID)
	q.Set("c", code)
	q.Set("a", strings.Join(addresses(port), ","))
	if r := st.s.Relay; r != "" {
		q.Set("r", r) // 出门在外经新家服务器找到这台电脑
	}
	return "newhome://host?" + q.Encode(), nil
}

// 这台机器在局域网里的地址
func addresses(port int) []string {
	var out []string
	ifs, _ := net.Interfaces()
	for _, i := range ifs {
		if i.Flags&net.FlagUp == 0 || i.Flags&net.FlagLoopback != 0 {
			continue
		}
		addrs, _ := i.Addrs()
		for _, a := range addrs {
			if ip, ok := a.(*net.IPNet); ok && ip.IP.To4() != nil && !ip.IP.IsLinkLocalUnicast() {
				out = append(out, fmt.Sprintf("%s:%d", ip.IP.String(), port))
			}
		}
	}
	return out
}

// 手机拿邀请来配对：用邀请里的公钥封好「码 + 名字」，后台核对码、记下这台手机的公钥
func (st *Store) Pair(e Envelope) (Envelope, error) {
	if e.Pub == "" || e.Phone == "" || len(e.Phone) > 40 {
		return Envelope{}, errors.New("配对信息不全")
	}
	a, err := st.aead(e.Pub, e.Phone)
	if err != nil {
		return Envelope{}, err
	}
	b, err := open(a, e)
	if err != nil {
		return Envelope{}, errors.New("解不开：邀请不是这台机器的")
	}
	var req struct {
		Code string `json:"code"`
		Name string `json:"name"`
		TS   int64  `json:"ts"`
	}
	if err := json.Unmarshal(b, &req); err != nil {
		return Envelope{}, err
	}
	if d := time.Since(time.Unix(req.TS, 0)); d > 5*time.Minute || d < -5*time.Minute {
		return Envelope{}, errors.New("手机时间不对，或者请求太旧")
	}
	err = st.Do(func(s *State) error {
		for _, p := range s.Phones { // 同一台手机（同一把钥匙）重发的配对：上一次已经成了，照样回成功
			if p.ID == e.Phone && p.Pub == e.Pub {
				return nil
			}
		}
		ok := false
		kept := s.Invites[:0]
		for _, i := range s.Invites {
			if i.Code == req.Code && time.Now().Before(i.Expires) {
				ok = true
				continue // 用掉了
			}
			kept = append(kept, i)
		}
		s.Invites = kept
		if !ok {
			return errors.New("邀请过期或用过了，请在电脑上重新运行 pair")
		}
		for _, p := range s.Phones {
			if p.ID == e.Phone {
				return errors.New("这台手机已经配对过")
			}
		}
		for _, r := range s.Revoked {
			if r == e.Phone {
				return errors.New("这个手机编号被撤销过，请在手机上重新生成后再配对")
			}
		}
		name := req.Name
		if len([]rune(name)) > 40 {
			name = string([]rune(name)[:40])
		}
		s.Phones = append(s.Phones, Phone{ID: e.Phone, Name: name, Pub: e.Pub, Added: time.Now()})
		s.log("", "", "note", "配对了一台手机："+name)
		return nil
	})
	if err != nil {
		return Envelope{}, err
	}
	return seal(a, e.Phone, map[string]any{"ok": true, "host": st.s.HostID})
}
