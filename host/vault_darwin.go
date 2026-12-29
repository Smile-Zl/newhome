//go:build darwin

package main

import (
	"bytes"
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"os/exec"
	"strings"
	"sync"
	"time"
)

// Mac：一把随机的钥匙放进登录钥匙串，密钥拿它加密。串里写着是钥匙串里哪一把（mac:编号:内容）

var vault struct {
	sync.Mutex
	id  string
	key []byte
}

func keychain(in string, a ...string) (string, error) {
	ctx, stop := context.WithTimeout(context.Background(), 60*time.Second) // 钥匙串锁着时系统会问人要密码
	defer stop()
	c := exec.CommandContext(ctx, "/usr/bin/security", a...)
	c.Stdin = strings.NewReader(in)
	out, err := c.Output()
	return strings.TrimSpace(string(out)), err
}

func vaultKey(id string) ([]byte, error) {
	if vault.id == id && vault.key != nil {
		return vault.key, nil
	}
	s, err := keychain("", "find-generic-password", "-s", "Yowo", "-a", id, "-w")
	if err != nil {
		return nil, err
	}
	k, err := hex.DecodeString(s)
	if err != nil || len(k) != 32 {
		return nil, errors.New("钥匙串里那把不对")
	}
	vault.id, vault.key = id, k
	return k, nil
}

func vaultLock(raw []byte) (string, error) {
	vault.Lock()
	defer vault.Unlock()
	if vault.key == nil {
		k := make([]byte, 32)
		rand.Read(k)
		id := hex.EncodeToString([]byte(randomID(9)))
		if _, err := keychain("add-generic-password -s Yowo -a "+id+" -l Yowo -w "+hex.EncodeToString(k)+"\n", "-i"); err != nil { // 从标准输入给：写在命令里的话，别的程序看得见
			return "", err
		}
		if got, err := vaultKey(id); err != nil || !bytes.Equal(got, k) { // 读得回来才算放好了
			vault.id, vault.key = "", nil
			return "", errors.New("钥匙串没存上")
		}
	}
	g, err := gcm(vault.key)
	if err != nil {
		return "", err
	}
	n := make([]byte, g.NonceSize())
	rand.Read(n)
	return "mac:" + vault.id + ":" + base64.StdEncoding.EncodeToString(g.Seal(n, n, raw, []byte(vault.id))), nil
}

func vaultOpen(s string) ([]byte, error) {
	p := strings.SplitN(s, ":", 3)
	if len(p) != 3 || p[0] != "mac" {
		return nil, errNoVault
	}
	vault.Lock()
	defer vault.Unlock()
	k, err := vaultKey(p[1])
	if err != nil {
		return nil, err
	}
	b, err := base64.StdEncoding.DecodeString(p[2])
	if err != nil {
		return nil, err
	}
	g, err := gcm(k)
	if err != nil {
		return nil, err
	}
	if len(b) < g.NonceSize() {
		return nil, errors.New("太短")
	}
	return g.Open(nil, b[:g.NonceSize()], b[g.NonceSize():], []byte(p[1]))
}

func gcm(k []byte) (cipher.AEAD, error) {
	b, err := aes.NewCipher(k)
	if err != nil {
		return nil, err
	}
	return cipher.NewGCM(b)
}
