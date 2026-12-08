package main

import (
	"crypto/ecdh"
	"encoding/base64"
	"fmt"
	"os"
	"testing"
)

// 给手机那边的测试生成一组固定数据：同样的两把钥匙、同样的 nonce，封出来必须一样
func TestVector(t *testing.T) {
	if os.Getenv("PRINT_VECTOR") == "" {
		t.Skip()
	}
	hostRaw := make([]byte, 32)
	phoneRaw := make([]byte, 32)
	for i := range hostRaw {
		hostRaw[i] = byte(i + 1)
		phoneRaw[i] = byte(100 + i)
	}
	hk, _ := ecdh.X25519().NewPrivateKey(hostRaw)
	pk, _ := ecdh.X25519().NewPrivateKey(phoneRaw)
	st := &Store{priv: hk, s: State{HostID: "HOST1"}}
	a, err := st.aead(base64.RawURLEncoding.EncodeToString(pk.PublicKey().Bytes()), "PHONE1")
	if err != nil {
		t.Fatal(err)
	}
	nonce := make([]byte, 12)
	box := a.Seal(nil, nonce, []byte(`{"x":1}`), []byte("PHONE1"))
	fmt.Println("hostPub", base64.RawURLEncoding.EncodeToString(hk.PublicKey().Bytes()))
	fmt.Println("phonePriv", base64.StdEncoding.EncodeToString(phoneRaw))
	fmt.Println("box", base64.StdEncoding.EncodeToString(box))
}
