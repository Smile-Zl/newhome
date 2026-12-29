// 新家后台：装在用户自己的电脑或 VPS 上，替手机一直干活。
// 手机下任务、看进展、点批准；活在这台机器上跑，做完通知手机。
// 只用 Go 标准库：一个文件就能在 Mac、Windows、Linux 上跑。
package main

import (
	"bytes"
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
	_ "time/tzdata" // 带上时区库：没装系统时区数据的机器也算得对
)

const version = "0.1.0"
const defaultPort = 8787

func main() {
	cmd, args := "open", []string(nil) // 双击打开：没有参数，直接开设置页
	if len(os.Args) > 1 {
		cmd, args = os.Args[1], os.Args[2:]
	} else if runtime.GOOS == "linux" && os.Getenv("DISPLAY") == "" && os.Getenv("WAYLAND_DISPLAY") == "" { // 没有桌面的服务器：还是用命令
		usage()
		return
	}
	fs := flag.NewFlagSet(cmd, flag.ExitOnError)
	widenPath()
	dir := fs.String("data", defaultDir(), "数据放哪")
	port := fs.Int("port", defaultPort, "监听的端口")
	addr := fs.String("listen", "", "只在这个地址上听（比如 100.x.x.x:8787）；不写就是所有网卡")
	style := fs.String("style", "", "provider：openai | anthropic | claude-code | codex")
	base := fs.String("base", "", "provider：API 地址（openai 兼容的可填各家地址）")
	model := fs.String("model", "", "provider：模型名")
	name := fs.String("name", "", "provider：起个名字（手机上选它用）")
	gTask := fs.String("task", "", "gate：任务")
	gRun := fs.String("run", "", "gate：运行")
	gDir := fs.String("dir", "", "gate：任务文件夹")
	gMode := fs.String("mode", "auto", "gate：权限模式")
	gPW := fs.Bool("pw", false, "gate：用的是 Playwright")
	mServer := fs.String("server", "", "mail：收信服务器（比如 imap.gmail.com）")
	mUser := fs.String("user", "", "mail：邮箱账号")
	fs.Parse(args)
	if abs, err := filepath.Abs(*dir); err == nil {
		*dir = abs // 子进程（Claude Code 拉起的「先问再做」）在别的目录里跑，也要找得到
	}
	if err := os.MkdirAll(*dir, 0o700); err != nil {
		fail(err)
	}
	listen := *addr
	if listen == "" {
		listen = fmt.Sprintf(":%d", *port)
	}
	st, err := Open(*dir)
	if errors.Is(err, errSealed) && len(os.Args) < 2 {
		if err = askStartOver(*dir); err == nil {
			st, err = Open(*dir)
		}
	}
	if err != nil {
		fail(err)
	}
	// 后台开着的话，管理命令交给它办（只有它一个在写数据）；没开才直接改文件
	manage := func(op string, body map[string]string) {
		out, err := askRunning(*port, st.adminToken(), op, body)
		if errors.Is(err, errNotRunning) {
			unlock, lerr := takeLock(*dir) // 跟运行中的后台用同一把锁：它开着（只是没听 127.0.0.1）就别直接改
			if lerr != nil {
				fail(fmt.Errorf("后台在运行，但连不上它的管理口（端口 %d）。用跟运行时一样的 -port 再试", *port))
			}
			defer unlock()
			if st, err = Open(*dir); err != nil { // 拿到锁再重新读一遍
				fail(err)
			}
			if err := st.Do(func(*State) error { return nil }); err != nil { // 第一次用：先把钥匙存下
				fail(err)
			}
			out, err = NewHost(st).Admin(op, body)
		}
		if err != nil {
			fail(err)
		}
		if op == "invite" {
			fmt.Println("在手机上打开 Yowo →「设置」→「外部连接」→「Yowo 后台」→「连接电脑」，粘贴下面这一行（5 分钟内有效）：")
			fmt.Println()
		}
		fmt.Println(out)
	}
	switch cmd {
	case "run":
		ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
		defer stop()
		lock, err := takeLock(*dir)
		for i := 0; i < 12 && errors.Is(err, errLocked); i++ { // 换新版本时，旧的可能正在退
			time.Sleep(250 * time.Millisecond)
			lock, err = takeLock(*dir)
		}
		if err != nil {
			fail(err)
		}
		defer lock()
		if st, err = Open(*dir); err != nil { // 拿到锁再重新读：刚才读的那份，可能在等锁的时候旧了
			fail(err)
		}
		h := NewHost(st)
		ctx, cancel := context.WithCancel(ctx)
		defer cancel()
		h.quit = cancel
		go func() { <-interrupt; cancel() }()
		catchInterrupt()
		fmt.Printf("Yowo 后台 %s 在运行，地址 %s，数据在 %s\n", version, listen, *dir)
		isle := make(chan struct{})
		_, at, _ := net.SplitHostPort(listen)
		go func() { h.isleLoop(ctx, at); close(isle) }()
		err = h.Serve(ctx, listen)
		cancel()
		select { // 岛先收走，后台再退：不留一个点了没反应的
		case <-isle:
		case <-time.After(3 * time.Second):
		}
		if err != nil && !errors.Is(err, http.ErrServerClosed) {
			fail(err)
		}
	case "open", "start": // open 打开设置页；start 只在后台开起来（登录时自启用这个）
		if *addr != "" {
			fail(errors.New("open 和 start 要在本机能连上它，不支持 -listen；只想在一个地址上听，用 run -listen"))
		}
		if st, err = openReady(*dir); err != nil {
			fail(err)
		}
		if cmd == "start" {
			exe, err := os.Executable()
			if err == nil {
				err = startBackground(exe, *dir, *port, st.adminToken())
			}
			if err != nil {
				fail(err)
			}
			return
		}
		if err := openSetup(*dir, *port, st.adminToken()); err != nil {
			fail(fmt.Errorf("%s%w", say("未能打开 Yowo 后台：", "Couldn’t open Yowo Host: "), err))
		}
	case "isle": // 屏幕顶上的岛：由开着的后台拉起来
		if err := runIsle(*dir, *port, st.adminToken()); err != nil {
			fail(err)
		}
	case "pair":
		manage("invite", map[string]string{"port": strconv.Itoa(*port)})
	case "status":
		manage("status", nil)
	case "revoke":
		id := strings.TrimSpace(fs.Arg(0))
		if id == "" {
			fail(fmt.Errorf("要写撤销哪台手机：newhome-host revoke <编号>（编号看 status）"))
		}
		manage("revoke", map[string]string{"id": id})
	case "provider":
		// API 密钥从环境变量 NEWHOME_KEY 读，不写在命令里（免得留在命令历史）
		manage("provider", map[string]string{"name": *name, "style": *style, "base": *base, "model": *model, "key": os.Getenv("NEWHOME_KEY")})
	case "relay":
		manage("relay", map[string]string{"relay": strings.TrimSpace(fs.Arg(0))})
	case "browser": // 打开专用浏览器给用户登录网站
		if err := loginBrowser(*dir); err != nil {
			fail(err)
		}
	case "playwright": // 可选：Claude Code 用 Playwright 操作网页
		manage("playwright", map[string]string{"on": fs.Arg(0)})
	case "mail": // 邮箱（只读）：密码从环境变量 NEWHOME_MAIL_PASS 读
		if fs.Arg(0) == "off" {
			manage("mail", map[string]string{"off": "1"})
		} else {
			manage("mail", map[string]string{"server": *mServer, "user": *mUser, "pass": os.Getenv("NEWHOME_MAIL_PASS")})
		}
	case "calendar": // 日历订阅链接（只读）
		switch fs.Arg(0) {
		case "add":
			manage("calendar", map[string]string{"url": fs.Arg(1)})
		case "off":
			manage("calendar", map[string]string{"off": "1"})
		default:
			fail(fmt.Errorf("newhome-host calendar add 订阅链接  或  newhome-host calendar off"))
		}
	case "bypass": // 允许任务用「绕过权限」：只能在电脑上开
		manage("bypass", map[string]string{"on": fs.Arg(0)})
	case "gate": // 由 Claude Code 拉起来的「先问再做」
		if err := gateServe(*port, st.adminToken(), *gTask, *gRun, *gDir, *gMode, *gPW); err != nil {
			fail(err)
		}
	case "hook": // Claude Code 每一步之前跑的钩子：同一套「先问再做」
		gateHook(*port, st.adminToken(), *gTask, *gRun, *gDir, *gMode, os.Stdin, os.Stdout)
	case "version":
		fmt.Println(version)
	default:
		usage()
	}
}

