//go:build windows && (amd64 || arm64)

package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"syscall"
	"time"
	"unsafe"

	"github.com/wailsapp/go-webview2/pkg/edge"
)

// 岛的窗口：没有边框、底是透明的、一直在最上面。画面和动画都在 isle.html 里，这里只管网页做不到的：
// 岛有多大就只占多大一块（旁边照样点得到后面的程序）、丢进来的文件在哪、把文档拖出去、别人全屏时躲开、用完把焦点还回去。

const isleCan = true

var (
	user32   = syscall.NewLazyDLL("user32.dll")
	gdi32    = syscall.NewLazyDLL("gdi32.dll")
	ole32    = syscall.NewLazyDLL("ole32.dll")
	shell32  = syscall.NewLazyDLL("shell32.dll")
	kernel32 = syscall.NewLazyDLL("kernel32.dll")
)

//go:uintptrescapes
func win(d *syscall.LazyDLL, name string, a ...uintptr) uintptr {
	r, _, _ := d.NewProc(name).Call(a...)
	return r
}

func wide(s string) *uint16 { p, _ := syscall.UTF16PtrFromString(s); return p }

type rect struct{ L, T, R, B int32 }

const (
	isleW, isleH = 640, 700 // 岛最大能展开到这么大（按 100% 缩放算）
	wmApp        = 0x8000
	msgRun       = wmApp + 1 // 有事要在窗口这条线上做（见 later）
	msgBye       = wmApp + 2 // 后台停了
)

type isleWindow struct {
	hwnd   uintptr
	page   *edge.Chromium
	ask    func(op string, body map[string]string) (string, error)
	region [][4]int
	mu     sync.Mutex
	todo   []func() // 排着队等窗口这条线来做的
	busy   bool     // 正拖着一份
	inside bool     // 正在做排着队的事：拖的时候系统还会送消息进来，后面的先等着
	home   string   // 岛那一页的网址开头：别处来的话不听
	front  uintptr  // 上一眼最前面是谁
	ready  chan struct{}
	hidden bool    // 别人全屏，先躲着
	before uintptr // 点岛以前用着的那个窗口
	test   bool    // 自动测试：摆在屏幕外面，不看全屏
}

