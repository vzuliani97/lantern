"""Lantern app: a tiny internal records service reachable only through the WireGuard tunnel.

It binds to the tunnel address, so even a security group mistake would not expose it on the public IP.
Standard library only (runs on the Python 3.9 of Amazon Linux 2023); data is synthetic.
"""

from __future__ import annotations

import datetime as dt
import json
import logging
import os
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

BIND = os.environ.get("LANTERN_BIND", "10.66.0.1")
PORT = int(os.environ.get("LANTERN_PORT", "8080"))
DATA = Path(os.environ.get("LANTERN_DATA", "/var/lib/lantern"))
LOG = Path(os.environ.get("LANTERN_LOG", "/var/log/lantern/app.log"))

log = logging.getLogger("lantern")
log.setLevel(logging.INFO)
if not log.handlers:  # its own handler: basicConfig is a no-op when something configured logging first
    _handler = logging.FileHandler(LOG)
    _handler.setFormatter(logging.Formatter("%(asctime)s %(levelname)s %(message)s"))
    log.addHandler(_handler)


def records() -> list[dict]:
    path = DATA / "records.json"
    return json.loads(path.read_text()) if path.exists() else []


class Handler(BaseHTTPRequestHandler):
    server_version = "lantern"
    sys_version = ""

    def _send(self, code: int, body: dict) -> None:
        raw = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(raw)

    def do_GET(self) -> None:
        if self.path == "/health":
            self._send(200, {"status": "ok", "records": len(records())})
        elif self.path == "/records":
            self._send(200, {"records": records()})
        else:
            self._send(404, {"error": "not found"})

    def log_message(self, fmt: str, *args) -> None:
        log.info("%s %s", self.client_address[0], fmt % args)


def main() -> None:
    DATA.mkdir(parents=True, exist_ok=True)
    if not (DATA / "records.json").exists():
        now = dt.datetime.now(dt.timezone.utc).isoformat()
        seed = [{"id": i, "item": f"synthetic-{i:03d}", "created": now} for i in range(1, 51)]
        (DATA / "records.json").write_text(json.dumps(seed, indent=1))
    log.info("lantern-app listening on %s:%s", BIND, PORT)
    ThreadingHTTPServer((BIND, PORT), Handler).serve_forever()


if __name__ == "__main__":
    main()
