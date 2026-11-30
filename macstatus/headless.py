"""Keep a Mac mini awake and drawing a framebuffer with no HDMI cable."""

from __future__ import annotations

import ctypes
import select
import subprocess
import threading
from pathlib import Path
from typing import Optional

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "native" / "vdisplay.m"
BIN = ROOT / "native" / "vdisplay"

ASSERTIONS = (
    "PreventUserIdleSystemSleep",
    "PreventUserIdleDisplaySleep",
    "NoIdleSleepAssertion",
    "PreventSystemSleep",
)


def _cf_string(text: str):
    cf = ctypes.cdll.LoadLibrary("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
    cf.CFStringCreateWithCString.restype = ctypes.c_void_p
    cf.CFStringCreateWithCString.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_uint32]
    return cf.CFStringCreateWithCString(None, text.encode("utf-8"), 0x08000100)


class Headless:
    def __init__(self) -> None:
        self.enabled = False
        self.display_id: Optional[int] = None
        self.error = ""
        self.assertions = 0
        self._ids = []
        self._proc: Optional[subprocess.Popen] = None
        self._lock = threading.Lock()

    def status(self) -> dict:
        alive = self._proc is not None and self._proc.poll() is None
        return {
            "enabled": self.enabled and (alive or self.assertions > 0),
            "displayId": self.display_id,
            "assertions": self.assertions,
            "virtualDisplay": alive,
            "error": self.error,
        }

    def _acquire(self) -> None:
        iokit = ctypes.cdll.LoadLibrary("/System/Library/Frameworks/IOKit.framework/IOKit")
        iokit.IOPMAssertionCreateWithName.restype = ctypes.c_int32
        iokit.IOPMAssertionCreateWithName.argtypes = [
            ctypes.c_void_p,
            ctypes.c_uint32,
            ctypes.c_void_p,
            ctypes.POINTER(ctypes.c_uint32),
        ]
        self._ids = []
        for name in ASSERTIONS:
            assertion_id = ctypes.c_uint32(0)
            rc = iokit.IOPMAssertionCreateWithName(
                _cf_string(name),
                255,
                _cf_string("Mac mini status display"),
                ctypes.byref(assertion_id),
            )
            if rc == 0:
                self._ids.append(assertion_id.value)
        self.assertions = len(self._ids)

    def _release(self) -> None:
        if not self._ids:
            self.assertions = 0
            return
        iokit = ctypes.cdll.LoadLibrary("/System/Library/Frameworks/IOKit.framework/IOKit")
        iokit.IOPMAssertionRelease.argtypes = [ctypes.c_uint32]
        iokit.IOPMAssertionRelease.restype = ctypes.c_int32
        for assertion_id in self._ids:
            iokit.IOPMAssertionRelease(assertion_id)
        self._ids = []
        self.assertions = 0

    def _ensure_bin(self) -> None:
        if BIN.exists() and SRC.exists() and BIN.stat().st_mtime >= SRC.stat().st_mtime:
            return
        BIN.parent.mkdir(parents=True, exist_ok=True)
        subprocess.check_call(
            [
                "clang",
                "-fobjc-arc",
                "-framework",
                "Foundation",
                "-framework",
                "CoreGraphics",
                str(SRC),
                "-o",
                str(BIN),
            ]
        )

    def _start_display(self) -> None:
        self._ensure_bin()
        self._proc = subprocess.Popen(
            [str(BIN), "1920", "1080", "0"],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        assert self._proc.stdout is not None
        ready, _, _ = select.select([self._proc.stdout], [], [], 8)
        line = self._proc.stdout.readline().strip() if ready else ""
        if line.startswith("READY"):
            parts = line.split()
            self.display_id = int(parts[1]) if len(parts) > 1 else 0
            self.error = ""
            return
        err = ""
        if self._proc.stderr:
            err = self._proc.stderr.read().strip()
        self.error = err or line or "虚拟显示器创建失败"
        self._stop_display()

    def _stop_display(self) -> None:
        proc = self._proc
        self._proc = None
        self.display_id = None
        if proc and proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=2)
            except subprocess.TimeoutExpired:
                proc.kill()

    def enable(self) -> dict:
        with self._lock:
            self.enabled = True
            try:
                self._acquire()
            except OSError as exc:
                self.error = str(exc)
            try:
                if self._proc is None or self._proc.poll() is not None:
                    self._start_display()
            except (subprocess.SubprocessError, OSError) as exc:
                self.error = str(exc)
            return self.status()

    def disable(self) -> dict:
        with self._lock:
            self.enabled = False
            self._stop_display()
            self._release()
            self.error = ""
            return self.status()