func runIsle(dir string, port int, token string) error {
	runtime.LockOSThread()
	unlock, err := lockFile(filepath.Join(dir, "isle.lock"))
	for i := 0; i < 20 && errors.Is(err, errLocked); i++ { // 上一个可能正在退
		time.Sleep(250 * time.Millisecond)
		unlock, err = lockFile(filepath.Join(dir, "isle.lock"))
	}
	if err != nil {
		return err
	}
	defer unlock()
	w := &isleWindow{home: fmt.Sprintf("http://127.0.0.1:%d/", port), ready: make(chan struct{}), test: os.Getenv("YOWO_ISLE_TEST") != "" && os.Getenv("YOWO_ISLE_SHOW") == ""} // SHOW：在借来的电脑上试，摆在屏幕上，跟平常一样
	w.ask = func(op string, body map[string]string) (string, error) { return askRunning(port, token, op, body) }
	code, err := w.ask("ticket", nil)
	for i := 0; i < 40 && errors.Is(err, errNotRunning); i++ { // 后台正在开
		time.Sleep(250 * time.Millisecond)
		code, err = w.ask("ticket", nil)
	}
	if err != nil {
		return err
	}
	win(user32, "SetProcessDpiAwarenessContext", ^uintptr(3)) // 每块屏幕各按各的缩放
	if int32(win(ole32, "OleInitialize", 0)) < 0 {
		return errors.New("OleInitialize 没成")
	}
	if err := w.open(); err != nil {
		return err
	}
	c := edge.NewChromium()
	c.DataPath = filepath.Join(dir, "isle")
	if a := os.Getenv("YOWO_ISLE_TEST"); strings.HasPrefix(a, "--") {
		c.AdditionalBrowserArgs = []string{a}
	}
	c.SetErrorCallback(func(e error) { fmt.Println("岛：", e) }) // 接着它自己会退出，后台过会儿再开
	c.MessageCallback = func(s string, _ *edge.ICoreWebView2, a *edge.ICoreWebView2WebMessageReceivedEventArgs) {
		if w.mine(a) {
			w.heard(s)
		}
	}
	c.MessageWithAdditionalObjectsCallback = func(_ string, _ *edge.ICoreWebView2, a *edge.ICoreWebView2WebMessageReceivedEventArgs) {
		if w.mine(a) {
			w.given(a)
		}
	}
	c.ProcessFailedCallback = func(*edge.ICoreWebView2, *edge.ICoreWebView2ProcessFailedEventArgs) { os.Exit(4) } // 网页那头倒了：整个重来
	w.page = c
	go func() { // 网页组件没装、卡住了：不一直占着，让后台知道没开起来
		select {
		case <-w.ready:
		case <-time.After(40 * time.Second):
			fmt.Println("岛：等了 40 秒，网页组件没开起来")
			os.Exit(5)
		}
	}()
	c.Embed(w.hwnd)
	c.SetBackgroundColour(0, 0, 0, 0)
	if s, err := c.GetSettings(); err == nil {
		s.PutAreDefaultContextMenusEnabled(w.test)
		s.PutAreDevToolsEnabled(w.test)
		s.PutIsStatusBarEnabled(false)
		s.PutIsZoomControlEnabled(false)
	}
	if c3 := c.GetController().GetICoreWebView2Controller3(); c3 != nil { // 这个库关掉了自动跟着缩放，打开：字和裁的那块要一起变
		c3.PutShouldDetectMonitorScaleChanges(true)
	}
	c.Resize()
	c.Show() // 它生出来时外框还没亮，自己也就藏着：要叫一声
	c.Navigate(w.home + "isle#" + code)
	w.setRegion([][4]int{{isleW/2 - 60, 0, 120, 14}})
	win(user32, "SetWindowPos", w.hwnd, ^uintptr(0), 0, 0, 0, 0, 0x1|0x2|0x10|0x40) // 置顶、亮出来、不抢焦点
	win(user32, "SetTimer", w.hwnd, 1, 700, 0)
	go w.watchHost()
	var msg [6]uintptr
	for int32(win(user32, "GetMessageW", uintptr(unsafe.Pointer(&msg)), 0, 0, 0)) > 0 {
		win(user32, "TranslateMessage", uintptr(unsafe.Pointer(&msg)))
		win(user32, "DispatchMessageW", uintptr(unsafe.Pointer(&msg)))
	}
	return nil
}

// 后台没了，岛也收：不留一个点了没反应的
func (w *isleWindow) watchHost() {
	for bad := 0; bad < 4; time.Sleep(4 * time.Second) {
		if _, err := w.ask("status", nil); err != nil { // 连不上，或者那个端口上已经是别的程序
			bad++
		} else {
			bad = 0
		}
	}
	win(user32, "PostMessageW", w.hwnd, msgBye, 0, 0)
}

func (w *isleWindow) open() error {
	type class struct {
		Size, Style         uint32
		Proc                uintptr
		Extra, More         int32
		Inst, Icon, Cur, Bg uintptr
		Menu, Name          *uint16
		Small               uintptr
	}
	name := wide("YowoIsle")
	wc := class{Proc: syscall.NewCallback(w.proc), Name: name, Cur: win(user32, "LoadCursorW", 0, 32512), Inst: win(kernel32, "GetModuleHandleW", 0)}
	wc.Size = uint32(unsafe.Sizeof(wc))
	if win(user32, "RegisterClassExW", uintptr(unsafe.Pointer(&wc))) == 0 {
		return errors.New("窗口没登记上")
	}
	const style = 0x8 | 0x80 | 0x00200000 // 置顶、不进任务栏和 Alt+Tab、不要自己的底（不然透明的地方是黑的）
	x, y, ww, hh := w.place()
	w.hwnd = win(user32, "CreateWindowExW", style, uintptr(unsafe.Pointer(name)), uintptr(unsafe.Pointer(wide("Yowo"))), 0x80000000, x, y, ww, hh, 0, 0, wc.Inst, 0)
	if w.hwnd == 0 {
		return errors.New("窗口没开起来")
	}
	return nil
}

