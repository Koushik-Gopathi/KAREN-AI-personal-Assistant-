"""The services Karen calls, scripted, for checks on the emulator without keys or internet.

    python -I tool/scripted_services.py PORT SECONDS LOG

The Brain answers each request after SECONDS. It asks for one `remember` after another (STEPS of them), then says
"All N steps are done." The cloud voice gives a tone of 5 seconds. LOG gets a line for each request: the time, the
host, and what matters in it. Everything else (weather, location) is a 404.
"""
import io
import json
import math
import struct
import sys
import threading
import time
import wave
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT, SECONDS, LOG = int(sys.argv[1]), float(sys.argv[2]), sys.argv[3]
STEPS = 3
lock = threading.Lock()


def log(line):
    with lock, open(LOG, "a", encoding="utf-8") as f:
        f.write(f"{time.strftime('%H:%M:%S')} {line}\n")


def tone():
    out = io.BytesIO()
    with wave.open(out, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(16000)
        w.writeframes(b"".join(struct.pack("<h", int(6000 * math.sin(i / 8))) for i in range(16000 * 5)))
    return out.getvalue()


TONE = tone()


class Services(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def answer(self, status, kind="application/json", body=b"{}"):
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        self.answer(404)

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        if self.path.startswith("/v1/speak"):
            log(f"voice: {json.loads(body)['text']}")
            return self.answer(200, "audio/mpeg", TONE)
        if not self.path.endswith("/chat/completions"):
            return self.answer(404)
        sent = json.loads(body)
        if not sent.get("stream"):  # the summary of a long Chat
            return self.answer(200, body=b'{"choices":[{"message":{"content":""}}]}')
        done = 0
        for m in reversed(sent["messages"]):
            if m["role"] == "user":
                break
            done += m["role"] == "tool"
        log(f"brain asked, {done} steps done")
        time.sleep(SECONDS)
        if done < STEPS:
            call = {"name": "remember", "arguments": json.dumps({"fact": f"step {done + 1} at {time.time():.0f}"})}
            delta = {"tool_calls": [{"index": 0, "id": f"call_{done}", "type": "function", "function": call}]}
        else:
            delta = {"content": f"All {STEPS} steps are done."}
        chunk = json.dumps({"choices": [{"delta": delta}]})
        try:
            self.answer(200, "text/event-stream", f"data: {chunk}\n\ndata: [DONE]\n\n".encode())
            log("brain answered")
        except OSError as e:
            log(f"brain's answer was not taken: {type(e).__name__}")


log("ready")
ThreadingHTTPServer(("127.0.0.1", PORT), Services).serve_forever()
