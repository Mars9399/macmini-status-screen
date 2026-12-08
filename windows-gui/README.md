# macstatus-windows

Rust / egui Windows GUI for `macmini-status-screen`.

- Main window mirrors the 400×240 panel (wallpaper, rings, dock texts).
- **设定** covers Mac-aligned options: serial port, wallpaper, prevent-sleep / 无HDMI, display on/off, and all metric modes.
- Spawns the existing Go engine `usart-status.exe` with `gui-config.json` (no Python runtime).
- **System tray:** minimize or close hides the window (no taskbar button) and keeps an icon in the notification area. Left-click / double-click the icon or choose **显示** to restore (Win32 `ShowWindow` + `WINDOWPLACEMENT` / foreground from the tray callback — not egui-only repaint); **退出** quits. Serial push and keep-awake keep running while hidden.
- **DPI:** PE embeds a PerMonitorV2 application manifest; startup also calls `SetProcessDpiAwarenessContext`. Tray restore reasserts inner size `816×536` and native `pixels_per_point` so the glow surface is not left at a broken / low-res client size.

## Build

Needs a recent stable Rust (1.85+ recommended).

```bat
cd windows-gui
cargo build --release
```

Output: `windows-gui\target\release\macstatus-windows.exe`

Copy (optional) to `dist\windows\macstatus-windows.exe`.

## Run

Place next to repo layout so `gpu/MacStatus/pic/*.jpg` and `dist/windows-build/usart-status.exe` resolve, or run from the repo.

`host\gui_windows.py` is legacy / backup only — not the shipping entrypoint.
