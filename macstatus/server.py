"""Local control app for the Mac mini status panel."""

from __future__ import annotations

import json
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlparse

from macstatus.collector import Sampler
from macstatus.display import DisplayService, list_ports
from macstatus.headless import Headless

ROOT = Path(__file__).resolve().parents[1]
STATIC = Path(__file__).resolve().parent / "static"
HOST = "127.0.0.1"
PORT = 8770

sampler = Sampler()
display = DisplayService()
headless = Headless()
latest = {}
lock = threading.Lock()
stop_event = threading.Event()


def snapshot() -> dict:
    with lock:
        stats = dict(latest)
    return {
        "stats": stats,
        "ports": list_ports(),
        "display": {
            "enabled": display.enabled,
            "port": display.port,
            "error": display.error,
            "frames": display.frames,
            "fails": display.fails,
        },
        "headless": headless.status(),
    }


def loop() -> None:
    while not stop_event.is_set():
        stats = sampler.sample()
        with lock:
            latest.clear()
            latest.update(stats)
        try:
            display.push(stats)
        except Exception as exc:  # keep the sampler alive if the panel stalls
            display.error = str(exc)
            display.stop()
        stop_event.wait(2.5)


class Handler(BaseHTTPRequestHandler):
    def log_message(self, fmt: str, *args) -> None:
        return

    def _json(self, code: int, payload: dict) -> None:
        data = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def _file(self, path: Path, content_type: str) -> None:
        data = path.read_bytes()
        self.send_response(200)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self) -> None:
        path = urlparse(self.path).path
        if path == "/api/status":
            self._json(200, snapshot())
            return
        if path in ("/", "/index.html"):
            self._file(STATIC / "index.html", "text/html; charset=utf-8")
            return
        if path == "/app.js":
            self._file(STATIC / "app.js", "text/javascript; charset=utf-8")
            return
        if path == "/app.css":
            self._file(STATIC / "app.css", "text/css; charset=utf-8")
            return
        self.send_error(404)

    def do_POST(self) -> None:
        path = urlparse(self.path).path
        length = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(length) if length else b"{}"
        try:
            body = json.loads(raw.decode("utf-8") or "{}")
        except json.JSONDecodeError:
            self._json(400, {"error": "请求格式不正确"})
            return
        if path == "/api/display":
            enabled = bool(body.get("enabled"))
            port = body.get("port") or None
            display.configure(enabled, port)
            self._json(200, snapshot())
            return
        if path == "/api/headless":
            if body.get("enabled"):
                headless.enable()
            else:
                headless.disable()
            self._json(200, snapshot())
            return
        self.send_error(404)


def serve(host: str = HOST, port: int = PORT) -> None:
    worker = threading.Thread(target=loop, name="stats", daemon=True)
    worker.start()
    httpd = ThreadingHTTPServer((host, port), Handler)
    print(f"http://{host}:{port}", flush=True)
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        stop_event.set()
        display.stop()
        headless.disable()
        httpd.server_close()
