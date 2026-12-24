use crate::engine::{list_ports, resolve_port, set_prevent_sleep, Engine};
use crate::paths::AppPaths;
use crate::prefs::{Prefs, ShowAs, METRICS, WALLPAPERS};
use crate::sample::{Sample, SampleNeed, Sampler};
#[cfg(windows)]
use crate::tray::{TrayAction, TrayController};
use eframe::egui::{self, Color32, Pos2, Rect, Rounding, Sense, Stroke, Vec2};
use egui::epaint::{CircleShape, PathShape, RectShape};
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

const PANEL_W: f32 = 400.0;
const PANEL_H: f32 = 240.0;
const SCALE: f32 = 2.0;
const GAUGE_CENTERS: [f32; 5] = [52.0, 126.0, 200.0, 274.0, 348.0];
const RING_CELL: f32 = 68.0;
const RING_FRAMES: usize = 9;
const RING_ROWS: usize = 5;
const CHROME_SOLID: Color32 = Color32::from_rgb(28, 34, 42);
/// Deeper liquid-glass veil (matches panel ABOX ~18–20) — no white stroke, no text chips.
fn glass_fill() -> Color32 {
    Color32::from_rgba_unmultiplied(28, 34, 42, 210)
}
const TRACK: Color32 = Color32::from_rgb(42, 52, 63);

/// Mac SerialPanel bright inks — readable random colors on dark glass.
const BRIGHT: [(u8, u8, u8); 12] = [
    (255, 99, 132),
    (255, 159, 64),
    (255, 205, 86),
    (120, 220, 140),
    (80, 200, 220),
    (90, 150, 255),
    (180, 120, 255),
    (255, 130, 200),
    (255, 180, 120),
    (160, 255, 190),
    (255, 230, 140),
    (140, 190, 255),
];

const INK_KEYS: &[&str] = &[
    "host", "hdmi", "cpu", "gpu", "memory", "disk", "net", "swap", "battery", "model", "uptime",
    "pressure", "diskIO", "load", "ip", "top", "cores",
];

pub struct MacStatusApp {
    prefs_path: PathBuf,
    prefs: Prefs,
    draft: Prefs,
    sample: Sample,
    sampler: Sampler,
    engine: Engine,
    display_on: bool,
    /// Last failure enabling 副屏开 (missing engine / serial / spawn).
    panel_status: Option<String>,
    show_settings: bool,
    ports: Vec<String>,
    wallpaper_tex: Option<egui::TextureHandle>,
    /// Ring ICON sheet for current wallpaper (pic/rings/{6+wallpaper}.png).
    ring_sheet_tex: Option<egui::TextureHandle>,
    wallpaper_loaded: u8,
    last_tick: Instant,
    last_wall: Instant,
    pic_dir: PathBuf,
    /// key -> (label_color, value_color)
    inks: HashMap<String, (Color32, Color32)>,
    marquee_scroll: usize,
    /// Windows notification-area controller (minimize / close → tray).
    #[cfg(windows)]
    tray: Option<TrayController>,
    /// Slow UI wake thread flag — true while HWND is tray-hidden (near-idle).
    tray_idle: Arc<AtomicBool>,
}

impl MacStatusApp {
    pub fn new(cc: &eframe::CreationContext<'_>, paths: AppPaths) -> Self {
        install_cjk_fonts(&cc.egui_ctx);
        let prefs_path = paths.prefs_path();
        let mut prefs = Prefs::load(&prefs_path);
        let ports = list_ports();
        let resolved = resolve_port(&prefs.port, &ports);
        if resolved != prefs.port {
            prefs.port = resolved;
            prefs.save(&prefs_path);
        }
        set_prevent_sleep(prefs.prevent_sleep);
        let engine_missing = !paths.engine_exe.exists();
        let tray_idle = Arc::new(AtomicBool::new(false));
        // Wake egui from a sleeper thread — do NOT call request_repaint_after every
        // update() on Windows (historically re-entered the redraw path and burned a core).
        {
            let ctx = cc.egui_ctx.clone();
            let idle = Arc::clone(&tray_idle);
            let _ = thread::Builder::new()
                .name("ui-wake".into())
                .spawn(move || loop {
                    let secs = if idle.load(Ordering::Relaxed) { 30 } else { 1 };
                    thread::sleep(Duration::from_secs(secs));
                    ctx.request_repaint();
                });
        }
        let mut app = Self {
            pic_dir: paths.pic_dir.clone(),
            engine: Engine::new(&paths),
            prefs_path,
            draft: prefs.clone(),
            prefs,
            sample: Sample::default(),
            sampler: Sampler::new(),
            display_on: false,
            panel_status: if engine_missing {
                Some(format!(
                    "引擎缺失: {}\n请拷贝完整的 dist\\windows-build（需含 usart-status.exe）。",
                    paths.engine_exe.display()
                ))
            } else {
                None
            },
            show_settings: false,
            ports,
            wallpaper_tex: None,
            ring_sheet_tex: None,
            wallpaper_loaded: 0,
            last_tick: Instant::now() - Duration::from_secs(2),
            last_wall: Instant::now(),
            inks: HashMap::new(),
            marquee_scroll: 0,
            #[cfg(windows)]
            tray: TrayController::try_new(cc, cc.egui_ctx.clone()),
            tray_idle,
        };
        app.reshuffle_inks();
        app.ensure_wallpaper(&cc.egui_ctx);
        let need = app.sample_need();
        app.sample = app.sampler.tick(need);
        app
    }

