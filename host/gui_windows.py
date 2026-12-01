#!/usr/bin/env python3
"""LEGACY / BACKUP only — shipping Windows entry is Rust `windows-gui` (macstatus-windows.exe).

Windows UI: main view mirrors the 400×240 panel; settings hold Mac-aligned controls.
"""

from __future__ import annotations

import json
import platform
import socket
import subprocess
import sys
import time
from pathlib import Path
from tkinter import BooleanVar, Canvas, IntVar, StringVar, Tk, Toplevel, ttk
import tkinter as tk

try:
    import psutil
except ImportError:
    subprocess.check_call([sys.executable, "-m", "pip", "install", "psutil", "-q"])
    import psutil

try:
    from PIL import Image, ImageTk
except ImportError:
    subprocess.check_call([sys.executable, "-m", "pip", "install", "pillow", "-q"])
    from PIL import Image, ImageTk

try:
    import serial.tools.list_ports
except ImportError:
    subprocess.check_call([sys.executable, "-m", "pip", "install", "pyserial", "-q"])
    import serial.tools.list_ports

ROOT = Path(__file__).resolve().parents[1]
EXE = ROOT / "dist" / "windows-build" / "usart-status.exe"
if not EXE.exists():
    EXE = ROOT / "dist" / "windows" / "usart-status.exe"
CFG = ROOT / "dist" / "windows-build" / "gui-config.json"
PREFS = ROOT / "dist" / "windows-build" / "gui-prefs.json"
PIC_DIR = ROOT / "gpu" / "MacStatus" / "pic"
CFG.parent.mkdir(parents=True, exist_ok=True)

WALLPAPERS = [
    (1, "索诺玛地平线"),
    (2, "索诺玛"),
    (3, "蓝色"),
    (4, "紫色"),
    (5, "橙色"),
    (6, "默认航拍"),
]

# Mirror DisplayPrefs.swift Metric + defaults (Windows-capable subset keeps same keys).
METRICS = [
    ("cpu", "CPU", True),
    ("gpu", "GPU", True),
    ("memory", "内存", True),
    ("disk", "硬盘", True),
    ("net", "网络", True),
    ("swap", "交换", True),
    ("battery", "外设电池", True),
    ("host", "主机名", False),
    ("model", "型号", False),
    ("uptime", "运行时间", False),
    ("pressure", "内存压力", False),
    ("diskIO", "磁盘读写", False),
    ("load", "负载", False),
    ("ip", "地址", False),
    ("top", "最高进程", False),
    ("cores", "核数", False),
]

DEFAULT_MODE = {
    "cpu": "gauge",
    "gpu": "gauge",
    "memory": "gauge",
    "disk": "gauge",
    "net": "gauge",
    "swap": "text",
    "battery": "text",
    "host": "text",
    "model": "off",
    "uptime": "text",
    "pressure": "text",
    "diskIO": "off",
    "load": "text",
    "ip": "text",
    "top": "text",
    "cores": "off",
}

RING_COLORS = ["#00bad6", "#e89430", "#38c46e", "#5a96ff", "#e84848"]
GAUGE_CENTERS = [52, 126, 200, 274, 348]
PANEL_W, PANEL_H = 400, 240
SCALE = 2  # main canvas = 800×480

ES_CONTINUOUS = 0x80000000
ES_SYSTEM_REQUIRED = 0x00000001
ES_DISPLAY_REQUIRED = 0x00000002

LABEL_TO_STYLE = {"关": "off", "仪表": "gauge", "文字": "text"}
STYLE_TO_LABEL = {"off": "关", "gauge": "仪表", "text": "文字"}


def set_prevent_sleep(enabled: bool) -> None:
    import ctypes

    flags = ES_CONTINUOUS
    if enabled:
        flags |= ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED
    ctypes.windll.kernel32.SetThreadExecutionState(flags)