// 主屏幕顶上正中间；缩放按那块屏幕的来
func (w *isleWindow) place() (x, y, ww, hh uintptr) {
	mon := win(user32, "MonitorFromPoint", 0, 1)
	info := struct {
		Size      uint32
		All, Work rect
		Flags     uint32
	}{Size: 40}
	win(user32, "GetMonitorInfoW", mon, uintptr(unsafe.Pointer(&info)))
	var dx, dy uint32
	if syscall.NewLazyDLL("shcore.dll").NewProc("GetDpiForMonitor").Find() == nil {
		win(syscall.NewLazyDLL("shcore.dll"), "GetDpiForMonitor", mon, 0, uintptr(unsafe.Pointer(&dx)), uintptr(unsafe.Pointer(&dy)))
	}
	if dx == 0 {
		dx = 96
	}
	wide, high := int32(isleW*dx/96), int32(isleH*dx/96)
	if most := info.Work.B - info.Work.T; high > most && most > 0 {
		high = most
	}
	left, top := info.Work.L+(info.Work.R-info.Work.L-wide)/2, info.Work.T
	if w.test {
		left = -20000
	}
	return uintptr(left), uintptr(top), uintptr(wide), uintptr(high)
}

func (w *isleWindow) px(v int) uintptr {
	dpi := int(win(user32, "GetDpiForWindow", w.hwnd))
	if dpi == 0 {
		dpi = 96
	}
	return uintptr(v * dpi / 96)
}

// 只占岛自己那一块：别处点得到后面的程序
func (w *isleWindow) setRegion(all [][4]int) {
	if len(all) == 0 || len(all) > 9 {
		return
	}
	w.region = all
	sum := win(gdi32, "CreateRectRgn", 0, 0, 0, 0)
	for _, r := range all {
		one := win(gdi32, "CreateRectRgn", w.px(r[0]), w.px(r[1]), w.px(r[0]+r[2]), w.px(r[1]+r[3]))
		win(gdi32, "CombineRgn", sum, sum, one, 2)
		win(gdi32, "DeleteObject", one)
	}
	if sum != 0 && win(user32, "SetWindowRgn", w.hwnd, sum, 1) == 0 { // 裁上了就归系统管，没裁上的自己收
		win(gdi32, "DeleteObject", sum)
	}
}

func (w *isleWindow) drain() {
	if w.inside {
		return
	}
	w.inside = true
	defer func() { w.inside = false }()
	for {
		w.mu.Lock()
		if len(w.todo) == 0 {
			w.mu.Unlock()
			return
		}
		f := w.todo[0]
		w.todo = w.todo[1:]
		w.mu.Unlock()
		f()
	}
}

// 岛自己那一页说的才听
func (w *isleWindow) mine(a *edge.ICoreWebView2WebMessageReceivedEventArgs) bool {
	from, err := a.GetSource()
	return err == nil && strings.HasPrefix(from, w.home)
}

// 排到窗口这条线上做：问后台、开文件都不在这条线上等，不然后台一慢，岛就僵在那儿挡着屏幕
func (w *isleWindow) later(f func()) {
	w.mu.Lock()
	w.todo = append(w.todo, f)
	w.mu.Unlock()
	win(user32, "PostMessageW", w.hwnd, msgRun, 0, 0)
}

