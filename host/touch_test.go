package main

import "testing"

func TestParseTouchReports(t *testing.T) {
	ev, rest := parseTouchReports("OK[BN:4]\r\n[TP:192,167]junk")
	if rest != "OK\r\njunk" {
		t.Fatalf("rest=%q", rest)
	}
	if len(ev) != 2 {
		t.Fatalf("events=%d", len(ev))
	}
	if ev[0].Kind != "BN" || ev[0].N != 4 {
		t.Fatalf("bn=%+v", ev[0])
	}
	if ev[1].Kind != "TP" || ev[1].X != 192 || ev[1].Y != 167 {
		t.Fatalf("tp=%+v", ev[1])
	}
}

func TestHotspotSizeLimit(t *testing.T) {
	for _, z := range touchHotspots([]string{"cpu", "gpu", "memory", "disk", "net"}) {
		if z[3]-z[1] >= 255 || z[4]-z[2] >= 255 {
			t.Fatalf("hotspot too big: %v", z)
		}
		if z[1] < 0 || z[2] < 0 || z[3] > 399 || z[4] > 239 {
			t.Fatalf("hotspot out of 400x240: %v", z)
		}
	}
}

func TestCycleGaugeSlotSkipsUsed(t *testing.T) {
	got := cycleGaugeSlot([]string{"cpu", "gpu", "memory"}, 0)
	if got[0] == "cpu" || got[0] == "gpu" || got[0] == "memory" {
		t.Fatalf("expected unused metric, got %v", got)
	}
}
