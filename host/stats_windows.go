//go:build windows

package main

import (
	"fmt"
	"math"
	"net"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"sync"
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
	procGetSystemPowerStatus = kernel32.NewProc("GetSystemPowerStatus")

	pdhDLL                           = syscall.NewLazyDLL("pdh.dll")
	procPdhOpenQueryW                = pdhDLL.NewProc("PdhOpenQueryW")
	procPdhAddEnglishCounterW        = pdhDLL.NewProc("PdhAddEnglishCounterW")
	procPdhCollectQueryData          = pdhDLL.NewProc("PdhCollectQueryData")
	procPdhGetFormattedCounterArrayW = pdhDLL.NewProc("PdhGetFormattedCounterArrayW")
	procPdhGetFormattedCounterValue  = pdhDLL.NewProc("PdhGetFormattedCounterValue")
	procPdhCloseQuery                = pdhDLL.NewProc("PdhCloseQuery")
)

const (
	pdhFmtDouble   = 0x00000200
	pdhMoreData    = 0x800007D2
	pdhInvalidData = 0xC0000BC6
)

// PDH_FMT_COUNTERVALUE_ITEM_W on amd64: name ptr + CStatus + pad + double.
type pdhFmtCounterValueItem struct {
	szName      *uint16
	cStatus     uint32
	_pad        uint32
	doubleValue float64
}

type gpuPDH struct {
	query   uintptr
	counter uintptr
	primed  bool
}

type pdhFmtCounterValue struct {
	cStatus     uint32
	_pad        uint32
	doubleValue float64
}

type diskPDH struct {
	query  uintptr
	read   uintptr
	write  uintptr
	primed bool
}

type procPDH struct {
	query   uintptr
	counter uintptr
	primed  bool
}

type loadPDH struct {
	query   uintptr
	counter uintptr
	primed  bool
}

var gpuPDHState gpuPDH
var diskPDHState diskPDH
var procPDHState procPDH
var loadPDHState loadPDH

var prevIdle, prevKernel, prevUser uint64
var cpuPrimed bool
var prevAt time.Time
var cachedModel string
var smoothCPU, smoothMem, smoothDisk, smoothNet, smoothSwap float64
var smoothInit bool

var (
	gpuMu            sync.Mutex
	gpuCached        float64
	gpuAt            time.Time
	gpuOnce          sync.Once
	gpuHasNvidia     bool
	gpuNvidiaChecked bool
)

func collect() sample {
	now := time.Now()
	s := sample{host: hostname(), model: windowsModel()}
	rawCPU := cpuPercent()
	s.gpu = gpuPercent()
	var rawMem float64
	rawMem, s.memText = memory()
	rawDisk := disk()
	s.swap = 0
	s.uptime = uptimeText()
	s.ip = firstIP()
	var rawNet float64
	dt := now.Sub(prevAt).Seconds()
	if prevAt.IsZero() {
		dt = 0
	}
	s.netText, rawNet = netSample(dt)
	s.ioText = diskIOText(dt)
	s.cores = coresText()
	s.pressure = pressureText(rawMem)
	s.topText = topProcessText()
	s.battery, s.batText = systemBattery()
	s.hardware = strings.TrimSpace(strings.Join([]string{
		s.model,
		s.cores + "核",
		s.memText,
		"磁盘 " + formatPct(rawDisk),
	}, "  ·  "))
	// Light EMA only — heavy smoothing was masking Task Manager deltas and
	// kept the first lifetime-CPU seed (~12%) visible for many ticks.
	s.cpu, s.memory, s.disk, s.netPct, s.swap = smoothPercents(rawCPU, rawMem, rawDisk, rawNet, 0)
	s.loadText = loadText()
	prevAt = now
	return s
}

func pressureText(mem float64) string {
	if mem < 80 {
		return "正常"
	}
	if mem < 95 {
		return "警告"
	}
	return "临界"
}

// SYSTEM_POWER_STATUS — BatteryFlag bit 7 (128) means no system battery.
type systemPowerStatus struct {
	acLineStatus        byte
	batteryFlag         byte
	batteryLifePercent  byte
	systemStatusFlag    byte
	batteryLifeTime     uint32
	batteryFullLifeTime uint32
}

