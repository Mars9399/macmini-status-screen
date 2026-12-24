# macstatus-windows

Rust / egui Windows GUI for `macmini-status-screen`.

- Main window mirrors the 400×240 GPU36ATP panel (wallpaper, rings, dock texts). Click the preview to switch wallpaper / ring metrics the same way panel touch does.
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

## Run (portable)

Ship the whole `dist\windows-build` folder. Required side-by-side:

- `macstatus-windows.exe`
- `usart-status.exe`

The GUI resolves the engine **next to itself** first, then falls back to a full repo checkout (`gpu/MacStatus/pic/...`). It never hard-codes a machine path. Release builds use `+crt-static` so `VCRUNTIME140.dll` is not required on target PCs.

If 「副屏开」 refuses to stay checked, the settings page shows the reason (missing engine, no COM port, or serial open failure from `engine-stderr.log`).

`host\gui_windows.py` is legacy / backup only — not the shipping entrypoint.
