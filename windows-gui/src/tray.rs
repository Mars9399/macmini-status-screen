//! Windows notification-area (system tray) support for macstatus-windows.
//!
//! Hides the main window with Win32 `ShowWindow(SW_HIDE)` so it leaves no
//! taskbar button (eframe `ViewportCommand::Visible` is unreliable on Windows
//! once the window is hidden — see emilk/egui#5229). Serial push and keep-awake
//! keep running in the existing engine / ES flags while the window is hidden.

#![cfg(windows)]

use egui::Context;
use raw_window_handle::{HasWindowHandle, RawWindowHandle};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{self, Receiver};
use std::sync::Arc;
use tray_icon::menu::{Menu, MenuEvent, MenuItem};
use tray_icon::{Icon, MouseButton, MouseButtonState, TrayIcon, TrayIconBuilder, TrayIconEvent};

const SW_HIDE: i32 = 0;
const SW_SHOW: i32 = 5;
const SW_RESTORE: i32 = 9;

#[link(name = "user32")]
extern "system" {
    fn ShowWindow(hwnd: isize, cmd: i32) -> i32;
    fn SetForegroundWindow(hwnd: isize) -> i32;
    fn IsWindowVisible(hwnd: isize) -> i32;
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TrayAction {
    Show,
    Quit,
}

pub struct TrayController {
    _tray: TrayIcon,
    hwnd: isize,
    rx: Receiver<TrayAction>,
    /// True while the main window is hidden to the tray (no taskbar button).
    hidden: Arc<AtomicBool>,
    /// Set by the tray Exit item; consumed in `App::update` for a clean shutdown.
    quit_requested: Arc<AtomicBool>,
}

impl TrayController {
    /// Build tray icon + menu. `window` must implement `HasWindowHandle` (eframe
    /// `CreationContext` does). Returns `None` if the HWND or tray setup fails.
    pub fn try_new(window: &impl HasWindowHandle, egui_ctx: Context) -> Option<Self> {
        let hwnd = hwnd_from(window)?;
        let (tx, rx) = mpsc::channel();
        let hidden = Arc::new(AtomicBool::new(false));
        let quit_requested = Arc::new(AtomicBool::new(false));

        let menu = Menu::new();
        let show_item = MenuItem::new("显示", true, None);
        let quit_item = MenuItem::new("退出", true, None);
        menu.append(&show_item).ok()?;
        menu.append(&quit_item).ok()?;
        let show_id = show_item.id().clone();
        let quit_id = quit_item.id().clone();

        let icon = load_tray_icon().unwrap_or_else(fallback_icon);
        let tray = TrayIconBuilder::new()
            .with_menu(Box::new(menu))
            .with_tooltip("MacStatus")
            .with_icon(icon)
            .build()
            .ok()?;

        // Route tray / menu events onto the egui thread via channel + repaint.
        {
            let tx = tx.clone();
            let ctx = egui_ctx.clone();
            let hidden = hidden.clone();
            TrayIconEvent::set_event_handler(Some(Box::new(move |event| {
                match event {
                    TrayIconEvent::Click {
                        button: MouseButton::Left,
                        button_state: MouseButtonState::Up,
                        ..
                    }
                    | TrayIconEvent::DoubleClick {
                        button: MouseButton::Left,
                        ..
                    } => {
                        // Left click / double-click restores when hidden; otherwise no-op.
                        if hidden.load(Ordering::SeqCst) {
                            let _ = tx.send(TrayAction::Show);
                            ctx.request_repaint();
                        }
                    }
                    _ => {}
                }
            })));
        }
        {
            let tx = tx;
            let ctx = egui_ctx;
            let quit_requested = quit_requested.clone();
            MenuEvent::set_event_handler(Some(Box::new(move |event: MenuEvent| {
                if event.id == show_id {
                    let _ = tx.send(TrayAction::Show);
                    ctx.request_repaint();
                } else if event.id == quit_id {
                    quit_requested.store(true, Ordering::SeqCst);
                    let _ = tx.send(TrayAction::Quit);
                    // Wake the window so egui can process a real close.
                    unsafe {
                        ShowWindow(hwnd, SW_SHOW);
                        ShowWindow(hwnd, SW_RESTORE);
                    }
                    ctx.request_repaint();
                }
            })));
        }

        Some(Self {
            _tray: tray,
            hwnd,
            rx,
            hidden,
            quit_requested,
        })
    }

    pub fn is_hidden(&self) -> bool {
        self.hidden.load(Ordering::SeqCst)
    }

    pub fn quit_requested(&self) -> bool {
        self.quit_requested.load(Ordering::SeqCst)
    }

    /// Hide the main window completely (no taskbar button). Safe to call repeatedly.
    pub fn hide_to_tray(&self) {
        unsafe {
            ShowWindow(self.hwnd, SW_HIDE);
        }
        self.hidden.store(true, Ordering::SeqCst);
    }

    /// Restore the main window and bring it to the foreground.
    pub fn show_from_tray(&self) {
        unsafe {
            ShowWindow(self.hwnd, SW_SHOW);
            ShowWindow(self.hwnd, SW_RESTORE);
            SetForegroundWindow(self.hwnd);
        }
        self.hidden.store(false, Ordering::SeqCst);
    }

    pub fn drain_actions(&self) -> Vec<TrayAction> {
        let mut out = Vec::new();
        while let Ok(action) = self.rx.try_recv() {
            out.push(action);
        }
        out
    }

    /// True if Win32 still considers the HWND visible (debug / sync helper).
    #[allow(dead_code)]
    pub fn win_visible(&self) -> bool {
        unsafe { IsWindowVisible(self.hwnd) != 0 }
    }
}

fn hwnd_from(window: &impl HasWindowHandle) -> Option<isize> {
    let handle = window.window_handle().ok()?;
    match handle.as_raw() {
        RawWindowHandle::Win32(win32) => Some(win32.hwnd.get()),
        _ => None,
    }
}

fn load_tray_icon() -> Option<Icon> {
    // Compile-time embed of the Mac app icon; resized for the notification area.
    const PNG: &[u8] = include_bytes!("../../macstatus/AppIcon-1024.png");
    let img = image::load_from_memory(PNG).ok()?.into_rgba8();
    let resized = image::imageops::resize(&img, 32, 32, image::imageops::FilterType::Triangle);
    let (w, h) = resized.dimensions();
    Icon::from_rgba(resized.into_raw(), w, h).ok()
}

fn fallback_icon() -> Icon {
    let size = 32u32;
    let mut rgba = vec![0u8; (size * size * 4) as usize];
    for y in 0..size {
        for x in 0..size {
            let i = ((y * size + x) * 4) as usize;
            // Deep slate tile matching the GUI chrome.
            rgba[i] = 28;
            rgba[i + 1] = 34;
            rgba[i + 2] = 42;
            rgba[i + 3] = 255;
            // Simple bright corner mark so the glyph is visible in the tray.
            if x >= 8 && x < 24 && y >= 8 && y < 24 {
                rgba[i] = 80;
                rgba[i + 1] = 180;
                rgba[i + 2] = 220;
            }
        }
    }
    Icon::from_rgba(rgba, size, size).expect("fallback tray icon")
}
