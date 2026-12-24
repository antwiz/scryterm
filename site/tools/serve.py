#!/usr/bin/env python3
"""Serves the site at http://127.0.0.1:8765, built afresh for each page load.

Edit anything in public/, or vision.md, and reload.
"""

import functools
import http.server
import pathlib
import subprocess

SITE = pathlib.Path(__file__).resolve().parent.parent


class Handler(http.server.SimpleHTTPRequestHandler):
    def do_GET(self):
        if self.path.split("?")[0] == "/":
            built = subprocess.run(["sh", SITE / "tools/build.sh"], capture_output=True, text=True)
            if built.returncode:
                self.send_error(500, "The build failed", built.stdout + built.stderr)
                return
        super().do_GET()

    def end_headers(self):
        self.send_header("Cache-Control", "no-store")
        super().end_headers()


# One request at a time, so no file is read while a build replaces it.
http.server.HTTPServer(
    ("127.0.0.1", 8765), functools.partial(Handler, directory=str(SITE / "dist"))
).serve_forever()