// 在接上的命令行窗口里按了 Ctrl+C（见 front_windows.go）
var (
	interrupt   = make(chan struct{})
	interrupted sync.Once
)

var errNotRunning = errors.New("后台没开")

// 认得口令的证明：口令本身不出去
func proof(token, n string) string {
	m := hmac.New(sha256.New, []byte(token))
	m.Write([]byte("hello " + n))
	return hex.EncodeToString(m.Sum(nil))
}

func askRunning(port int, token, op string, body map[string]string) (string, error) {
	cl := &http.Client{Timeout: 60 * time.Second, CheckRedirect: noRedirect}
	away := func(err error) error {
		var op *net.OpError
		if errors.As(err, &op) && op.Op == "dial" { // 连不上才是没开；开着但慢的别当成没开（不然管理命令会自己再写一遍数据）
			return errNotRunning
		}
		return errors.New("后台没回话，过一会儿再试")
	}
	// 先让它证明自己认得这个口令，再把口令给它：端口也可能被别的程序占着
	n := randomID(16)
	hello, err := cl.Get(fmt.Sprintf("http://127.0.0.1:%d/hello?n=%s", port, n))
	if err != nil {
		return "", away(err)
	}
	var who struct{ Proof string }
	json.NewDecoder(io.LimitReader(hello.Body, 4<<10)).Decode(&who)
	hello.Body.Close()
	if !hmac.Equal([]byte(who.Proof), []byte(proof(token, n))) {
		return "", fmt.Errorf("端口 %d 上是别的程序，或者是另一份数据的后台", port)
	}
	b, _ := json.Marshal(body)
	req, _ := http.NewRequest("POST", fmt.Sprintf("http://127.0.0.1:%d/admin/%s", port, op), bytes.NewReader(b))
	req.Header.Set("X-Admin", token)
	resp, err := cl.Do(req)
	if err != nil {
		return "", away(err)
	}
	defer resp.Body.Close()
	out, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if resp.StatusCode != 200 {
		return "", errors.New(strings.TrimSpace(string(out)))
	}
	return strings.TrimSpace(string(out)), nil
}