    fn sample_need(&self) -> SampleNeed {
        SampleNeed {
            top: self.prefs.style("top") != ShowAs::Off,
            gpu: self.prefs.style("gpu") != ShowAs::Off,
        }
    }

    fn reshuffle_inks(&mut self) {
        let mut order: Vec<usize> = (0..BRIGHT.len()).collect();
        // Fisher–Yates with time seed
        let mut seed = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos() as u64)
            .unwrap_or(1);
        for i in (1..order.len()).rev() {
            seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1);
            let j = (seed as usize) % (i + 1);
            order.swap(i, j);
        }
        self.inks.clear();
        for (i, key) in INK_KEYS.iter().enumerate() {
            let a = BRIGHT[order[i % order.len()]];
            let b = BRIGHT[order[(i + 3) % order.len()]];
            let b = if a == b {
                BRIGHT[order[(i + 5) % order.len()]]
            } else {
                b
            };
            self.inks.insert(
                (*key).to_string(),
                (
                    Color32::from_rgb(a.0, a.1, a.2),
                    Color32::from_rgb(b.0, b.1, b.2),
                ),
            );
        }
    }

    fn ink(&self, key: &str, label: bool) -> Color32 {
        match self.inks.get(key) {
            Some((l, v)) => {
                if label {
                    *l
                } else {
                    *v
                }
            }
            None => {
                if label {
                    Color32::from_rgb(160, 170, 184)
                } else {
                    Color32::from_rgb(232, 236, 240)
                }
            }
        }
    }

    /// Mirror panel-side touch: engine writes wallpaper/gauges into gui-config.json.
    fn follow_engine_touch(&mut self) {
        if !self.display_on || self.show_settings {
            return;
        }
        let Some(dir) = self.prefs_path.parent() else {
            return;
        };
        let path = dir.join("gui-config.json");
        let Ok(raw) = std::fs::read_to_string(&path) else {
            return;
        };
        let Ok(v) = serde_json::from_str::<serde_json::Value>(&raw) else {
            return;
        };
        let mut dirty = false;
        if let Some(w) = v.get("wallpaper").and_then(|x| x.as_u64()) {
            let w = w as u8;
            if (1..=6).contains(&w) && w != self.prefs.wallpaper {
                self.prefs.wallpaper = w;
                self.draft.wallpaper = w;
                self.wallpaper_loaded = 0;
                dirty = true;
            }
        }
        if let Some(auto) = v.get("wallpaper_auto").and_then(|x| x.as_bool()) {
            if auto != self.prefs.wallpaper_auto {
                self.prefs.wallpaper_auto = auto;
                self.draft.wallpaper_auto = auto;
                dirty = true;
            }
        }
        if let Some(arr) = v.get("gauges").and_then(|x| x.as_array()) {
            let gauges: Vec<String> = arr
                .iter()
                .filter_map(|x| x.as_str().map(|s| s.to_string()))
                .collect();
            let (cur, _) = self.prefs.gauges_and_texts();
            let cur_s: Vec<String> = cur.iter().map(|s| s.to_string()).collect();
            if !gauges.is_empty() && gauges != cur_s {
                for m in METRICS {
                    if gauges.iter().any(|g| g == m.key) {
                        self.prefs.mode.insert(m.key.to_string(), ShowAs::Gauge);
                    } else if self.prefs.style(m.key) == ShowAs::Gauge {
                        self.prefs.mode.insert(m.key.to_string(), ShowAs::Text);
                    }
                }
                self.draft = self.prefs.clone();
                dirty = true;
            }
        }
        if dirty {
            self.prefs.save(&self.prefs_path);
            self.reshuffle_inks();
        }
    }

    fn apply_preview_touch(&mut self, px: f32, py: f32) {
        let x = px as i32;
        let y = py as i32;
        let (gauges, _) = self.prefs.gauges_and_texts();
        let centers = gauge_centers(gauges.len());
        if y <= 35 {
            if x < 200 {
                self.prefs.wallpaper = if self.prefs.wallpaper <= 1 {
                    6
                } else {
                    self.prefs.wallpaper - 1
                };
            } else {
                self.prefs.wallpaper = self.prefs.wallpaper % 6 + 1;
            }
        } else if y >= 156 {
            if x < 200 {
                self.prefs.wallpaper_auto = !self.prefs.wallpaper_auto;
            } else {
                self.prefs.wallpaper = self.prefs.wallpaper % 6 + 1;
            }
        } else {
            let mut hit = None;
            for (i, cx) in centers.iter().enumerate() {
                if (x as f32) >= cx - 36.0
                    && (x as f32) <= cx + 36.0
                    && y >= 52
                    && y <= 140
                {
                    hit = Some(i);
                    break;
                }
            }
            if let Some(slot) = hit {
                self.cycle_preview_gauge(slot);
            } else {
                self.prefs.wallpaper = self.prefs.wallpaper % 6 + 1;
            }
        }
        self.draft = self.prefs.clone();
        self.wallpaper_loaded = 0;
        self.prefs.save(&self.prefs_path);
        if self.display_on {
            self.engine.write_config(&self.prefs);
        }
        self.reshuffle_inks();
    }

    fn cycle_preview_gauge(&mut self, slot: usize) {
        const POOL: [&str; 7] = ["cpu", "gpu", "memory", "disk", "net", "swap", "battery"];
        let (gauges, _) = self.prefs.gauges_and_texts();
        if slot >= gauges.len() {
            return;
        }
        let cur = gauges[slot];
        let start = POOL.iter().position(|k| *k == cur).unwrap_or(0);
        let mut next = cur;
        for step in 1..=POOL.len() {
            let cand = POOL[(start + step) % POOL.len()];
            if !gauges.iter().enumerate().any(|(i, g)| i != slot && *g == cand) {
                next = cand;
                break;
            }
        }
        if next == cur {
            return;
        }
        self.prefs.mode.insert(cur.to_string(), ShowAs::Text);
        self.prefs.mode.insert(next.to_string(), ShowAs::Gauge);
    }

    fn rotate_wallpaper(&mut self, force_random: bool) {
        let mut prefs = self.prefs.clone();
        if force_random {
            prefs.wallpaper_random = true;
        }
        let next = prefs.next_wallpaper(self.prefs.wallpaper);
        self.prefs.wallpaper = next;
        self.draft.wallpaper = next;
        self.wallpaper_loaded = 0;
        self.last_wall = Instant::now();
        self.reshuffle_inks();
        self.prefs.save(&self.prefs_path);
        // Engine hot-reloads wallpaper from gui-config.json each frame.
        self.engine.write_config(&self.prefs);
    }

    pub fn open_settings_now(&mut self) {
        self.draft = self.prefs.clone();
        self.ports = list_ports();
        self.show_settings = true;
    }

    fn ensure_wallpaper(&mut self, ctx: &egui::Context) {
        if self.wallpaper_loaded == self.prefs.wallpaper && self.wallpaper_tex.is_some() {
            return;
        }
        let path = self.pic_dir.join(format!("{}.jpg", self.prefs.wallpaper));
        self.wallpaper_tex = load_texture(ctx, &path, "wallpaper");
        // Local preview of flashed ICON sheets (pic 7–12 ↔ rings/7–12.png).
        let sheet = 6 + self.prefs.wallpaper;
        let ring_path = self.pic_dir.join("rings").join(format!("{sheet}.png"));
        self.ring_sheet_tex = load_texture(ctx, &ring_path, "ring-sheet");
        self.wallpaper_loaded = self.prefs.wallpaper;
    }

    fn apply_settings(&mut self) {
        // clamp gauge overflow like Mac
        let mut gauges = 0usize;
        for m in METRICS {
            let mut style = self.draft.style(m.key);
            if style == ShowAs::Gauge {
                if !m.can_gauge || gauges >= 5 {
                    style = ShowAs::Text;
                } else {
                    gauges += 1;
                }
            }
            self.draft.mode.insert(m.key.to_string(), style);
        }
        let port_changed = self.draft.port != self.prefs.port;
        self.prefs = self.draft.clone();
        if self.prefs.wallpaper_seconds < 5 {
            self.prefs.wallpaper_seconds = 5;
        }
        self.prefs.save(&self.prefs_path);
        set_prevent_sleep(self.prefs.prevent_sleep);
        self.wallpaper_loaded = 0;
        self.last_wall = Instant::now();
        if self.display_on {
            // Engine hot-reloads gauges/texts from gui-config.json; only restart on port change
            // (avoids single-instance mutex races that left the panel mid-wipe with blank labels).
            if port_changed || !self.engine.is_running() {
                if let Err(e) = self.engine.start(&self.prefs) {
                    self.display_on = false;
                    self.panel_status = Some(e);
                } else {
                    self.panel_status = None;
                }
            } else {
                self.engine.write_config(&self.prefs);
            }
        } else {
            self.engine.write_config(&self.prefs);
        }
        self.show_settings = false;
    }

    fn toggle_display(&mut self, on: bool) {
        if on {
            match self.engine.start(&self.prefs) {
                Ok(()) => {
                    self.display_on = true;
                    self.panel_status = None;
                }
                Err(e) => {
                    self.display_on = false;
                    self.panel_status = Some(e);
                }
            }
        } else {
            self.engine.stop();
            self.display_on = false;
            self.panel_status = None;
        }
    }

    fn pct_label(&self, key: &str) -> (f32, String) {
        let s = &self.sample;
        match key {
            "cpu" => (s.cpu, format!("{:.0}%", s.cpu)),
            "gpu" => (s.gpu, format!("{:.0}%", s.gpu)),
            "memory" => (s.memory, format!("{:.0}%", s.memory)),
            "disk" => (s.disk, format!("{:.0}%", s.disk)),
            "net" => (s.net, format!("{:.0}%", s.net)),
            "swap" => (s.swap, format!("{:.0}%", s.swap)),
            "battery" => (s.battery, format!("{:.0}%", s.battery)),
            _ => (0.0, "0%".into()),
        }
    }

    fn text_value(&self, key: &str) -> String {
        let s = &self.sample;
        match key {
            "cpu" => format!("{:.0}%", s.cpu),
            "gpu" => format!("{:.0}%", s.gpu),
            "memory" => s.mem_text.clone(),
            "disk" => format!("{:.0}%", s.disk),
            "net" => s.net_text.clone(),
            "swap" => format!("{:.0}%", s.swap),
            "battery" => s.battery_text.clone(),
            "load" => s.load.clone(),
            "ip" => s.ip.clone(),
            "uptime" => s.uptime.clone(),
            "pressure" => s.pressure.clone(),
            "diskIO" => s.disk_io.clone(),
            "cores" => s.cores.clone(),
            "host" => s.host.clone(),
            "model" => s.model.clone(),
            "top" => s.top.clone(),
            _ => String::new(),
        }
    }

    fn title_of(key: &str) -> &'static str {
        METRICS
            .iter()
            .find(|m| m.key == key)
            .map(|m| m.title)
            .unwrap_or("?")
    }

    fn paint_panel(&self, ui: &mut egui::Ui, rect: Rect) {
        let painter = ui.painter_at(rect);
        // wallpaper
        if let Some(tex) = &self.wallpaper_tex {
            painter.image(
                tex.id(),
                rect,
                egui::Rect::from_min_max(egui::pos2(0.0, 0.0), egui::pos2(1.0, 1.0)),
                Color32::WHITE,
            );
        } else {
            painter.rect_filled(rect, 0.0, Color32::from_rgb(18, 22, 28));
        }

        let sc = SCALE;
        let origin = rect.min;
        let map = |x: f32, y: f32| Pos2::new(origin.x + x * sc, origin.y + y * sc);

        // title bar — deeper frost glass, transparent glyphs (no chip)
        let top = Rect::from_min_max(map(0.0, 0.0), map(PANEL_W, 34.0));
        painter.add(RectShape::filled(top, Rounding::ZERO, glass_fill()));
        let host = if self.prefs.style("host") != ShowAs::Off {
            self.sample.host.as_str()
        } else {
            ""
        };
        painter.text(
            map(8.0, 17.0),
            egui::Align2::LEFT_CENTER,
            host,
            egui::FontId::proportional(14.0),
            self.ink("host", false),
        );
        let hdmi = "HDMI";
        painter.text(
            map(PANEL_W - 8.0, 17.0),
            egui::Align2::RIGHT_CENTER,
            hdmi,
            egui::FontId::proportional(14.0),
            self.ink("hdmi", false),
        );
        // Scrolling hardware — transparent over deeper glass
        let host_w = host.chars().count() as f32 * 8.0;
        let marquee_x = 8.0 + host_w + 12.0;
        let marquee_w = PANEL_W - 8.0 - 48.0 - marquee_x;
        if marquee_w > 40.0 {
            let shown = marquee_slice(&self.sample.hardware, self.marquee_scroll, 28);
            painter.text(
                map(marquee_x, 17.0),
                egui::Align2::LEFT_CENTER,
                shown,
                egui::FontId::proportional(12.0),
                self.ink("host", true),
            );
        }

        let (gauges, texts) = self.prefs.gauges_and_texts();
        let centers = gauge_centers(gauges.len());
        let radius = 32.0;
        let cy = 88.0;
        let stroke = 6.0_f32;
        for (i, key) in gauges.iter().enumerate() {
            if i >= centers.len() {
                break;
            }
            let cx = centers[i];
            let (pct, label) = self.pct_label(key);
            let color = self.ink(key, false);
            let center = map(cx, cy);
            let r = radius * sc;
            let stroke_px = stroke * sc;
            let icon_row = GAUGE_CENTERS.iter().position(|&sx| (sx - cx).abs() < 0.5);
            let painted_icon = if let (Some(tex), Some(row)) = (&self.ring_sheet_tex, icon_row) {
                let frame = ((pct.clamp(0.0, 100.0) / 100.0) * (RING_FRAMES as f32 - 1.0))
                    .round()
                    .clamp(0.0, (RING_FRAMES - 1) as f32) as usize;
                let half = RING_CELL * 0.5 * sc;
                let dest = Rect::from_min_max(
                    Pos2::new(center.x - half, center.y - half),
                    Pos2::new(center.x + half, center.y + half),
                );
                let u0 = frame as f32 / RING_FRAMES as f32;
                let u1 = (frame + 1) as f32 / RING_FRAMES as f32;
                let v0 = row as f32 / RING_ROWS as f32;
                let v1 = (row + 1) as f32 / RING_ROWS as f32;
                painter.image(
                    tex.id(),
                    dest,
                    egui::Rect::from_min_max(egui::pos2(u0, v0), egui::pos2(u1, v1)),
                    Color32::WHITE,
                );
                true
            } else {
                false
            };
            if !painted_icon {
                // Fallback vector ring when local rings/*.png is missing.
                painter.add(CircleShape::filled(center, r, TRACK));
                painter.add(CircleShape::filled(
                    center,
                    (r - stroke_px).max(1.0),
                    CHROME_SOLID,
                ));
                let frac = (pct.clamp(0.0, 100.0) / 100.0) as f64;
                let arc_r = r - stroke_px * 0.5;
                paint_arc(&painter, center, arc_r, frac, color, stroke_px);
            }
            // Live % on a solid hub disc (matches panel CIRF+DS12; arc-only ICON sheets).
            painter.add(CircleShape::filled(
                center,
                (r - stroke_px - 2.0).max(8.0),
                CHROME_SOLID,
            ));
            painter.text(
                center,
                egui::Align2::CENTER_CENTER,
                &label,
                egui::FontId::proportional(13.0),
                Color32::from_rgb(232, 236, 240),
            );
            // Caption floats on wallpaper (PS16 equivalent) — no chip.
            painter.text(
                Pos2::new(center.x, center.y + r + 13.0),
                egui::Align2::CENTER_CENTER,
                Self::title_of(key),
                egui::FontId::proportional(11.0),
                self.ink(key, true),
            );
        }

        // bottom dock — deeper frost, transparent glyphs
        let dock = Rect::from_min_max(map(6.0, 156.0), map(393.0, 234.0));
        let dock_round = Rounding {
            nw: 10.0,
            ne: 10.0,
            sw: 10.0,
            se: 10.0,
        };
        painter.add(RectShape::filled(dock, dock_round, glass_fill()));
        let texts: Vec<_> = texts.into_iter().filter(|t| *t != "host").collect();
        let columns = [14.0_f32, 206.0];
        for (row, key) in texts.iter().enumerate() {
            let x = columns[row % 2];
            let y = 164.0 + (row / 2) as f32 * 22.0;
            if y > 220.0 {
                break;
            }
            painter.text(
                map(x, y),
                egui::Align2::LEFT_TOP,
                Self::title_of(key),
                egui::FontId::proportional(11.0),
                self.ink(key, true),
            );
            painter.text(
                map(x + 78.0, y),
                egui::Align2::LEFT_TOP,
                self.text_value(key),
                egui::FontId::proportional(11.0),
                self.ink(key, false),
            );
        }
    }

    fn settings_panel(&mut self, ui: &mut egui::Ui) {
        ui.heading("设定");
        ui.separator();
        egui::ScrollArea::vertical().show(ui, |ui| {
            ui.horizontal(|ui| {
                ui.label("串口");
                let port_label = if self.draft.port.is_empty() {
                    "（未检测到 COM）".to_string()
                } else {
                    self.draft.port.clone()
                };
                egui::ComboBox::from_id_salt("port")
                    .selected_text(port_label)
                    .show_ui(ui, |ui| {
                        for p in self.ports.clone() {
                            ui.selectable_value(&mut self.draft.port, p.clone(), p);
                        }
                    });
                if ui.button("刷新").clicked() {
                    self.ports = list_ports();
                    self.draft.port = resolve_port(&self.draft.port, &self.ports);
                }
            });
            if self.ports.is_empty() {
                ui.colored_label(
                    Color32::from_rgb(255, 180, 120),
                    "未检测到串口。请安装 USB-UART 驱动后点「刷新」。",
                );
            }

            ui.add_space(8.0);
            ui.horizontal(|ui| {
                ui.label("壁纸");
                let current = WALLPAPERS
                    .iter()
                    .find(|(id, _)| *id == self.draft.wallpaper)
                    .map(|(id, n)| format!("{id} · {n}"))
                    .unwrap_or_else(|| self.draft.wallpaper.to_string());
                egui::ComboBox::from_id_salt("wall")
                    .selected_text(current)
                    .show_ui(ui, |ui| {
                        for (id, name) in WALLPAPERS {
                            let label = format!("{id} · {name}");
                            ui.selectable_value(&mut self.draft.wallpaper, *id, label);
                        }
                    });
                if ui.button("随机切换").clicked() {
                    let next = {
                        let mut tmp = self.draft.clone();
                        tmp.wallpaper_random = true;
                        tmp.next_wallpaper(self.draft.wallpaper)
                    };
                    self.draft.wallpaper = next;
                }
            });
            ui.checkbox(&mut self.draft.wallpaper_random, "随机切换壁纸（自动更换时随机，否则顺序）");
            ui.checkbox(&mut self.draft.wallpaper_auto, "按间隔自动替换壁纸");
            ui.horizontal(|ui| {
                ui.label("更换间隔（秒）");
                ui.add(
                    egui::DragValue::new(&mut self.draft.wallpaper_seconds)
                        .range(5..=3600)
                        .speed(1.0),
                );
            });

            ui.add_space(8.0);
            ui.checkbox(
                &mut self.draft.prevent_sleep,
                "防休眠 / 无HDMI（保持系统与显示器清醒）",
            );

            let engine_ok = self.engine.exe_path().exists();
            let port_ok = !self.draft.port.is_empty();
            let can_enable = engine_ok && port_ok;
            ui.horizontal(|ui| {
                let mut display = self.display_on;
                ui.add_enabled_ui(can_enable || self.display_on, |ui| {
                    if ui.checkbox(&mut display, "副屏开").changed() {
                        // Apply current draft port before starting so the checkbox
                        // uses the COM the user just selected without needing 应用.
                        if display {
                            self.prefs.port = self.draft.port.clone();
                            self.prefs.save(&self.prefs_path);
                        }
                        self.toggle_display(display);
                    }
                });
                if !engine_ok {
                    ui.colored_label(Color32::from_rgb(255, 120, 120), "引擎缺失");
                } else if !port_ok {
                    ui.colored_label(Color32::from_rgb(255, 180, 120), "先选串口");
                }
            });
            if let Some(msg) = self.panel_status.clone() {
                ui.colored_label(Color32::from_rgb(255, 140, 120), msg);
            }

            ui.add_space(8.0);
            ui.label("副屏项目（圆环最多 5 个；第 6 个仪表自动改文字）");
            for m in METRICS {
                ui.horizontal(|ui| {
                    ui.label(m.title);
                    let mut style = self.draft.style(m.key);
                    let options: &[&str] = if m.can_gauge {
                        &["关", "仪表", "文字"]
                    } else {
                        &["关", "文字"]
                    };
                    egui::ComboBox::from_id_salt(format!("m-{}", m.key))
                        .selected_text(style.label())
                        .width(80.0)
                        .show_ui(ui, |ui| {
                            for opt in options {
                                let v = ShowAs::from_label(opt);
                                ui.selectable_value(&mut style, v, *opt);
                            }
                        });
                    self.draft.mode.insert(m.key.to_string(), style);
                });
            }

            ui.add_space(12.0);
            ui.horizontal(|ui| {
                if ui.button("应用").clicked() {
                    self.apply_settings();
                }
                if ui.button("取消").clicked() {
                    self.draft = self.prefs.clone();
                    self.show_settings = false;
                }
            });
        });
    }
}

