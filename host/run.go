package main

import (
	"bytes"
	"context"
	"fmt"
	"os/exec"
	"regexp"
	"runtime"
	"strings"
	"time"
)

// API 密钥那种干活方式的「执行命令」：在任务文件夹里跑，限时、限输出；看着危险的先回手机问
var risky = regexp.MustCompile(`(?i)(\bsudo\b|\bsu\b|\brunas\b|\bshutdown\b|\breboot\b|\bmkfs|\bformat\b|\bdiskpart\b|` +
	`rm\s+-[a-z]*r[a-z]*\s+(/|~|\$home|\.\.)|\brmdir\s+/s|\bdel\s+/[sq]|remove-item[^\n]*-recurse|` +
	`git\s+push|npm\s+publish|twine\s+upload|docker\s+push|\bssh\b|\bscp\b|\brsync\b|` +
	`curl[^\n|]*\|\s*(ba)?sh|wget[^\n|]*\|\s*(ba)?sh|iex\s*\(|invoke-expression|` +
	`\breg\s+(add|delete)|set-executionpolicy|\bchmod\s+-r\s+777|\bchown\b|crontab|schtasks|launchctl|systemctl|` +
	`\.ssh|id_rsa|keychain|credential|\.aws|\.config/gcloud|newhome-host|state\.json|appdata|\$env:|%[a-z]+%|\$home|\$\{?home)`)

// 命令里出现了文件夹外面的绝对路径、或者往上走的路径，也要问
var outside = regexp.MustCompile(`(^|\s|["'=])(/[A-Za-z]|[A-Za-z]:\|~/|\.\./)`)

func needsAsk(cmd string) bool { return risky.MatchString(cmd) || outside.MatchString(cmd) }

func (h *Host) runCommand(ctx context.Context, t Task, run, dir, command string) string {
	command = strings.TrimSpace(command)
	if command == "" || len(command) > 4000 {
		return "命令是空的或者太长"
	}
	if t.Mode != "bypass" && (needsAsk(command) || t.Mode == "manual" || t.Mode == "edits") { // 手动、接受编辑：命令都先问
		yes, err := h.ask(ctx, t, run, "command", map[string]string{"title": "执行命令：" + firstLine(command, 100), "question": "允许在电脑上执行这条命令吗？\n" + command})
		if err != nil || !yes {
			return "用户没允许执行这条命令，换个不碰任务文件夹外面的办法，或者先问用户"
		}
	}
	cctx, cancel := context.WithTimeout(ctx, 10*time.Minute)
	defer cancel()
	var c *exec.Cmd
	if runtime.GOOS == "windows" {
		c = exec.CommandContext(cctx, "powershell", "-NoProfile", "-NonInteractive", "-Command", command)
	} else {
		c = exec.CommandContext(cctx, "/bin/sh", "-c", command)
	}
	c.Dir = dir
	c.WaitDelay = 5 * time.Second
	killTree(c)
	var out bytes.Buffer
	c.Stdout = &limited{&out, 200 << 10}
	c.Stderr = c.Stdout
	err := c.Run()
	text := out.String()
	if r := []rune(text); len(r) > 12000 {
		text = string(r[:4000]) + "\n…（中间省略）…\n" + string(r[len(r)-6000:])
	}
	switch {
	case cctx.Err() == context.DeadlineExceeded:
		return "超过 10 分钟没跑完，停下了。输出：\n" + text
	case err != nil:
		return fmt.Sprintf("命令出错（%v）。输出：\n%s", err, text)
	}
	if text == "" {
		return "执行完了，没有输出"
	}
	return text
}

// 输出太多就只留前面的，别把内存撑满
type limited struct {
	b   *bytes.Buffer
	max int
}

func (l *limited) Write(p []byte) (int, error) {
	if room := l.max - l.b.Len(); room > 0 {
		if len(p) > room {
			l.b.Write(p[:room])
		} else {
			l.b.Write(p)
		}
	}
	return len(p), nil
}
