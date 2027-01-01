//go:build !windows && !darwin

package main

import (
	"os"
	"os/exec"
	"strings"
)

func catchInterrupt()                       {}
func quiet(*exec.Cmd)                       {}
func tellUser(string, bool) bool            { return false }
func askUser(text string) (yes, asked bool) { return false, false }
func chinese() bool {
	for _, k := range []string{"LC_ALL", "LC_MESSAGES", "LANG"} {
		if v := os.Getenv(k); v != "" {
			return strings.HasPrefix(v, "zh")
		}
	}
	return true
}