func (w *isleWindow) proc(h, m, a, b uintptr) uintptr {
	switch m {
	case 0x0113: // WM_TIMER
		if !w.inside { // 正拖着东西：岛先别躲、别挪
			w.drain()
			w.look()
		}
		return 0
	case 0x007E, 0x02E0: // 换了分辨率、缩放
		w.settle()
		return 0
	case 0x001A: // WM_SETTINGCHANGE：任务栏挪了位置
		if a == 0x2F {
			w.settle()
		}
		return 0
	case 0x0007: // 焦点到了外框上：交给里面那一页，打字才进得去
		if w.page != nil {
			w.page.Focus()
		}
		return 0
	case 0x0021: // WM_MOUSEACTIVATE：正要被点到，记下点以前在用哪个窗口
		if f := win(user32, "GetForegroundWindow"); f != 0 && f != w.hwnd {
			w.before = f
		}
	case msgRun:
		w.drain()
		return 0
	case msgBye, 0x0010:
		win(user32, "DestroyWindow", h)
		return 0
	case 0x0002: // WM_DESTROY
		win(user32, "PostQuitMessage", 0)
		return 0
	}
	return win(user32, "DefWindowProcW", h, m, a, b)
}

func (w *isleWindow) settle() {
	x, y, ww, hh := w.place()
	win(user32, "SetWindowPos", w.hwnd, ^uintptr(0), x, y, ww, hh, 0x10)
	if w.page != nil {
		w.page.Resize()
	}
	w.setRegion(w.region)
}

// 每秒看一眼：最前面是谁；有程序全屏（游戏、看片、放幻灯片）就躲起来
func (w *isleWindow) look() {
	front := win(user32, "GetForegroundWindow")
	if front != 0 && front != w.hwnd {
		w.before = front
	}
	if w.test {
		return
	}
	var state int32
	win(shell32, "SHQueryUserNotificationState", uintptr(unsafe.Pointer(&state)))
	full := front != w.hwnd && (state == 3 || state == 4 || fills(front) || state == 2 && fills(middle())) // 3 独占全屏，4 放幻灯片；2 说不准，看它是不是真占满了（人在副屏上、主屏还在放片子也算）
	moved := front != w.front
	w.front = front
	if full == w.hidden {
		if !full && moved { // 换了程序：可能被它盖住了，提回来
			win(user32, "SetWindowPos", w.hwnd, ^uintptr(0), 0, 0, 0, 0, 0x1|0x2|0x10)
		}
		return
	}
	w.hidden = full
	win(user32, "SetWindowPos", w.hwnd, ^uintptr(0), 0, 0, 0, 0, 0x1|0x2|0x10|map[bool]uintptr{true: 0x80, false: 0x40}[full])
	w.tell("away", full)
}

// 主屏幕正中间是谁
func middle() uintptr {
	at := uintptr(uint32(win(user32, "GetSystemMetrics", 0)/2)) | win(user32, "GetSystemMetrics", 1)/2<<32 // POINT 按值传：两个 32 位并成一个
	return win(user32, "GetAncestor", win(user32, "WindowFromPoint", at), 2)
}

// 这个窗口是不是把主屏幕整个占满了（桌面自己不算）
func fills(h uintptr) bool {
	if h == 0 {
		return false
	}
	var name [64]uint16
	win(user32, "GetClassNameW", h, uintptr(unsafe.Pointer(&name)), 64)
	switch syscall.UTF16ToString(name[:]) {
	case "Progman", "WorkerW", "Shell_TrayWnd":
		return false
	}
	var r rect
	win(user32, "GetWindowRect", h, uintptr(unsafe.Pointer(&r)))
	sw, sh := int32(win(user32, "GetSystemMetrics", 0)), int32(win(user32, "GetSystemMetrics", 1))
	return r.L <= 0 && r.T <= 0 && r.R >= sw && r.B >= sh && win(user32, "GetWindowLongW", h, ^uintptr(15))&0x00C00000 != 0x00C00000 // 最大化的普通窗口带标题栏，不算
}

