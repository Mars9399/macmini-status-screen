package main

import (
	"fmt"
	"math"
	"strings"
	"time"
)

type link struct {
	port *port
	buf  string
}

func (l *link) command(body string) error {
	if err := l.port.write([]byte(body + "\r\n")); err != nil {
		return err
	}
	deadline := time.Now().Add(700 * time.Millisecond)
	for time.Now().Before(deadline) {
		chunk := make([]byte, 64)
		n, err := l.port.readSome(chunk, 40*time.Millisecond)
		if err != nil {
			return err
		}
		if n > 0 {
			l.buf += string(chunk[:n])
		}
		if strings.Contains(l.buf, "OK") {
			l.buf = ""
			return nil
		}
		if strings.Contains(strings.ToLower(l.buf), "error") {
			l.buf = ""
			return fmt.Errorf("%s", body)
		}
	}
	l.buf = ""
	return fmt.Errorf("timeout %s", body)
}

type panel struct {
	link    link
	glyphs  map[string]glyph
	rings   map[string]int
	picture int
}

type glyph struct {
	x, y, w, h int
	text       string
	bg         int
}

func newPanel(p *port, picture int) *panel {
	return &panel{link: link{port: p}, glyphs: map[string]glyph{}, rings: map[string]int{}, picture: picture}
}

func (p *panel) setup() {
	_ = p.link.command("STDM;")
	time.Sleep(300 * time.Millisecond)
	_ = p.link.command("DR0;")
	// Match Mac SerialPanel palette: readable light ink on dark chrome,
	// dedicated track/inner fills so text SBC can match solid surfaces.
	colors := [][3]int{
		{0, 0, 0},       // 0
		{232, 236, 240}, // 1 text primary
		{160, 170, 184}, // 2 text secondary
		{0, 186, 214},   // 3 accent cyan
		{232, 148, 48},  // 4 accent orange
		{56, 196, 110},  // 5 accent green
		{90, 150, 255},  // 6 accent blue
		{232, 72, 72},   // 7 accent red
		{28, 34, 42},    // 8 chrome / ring inner
		{18, 22, 28},    // 9 deep bg
		{48, 58, 70},    // 10
		{42, 52, 64},    // 11 ring track
		{12, 14, 18},    // 12
	}
	for i, c := range colors {
		_ = p.link.command(fmt.Sprintf("SCC(%d,%d);", i, rgb565(c[0], c[1], c[2])))
	}
	_ = p.link.command("SBC(9);")
	_ = p.link.command("CLS(9);")
	if err := p.link.command(fmt.Sprintf("PIC(0,0,%d);", p.picture)); err != nil {
		_ = p.link.command("CLS(9);")
	}
}

func rgb565(r, g, b int) int {
	return ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3)
}

func (p *panel) text(s string, x, y, color, size, bg int) {
	// SBC must equal the solid surface under the glyph. Empty pixels then
	// match that surface instead of painting a contrasting opaque box.
	_ = p.link.command(fmt.Sprintf("SBC(%d);", bg))
	cmd := "DS16"
	if size <= 12 {
		cmd = "DS12"
	}
	_ = p.link.command(fmt.Sprintf("%s(%d,%d,'%s',%d);", cmd, x, y, toPanel(s), color))
}

func width(s string, size int) int {
	n := 0
	for _, r := range s {
		if r < 128 {
			n += size / 2
		} else {
			n += size
		}
	}
	return n
}

func fit(s string, maxW, size int) string {
	for width(s, size) > maxW && len(s) > 0 {
		s = s[:len(s)-1]
	}
	return s
}

func (p *panel) put(id, value string, x, y, maxW, color, size, bg int) {
	shown := fit(value, maxW, size)
	w := width(shown, size)
	if w < 1 {
		w = 1
	}
	next := glyph{x, y, w, size, shown, bg}
	if prev, ok := p.glyphs[id]; ok && prev == next {
		return
	}
	if prev, ok := p.glyphs[id]; ok {
		_ = p.link.command(fmt.Sprintf("BOXF(%d,%d,%d,%d,%d);", prev.x, prev.y, prev.x+max(prev.w, w), prev.y+prev.h-1, prev.bg))
	}
	if shown != "" {
		p.text(shown, x, y, color, size, bg)
	}
	p.glyphs[id] = next
}

