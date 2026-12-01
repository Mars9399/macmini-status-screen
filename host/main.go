package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"strings"
	"time"
)

type config struct {
	Port      string   `json:"port"`
	Wallpaper int      `json:"wallpaper"`
	Gauges    []string `json:"gauges"`
	Texts     []string `json:"texts"`
	Interval  int      `json:"interval"`
}

func main() {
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
	view.setup()
	interval := time.Duration(cfg.Interval) * time.Millisecond
	if interval < 500*time.Millisecond {
		interval = time.Second
	}
	for {
		view.draw(collect(), cfg.Gauges, cfg.Texts)
		time.Sleep(interval)
	}
}

func loadConfig(path string) config {
	cfg := config{
		Port:      defaultPort(),
		Wallpaper: 1,
		Gauges:    []string{"cpu", "gpu", "memory", "disk", "net"},
		Texts:     []string{"load", "uptime", "ip", "swap"},
		Interval:  1000,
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
