package main

import (
	"bytes"
	"crypto/ecdsa"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"
)

// 苹果推送（APNs）：用开发者后台生成的 .p8 密钥签一张 JWT，请苹果推一条通用提醒
type APNs struct {
	key        *ecdsa.PrivateKey
	keyID      string
	team       string
	topic      string // App 的 bundle id
	mu         sync.Mutex
	jwt        string
	jwtAt      time.Time
	client     *http.Client
	prod, sand string
}

// 从环境变量读：NEWHOME_APNS_KEY_FILE、NEWHOME_APNS_KEY_ID、NEWHOME_APNS_TEAM_ID、NEWHOME_APNS_TOPIC（默认 app.newhome）
func LoadAPNs() (*APNs, error) {
	file := os.Getenv("NEWHOME_APNS_KEY_FILE")
	if file == "" {
		return nil, nil
	}
	b, err := os.ReadFile(file)
	if err != nil {
		return nil, err
	}
	block, _ := pem.Decode(b)
	if block == nil {
		return nil, errors.New("推送密钥不是 .p8 格式")
	}
	k, err := x509.ParsePKCS8PrivateKey(block.Bytes)
	if err != nil {
		return nil, err
	}
	ek, ok := k.(*ecdsa.PrivateKey)
	if !ok {
		return nil, errors.New("推送密钥不是 EC 密钥")
	}
	a := &APNs{key: ek, keyID: os.Getenv("NEWHOME_APNS_KEY_ID"), team: os.Getenv("NEWHOME_APNS_TEAM_ID"), topic: os.Getenv("NEWHOME_APNS_TOPIC"),
		client: &http.Client{Timeout: 15 * time.Second}, prod: "https://api.push.apple.com", sand: "https://api.sandbox.push.apple.com"}
	if a.topic == "" {
		a.topic = "app.newhome"
	}
	if a.keyID == "" || a.team == "" {
		return nil, errors.New("要设 NEWHOME_APNS_KEY_ID 和 NEWHOME_APNS_TEAM_ID")
	}
	return a, nil
}

// 苹果要的令牌：一小时内有效，50 分钟换一张
func (a *APNs) token() (string, error) {
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.jwt != "" && time.Since(a.jwtAt) < 50*time.Minute {
		return a.jwt, nil
	}
	enc := base64.RawURLEncoding
	h, _ := json.Marshal(map[string]string{"alg": "ES256", "kid": a.keyID})
	c, _ := json.Marshal(map[string]any{"iss": a.team, "iat": time.Now().Unix()})
	head := enc.EncodeToString(h) + "." + enc.EncodeToString(c)
	sum := sha256.Sum256([]byte(head))
	r, s, err := ecdsa.Sign(rand.Reader, a.key, sum[:])
	if err != nil {
		return "", err
	}
	sig := make([]byte, 64)
	r.FillBytes(sig[:32])
	s.FillBytes(sig[32:])
	a.jwt, a.jwtAt = head+"."+enc.EncodeToString(sig), time.Now()
	return a.jwt, nil
}

// 推一条：锁屏上只写「后台任务有更新」。gone=true 说明这个设备令牌作废了
func (a *APNs) Send(device string, sandbox bool) (gone bool, err error) {
	jwt, err := a.token()
	if err != nil {
		return false, err
	}
	base := a.prod
	if sandbox {
		base = a.sand
	}
	body, _ := json.Marshal(map[string]any{
		"aps":       map[string]any{"alert": map[string]string{"title": "新家", "body": "后台任务有更新"}, "sound": "default", "thread-id": "backstage"},
		"backstage": 1,
	})
	req, _ := http.NewRequest("POST", base+"/3/device/"+device, bytes.NewReader(body))
	req.Header.Set("authorization", "bearer "+jwt)
	req.Header.Set("apns-topic", a.topic)
	req.Header.Set("apns-push-type", "alert")
	req.Header.Set("apns-priority", "10")
	req.Header.Set("apns-collapse-id", "backstage") // 好几条合成一条
	resp, err := a.client.Do(req)
	if err != nil {
		return false, err
	}
	defer resp.Body.Close()
	if resp.StatusCode == 200 {
		return false, nil
	}
	msg, _ := io.ReadAll(io.LimitReader(resp.Body, 1024))
	reason := string(msg)
	gone = resp.StatusCode == 410 || strings.Contains(reason, "BadDeviceToken") || strings.Contains(reason, "Unregistered")
	return gone, fmt.Errorf("苹果回 %d：%s", resp.StatusCode, reason)
}
