//go:build windows

package main

import (
	"net"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"syscall"
	"time"
	"unsafe"
)

var (
	kernel32                 = syscall.NewLazyDLL("kernel32.dll")
	procGetSystemTimes       = kernel32.NewProc("GetSystemTimes")
	procGlobalMemoryStatusEx = kernel32.NewProc("GlobalMemoryStatusEx")
	procGetDiskFreeSpaceExW  = kernel32.NewProc("GetDiskFreeSpaceExW")
	procGetTickCount64       = kernel32.NewProc("GetTickCount64")
)

var prevIdle, prevKernel, prevUser uint64
var prevAt time.Time
var cachedModel string
var smoothCPU, smoothMem, smoothDisk, smoothNet, smoothSwap float64
var smoothInit bool

func collect() sample {
	now := time.Now()
	s := sample{host: hostname(), model: windowsModel()}
	rawCPU := cpuPercent()
	s.gpu = 0
	var rawMem float64
	rawMem, s.memText = memory()
	rawDisk := disk()
	s.swap = 0
	s.uptime = uptimeText()
	s.ip = firstIP()
	var rawNet float64
	s.netText, rawNet = netSample(now.Sub(prevAt).Seconds())
	s.ioText = "0/0"
	s.cores = coresText()
	s.pressure = "n/a"
	s.topText = ""
	s.battery = 0
	s.batText = "无"
	s.hardware = strings.TrimSpace(strings.Join([]string{
		s.model,
		s.cores + "核",
		s.memText,
		"磁盘 " + formatPct(s.disk),
	}, "  ·  "))
	// EMA dampens ring step chatter that caused visible redraw flashes.
	s.cpu, s.memory, s.disk, s.netPct, s.swap = smoothPercents(rawCPU, rawMem, rawDisk, rawNet, 0)
	s.loadText = formatPct(s.cpu)
	prevAt = now
	return s
}

func smoothPercents(cpu, mem, disk, net, swap float64) (float64, float64, float64, float64, float64) {
	const a = 0.35
	if !smoothInit {
		smoothCPU, smoothMem, smoothDisk, smoothNet, smoothSwap = cpu, mem, disk, net, swap
		smoothInit = true
		return cpu, mem, disk, net, swap
	}
	smoothCPU = smoothCPU*(1-a) + cpu*a
	smoothMem = smoothMem*(1-a) + mem*a
	smoothDisk = smoothDisk*(1-a) + disk*a
	smoothNet = smoothNet*(1-a) + net*a
	smoothSwap = smoothSwap*(1-a) + swap*a
	return smoothCPU, smoothMem, smoothDisk, smoothNet, smoothSwap
}

func windowsModel() string {
	if cachedModel != "" {
		return cachedModel
	}
	cmd := exec.Command("wmic", "computersystem", "get", "model")
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	out, err := cmd.Output()
	if err != nil {
		cachedModel = "PC"
		return cachedModel
	}
	for _, line := range strings.Split(string(out), "\n") {
		line = strings.TrimSpace(line)
		if line == "" || strings.EqualFold(line, "Model") {
			continue
		}
		cachedModel = line
		return cachedModel
	}
	cachedModel = "PC"
	return cachedModel
}

func hostname() string {
	name, err := os.Hostname()
	if err != nil {
		return "host"
	}
	if i := strings.IndexByte(name, '.'); i > 0 {
		name = name[:i]
	}
	return name
}

func filetime(ft syscall.Filetime) uint64 {
	return uint64(ft.HighDateTime)<<32 + uint64(ft.LowDateTime)
}

func cpuPercent() float64 {
	var idle, kernel, user syscall.Filetime
	r, _, _ := procGetSystemTimes.Call(
		uintptr(unsafe.Pointer(&idle)),
		uintptr(unsafe.Pointer(&kernel)),
		uintptr(unsafe.Pointer(&user)),
	)
	if r == 0 {
		return 0
	}
	idleN := filetime(idle)
	kernelN := filetime(kernel)
	userN := filetime(user)
	idleDelta := idleN - prevIdle
	totalDelta := (kernelN - prevKernel) + (userN - prevUser)
	prevIdle, prevKernel, prevUser = idleN, kernelN, userN
	if totalDelta == 0 {
		return 0
	}
	busy := totalDelta - idleDelta
	return float64(busy) / float64(totalDelta) * 100
}

type memoryStatusEx struct {
	length               uint32
	memoryLoad           uint32
	totalPhys            uint64
	availPhys            uint64
	totalPageFile        uint64
	availPageFile        uint64
	totalVirtual         uint64
	availVirtual         uint64
	availExtendedVirtual uint64
}

