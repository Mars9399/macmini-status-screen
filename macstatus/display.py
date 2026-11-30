"""ACK-paced drawer for the UsartGPU 400x240 panel."""

from __future__ import annotations

import glob
import os
import struct
import termios
import time
from typing import Optional

BAUD = 115200

PALETTE = {
    1: (232, 236, 240),
    2: (120, 132, 148),
    3: (0, 186, 214),
    4: (232, 148, 48),
    5: (56, 196, 110),
    7: (232, 72, 72),
    8: (28, 34, 42),
    9: (18, 22, 28),
    10: (48, 58, 70),
    11: (42, 52, 64),
    12: (12, 14, 18),
}

RINGS = (
    ("cpu", 68, 96, 34, 3, "CPU"),
    ("mem_pct", 200, 96, 34, 4, "内存"),
    ("disk_pct", 332, 96, 34, 5, "磁盘"),
)


def rgb565(rgb):
    r, g, b = rgb
    return ((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3)


def list_ports():
    found = sorted(glob.glob("/dev/cu.usbserial*") + glob.glob("/dev/cu.usbmodem*"))
    return found


def _ioctl(fd, req, buf):
    import fcntl

    return fcntl.ioctl(fd, req, buf)


def open_port(path: str) -> int:
    fd = os.open(path, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
    attrs = termios.tcgetattr(fd)
    attrs[0] = attrs[1] = attrs[3] = 0
    attrs[2] = termios.CS8 | termios.CREAD | termios.CLOCAL
    if hasattr(termios, "HUPCL"):
        attrs[2] &= ~termios.HUPCL
    attrs[6][termios.VMIN] = 0
    attrs[6][termios.VTIME] = 0
    termios.tcsetattr(fd, termios.TCSANOW, attrs)
    _ioctl(fd, 0x80045402, struct.pack("I", BAUD))
    flags = struct.unpack("I", _ioctl(fd, termios.TIOCMGET, struct.pack("I", 0)))[0]
    flags &= ~(termios.TIOCM_DTR | termios.TIOCM_RTS)
    _ioctl(fd, termios.TIOCMSET, struct.pack("I", flags))
    return fd


class Panel:
    def __init__(self, fd: int) -> None:
        self.fd = fd
        self.fails = 0
        self.sent = 0
        self._rings = {}

    def close(self) -> None:
        try:
            os.close(self.fd)
        except OSError:
            pass

    def _read_ok(self, seconds: float = 0.6) -> bool:
        acc = b""
        end = time.time() + seconds
        while time.time() < end:
            try:
                data = os.read(self.fd, 4096)
            except BlockingIOError:
                data = b""
            if data:
                acc += data
                if b"OK" in acc:
                    return True
            else:
                time.sleep(0.004)
        return False

    def go(self, cmd: str) -> bool:
        os.write(self.fd, cmd.encode("gbk", "ignore") + b"\r\n")
        self.sent += 1
        if self._read_ok():
            return True
        self.fails += 1
        time.sleep(0.04)
        return False

    def setup(self) -> None:
        self.go("STDM;")
        time.sleep(0.3)
        self.go("DR0;")
        for index, rgb in PALETTE.items():
            self.go(f"SCC({index},{rgb565(rgb)});")
        self.go("SBC(9);")
        self.go("CLS(9);")

    def label(self, x1: int, y: int, x2: int, text: str, color: int = 1, align: int = 0) -> None:
        safe = str(text).replace("'", "")[:22]
        self.go(f"LABL(16,{x1},{y},{x2},'{safe}',{color},{align});")

    def ring(self, key: str, cx: int, cy: int, radius: int, color: int, pct: float, center: str, caption: str) -> None:
        pct = max(0.0, min(100.0, float(pct)))
        bucket = int(round(pct / 5.0))
        if self._rings.get(key) == bucket:
            self.label(cx - 28, cy - 16, cx + 28, center, 1, 1)
            return
        self._rings[key] = bucket
        width = 7
        self.go(f"CIRF({cx},{cy},{radius + 3},9);")
        for i in range(width):
            rr = radius - i
            if rr > 0:
                self.go(f"CIR({cx},{cy},{rr},11);")
        steps = max(1, int(round(360 * pct / 100.0 / 5.0)))
        if pct >= 1:
            mid = radius - width / 2.0
            import math

            for n in range(steps):
                ang = -math.pi / 2 + (n + 0.5) * (2 * math.pi * (pct / 100.0) / steps)
                x = int(cx + mid * math.cos(ang) + 0.5)
                y = int(cy + mid * math.sin(ang) + 0.5)
                self.go(f"CIRF({x},{y},3,{color});")
        inner = radius - width - 2
        if inner > 6:
            self.go(f"CIRF({cx},{cy},{inner},8);")
        self.label(cx - 28, cy - 16, cx + 28, center, 1, 1)
        self.label(cx - 24, cy + 6, cx + 24, caption, 2, 1)

    def chrome(self, stats: dict) -> None:
        self.go("BOXF(0,0,399,26,8);")
        self.label(8, 5, 220, stats["host"], 1, 0)
        self.label(230, 5, 392, stats["uptime"], 2, 2)
        self.go("BOXF(8,168,392,228,8);")
        self.label(16, 172, 70, "下载", 2, 0)
        self.label(210, 172, 264, "上传", 2, 0)
        self.label(16, 194, 70, "读取", 2, 0)
        self.label(210, 194, 264, "写入", 2, 0)

    def values(self, stats: dict) -> None:
        self.label(230, 5, 392, stats["uptime"], 2, 2)
        self.label(72, 172, 190, f"{stats['down']:.1f} Mbps", 3, 0)
        self.label(266, 172, 388, f"{stats['up']:.1f} Mbps", 4, 0)
        self.label(72, 194, 190, f"{stats['disk_read']:.1f} MB/s", 1, 0)
        self.label(266, 194, 388, f"{stats['disk_write']:.1f} MB/s", 1, 0)
        thermal = "--" if stats["thermal"] is None else str(stats["thermal"])
        self.label(8, 214, 200, f"负载 {stats['load'][0]:.2f}", 1, 0)
        self.label(200, 214, 392, f"热度 {thermal}  {stats['pressure']}", 2, 2)

    def full(self, stats: dict) -> None:
        self._rings.clear()
        self.setup()
        self.chrome(stats)
        self.paint(stats, force_rings=True)

    def paint(self, stats: dict, force_rings: bool = False) -> None:
        if force_rings:
            self._rings.clear()
        self.ring("cpu", 68, 96, 34, 3, stats["cpu"], f"{stats['cpu']:.0f}%", "CPU")
        self.ring("mem_pct", 200, 96, 34, 4, stats["mem_pct"], f"{stats['mem_pct']:.0f}%", "内存")
        self.ring("disk_pct", 332, 96, 34, 5, stats["disk_pct"], f"{stats['disk_pct']:.0f}%", "磁盘")
        self.values(stats)


class DisplayService:
    def __init__(self) -> None:
        self.enabled = False
        self.port: Optional[str] = None
        self.error = ""
        self.frames = 0
        self.fails = 0
        self._panel: Optional[Panel] = None
        self._ready = False

    def configure(self, enabled: bool, port: Optional[str]) -> None:
        if not enabled:
            self.stop()
            self.enabled = False
            return
        if port and port != self.port:
            self.stop()
            self.port = port
        self.enabled = True
        self.port = port or self.port

    def stop(self) -> None:
        if self._panel:
            self._panel.close()
            self._panel = None
        self._ready = False

    def push(self, stats: dict) -> None:
        if not self.enabled or not self.port:
            return
        try:
            if self._panel is None:
                fd = open_port(self.port)
                self._panel = Panel(fd)
                self._panel.full(stats)
                self._ready = True
            else:
                self._panel.paint(stats)
            self.frames += 1
            self.fails = self._panel.fails
            self.error = ""
        except OSError as exc:
            self.error = str(exc)
            self.stop()