var errLocked = errors.New("这个数据目录已经有一个后台在运行")

// 同一个数据目录只准开一个后台
func takeLock(dir string) (func(), error) { return lockFile(filepath.Join(dir, "running.lock")) }

// 读出这份数据；头一回用，先把钥匙和口令存下。存的时候拿着锁：后台开着就只读，不拿旧的盖掉它刚写的
func openReady(dir string) (*Store, error) {
	for i := 0; ; i++ {
		if _, err := os.Stat(filepath.Join(dir, "state.json")); err == nil {
			return Open(dir)
		}
		unlock, err := takeLock(dir)
		if err == nil {
			defer unlock()
			st, err := Open(dir)
			if err != nil {
				return nil, err
			}
			return st, st.Do(func(*State) error { return nil })
		}
		if i == 50 {
			return nil, err
		}
		time.Sleep(100 * time.Millisecond) // 另一个也在头一回开：等它写好
	}
}

func usage() {
	fmt.Println(`Yowo 后台 ` + version + `
用法：
  newhome-host open     打开设置页：扫码连接手机、选择执行任务的 AI、登录时自动启动（双击程序也是它）
  newhome-host run      开始干活（一直开着）
  newhome-host pair     给手机一个配对邀请
  newhome-host status   看配对的手机和任务
  newhome-host revoke 编号   撤销一台手机
  newhome-host provider -style claude-code      用这台电脑上登录好的 Claude Code
  newhome-host provider -style codex            用这台电脑上登录好的 Codex
  NEWHOME_KEY=密钥 newhome-host provider -style openai -base 地址 -model 模型 -name 名字
  newhome-host relay https://网关地址   设推送网关
  newhome-host bypass on|off   允许或禁止任务使用「绕过权限」（什么都不问）
  newhome-host browser   打开后台专用的浏览器，登录要用的网站
  newhome-host playwright on|off   可选：Claude Code 改用 Playwright 操作网页（要先装 Node）
  NEWHOME_MAIL_PASS=应用专用密码 newhome-host mail -server imap.gmail.com -user 邮箱   让 AI 能看邮件（只读）
  newhome-host mail off   关掉邮箱
  newhome-host calendar add 订阅链接   让 AI 能看日历（只读，.ics 或 webcal://）
  newhome-host calendar off   去掉所有日历
选项：-data 数据目录  -port 端口`)
}

