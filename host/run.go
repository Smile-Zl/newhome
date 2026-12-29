package main

import (
	"bytes"
	"context"
	"fmt"
	"os"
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
var outside = regexp.MustCompile(`(^|\s|["'=])(/[\pL\pN_.]|[A-Za-z]:\\|~/)|(^|[^\pL\pN_.])\.\.([^\pL\pN_.]|$)`)

// 自动放行的「看一眼」管得更严：盘符、开头的斜杠、~、往上走的、网络路径、PowerShell 的 env: 这类，一样都不能有。
// 12-28 查出来：上面那条的盘符少写了一道斜杠，type C:\别处\文件 一直没有先问
var strays = regexp.MustCompile(`[A-Za-z]:|:[\\/]|(^|[^\pL\pN_.*?\]\-])[\\/]|(^|\s)-\S*([\\/]|\.\.)|(^|[^\pL\pN_.])(~|\.\.([^\pL\pN_.]|$))`)

func needsAsk(cmd string) bool { return risky.MatchString(cmd) || outside.MatchString(cmd) }

// 只是看一眼的命令：自动模式下不用问。跑脚本、装依赖、改东西、git（任务文件夹里的设置能让它去跑别的程序）都先问
var lookHead = regexp.MustCompile(`(?i)^(ls|dir|pwd|cat|type|head|tail|wc|tree|grep|findstr|echo|get-childitem|gci|get-content|gc|select-string|get-location)(\s|$)`)

func justLooking(cmd string) bool {
	cmd = strings.TrimSpace(cmd)
	return cmd != "" && !strings.ContainsAny(cmd, ";|&<>`$\n\r(){}") && lookHead.MatchString(cmd) && !needsAsk(cmd) && !strays.MatchString(cmd)
}

// 自动模式下这条命令要不要先问：没有系统沙盒挡着的，除了看一眼都问
func autoAsks(cmd string) bool { return !justLooking(cmd) }

// 给命令的环境变量：只留跑程序要的，别把电脑上的密钥（各种 KEY、TOKEN）带进去
func plainEnv() []string {
	keep := map[string]bool{}
	for _, k := range []string{"PATH", "PATHEXT", "SYSTEMROOT", "WINDIR", "COMSPEC", "SYSTEMDRIVE", "TEMP", "TMP", "TMPDIR", "HOME", "USERPROFILE", "HOMEDRIVE", "HOMEPATH",
		"APPDATA", "LOCALAPPDATA", "PROGRAMFILES", "PROGRAMFILES(X86)", "PROGRAMW6432", "PROGRAMDATA", "COMMONPROGRAMFILES", "PSMODULEPATH",
		"COMMONPROGRAMFILES(X86)", "COMMONPROGRAMW6432", "ALLUSERSPROFILE", "PUBLIC", "COMPUTERNAME",
		"PSMODULEANALYSISCACHEPATH", "PSDISABLEMODULEANALYSISCACHECLEANUP", // 装了很多 PowerShell 模块的电脑把目录记在别处：不带上，每条命令都要从头翻一遍（二十多秒）
		"LANG", "LC_ALL", "LC_CTYPE", "TERM", "SHELL", "USER", "USERNAME", "LOGNAME", "OS", "NUMBER_OF_PROCESSORS", "PROCESSOR_ARCHITECTURE"} {
		keep[k] = true
	}
	var out []string
	for _, kv := range os.Environ() {
		if k, _, ok := strings.Cut(kv, "="); ok && keep[strings.ToUpper(k)] {
			out = append(out, kv)
		}
	}
	return out
}

func (h *Host) runCommand(ctx context.Context, t Task, run, dir, command string) string {
	command = strings.TrimSpace(command)
	if command == "" || len(command) > 4000 {
		return "命令是空的或者太长"
	}
	if t.Mode != "bypass" && (autoAsks(command) || (t.Mode != "auto" && t.Mode != "")) { // 这种方式没有沙盒：除了看一眼的都先问；手动、接受编辑：命令都先问
		yes, err := h.ask(ctx, t, run, "command", map[string]string{"title": "执行命令：" + firstLine(command, 100), "question": "允许在电脑上执行这条命令吗？\n" + command})
		if err != nil || !yes {
			return "用户没允许执行这条命令，换个不碰任务文件夹外面的办法，或者先问用户"
		}
	}
	return execCommand(ctx, dir, command)
}

// 真去执行一条：该问的都问过了才到这里
func execCommand(ctx context.Context, dir, command string) string {
	cctx, cancel := context.WithTimeout(ctx, 10*time.Minute)
	defer cancel()
	var c *exec.Cmd
	if runtime.GOOS == "windows" {
		c = exec.CommandContext(cctx, "powershell", "-NoProfile", "-NonInteractive", "-Command", command)
	} else {
		c = exec.CommandContext(cctx, "/bin/sh", "-c", command)
	}
	c.Dir = dir
	c.Env = plainEnv()
	c.WaitDelay = 5 * time.Second
	killTree(c)
	var out bytes.Buffer
	c.Stdout = &limited{&out, 200 << 10}
	c.Stderr = c.Stdout
	err := c.Run()
	text := readable(out.Bytes())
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
