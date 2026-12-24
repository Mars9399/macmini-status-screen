package main

import (
	"fmt"
	"math"
	"math/rand"
	"strings"
	"time"
)

type link struct {
	port   *port
	buf    string
	events []touchEvent
}

func (l *link) ingest(chunk string) {
	if chunk == "" {
		return
	}
	l.buf += chunk
	ev, rest := parseTouchReports(l.buf)
	if len(ev) > 0 {
		l.events = append(l.events, ev...)
	}
	l.buf = rest
	if len(l.buf) > 512 {
		l.buf = l.buf[len(l.buf)-256:]
	}
}

func (l *link) poll() {
	if l.port == nil {
		return
	}
	chunk := make([]byte, 64)
	n, err := l.port.readSome(chunk, 5*time.Millisecond)
	if err != nil || n <= 0 {
		return
	}
	l.ingest(string(chunk[:n]))
}

func (l *link) commandWait(body string, wait time.Duration) error {
	if err := l.port.write([]byte(body + "\r\n")); err != nil {
		return err
	}
	deadline := time.Now().Add(wait)
	for time.Now().Before(deadline) {
		chunk := make([]byte, 64)
		n, err := l.port.readSome(chunk, 40*time.Millisecond)
		if err != nil {
			return err
		}
		if n > 0 {
			l.ingest(string(chunk[:n]))
		}
		if ok, rest := stripOKToken(l.buf); ok {
			l.buf = rest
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

func (l *link) command(body string) error {
	return l.commandWait(body, 700*time.Millisecond)
}

func (l *link) commandOptional(body string) error {
	return l.commandWait(body, 280*time.Millisecond)
}

type panel struct {
	link      link
	glyphs    map[string]glyph
	rings     map[string]int
	ringPend  map[string]int    // pending ICON frame awaiting confirmation (anti-flicker)
	inks      map[string][2]int // label, value color indices
	picture   int
	useLayer  bool // BPIC layer 1 ready for ABOX / PS16
	glassOK   bool // top+dock ABOX liquid glass (never draw white BOX outlines)
	ringIcons bool // prefer flashed ring sheets (pic 7–12) via ICON
	scroll    int
	rng       *rand.Rand
	touchOn   bool
	touchXY   bool
	gauges    []string
}

type glyph struct {
	x, y, w, h int
	text       string
	bg         int
	color      int
	glass      bool
}

func newPanel(p *port, picture int) *panel {
	return &panel{
		link:      link{port: p},
		glyphs:    map[string]glyph{},
		rings:     map[string]int{},
		ringPend:  map[string]int{},
		inks:      map[string][2]int{},
		picture:   picture,
		ringIcons: true,
		rng:       rand.New(rand.NewSource(time.Now().UnixNano())),
	}
}

// Ring ICON sheets (pic 7–12) match make_ring_sheets.py / SerialPanel.swift:
// 9 load frames × 5 fixed hole rows, cell 68×68 → 612×340 (GPU400X240_8M-safe).
// Wider frame counts (e.g. 21 → 1428px) mismatch older flash / truncate on 8M and overlap.
const (
	ringCell     = 68
	ringFrames   = 9
	ringIconRows = 5
)

// Fixed hole X positions used when cropping sheet rows; ICON row must follow the hole.
var ringSlotXs = []int{52, 126, 200, 274, 348}

// Mac-aligned bright palette (SCC 20+); readable on dark glass / wallpaper.
var brightRGB = [][3]int{
	{255, 99, 132}, {255, 159, 64}, {255, 205, 86}, {120, 220, 140},
	{80, 200, 220}, {90, 150, 255}, {180, 120, 255}, {255, 130, 200},
	{255, 180, 120}, {160, 255, 190}, {255, 230, 140}, {140, 190, 255},
}

var inkKeys = []string{
	"host", "hdmi", "cpu", "gpu", "memory", "disk", "net", "swap", "battery",
	"model", "uptime", "pressure", "diskIO", "load", "ip", "top", "cores",
}

func (p *panel) setup() {
	_ = p.link.command("STDM;")
	time.Sleep(300 * time.Millisecond)
	_ = p.link.command("DR0;")
	colors := [][3]int{
		{0, 0, 0},       // 0
		{232, 236, 240}, // 1 text primary
		{160, 170, 184}, // 2 text secondary
		{0, 186, 214},   // 3 accent cyan
		{232, 148, 48},  // 4 accent orange
		{56, 196, 110},  // 5 accent green
		{90, 150, 255},  // 6 accent blue
		{232, 72, 72},   // 7 accent red
		{28, 34, 42},    // 8 glass veil / ring inner
		{18, 22, 28},    // 9 deep bg
		{48, 58, 70},    // 10
		{42, 52, 64},    // 11 ring track
		{12, 14, 18},    // 12
		{255, 255, 255}, // 13 frost highlight
	}
	for i, c := range colors {
		_ = p.link.command(fmt.Sprintf("SCC(%d,%d);", i, rgb565(c[0], c[1], c[2])))
	}
	for i, c := range brightRGB {
		_ = p.link.command(fmt.Sprintf("SCC(%d,%d);", 20+i, rgb565(c[0], c[1], c[2])))
	}
	p.prepareInks()
	_ = p.link.command("SBC(9);")
	_ = p.link.command("CLS(9);")

	// Prefer BPIC layer so ABOX / PS16 can composite glass + transparent glyphs.
	if err := p.link.command(fmt.Sprintf("BPIC(1,0,0,%d);", p.picture)); err != nil {
		p.useLayer = false
		if err2 := p.link.command(fmt.Sprintf("PIC(0,0,%d);", p.picture)); err2 != nil {
			_ = p.link.command("CLS(9);")
		}
	} else {
		p.useLayer = true
	}
	p.paintChrome()
	p.armTouch(p.gauges)
}

func (p *panel) prepareInks() {
	if p.rng == nil {
		p.rng = rand.New(rand.NewSource(time.Now().UnixNano()))
	}
	order := p.rng.Perm(len(brightRGB))
	p.inks = map[string][2]int{}
	for i, key := range inkKeys {
		a := 20 + order[i%len(order)]
		b := 20 + order[(i+3)%len(order)]
		if a == b {
			b = 20 + order[(i+5)%len(order)]
		}
		p.inks[key] = [2]int{a, b}
	}
}

func (p *panel) ink(key string, label bool) int {
	if pair, ok := p.inks[key]; ok {
		if label {
			return pair[0]
		}
		return pair[1]
	}
	if label {
		return 2
	}
	return 1
}

func rgb565(r, g, b int) int {
	return ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3)
}

// Deeper frost: readable PS16 text without per-glyph chips or ±1 outlines.
const glassTopAlpha = 20  // was ~12
const glassDockAlpha = 18 // was ~10

// paintChrome draws liquid-glass top + dock bars.
// Deeper ABOX frost + PS16 glyphs. Never BOX outlines (white frames look jagged).
// Ring zone stays free of ABOX — rings use solid hubs / CPIC only.
func (p *panel) paintChrome() {
	p.glassOK = false
	_ = p.link.command(fmt.Sprintf("SCC(8,%d);", rgb565(28, 34, 42)))
	if !p.useLayer {
		_ = p.link.command(fmt.Sprintf("SCC(8,%d);", rgb565(60, 70, 82)))
		_ = p.link.command("BOXF(0,0,399,34,8);")
		_ = p.link.command("BOXF(6,156,393,234,8);")
		return
	}
	_ = p.link.command("SBC(8);")
	if err := p.link.command(fmt.Sprintf("ABOX(1,0,0,399,34,%d);", glassTopAlpha)); err != nil {
		_ = p.link.command("BOXF(0,0,399,34,8);")
		_ = p.link.command("BOXF(6,156,393,234,8);")
		return
	}
	if err := p.link.command(fmt.Sprintf("ABOX(1,6,156,393,234,%d);", glassDockAlpha)); err != nil {
		_ = p.link.command("BOXF(6,156,393,234,8);")
		p.glassOK = true
		return
	}
	// Intentionally no BOX(...) frost outline — hardware shows harsh white edges.
	p.glassOK = true
}

// showPicture switches wallpaper and rebuilds glass chrome.
func (p *panel) showPicture(id int) {
	if id < 1 || id > 6 {
		id = 1
	}
	if id == p.picture && p.glyphs["bar"].text == "bar" {
		return
	}
	p.picture = id
	p.resetLayout(true)
}

// resetLayout drops glyph/ring caches after 副屏项目 remap (Mac SerialPanel layoutChanged).
// Stale slot-based captions and PS16 leftovers otherwise leave blank or ghost labels.
func (p *panel) resetLayout(reshuffleInks bool) {
	p.glyphs = map[string]glyph{}
	p.rings = map[string]int{}
	p.ringPend = map[string]int{}
	p.ringIcons = true
	p.scroll = 0
	if reshuffleInks {
		p.prepareInks()
	}
	if p.useLayer {
		if err := p.link.command(fmt.Sprintf("BPIC(1,0,0,%d);", p.picture)); err != nil {
			_ = p.link.command(fmt.Sprintf("PIC(0,0,%d);", p.picture))
			p.useLayer = false
		}
	} else {
		_ = p.link.command(fmt.Sprintf("PIC(0,0,%d);", p.picture))
	}
	p.paintChrome()
	p.armTouch(p.gauges)
}

func (p *panel) text(s string, x, y, color, size, bg int) {
	_ = p.link.command(fmt.Sprintf("SBC(%d);", bg))
	cmd := "DS16"
	if size <= 12 {
		cmd = "DS12"
	}
	_ = p.link.command(fmt.Sprintf("%s(%d,%d,'%s',%d);", cmd, x, y, toPanel(s), color))
}

// ptext draws glyphs with transparent background via PS16 (layer 1).
func (p *panel) ptext(s string, x, y, color int) {
	_ = p.link.command(fmt.Sprintf("PS16(1,%d,%d,'%s',%d,0,0);", x, y, toPanel(s), color))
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

func (p *panel) restore(x, y, w, h int, onChrome bool) {
	if w < 1 {
		w = 1
	}
	if h < 1 {
		h = 1
	}
	x2, y2 := x+w, y+h-1
	if onChrome {
		// Glass chrome: CPIC then one ABOX veil at the same deeper frost alpha (no solid chips).
		_ = p.link.command(fmt.Sprintf("CPIC(%d,%d,%d,%d,%d,%d,%d);", x, y, p.picture, x, y, w, h))
		if p.glassOK {
			_ = p.link.command("SBC(8);")
			alpha := glassTopAlpha
			if y >= 150 {
				alpha = glassDockAlpha
			}
			if err := p.link.command(fmt.Sprintf("ABOX(1,%d,%d,%d,%d,%d);", x, y, x2, y2, alpha)); err == nil {
				return
			}
		}
		_ = p.link.command(fmt.Sprintf("BOXF(%d,%d,%d,%d,8);", x, y, x2, y2))
		return
	}
	// Ring / wallpaper captions: CPIC only — never ABOX in the gauge zone (pixel loss).
	if err := p.link.command(fmt.Sprintf("CPIC(%d,%d,%d,%d,%d,%d,%d);", x, y, p.picture, x, y, w, h)); err == nil {
		return
	}
	_ = p.link.command(fmt.Sprintf("BOXF(%d,%d,%d,%d,9);", x, y, x2, y2))
}

func (p *panel) put(id, value string, x, y, maxW, color, size, bg int, glass bool) {
	shown := fit(value, maxW, size)
	// Fixed pad width reduces layout jitter / partial restores when values change length.
	fieldW := maxW
	if fieldW < 1 {
		fieldW = 1
	}
	w := width(shown, size)
	if w < 1 {
		w = 1
	}
	next := glyph{x, y, fieldW, size, shown, bg, color, glass}
	if prev, ok := p.glyphs[id]; ok && prev == next {
		return
	}
	if prev, ok := p.glyphs[id]; ok {
		cw := max(prev.w, fieldW)
		p.restore(prev.x, prev.y, cw, prev.h, prev.glass)
	}
	if shown != "" {
		// Glass chrome: PS16 on layer 1. Ring-zone captions (bg 9) must use DS12 on the
		// same plane as ICON — PS16 sits under ICON/BPIC and vanishes after metric remap.
		if p.useLayer && glass && p.glassOK {
			p.ptext(shown, x, y, color)
		} else {
			p.text(shown, x, y, color, size, bg)
		}
	}
	p.glyphs[id] = next
}

const ringMaxSteps = 60

func ringDotPos(cx, cy, radius, stroke, n int) (int, int) {
	mid := float64(radius) - float64(stroke)/2
	ang := -math.Pi/2 + (float64(n)+0.5)*(2*math.Pi/float64(ringMaxSteps))
	x := int(math.Round(float64(cx) + mid*math.Cos(ang)))
	y := int(math.Round(float64(cy) + mid*math.Sin(ang)))
	return x, y
}

// showRingIcon blits one antialiased cell from the wallpaper's ring sheet (pic 7–12).
// Sheet layout: index = row*ringFrames + frame; arc only (live percent is painted separately).
// Cache key includes hole X so a metric that moves after layout change is redrawn.
// Keep retrying on miss (Mac SerialPanel); do not permanently disable ICON.
func (p *panel) showRingIcon(key string, row, cx, cy int, percent float64) bool {
	if percent < 0 {
		percent = 0
	}
	if percent > 100 {
		percent = 100
	}
	frame := int(math.Round(percent / 100 * float64(ringFrames-1)))
	if frame < 0 {
		frame = 0
	}
	if frame > ringFrames-1 {
		frame = ringFrames - 1
	}
	cacheKey := fmt.Sprintf("%s@%d", key, cx)
	if prev, ok := p.rings[cacheKey]; ok && prev == frame {
		delete(p.ringPend, cacheKey)
		return true
	}
	// EMA noise often flips adjacent frames every tick; require the same new
	// frame twice before paying for an ICON + hub restore on the serial link.
	if _, ok := p.rings[cacheKey]; ok {
		if pend, seeing := p.ringPend[cacheKey]; !(seeing && pend == frame) {
			p.ringPend[cacheKey] = frame
			return true
		}
	}
	origin := ringCell / 2
	index := row*ringFrames + frame
	pic := 6 + p.picture
	cmd := fmt.Sprintf("ICON(%d,%d,%d,%d,%d,%d);", cx-origin, cy-origin, pic, ringFrames, ringIconRows, index)
	if err := p.link.command(cmd); err != nil {
		delete(p.rings, cacheKey)
		delete(p.ringPend, cacheKey)
		return false
	}
	p.rings[cacheKey] = frame
	delete(p.ringPend, cacheKey)
	p.ringIcons = true
	// Force hub label redraw — ICON cells may still carry baked 0/12/25… text from
	// older flash images; paintRingPercent clears that with CIRF + DS12.
	delete(p.glyphs, key+"v")
	return true
}

// paintRingPercent draws the exact sample % on the ICON hub (same plane as ICON).
// PS16/PS12 on layer 1 sits under the ICON blit after BPIC, so digits never appear;
// clear a solid hub with CIRF then DS12 like the old vector-ring label path.
func (p *panel) paintRingPercent(key string, cx, cy int, value string, color int) {
	id := key + "v"
	const hubR = 18
	ty := cy - 6
	tx := cx - width(value, 12)/2
	ink := color
	if ink < 20 {
		ink = 1
	}
	w := width(value, 12)
	if w < 24 {
		w = 24
	}
	next := glyph{tx, ty, w, 12, value, 8, ink, false}
	if prev, ok := p.glyphs[id]; ok && prev == next {
		return
	}
	_ = p.link.command(fmt.Sprintf("CIRF(%d,%d,%d,8);", cx, cy, hubR))
	if value != "" {
		p.text(value, tx, ty, ink, 12, 8)
	}
	p.glyphs[id] = next
}

// paintOpaqueRing fills track + hub as solid discs — CIRF emergency fallback only.
func (p *panel) paintOpaqueRing(cx, cy, radius, stroke int) {
	_ = p.link.command(fmt.Sprintf("CIRF(%d,%d,%d,11);", cx, cy, radius))
	inner := radius - stroke
	if inner > 6 {
		_ = p.link.command(fmt.Sprintf("CIRF(%d,%d,%d,8);", cx, cy, inner))
	}
}

// ring CIRF fallback: opaque track/hub/progress dots when ICON sheets are missing from flash.
func (p *panel) ring(id string, cx, cy, radius int, percent float64, color int, label, value string) {
	if percent < 0 {
		percent = 0
	}
	if percent > 100 {
		percent = 100
	}
	stroke := 6
	inner := radius - stroke
	steps := int(math.Round(percent / 100 * ringMaxSteps))
	if percent >= 1 && steps < 1 {
		steps = 1
	}
	if steps > ringMaxSteps {
		steps = ringMaxSteps
	}

	prev, had := p.rings[id]
	if !had {
		// Opaque body first (cover wallpaper completely), then progress dots.
		p.paintOpaqueRing(cx, cy, radius, stroke)
		for n := 0; n < steps; n++ {
			x, y := ringDotPos(cx, cy, radius, stroke, n)
			_ = p.link.command(fmt.Sprintf("CIRF(%d,%d,3,%d);", x, y, color))
		}
		if inner > 6 {
			_ = p.link.command(fmt.Sprintf("CIRF(%d,%d,%d,8);", cx, cy, inner))
		}
		p.rings[id] = steps
		delete(p.glyphs, id+"v")
	} else if steps > prev {
		for n := prev; n < steps; n++ {
			x, y := ringDotPos(cx, cy, radius, stroke, n)
			_ = p.link.command(fmt.Sprintf("CIRF(%d,%d,3,%d);", x, y, color))
		}
		p.rings[id] = steps
	} else if steps < prev {
		// Erase excess dots with opaque track color — no full-circle wipe flash.
		for n := steps; n < prev; n++ {
			x, y := ringDotPos(cx, cy, radius, stroke, n)
			_ = p.link.command(fmt.Sprintf("CIRF(%d,%d,3,11);", x, y))
		}
		for n := 0; n < steps; n++ {
			x, y := ringDotPos(cx, cy, radius, stroke, n)
			_ = p.link.command(fmt.Sprintf("CIRF(%d,%d,3,%d);", x, y, color))
		}
		if inner > 6 {
			_ = p.link.command(fmt.Sprintf("CIRF(%d,%d,%d,8);", cx, cy, inner))
		}
		p.rings[id] = steps
		delete(p.glyphs, id+"v")
	}

	valueColor := color
	if inner > 6 {
		if g, ok := p.glyphs[id+"v"]; !ok || g.text != value || g.color != valueColor {
			_ = p.link.command(fmt.Sprintf("CIRF(%d,%d,%d,8);", cx, cy, inner))
			tx := cx - width(value, 12)/2
			// Hub already solid color 8 — DS with matching SBC (no outline dots).
			p.text(value, tx, cy-6, valueColor, 12, 8)
			p.glyphs[id+"v"] = glyph{tx, cy - 6, width(value, 12), 12, value, 8, valueColor, false}
		}
	}
	_ = label
}

func (p *panel) marquee(value string, x, y, maxW, color, size, bg int) {
	if maxW <= 16 {
		return
	}
	source := value
	if source == "" {
		source = " "
	}
	// Fits without scrolling — use cached put (no per-tick CPIC/ABOX flood).
	if width(source, size) <= maxW {
		p.put("hw", source, x, y, maxW, color, size, bg, true)
		return
	}
	source += "    "
	runes := []rune(source)
	if len(runes) == 0 {
		return
	}
	p.scroll = (p.scroll + 1) % len(runes)
	shown := ""
	used := 0
	index := p.scroll
	for used < maxW {
		ch := string(runes[index%len(runes)])
		dw := width(ch, size)
		if used+dw > maxW {
			break
		}
		shown += ch
		used += dw
		index++
		if index-p.scroll > len(runes) {
			break
		}
	}
	// Marquee on deeper frost: restore glass veil, then PS16 (no solid strip).
	p.restore(x, y, maxW, size, true)
	if shown == "" {
		return
	}
	if p.useLayer && p.glassOK {
		p.ptext(shown, x, y, color)
	} else {
		p.text(shown, x, y, color, size, bg)
	}
}

func (p *panel) draw(s sample, gauges, texts []string) {
	if _, ok := p.glyphs["bar"]; !ok {
		p.paintChrome()
		p.glyphs["bar"] = glyph{w: 400, h: 34, text: "bar", bg: 8, glass: true}
		p.glyphs["dock"] = glyph{w: 388, h: 78, text: "dock", bg: 8, glass: true}
	}

	if len(p.inks) == 0 {
		p.prepareInks()
	}

	// Top bar: host | scrolling hardware | HDMI  (Mac SerialPanel layout)
	host := s.host
	hdmi := "HDMI"
	hdmiW := width(hdmi, 16)
	if hdmiW < 40 {
		hdmiW = 40
	}
	hdmiX := 390 - hdmiW
	p.put("host", host, 8, 8, 150, p.ink("host", false), 16, 8, true)
	hostW := 0
	if host != "" {
		hostW = width(fit(host, 150, 16), 16)
	}
	marqueeX := 8 + hostW + 12
	marqueeW := hdmiX - marqueeX - 12
	if marqueeW > 16 {
		p.marquee(s.hardware, marqueeX, 10, marqueeW, p.ink("host", true), 12, 8)
	}
	p.put("hdmi", hdmi, hdmiX, 8, hdmiW+4, p.ink("hdmi", false), 16, 8, true)

	ringAccents := []int{3, 4, 5, 6, 7}
	centers := gaugeCenters(len(gauges))
	const radius = 32
	const cy = 88
	// Prefer flashed ICON sheets (pic 7–12). Row must match the hole X used when
	// cropping sheets — not the metric name — so 副屏项目 remaps stay aligned.
	for i := 0; i < len(centers) && i < len(gauges); i++ {
		key := gauges[i]
		cx := centers[i]
		iconRow := -1
		for r, sx := range ringSlotXs {
			if sx == cx {
				iconRow = r
				break
			}
		}
		if iconRow < 0 {
			continue
		}
		pct, label := valueOf(key, s)
		valueInk := p.ink(key, false)
		if !p.showRingIcon(key, iconRow, cx, cy, pct) {
			// Emergency only: flash may lack pic 7–12. Mac keeps retrying ICON and
			// skips CIRF; Windows keeps a one-frame CIRF so the panel is not blank.
			arc := ringAccents[i%len(ringAccents)]
			if c := valueInk; c >= 20 {
				arc = c
			}
			p.ring("g"+itoa(i), cx, cy, radius, pct, arc, titleOf(key), label)
		}
		// Always DS12 hub % after ICON (or on top of emergency ring label refresh).
		p.paintRingPercent(key, cx, cy, label, valueInk)
		capY := cy + radius + 4
		// Keyed by metric (Mac cap-{key}) so a remap redraws instead of caching a blank.
		title := titleOf(key)
		p.put("cap-"+key, title, cx-width(title, 12)/2, capY, 48, p.ink(key, true), 12, 9, false)
	}

	// Bottom dock texts sit on liquid-glass chrome (PS16 when glassOK).
	columns := []int{14, 206}
	row := 0
	for _, key := range texts {
		x := columns[row%2]
		y := 164 + (row/2)*22
		if y > 220 {
			break
		}
		p.put("l"+key, titleOf(key), x, y, 70, p.ink(key, true), 12, 8, true)
		p.put("v"+key, textOf(key, s), x+72, y, 110, p.ink(key, false), 12, 8, true)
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