func (w *isleWindow) tell(name string, v ...any) {
	b, _ := json.Marshal(v)
	if w.page != nil {
		w.page.Eval("window.yowo&&yowo." + name + "(..." + string(b) + ")")
	}
}

// 那一页要这边做的事
func (w *isleWindow) heard(s string) {
	var m struct {
		Region [][4]int
		Bye    bool   // 一次性码过期了：关掉重来
		ID     string // 打开哪一件：回话时原样带回
		Calm   bool   // 收起来了：把焦点还给刚才用着的程序
		Drag   *struct {
			Run   string
			Names []string
		}
		Open *struct {
			Run   string
			Names []string
		}
	}
	if json.Unmarshal([]byte(s), &m) != nil {
		return
	}
	// 去问文件在哪，问到了再回窗口这条线上来
	made := func(run string, names []string, then func(paths []string)) {
		go func() {
			out, err := w.ask("isle_file", map[string]string{"run": run, "names": strings.Join(names, "\n")})
			w.later(func() {
				if err != nil {
					w.tell("trouble", err.Error())
				}
				then(lines(out))
			})
		}()
	}
	if m.Bye {
		win(user32, "PostMessageW", w.hwnd, msgBye, 0, 0)
	}
	if m.Region != nil {
		select {
		case <-w.ready:
		default:
			close(w.ready) // 头一回报来大小：这一页真的跑起来了
		}
		w.setRegion(m.Region)
	}
	if m.Calm && w.before != 0 && win(user32, "GetForegroundWindow") == w.hwnd {
		win(user32, "SetForegroundWindow", w.before)
	}
	if m.Drag != nil && !w.busy {
		w.busy = true
		made(m.Drag.Run, m.Drag.Names, func(paths []string) {
			ok := len(paths) > 0 && int16(win(user32, "GetAsyncKeyState", held())) < 0 && dragOut(w.hwnd, paths) // 问的工夫已经松手了：不拖
			w.busy = false
			w.tell("dragged", ok)
		})
	}
	if m.Open != nil {
		made(m.Open.Run, m.Open.Names, func(paths []string) {
			for _, p := range paths {
				openFile(p)
			}
			w.tell("opened", len(paths) > 0, m.ID)
		})
	}
}

// 按着的是哪个键：左右键对调过的，左键是另一个
func held() uintptr {
	if win(user32, "GetSystemMetrics", 23) != 0 {
		return 2
	}
	return 1
}

// 用平常打开它的程序打开；能自己跑起来的（脚本、程序）不直接开，只在文件夹里指给人看
func openFile(p string) {
	switch strings.ToLower(filepath.Ext(p)) {
	case ".md", ".txt", ".csv", ".tsv", ".json", ".log", ".pdf", ".doc", ".docx", ".xls", ".xlsx", ".ppt", ".pptx", ".rtf", ".odt", ".ods", ".odp",
		".png", ".jpg", ".jpeg", ".gif", ".webp", ".bmp", ".heic", ".mp3", ".m4a", ".wav", ".mp4", ".mov", ".zip", ".ics", ".vcf", ".html", ".htm":
		if win(shell32, "ShellExecuteW", 0, uintptr(unsafe.Pointer(wide("open"))), uintptr(unsafe.Pointer(wide(p))), 0, 0, 1) > 32 {
			return
		}
	}
	win(shell32, "ShellExecuteW", 0, 0, uintptr(unsafe.Pointer(wide("explorer.exe"))), uintptr(unsafe.Pointer(wide(`/select,"`+p+`"`))), 0, 1)
}

