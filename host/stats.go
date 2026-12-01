package main

type sample struct {
	host     string
	model    string
	cpu      float64
	gpu      float64
	memory   float64
	disk     float64
	swap     float64
	battery  float64
	netPct   float64
	memText  string
	netText  string
	loadText string
	ip       string
	uptime   string
	pressure string
	ioText   string
	cores    string
	topText  string
	batText  string
	hardware string
}

func valueOf(key string, s sample) (float64, string) {
	switch key {
	case "cpu":
		return s.cpu, formatPct(s.cpu)
	case "gpu":
		return s.gpu, formatPct(s.gpu)
	case "memory":
		return s.memory, formatPct(s.memory)
	case "net":
		return s.netPct, formatPct(s.netPct)
	case "disk":
		return s.disk, formatPct(s.disk)
	case "swap":
		return s.swap, formatPct(s.swap)
	case "battery":
		return s.battery, formatPct(s.battery)
	default:
		return 0, ""
	}
}

func textOf(key string, s sample) string {
	switch key {
	case "cpu":
		return formatPct(s.cpu)
	case "gpu":
		return formatPct(s.gpu)
	case "memory":
		return s.memText
	case "disk":
		return formatPct(s.disk)
	case "swap":
		return formatPct(s.swap)
	case "net":
		return s.netText
	case "load":
		return s.loadText
	case "ip":
		return s.ip
	case "uptime":
		return s.uptime
	case "pressure":
		return s.pressure
	case "diskIO":
		return s.ioText
	case "cores":
		return s.cores
	case "host":
		return s.host
	case "model":
		return s.model
	case "top":
		return s.topText
	case "battery":
		if s.batText != "" {
			return s.batText
		}
		return formatPct(s.battery)
	default:
		return ""
	}
}

func formatPct(v float64) string {
	if v < 0 {
		v = 0
	}
	if v > 100 {
		v = 100
	}
	return itoa(int(v+0.5)) + "%"
}

func itoa(n int) string {
	if n == 0 {
		return "0"
	}
	var b [16]byte
	i := len(b)
	neg := n < 0
	if neg {
		n = -n
	}
	for n > 0 {
		i--
		b[i] = byte('0' + n%10)
		n /= 10
	}
	if neg {
		i--
		b[i] = '-'
	}
	return string(b[i:])
}