// 从访达双击、登录时自启的，系统给的 PATH 很短：把常见的安装位置补上，才找得到 claude、codex、npx
func widenPath() {
	home, err := os.UserHomeDir()
	if runtime.GOOS == "windows" || err != nil {
		return
	}
	path := os.Getenv("PATH")
	have := map[string]bool{}
	for _, d := range filepath.SplitList(path) {
		have[d] = true
	}
	for _, d := range []string{"/opt/homebrew/bin", "/usr/local/bin", home + "/.local/bin", home + "/.claude/local", home + "/.npm-global/bin", home + "/.bun/bin", home + "/.volta/bin", "/home/linuxbrew/.linuxbrew/bin"} {
		if i, err := os.Stat(d); err == nil && i.IsDir() && !have[d] {
			path += string(os.PathListSeparator) + d
		}
	}
	os.Setenv("PATH", path)
}

func defaultDir() string {
	if d, err := os.UserConfigDir(); err == nil {
		return filepath.Join(d, "newhome-host")
	}
	return "newhome-host"
}

// 双击打开、锁却打不开：问一声要不要重新设置
func askStartOver(dir string) error {
	text := say("无法读取已保存的密钥。这份数据可能来自其他电脑，或系统账户已重置。\n\n可以重新设置：任务和文件会保留，原来的数据另存一份；API 密钥需要重新填写，手机需要重新连接。",
		"The saved keys can’t be read. This data may be from another computer, or the system account was reset.\n\nYou can set up again: tasks and files are kept, and a copy of the original data is saved. You’ll need to enter API keys and connect your iPhone again.")
	yes, asked := askUser(text)
	if !asked {
		fmt.Println(text)
		fmt.Print(say("输入 y 并按回车键重新设置，直接按回车键关闭：", "Type y and press Return to set up again, or press Return to close: "))
		var in string
		fmt.Scanln(&in)
		yes = strings.EqualFold(strings.TrimSpace(in), "y")
	}
	if !yes {
		os.Exit(1)
	}
	unlock, err := takeLock(dir)
	if err != nil {
		return err
	}
	defer unlock()
	return startOver(dir)
}

func fail(err error) {
	fmt.Fprintln(os.Stderr, "出错了：", err)
	if len(os.Args) < 2 && !tellUser(err.Error(), true) { // 双击开的：弹一句；没有弹窗的系统上，窗口停一下让人看清
		fmt.Println("按回车键关闭")
		fmt.Scanln()
	}
	os.Exit(1)
}

// 双击打开时说一句（没出错的）
func note(text string) {
	if len(os.Args) > 1 || !tellUser(text, false) {
		fmt.Println(text)
	}
}

func say(zh, en string) string {
	if chinese() {
		return zh
	}
	return en
}
