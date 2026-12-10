//! Windows notification-area (system tray) support for macstatus-windows.
//!
//! Hides the main window with Win32 `ShowWindow(SW_HIDE)` so it leaves no
//! taskbar button (eframe `ViewportCommand::Visible` is unreliable on Windows
//! once the window is hidden — see emilk/egui#5229). Serial push and keep-awake
//! keep running in the existing engine / ES flags while the window is hidden.
//!
//! Restore must call `ShowWindow` from the tray/menu callback itself: a fully
//! hidden HWND stops receiving `RedrawRequested`, so egui-only
//! `request_repaint` + deferred `show_from_tray` never runs.
//!
//! Minimize→hide must not leave the HWND iconic: that path restores to a
//! broken client size (observed ~144×0). We snapshot `WINDOWPLACEMENT` while
//! still normal and re-apply it on show, plus an explicit DPI-scaled size.

#![cfg(windows)]

use egui::Context;
use raw_window_handle::{HasWindowHandle, RawWindowHandle};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{self, Receiver};
use std::sync::{Arc, Mutex};
use tray_icon::menu::{Menu, MenuEvent, MenuItem};
use tray_icon::{Icon, MouseButton, MouseButtonState, TrayIcon, TrayIconBuilder, TrayIconEvent};

const SW_HIDE: i32 = 0;
const SW_SHOWNORMAL: i32 = 1;
const SW_SHOWMINIMIZED: i32 = 2;
const SW_SHOW: i32 = 5;
const SW_RESTORE: i32 = 9;
const HWND_TOP: isize = 0;
const SWP_NOZORDER: u32 = 0x0004;
const SWP_NOACTIVATE: u32 = 0x0010;
const SWP_SHOWWINDOW: u32 = 0x0040;
const WPF_ASYNCWINDOWPLACEMENT: u32 = 0x0004;

/// Logical egui client size (panel 400×240 @ 2× + chrome).
const CLIENT_W: i32 = 816;
const CLIENT_H: i32 = 536;

#[repr(C)]
#[derive(Clone, Copy, Default)]
struct Point {
    x: i32,
    y: i32,
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
struct Rect {
    left: i32,
    top: i32,
    right: i32,
    bottom: i32,
}

#[repr(C)]
#[derive(Clone, Copy)]
struct WindowPlacement {
    length: u32,
    flags: u32,
    show_cmd: u32,
    min_position: Point,
    max_position: Point,
    normal_position: Rect,
}

impl Default for WindowPlacement {
    fn default() -> Self {
        Self {
            length: std::mem::size_of::<WindowPlacement>() as u32,
            flags: 0,
            show_cmd: SW_SHOWNORMAL as u32,
            min_position: Point::default(),
            max_position: Point::default(),
            normal_position: Rect::default(),
        }
    }
}

#[link(name = "user32")]
extern "system" {
    fn ShowWindow(hwnd: isize, cmd: i32) -> i32;
    fn SetForegroundWindow(hwnd: isize) -> i32;
    fn BringWindowToTop(hwnd: isize) -> i32;
    fn SetActiveWindow(hwnd: isize) -> isize;
    fn IsWindowVisible(hwnd: isize) -> i32;
    fn IsIconic(hwnd: isize) -> i32;
    fn GetForegroundWindow() -> isize;
    fn GetWindowThreadProcessId(hwnd: isize, pid: *mut u32) -> u32;
    fn AttachThreadInput(id_attach: u32, id_attach_to: u32, attach: i32) -> i32;
    fn SetWindowPos(
        hwnd: isize,
        hwnd_insert_after: isize,
        x: i32,
        y: i32,
        cx: i32,
        cy: i32,
        flags: u32,
    ) -> i32;
    fn AllowSetForegroundWindow(process_id: u32) -> i32;
    fn GetWindowPlacement(hwnd: isize, wp: *mut WindowPlacement) -> i32;
    fn SetWindowPlacement(hwnd: isize, wp: *const WindowPlacement) -> i32;
    fn GetWindowRect(hwnd: isize, rect: *mut Rect) -> i32;
    fn GetClientRect(hwnd: isize, rect: *mut Rect) -> i32;
    fn GetDpiForWindow(hwnd: isize) -> u32;
    fn AdjustWindowRectEx(rect: *mut Rect, style: u32, menu: i32, ex_style: u32) -> i32;
    fn GetWindowLongW(hwnd: isize, index: i32) -> i32;
}

#[link(name = "kernel32")]
extern "system" {
    fn GetCurrentThreadId() -> u32;
    fn GetCurrentProcessId() -> u32;
}

const GWL_STYLE: i32 = -16;
const GWL_EXSTYLE: i32 = -20;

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
    /// Last known normal placement (captured before minimize/hide).
    placement: Arc<Mutex<Option<WindowPlacement>>>,
}

