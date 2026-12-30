"""A stand-in for NHG OneSpace on a test machine (127.0.0.1:8099): hands over the order found in
order.json, once, and writes down whatever it is told in heard.jsonl. python stand_in.py <folder>"""
import json
import os
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

FOLDER = sys.argv[1]
CODE, TOKEN = "C" * 43, "T" * 43


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def answer(self, status, body):
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length") or 0)) or b"null")
        path = self.path.replace("/api/anyspace", "", 1)
        allowed = self.headers.get("Authorization") == "Bearer " + (CODE if path.startswith("/enroll") else TOKEN)
        with open(os.path.join(FOLDER, "heard.jsonl"), "a", encoding="utf-8") as f:
            f.write(json.dumps({"at": time.time(), "path": path, "allowed": allowed, "body": body}) + "\n")
        if not allowed:
            return self.answer(401, {"detail": "Not authorized."})
        if path == "/enrollment-options":
            return self.answer(200, {"properties": ["CI Hotel", "Another Hotel"]})
        if path == "/enroll":
            return self.answer(200, {"device_id": "11111111-2222-4333-8444-555555555555", "token": TOKEN, "property_name": body["property_name"]})
        if path == "/agent/next":
            order = os.path.join(FOLDER, "order.json")
            if not os.path.exists(order):
                return self.answer(200, {"command": None})
            with open(order, encoding="utf-8-sig") as f:
                command = json.load(f)
            os.remove(order)
            return self.answer(200, {"command": command})
        return self.answer(200, {"status": "ok"})


ThreadingHTTPServer(("127.0.0.1", 8099), Handler).serve_forever()
