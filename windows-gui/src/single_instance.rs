//! Windows single-instance guard for macstatus-windows.
//!
//! Named mutex prevents a second GUI. On conflict, restore/focus the existing
//! MacStatus HWND (including tray-hidden) then exit the new process cleanly.

#![cfg(windows)]

use std::ffi::OsStr;
use std::os::windows::ffi::OsStrExt;
use std::ptr;

const ERROR_ALREADY_EXISTS: u32 = 183;
const SW_RESTORE: i32 = 9;
const SW_SHOW: i32 = 5;
const SW_SHOWNORMAL: i32 = 1;

/// Global mutex name — Local\ so it stays on this session/desktop.
pub const MUTEX_NAME: &str = r"Local\MacStatus.Windows.GUI.SingleInstance";

/// Window title set in `main` / `ViewportBuilder::with_title`.
const WINDOW_TITLE: &str = "MacStatus";

#[link(name = "kernel32")]
extern "system" {
    fn CreateMutexW(attrs: *mut core::ffi::c_void, initial_owner: i32, name: *const u16) -> isize;
    fn CloseHandle(handle: isize) -> i32;
    fn GetLastError() -> u32;
}

#[link(name = "user32")]
extern "system" {
    fn EnumWindows(cb: Option<unsafe extern "system" fn(isize, isize) -> i32>, lparam: isize) -> i32;
    fn GetWindowTextW(hwnd: isize, lp: *mut u16, n: i32) -> i32;
    fn IsWindowVisible(hwnd: isize) -> i32;
    fn IsIconic(hwnd: isize) -> i32;
    fn ShowWindow(hwnd: isize, cmd: i32) -> i32;
    fn SetForegroundWindow(hwnd: isize) -> i32;
    fn BringWindowToTop(hwnd: isize) -> i32;
    fn SetActiveWindow(hwnd: isize) -> isize;
    fn AllowSetForegroundWindow(process_id: u32) -> i32;
    fn GetWindowThreadProcessId(hwnd: isize, pid: *mut u32) -> u32;
    fn GetForegroundWindow() -> isize;
    fn AttachThreadInput(id_attach: u32, id_attach_to: u32, attach: i32) -> i32;
}

#[link(name = "kernel32")]
extern "system" {
    fn GetCurrentThreadId() -> u32;
    fn GetCurrentProcessId() -> u32;
}

/// Holds the mutex for the process lifetime.
pub struct InstanceGuard {
    handle: isize,
}

impl Drop for InstanceGuard {
    fn drop(&mut self) {
        if self.handle != 0 && self.handle != -1 {
            unsafe {
                let _ = CloseHandle(self.handle);
            }
        }
    }
}

/// Acquire the single-instance mutex. `None` means another instance owns it.
pub fn try_acquire() -> Option<InstanceGuard> {
    let wide: Vec<u16> = OsStr::new(MUTEX_NAME)
        .encode_wide()
        .chain(std::iter::once(0))
        .collect();
    unsafe {
        let handle = CreateMutexW(ptr::null_mut(), 1, wide.as_ptr());
        if handle == 0 || handle == -1 {
            // Creation failed — allow launch rather than hard-block.
            return Some(InstanceGuard { handle: 0 });
        }
        if GetLastError() == ERROR_ALREADY_EXISTS {
            let _ = CloseHandle(handle);
            return None;
        }
        Some(InstanceGuard { handle })
    }
}

/// Find the existing MacStatus window and bring it to the foreground.
pub fn focus_existing() {
    let hwnd = find_macstatus_hwnd();
    let Some(hwnd) = hwnd else {
        return;
    };
    unsafe {
        let _ = AllowSetForegroundWindow(GetCurrentProcessId());
        if IsIconic(hwnd) != 0 {
            ShowWindow(hwnd, SW_RESTORE);
        }
        // Tray-hidden uses SW_HIDE — ShowWindow restores taskbar + client.
        ShowWindow(hwnd, SW_SHOWNORMAL);
        ShowWindow(hwnd, SW_SHOW);
        ShowWindow(hwnd, SW_RESTORE);
        let _ = BringWindowToTop(hwnd);
        let _ = SetActiveWindow(hwnd);

        let fg = GetForegroundWindow();
        if fg != 0 && fg != hwnd {
            let fg_tid = GetWindowThreadProcessId(fg, ptr::null_mut());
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

fn find_macstatus_hwnd() -> Option<isize> {
    let mut found: isize = 0;
    unsafe {
        let _ = EnumWindows(
            Some(enum_cb),
            &mut found as *mut isize as isize,
        );
    }
    if found == 0 {
        None
    } else {
        Some(found)
    }
}

unsafe extern "system" fn enum_cb(hwnd: isize, lparam: isize) -> i32 {
    let mut buf = [0u16; 256];
    let n = unsafe { GetWindowTextW(hwnd, buf.as_mut_ptr(), buf.len() as i32) };
    if n <= 0 {
        return 1;
    }
    let title = String::from_utf16_lossy(&buf[..n as usize]);
    if title != WINDOW_TITLE {
        return 1;
    }
    // Prefer a visible window; still accept hidden (tray) as fallback.
    let visible = unsafe { IsWindowVisible(hwnd) } != 0;
    let out = unsafe { &mut *(lparam as *mut isize) };
    if *out == 0 || visible {
        *out = hwnd;
        if visible {
            return 0; // stop
        }
    }
    1
}
