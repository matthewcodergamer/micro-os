import json, sys, os, time, base64, zlib, struct
def png(w, h, c):
    raw = b"".join(b"\x00" + bytes(c) * w for _ in range(h))
    def ch(t, d): return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
    return b"\x89PNG\r\n\x1a\n" + ch(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + ch(b"IDAT", zlib.compress(raw)) + ch(b"IEND", b"")
def send(o): sys.stdout.write(json.dumps(o) + "\n"); sys.stdout.flush()
while True:
    line = sys.stdin.readline()
    if not line: break
    try: req = json.loads(line)
    except Exception: continue
    m, i = req.get("method"), req.get("id")
    if m == "initialize":
        send({"jsonrpc": "2.0", "id": i, "result": {"protocolVersion": req["params"].get("protocolVersion", "2025-06-18"),
              "capabilities": {"tools": {}}, "serverInfo": {"name": "playwright", "version": "0.0.0"}}})
    elif m == "tools/list":
        send({"jsonrpc": "2.0", "id": i, "result": {"tools": [{"name": "browser_take_screenshot", "description": "Take a screenshot of the current page",
              "inputSchema": {"type": "object", "properties": {}}}]}})
    elif m == "tools/call":
        os.makedirs(".playwright-mcp", exist_ok=True)
        name = ".playwright-mcp/page-%d.png" % int(time.time() * 1000)
        data = png(64, 40, (10, 132, 255)); open(name, "wb").write(data)
        send({"jsonrpc": "2.0", "id": i, "result": {"content": [
            {"type": "text", "text": "### Result\n- [Screenshot of viewport](%s)" % name},
            {"type": "image", "data": base64.b64encode(data).decode(), "mimeType": "image/png"}]}})
    elif i is not None:
        send({"jsonrpc": "2.0", "id": i, "result": {}})
