"""Sample Mac mini stats in the spirit of the Stats menu bar."""

from __future__ import annotations

import os
import socket
import subprocess
import time
from typing import Optional

import psutil


def _sysctl(name: str) -> Optional[str]:
    try:
        out = subprocess.check_output(
            ["sysctl", "-n", name], text=True, timeout=1, stderr=subprocess.DEVNULL
        ).strip()
    except (subprocess.SubprocessError, OSError):
        return None
    return out or None


def _fmt_uptime(seconds: float) -> str:
    seconds = max(0, int(seconds))
    days, rem = divmod(seconds, 86400)
    hours, rem = divmod(rem, 3600)
    mins = rem // 60
    if days:
        return f"{days}天 {hours:02d}:{mins:02d}"
    return f"{hours:02d}:{mins:02d}"


def _fmt_bytes(n: float) -> str:
    n = float(n)
    for unit in ("B", "KB", "MB", "GB", "TB"):
        if abs(n) < 1024 or unit == "TB":
            if unit == "B":
                return f"{int(n)} {unit}"
            return f"{n:.1f} {unit}"
        n /= 1024
    return f"{n:.1f} TB"


class Sampler:
    def __init__(self) -> None:
        self._t = time.time()
        self._net = psutil.net_io_counters()
        self._disk = psutil.disk_io_counters()
        psutil.cpu_percent(interval=None, percpu=True)

    def sample(self) -> dict:
        now = time.time()
        dt = max(0.2, now - self._t)
        per = psutil.cpu_percent(interval=None, percpu=True) or [0.0]
        cpu = sum(per) / len(per)
        freq = psutil.cpu_freq()
        freq_mhz = round(freq.current) if freq and freq.current and freq.current >= 100 else None
        mem = psutil.virtual_memory()
        swap = psutil.swap_memory()
        disk = psutil.disk_usage("/")
        dio = psutil.disk_io_counters()
        nio = psutil.net_io_counters()
        load = os.getloadavg()

        down = max(0.0, (nio.bytes_recv - self._net.bytes_recv) / dt)
        up = max(0.0, (nio.bytes_sent - self._net.bytes_sent) / dt)
        read_b = max(0.0, (dio.read_bytes - self._disk.read_bytes) / dt) if dio and self._disk else 0.0
        write_b = max(0.0, (dio.write_bytes - self._disk.write_bytes) / dt) if dio and self._disk else 0.0
        self._t = now
        self._net = nio
        self._disk = dio

        thermal = _sysctl("machdep.xcpm.cpu_thermal_level")
        pressure = _sysctl("kern.memorystatus_vm_pressure_level")
        model = _sysctl("hw.model") or ""
        pressure_name = {"1": "正常", "2": "警告", "4": "临界"}.get(pressure or "", "未知")

        procs = []
        for proc in psutil.process_iter(["pid", "name", "cpu_percent", "memory_percent"]):
            try:
                info = proc.info
            except (psutil.Error, OSError):
                continue
            procs.append(
                {
                    "pid": info.get("pid"),
                    "name": info.get("name") or "?",
                    "cpu": round(float(info.get("cpu_percent") or 0), 1),
                    "mem": round(float(info.get("memory_percent") or 0), 1),
                }
            )
        procs.sort(key=lambda item: item["cpu"], reverse=True)

        return {
            "host": socket.gethostname().split(".")[0],
            "model": model,
            "uptime": _fmt_uptime(now - psutil.boot_time()),
            "cpu": round(cpu, 1),
            "cores": [round(v, 1) for v in per],
            "freq": freq_mhz,
            "load": [round(v, 2) for v in load],
            "mem_pct": round(mem.percent, 1),
            "mem_used": _fmt_bytes(mem.used),
            "mem_total": _fmt_bytes(mem.total),
            "swap_pct": round(swap.percent, 1),
            "pressure": pressure_name,
            "disk_pct": round(disk.percent, 1),
            "disk_used": _fmt_bytes(disk.used),
            "disk_free": _fmt_bytes(disk.free),
            "disk_total": _fmt_bytes(disk.total),
            "disk_read": round(read_b / 1_000_000, 2),
            "disk_write": round(write_b / 1_000_000, 2),
            "down": round(down * 8 / 1_000_000, 2),
            "up": round(up * 8 / 1_000_000, 2),
            "thermal": int(thermal) if thermal and thermal.isdigit() else None,
            "top": procs[:5],
        }