impl eframe::App for MacStatusApp {
    fn update(&mut self, ctx: &egui::Context, _frame: &mut eframe::Frame) {
        #[cfg(windows)]
        self.handle_tray(ctx);

        #[cfg(windows)]
        let tray_hidden = self.tray.as_ref().map(|t| t.is_hidden()).unwrap_or(false);
        #[cfg(not(windows))]
        let tray_hidden = false;
        self.tray_idle.store(tray_hidden, Ordering::Relaxed);

        self.follow_engine_touch();

        // Tray-hidden: panel engine keeps running alone; freeze desktop sample/paint.
        if !tray_hidden && self.last_tick.elapsed() >= Duration::from_millis(1000) {
            let need = self.sample_need();
            self.sample = self.sampler.tick(need);
            self.last_tick = Instant::now();
            let hw_len = self.sample.hardware.chars().count().max(1);
            self.marquee_scroll = (self.marquee_scroll + 1) % hw_len;
            if self.display_on && !self.engine.is_running() {
                self.display_on = false;
                let detail = self
                    .engine
                    .last_error_log()
                    .unwrap_or_else(|| "引擎已退出（串口断开或启动失败）".into());
                self.panel_status = Some(format!("副屏已关闭: {detail}"));
            }
            let secs = self.prefs.wallpaper_seconds.max(5) as u64;
            if self.prefs.wallpaper_auto && self.last_wall.elapsed() >= Duration::from_secs(secs) {
                self.rotate_wallpaper(false);
            }
        } else if tray_hidden && self.display_on {
            // Still notice an engine exit while hidden (cheap poll, rare wake).
            if self.last_tick.elapsed() >= Duration::from_secs(5) {
                self.last_tick = Instant::now();
                if !self.engine.is_running() {
                    self.display_on = false;
                    let detail = self
                        .engine
                        .last_error_log()
                        .unwrap_or_else(|| "引擎已退出（串口断开或启动失败）".into());
                    self.panel_status = Some(format!("副屏已关闭: {detail}"));
                }
            }
        }

        // Settings: light extra cadence via request_repaint_after only while open.
        // Visible idle wake comes from the ui-wake sleeper thread (not every-frame after).
        if self.show_settings && !tray_hidden {
            ctx.request_repaint_after(Duration::from_millis(200));
        }

        if tray_hidden {
            // Hidden HWND: skip wallpaper/panel paint — nothing is on screen.
            return;
        }

        self.ensure_wallpaper(ctx);

        egui::CentralPanel::default()
            .frame(egui::Frame::none().fill(Color32::from_rgb(12, 16, 20)))
            .show(ctx, |ui| {
                if self.show_settings {
                    self.settings_panel(ui);
                    return;
                }

                ui.horizontal(|ui| {
                    ui.with_layout(egui::Layout::right_to_left(egui::Align::Center), |ui| {
                        if ui.button("设定").clicked() {
                            self.draft = self.prefs.clone();
                            self.ports = list_ports();
                            self.show_settings = true;
                        }
                    });
                });

                let avail = ui.available_size();
                let panel_size = Vec2::new(PANEL_W * SCALE, PANEL_H * SCALE);
                let offset = Vec2::new(((avail.x - panel_size.x) * 0.5).max(0.0), 4.0);
                let (allocated, resp) =
                    ui.allocate_exact_size(panel_size + Vec2::new(0.0, offset.y), Sense::click());
                let rect = Rect::from_min_size(allocated.min + offset, panel_size);
                self.paint_panel(ui, rect);
                if resp.clicked() {
                    if let Some(pos) = resp.interact_pointer_pos() {
                        let px = ((pos.x - rect.min.x) / SCALE).clamp(0.0, PANEL_W - 1.0);
                        let py = ((pos.y - rect.min.y) / SCALE).clamp(0.0, PANEL_H - 1.0);
                        self.apply_preview_touch(px, py);
                    }
                }
            });
    }