def gauge_centers(count: int) -> list[int]:
    all_c = GAUGE_CENTERS
    count = max(0, min(count, 5))
    if count == 0:
        return []
    if count == 1:
        return [all_c[2]]
    if count == 2:
        return [all_c[1], all_c[3]]
    if count == 3:
        return [all_c[0], all_c[2], all_c[4]]
    if count == 4:
        return [all_c[0], all_c[1], all_c[3], all_c[4]]
    return all_c[:count]


def machine_model() -> str:
    try:
        out = subprocess.check_output(
            ["wmic", "computersystem", "get", "model"],
            text=True,
            stderr=subprocess.DEVNULL,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
        )
        lines = [ln.strip() for ln in out.splitlines() if ln.strip() and ln.strip().lower() != "model"]
        if lines:
            return lines[0]
    except Exception:
        pass
    return platform.machine() or "PC"


class App(Tk):
    def __init__(self) -> None:
        super().__init__()
        self.title("MacStatus")
        self.geometry(f"{PANEL_W * SCALE + 16}x{PANEL_H * SCALE + 44}")
        self.configure(bg="#0c1014")
        self.resizable(False, False)

        self.proc: subprocess.Popen | None = None
        self.port = StringVar(value="COM11")
        self.wallpaper = IntVar(value=1)
        self.display_on = BooleanVar(value=False)
        self.prevent_sleep = BooleanVar(value=True)
        self.mode = dict(DEFAULT_MODE)
        self.sample = self._empty_sample()
        self._photo = None
        self._net_prev = None
        self._net_prev_t = time.time()
        self._disk_prev = None
        self._disk_prev_t = time.time()
        self._model = machine_model()
        self._cpu_primed = False

        self._load_prefs()
        self._build_main()
        self.refresh_ports()
        set_prevent_sleep(bool(self.prevent_sleep.get()))
        psutil.cpu_percent(interval=None)
        self.after(200, self._tick)
        self.protocol("WM_DELETE_WINDOW", self.on_close)

    def _empty_sample(self) -> dict:
        return {
            "host": "Windows",
            "model": "",
            "cpu": 0.0,
            "gpu": 0.0,
            "memory": 0.0,
            "disk": 0.0,
            "net": 0.0,
            "swap": 0.0,
            "battery": 0.0,
            "mem_text": "",
            "net_text": "",
            "load": "0.00",
            "ip": "",
            "uptime": "",
            "pressure": "",
            "disk_io": "",
            "cores": "",
            "top": "",
            "battery_text": "无",
        }

    def _build_main(self) -> None:
        # Thin chrome: only Settings entry; no help / status copy on the main surface.
        top = tk.Frame(self, bg="#0c1014", height=28)
        top.pack(fill="x", padx=4, pady=(4, 0))
        top.pack_propagate(False)
        ttk.Button(top, text="设定", command=self.open_settings, width=8).pack(side="right", pady=2)

        self.canvas = Canvas(
            self,
            width=PANEL_W * SCALE,
            height=PANEL_H * SCALE,
            bg="#12161c",
            highlightthickness=0,
        )
        self.canvas.pack(padx=4, pady=4)

    def _load_prefs(self) -> None:
        if not PREFS.exists():
            return
        try:
            raw = json.loads(PREFS.read_text(encoding="utf-8"))
        except Exception:
            return
        self.port.set(raw.get("port", self.port.get()))
        self.wallpaper.set(int(raw.get("wallpaper", 1)))
        self.prevent_sleep.set(bool(raw.get("prevent_sleep", True)))
        mode = raw.get("mode") or {}
        for key, _title, _can in METRICS:
            if key in mode:
                self.mode[key] = mode[key]

    def _save_prefs(self) -> None:
        PREFS.write_text(
            json.dumps(
                {
                    "port": self.port.get(),
                    "wallpaper": int(self.wallpaper.get()),
                    "prevent_sleep": bool(self.prevent_sleep.get()),
                    "mode": self.mode,
                },
                ensure_ascii=False,
                indent=2,
            ),
            encoding="utf-8",
        )

    def refresh_ports(self) -> list[str]:
        ports = [p.device for p in serial.tools.list_ports.comports()]
        if not ports:
            ports = ["COM11", "COM3"]
        if self.port.get() not in ports:
            self.port.set(ports[0])
        return ports

    def gauges_and_texts(self) -> tuple[list[str], list[str]]:
        gauges: list[str] = []
        texts: list[str] = []
        for key, _title, can_gauge in METRICS:
            style = self.mode.get(key, "off")
            if style == "gauge" and can_gauge and len(gauges) < 5:
                gauges.append(key)
            elif style == "gauge" and (not can_gauge or len(gauges) >= 5):
                texts.append(key)
            elif style == "text":
                texts.append(key)
        if not gauges:
            gauges = ["cpu", "gpu", "memory", "disk", "net"]
        return gauges, texts

    def write_config(self) -> None:
        gauges, texts = self.gauges_and_texts()
        # host/model drawn in chrome separately; engine textOf also accepts host.
        texts = [t for t in texts if t not in ("host",)]
        cfg = {
            "port": self.port.get(),
            "wallpaper": int(self.wallpaper.get()),
            "gauges": gauges,
            "texts": texts,
            "interval": 1000,
        }
        CFG.write_text(json.dumps(cfg, ensure_ascii=False, indent=2), encoding="utf-8")
        self._save_prefs()

    def start_display(self) -> None:
        if not EXE.exists():
            return
        self.stop_display()
        self.write_config()
        flags = getattr(subprocess, "CREATE_NO_WINDOW", 0)
        self.proc = subprocess.Popen(
            [str(EXE), "-config", str(CFG)],
            cwd=str(EXE.parent),
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            creationflags=flags,
        )
        self.display_on.set(True)

    def stop_display(self) -> None:
        if self.proc and self.proc.poll() is None:
            self.proc.terminate()
            try:
                self.proc.wait(timeout=2)
            except Exception:
                self.proc.kill()
        self.proc = None
        self.display_on.set(False)

    def restart_if_running(self) -> None:
        if self.display_on.get():
            self.start_display()

    def open_settings(self) -> None:
        win = Toplevel(self)
        win.title("设定")
        win.geometry("460x620")
        win.configure(bg="#1c222a")
        win.transient(self)
        win.grab_set()

        outer = ttk.Frame(win, padding=8)
        outer.pack(fill="both", expand=True)

        # Scrollable body (Mac DisplayOptions has many metric rows).
        canvas = Canvas(outer, highlightthickness=0, bg="#1c222a")
        scroll = ttk.Scrollbar(outer, orient="vertical", command=canvas.yview)
        body = ttk.Frame(canvas)
        body.bind("<Configure>", lambda e: canvas.configure(scrollregion=canvas.bbox("all")))
        canvas.create_window((0, 0), window=body, anchor="nw")
        canvas.configure(yscrollcommand=scroll.set)
        canvas.pack(side="left", fill="both", expand=True)
        scroll.pack(side="right", fill="y")

        def _wheel(event: tk.Event) -> None:
            canvas.yview_scroll(int(-event.delta / 120), "units")

        canvas.bind_all("<MouseWheel>", _wheel)

        ttk.Label(body, text="串口").grid(row=0, column=0, sticky="w")
        ports = self.refresh_ports()
        port_box = ttk.Combobox(body, textvariable=self.port, values=ports, state="readonly", width=22)
        port_box.grid(row=0, column=1, sticky="we", padx=6)
        ttk.Button(body, text="刷新", command=lambda: port_box.configure(values=self.refresh_ports())).grid(
            row=0, column=2
        )

        ttk.Label(body, text="壁纸").grid(row=1, column=0, sticky="w", pady=(8, 0))
        wall_var = StringVar(value=f"{self.wallpaper.get()} · {dict(WALLPAPERS)[int(self.wallpaper.get())]}")
        wall = ttk.Combobox(
            body,
            textvariable=wall_var,
            values=[f"{i} · {n}" for i, n in WALLPAPERS],
            state="readonly",
            width=22,
        )
        wall.grid(row=1, column=1, columnspan=2, sticky="we", padx=6, pady=(8, 0))

        sleep_var = BooleanVar(value=self.prevent_sleep.get())
        ttk.Checkbutton(body, text="防休眠 / 无HDMI（保持系统与显示器清醒）", variable=sleep_var).grid(
            row=2, column=0, columnspan=3, sticky="w", pady=(10, 4)
        )

        display_var = BooleanVar(value=self.display_on.get())
        ttk.Checkbutton(body, text="副屏开", variable=display_var).grid(
            row=3, column=0, columnspan=3, sticky="w", pady=(4, 8)
        )

        ttk.Label(body, text="副屏项目（圆环最多 5 个；第 6 个仪表自动改文字）").grid(
            row=4, column=0, columnspan=3, sticky="w"
        )
        mode_vars: dict[str, StringVar] = {}
        row = 5
        for key, title, can_gauge in METRICS:
            ttk.Label(body, text=title, width=12).grid(row=row, column=0, sticky="w", pady=2)
            values = ["关", "仪表", "文字"] if can_gauge else ["关", "文字"]
            var = StringVar(value=STYLE_TO_LABEL.get(self.mode.get(key, "off"), "关"))
            mode_vars[key] = var
            ttk.Combobox(body, textvariable=var, values=values, state="readonly", width=10).grid(
                row=row, column=1, sticky="w", padx=6, pady=2
            )
            row += 1

        def apply_and_close() -> None:
            canvas.unbind_all("<MouseWheel>")
            self.port.set(port_box.get())
            try:
                self.wallpaper.set(int(wall_var.get().split("·", 1)[0].strip()))
            except Exception:
                pass
            self.prevent_sleep.set(bool(sleep_var.get()))
            set_prevent_sleep(bool(sleep_var.get()))
            gauges = 0
            for key, _title, can_gauge in METRICS:
                style = LABEL_TO_STYLE.get(mode_vars[key].get(), "off")
                if style == "gauge":
                    if not can_gauge or gauges >= 5:
                        style = "text"
                    else:
                        gauges += 1
                self.mode[key] = style
            self.write_config()
            want_on = bool(display_var.get())
            if want_on and not self.display_on.get():
                self.start_display()
            elif not want_on and self.display_on.get():
                self.stop_display()
            elif want_on:
                self.restart_if_running()
            win.destroy()

        def cancel() -> None:
            canvas.unbind_all("<MouseWheel>")
            win.destroy()

        btns = ttk.Frame(body)
        btns.grid(row=row, column=0, columnspan=3, sticky="e", pady=12)
        ttk.Button(btns, text="取消", command=cancel).pack(side="right", padx=4)
        ttk.Button(btns, text="应用", command=apply_and_close).pack(side="right")
        win.protocol("WM_DELETE_WINDOW", cancel)

    def collect(self) -> None:
        s = self.sample
        s["host"] = socket.gethostname().split(".")[0]
        s["model"] = self._model
        s["cpu"] = float(psutil.cpu_percent(interval=None))
        vm = psutil.virtual_memory()
        s["memory"] = float(vm.percent)
        s["mem_text"] = f"{vm.used/1e9:.1f}/{vm.total/1e9:.1f}G"
        swap = psutil.swap_memory()
        s["swap"] = float(swap.percent)
        try:
            du = psutil.disk_usage("C:\\")
            s["disk"] = float(du.percent)
        except Exception:
            s["disk"] = 0.0
        s["gpu"] = 0.0
        s["cores"] = str(psutil.cpu_count() or 0)
        try:
            load = psutil.getloadavg()  # type: ignore[attr-defined]
            s["load"] = f"{load[0]:.2f} {load[1]:.2f} {load[2]:.2f}"
        except Exception:
            s["load"] = f"{s['cpu']/100:.2f}"
        boot = time.time() - psutil.boot_time()
        h = int(boot // 3600)
        m = int((boot % 3600) // 60)
        s["uptime"] = f"{h:02d}:{m:02d}" if h < 24 else f"{h//24}天 {h%24:02d}:{m:02d}"
        s["pressure"] = "正常" if s["memory"] < 80 else ("警告" if s["memory"] < 95 else "临界")

        now = time.time()
        io = psutil.net_io_counters()
        if self._net_prev is None:
            down = up = 0.0
        else:
            dt = max(0.2, now - self._net_prev_t)
            down = (io.bytes_recv - self._net_prev.bytes_recv) * 8 / dt / 1e6
            up = (io.bytes_sent - self._net_prev.bytes_sent) * 8 / dt / 1e6
        self._net_prev = io
        self._net_prev_t = now
        s["net"] = min(100.0, (down + up) * 5)
        s["net_text"] = f"↓{down:.1f} ↑{up:.1f}"

        try:
            dio = psutil.disk_io_counters()
            if self._disk_prev is None:
                r_mb = w_mb = 0.0
            else:
                dt = max(0.2, now - self._disk_prev_t)
                r_mb = (dio.read_bytes - self._disk_prev.read_bytes) / dt / 1e6
                w_mb = (dio.write_bytes - self._disk_prev.write_bytes) / dt / 1e6
            self._disk_prev = dio
            self._disk_prev_t = now
            s["disk_io"] = f"{r_mb:.1f}/{w_mb:.1f}"
        except Exception:
            s["disk_io"] = ""

        s["ip"] = ""
        for addrs in psutil.net_if_addrs().values():
            for a in addrs:
                if getattr(a.family, "name", "") == "AF_INET" and not a.address.startswith("127."):
                    s["ip"] = a.address
                    break
            if s["ip"]:
                break

        # top process
        top_name, top_cpu = "", 0.0
        try:
            for proc in psutil.process_iter(["name", "cpu_percent"]):
                pct = float(proc.info["cpu_percent"] or 0.0)
                name = proc.info["name"] or ""
                if name and pct > top_cpu and name.lower() not in ("system idle process", "idle"):
                    top_cpu = pct
                    top_name = name[:16]
        except Exception:
            pass
        s["top"] = f"{top_name} {top_cpu:.0f}%" if top_name else ""

        # battery / peripherals — Windows has no BLE battery list like Mac; expose system battery if any.
        try:
            bat = psutil.sensors_battery()
            if bat is None:
                s["battery"] = 0.0
                s["battery_text"] = "无"
            else:
                s["battery"] = float(bat.percent)
                plug = "充电" if bat.power_plugged else "电池"
                s["battery_text"] = f"{plug} {bat.percent:.0f}%"
        except Exception:
            s["battery"] = 0.0
            s["battery_text"] = "无"

    def _pct_label(self, key: str) -> tuple[float, str]:
        s = self.sample
        if key == "cpu":
            return s["cpu"], f"{s['cpu']:.0f}%"
        if key == "gpu":
            return s["gpu"], f"{s['gpu']:.0f}%"
        if key == "memory":
            return s["memory"], f"{s['memory']:.0f}%"
        if key == "disk":
            return s["disk"], f"{s['disk']:.0f}%"
        if key == "net":
            return s["net"], f"{s['net']:.0f}%"
        if key == "swap":
            return s["swap"], f"{s['swap']:.0f}%"
        if key == "battery":
            return s["battery"], f"{s['battery']:.0f}%"
        return 0.0, "0%"

    def _text_value(self, key: str) -> str:
        s = self.sample
        mapping = {
            "cpu": f"{s['cpu']:.0f}%",
            "gpu": f"{s['gpu']:.0f}%",
            "memory": s["mem_text"],
            "disk": f"{s['disk']:.0f}%",
            "net": s["net_text"],
            "swap": f"{s['swap']:.0f}%",
            "battery": s["battery_text"],
            "load": s["load"],
            "ip": s["ip"],
            "uptime": s["uptime"],
            "pressure": s["pressure"],
            "diskIO": s["disk_io"],
            "cores": s["cores"],
            "host": s["host"],
            "model": s["model"],
            "top": s["top"],
        }
        return mapping.get(key, "")

    def _title(self, key: str) -> str:
        for k, title, _ in METRICS:
            if k == key:
                return title
        return key

    def paint(self) -> None:
        c = self.canvas
        c.delete("all")
        sc = SCALE
        pic = PIC_DIR / f"{int(self.wallpaper.get())}.jpg"
        if pic.exists():
            im = Image.open(pic).convert("RGB").resize((PANEL_W * sc, PANEL_H * sc), Image.Resampling.LANCZOS)
            self._photo = ImageTk.PhotoImage(im)
            c.create_image(0, 0, anchor="nw", image=self._photo)
        else:
            c.create_rectangle(0, 0, PANEL_W * sc, PANEL_H * sc, fill="#12161c", outline="")

        # top chrome — mirrors panel host / HDMI strip
        c.create_rectangle(0, 0, PANEL_W * sc, 34 * sc, fill="#1c222a", outline="")
        host = self.sample["host"] if self.mode.get("host") != "off" else ""
        c.create_text(8 * sc, 17 * sc, text=host, anchor="w", fill="#e8ecf0", font=("Segoe UI", 11, "bold"))
        c.create_text((PANEL_W - 8) * sc, 17 * sc, text="HDMI", anchor="e", fill="#e8ecf0", font=("Segoe UI", 11))

        gauges, texts = self.gauges_and_texts()
        centers = gauge_centers(len(gauges))
        radius = 32 * sc
        cy = 88 * sc
        for i, key in enumerate(gauges):
            if i >= len(centers):
                break
            cx = centers[i] * sc
            pct, label = self._pct_label(key)
            color = RING_COLORS[i % len(RING_COLORS)]
            c.create_oval(cx - radius, cy - radius, cx + radius, cy + radius, outline="#2a343f", width=6)
            extent = -max(0.0, min(100.0, pct)) * 3.6
            c.create_arc(
                cx - radius,
                cy - radius,
                cx + radius,
                cy + radius,
                start=90,
                extent=extent,
                style="arc",
                outline=color,
                width=6,
            )
            inner = radius - 14
            c.create_oval(cx - inner, cy - inner, cx + inner, cy + inner, fill="#1c222a", outline="")
            c.create_text(cx, cy, text=label, fill="#e8ecf0", font=("Segoe UI", 10, "bold"))
            title = self._title(key)
            c.create_rectangle(cx - 28, cy + radius + 4, cx + 28, cy + radius + 22, fill="#1c222a", outline="")
            c.create_text(cx, cy + radius + 13, text=title, fill="#a0aab8", font=("Segoe UI", 9))

        c.create_rectangle(6 * sc, 156 * sc, 393 * sc, 234 * sc, fill="#1c222a", outline="")
        texts = [t for t in texts if t != "host"]
        columns = [14, 206]
        row = 0
        for key in texts:
            x = columns[row % 2] * sc
            y = (164 + (row // 2) * 22) * sc
            if y > 220 * sc:
                break
            c.create_text(x, y, text=self._title(key), anchor="nw", fill="#a0aab8", font=("Segoe UI", 9))
            c.create_text(x + 78 * sc, y, text=self._text_value(key), anchor="nw", fill="#e8ecf0", font=("Segoe UI", 9))
            row += 1

        if self.display_on.get() and self.proc and self.proc.poll() is not None:
            self.display_on.set(False)
            self.proc = None

    def _tick(self) -> None:
        self.collect()
        self.paint()
        self.after(1000, self._tick)

    def on_close(self) -> None:
        set_prevent_sleep(False)
        self.stop_display()
        self._save_prefs()
        self.destroy()


def main() -> None:
    App().mainloop()


if __name__ == "__main__":
    main()
