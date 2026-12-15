#!/usr/bin/env python3
"""Hardened static server for the Janus frontend during local development.

`python -m http.server` exposes directory listings and sends no browser
security policy. This server serves only the built `public` directory, answers
an unknown or directory path with 404, refuses dot-prefixed paths, and sends the
same headers as the production nginx container. The only relaxation is
`connect-src`, which also names the loopback API used while developing
without the Tailscale HTTPS proxy.

Usage:
    python3 scripts/serve.py [--host 127.0.0.1] [--port 8080] [--directory public]
"""

from __future__ import annotations

import argparse
import functools
import http.server
from pathlib import Path
from urllib.parse import unquote, urlsplit

# The loopback backend is a different origin from the page on plain HTTP.
# Over the tailnet both are the same HTTPS origin, so 'self' covers them.
DEV_API_ORIGINS = (
    "http://127.0.0.1:4000 http://localhost:4000 "
    "ws://127.0.0.1:4000 ws://localhost:4000"
)

SECURITY_HEADERS = {
    "Content-Security-Policy": (
        "default-src 'none'; "
        "script-src 'self'; "
        "style-src 'self'; "
        "img-src 'self'; "
        "font-src 'self'; "
        f"connect-src 'self' {DEV_API_ORIGINS}; "
        "base-uri 'none'; "
        "form-action 'none'; "
        "frame-ancestors 'none'; "
        "object-src 'none'"
    ),
    "X-Content-Type-Options": "nosniff",
    "X-Frame-Options": "DENY",
    "Referrer-Policy": "no-referrer",
    "Permissions-Policy": (
        "camera=(), microphone=(), geolocation=(), payment=(), "
        "usb=(), serial=(), bluetooth=()"
    ),
    "Cross-Origin-Opener-Policy": "same-origin",
    "Cross-Origin-Resource-Policy": "same-origin",
    "Strict-Transport-Security": "max-age=31536000",
}


class Handler(http.server.SimpleHTTPRequestHandler):
    """Static files only, with no directory index and no version banner."""

    server_version = "Janus"
    sys_version = ""

    def list_directory(self, path):  # noqa: ARG002 - required signature
        self.send_error(404, "Not Found")
        return None

    def end_headers(self):
        for name, value in SECURITY_HEADERS.items():
            self.send_header(name, value)
        self.send_header("Cache-Control", "no-cache")
        super().end_headers()

    def do_GET(self):
        if self._safe_path():
            super().do_GET()

    def do_HEAD(self):
        if self._safe_path():
            super().do_HEAD()

    # This server has no write surface. Answering every non-read method with
    # the same 404 avoids the base class's version-revealing 501 page and
    # makes an accidentally proxied API call look like a missing file.
    def _not_found(self):
        self.send_error(404, "Not Found")

    do_POST = _not_found
    do_PUT = _not_found
    do_PATCH = _not_found
    do_DELETE = _not_found
    do_OPTIONS = _not_found
    do_TRACE = _not_found
    do_CONNECT = _not_found

    def _safe_path(self) -> bool:
        path = urlsplit(self.path).path
        decoded = unquote(path)

        if "\x00" in decoded:
            self.send_error(404, "Not Found")
            return False

        # The API and socket are never static files. In production nginx
        # proxies them; this server must not imply that it serves them.
        if decoded == "/api" or decoded.startswith("/api/") or decoded == "/socket":
            self.send_error(404, "Not Found")
            return False

        if any(part.startswith(".") for part in decoded.split("/") if part):
            self.send_error(404, "Not Found")
            return False

        root = Path(self.directory).resolve()
        target = Path(self.translate_path(self.path)).resolve()

        if target != root and root not in target.parents:
            self.send_error(404, "Not Found")
            return False

        return True


class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8080)
    parser.add_argument(
        "--directory",
        default=str(Path(__file__).resolve().parent.parent / "public"),
    )
    args = parser.parse_args()

    root = Path(args.directory).resolve()
    if not (root / "index.html").is_file():
        parser.error(f"{root} does not contain index.html")

    handler = functools.partial(Handler, directory=str(root))
    server = Server((args.host, args.port), handler)

    print(f"Janus frontend: http://{args.host}:{args.port} from {root}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
