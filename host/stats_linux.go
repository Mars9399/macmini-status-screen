//go:build linux

package main

import (
	"bufio"
	"net"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"
)

type cpuTimes struct{ total, idle uint64 }

var prevCPU cpuTimes
var prevNet [2]uint64
var prevIO [2]uint64
var prevAt time.Time

func collect() sample {
	now := time.Now()
	s := sample{host: hostname()}
	s.cpu = cpuPercent()
	s.gpu = gpuPercent()
	mem, swap, total := memInfo()
	s.memory = mem
	s.swap = swap
	s.memText = total
	s.disk = diskPercent()
	s.loadText = loadAvg()
	s.uptime = uptimeText()
	s.ip = firstIP()
	s.cores = coresText()
	dt := now.Sub(prevAt).Seconds()
	if dt > 0.2 && !prevAt.IsZero() {
		in, out, speed := netBytes()
		rin, rout := diskBytes()
		s.netText = "D" + mbps(in-prevNet[0], dt) + " U" + mbps(out-prevNet[1], dt)
		s.netPct = linkPercent(in-prevNet[0]+out-prevNet[1], dt, speed)
		s.ioText = rate(rin-prevIO[0], dt) + "/" + rate(rout-prevIO[1], dt)
		prevNet = [2]uint64{in, out}
		prevIO = [2]uint64{rin, rout}
	} else {
		in, out, _ := netBytes()
		rin, rout := diskBytes()
		prevNet = [2]uint64{in, out}
		prevIO = [2]uint64{rin, rout}
		s.netText = "D0 U0"
		s.ioText = "0/0"
	}
	prevAt = now
	s.pressure = "n/a"
	s.hardware = strings.TrimSpace(s.model + "  ·  " + s.cores + "核  ·  " + s.memText)
	return s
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

func cpuPercent() float64 {
	f, err := os.Open("/proc/stat")
	if err != nil {
		return 0
	}
	defer f.Close()
	sc := bufio.NewScanner(f)
	if !sc.Scan() {
		return 0
	}
	fields := strings.Fields(sc.Text())
	if len(fields) < 5 || fields[0] != "cpu" {
		return 0
	}
	var nums []uint64
	for _, field := range fields[1:] {
		n, _ := strconv.ParseUint(field, 10, 64)
		nums = append(nums, n)
	}
	var total uint64
	for _, n := range nums {
		total += n
	}
	idle := nums[3]
	if len(nums) > 4 {
		idle += nums[4]
	}
	delta := total - prevCPU.total
	idleDelta := idle - prevCPU.idle
	prevCPU = cpuTimes{total, idle}
	if delta == 0 {
		return 0
	}
	return float64(delta-idleDelta) / float64(delta) * 100
}

func memInfo() (usedPct, swapPct float64, text string) {
	f, err := os.Open("/proc/meminfo")
	if err != nil {
		return 0, 0, "0"
	}
	defer f.Close()
	vals := map[string]uint64{}
	sc := bufio.NewScanner(f)
	for sc.Scan() {
		fields := strings.Fields(sc.Text())
		if len(fields) < 2 {
			continue
		}
		n, _ := strconv.ParseUint(fields[1], 10, 64)
		vals[strings.TrimSuffix(fields[0], ":")] = n
	}
	total := vals["MemTotal"]
	avail := vals["MemAvailable"]
	if total > 0 {
		usedPct = float64(total-avail) / float64(total) * 100
	}
	st, sf := vals["SwapTotal"], vals["SwapFree"]
	if st > 0 {
		swapPct = float64(st-sf) / float64(st) * 100
	}
	return usedPct, swapPct, kbText(total-avail) + "/" + kbText(total)
}

func kbText(kb uint64) string {
	gb := float64(kb) / 1024 / 1024
	return strconv.FormatFloat(gb, 'f', 1, 64) + "G"
}

func diskPercent() float64 {
	var st syscall.Statfs_t
	if syscall.Statfs("/", &st) != nil || st.Blocks == 0 {
		return 0
	}
	used := st.Blocks - st.Bfree
	avail := st.Bavail
	denom := used + avail
	if denom == 0 {
		return 0
	}
	return float64(used) / float64(denom) * 100
}

func loadAvg() string {
	b, err := os.ReadFile("/proc/loadavg")
	if err != nil {
		return "0"
	}
	fields := strings.Fields(string(b))
	if len(fields) < 3 {
		return "0"
	}
	return fields[0] + " " + fields[1] + " " + fields[2]
}

func uptimeText() string {
	b, err := os.ReadFile("/proc/uptime")
	if err != nil {
		return "0"
	}
	fields := strings.Fields(string(b))
	sec, _ := strconv.ParseFloat(fields[0], 64)
	days := int(sec) / 86400
	hours := (int(sec) % 86400) / 3600
	mins := (int(sec) % 3600) / 60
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

func coresText() string {
	b, err := os.ReadFile("/proc/cpuinfo")
	if err != nil {
		return "1"
	}
	n := strings.Count(string(b), "processor")
	if n < 1 {
		n = 1
	}
	return itoa(n)
}

func netBytes() (uint64, uint64, uint64) {
	f, err := os.Open("/proc/net/dev")
	if err != nil {
		return 0, 0, 0
	}
	defer f.Close()
	var in, out, speed uint64
	sc := bufio.NewScanner(f)
	for sc.Scan() {
		line := sc.Text()
		if !strings.Contains(line, ":") || strings.Contains(line, "lo:") {
			continue
		}
		fields := strings.Fields(line)
		if len(fields) < 10 {
			continue
		}
		name := strings.TrimSuffix(fields[0], ":")
		ri, _ := strconv.ParseUint(fields[1], 10, 64)
		ro, _ := strconv.ParseUint(fields[9], 10, 64)
		in += ri
		out += ro
		if bps := ifaceSpeed(name); bps > speed {
			speed = bps
		}
	}
	return in, out, speed
}

func ifaceSpeed(name string) uint64 {
	b, err := os.ReadFile("/sys/class/net/" + name + "/speed")
	if err != nil {
		return 0
	}
	n, err := strconv.ParseInt(strings.TrimSpace(string(b)), 10, 64)
	if err != nil || n <= 0 {
		return 0
	}
	return uint64(n) * 1_000_000
}

func linkPercent(deltaBytes uint64, dt float64, speed uint64) float64 {
	if dt <= 0 {
		return 0
	}
	if speed == 0 {
		speed = 1_000_000_000
	}
	return float64(deltaBytes) * 8 / dt / float64(speed) * 100
}

func gpuPercent() float64 {
	matches, _ := filepath.Glob("/sys/class/drm/card*/device/gpu_busy_percent")
	var best float64
	for _, path := range matches {
		b, err := os.ReadFile(path)
		if err != nil {
			continue
		}
		n, err := strconv.ParseFloat(strings.TrimSpace(string(b)), 64)
		if err == nil && n > best {
			best = n
		}
	}
	return best
}

func diskBytes() (uint64, uint64) {
	b, err := os.ReadFile("/proc/diskstats")
	if err != nil {
		return 0, 0
	}
	var read, write uint64
	for _, line := range strings.Split(string(b), "\n") {
		fields := strings.Fields(line)
		if len(fields) < 14 {
			continue
		}
		name := fields[2]
		if strings.HasPrefix(name, "loop") || strings.HasPrefix(name, "ram") {
			continue
		}
		sectorsRead, _ := strconv.ParseUint(fields[5], 10, 64)
		sectorsWrite, _ := strconv.ParseUint(fields[9], 10, 64)
		read += sectorsRead * 512
		write += sectorsWrite * 512
	}
	return read, write
}

func mbps(delta uint64, dt float64) string {
	return strconv.FormatFloat(float64(delta)*8/dt/1e6, 'f', 1, 64)
}

func rate(delta uint64, dt float64) string {
	return strconv.FormatFloat(float64(delta)/dt/1e6, 'f', 1, 64)
}
