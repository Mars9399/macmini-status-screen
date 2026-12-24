package main

import (
	"fmt"
	"regexp"
	"strconv"
)

// GPU36ATP / UsartGPU touch reports (lift-off):
//
//	TPN(1) -> [TP:x,y]
//	TPN(2) -> [BN:n]   n=1..31 hotspots; [BN:0] outside; zone 0 reports [BN:32]
var touchReportRe = regexp.MustCompile(`\[(BN|TP|BS|BC):(\d+)(?:,(\d+))?\]`)

type touchEvent struct {
	Kind string
	N    int
	X    int
	Y    int
}

func parseTouchReports(buf string) (events []touchEvent, rest string) {
	rest = buf
	for {
		loc := touchReportRe.FindStringSubmatchIndex(rest)
		if loc == nil {
			return events, rest
		}
		kind := rest[loc[2]:loc[3]]
		a, _ := strconv.Atoi(rest[loc[4]:loc[5]])
		ev := touchEvent{Kind: kind, N: a, X: a}
		if loc[6] >= 0 {
			b, _ := strconv.Atoi(rest[loc[6]:loc[7]])
			ev.Y = b
			ev.N = 0
		}
		events = append(events, ev)
		rest = rest[:loc[0]] + rest[loc[1]:]
	}
}

func stripOKToken(buf string) (hadOK bool, rest string) {
	i := indexOK(buf)
	if i < 0 {
		return false, buf
	}
	return true, buf[:i] + buf[i+2:]
}

func indexOK(buf string) int {
	for i := 0; i+1 < len(buf); i++ {
		if buf[i] == 'O' && buf[i+1] == 'K' {
			return i
		}
	}
	return -1
}

// Hidden hotspots for the 400×240 status layout. Width/height must stay < 255.
func touchHotspots(gauges []string) [][5]int {
	zones := make([][5]int, 0, 9)
	centers := gaugeCenters(len(gauges))
	for i, cx := range centers {
		x1 := cx - 36
		x2 := cx + 36
		if x1 < 0 {
			x1 = 0
		}
		if x2 > 399 {
			x2 = 399
		}
		zones = append(zones, [5]int{i + 1, x1, 52, x2, 140})
	}
	zones = append(zones,
		[5]int{6, 0, 0, 199, 35},
		[5]int{7, 200, 0, 399, 35},
		[5]int{8, 6, 156, 199, 235},
		[5]int{9, 200, 156, 393, 235},
	)
	return zones
}

func (p *panel) armTouch(gauges []string) {
	// CLS / page redraw turns touch off; program zones while TPN(0).
	_ = p.link.commandOptional("TPN(0);")
	ok := true
	for _, z := range touchHotspots(gauges) {
		cmd := fmt.Sprintf("BTN(%d,%d,%d,%d,%d,0);", z[0], z[1], z[2], z[3], z[4])
		if err := p.link.commandOptional(cmd); err != nil {
			ok = false
			break
		}
	}
	if ok {
		if err := p.link.commandOptional("TPN(2);"); err == nil {
			p.touchOn = true
			p.touchXY = false
			return
		}
	}
	// Non-touch firmware or BTN rejected: fall back to coordinate reports.
	if err := p.link.commandOptional("TPN(1);"); err == nil {
		p.touchOn = true
		p.touchXY = true
		return
	}
	p.touchOn = false
}

func (p *panel) takeEvents() []touchEvent {
	p.link.poll()
	ev := p.link.events
	p.link.events = nil
	return ev
}

var gaugePool = []string{"cpu", "gpu", "memory", "disk", "net", "swap", "battery"}

func cycleGaugeSlot(gauges []string, slot int) []string {
	if slot < 0 || slot >= len(gauges) {
		return gauges
	}
	used := map[string]bool{}
	for i, g := range gauges {
		if i != slot {
			used[g] = true
		}
	}
	cur := gauges[slot]
	start := 0
	for i, k := range gaugePool {
		if k == cur {
			start = i
			break
		}
	}
	next := cur
	for step := 1; step <= len(gaugePool); step++ {
		cand := gaugePool[(start+step)%len(gaugePool)]
		if !used[cand] {
			next = cand
			break
		}
	}
	out := append([]string{}, gauges...)
	out[slot] = next
	return out
}

func prevWallpaper(current int) int {
	if current <= 1 {
		return 6
	}
	return current - 1
}

func nextWallpaperSeq(current int) int {
	if current < 1 || current >= 6 {
		return 1
	}
	return current + 1
}

// Map a coordinate tap onto the same actions as hotspot mode.
func actionFromXY(x, y int, gauges []string) (kind string, slot int) {
	if y <= 35 {
		if x < 200 {
			return "wall-", 0
		}
		return "wall+", 0
	}
	if y >= 156 {
		if x < 200 {
			return "auto", 0
		}
		return "wall+", 0
	}
	centers := gaugeCenters(len(gauges))
	for i, cx := range centers {
		if x >= cx-36 && x <= cx+36 && y >= 52 && y <= 140 {
			return "gauge", i
		}
	}
	return "wall+", 0
}
