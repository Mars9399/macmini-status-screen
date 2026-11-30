package main

import (
	"fmt"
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
	picture int
}

type glyph struct {
	x, y, w, h int
	text       string
}

func newPanel(p *port, picture int) *panel {
	return &panel{link: link{port: p}, glyphs: map[string]glyph{}, picture: picture}
}

func (p *panel) setup() {
	_ = p.link.command("STDM;")
	_ = p.link.command("DR0;")
	colors := [][3]int{
		{0, 0, 0}, {255, 255, 255}, {120, 130, 140}, {255, 69, 58},
		{255, 159, 10}, {48, 209, 88}, {10, 132, 255}, {90, 200, 250},
		{28, 28, 30}, {18, 22, 28},
	}
	for i, c := range colors {
		_ = p.link.command(fmt.Sprintf("SCC(%d,%d,%d,%d);", i, c[0], c[1], c[2]))
	}
	_ = p.link.command("CLS(9);")
	if err := p.link.command(fmt.Sprintf("PIC(0,0,%d);", p.picture)); err != nil {
		_ = p.link.command("CLS(9);")
	}
}

func (p *panel) text(s string, x, y, color, size, bg int) {
	_ = p.link.command(fmt.Sprintf("SBC(%d);", bg))
	cmd := "DS16"
	if size < 16 {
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
	if w < 8 {
		w = 8
	}
	next := glyph{x, y, w, size, shown}
	if prev, ok := p.glyphs[id]; ok && prev == next {
		return
	}
	if prev, ok := p.glyphs[id]; ok {
		_ = p.link.command(fmt.Sprintf("BOXF(%d,%d,%d,%d,%d);", prev.x, prev.y, prev.x+max(prev.w, w), prev.y+prev.h-1, bg))
	}
	if shown != "" {
		p.text(shown, x, y, color, size, bg)
	}
	p.glyphs[id] = next
}

func (p *panel) ring(id string, cx, cy, radius int, percent float64, color int, label, value string) {
	if percent < 0 {
		percent = 0
	}
	if percent > 100 {
		percent = 100
	}
	bucket := int(percent/5) * 5
	key := fmt.Sprintf("%d", bucket)
	if prev, ok := p.glyphs[id]; !ok || prev.text != key {
		_ = p.link.command(fmt.Sprintf("CBOF(%d,%d,%d,%d,2,0,360,9);", cx, cy, radius, 2))
		sweep := int(percent * 3.6)
		if sweep > 0 {
			_ = p.link.command(fmt.Sprintf("CBOF(%d,%d,%d,%d,2,270,%d,%d);", cx, cy, radius, 2, sweep, color))
		}
		p.glyphs[id] = glyph{text: key}
	}
	p.put(id+"v", value, cx-18, cy-8, 40, 1, 16, 9)
	p.put(id+"c", label, cx-20, cy+radius+6, 48, 2, 12, 9)
}

func (p *panel) draw(s sample, gauges, texts []string) {
	if _, ok := p.glyphs["bar"]; !ok {
		_ = p.link.command("BOXF(0,0,399,34,8);")
		p.glyphs["bar"] = glyph{w: 400, h: 34, text: "bar"}
	}
	p.put("host", s.host, 8, 8, 160, 1, 16, 8)
	p.put("hdmi", "HDMI", 320, 8, 70, 1, 16, 8)
	colors := []int{6, 4, 5, 3, 7}
	centers := gaugeCenters(len(gauges))
	const radius = 32
	for i := 0; i < len(centers) && i < len(gauges); i++ {
		pct, label := valueOf(gauges[i], s)
		p.ring("g"+itoa(i), centers[i], 88, radius, pct, colors[i%len(colors)], titleOf(gauges[i]), label)
	}
	columns := []int{12, 206}
	row := 0
	for _, key := range texts {
		x := columns[row%2]
		y := 168 + (row/2)*22
		if y > 228 {
			break
		}
		p.put("l"+key, titleOf(key), x, y, 70, 2, 12, 9)
		p.put("v"+key, textOf(key, s), x+72, y, 110, 1, 12, 9)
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