// systemBattery returns laptop/UPS charge via GetSystemPowerStatus.
// Desktops without a battery report 0 / "无" (same as the old Python GUI).
func systemBattery() (float64, string) {
	var st systemPowerStatus
	r, _, _ := procGetSystemPowerStatus.Call(uintptr(unsafe.Pointer(&st)))
	if r == 0 {
		return 0, "无"
	}
	if st.batteryFlag&0x80 != 0 {
		return 0, "无"
	}
	pct := float64(st.batteryLifePercent)
	if st.batteryLifePercent == 255 {
		pct = 0
	}
	if pct < 0 {
		pct = 0
	}
	if pct > 100 {
		pct = 100
	}
	plug := "电池"
	switch st.acLineStatus {
	case 1:
		plug = "充电"
	case 0:
		plug = "电池"
	default:
		plug = "电池"
	}
	return pct, fmt.Sprintf("%s %.0f%%", plug, pct)
}

func smoothPercents(cpu, mem, disk, net, swap float64) (float64, float64, float64, float64, float64) {
	const a = 0.55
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

// cpuPercent matches Task Manager "CPU" / PDH \Processor(_Total)\% Processor Time
// via GetSystemTimes. Kernel time already includes idle; busy = (kernel+user) - idle.
// The first call only primes counters — using prev=0 yields lifetime average since
// boot (often ~12% on this machine) and seeded the ring floor.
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
	if !cpuPrimed {
		prevIdle, prevKernel, prevUser = idleN, kernelN, userN
		cpuPrimed = true
		return 0
	}
	idleDelta := idleN - prevIdle
	totalDelta := (kernelN - prevKernel) + (userN - prevUser)
	prevIdle, prevKernel, prevUser = idleN, kernelN, userN
	if totalDelta == 0 {
		return 0
	}
	// Guard unsigned underflow if a rare race makes idleDelta > totalDelta.
	if idleDelta > totalDelta {
		return 0
	}
	busy := totalDelta - idleDelta
	pct := float64(busy) / float64(totalDelta) * 100
	if pct < 0 {
		return 0
	}
	if pct > 100 {
		return 100
	}
	return pct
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
	// Prefer exact used/total (Task Manager Memory in-use %). memoryLoad is a
	// rounded hint and can lag under rapid allocation.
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
	// Capacity used % (same as Mac collector / Explorer). Task Manager Performance
	// "Disk" active-time is a different metric — see docs.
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
		name := strings.ToLower(iface.Name)
		if strings.Contains(name, "vethernet") || strings.Contains(name, "wsl") || strings.Contains(name, "loopback") {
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
var prevNetSpeed uint64

func netSample(dt float64) (string, float64) {
	in, out, speed := readPrimaryInterface()
	text := "D0 U0"
	var pct float64
	if dt > 0.2 && (prevIn > 0 || prevOut > 0) {
		din := wrapped(in, prevIn)
		dout := wrapped(out, prevOut)
		text = "D" + strconv.FormatFloat(float64(din)*8/dt/1e6, 'f', 1, 64) + " U" + strconv.FormatFloat(float64(dout)*8/dt/1e6, 'f', 1, 64)
		useSpeed := speed
		if useSpeed == 0 {
			useSpeed = prevNetSpeed
		}
		if useSpeed == 0 {
			useSpeed = 1_000_000_000
		}
		pct = float64(din+dout) * 8 / dt / float64(useSpeed) * 100
		if pct > 100 {
			pct = 100
		}
	}
	prevIn, prevOut = in, out
	if speed > 0 {
		prevNetSpeed = speed
	}
	return text, pct
}

func wrapped(now, prev uint64) uint64 {
	if now >= prev {
		return now - prev
	}
	// GetIfTable counters are 32-bit; wrap at 2^32.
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

func utf16Z(u [256]uint16) string {
	n := 0
	for n < len(u) && u[n] != 0 {
		n++
	}
	return syscall.UTF16ToString(u[:n])
}

func skipIfaceName(name string) bool {
	l := strings.ToLower(name)
	for _, bad := range []string{
		"loopback", "isatap", "teredo", "vethernet", "wsl", "hyper-v",
		"virtual", "vpn", "tap", "bluetooth", "pseudo",
	} {
		if strings.Contains(l, bad) {
			return true
		}
	}
	return false
}

// readPrimaryInterface picks the busiest non-virtual adapter so link-speed %
// matches the NIC Task Manager shows, instead of summing WSL/vEthernet into a
// 10 Gbps ceiling that collapses the ring toward 0.
func readPrimaryInterface() (uint64, uint64, uint64) {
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

	type cand struct {
		in, out, speed, traffic uint64
	}
	var best cand
	for i := 0; i < int(num); i++ {
		row := (*mibIfRow)(unsafe.Pointer(&buf[4+i*rowSize]))
		if row.typ == 24 || row.oper != 1 {
			continue
		}
		name := utf16Z(row.name)
		if skipIfaceName(name) {
			continue
		}
		in := uint64(row.inOctets)
		out := uint64(row.outOctets)
		speed := uint64(row.speed)
		traffic := in + out
		if traffic >= best.traffic && speed > 0 {
			best = cand{in, out, speed, traffic}
		}
	}
	return best.in, best.out, best.speed
}

func coresText() string {
	if n := os.Getenv("NUMBER_OF_PROCESSORS"); n != "" {
		return n
	}
	return "1"
}

// gpuPercent approximates Task Manager GPU (3D engine) via PDH. Cached ~2s so
// the panel tick stays snappy; nvidia-smi is preferred when present.
func gpuPercent() float64 {
	gpuOnce.Do(func() {
		go gpuRefreshLoop()
	})
	gpuMu.Lock()
	defer gpuMu.Unlock()
	return gpuCached
}

func gpuRefreshLoop() {
	for {
		pct := sampleGPU()
		gpuMu.Lock()
		gpuCached = pct
		gpuAt = time.Now()
		gpuMu.Unlock()
		// 3s is enough for a status ring; avoids near-continuous PDH collect.
		time.Sleep(3 * time.Second)
	}
}

func sampleGPU() float64 {
	// nvidia-smi miss still costs a process spawn (~50ms+); probe once.
	if !gpuNvidiaChecked {
		if pct, ok := nvidiaGPU(); ok {
			gpuHasNvidia = true
			gpuNvidiaChecked = true
			return pct
		}
		gpuNvidiaChecked = true
		gpuHasNvidia = false
	} else if gpuHasNvidia {
		if pct, ok := nvidiaGPU(); ok {
			return pct
		}
	}
	return pdhGPU3D()
}

func nvidiaGPU() (float64, bool) {
	cmd := exec.Command("nvidia-smi", "--query-gpu=utilization.gpu", "--format=csv,noheader,nounits")
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	out, err := cmd.Output()
	if err != nil {
		return 0, false
	}
	line := strings.TrimSpace(strings.Split(string(out), "\n")[0])
	v, err := strconv.ParseFloat(strings.TrimSpace(line), 64)
	if err != nil {
		return 0, false
	}
	if v < 0 {
		v = 0
	}
	if v > 100 {
		v = 100
	}
	return v, true
}

func ensureGPUPDH() bool {
	if gpuPDHState.query != 0 {
		return true
	}
	var query uintptr
	r, _, _ := procPdhOpenQueryW.Call(0, 0, uintptr(unsafe.Pointer(&query)))
	if r != 0 || query == 0 {
		return false
	}
	path, err := syscall.UTF16PtrFromString(`\GPU Engine(*engtype_3D*)\Utilization Percentage`)
	if err != nil {
		procPdhCloseQuery.Call(query)
		return false
	}
	var counter uintptr
	r, _, _ = procPdhAddEnglishCounterW.Call(query, uintptr(unsafe.Pointer(path)), 0, uintptr(unsafe.Pointer(&counter)))
	if r != 0 || counter == 0 {
		procPdhCloseQuery.Call(query)
		return false
	}
	gpuPDHState.query = query
	gpuPDHState.counter = counter
	return true
}

func pdhGPU3D() float64 {
	// In-process PDH — never spawn PowerShell Get-Counter (was ~1–2s CPU every cycle).
	if !ensureGPUPDH() {
		return 0
	}
	r, _, _ := procPdhCollectQueryData.Call(gpuPDHState.query)
	if !gpuPDHState.primed {
		gpuPDHState.primed = true
		// Rate counters need a second sample after a short interval.
		time.Sleep(200 * time.Millisecond)
		r, _, _ = procPdhCollectQueryData.Call(gpuPDHState.query)
	}
	if r != 0 && r != pdhInvalidData {
		// Keep query; next loop may succeed.
	}
	var bufSize, itemCount uint32
	r, _, _ = procPdhGetFormattedCounterArrayW.Call(
		gpuPDHState.counter,
		pdhFmtDouble,
		uintptr(unsafe.Pointer(&bufSize)),
		uintptr(unsafe.Pointer(&itemCount)),
		0,
	)
	if r != pdhMoreData && r != 0 {
		return 0
	}
	if bufSize == 0 || itemCount == 0 {
		return 0
	}
	buf := make([]byte, bufSize)
	r, _, _ = procPdhGetFormattedCounterArrayW.Call(
		gpuPDHState.counter,
		pdhFmtDouble,
		uintptr(unsafe.Pointer(&bufSize)),
		uintptr(unsafe.Pointer(&itemCount)),
		uintptr(unsafe.Pointer(&buf[0])),
	)
	if r != 0 || itemCount == 0 {
		return 0
	}
	max := 0.0
	itemSize := unsafe.Sizeof(pdhFmtCounterValueItem{})
	if itemSize == 0 {
		return 0
	}
	// Bound by buffer — a garbage itemCount must never spin forever.
	n := itemCount
	if maxN := uint32(len(buf)) / uint32(itemSize); n > maxN {
		n = maxN
	}
	if n > 4096 {
		n = 4096
	}
	for i := uint32(0); i < n; i++ {
		item := (*pdhFmtCounterValueItem)(unsafe.Pointer(&buf[uintptr(i)*itemSize]))
		if item.cStatus != 0 {
			continue
		}
		v := item.doubleValue
		if math.IsNaN(v) || math.IsInf(v, 0) {
			continue
		}
		if v > max {
			max = v
		}
	}
	if max < 0 {
		max = 0
	}
	if max > 100 {
		max = 100
	}
	return max
}

func pdhAdd(query uintptr, path string) uintptr {
	p, err := syscall.UTF16PtrFromString(path)
	if err != nil {
		return 0
	}
	var counter uintptr
	r, _, _ := procPdhAddEnglishCounterW.Call(query, uintptr(unsafe.Pointer(p)), 0, uintptr(unsafe.Pointer(&counter)))
	if r != 0 {
		return 0
	}
	return counter
}

func pdhDouble(counter uintptr) (float64, bool) {
	var value pdhFmtCounterValue
	r, _, _ := procPdhGetFormattedCounterValue.Call(
		counter,
		pdhFmtDouble,
		0,
		uintptr(unsafe.Pointer(&value)),
	)
	if r != 0 || value.cStatus != 0 {
		return 0, false
	}
	v := value.doubleValue
	if math.IsNaN(v) || math.IsInf(v, 0) || v < 0 {
		return 0, false
	}
	return v, true
}

func ensureDiskPDH() bool {
	if diskPDHState.query != 0 {
		return true
	}
	var query uintptr
	r, _, _ := procPdhOpenQueryW.Call(0, 0, uintptr(unsafe.Pointer(&query)))
	if r != 0 || query == 0 {
		return false
	}
	read := pdhAdd(query, `\PhysicalDisk(_Total)\Disk Read Bytes/sec`)
	write := pdhAdd(query, `\PhysicalDisk(_Total)\Disk Write Bytes/sec`)
	if read == 0 || write == 0 {
		procPdhCloseQuery.Call(query)
		return false
	}
	diskPDHState.query = query
	diskPDHState.read = read
	diskPDHState.write = write
	return true
}

func diskIOText(dt float64) string {
	_ = dt
	if !ensureDiskPDH() {
		return "0.0/0.0"
	}
	r, _, _ := procPdhCollectQueryData.Call(diskPDHState.query)
	if !diskPDHState.primed {
		diskPDHState.primed = true
		time.Sleep(200 * time.Millisecond)
		r, _, _ = procPdhCollectQueryData.Call(diskPDHState.query)
	}
	if r != 0 && r != pdhInvalidData {
		return "0.0/0.0"
	}
	rin, okR := pdhDouble(diskPDHState.read)
	rout, okW := pdhDouble(diskPDHState.write)
	if !okR {
		rin = 0
	}
	if !okW {
		rout = 0
	}
	return fmt.Sprintf("%.1f/%.1f", rin/1e6, rout/1e6)
}

func ensureProcPDH() bool {
	if procPDHState.query != 0 {
		return true
	}
	var query uintptr
	r, _, _ := procPdhOpenQueryW.Call(0, 0, uintptr(unsafe.Pointer(&query)))
	if r != 0 || query == 0 {
		return false
	}
	counter := pdhAdd(query, `\Process(*)\% Processor Time`)
	if counter == 0 {
		procPdhCloseQuery.Call(query)
		return false
	}
	procPDHState.query = query
	procPDHState.counter = counter
	return true
}

func utf16Ptr(p *uint16) string {
	if p == nil {
		return ""
	}
	var u []uint16
	for i := 0; i < 260; i++ {
		c := *(*uint16)(unsafe.Pointer(uintptr(unsafe.Pointer(p)) + uintptr(i)*2))
		if c == 0 {
			break
		}
		u = append(u, c)
	}
	return syscall.UTF16ToString(u)
}

func asciiProcName(name string) string {
	if i := strings.LastIndex(name, "#"); i > 0 {
		name = name[:i]
	}
	var b strings.Builder
	for _, r := range name {
		if r >= 32 && r < 127 && r != '"' {
			b.WriteRune(r)
		}
	}
	out := strings.TrimSpace(b.String())
	if len(out) > 12 {
		out = out[:12]
	}
	return out
}

func topProcessText() string {
	if !ensureProcPDH() {
		return ""
	}
	r, _, _ := procPdhCollectQueryData.Call(procPDHState.query)
	if !procPDHState.primed {
		procPDHState.primed = true
		time.Sleep(200 * time.Millisecond)
		r, _, _ = procPdhCollectQueryData.Call(procPDHState.query)
	}
	if r != 0 && r != pdhInvalidData {
		return ""
	}
	var bufSize, itemCount uint32
	r, _, _ = procPdhGetFormattedCounterArrayW.Call(
		procPDHState.counter,
		pdhFmtDouble,
		uintptr(unsafe.Pointer(&bufSize)),
		uintptr(unsafe.Pointer(&itemCount)),
		0,
	)
	if (r != pdhMoreData && r != 0) || bufSize == 0 || itemCount == 0 {
		return ""
	}
	buf := make([]byte, bufSize)
	r, _, _ = procPdhGetFormattedCounterArrayW.Call(
		procPDHState.counter,
		pdhFmtDouble,
		uintptr(unsafe.Pointer(&bufSize)),
		uintptr(unsafe.Pointer(&itemCount)),
		uintptr(unsafe.Pointer(&buf[0])),
	)
	if r != 0 || itemCount == 0 {
		return ""
	}
	itemSize := unsafe.Sizeof(pdhFmtCounterValueItem{})
	n := itemCount
	if maxN := uint32(len(buf)) / uint32(itemSize); n > maxN {
		n = maxN
	}
	if n > 4096 {
		n = 4096
	}
	bestName := ""
	best := -1.0
	for i := uint32(0); i < n; i++ {
		item := (*pdhFmtCounterValueItem)(unsafe.Pointer(&buf[uintptr(i)*itemSize]))
		if item.cStatus != 0 || item.szName == nil {
			continue
		}
		name := asciiProcName(utf16Ptr(item.szName))
		if name == "" || name == "Idle" || name == "_Total" {
			continue
		}
		v := item.doubleValue
		if math.IsNaN(v) || math.IsInf(v, 0) {
			continue
		}
		if v > best {
			best = v
			bestName = name
		}
	}
	return bestName
}

func ensureLoadPDH() bool {
	if loadPDHState.query != 0 {
		return true
	}
	var query uintptr
	r, _, _ := procPdhOpenQueryW.Call(0, 0, uintptr(unsafe.Pointer(&query)))
	if r != 0 || query == 0 {
		return false
	}
	counter := pdhAdd(query, `\System\Processor Queue Length`)
	if counter == 0 {
		procPdhCloseQuery.Call(query)
		return false
	}
	loadPDHState.query = query
	loadPDHState.counter = counter
	return true
}

func loadText() string {
	if !ensureLoadPDH() {
		return formatPct(smoothCPU)
	}
	r, _, _ := procPdhCollectQueryData.Call(loadPDHState.query)
	if !loadPDHState.primed {
		loadPDHState.primed = true
		time.Sleep(50 * time.Millisecond)
		r, _, _ = procPdhCollectQueryData.Call(loadPDHState.query)
	}
	if r != 0 && r != pdhInvalidData {
		return formatPct(smoothCPU)
	}
	v, ok := pdhDouble(loadPDHState.counter)
	if !ok {
		return "0.0"
	}
	return fmt.Sprintf("%.2f", v)
}