    fn on_exit(&mut self, _gl: Option<&eframe::glow::Context>) {
        set_prevent_sleep(false);
        self.engine.stop();
        self.prefs.save(&self.prefs_path);
    }
}

#[cfg(windows)]
impl MacStatusApp {
    /// Minimize / close → notification area; tray menu / click → restore or quit.
    /// Engine child + keep-awake flags are not stopped while hidden.
    fn handle_tray(&mut self, ctx: &egui::Context) {
        let Some(tray) = self.tray.as_ref() else {
            return;
        };

        // Second-launch focus (ShowWindow from another process) while tray-hidden.
        if tray.sync_from_win32() {
            self.tray_idle.store(false, Ordering::Relaxed);
            ctx.send_viewport_cmd(egui::ViewportCommand::Minimized(false));
            ctx.send_viewport_cmd(egui::ViewportCommand::Visible(true));
            ctx.send_viewport_cmd(egui::ViewportCommand::Focus);
            ctx.request_repaint();
        }

        let quit = tray.quit_requested();
        for action in tray.drain_actions() {
            match action {
                TrayAction::Show => {
                    // HWND already shown in tray/menu callback; re-sync egui viewport
                    // state so glow surface / size / focus match the native window.
                    tray.show_from_tray();
                    ctx.send_viewport_cmd(egui::ViewportCommand::Minimized(false));
                    ctx.send_viewport_cmd(egui::ViewportCommand::Visible(true));
                    ctx.send_viewport_cmd(egui::ViewportCommand::InnerSize(egui::vec2(
                        816.0, 536.0,
                    )));
                    ctx.send_viewport_cmd(egui::ViewportCommand::Focus);
                    if let Some(ppp) = ctx.native_pixels_per_point() {
                        ctx.set_pixels_per_point(ppp.max(1.0));
                    }
                    ctx.request_repaint();
                }
                TrayAction::Quit => {
                    // Window was shown in the menu handler; finish with a real close.
                    ctx.send_viewport_cmd(egui::ViewportCommand::Close);
                }
            }
        }

        if quit {
            return;
        }

        // Title-bar close → hide to tray (typical tray-app behavior; Exit is via tray).
        if ctx.input(|i| i.viewport().close_requested()) {
            ctx.send_viewport_cmd(egui::ViewportCommand::CancelClose);
            tray.hide_to_tray();
            return;
        }

        // Minimize button → leave no taskbar placeholder.
        if ctx.input(|i| i.viewport().minimized.unwrap_or(false)) && !tray.is_hidden() {
            tray.hide_to_tray();
            return;
        }

        // Keep a normal-placement snapshot so minimize→hide can restore full size.
        if !tray.is_hidden() {
            tray.remember_placement();
        }
    }
}

