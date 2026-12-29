//go:build windows

package main

import (
	"os/exec"
	"strconv"
	"syscall"
	"time"
	"unsafe"
)

// 停的时候整棵进程树一起停：它再开的子进程也一并结束
func killTree(cmd *exec.Cmd) {
	quiet(cmd)
	began := time.Now().Add(-time.Second)
	cmd.Cancel = func() error {
		left := family(uint32(cmd.Process.Pid), began)
		k := exec.Command("taskkill", "/T", "/F", "/PID", strconv.Itoa(cmd.Process.Pid))
		quiet(k)
		err := k.Run()
		for _, pid := range left { // 它自己先退了的话，taskkill 顺着它找不到它开的那些：照刚才记下的一个个停
			if h, e := syscall.OpenProcess(syscall.PROCESS_TERMINATE, false, pid); e == nil {
				syscall.TerminateProcess(h, 1)
				syscall.CloseHandle(h)
				err = nil
			}
		}
		return err
	}
}

// 这个进程开的、它们又开的，一代代找下去。系统记着「谁开的」，开它的那个退了也还在；
// 进程号会重新发给别人，所以只认在 since 以后才开的
func family(root uint32, since time.Time) (all []uint32) {
	snap, err := syscall.CreateToolhelp32Snapshot(syscall.TH32CS_SNAPPROCESS, 0)
	if err != nil {
		return nil
	}
	defer syscall.CloseHandle(snap)
	kids := map[uint32][]uint32{}
	e := syscall.ProcessEntry32{}
	e.Size = uint32(unsafe.Sizeof(e))
	for err = syscall.Process32First(snap, &e); err == nil; err = syscall.Process32Next(snap, &e) {
		if e.ProcessID != 0 && e.ProcessID != e.ParentProcessID {
			kids[e.ParentProcessID] = append(kids[e.ParentProcessID], e.ProcessID)
		}
	}
	seen := map[uint32]bool{root: true}
	for next := []uint32{root}; len(next) > 0; next = next[1:] {
		for _, pid := range kids[next[0]] {
			if !seen[pid] && bornAfter(pid, since) {
				seen[pid] = true
				all, next = append(all, pid), append(next, pid)
			}
		}
	}
	return all
}

func bornAfter(pid uint32, t time.Time) bool {
	h, err := syscall.OpenProcess(0x1000, false, pid) // PROCESS_QUERY_LIMITED_INFORMATION
	if err != nil {
		return false
	}
	defer syscall.CloseHandle(h)
	var born, exit, kernel, user syscall.Filetime
	return syscall.GetProcessTimes(h, &born, &exit, &kernel, &user) == nil && time.Unix(0, born.Nanoseconds()).After(t)
}
