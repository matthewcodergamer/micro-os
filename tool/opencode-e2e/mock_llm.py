import json, sys, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import os
LOG = os.environ.get("MOCK_LOG", "/tmp/opencode-e2e/requests.jsonl")
def chunk(delta, finish=None):
    return {"id": "c1", "object": "chat.completion.chunk", "created": int(time.time()), "model": "mock",
            "choices": [{"index": 0, "delta": delta, "finish_reason": finish}]}
class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        self.send_response(200); self.send_header("Content-Type", "application/json"); self.end_headers()
        self.wfile.write(b'{"data":[{"id":"mock-model","object":"model"}]}')
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
        with open(LOG, "a") as f: f.write(json.dumps(body) + "\n")
        msgs = body.get("messages", [])
        tools = [t.get("function", {}).get("name", "") for t in body.get("tools", [])]
        wanted = os.environ.get("MOCK_CALL_TOOL", "screenshot")
        shot = next((t for t in tools if wanted in t), None)
        if not tools:
            chunks = [chunk({"role": "assistant", "content": "Screenshot test"}), chunk({}, "stop")]
        elif any(m.get("role") == "tool" for m in msgs):
            chunks = [chunk({"role": "assistant", "content": "Done: the screenshot is shown under the terminal."}), chunk({}, "stop")]
        elif shot:
            chunks = [chunk({"role": "assistant", "tool_calls": [{"index": 0, "id": "call_1", "type": "function",
                      "function": {"name": shot, "arguments": os.environ.get("MOCK_CALL_ARGS", "{}")}}]}), chunk({}, "tool_calls")]
        else:
            chunks = [chunk({"role": "assistant", "content": "no screenshot tool: " + ",".join(tools)}), chunk({}, "stop")]
        self.send_response(200); self.send_header("Content-Type", "text/event-stream"); self.end_headers()
        for c in chunks:
            self.wfile.write(b"data: " + json.dumps(c).encode() + b"\n\n"); self.wfile.flush()
        self.wfile.write(b"data: [DONE]\n\n"); self.wfile.flush()
ThreadingHTTPServer(("127.0.0.1", 8765), H).serve_forever()
