#!/usr/bin/env python3
"""Local acceptance-test server for DownloadFlow.

Serves a realistic browser upload drop zone, synthetic download fixtures, and
stores bytes received from the browser so they can be compared with originals.

Usage: python3 tools/test_server.py [port] [artifacts_dir]
"""
from __future__ import annotations

import hashlib
import json
import mimetypes
import re
import sys
import threading
import urllib.parse
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FIXTURES = ROOT / "fixtures"
PAGE = ROOT / "browser-test" / "upload-target.html"
PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8765
ARTIFACTS = Path(sys.argv[2]).resolve() if len(sys.argv) > 2 else ROOT / "artifacts" / "uploads"
ARTIFACTS.mkdir(parents=True, exist_ok=True)
LOCK = threading.Lock()
COUNTERS: dict[str, int] = {}


def safe_name(name: str) -> str:
    base = Path(name).name
    base = base.replace("\x00", "")
    base = re.sub(r"[^\w.\- ()\u4e00-\u9fff]", "_", base, flags=re.UNICODE)
    return base[:160] or "unnamed"


class Handler(BaseHTTPRequestHandler):
    server_version = "DownloadFlowTestServer/1.0"

    def log_message(self, fmt: str, *args) -> None:  # concise logs
        sys.stderr.write("[test-server] " + (fmt % args) + "\n")

    def _send_json(self, code: int, payload: dict) -> None:
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self) -> None:  # noqa: N802
        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path

        if path in ("/", "/upload-target.html"):
            body = PAGE.read_bytes()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)
            return

        if path == "/health":
            self._send_json(200, {"ok": True, "time": datetime.now(timezone.utc).isoformat()})
            return

        if path.startswith("/download/"):
            name = urllib.parse.unquote(path[len("/download/"):])
            file_path = (FIXTURES / name).resolve()
            if file_path.parent != FIXTURES or not file_path.is_file():
                self._send_json(404, {"error": "fixture not found", "name": name})
                return
            data = file_path.read_bytes()
            mime = mimetypes.guess_type(name)[0] or "application/octet-stream"
            if name.endswith(".csv"):
                mime = "text/csv; charset=utf-8"
            # RFC 5987 filename so Chinese or other non-ASCII names survive too.
            self.send_response(200)
            self.send_header("Content-Type", mime)
            self.send_header("Content-Disposition", f'attachment; filename="{safe_name(name)}"')
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(data)
            return

        if path == "/api/state":
            query = urllib.parse.parse_qs(parsed.query)
            batch = safe_name(query.get("batch", ["default"])[0])
            batch_dir = ARTIFACTS / batch
            files = []
            if batch_dir.is_dir():
                for item in sorted(batch_dir.iterdir()):
                    if item.is_file():
                        files.append({
                            "stored": item.name,
                            "size": item.stat().st_size,
                            "sha256": hashlib.sha256(item.read_bytes()).hexdigest(),
                        })
            self._send_json(200, {"batch": batch, "files": files})
            return

        self._send_json(404, {"error": "not found", "path": path})

    def do_POST(self) -> None:  # noqa: N802
        parsed = urllib.parse.urlparse(self.path)
        if parsed.path != "/api/upload":
            self._send_json(404, {"error": "not found"})
            return
        query = urllib.parse.parse_qs(parsed.query)
        batch = safe_name(query.get("batch", ["default"])[0])
        name = safe_name(query.get("name", ["unnamed"])[0])
        length = int(self.headers.get("Content-Length", "0"))
        if length < 0 or length > 200 * 1024 * 1024:
            self._send_json(413, {"error": "payload too large or invalid"})
            return
        data = self.rfile.read(length)
        batch_dir = ARTIFACTS / batch
        batch_dir.mkdir(parents=True, exist_ok=True)
        with LOCK:
            seq = COUNTERS.get(batch, 0) + 1
            COUNTERS[batch] = seq
        stored = f"{seq:02d}_{name}"
        target = batch_dir / stored
        target.write_bytes(data)
        self._send_json(200, {
            "ok": True,
            "batch": batch,
            "stored": stored,
            "name": name,
            "size": len(data),
            "sha256": hashlib.sha256(data).hexdigest(),
        })


def main() -> None:
    server = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    print(f"[test-server] serving http://127.0.0.1:{PORT}/upload-target.html (artifacts: {ARTIFACTS})", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
