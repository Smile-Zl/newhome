//go:build darwin && cgo

package main

/*
#cgo CFLAGS: -fobjc-arc -mmacosx-version-min=13.0
#cgo LDFLAGS: -framework Cocoa -framework WebKit
#include <stdlib.h>
void isleRun(const char *page, int port, const char *drops, int w, int h, int test);
void isleFrame(int l, int t, int w, int h);
void isleCalm(void);
void isleDrag(const char *paths);
void isleOpen(const char *path, int plain);
void isleEval(const char *js, int back);
void isleQuit(void);
*/
import "C"

import (
	"bufio"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"sync/atomic"
	"time"
	"unsafe"
)

// 岛的窗口（Mac）：挂在菜单栏正下面、屏幕正中（有刘海的就贴着刘海）。窗口本身在 isle_darwin.m，这里管跟后台说话。
// 点它不抢走正在用的程序：它是一块不激活的面板，要打字时才拿焦点，收起来就还回去。

const isleCan = true

func init() { // 苹果的窗口只能在主线程上开
	if len(os.Args) > 1 && os.Args[1] == "isle" {
		runtime.LockOSThread()
	}
}

var isleMac struct {
	link  isleLink
	ready chan struct{}
	once  sync.Once
	busy  atomic.Bool // 正拖着一份
}

func runIsle(dir string, port int, token string) error {
	unlock, link, code, err := isleEnter(dir, port, token)
	if err != nil {
		return err
	}
	defer unlock()
	w := &isleMac
	w.link, w.ready = link, make(chan struct{})
	go func() { // 没有桌面、网页没跑起来：不一直占着，让后台知道没开起来
		select {
		case <-w.ready:
		case <-time.After(40 * time.Second):
			fmt.Println("岛：等了 40 秒，那一页没跑起来")
			os.Exit(5)
		}
	}()
	go func() { link.watch(); C.isleQuit() }()
	test := 0
	if os.Getenv("YOWO_ISLE_TEST") != "" { // 自动测试：从标准输入一行一句地叫那一页做事，结果写回来
		test = 1
		go func() {
			for in := bufio.NewScanner(os.Stdin); in.Scan(); {
				isleJS(in.Text(), 1)
			}
		}()
	}
	drops := isleDrops()
	go prune(drops)
	C.isleRun(C.CString(fmt.Sprintf("http://127.0.0.1:%d/isle#%s", port, code)), C.int(port), C.CString(drops), isleW, isleH, C.int(test)) // 不回来了：关的时候整个进程退
	return nil
}

// 照片、邮件附件这种，放手以后别的程序才把文件写出来：写在这儿。不能放在数据目录里，那里的文件后台不收（见 notOurs）
func isleDrops() string {
	dir, err := os.UserCacheDir()
	if err != nil {
		dir = os.TempDir()
	}
	return filepath.Join(dir, "newhome-host", "drops")
}

// 发出去时已经抄进任务里了；没发的草稿还指着它，放一个礼拜再清
func prune(dir string) {
	all, _ := os.ReadDir(dir)
	for _, f := range all {
		if i, err := f.Info(); err == nil && time.Since(i.ModTime()) > 7*24*time.Hour {
			os.RemoveAll(filepath.Join(dir, f.Name()))
		}
	}
}

func isleJS(js string, back C.int) {
	s := C.CString(js)
	defer C.free(unsafe.Pointer(s))
	C.isleEval(s, back)
}

// 那一页要这边做的事。在主线程上叫进来的：要等的都另开一条线
//
//export isleHeard
func isleHeard(s *C.char) {
	var m isleWant
	if json.Unmarshal([]byte(C.GoString(s)), &m) != nil {
		return
	}
	w := &isleMac
	if m.Bye {
		C.isleQuit()
		return
	}
	if len(m.Region) > 0 && len(m.Region) < 10 {
		w.once.Do(func() { close(w.ready) }) // 头一回报来大小：这一页真的跑起来了
		l, t, r, b := isleW, isleH, 0, 0
		for _, x := range m.Region {
			l, t, r, b = min(l, x[0]), min(t, x[1]), max(r, x[0]+x[2]), max(b, x[1]+x[3])
		}
		C.isleFrame(C.int(l), C.int(t), C.int(r-l), C.int(b-t))
	}
	if m.Calm {
		C.isleCalm()
	}
	if m.Drag != nil && w.busy.CompareAndSwap(false, true) {
		go func() {
			paths, err := w.link.paths(m.Drag)
			if err != nil {
				isleJS(isleCall("trouble", err.Error()), 0)
			}
			b, _ := json.Marshal(paths)
			all := C.CString(string(b))
			defer C.free(unsafe.Pointer(all))
			C.isleDrag(all) // 问的工夫已经松手了：不拖，照样回一声 isleDragged
		}()
	}
	if m.Open != nil {
		go func() {
			paths, err := w.link.paths(m.Open)
			if err != nil {
				isleJS(isleCall("trouble", err.Error()), 0)
			}
			for _, p := range paths {
				s, plain := C.CString(p), C.int(0)
				if plainFile(p) {
					plain = 1
				}
				C.isleOpen(s, plain)
				C.free(unsafe.Pointer(s))
			}
			isleJS(isleCall("opened", len(paths) > 0, m.ID), 0)
		}()
	}
}

//export isleDragged
func isleDragged(ok C.int) {
	isleMac.busy.Store(false)
	isleJS(isleCall("dragged", ok != 0), 0)
}

// 丢进来的文件：网页只看得到名字，路径在窗口那边取
//
//export isleGiven
func isleGiven(s *C.char, lost C.int) {
	var all []string
	json.Unmarshal([]byte(C.GoString(s)), &all)
	paths := []string{}
	for _, p := range all {
		if strings.ContainsAny(p, "\n\r") { // 往后是一行一份地传：名字里带换行的会被拆开
			lost++
		} else {
			paths = append(paths, p)
		}
	}
	isleJS(isleCall("given", paths, int(lost)), 0)
}

//export isleSaid
func isleSaid(s *C.char) { fmt.Println("=" + C.GoString(s)) }
