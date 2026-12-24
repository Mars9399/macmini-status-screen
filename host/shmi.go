package main

import "strings"

func shmiSafe(s string) string {
	s = strings.ReplaceAll(s, "\"", "")
	s = strings.ReplaceAll(s, "\r", " ")
	s = strings.ReplaceAll(s, "\n", " ")
	return strings.TrimSpace(s)
}

func shmiLine(key, val string) string {
	return `$"` + key + `"="` + shmiSafe(val) + `";` + "\r\n"
}

func (p *panel) shmiSet(key, val string) {
	if p.link.port == nil {
		return
	}
	_ = p.link.port.write([]byte(shmiLine(key, val)))
}

func (p *panel) setupSHMI(cfg config) {
	for i, key := range cfg.Gauges {
		if i >= 5 {
			break
		}
		p.shmiSet("g"+itoa(i+1), key)
	}
	p.sendWallSHMI(cfg.Wallpaper)
}

func (p *panel) sendWallSHMI(id int) {
	if id < 1 || id > 6 {
		id = 1
	}
	p.picture = id
	p.shmiSet("wall", itoa(id))
}

func (p *panel) pushSHMI(s sample) {
	p.shmiSet("host", s.host)
	p.shmiSet("cpu", formatPct(s.cpu))
	p.shmiSet("gpu", formatPct(s.gpu))
	p.shmiSet("memory", formatPct(s.memory))
	p.shmiSet("disk", formatPct(s.disk))
	p.shmiSet("net", formatPct(s.netPct))
	p.shmiSet("swap", formatPct(s.swap))
	if s.batText == "无" {
		p.shmiSet("battery", toPanel("无"))
	} else {
		p.shmiSet("battery", formatPct(s.battery))
	}
	p.shmiSet("uptime", s.uptime)
	p.shmiSet("pressure", toPanel(s.pressure))
	p.shmiSet("diskIO", s.ioText)
	p.shmiSet("load", s.loadText)
	p.shmiSet("ip", s.ip)
	p.shmiSet("top", s.topText)
}