fn marquee_slice(value: &str, scroll: usize, max_chars: usize) -> String {
    let chars: Vec<char> = if value.is_empty() {
        vec![' ']
    } else {
        format!("{value}    ").chars().collect()
    };
    let n = chars.len();
    let start = scroll % n;
    let mut out = String::new();
    for i in 0..max_chars {
        out.push(chars[(start + i) % n]);
    }
    out
}

fn gauge_centers(count: usize) -> Vec<f32> {
    let all = GAUGE_CENTERS;
    let count = count.min(5);
    match count {
        0 => vec![],
        1 => vec![all[2]],
        2 => vec![all[1], all[3]],
        3 => vec![all[0], all[2], all[4]],
        4 => vec![all[0], all[1], all[3], all[4]],
        _ => all[..count].to_vec(),
    }
}

fn paint_arc(painter: &egui::Painter, center: Pos2, radius: f32, frac: f64, color: Color32, width: f32) {
    if frac <= 0.0 {
        return;
    }
    let steps = ((frac * 48.0).ceil() as usize).max(2);
    let mut points = Vec::with_capacity(steps + 1);
    for i in 0..=steps {
        let t = frac * (i as f64 / steps as f64);
        // start at top (-90deg), go clockwise (egui y grows down => clockwise is +angle from -PI/2)
        let ang = -std::f64::consts::FRAC_PI_2 + t * std::f64::consts::TAU;
        points.push(Pos2::new(
            center.x + (radius as f64 * ang.cos()) as f32,
            center.y + (radius as f64 * ang.sin()) as f32,
        ));
    }
    painter.add(PathShape::line(points, Stroke::new(width, color)));
}

