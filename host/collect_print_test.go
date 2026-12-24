package main

import (
	"fmt"
	"testing"
	"time"
)

func TestCollectPrintLive(t *testing.T) {
	_ = collect()
	time.Sleep(400 * time.Millisecond)
	s := collect()
	bat := formatPct(s.battery)
	if s.batText == "无" {
		bat = "无"
	}
	fmt.Printf("LIVE host=%s\nLIVE cpu=%s\nLIVE gpu=%s\nLIVE mem=%s\nLIVE disk=%s\nLIVE bat=%s\nLIVE up=%s\nLIVE io=%s\nLIVE load=%s\nLIVE ip=%s\nLIVE top=%s\nLIVE pressure=%s\n",
		s.host, formatPct(s.cpu), formatPct(s.gpu), formatPct(s.memory), formatPct(s.disk),
		bat, s.uptime, s.ioText, s.loadText, s.ip, s.topText, s.pressure)
	if s.ioText == "0/0" {
		t.Fatalf("disk IO still hardcoded: %s", s.ioText)
	}
	if s.topText == "" {
		t.Fatal("top process still empty")
	}
}
