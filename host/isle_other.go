//go:build !(windows && (amd64 || arm64)) && !(darwin && cgo)

package main

import "errors"

const isleCan = false // 岛只做了 Windows 和 Mac

func runIsle(string, int, string) error {
	return errors.New("屏幕顶部显示仅支持 Windows 和 Mac")
}
