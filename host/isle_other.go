//go:build !(windows && (amd64 || arm64))

package main

import "errors"

const isleCan = false // 岛先只做了 Windows

func runIsle(string, int, string) error {
	return errors.New("屏幕顶部显示目前仅支持 Windows")
}
