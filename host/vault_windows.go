//go:build windows

package main

import (
	"encoding/base64"
	"errors"
	"strings"
	"syscall"
	"unsafe"
)

// Windows 自带的（DPAPI）：钥匙跟着登录的账户走，换个账户、换台电脑都打不开

type dataBlob struct {
	Size uint32
	Data *byte
}

func dpapi(name string, in []byte) ([]byte, error) {
	if len(in) == 0 {
		return nil, errors.New("空的")
	}
	a, salt := dataBlob{uint32(len(in)), &in[0]}, []byte("yowo-host-v1")
	e, out := dataBlob{uint32(len(salt)), &salt[0]}, dataBlob{}
	r, _, err := syscall.NewLazyDLL("crypt32.dll").NewProc(name).Call(uintptr(unsafe.Pointer(&a)), 0, uintptr(unsafe.Pointer(&e)), 0, 0, 1, uintptr(unsafe.Pointer(&out))) // 1：不弹窗口
	if r == 0 {
		return nil, err
	}
	defer syscall.LocalFree(syscall.Handle(unsafe.Pointer(out.Data)))
	return append([]byte{}, unsafe.Slice(out.Data, out.Size)...), nil
}

func vaultLock(raw []byte) (string, error) {
	b, err := dpapi("CryptProtectData", raw)
	if err != nil {
		return "", err
	}
	return "win:" + base64.StdEncoding.EncodeToString(b), nil
}

func vaultOpen(s string) ([]byte, error) {
	t, ok := strings.CutPrefix(s, "win:")
	if !ok {
		return nil, errNoVault
	}
	b, err := base64.StdEncoding.DecodeString(t)
	if err != nil {
		return nil, err
	}
	return dpapi("CryptUnprotectData", b)
}
