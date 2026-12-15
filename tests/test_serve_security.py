"""The local development server exposes static assets without a file index."""

from functools import partial
from http.client import HTTPConnection
from http.server import ThreadingHTTPServer
from pathlib import Path
import sys
import tempfile
import threading
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from scripts.serve import Handler


class StaticServerSecurityTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name) / "public"
        self.root.mkdir()
        (self.root / "index.html").write_text("Janus", encoding="utf-8")
        (self.root / "assets").mkdir()
        (self.root / ".env").write_text("private", encoding="utf-8")

        outside = Path(self.temp.name) / "outside.txt"
        outside.write_text("outside", encoding="utf-8")
        (self.root / "linked.txt").symlink_to(outside)

        self.server = ThreadingHTTPServer(
            ("127.0.0.1", 0), partial(Handler, directory=str(self.root))
        )
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.port = self.server.server_address[1]

    def tearDown(self):
        self.server.shutdown()
        self.thread.join(timeout=2)
        self.server.server_close()
        self.temp.cleanup()

    def request(self, method, path):
        connection = HTTPConnection("127.0.0.1", self.port, timeout=2)
        try:
            connection.request(method, path)
            response = connection.getresponse()
            return response.status, dict(response.getheaders()), response.read()
        finally:
            connection.close()

    def test_static_response_has_browser_security_headers(self):
        status, headers, body = self.request("GET", "/")

        self.assertEqual(status, 200)
        self.assertEqual(body, b"Janus")
        self.assertTrue(headers["Server"].startswith("Janus"))
        self.assertIn("Content-Security-Policy", headers)
        self.assertEqual(headers["X-Content-Type-Options"], "nosniff")
        self.assertEqual(headers["X-Frame-Options"], "DENY")
        self.assertEqual(headers["Strict-Transport-Security"], "max-age=31536000")

    def test_hidden_files_and_directories_are_not_browsable(self):
        hidden_status, _, _ = self.request("GET", "/.env")
        directory_status, _, directory_body = self.request("GET", "/assets/")

        self.assertEqual(hidden_status, 404)
        self.assertEqual(directory_status, 404)
        self.assertNotIn(b"Index of", directory_body)

    def test_symlink_cannot_serve_a_file_outside_the_public_root(self):
        status, _, _ = self.request("GET", "/linked.txt")

        self.assertEqual(status, 404)

    def test_api_paths_and_write_methods_are_not_static_endpoints(self):
        api_status, _, _ = self.request("GET", "/api/v1/jobs")
        post_status, _, _ = self.request("POST", "/")

        self.assertEqual(api_status, 404)
        self.assertEqual(post_status, 404)


if __name__ == "__main__":
    unittest.main(verbosity=2)
