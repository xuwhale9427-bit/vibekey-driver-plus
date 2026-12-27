package main

import (
	"bufio"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"syscall"
	"time"
	"unsafe"
)

var u = syscall.NewLazyDLL("user32.dll")

func call(n string, a ...uintptr) uintptr { v, _, _ := u.NewProc(n).Call(a...); return v }
func fg() uintptr                         { return call("GetForegroundWindow") }
func chord(keys ...uintptr) {
	for _, k := range keys {
		call("keybd_event", k, 0, 0, 0)
	}
	for i := len(keys) - 1; i >= 0; i-- {
		call("keybd_event", keys[i], 0, 2, 0)
	}
}

type point struct{ X, Y int32 }
type msg struct {
	Wnd     uintptr
	ID      uint32
	W, L    uintptr
	T       uint32
	P       point
	Private uint32
}
type rect struct{ L, T, R, B int32 }

func wheel(w uintptr, d int32) {
	var r rect
	if call("GetWindowRect", w, uintptr(unsafe.Pointer(&r))) == 0 {
		return
	}
	x, y := r.L+(r.R-r.L)*3/5, r.T+(r.B-r.T)*2/5
	p := uintptr(uint32(x)) | uintptr(uint32(y))<<32
	h := call("WindowFromPoint", p)
	if h == 0 || call("GetAncestor", h, 2) != w {
		fmt.Println("请让聊天窗口居前")
		return
	}
	call("PostMessageW", h, 0x20a, uintptr(uint16(d))<<16, uintptr(uint16(x))|uintptr(uint16(y))<<16)
}
func clearField(w uintptr) {
	// Only text editors with a writable value and focus confirmation.
	script := `$ErrorActionPreference='Stop'
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
$a=[Windows.Automation.AutomationElement]::FocusedElement
$c=$a.Current
if(!$c.HasKeyboardFocus -or $c.IsPassword -or !$c.IsEnabled){exit 2}
$t=$c.ControlType.ProgrammaticName
if($t -ne 'ControlType.Edit' -and $t -ne 'ControlType.Document'){exit 3}
$v=$null
if($a.TryGetCurrentPattern([Windows.Automation.ValuePattern]::Pattern,[ref]$v)){
 if($v.Current.IsReadOnly){exit 4}
 if(!$a.Equals([Windows.Automation.AutomationElement]::FocusedElement)){exit 5}
 [Console]::WriteLine('ready')
 if([Console]::ReadLine() -ne 'ok'){exit 7}
 if(!$a.Equals([Windows.Automation.AutomationElement]::FocusedElement)){exit 8}
 $v.SetValue('')
 exit 0
}
exit 6`
	cmd := exec.Command(filepath.Join(os.Getenv("SystemRoot"), "System32", "WindowsPowerShell", "v1.0", "powershell.exe"), "-NoProfile", "-NonInteractive", "-Command", script)
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	if fg() != w {
		return
	}
	out, err := cmd.StdoutPipe()
	if err != nil {
		return
	}
	in, err := cmd.StdinPipe()
	if err != nil {
		return
	}
	if cmd.Start() != nil {
		fmt.Println("无法调用 Windows PowerShell")
		return
	}
	line, _ := bufio.NewReader(out).ReadString('\n')
	if strings.TrimSpace(line) == "ready" && fg() == w {
		fmt.Fprintln(in, "ok")
	}
	in.Close()
	if err := cmd.Wait(); err != nil {
		fmt.Println("未清空，请点入可编辑输入框。部分应用不支持直接清空。", err)
	} else {
		fmt.Println("已请求清空")
	}
}
func main() {
	runtime.LockOSThread()
	call("SetProcessDPIAware")
	syscall.NewLazyDLL("kernel32.dll").NewProc("SetConsoleOutputCP").Call(65001)
	exe, _ := os.Executable()
	data, _ := os.ReadFile(filepath.Join(filepath.Dir(exe), "voice.txt"))
	voice := []uintptr{0x5b, 'H'}
	switch strings.ToUpper(strings.TrimSpace(string(data))) {
	case "CTRL+SHIFT+D":
		voice = []uintptr{17, 16, 'D'}
	case "CTRL+ALT+M":
		voice = []uintptr{17, 18, 'M'}
	}
	for i := uintptr(1); i <= 6; i++ {
		if call("RegisterHotKey", 0, i, 0x4000, 0x80+i) == 0 {
			fmt.Println("注册失败 F" + strconv.Itoa(int(17+i)) + "，请退出其他按键程序，回车关闭")
			fmt.Scanln()
			return
		}
		defer call("UnregisterHotKey", 0, i)
	}
	fmt.Println("VibeKey Windows 0.1 · 快捷键已就绪（不代表设备已连接）\n请最小化此窗口，关闭即退出。请先点入聊天输入框。")
	var m msg
	var timer uintptr
	var held, pending bool
	var start, deadline time.Time
	var target uintptr
	for {
		if int32(call("GetMessageW", uintptr(unsafe.Pointer(&m)), 0, 0, 0)) <= 0 {
			return
		}
		now := time.Now()
		if m.ID == 0x113 && m.W == timer {
			if target != fg() {
				held = false
				pending = false
			}
			if held && call("GetAsyncKeyState", 0x83)&0x8000 == 0 {
				held = false
				if now.Sub(start) >= 500*time.Millisecond {
					chord(27)
				} else {
					pending = true
					deadline = now.Add(300 * time.Millisecond)
				}
			}
			if pending && !now.Before(deadline) {
				pending = false
				clearField(target)
			}
			if !held && !pending {
				call("KillTimer", 0, m.W)
				timer = 0
			}
			continue
		}
		if m.ID != 0x312 {
			continue
		}
		w := fg()
		if w == 0 {
			continue
		}
		fmt.Println(now.Format("15:04:05"), "F"+strconv.Itoa(int(17+m.W)))
		if m.W != 3 {
			held = false
			pending = false
		}
		switch m.W {
		case 1:
			chord(voice...)
		case 2:
			chord(13)
		case 3:
			if (pending || held) && target == w && now.Sub(start) < 500*time.Millisecond {
				held = false
				pending = false
				chord(0x5b, 'D')
				continue
			}
			target = w
			held = true
			pending = false
			start = now
			if timer == 0 {
				timer = call("SetTimer", 0, 0, 20, 0)
			}
		case 4:
			wheel(w, 120)
		case 5:
			wheel(w, -120)
		case 6:
			chord(17, 'N')
		}
	}
}
