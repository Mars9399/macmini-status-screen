package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"math/rand"
	"os"
	"strings"
	"time"
)

type config struct {
	Port             string   `json:"port"`
	Protocol         string   `json:"protocol"`
	Wallpaper        int      `json:"wallpaper"`
	WallpaperAuto    bool     `json:"wallpaper_auto"`
	WallpaperRandom  bool     `json:"wallpaper_random"`
	WallpaperSeconds int      `json:"wallpaper_seconds"`
	Gauges           []string `json:"gauges"`
	Texts            []string `json:"texts"`
	Interval         int      `json:"interval"`
}

func (c config) shmi() bool {
	return strings.EqualFold(strings.TrimSpace(c.Protocol), "shmi")
}

func main() {
	exitIfEngineAlreadyRunning()
	path := flag.String("config", "config.json", "配置文件")
	flag.Parse()
	cfg := loadConfig(*path)
	cfg.Gauges, cfg.Texts = limitGauges(cfg.Gauges, cfg.Texts)
	serial, err := openPort(cfg.Port)
	if err != nil {
		fmt.Fprintf(os.Stderr, "串口 %s 打不开: %v\n", cfg.Port, err)
		os.Exit(1)
	}
	defer serial.close()
	view := newPanel(serial, cfg.Wallpaper)
	view.gauges = append([]string{}, cfg.Gauges...)
	if cfg.shmi() {
		view.setupSHMI(cfg)
	} else {
		view.setup()
	}
	interval := time.Duration(cfg.Interval) * time.Millisecond
	if interval < 500*time.Millisecond {
		interval = time.Second
	}
	wallEvery := time.Duration(cfg.WallpaperSeconds) * time.Second
	if wallEvery < 5*time.Second {
		wallEvery = 60 * time.Second
	}
	nextWall := time.Now().Add(wallEvery)
	rng := rand.New(rand.NewSource(time.Now().UnixNano()))
	for {
		// Hot-reload wallpaper + gauge/text layout from config so GUI can update without full restart.
		externalWall := false
		if latest := peekWallpaper(*path); latest != nil {
			cfg.WallpaperRandom = latest.WallpaperRandom
			if latest.WallpaperSeconds >= 5 {
				cfg.WallpaperSeconds = latest.WallpaperSeconds
				wallEvery = time.Duration(cfg.WallpaperSeconds) * time.Second
			}
			if latest.Wallpaper >= 1 && latest.Wallpaper <= 6 && latest.Wallpaper != cfg.Wallpaper {
				cfg.Wallpaper = latest.Wallpaper
				if cfg.shmi() {
					view.sendWallSHMI(cfg.Wallpaper)
				} else {
					view.showPicture(cfg.Wallpaper)
				}
				nextWall = time.Now().Add(wallEvery)
				externalWall = true
			}
			cfg.WallpaperAuto = latest.WallpaperAuto
			newGauges, newTexts := limitGauges(latest.Gauges, latest.Texts)
			if !sameStrings(newGauges, cfg.Gauges) || !sameStrings(newTexts, cfg.Texts) {
				cfg.Gauges, cfg.Texts = newGauges, newTexts
				view.gauges = append([]string{}, cfg.Gauges...)
				if cfg.shmi() {
					view.setupSHMI(cfg)
				} else {
					// Match Mac layoutChanged: wipe caches + repaint wallpaper so captions remap.
					view.resetLayout(true)
				}
			}
		}
		if !cfg.shmi() && handleTouch(view, *path, &cfg) {
			view.gauges = append([]string{}, cfg.Gauges...)
		}
		// Headless auto-rotate when GUI is not driving the change this tick.
		if !externalWall && cfg.WallpaperAuto && time.Now().After(nextWall) {
			cfg.Wallpaper = nextWallpaper(cfg.Wallpaper, cfg.WallpaperRandom, rng)
			if cfg.shmi() {
				view.sendWallSHMI(cfg.Wallpaper)
			} else {
				view.showPicture(cfg.Wallpaper)
			}
			nextWall = time.Now().Add(wallEvery)
			// Persist so GUI mirror can follow if it reloads prefs later.
			persistState(*path, cfg)
		}
		if cfg.shmi() {
			view.pushSHMI(collect())
		} else {
			view.draw(collect(), cfg.Gauges, cfg.Texts)
		}
		deadline := time.Now().Add(interval)
		for time.Now().Before(deadline) {
			if !cfg.shmi() && handleTouch(view, *path, &cfg) {
				view.gauges = append([]string{}, cfg.Gauges...)
				view.draw(collect(), cfg.Gauges, cfg.Texts)
			}
			remain := time.Until(deadline)
			if remain > 80*time.Millisecond {
				remain = 80 * time.Millisecond
			}
			if remain > 0 {
				time.Sleep(remain)
			}
		}
	}
}

func nextWallpaper(current int, random bool, rng *rand.Rand) int {
	if random {
		for i := 0; i < 8; i++ {
			n := rng.Intn(6) + 1
			if n != current {
				return n
			}
		}
		return current%6 + 1
	}
	if current < 1 || current >= 6 {
		return 1
	}
	return current + 1
}

func peekWallpaper(path string) *config {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil
	}
	var cfg config
	if json.Unmarshal(data, &cfg) != nil {
		return nil
	}
	return &cfg
}

