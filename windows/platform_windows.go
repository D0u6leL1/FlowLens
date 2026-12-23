package main

import (
	"bufio"
	"fmt"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strings"
	"syscall"
	"time"
	"unsafe"
)

const prefix = `\\.\pipe\`

func pipes() []string {
	list := []string{"verge-mihomo", "mihomo", "clash-verge"}
	var entry syscall.Win32finddata
	q, _ := syscall.UTF16PtrFromString(prefix + "*")
	h, err := syscall.FindFirstFile(q, &entry)
	if err == nil {
		defer syscall.FindClose(h)
		for {
			n := syscall.UTF16ToString(entry.FileName[:])
			if validPipe.MatchString(n) && strings.HasPrefix(strings.ToLower(n), "verge-mihomo-") {
				list = append(list, n)
			}
			if syscall.FindNextFile(h, &entry) != nil || len(list) > 16 {
				break
			}
		}
	}
	sort.SliceStable(list, func(i, j int) bool {
		return strings.Contains(list[i], "production") && !strings.Contains(list[j], "production")
	})
	return list
}
func pipeRead(name string) (snapshot, error) {
	if !validPipe.MatchString(name) {
		return snapshot{}, os.ErrInvalid
	}
	path, _ := syscall.UTF16PtrFromString(prefix + name)
	// Overlapped byte stream, SECURITY_SQOS_PRESENT with SecurityAnonymous.
	h, e := syscall.CreateFile(path, syscall.GENERIC_READ|syscall.GENERIC_WRITE, 0, nil, syscall.OPEN_EXISTING, syscall.FILE_FLAG_OVERLAPPED|0x100000, 0)
	if e != nil {
		return snapshot{}, e
	}
	f := os.NewFile(uintptr(h), name)
	if f == nil {
		syscall.CloseHandle(h)
		return snapshot{}, os.ErrInvalid
	}
	defer f.Close()
	if e = f.SetDeadline(time.Now().Add(2500 * time.Millisecond)); e != nil {
		return snapshot{}, e
	}
	req, _ := http.NewRequest("GET", "http://localhost/connections", nil)
	req.Close = true
	if e = req.Write(f); e != nil {
		return snapshot{}, e
	}
	r, e := http.ReadResponse(bufio.NewReader(f), req)
	if e != nil {
		return snapshot{}, e
	}
	return decode(r)
}
func launch(url string) {
	for _, dir := range []string{"ProgramFiles(x86)", "ProgramFiles", "LOCALAPPDATA"} {
		if os.Getenv(dir) == "" {
			continue
		}
		for _, app := range []string{`Microsoft\Edge\Application\msedge.exe`, `Google\Chrome\Application\chrome.exe`} {
			exe := filepath.Join(os.Getenv(dir), app)
			if _, e := os.Stat(exe); e == nil && exec.Command(exe, "--app="+url, "--window-size=1270,865").Start() == nil {
				return
			}
		}
	}
	exe := filepath.Join(os.Getenv("SystemRoot"), "System32", "rundll32.exe")
	if exec.Command(exe, "url.dll,FileProtocolHandler", url).Start() != nil {
		alert("请用浏览器打开 " + url)
	}
}
func alert(msg string) {
	box := syscall.NewLazyDLL("user32.dll").NewProc("MessageBoxW")
	a, _ := syscall.UTF16PtrFromString(fmt.Sprint(msg))
	b, _ := syscall.UTF16PtrFromString("FlowLens")
	box.Call(0, uintptr(unsafe.Pointer(a)), uintptr(unsafe.Pointer(b)), 0)
}