// 丢进来的文件：网页只看得到名字，路径在这里取
func (w *isleWindow) given(a *edge.ICoreWebView2WebMessageReceivedEventArgs) {
	all, err := a.GetAdditionalObjects()
	if err != nil || all == nil {
		return
	}
	defer all.Release()
	n, _ := all.GetCount()
	paths, lost := []string{}, 0
	for i := uint32(0); i < n && i < 500; i++ {
		one, err := all.GetValueAtIndex(i)
		if err != nil || one == nil {
			lost++
			continue
		}
		var f *edge.ICoreWebView2File // 先问清楚它是不是文件，再当文件用
		(*comObj)(unsafe.Pointer(one)).call(0, uintptr(unsafe.Pointer(&iidFile)), uintptr(unsafe.Pointer(&f)))
		(*comObj)(unsafe.Pointer(one)).call(2)
		if f == nil {
			lost++
			continue
		}
		if p, err := f.GetPath(); err == nil && p != "" { // 网页上拖来的图没有路径
			paths = append(paths, p)
		} else {
			lost++
		}
		f.Release()
	}
	w.tell("given", paths, lost)
}

// ———— 拖出去：跟从文件夹里拖文件一模一样，桌面、微信、邮件都收 ————

type comObj struct{ vt *[32]uintptr }

//go:uintptrescapes
func (o *comObj) call(i int, a ...uintptr) uintptr {
	r, _, _ := syscall.SyscallN(o.vt[i], append([]uintptr{uintptr(unsafe.Pointer(o))}, a...)...)
	return r
}

var (
	iidFile   = syscall.GUID{Data1: 0xF2C19559, Data2: 0x6BC1, Data3: 0x4583, Data4: [8]byte{0xA7, 0x57, 0x90, 0x02, 0x1B, 0xE9, 0xAF, 0xEC}}
	iidFolder = syscall.GUID{Data1: 0x000214E6, Data4: [8]byte{0xC0, 0, 0, 0, 0, 0, 0, 0x46}}
	iidData   = syscall.GUID{Data1: 0x0000010E, Data4: [8]byte{0xC0, 0, 0, 0, 0, 0, 0, 0x46}}
)

// 几份文件并成一个能拖的东西（都在同一个文件夹里）
func dataObject(hwnd uintptr, paths []string) (*comObj, func()) {
	var folder *comObj
	var ids, kids []uintptr
	free := func() {
		for _, id := range ids {
			win(ole32, "CoTaskMemFree", id)
		}
		if folder != nil {
			folder.call(2)
		}
	}
	for _, p := range paths {
		var id, kid uintptr
		if int32(win(shell32, "SHParseDisplayName", uintptr(unsafe.Pointer(wide(p))), 0, uintptr(unsafe.Pointer(&id)), 0, 0)) < 0 || id == 0 {
			continue
		}
		ids = append(ids, id)
		var f *comObj
		if int32(win(shell32, "SHBindToParent", id, uintptr(unsafe.Pointer(&iidFolder)), uintptr(unsafe.Pointer(&f)), uintptr(unsafe.Pointer(&kid)))) < 0 || f == nil {
			continue
		}
		if folder == nil {
			folder = f
		} else {
			f.call(2)
		}
		kids = append(kids, kid)
	}
	if len(kids) == 0 || len(kids) != len(paths) { // 少了一份也算没成：不能悄悄只给一半
		return nil, free
	}
	var data *comObj
	folder.call(10, hwnd, uintptr(len(kids)), uintptr(unsafe.Pointer(&kids[0])), uintptr(unsafe.Pointer(&iidData)), 0, uintptr(unsafe.Pointer(&data)))
	return data, free
}

func dragOut(hwnd uintptr, paths []string) bool {
	data, free := dataObject(hwnd, paths)
	defer free()
	if data == nil {
		return false
	}
	defer data.call(2)
	win(user32, "ReleaseCapture")
	var did uint32
	r := win(shell32, "SHDoDragDrop", hwnd, uintptr(unsafe.Pointer(data)), 0, 1|4, uintptr(unsafe.Pointer(&did))) // 只许拷贝、做快捷方式：留在后台的那份不会被挪走
	return r == 0x00040100 && did != 0                                                                            // DRAGDROP_S_DROP，那头也收下了
}