fn load_texture(ctx: &egui::Context, path: &Path, name: &str) -> Option<egui::TextureHandle> {
    let img = image::open(path).ok()?.into_rgba8();
    let size = [img.width() as usize, img.height() as usize];
    let pixels = img.into_raw();
    let color = egui::ColorImage::from_rgba_unmultiplied(size, &pixels);
    Some(ctx.load_texture(name, color, egui::TextureOptions::LINEAR))
}

fn install_cjk_fonts(ctx: &egui::Context) {
    let candidates = [
        r"C:\Windows\Fonts\simhei.ttf",
        r"C:\Windows\Fonts\Deng.ttf",
        r"C:\Windows\Fonts\simkai.ttf",
        r"C:\Windows\Fonts\msyh.ttf",
    ];
    let Some(bytes) = candidates.iter().find_map(|p| std::fs::read(p).ok()) else {
        return;
    };
    let mut fonts = egui::FontDefinitions::default();
    fonts.font_data.insert(
        "cjk".to_owned(),
        egui::FontData::from_owned(bytes),
    );
    fonts
        .families
        .entry(egui::FontFamily::Proportional)
        .or_default()
        .insert(0, "cjk".to_owned());
    fonts
        .families
        .entry(egui::FontFamily::Monospace)
        .or_default()
        .push("cjk".to_owned());
    ctx.set_fonts(fonts);
}