func persistWallpaper(path string, wallpaper int) {
	data, err := os.ReadFile(path)
	if err != nil {
		return
	}
	var raw map[string]any
	if json.Unmarshal(data, &raw) != nil {
		return
	}
	raw["wallpaper"] = wallpaper
	out, err := json.MarshalIndent(raw, "", "  ")
	if err != nil {
		return
	}
	_ = os.WriteFile(path, out, 0644)
}

func persistState(path string, cfg config) {
	data, err := os.ReadFile(path)
	raw := map[string]any{}
	if err == nil {
		_ = json.Unmarshal(data, &raw)
	}
	raw["wallpaper"] = cfg.Wallpaper
	raw["wallpaper_auto"] = cfg.WallpaperAuto
	raw["wallpaper_random"] = cfg.WallpaperRandom
	raw["wallpaper_seconds"] = cfg.WallpaperSeconds
	raw["gauges"] = cfg.Gauges
	raw["texts"] = cfg.Texts
	if cfg.Port != "" {
		raw["port"] = cfg.Port
	}
	out, err := json.MarshalIndent(raw, "", "  ")
	if err != nil {
		return
	}
	_ = os.WriteFile(path, out, 0644)
}

func textsWithout(texts []string, drop string) []string {
	out := make([]string, 0, len(texts))
	for _, t := range texts {
		if t != drop {
			out = append(out, t)
		}
	}
	return out
}

func handleTouch(view *panel, path string, cfg *config) bool {
	changed := false
	for _, ev := range view.takeEvents() {
		kind := ""
		slot := 0
		switch ev.Kind {
		case "BN":
			switch ev.N {
			case 1, 2, 3, 4, 5:
				kind, slot = "gauge", ev.N-1
			case 6:
				kind = "wall-"
			case 7, 9, 0, 32:
				kind = "wall+"
			case 8:
				kind = "auto"
			}
		case "TP":
			kind, slot = actionFromXY(ev.X, ev.Y, cfg.Gauges)
		}
		switch kind {
		case "wall-":
			cfg.Wallpaper = prevWallpaper(cfg.Wallpaper)
			view.showPicture(cfg.Wallpaper)
			changed = true
		case "wall+":
			cfg.Wallpaper = nextWallpaperSeq(cfg.Wallpaper)
			view.showPicture(cfg.Wallpaper)
			changed = true
		case "auto":
			cfg.WallpaperAuto = !cfg.WallpaperAuto
			changed = true
		case "gauge":
			if slot >= 0 && slot < len(cfg.Gauges) {
				old := cfg.Gauges[slot]
				cfg.Gauges = cycleGaugeSlot(cfg.Gauges, slot)
				neu := cfg.Gauges[slot]
				cfg.Texts = textsWithout(cfg.Texts, neu)
				if old != neu && !contains(cfg.Texts, old) {
					cfg.Texts = append(cfg.Texts, old)
				}
				cfg.Gauges, cfg.Texts = limitGauges(cfg.Gauges, cfg.Texts)
				view.gauges = append([]string{}, cfg.Gauges...)
				view.resetLayout(true)
				changed = true
			}
		}
	}
	if changed {
		persistState(path, *cfg)
	}
	return changed
}

func loadConfig(path string) config {
	cfg := config{
		Port:             defaultPort(),
		Wallpaper:        1,
		WallpaperAuto:    false,
		WallpaperRandom:  true,
		WallpaperSeconds: 60,
		Gauges:           []string{"cpu", "gpu", "memory", "disk", "net"},
		Texts:            []string{"load", "uptime", "ip", "swap"},
		Interval:         1000,
	}
	data, err := os.ReadFile(path)
	if err != nil {
		return cfg
	}
	_ = json.Unmarshal(data, &cfg)
	if cfg.Port == "" {
		cfg.Port = defaultPort()
	}
	if cfg.Wallpaper < 1 || cfg.Wallpaper > 6 {
		cfg.Wallpaper = 1
	}
	if cfg.WallpaperSeconds < 5 {
		cfg.WallpaperSeconds = 60
	}
	if len(cfg.Gauges) == 0 {
		cfg.Gauges = []string{"cpu", "gpu", "memory", "disk", "net"}
	}
	return cfg
}

func limitGauges(gauges, texts []string) ([]string, []string) {
	seen := map[string]bool{}
	var kept []string
	var overflow []string
	for _, key := range gauges {
		key = strings.TrimSpace(key)
		if key == "" || seen[key] || !canGauge(key) {
			continue
		}
		seen[key] = true
		if len(kept) < 5 {
			kept = append(kept, key)
		} else {
			overflow = append(overflow, key)
		}
	}
	if len(kept) == 0 {
		kept = []string{"cpu", "gpu", "memory", "disk", "net"}
	}
	for _, key := range overflow {
		texts = append(texts, key)
	}
	var rest []string
	used := map[string]bool{}
	for _, key := range texts {
		key = strings.TrimSpace(key)
		if key == "" || used[key] || seen[key] && !contains(overflow, key) {
			continue
		}
		if contains(kept, key) {
			continue
		}
		used[key] = true
		rest = append(rest, key)
	}
	return kept, rest
}

func canGauge(key string) bool {
	switch key {
	case "cpu", "gpu", "memory", "disk", "net", "swap", "battery":
		return true
	default:
		return false
	}
}

func contains(list []string, key string) bool {
	for _, item := range list {
		if item == key {
			return true
		}
	}
	return false
}

func sameStrings(a, b []string) bool {
	if len(a) != len(b) {
		return false
	}
	for i := range a {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}