func memory() (float64, string) {
	var st memoryStatusEx
	st.length = uint32(unsafe.Sizeof(st))
	r, _, _ := procGlobalMemoryStatusEx.Call(uintptr(unsafe.Pointer(&st)))
	if r == 0 || st.totalPhys == 0 {
		return 0, "0"
	}
	used := st.totalPhys - st.availPhys
	pct := float64(used) / float64(st.totalPhys) * 100
	return pct, gb(used) + "/" + gb(st.totalPhys)
}

func gb(n uint64) string {
	return strconv.FormatFloat(float64(n)/1024/1024/1024, 'f', 1, 64) + "G"
}

func disk() float64 {
	root, _ := syscall.UTF16PtrFromString(`C:\`)
	var free, total, avail uint64
	r, _, _ := procGetDiskFreeSpaceExW.Call(
		uintptr(unsafe.Pointer(root)),
		uintptr(unsafe.Pointer(&avail)),
		uintptr(unsafe.Pointer(&total)),
		uintptr(unsafe.Pointer(&free)),
	)
	if r == 0 || total == 0 {
		return 0
	}
	return float64(total-free) / float64(total) * 100
}

func uptimeText() string {
	ms, _, _ := procGetTickCount64.Call()
	sec := int(ms / 1000)
	days := sec / 86400
	hours := (sec % 86400) / 3600
	mins := (sec % 3600) / 60
	if days > 0 {
		return itoa(days) + "d " + pad(hours) + ":" + pad(mins)
	}
	return pad(hours) + ":" + pad(mins)
}

func pad(n int) string {
	if n < 10 {
		return "0" + itoa(n)
	}
	return itoa(n)
}

func firstIP() string {
	ifaces, err := net.Interfaces()
	if err != nil {
		return "-"
	}
	for _, iface := range ifaces {
		if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagLoopback != 0 {
			continue
		}
		addrs, _ := iface.Addrs()
		for _, addr := range addrs {
			ip, _, err := net.ParseCIDR(addr.String())
			if err == nil && ip.To4() != nil {
				return ip.String()
			}
		}
	}
	return "-"
}

var prevIn, prevOut uint64

func netSample(dt float64) (string, float64) {
	in, out, speed := readInterfaces()
	text := "D0 U0"
	var pct float64
	if dt > 0.2 && (prevIn > 0 || prevOut > 0) {
		din := wrapped(in, prevIn)
		dout := wrapped(out, prevOut)
		text = "D" + strconv.FormatFloat(float64(din)*8/dt/1e6, 'f', 1, 64) + " U" + strconv.FormatFloat(float64(dout)*8/dt/1e6, 'f', 1, 64)
		if speed == 0 {
			speed = 1_000_000_000
		}
		pct = float64(din+dout) * 8 / dt / float64(speed) * 100
	}
	prevIn, prevOut = in, out
	return text, pct
}

func wrapped(now, prev uint64) uint64 {
	if now >= prev {
		return now - prev
	}
	return now + (1 << 32) - prev
}

type mibIfRow struct {
	name        [256]uint16
	index       uint32
	typ         uint32
	mtu         uint32
	speed       uint32
	physLen     uint32
	phys        [8]byte
	admin       uint32
	oper        uint32
	lastChange  uint32
	inOctets    uint32
	inUcast     uint32
	inNUcast    uint32
	inDiscards  uint32
	inErrors    uint32
	inUnknown   uint32
	outOctets   uint32
	outUcast    uint32
	outNUcast   uint32
	outDiscards uint32
	outErrors   uint32
	outQLen     uint32
	descrLen    uint32
	descr       [256]byte
}

func readInterfaces() (uint64, uint64, uint64) {
	dll := syscall.NewLazyDLL("iphlpapi.dll")
	proc := dll.NewProc("GetIfTable")
	var size uint32
	_, _, _ = proc.Call(0, uintptr(unsafe.Pointer(&size)), 0)
	if size < 8 || size > 4<<20 {
		return 0, 0, 0
	}
	buf := make([]byte, size)
	r, _, _ := proc.Call(uintptr(unsafe.Pointer(&buf[0])), uintptr(unsafe.Pointer(&size)), 1)
	if r != 0 || int(size) > len(buf) {
		return 0, 0, 0
	}
	num := *(*uint32)(unsafe.Pointer(&buf[0]))
	rowSize := int(unsafe.Sizeof(mibIfRow{}))
	if int(num)*rowSize+4 > len(buf) {
		return 0, 0, 0
	}
	var in, out, speed uint64
	for i := 0; i < int(num); i++ {
		row := (*mibIfRow)(unsafe.Pointer(&buf[4+i*rowSize]))
		if row.typ == 24 {
			continue
		}
		in += uint64(row.inOctets)
		out += uint64(row.outOctets)
		if uint64(row.speed) > speed {
			speed = uint64(row.speed)
		}
	}
	return in, out, speed
}

func coresText() string {
	if n := os.Getenv("NUMBER_OF_PROCESSORS"); n != "" {
		return n
	}
	return "1"
}
