#!/usr/bin/env python3
"""Run a command in a pseudo-terminal and save what a terminal would show.

Used by tool/phone_flow_test.sh to capture the first screen of a coding
agent (Claude Code, OpenCode) started exactly the way Misty starts it.
Answers the colour queries (OSC 10/11) and device attributes the way Misty's
terminal does, so TUIs pick the same palette as on the phone.

    pty_capture.py --cols 48 --rows 34 --seconds 25 \
        --png out.png --text out.txt --raw out.raw -- command args...
"""
import argparse
import fcntl
import os
import pty
import select
import signal
import struct
import sys
import termios
import time

import pyte
from PIL import Image, ImageDraw, ImageFont

FONT = "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf"
FONT_BOLD = "/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf"

PALETTE = {
    "black": "000000", "red": "c91b00", "green": "00c200", "brown": "c7c400",
    "yellow": "c7c400", "blue": "0225c7", "magenta": "c930c7", "cyan": "00c5c7",
    "white": "c7c7c7", "brightblack": "686868", "brightred": "ff6e67",
    "brightgreen": "5ffa68", "brightbrown": "fffc67", "brightyellow": "fffc67",
    "brightblue": "6871ff", "brightmagenta": "ff77ff", "brightcyan": "60fdff",
    "brightwhite": "ffffff",
}


def colour(value, default):
    if value in (None, "", "default"):
        return default
    if value in PALETTE:
        return PALETTE[value]
    value = value.lstrip("#")
    if len(value) == 6:
        try:
            int(value, 16)
            return value
        except ValueError:
            pass
    return default


def rgb(hex6):
    return tuple(int(hex6[i:i + 2], 16) for i in (0, 2, 4))


def x_colour(hex6):
    r, g, b = rgb(hex6)
    return f"rgb:{r * 257:04x}/{g * 257:04x}/{b * 257:04x}"


def render(screen, path, fg, bg):
    font = ImageFont.truetype(FONT, 20)
    bold = ImageFont.truetype(FONT_BOLD, 20)
    left, top, right, bottom = font.getbbox("M")
    cw = max(1, right - left + 1)
    ch = 26
    image = Image.new("RGB", (screen.columns * cw + 16, screen.lines * ch + 16), rgb(bg))
    draw = ImageDraw.Draw(image)
    for y in range(screen.lines):
        row = screen.buffer[y]
        for x in range(screen.columns):
            cell = row[x]
            cfg = colour(cell.fg, fg)
            cbg = colour(cell.bg, bg)
            if cell.reverse:
                cfg, cbg = cbg, cfg
            px, py = 8 + x * cw, 8 + y * ch
            if cbg != bg:
                draw.rectangle([px, py, px + cw - 1, py + ch - 1], fill=rgb(cbg))
            if cell.data and cell.data != " ":
                draw.text((px, py + 2), cell.data, font=bold if cell.bold else font, fill=rgb(cfg))
    if not screen.cursor.hidden:
        px, py = 8 + screen.cursor.x * cw, 8 + screen.cursor.y * ch
        draw.rectangle([px, py, px + cw - 1, py + ch - 1], outline=(127, 127, 127))
    image.save(path)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--cols", type=int, default=48)
    parser.add_argument("--rows", type=int, default=34)
    parser.add_argument("--seconds", type=float, default=25)
    parser.add_argument("--png", required=True)
    parser.add_argument("--text", required=True)
    parser.add_argument("--raw", required=True)
    parser.add_argument("--fg", default="1f2328")
    parser.add_argument("--bg", default="ffffff")
    parser.add_argument("--ready-text", action="append", default=[],
                        help="screen text that means the app is up (any of them)")
    parser.add_argument("cmd", nargs=argparse.REMAINDER)
    args = parser.parse_args()
    cmd = args.cmd[1:] if args.cmd and args.cmd[0] == "--" else args.cmd
    if not cmd:
        parser.error("no command")

    pid, fd = pty.fork()
    if pid == 0:
        fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", args.rows, args.cols, 0, 0))
        os.execvp(cmd[0], cmd)

    screen = pyte.Screen(args.cols, args.rows)
    stream = pyte.ByteStream(screen)
    started = time.time()
    first_output = None
    ready_at = None
    ready_marks = [m.lower() for m in args.ready_text]
    deadline = started + args.seconds
    with open(args.raw, "wb") as raw:
        while time.time() < deadline:
            ready, _, _ = select.select([fd], [], [], 0.2)
            if not ready:
                continue
            try:
                data = os.read(fd, 65536)
            except OSError:
                break
            if not data:
                break
            if first_output is None:
                first_output = time.time() - started
            raw.write(data)
            replies = []
            # What Misty's terminal answers (see terminal_app.dart).
            if b"\x1b]10;?" in data:
                replies.append(f"\x1b]10;{x_colour(args.fg)}\x1b\\")
            if b"\x1b]11;?" in data:
                replies.append(f"\x1b]11;{x_colour(args.bg)}\x1b\\")
            if b"\x1b[c" in data or b"\x1b[0c" in data:
                replies.append("\x1b[?1;2c")
            try:
                stream.feed(data)
            except Exception as error:  # a sequence pyte cannot parse
                print(f"pyte: {error}", file=sys.stderr)
            if ready_at is None and ready_marks:
                shown = "\n".join(screen.display).lower()
                if any(mark in shown for mark in ready_marks):
                    ready_at = time.time() - started
            if b"\x1b[6n" in data:
                replies.append(f"\x1b[{screen.cursor.y + 1};{screen.cursor.x + 1}R")
            for reply in replies:
                os.write(fd, reply.encode())

    alive = True
    try:
        alive = os.waitpid(pid, os.WNOHANG) == (0, 0)
    except ChildProcessError:
        alive = False
    for sig in (signal.SIGTERM, signal.SIGKILL):
        try:
            os.killpg(pid, sig)
        except (ProcessLookupError, PermissionError):
            pass
        time.sleep(0.5)

    text = "\n".join(line.rstrip() for line in screen.display)
    with open(args.text, "w", encoding="utf-8") as out:
        out.write(text + "\n")
    render(screen, args.png, args.fg, args.bg)
    def fmt(value):
        return f"{value:.1f}" if value is not None else "none"

    print(f"first_output_s={fmt(first_output)} ready_s={fmt(ready_at)} still_running={alive}")


if __name__ == "__main__":
    main()
