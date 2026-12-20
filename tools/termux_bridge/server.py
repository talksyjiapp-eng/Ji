#!/usr/bin/env python3
import json
import os
import subprocess
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HOST = "127.0.0.1"
PORT = int(os.environ.get("JI_BRIDGE_PORT", "8765"))
BLOCKED = ("rm -rf /", "mkfs", ":(){", "shutdown", "reboot")

class Handler(BaseHTTPRequestHandler):
    def _send(self, code, payload):
        body = json.dumps(payload).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/health":
            self._send(200, {"ok": True, "service": "ji-termux-bridge", "port": PORT})
        else:
            self._send(404, {"ok": False, "error": "not_found"})

    def do_POST(self):
        if self.path != "/run":
            self._send(404, {"ok": False, "error": "not_found"})
            return
        length = int(self.headers.get("Content-Length", "0"))
        raw = self.rfile.read(length).decode("utf-8", errors="replace")
        try:
            cmd = (json.loads(raw).get("cmd") or "").strip()
        except Exception:
            self._send(400, {"ok": False, "error": "invalid_json"})
            return
        if not cmd or any(b in cmd for b in BLOCKED):
            self._send(403, {"ok": False, "error": "blocked_or_empty_cmd"})
            return
        t0 = time.time()
        try:
            proc = subprocess.run(cmd, shell=True, capture_output=True, text=True, timeout=25)
            self._send(200, {
                "ok": proc.returncode == 0,
                "exit_code": proc.returncode,
                "stdout_tail": proc.stdout[-1500:],
                "stderr_tail": proc.stderr[-1500:],
                "duration_ms": int((time.time() - t0) * 1000),
            })
        except subprocess.TimeoutExpired:
            self._send(408, {"ok": False, "error": "timeout"})

    def log_message(self, *args):
        return

if __name__ == "__main__":
    print(f"Ji Termux Bridge listening on http://{HOST}:{PORT}")
    ThreadingHTTPServer((HOST, PORT), Handler).serve_forever()