impl TrayController {
    /// Build tray icon + menu. `window` must implement `HasWindowHandle` (eframe
    /// `CreationContext` does). Returns `None` if the HWND or tray setup fails.
    pub fn try_new(window: &impl HasWindowHandle, egui_ctx: Context) -> Option<Self> {
        let hwnd = hwnd_from(window)?;
        let (tx, rx) = mpsc::channel();
        let hidden = Arc::new(AtomicBool::new(false));
        let quit_requested = Arc::new(AtomicBool::new(false));
        let placement = Arc::new(Mutex::new(capture_placement(hwnd)));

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
            let placement = placement.clone();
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
                            // Must ShowWindow here — hidden HWND never gets RedrawRequested.
                            force_show_hwnd(hwnd, placement.lock().ok().as_deref().and_then(|p| *p));
                            hidden.store(false, Ordering::SeqCst);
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
            let hidden = hidden.clone();
            let placement = placement.clone();
            MenuEvent::set_event_handler(Some(Box::new(move |event: MenuEvent| {
                if event.id == show_id {
                    force_show_hwnd(hwnd, placement.lock().ok().as_deref().and_then(|p| *p));
                    hidden.store(false, Ordering::SeqCst);
                    let _ = tx.send(TrayAction::Show);
                    ctx.request_repaint();
                } else if event.id == quit_id {
                    quit_requested.store(true, Ordering::SeqCst);
                    let _ = tx.send(TrayAction::Quit);
                    // Wake the window so egui can process a real close.
                    force_show_hwnd(hwnd, placement.lock().ok().as_deref().and_then(|p| *p));
                    hidden.store(false, Ordering::SeqCst);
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
            placement,
        })
    }

    pub fn is_hidden(&self) -> bool {
        self.hidden.load(Ordering::SeqCst)
    }

    /// Another process (second-launch focus) may have ShowWindow'd us while
    /// `hidden` was still true — adopt the Win32 visible state.
    pub fn sync_from_win32(&self) -> bool {
        if !self.hidden.load(Ordering::SeqCst) {
            return false;
        }
        let visible = unsafe { IsWindowVisible(self.hwnd) != 0 };
        if visible {
            self.hidden.store(false, Ordering::SeqCst);
            true
        } else {
            false
        }
    }

    pub fn quit_requested(&self) -> bool {
        self.quit_requested.load(Ordering::SeqCst)
    }

    /// Refresh cached normal placement while the window is visible (call from UI tick).
    pub fn remember_placement(&self) {
        if self.hidden.load(Ordering::SeqCst) {
            return;
        }
        unsafe {
            if IsIconic(self.hwnd) != 0 {
                return;
            }
        }
        if let Some(wp) = capture_placement(self.hwnd) {
            if let Ok(mut guard) = self.placement.lock() {
                *guard = Some(wp);
            }
        }
    }

    /// Hide the main window completely (no taskbar button). Safe to call repeatedly.
    pub fn hide_to_tray(&self) {
        // If already iconic (title-bar minimize), keep the last normal placement
        // snapshot — do NOT ShowWindow(SW_RESTORE) here (would flash). Hiding
        // while iconic without a saved normal rect is what produced ~144×0.
        unsafe {
            if IsIconic(self.hwnd) == 0 {
                if let Some(wp) = capture_placement(self.hwnd) {
                    if let Ok(mut guard) = self.placement.lock() {
                        *guard = Some(wp);
                    }
                }
            }
            ShowWindow(self.hwnd, SW_HIDE);
        }
        self.hidden.store(true, Ordering::SeqCst);
    }

    /// Restore the main window and bring it to the foreground.
    /// Safe to call from the egui thread after the tray callback already showed the HWND.
    pub fn show_from_tray(&self) {
        let snap = self.placement.lock().ok().and_then(|g| *g);
        force_show_hwnd(self.hwnd, snap);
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

fn capture_placement(hwnd: isize) -> Option<WindowPlacement> {
    unsafe {
        let mut wp = WindowPlacement::default();
        if GetWindowPlacement(hwnd, &mut wp) == 0 {
            return None;
        }
        // Never persist minimized/maximized as the restore showCmd.
        if wp.show_cmd == SW_SHOWMINIMIZED as u32 || IsIconic(hwnd) != 0 {
            wp.show_cmd = SW_SHOWNORMAL as u32;
        }
        // If normal rect looks broken, rebuild from current outer rect or DPI size.
        let w = wp.normal_position.right - wp.normal_position.left;
        let h = wp.normal_position.bottom - wp.normal_position.top;
        if w < 200 || h < 100 {
            let mut outer = Rect::default();
            if GetWindowRect(hwnd, &mut outer) != 0 {
                let ow = outer.right - outer.left;
                let oh = outer.bottom - outer.top;
                if ow >= 200 && oh >= 100 {
                    wp.normal_position = outer;
                } else {
                    wp.normal_position = desired_outer_rect(hwnd, outer.left, outer.top);
                }
            }
        }
        Some(wp)
    }
}

fn desired_outer_rect(hwnd: isize, left: i32, top: i32) -> Rect {
    unsafe {
        let dpi = GetDpiForWindow(hwnd).max(96);
        let scale = dpi as f64 / 96.0;
        let cw = ((CLIENT_W as f64) * scale).round() as i32;
        let ch = ((CLIENT_H as f64) * scale).round() as i32;
        let mut rect = Rect {
            left: 0,
            top: 0,
            right: cw,
            bottom: ch,
        };
        let style = GetWindowLongW(hwnd, GWL_STYLE) as u32;
        let ex_style = GetWindowLongW(hwnd, GWL_EXSTYLE) as u32;
        let _ = AdjustWindowRectEx(&mut rect, style, 0, ex_style);
        let ow = rect.right - rect.left;
        let oh = rect.bottom - rect.top;
        Rect {
            left,
            top,
            right: left + ow,
            bottom: top + oh,
        }
    }
}

fn enforce_client_size(hwnd: isize) {
    unsafe {
        let mut client = Rect::default();
        if GetClientRect(hwnd, &mut client) == 0 {
            return;
        }
        let cw = client.right - client.left;
        let ch = client.bottom - client.top;
        let dpi = GetDpiForWindow(hwnd).max(96);
        let scale = dpi as f64 / 96.0;
        let want_w = ((CLIENT_W as f64) * scale).round() as i32;
        let want_h = ((CLIENT_H as f64) * scale).round() as i32;
        if (cw - want_w).abs() <= 2 && (ch - want_h).abs() <= 2 {
            return;
        }
        let mut outer = Rect::default();
        if GetWindowRect(hwnd, &mut outer) == 0 {
            return;
        }
        let fixed = desired_outer_rect(hwnd, outer.left, outer.top);
        let _ = SetWindowPos(
            hwnd,
            HWND_TOP,
            fixed.left,
            fixed.top,
            fixed.right - fixed.left,
            fixed.bottom - fixed.top,
            SWP_NOZORDER | SWP_SHOWWINDOW,
        );
    }
}

/// Show + deminimize + foreground a Win32 HWND from any thread.
fn force_show_hwnd(hwnd: isize, placement: Option<WindowPlacement>) {
    unsafe {
        let _ = AllowSetForegroundWindow(GetCurrentProcessId());

        if let Some(mut wp) = placement {
            wp.length = std::mem::size_of::<WindowPlacement>() as u32;
            wp.flags |= WPF_ASYNCWINDOWPLACEMENT;
            wp.show_cmd = SW_SHOWNORMAL as u32;
            let w = wp.normal_position.right - wp.normal_position.left;
            let h = wp.normal_position.bottom - wp.normal_position.top;
            if w < 200 || h < 100 {
                let mut outer = Rect::default();
                let (l, t) = if GetWindowRect(hwnd, &mut outer) != 0 {
                    (outer.left, outer.top)
                } else {
                    (100, 100)
                };
                wp.normal_position = desired_outer_rect(hwnd, l, t);
            }
            let _ = SetWindowPlacement(hwnd, &wp);
        } else if IsIconic(hwnd) != 0 {
            ShowWindow(hwnd, SW_RESTORE);
        }

        ShowWindow(hwnd, SW_SHOWNORMAL);
        ShowWindow(hwnd, SW_SHOW);
        ShowWindow(hwnd, SW_RESTORE);
        enforce_client_size(hwnd);

        let _ = BringWindowToTop(hwnd);
        let _ = SetActiveWindow(hwnd);

        let fg = GetForegroundWindow();
        if fg != 0 && fg != hwnd {
            let fg_tid = GetWindowThreadProcessId(fg, std::ptr::null_mut());
            let this_tid = GetCurrentThreadId();
            if fg_tid != 0 && fg_tid != this_tid {
                AttachThreadInput(this_tid, fg_tid, 1);
                let _ = BringWindowToTop(hwnd);
                let _ = SetForegroundWindow(hwnd);
                let _ = SetActiveWindow(hwnd);
                AttachThreadInput(this_tid, fg_tid, 0);
            } else {
                let _ = SetForegroundWindow(hwnd);
            }
        } else {
            let _ = SetForegroundWindow(hwnd);
        }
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

// Silence unused when SWP_NOACTIVATE is kept for future tweaks.
#[allow(dead_code)]
const _SWP_NOACTIVATE: u32 = SWP_NOACTIVATE;
