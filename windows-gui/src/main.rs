#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod app;
mod engine;
mod prefs;
mod sample;

#[cfg(windows)]
mod tray;

use app::MacStatusApp;
use eframe::egui;
use std::path::PathBuf;

/// Logical client size for the panel mirror (400×240 @ 2×) plus chrome.
const WINDOW_INNER: [f32; 2] = [816.0, 536.0];

fn main() -> eframe::Result<()> {
    // Manifest + early API: avoid Windows bitmap-stretching the glow surface
    // (looks like a low-resolution / blurry main window on HiDPI).
    #[cfg(windows)]
    enable_dpi_awareness();

    let root = discover_root();
    let open_settings = std::env::args().any(|a| a == "--settings");
    let native = eframe::NativeOptions {
        viewport: egui::ViewportBuilder::default()
            .with_inner_size(WINDOW_INNER)
            .with_min_inner_size(WINDOW_INNER)
            .with_max_inner_size(WINDOW_INNER)
            .with_resizable(false)
            .with_title("MacStatus"),
        ..Default::default()
    };
    eframe::run_native(
        "MacStatus",
        native,
        Box::new(move |cc| {
            // Keep egui points aligned with the native scale factor (no extra zoom).
            let ppp = cc.egui_ctx.native_pixels_per_point().unwrap_or(1.0);
            cc.egui_ctx.set_pixels_per_point(ppp.max(1.0));
            let mut app = MacStatusApp::new(cc, root);
            if open_settings {
                app.open_settings_now();
            }
            Ok(Box::new(app))
        }),
    )
}

#[cfg(windows)]
fn enable_dpi_awareness() {
    // DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 = -4
    const DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2: isize = -4;
    // PROCESS_PER_MONITOR_DPI_AWARE = 2 (shcore fallback)
    const PROCESS_PER_MONITOR_DPI_AWARE: i32 = 2;

    #[link(name = "user32")]
    extern "system" {
        fn SetProcessDpiAwarenessContext(value: isize) -> i32;
    }
    #[link(name = "shcore")]
    extern "system" {
        fn SetProcessDpiAwareness(value: i32) -> i32;
    }

    unsafe {
        if SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2) == 0 {
            let _ = SetProcessDpiAwareness(PROCESS_PER_MONITOR_DPI_AWARE);
        }
    }
}

fn discover_root() -> PathBuf {
    if let Ok(exe) = std::env::current_exe() {
        // dist/windows/macstatus-windows.exe -> repo root
        if let Some(dist) = exe.parent().and_then(|p| p.parent()) {
            if dist.join("gpu/MacStatus/pic/1.jpg").exists() {
                return dist.to_path_buf();
            }
            if let Some(root) = dist.parent() {
                if root.join("gpu/MacStatus/pic/1.jpg").exists() {
                    return root.to_path_buf();
                }
            }
        }
        // windows-gui/target/release/...
        if let Some(root) = exe
            .ancestors()
            .find(|p| p.join("gpu/MacStatus/pic/1.jpg").exists())
        {
            return root.to_path_buf();
        }
    }
    if let Ok(cwd) = std::env::current_dir() {
        if let Some(root) = cwd
            .ancestors()
            .find(|p| p.join("gpu/MacStatus/pic/1.jpg").exists())
        {
            return root.to_path_buf();
        }
    }
    PathBuf::from(r"D:\Work\macmini-status-screen")
}
