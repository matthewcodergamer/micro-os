#!/usr/bin/env python3
"""Measure, crop and compare reference images on Misty OS.

Misty OS ships ffmpeg but not Pillow, so this wraps ffmpeg/ffprobe for the
misty-reference-match skill. All commands print plain text.

Examples:
  misty-image.py info ref1.png ref2.jpg
  misty-image.py pixel ref.png 412 96          # -> #RRGGBB / #RRGGBBAA
  misty-image.py crop ref.png zoom.png 360 80 90 44 --zoom 6
  misty-image.py compare reference.png mine.png side-by-side.png
"""
import argparse
import json
import shutil
import subprocess
import sys


def die(message):
    print(f"misty-image: {message}", file=sys.stderr)
    raise SystemExit(1)


def require(tool):
    if shutil.which(tool) is None:
        die(f"{tool} is not installed; run: sudo apt-get install -y ffmpeg")


def probe(path):
    require("ffprobe")
    try:
        raw = subprocess.check_output(
            [
                "ffprobe",
                "-v", "error",
                "-select_streams", "v:0",
                "-show_entries", "stream=width,height",
                "-of", "json",
                path,
            ],
            text=True,
            stderr=subprocess.PIPE,
        )
    except FileNotFoundError:
        die(f"no such file: {path}")
    except subprocess.CalledProcessError as error:
        detail = (error.stderr or "").strip().splitlines()
        die(detail[-1] if detail else f"could not read {path}")
    streams = json.loads(raw).get("streams") or []
    if not streams:
        die(f"no picture in {path}")
    return int(streams[0]["width"]), int(streams[0]["height"])


def ffmpeg(args):
    require("ffmpeg")
    return subprocess.run(
        ["ffmpeg", "-nostdin", "-hide_banner", "-loglevel", "error", "-y", *args],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )


def cmd_info(args):
    for path in args.images:
        width, height = probe(path)
        print(f"{path}: {width}x{height}")


def cmd_pixel(args):
    width, height = probe(args.image)
    if not (0 <= args.x < width and 0 <= args.y < height):
        die(f"point {args.x},{args.y} is outside {width}x{height}")
    result = ffmpeg(
        [
            "-i", args.image,
            "-vf", f"crop=1:1:{args.x}:{args.y}",
            "-frames:v", "1",
            "-f", "rawvideo", "-pix_fmt", "rgba", "-",
        ]
    )
    if result.returncode != 0:
        die((result.stderr or b"").decode("utf-8", "replace").strip())
    pixel = result.stdout[:4]
    if len(pixel) < 3:
        die("ffmpeg returned no pixel")
    alpha = pixel[3] if len(pixel) > 3 else 255
    print(f"#{pixel[0]:02X}{pixel[1]:02X}{pixel[2]:02X}", end="")
    print(f"  alpha {alpha}/255 ({alpha / 255:.2f})")


def cmd_crop(args):
    width, height = probe(args.image)
    x, y = args.x, args.y
    w, h = args.width, args.height
    if x < 0 or y < 0 or w <= 0 or h <= 0 or x + w > width or y + h > height:
        die(f"crop {x},{y} {w}x{h} is outside {width}x{height}")
    vf = f"crop={w}:{h}:{x}:{y}"
    if args.zoom != 1:
        vf += f",scale=iw*{args.zoom}:ih*{args.zoom}:flags=neighbor"
    result = ffmpeg(["-i", args.image, "-vf", vf, "-frames:v", "1", args.output])
    if result.returncode != 0:
        die((result.stderr or b"").decode("utf-8", "replace").strip())
    print(f"{args.output}: {w}x{h} -> {round(w * args.zoom)}x{round(h * args.zoom)}")


def cmd_compare(args):
    left_w, left_h = probe(args.reference)
    right_w, right_h = probe(args.mine)
    target = min(1600, max(left_h, right_h))
    result = ffmpeg(
        [
            "-i", args.reference,
            "-i", args.mine,
            "-filter_complex",
            f"[0:v]scale=-1:{target}:flags=lanczos[a];"
            f"[1:v]scale=-1:{target}:flags=lanczos[b];"
            f"[a][b]hstack=inputs=2",
            "-frames:v", "1",
            args.output,
        ]
    )
    if result.returncode != 0:
        die((result.stderr or b"").decode("utf-8", "replace").strip())
    print(f"{args.output}: {left_w}x{left_h} + {right_w}x{right_h} at height {target}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)

    info = sub.add_parser("info", help="width and height of each picture")
    info.add_argument("images", nargs="+")
    info.set_defaults(func=cmd_info)

    pixel = sub.add_parser("pixel", help="exact RGBA colour at a point")
    pixel.add_argument("image")
    pixel.add_argument("x", type=int)
    pixel.add_argument("y", type=int)
    pixel.set_defaults(func=cmd_pixel)

    crop = sub.add_parser("crop", help="crop a region and optionally zoom it")
    crop.add_argument("image")
    crop.add_argument("output")
    crop.add_argument("x", type=int)
    crop.add_argument("y", type=int)
    crop.add_argument("width", type=int)
    crop.add_argument("height", type=int)
    crop.add_argument("--zoom", type=float, default=1.0)
    crop.set_defaults(func=cmd_crop)

    compare = sub.add_parser("compare", help="reference and result side by side")
    compare.add_argument("reference")
    compare.add_argument("mine")
    compare.add_argument("output")
    compare.set_defaults(func=cmd_compare)

    args = parser.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
