#!/usr/bin/env python3
"""Reads Misty's audio socket for a few seconds, as the Android app does, and
prints how loud it was:  listen.py SOCKET SECONDS"""
import array, socket, struct, sys, time

path, seconds = sys.argv[1], float(sys.argv[2])
sock = socket.socket(socket.AF_UNIX)
sock.settimeout(3)
try:
    sock.connect(path)
    stream = sock.makefile("rb")
    kind, _, _, size = struct.unpack(">BBHI", stream.read(8))
    hello = stream.read(size)
    assert kind == 5 and hello[:4] == b"MXAU", "bad handshake"
    peak = total = 0
    end = time.time() + seconds
    while time.time() < end:
        head = stream.read(8)
        if len(head) < 8:
            break
        kind, _, _, size = struct.unpack(">BBHI", head)
        data = stream.read(size)
        if kind == 1:
            samples = array.array("h", data[: len(data) // 2 * 2])
            total += len(samples) // 2
            peak = max(peak, max(map(abs, samples), default=0))
    print(f"peak {100 * peak // 32768}% over {total / 48000:.1f} s of audio")
except Exception as error:  # noqa: BLE001 - the message is the result
    print(f"no audio: {type(error).__name__} {error}")
