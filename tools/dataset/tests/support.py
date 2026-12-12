import json
import os
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

FIXTURES = os.path.join(os.path.dirname(os.path.abspath(__file__)), "fixtures")


def fixture_bytes(name):
    with open(os.path.join(FIXTURES, name), "rb") as handle:
        return handle.read()


def fixture_json(name):
    return json.loads(fixture_bytes(name).decode("utf-8"))


class FakeTime:
    def __init__(self, start=1000.0):
        self.now = start
        self.slept = []

    def clock(self):
        return self.now

    def sleep(self, seconds):
        self.slept.append(seconds)
        self.now += seconds


class FakeServer:
    def __init__(self):
        self.routes = {}
        self.log = []
        owner = self

        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                owner._handle(self)

            def log_message(self, fmt, *args):
                return

        self.httpd = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.httpd.daemon_threads = True
        self.port = self.httpd.server_address[1]
        self.thread = threading.Thread(target=self.httpd.serve_forever, kwargs={"poll_interval": 0.01}, daemon=True)

    @property
    def base(self):
        return "http://127.0.0.1:%d" % self.port

    @property
    def netloc(self):
        return "127.0.0.1:%d" % self.port

    def start(self):
        self.thread.start()
        return self

    def stop(self):
        self.httpd.shutdown()
        self.httpd.server_close()

    def add(self, path, *responses):
        self.routes[path] = list(responses)

    def add_json(self, path, data):
        self.add(path, (200, {"Content-Type": "application/json"}, json.dumps(data).encode("utf-8")))

    def hits(self, path=None):
        return [e for e in self.log if path is None or e["path"] == path]

    def _handle(self, handler):
        path, _, query = handler.path.partition("?")
        self.log.append(
            {"time": time.monotonic(), "path": path, "query": query, "headers": dict(handler.headers.items())}
        )
        queue = self.routes.get(path)
        if not queue:
            status, headers, body = 404, {}, b"not found"
        else:
            entry = queue.pop(0) if len(queue) > 1 else queue[0]
            if callable(entry):
                entry = entry(handler)
            status, headers, body = entry
        handler.send_response(status)
        for key, value in headers.items():
            handler.send_header(key, value)
        handler.send_header("Content-Length", str(len(body)))
        handler.end_headers()
        if body:
            handler.wfile.write(body)
