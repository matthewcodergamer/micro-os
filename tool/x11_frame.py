#!/usr/bin/env python3
"""Save one full-screen frame from Misty's X11 bridge, as the phone sees it.

The Android view reads the same socket (/tmp/microos-x11.sock in the guest):
a hello with the screen size, then JPEG tiles; a new connection starts with
a full-screen frame.

    x11_frame.py SOCKET OUT.jpg [timeout_seconds]
"""
import socket
import struct
import sys
import time


def main():
    path, out = sys.argv[1], sys.argv[2]
    timeout = float(sys.argv[3]) if len(sys.argv) > 3 else 10.0
    client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    client.settimeout(timeout)
    client.connect(path)

    def receive(size):
        data = b""
        while len(data) < size:
            chunk = client.recv(size - len(data))
            if not chunk:
                raise EOFError("bridge closed the connection")
            data += chunk
        return data

    _, _, _, length = struct.unpack(">BBHI", receive(8))
    hello = receive(length)
    screen = struct.unpack(">HH", hello[6:10])
    deadline = time.time() + timeout
    while time.time() < deadline:
        kind, _, _, length = struct.unpack(">BBHI", receive(8))
        body = receive(length)
        if kind == 4:
            x, y, w, h = struct.unpack(">HHHH", body[:8])
            if (x, y, w, h) == (0, 0) + screen:
                with open(out, "wb") as handle:
                    handle.write(body[8:])
                print(f"{screen[0]}x{screen[1]}")
                return
    raise SystemExit("no full-screen frame from the bridge")


if __name__ == "__main__":
    main()
