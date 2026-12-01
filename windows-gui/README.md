# macstatus-windows

Rust / egui Windows GUI for `macmini-status-screen`.

- Main window mirrors the 400×240 panel (wallpaper, rings, dock texts).
- **设定** covers Mac-aligned options: serial port, wallpaper, prevent-sleep / 无HDMI, display on/off, and all metric modes.
- Spawns the existing Go engine `usart-status.exe` with `gui-config.json` (no Python runtime).

## Build

```bat
cd windows-gui
cargo build --release
```

Output: `windows-gui\target\release\macstatus-windows.exe`

Copy (optional) to `dist\windows\macstatus-windows.exe`.

## Run

Place next to repo layout so `gpu/MacStatus/pic/*.jpg` and `dist/windows-build/usart-status.exe` resolve, or run from the repo.

`host\gui_windows.py` is legacy / backup only — not the shipping entrypoint.
