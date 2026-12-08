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

fn main() -> eframe::Result<()> {
    let root = discover_root();
    let open_settings = std::env::args().any(|a| a == "--settings");
    let native = eframe::NativeOptions {
        viewport: egui::ViewportBuilder::default()
            .with_inner_size([816.0, 536.0])
            .with_resizable(false)
            .with_title("MacStatus"),
        ..Default::default()
    };
    eframe::run_native(
        "MacStatus",
        native,
        Box::new(move |cc| {
            let mut app = MacStatusApp::new(cc, root);
            if open_settings {
                app.open_settings_now();
            }
            Ok(Box::new(app))
        }),
    )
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
