#!/usr/bin/env bash
# Tests for dfo-gcp against a local stand-in for Google, Gemini and TypeSafe,
# so nothing leaves the machine. checks.yml runs it on every pull request
# through scripts/run-tests.sh. To run it by hand:
#   scripts/dfo-gcp.test.sh
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"
PYTHONDONTWRITEBYTECODE=1 python3 - <<'PY'
import http.client
import http.server
import importlib.machinery
import importlib.util
import json
import os
import signal
import subprocess
import threading
import unittest
import unittest.mock
import urllib.error
import urllib.request

loader = importlib.machinery.SourceFileLoader("dfo_gcp", "./dfo-gcp")
gcp = importlib.util.module_from_spec(importlib.util.spec_from_loader("dfo_gcp", loader))
loader.exec_module(gcp)


class Upstream(http.server.BaseHTTPRequestHandler):
    """Echoes a request back, answers 429 on a path ending in /limited, streams
    two chunks on /stream and /cut, the second without an ending, and sends a
    malformed reply on /garbage."""

    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        self.close_connection = True
        if self.path == "/garbage":
            self.wfile.write(b"not http\r\n\r\n")
            return
        if self.path in ("/stream", "/cut"):
            self.send_response(200)
            self.send_header("Transfer-Encoding", "chunked")
            self.end_headers()
            self.wfile.write(b"3\r\none\r\n3\r\ntwo\r\n" + (b"0\r\n\r\n" if self.path == "/stream" else b""))
            return
        seen = {"path": self.path, "headers": dict(self.headers), "body": body.decode()}
        reply = json.dumps({"token": "minted", "seen": seen}).encode()
        self.send_response(429 if self.path.endswith("/limited") else 200)
        self.send_header("Retry-After", "7")
        self.send_header("Content-Length", str(len(reply)))
        self.end_headers()
        self.wfile.write(reply)

    do_GET = do_POST


def serve(handler):
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return f"http://127.0.0.1:{server.server_port}"


upstream = serve(Upstream)
gcp.ID_TOKEN_URL = f"{upstream}/mint"
gcp.RELAYS = {"/gemini/": f"{upstream}/", "/typesafe/": f"{upstream}/"}
local = serve(gcp.Handler)
ACCOUNT = "/computeMetadata/v1/instance/service-accounts/default"


def fetch(path, body=None, headers=None):
    request = urllib.request.Request(local + path, body, headers or {})
    with urllib.request.urlopen(request, timeout=10) as response:
        return response.read().decode(), response.headers


class Metadata(unittest.TestCase):
    def test_access_token_is_the_placeholder(self):
        body, headers = fetch(f"{ACCOUNT}/token")
        self.assertEqual(json.loads(body)["access_token"], gcp.PLACEHOLDER)
        self.assertEqual(headers["Metadata-Flavor"], "Google")

    def test_account_info_answers_with_a_trailing_slash(self):
        body, _ = fetch(f"{ACCOUNT}/?recursive=true")
        self.assertEqual(json.loads(body)["email"], gcp.ACCOUNT)

    def test_id_token_is_minted(self):
        self.assertEqual(fetch(f"{ACCOUNT}/identity?audience=https://a.example")[0], "minted")

    def test_unknown_path_is_404(self):
        with self.assertRaises(urllib.error.HTTPError) as caught:
            fetch("/computeMetadata/v1/instance/zone")
        self.assertEqual(caught.exception.code, 404)


class Relay(unittest.TestCase):
    def test_request_reaches_the_upstream_with_its_headers(self):
        # apis compresses TypeSafe bodies, which fail without Content-Encoding.
        body, _ = fetch("/typesafe/v1/x?a=b", b"payload", {"Content-Encoding": "zstd"})
        seen = json.loads(body)["seen"]
        self.assertEqual((seen["path"], seen["body"]), ("/v1/x?a=b", "payload"))
        self.assertEqual(seen["headers"]["Content-Encoding"], "zstd")
        self.assertEqual(seen["headers"]["Host"], upstream.removeprefix("http://"))

    def test_an_error_keeps_its_status_and_headers(self):
        with self.assertRaises(urllib.error.HTTPError) as caught:
            fetch("/gemini/limited", b"{}")
        self.assertEqual(caught.exception.code, 429)
        self.assertEqual(caught.exception.headers["Retry-After"], "7")

    def test_a_stream_arrives_whole(self):
        self.assertEqual(fetch("/gemini/stream", b"{}")[0], "onetwo")

    def test_a_cut_off_stream_is_an_error(self):
        with self.assertRaises(http.client.IncompleteRead):
            fetch("/gemini/cut", b"{}")

    def test_a_malformed_reply_is_a_502(self):
        with self.assertRaises(urllib.error.HTTPError) as caught:
            fetch("/gemini/garbage", b"{}")
        self.assertEqual(caught.exception.code, 502)


class Command(unittest.TestCase):
    def test_exit_status_and_environment(self):
        script = 'test "$GEMINI_API_KEY" = mine && test "$TYPESAFE_API_KEY" = proxy-injected && test -n "$GCE_METADATA_HOST" && exit 3'
        env = {k: v for k, v in os.environ.items() if k != "TYPESAFE_API_KEY"}
        result = subprocess.run(["./dfo-gcp", "sh", "-c", script], env={**env, "GEMINI_API_KEY": "mine"})
        self.assertEqual(result.returncode, 3)

    def test_sigterm_stops_the_command(self):
        process = subprocess.Popen(["./dfo-gcp", "sh", "-c", "echo $$; exec sleep 60"], stdout=subprocess.PIPE, text=True)
        child = int(process.stdout.readline())
        process.send_signal(signal.SIGTERM)
        self.assertEqual(process.wait(timeout=10), 128 + signal.SIGTERM)
        with self.assertRaises(ProcessLookupError):
            os.kill(child, 0)
        process.stdout.close()

    def test_sigterm_before_the_command_starts_stops_it(self):
        def popen(*args, **kwargs):
            os.kill(os.getpid(), signal.SIGTERM)
            return start(*args, **kwargs)

        start = subprocess.Popen
        for signum in (signal.SIGINT, signal.SIGTERM):
            self.addCleanup(signal.signal, signum, signal.getsignal(signum))
        with unittest.mock.patch.object(subprocess, "Popen", popen):
            self.assertEqual(gcp.run(["sleep", "30"]), 128 + signal.SIGTERM)


unittest.main(argv=["dfo-gcp"])
PY