// ring mirrors Mac SerialPanel: CIRF/CIR track + dotted progress arc.
// CBOF is not reliable on this panel firmware and produced missing rings.
func (p *panel) ring(id string, cx, cy, radius int, percent float64, color int, label, value string) {
	if percent < 0 {
		percent = 0
	}
	if percent > 100 {
		percent = 100
	}
	bucket := int(math.Round(percent / 5))
	stroke := 6
	inner := radius - stroke - 2
	if prev, ok := p.rings[id]; !ok || prev != bucket {
		p.rings[id] = bucket
		_ = p.link.command(fmt.Sprintf("CIRF(%d,%d,%d,9);", cx, cy, radius+2))
		for i := 0; i < stroke; i++ {
			rr := radius - i
			if rr > 0 {
				_ = p.link.command(fmt.Sprintf("CIR(%d,%d,%d,11);", cx, cy, rr))
			}
		}
		steps := int(math.Round(360 * percent / 100 / 6))
		if percent >= 1 && steps < 1 {
			steps = 1
		}
		if steps > 0 {
			mid := float64(radius) - float64(stroke)/2
			for n := 0; n < steps; n++ {
				ang := -math.Pi/2 + (float64(n)+0.5)*(2*math.Pi*(percent/100)/float64(steps))
				x := int(math.Round(float64(cx) + mid*math.Cos(ang)))
				y := int(math.Round(float64(cy) + mid*math.Sin(ang)))
				_ = p.link.command(fmt.Sprintf("CIRF(%d,%d,3,%d);", x, y, color))
			}
		}
		if inner > 6 {
			_ = p.link.command(fmt.Sprintf("CIRF(%d,%d,%d,8);", cx, cy, inner))
		}
		capY := cy + radius + 4
		_ = p.link.command(fmt.Sprintf("BOXF(%d,%d,%d,%d,8);", cx-28, capY-1, cx+28, capY+13))
		delete(p.glyphs, id+"v")
		delete(p.glyphs, id+"c")
	}
	if inner > 6 {
		if g, ok := p.glyphs[id+"v"]; !ok || g.text != value {
			_ = p.link.command(fmt.Sprintf("CIRF(%d,%d,%d,8);", cx, cy, inner))
			tx := cx - width(value, 12)/2
			p.text(value, tx, cy-6, 1, 12, 8)
			p.glyphs[id+"v"] = glyph{tx, cy - 6, width(value, 12), 12, value, 8}
		}
	}
	capY := cy + radius + 4
	p.put(id+"c", label, cx-width(label, 12)/2, capY, 48, 2, 12, 8)
}

func (p *panel) draw(s sample, gauges, texts []string) {
	// Top chrome: solid bar so host/status text SBC matches a flat surface.
	if _, ok := p.glyphs["bar"]; !ok {
		_ = p.link.command("BOXF(0,0,399,34,8);")
		p.glyphs["bar"] = glyph{w: 400, h: 34, text: "bar", bg: 8}
	}
	// Bottom chrome: readable text dock over wallpaper (avoids dark glyph boxes
	// floating on photo with mismatched SBC).
	if _, ok := p.glyphs["dock"]; !ok {
		_ = p.link.command("BOXF(6,156,393,234,8);")
		p.glyphs["dock"] = glyph{w: 388, h: 78, text: "dock", bg: 8}
	}

	p.put("host", s.host, 8, 8, 160, 1, 16, 8)
	p.put("hdmi", "HDMI", 320, 8, 70, 1, 16, 8)

	colors := []int{3, 4, 5, 6, 7}
	centers := gaugeCenters(len(gauges))
	const radius = 32
	for i := 0; i < len(centers) && i < len(gauges); i++ {
		pct, label := valueOf(gauges[i], s)
		p.ring("g"+itoa(i), centers[i], 88, radius, pct, colors[i%len(colors)], titleOf(gauges[i]), label)
	}

	columns := []int{14, 206}
	row := 0
	for _, key := range texts {
		x := columns[row%2]
		y := 164 + (row/2)*22
		if y > 220 {
			break
		}
		// Text sits on dock chrome (color 8), so SBC(8) reads as transparent-to-panel.
		p.put("l"+key, titleOf(key), x, y, 70, 2, 12, 8)
		p.put("v"+key, textOf(key, s), x+72, y, 110, 1, 12, 8)
		row++
	}
}

func gaugeCenters(count int) []int {
	all := []int{52, 126, 200, 274, 348}
	switch count {
	case 0:
		return nil
	case 1:
		return []int{all[2]}
	case 2:
		return []int{all[1], all[3]}
	case 3:
		return []int{all[0], all[2], all[4]}
	case 4:
		return []int{all[0], all[1], all[3], all[4]}
	default:
		if count > 5 {
			count = 5
		}
		return all[:count]
	}
}

func titleOf(key string) string {
	switch key {
	case "cpu":
		return "CPU"
	case "gpu":
		return "GPU"
	case "memory":
		return "内存"
	case "disk":
		return "硬盘"
	case "swap":
		return "交换"
	case "net":
		return "网络"
	case "load":
		return "负载"
	case "ip":
		return "地址"
	case "uptime":
		return "运行"
	case "pressure":
		return "压力"
	case "diskIO":
		return "读写"
	case "cores":
		return "核数"
	case "host":
		return "主机"
	case "model":
		return "型号"
	case "top":
		return "进程"
	case "battery":
		return "电池"
	default:
		return key
	}
}

func max(a, b int) int {
	if a > b {
		return a
	}
	return b
}
